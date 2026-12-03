package app

import "../config"
import "../gui"
import "../ipc"
import "../store"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"

// Popup_Child owns the popup process state and its read-only history.
Popup_Child :: struct {
	app:      App,
	view:     Popup_View,
	worker:   Popup_Worker,
	epoll_fd: linux.Fd,
	channel:  linux.Fd,
	input:    Popup_Channel,
	running:  bool,
}

// Popup_Channel accumulates one small frame from a stream.
Popup_Channel :: struct {
	buffer: [ipc.HEADER_SIZE + 8]byte,
	length: int,
}

// Finds a history entry by its stable payload hash.
@(require_results)
popup_find_hash :: proc(s: ^store.Store, hash: u64) -> (store.Clip_Handle, bool) {
	for handle in s.order {
		meta, _, ok := store.get(s, handle)
		if ok && meta.hash == hash {
			return handle, true
		}
	}
	return {}, false
}

// Sends a complete small frame to the other process without raising SIGPIPE.
@(require_results)
popup_send_bytes :: proc(fd: linux.Fd, bytes: []byte) -> bool {
	remaining := bytes
	for len(remaining) > 0 {
		n, err := linux.send(fd, remaining, {.NOSIGNAL, .DONTWAIT})
		if err == .EINTR {
			continue
		}
		if err != nil || n == 0 {
			return false
		}
		remaining = remaining[n:]
	}
	return true
}

// Sends a no-payload popup command.
@(require_results)
popup_send_command :: proc(fd: linux.Fd, kind: ipc.Command_Kind) -> bool {
	buf: [ipc.HEADER_SIZE]byte
	n, err := ipc.encode_command(buf[:], kind)
	return err == .None && popup_send_bytes(fd, buf[:n])
}

// Sends a history action identified by the selected entry's hash.
popup_send_action :: proc(c: ^Popup_Child, kind: ipc.Command_Kind, handle: store.Clip_Handle) {
	meta, _, ok := store.get(&c.app.store, handle)
	if !ok {
		return
	}
	buf: [ipc.HEADER_SIZE + 8]byte
	n, err := ipc.encode_popup_hash(buf[:], kind, meta.hash)
	if err != .None || !popup_send_bytes(c.channel, buf[:n]) {
		c.running = false
	}
}

// Receives one validated small frame without blocking on a partial stream write.
@(require_results)
popup_receive :: proc(fd: linux.Fd, input: ^Popup_Channel) -> (ipc.Header, []byte, bool, bool) {
	for {
		wanted := ipc.HEADER_SIZE
		if input.length >= ipc.HEADER_SIZE {
			header, err := ipc.decode_header(input.buffer[:ipc.HEADER_SIZE])
			if err != .None || header.payload_len > 8 {
				return {}, nil, false, false
			}
			wanted += int(header.payload_len)
			if input.length == wanted {
				input.length = 0
				return header, input.buffer[ipc.HEADER_SIZE:wanted], true, true
			}
		}
		n, err := linux.recv(fd, input.buffer[input.length:wanted], {.DONTWAIT})
		if err == .EINTR {
			continue
		}
		if err == .EAGAIN {
			return {}, nil, false, true
		}
		if err != nil || n == 0 {
			return {}, nil, false, false
		}
		input.length += n
	}
}

// Reopens the history index for the popup.
@(require_results)
popup_child_load :: proc(c: ^Popup_Child, dir: string, settings: ^config.Settings = nil) -> bool {
	blobs, alloc_err := strings.concatenate({dir, "/blobs"}, context.temp_allocator)
	if alloc_err != nil {
		return false
	}
	store.destroy(&c.app.store)
	err := store.init(&c.app.store, blobs)
	if err != nil {
		fmt.eprintfln("opaste: popup: %v", err)
		return false
	}
	s := load_popup_settings()
	if settings != nil {
		settings^ = s
	}
	err = store.set_max_items(&c.app.store, config.history_limit(s))
	if err != nil {
		fmt.eprintfln("opaste: popup: %v", err)
		return false
	}
	err = store.load_index(&c.app.store, c.app.index_path)
	if err != nil {
		os_err, ok := err.(os.Error)
		if !ok || os_err != .Not_Exist {
			fmt.eprintfln("opaste: popup: %v", err)
			return false
		}
	}
	return true
}

// Runs the internal popup process until it closes or loses its clipboard selection.
@(require_results)
popup_main :: proc() -> Error {
	socket_type: i32
	_, socket_err := linux.getsockopt_base(linux.Fd(0), 1, .TYPE, &socket_type)
	if socket_err != nil || socket_type != i32(linux.Socket_Type.STREAM) {
		fmt.eprintln("opaste: popup requires a socket on stdin")
		return Daemon_Error.Popup_Failed
	}
	c: Popup_Child
	c.channel = 0
	c.running = true
	dir, found := data_dir(context.allocator)
	if !found {
		return Daemon_Error.No_Data_Dir
	}
	defer delete(dir)
	c.app.index_path = strings.concatenate({dir, "/index.bin"}, context.allocator) or_return
	defer delete(c.app.index_path)
	defer store.destroy(&c.app.store)
	token, _ := os.lookup_env("XDG_ACTIVATION_TOKEN", context.temp_allocator)
	c.app.activation_token_len = min(len(token), len(c.app.activation_token))
	copy(c.app.activation_token[:], transmute([]byte)token)
	c.epoll_fd = linux.epoll_create1({.FDCLOEXEC}) or_return
	defer _ = linux.close(c.epoll_fd)
	ev := linux.EPoll_Event {
		events = {.IN},
		data = {fd = c.channel},
	}
	linux.epoll_ctl(c.epoll_fd, .ADD, c.channel, &ev) or_return
	defer popup_worker_destroy(&c.worker)
	defer popup_release_window(&c.view, &c)
	show_err := popup_show(&c.view, &c, dir)
	if show_err != nil {
		if c.view.show_error != nil {
			fmt.eprintfln("opaste: popup: %v", c.view.show_error)
		} else {
			fmt.eprintfln("opaste: popup: %v", show_err)
		}
		return show_err
	}
	for c.running {
		events: [3]linux.EPoll_Event
		n, wait_err := linux.epoll_wait(c.epoll_fd, raw_data(events[:]), len(events), -1)
		if wait_err == .EINTR {
			continue
		}
		if wait_err != nil {
			return wait_err
		}
		for i in 0 ..< n {
			if events[i].data.fd == c.channel {
				popup_child_drain_channel(&c, dir)
			} else if events[i].data.fd == c.worker.fd {
				if popup_worker_collect(&c) {
					popup_draw(&c.view, &c)
				}
			} else if c.view.wait_registered && events[i].data.fd == c.view.registered_fd {
				popup_dispatch(&c.view, &c)
				if !c.view.shown && !gui.serving(&c.view.win) {
					c.running = false
				}
			}
		}
		free_all(context.temp_allocator)
	}
	if c.view.shown {
		popup_child_hide(&c.view, &c)
	}
	return nil
}

// Applies daemon messages while keeping a hidden clipboard owner alive.
@(private)
popup_child_drain_channel :: proc(c: ^Popup_Child, dir: string) {
	for c.running {
		header, _, ready, ok := popup_receive(c.channel, &c.input)
		if !ok {
			c.running = false
			break
		}
		if !ready {
			break
		}
		#partial switch header.kind {
		case .Hide:
			if c.view.shown {
				popup_child_hide(&c.view, c)
			}
			c.running = false
		case .Popup_Reload:
			if c.view.shown {
				if !popup_child_load(c, dir) {
					c.running = false
				} else {
					popup_refresh(&c.view, c)
				}
			}
		case:
			c.running = false
		}
	}
}
