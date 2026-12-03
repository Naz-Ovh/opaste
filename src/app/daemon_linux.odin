package app

import "../config"
import "../ipc"
import "../platform"
import "../store"
import "base:runtime"
import "core:bytes"
import "core:fmt"
import "core:mem"
import vmem "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:time"

// Maximum number of events returned per wakeup.
MAX_EVENTS :: 8

// Size of the daemon's resident scratch block; it bounds idle temp memory.
SCRATCH_BLOCK_SIZE :: 64 * mem.Kilobyte

// Configuration for daemon startup.
Daemon_Config :: struct {
	addr:     linux.Sock_Addr_Un,
	data_dir: string,
	capture:  bool,
}

// Failures that can stop the daemon.
Error :: union #shared_nil {
	Daemon_Error,
	ipc.Socket_Error,
	ipc.Frame_Error,
	linux.Errno,
	runtime.Allocator_Error,
	os.Error,
}

// Converts an IPC failure to a daemon failure.
@(private)
@(require_results)
from_ipc :: proc(err: ipc.Error) -> Error {
	switch value in err {
	case ipc.Socket_Error:
		return value
	case ipc.Frame_Error:
		return value
	case linux.Errno:
		return value
	case runtime.Allocator_Error:
		return value
	case os.Error:
		return value
	case nil:
		return nil
	}
	return nil
}

// Daemon owns the listener, epoll set, and blocked signal mask while open.
Daemon :: struct {
	app:       App,
	settings:  config.Settings,
	host:      Popup_Host,
	backend:   platform.Backend,
	capture:   bool,
	old_pipe:  linux.Sig_Action,
	server:    ipc.Server,
	epoll_fd:  linux.Fd,
	signal_fd: linux.Fd,
	old_mask:  linux.Sig_Set,
	open:      bool,
}

// Opens all daemon resources, rolling back on failure.
@(require_results)
daemon_open :: proc(d: ^Daemon, cfg: Daemon_Config) -> (err: Error) {
	mask: linux.Sig_Set
	mask[0] =
		(uint(1) << (uint(linux.Signal.SIGINT) - 1)) |
		(uint(1) << (uint(linux.Signal.SIGTERM) - 1))
	old_mask: linux.Sig_Set
	mask_err := linux.rt_sigprocmask(.SIG_BLOCK, &mask, &old_mask)
	if mask_err != nil {
		return mask_err
	}
	defer if err != nil {
		_ = linux.rt_sigprocmask(.SIG_SETMASK, &old_mask, nil)
	}
	signal_fd, signal_err := signalfd(&mask, SFD_NONBLOCK | SFD_CLOEXEC)
	if signal_err != nil {
		return signal_err
	}
	defer if err != nil {
		_ = linux.close(signal_fd)
	}
	server: ipc.Server
	listen_err := ipc.listen(&server, cfg.addr)
	if listen_err != nil {
		return from_ipc(listen_err)
	}
	defer if err != nil {
		ipc.close_server(&server)
	}
	epoll_fd, epoll_err := linux.epoll_create1({.FDCLOEXEC})
	if epoll_err != nil {
		return epoll_err
	}
	defer if err != nil {
		_ = linux.close(epoll_fd)
	}
	ev := linux.EPoll_Event {
		events = {.IN},
		data = {fd = server.fd},
	}
	server_ctl_err := linux.epoll_ctl(epoll_fd, .ADD, server.fd, &ev)
	if server_ctl_err != nil {
		return server_ctl_err
	}
	ev = linux.EPoll_Event {
		events = {.IN},
		data = {fd = signal_fd},
	}
	signal_ctl_err := linux.epoll_ctl(epoll_fd, .ADD, signal_fd, &ev)
	if signal_ctl_err != nil {
		return signal_ctl_err
	}
	ignore := linux.Sig_Action {
		special = .SIG_IGN,
	}
	old_pipe: linux.Sig_Action
	pipe_err := linux.rt_sigaction(.SIGPIPE, &ignore, &old_pipe)
	if pipe_err != nil {
		return pipe_err
	}
	defer if err != nil {
		_ = linux.rt_sigaction(.SIGPIPE, &old_pipe, nil)
	}
	blob_dir, alloc_err := strings.concatenate({cfg.data_dir, "/blobs"}, context.temp_allocator)
	if alloc_err != nil {
		return alloc_err
	}
	store_err := store.init(&d.app.store, blob_dir)
	if store_err != nil {
		fmt.eprintfln("opaste: cannot open history in %s: %v", cfg.data_dir, store_err)
		return Daemon_Error.Store_Failed
	}
	defer if err != nil {
		store.destroy(&d.app.store)
	}
	d.settings = load_popup_settings()
	if limit_err := store.set_max_items(&d.app.store, config.history_limit(d.settings));
	   limit_err != nil {
		fmt.eprintfln("opaste: history limit: %v", limit_err)
		return Daemon_Error.Store_Failed
	}
	d.app.index_path, alloc_err = strings.concatenate(
		{cfg.data_dir, "/index.bin"},
		context.allocator,
	)
	if alloc_err != nil {
		return alloc_err
	}
	defer if err != nil {
		delete(d.app.index_path)
	}
	migrated: bool
	load_err := store.load_index(&d.app.store, d.app.index_path, &migrated)
	if load_err != nil {
		os_err, ok := load_err.(os.Error)
		if !ok || os_err != .Not_Exist {
			fmt.eprintfln("opaste: history index unreadable, starting empty: %v", load_err)
		}
	} else if migrated {
		if save_err := store.save_index(&d.app.store, d.app.index_path); save_err != nil {
			fmt.eprintfln("opaste: could not save migrated history: %v", save_err)
		}
	}
	d.app.history = true
	if cfg.capture {
		capture_err := platform.init(&d.backend)
		platform_err, ok := capture_err.(platform.Platform_Error)
		if ok && platform_err == .Protocol_Missing {
			dir, found := gnome_extension_dir(context.temp_allocator)
			installed := false
			if found {
				path, path_err := os.join_path({dir, "metadata.json"}, context.temp_allocator)
				if path_err != nil {
					return path_err
				}
				info, stat_err := os.stat(path, context.temp_allocator)
				if stat_err == nil {
					os.file_info_delete(info, context.temp_allocator)
					installed = true
				}
			}
			if installed {
				fmt.eprintln("opaste: clipboard capture through the opaste GNOME extension")
			} else {
				fmt.eprintln(
					"opaste: clipboard capture unavailable: Protocol_Missing; on GNOME run 'opaste gnome setup', then log out and back in",
				)
			}
		} else if capture_err != nil {
			fmt.eprintfln("opaste: clipboard capture unavailable: %v", capture_err)
		}
		if capture_err == nil {
			defer if err != nil {
				platform.destroy(&d.backend)
			}
			fd := linux.Fd(platform.wait_handle(&d.backend))
			ev = linux.EPoll_Event {
				events = {.IN},
				data = {fd = fd},
			}
			ctl_err := linux.epoll_ctl(epoll_fd, .ADD, fd, &ev)
			if ctl_err != nil {
				return ctl_err
			}
			d.capture = true
		}
	}
	d.server = server
	d.epoll_fd = epoll_fd
	d.signal_fd = signal_fd
	d.old_mask = old_mask
	d.old_pipe = old_pipe
	d.open = true
	return nil
}

// Closes daemon resources and restores the previous signal mask.
daemon_close :: proc(d: ^Daemon) {
	if d.open {
		popup_host_close(d)
		platform.destroy(&d.backend)
		store.destroy(&d.app.store)
		delete(d.app.index_path)
		_ = linux.rt_sigaction(.SIGPIPE, &d.old_pipe, nil)
		_ = linux.close(d.epoll_fd)
		_ = linux.close(d.signal_fd)
		ipc.close_server(&d.server)
		_ = linux.rt_sigprocmask(.SIG_SETMASK, &d.old_mask, nil)
	}
	d^ = {}
}

// Reads all pending signals.
@(private)
@(require_results)
drain_signals :: proc(d: ^Daemon) -> ipc.Error {
	buf: [SIGNALFD_SIGINFO_SIZE]byte
	for {
		_, err := linux.read(d.signal_fd, buf[:])
		if err == .EINTR {
			continue
		}
		if err == .EAGAIN {
			return nil
		}
		if err != nil {
			return err
		}
		d.app.quit = true
	}
}

// Serves one request, logging errors without stopping the daemon.
@(private)
serve_connection :: proc(d: ^Daemon, conn: linux.Fd) {
	defer _ = linux.close(conn)
	header, payload, err := ipc.read_request(conn, context.temp_allocator)
	if err != nil {
		socket_err, ok := err.(ipc.Socket_Error)
		if ok && socket_err == .Peer_Closed {
			return
		}
		fmt.eprintfln("opaste: dropped request: %v", err)
		return
	}
	if header.kind == .Push_Clipboard {
		push, decode_err := ipc.decode_push(payload)
		if decode_err != .None {
			fmt.eprintfln("opaste: dropped request: %v", decode_err)
			return
		}
		reader: bytes.Reader
		event, ok := push_event(push, &reader)
		if ok {
			clip_err := handle_clipboard(&d.app, event, time.time_to_unix(time.now()))
			if clip_err != nil {
				fmt.eprintfln("opaste: dropped clipboard item: %v", clip_err)
			} else {
				popup_host_reload(d)
			}
		}
		return
	}
	if header.kind == .Toggle {
		// Repeated shortcuts during startup share the pending open.
		if d.app.popup_visible && !d.host.active.ready {
			return
		}
		token_err := ipc.validate_token(payload)
		if token_err != .None {
			fmt.eprintfln("opaste: dropped request: %v", token_err)
			return
		}
		copy(d.app.activation_token[:], payload)
		d.app.activation_token_len = len(payload)
	}
	if handle_command(&d.app, header.kind) {
		write_err := ipc.write_status(conn, status_info(&d.app, u32(linux.getpid())))
		if write_err != nil {
			fmt.eprintfln("opaste: dropped request: %v", write_err)
		}
	}
}

// Processes one blocking epoll wakeup.
@(require_results)
daemon_step :: proc(d: ^Daemon) -> Error {
	defer free_all(context.temp_allocator)
	events: [MAX_EVENTS]linux.EPoll_Event
	n, err := linux.epoll_wait(d.epoll_fd, raw_data(events[:]), MAX_EVENTS, -1)
	if err == .EINTR {
		return nil
	}
	if err != nil {
		return err
	}
	for i in 0 ..< n {
		if events[i].data.fd == d.signal_fd {
			signal_err := drain_signals(d)
			if signal_err != nil {
				return from_ipc(signal_err)
			}
		} else if d.capture && events[i].data.fd == linux.Fd(platform.wait_handle(&d.backend)) {
			clipboard_events := make([dynamic]platform.Clipboard_Event, context.temp_allocator)
			defer delete(clipboard_events)
			dispatch_err := platform.dispatch(&d.backend, &clipboard_events)
			if dispatch_err != nil {
				fmt.eprintfln("opaste: clipboard capture stopped: %v", dispatch_err)
				_ = linux.epoll_ctl(d.epoll_fd, .DEL, events[i].data.fd, nil)
				platform.destroy(&d.backend)
				d.capture = false
			} else {
				for event in clipboard_events {
					clip_err := handle_clipboard(&d.app, event, time.time_to_unix(time.now()))
					if clip_err != nil {
						fmt.eprintfln("opaste: dropped clipboard item: %v", clip_err)
					} else {
						popup_host_reload(d)
					}
				}
			}
		} else if popup_host_event(d, events[i].data.fd) {
		} else if events[i].data.fd == d.server.fd {
			for {
				conn, ready, accept_err := ipc.accept(&d.server)
				if accept_err != nil {
					fmt.eprintfln("opaste: dropped request: %v", accept_err)
					break
				}
				if !ready {
					break
				}
				serve_connection(d, conn)
			}
		}
	}
	if d.app.popup_visible && !d.host.active.used {
		show_err := popup_host_spawn(d)
		if show_err != nil {
			fmt.eprintfln("opaste: popup: %v", show_err)
			d.app.popup_visible = false
		}
	} else if !d.app.popup_visible && d.host.active.used {
		if !popup_send_command(d.host.active.channel, .Hide) {
			popup_host_kill(d, &d.host.active)
		} else {
			d.host.active.ready = false
			d.app.popup_visible = true
		}
	}
	return nil
}

// Runs the daemon until a quit command or signal arrives.
@(require_results)
run_daemon :: proc(cfg: Daemon_Config) -> Error {
	// Larger requests get their own block, which free_all unmaps after the wakeup.
	scratch: vmem.Arena
	vmem.arena_init_growing(&scratch, SCRATCH_BLOCK_SIZE) or_return
	defer vmem.arena_destroy(&scratch)
	context.temp_allocator = vmem.arena_allocator(&scratch)
	d: Daemon
	daemon_open(&d, cfg) or_return
	defer daemon_close(&d)
	for !d.app.quit {
		daemon_step(&d) or_return
	}
	return nil
}
