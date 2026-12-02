package app

import "../config"
import "../ipc"
import "../store"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:time"

// Maximum number of hidden children retaining clipboard ownership.
MAX_POPUP_CHILDREN :: 4

// Popup_Process owns a child process and its channel.
Popup_Process :: struct {
	process: os.Process,
	channel: linux.Fd,
	input:   Popup_Channel,
	used:    bool,
	ready:   bool,
	copied:  bool,
}

// Popup_Host tracks the visible child and older selection owners.
Popup_Host :: struct {
	active:  Popup_Process,
	serving: [MAX_POPUP_CHILDREN]Popup_Process,
	count:   int,
}

// Reaps a killed process and closes its channel.
popup_host_kill :: proc(d: ^Daemon, child: ^Popup_Process) {
	if !child.used {
		return
	}
	_ = linux.epoll_ctl(d.epoll_fd, .DEL, child.channel, nil)
	_ = linux.epoll_ctl(d.epoll_fd, .DEL, linux.Fd(child.process.handle), nil)
	_ = linux.close(child.channel)
	_ = os.process_kill(child.process)
	_, _ = os.process_wait(child.process)
	child^ = {}
}

// Appends a hidden child and returns the oldest one if the table is full.
@(require_results)
popup_host_add_serving :: proc(host: ^Popup_Host, child: Popup_Process) -> Popup_Process {
	old: Popup_Process
	if host.count == MAX_POPUP_CHILDREN {
		old = host.serving[0]
		copy(host.serving[:], host.serving[1:])
		host.count -= 1
	}
	host.serving[host.count] = child
	host.count += 1
	return old
}

// Removes a serving child while preserving age order.
popup_host_remove_serving :: proc(host: ^Popup_Host, index: int) {
	copy(host.serving[index:], host.serving[index + 1:host.count])
	host.count -= 1
	host.serving[host.count] = {}
}

// Starts a popup child and registers its channel and process descriptor.
@(require_results)
popup_host_spawn :: proc(d: ^Daemon) -> Error {
	pair: [2]linux.Fd
	socket_type := linux.Socket_Type(int(linux.Socket_Type.STREAM) | (1 << 19))
	linux.socketpair(.UNIX, socket_type, linux.Protocol(0), &pair) or_return
	defer if pair[1] >= 0 {
		_ = linux.close(pair[1])
	}
	defer if !d.host.active.used {
		_ = linux.close(pair[0])
	}
	exe := os.get_executable_path(context.temp_allocator) or_return
	env := os.environ(context.temp_allocator) or_return
	values := make([dynamic]string, 0, len(env) + 1, context.temp_allocator) or_return
	for entry in env {
		if !strings.has_prefix(entry, "XDG_ACTIVATION_TOKEN=") {
			append(&values, entry) or_return
		}
	}
	if d.app.activation_token_len > 0 {
		token := string(d.app.activation_token[:d.app.activation_token_len])
		value := strings.concatenate(
			{"XDG_ACTIVATION_TOKEN=", token},
			context.temp_allocator,
		) or_return
		append(&values, value) or_return
	}
	d.app.activation_token_len = 0
	file := os.new_file(uintptr(pair[1]), "popup-channel")
	process, start_err := os.process_start(
		{
			command = {exe, "popup"},
			env = values[:],
			stdin = file,
			stdout = os.stdout,
			stderr = os.stderr,
		},
	)
	// Closing the wrapper also closes the child end.
	_ = os.close(file)
	pair[1] = -1
	if start_err != nil {
		return start_err
	}
	child := Popup_Process {
		process = process,
		channel = pair[0],
		used    = true,
	}
	defer if !d.host.active.used {
		_ = os.process_kill(process)
		_, _ = os.process_wait(process)
	}
	if process.handle == 0 || process.handle == ~uintptr(0) {
		return Daemon_Error.Popup_Failed
	}
	ev := linux.EPoll_Event {
		events = {.IN},
		data = {fd = pair[0]},
	}
	linux.epoll_ctl(d.epoll_fd, .ADD, pair[0], &ev) or_return
	ev.data.fd = linux.Fd(process.handle)
	linux.epoll_ctl(d.epoll_fd, .ADD, ev.data.fd, &ev) or_return
	d.host.active = child
	return nil
}

// Sends an index reload to the active child when present.
popup_host_reload :: proc(d: ^Daemon) {
	if d.host.active.used && !popup_send_command(d.host.active.channel, .Popup_Reload) {
		popup_host_kill(d, &d.host.active)
		d.app.popup_visible = false
	}
}

// Applies one validated child history action and persists it.
popup_host_action :: proc(d: ^Daemon, kind: ipc.Command_Kind, payload: []byte) {
	hash, err := ipc.decode_popup_hash(payload)
	if err != .None {
		return
	}
	handle, found := popup_find_hash(&d.app.store, hash)
	if !found {
		return
	}
	#partial switch kind {
	case .Popup_Copied:
		_ = store.promote(&d.app.store, handle, time.time_to_unix(time.now()))
	case .Popup_Pin:
		_, _ = store.toggle_pin(&d.app.store, handle)
	case .Popup_Delete:
		_, remove_err := store.remove(&d.app.store, handle)
		if remove_err != nil {
			fmt.eprintfln("opaste: popup: %v", remove_err)
			return
		}
	case:
		return
	}
	if save_err := store.save_index(&d.app.store, d.app.index_path); save_err != nil {
		fmt.eprintfln("opaste: popup: %v", save_err)
		return
	}
	if kind != .Popup_Copied {
		popup_host_reload(d)
	}
}

// Dispatches a child channel or process event.
@(require_results)
popup_host_event :: proc(d: ^Daemon, fd: linux.Fd) -> bool {
	child := &d.host.active
	index := -1
	if !child.used || (fd != child.channel && fd != linux.Fd(child.process.handle)) {
		child = nil
		for i in 0 ..< d.host.count {
			if fd == d.host.serving[i].channel ||
			   fd == linux.Fd(d.host.serving[i].process.handle) {
				child = &d.host.serving[i]
				index = i
				break
			}
		}
	}
	if child == nil {
		return false
	}
	if fd == linux.Fd(child.process.handle) && index < 0 {
		_ = popup_host_event(d, child.channel)
		if !d.host.active.used {
			for i in 0 ..< d.host.count {
				if linux.Fd(d.host.serving[i].process.handle) == fd {
					return popup_host_event(d, fd)
				}
			}
			return true
		}
		child = &d.host.active
	}
	if fd == linux.Fd(child.process.handle) {
		_, wait_err := os.process_wait(child.process, 0)
		if wait_err == .Timeout {
			return true
		}
		_ = linux.epoll_ctl(d.epoll_fd, .DEL, child.channel, nil)
		_ = linux.close(child.channel)
		child^ = {}
		if index < 0 {
			d.app.popup_visible = false
		} else {
			popup_host_remove_serving(&d.host, index)
		}
		return true
	}
	for {
		header, payload, ready, ok := popup_receive(child.channel, &child.input)
		if !ok {
			popup_host_kill(d, child)
			if index < 0 {
				d.app.popup_visible = false
			} else {
				popup_host_remove_serving(&d.host, index)
			}
			return true
		}
		if !ready {
			return true
		}
		if index >= 0 {
			popup_host_kill(d, child)
			popup_host_remove_serving(&d.host, index)
			return true
		}
		#partial switch header.kind {
		case .Popup_Ready:
			child.ready = true
		case .Popup_Copied, .Popup_Pin, .Popup_Delete:
			popup_host_action(d, header.kind, payload)
			if !child.used {
				return true
			}
			if header.kind == .Popup_Copied {
				child.copied = true
			}
		case .Popup_Settings:
			settings := load_popup_settings()
			if config.history_limit(settings) != config.history_limit(d.settings) {
				if err := store.set_max_items(&d.app.store, config.history_limit(settings));
				   err != nil {
					fmt.eprintfln("opaste: history limit: %v", err)
				} else {
					if save_err := store.save_index(&d.app.store, d.app.index_path); save_err != nil {
						fmt.eprintfln("opaste: history: %v", save_err)
					}
					popup_host_reload(d)
				}
			}
			if config.hotkey(&settings) != config.hotkey(&d.settings) && on_gnome() {
				message, bound := gnome_shortcut_bind(config.hotkey(&settings))
				if !bound {
					fmt.eprintfln("opaste: shortcut: %s", message)
				}
			}
			d.settings = settings
		case .Popup_Hidden:
			d.app.popup_visible = false
			if !child.copied {
				popup_host_kill(d, child)
				return true
			}
			old := popup_host_add_serving(&d.host, child^)
			child^ = {}
			popup_host_kill(d, &old)
			return true
		case:
			popup_host_kill(d, child)
			d.app.popup_visible = false
			return true
		}
	}
}

// Stops and reaps all popup children.
popup_host_close :: proc(d: ^Daemon) {
	if d.host.active.used {
		_ = popup_send_command(d.host.active.channel, .Hide)
		popup_host_kill(d, &d.host.active)
	}
	for i in 0 ..< d.host.count {
		popup_host_kill(d, &d.host.serving[i])
	}
	d.host.count = 0
}
