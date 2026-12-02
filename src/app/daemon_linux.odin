package app

import "core:fmt"
import "core:sys/linux"
import "../ipc"

// Maximum number of events returned per wakeup.
MAX_EVENTS :: 8

// Daemon owns the listener, epoll set, and blocked signal mask while open.
Daemon :: struct {
	app:       App,
	server:    ipc.Server,
	epoll_fd:  linux.Fd,
	signal_fd: linux.Fd,
	old_mask:  linux.Sig_Set,
	open:      bool,
}

// Opens all daemon resources, rolling back on failure.
@(require_results)
daemon_open :: proc(d: ^Daemon, addr: linux.Sock_Addr_Un) -> (err: ipc.Error) {
	mask: linux.Sig_Set
	mask[0] = (uint(1) << (uint(linux.Signal.SIGINT) - 1)) | (uint(1) << (uint(linux.Signal.SIGTERM) - 1))
	old_mask: linux.Sig_Set
	mask_err := linux.rt_sigprocmask(.SIG_BLOCK, &mask, &old_mask)
	if mask_err != nil { return mask_err }
	defer if err != nil { _ = linux.rt_sigprocmask(.SIG_SETMASK, &old_mask, nil) }
	signal_fd, signal_err := signalfd(&mask, SFD_NONBLOCK | SFD_CLOEXEC)
	if signal_err != nil { return signal_err }
	defer if err != nil { _ = linux.close(signal_fd) }
	server: ipc.Server
	ipc.listen(&server, addr) or_return
	defer if err != nil { ipc.close_server(&server) }
	epoll_fd, epoll_err := linux.epoll_create1({.FDCLOEXEC})
	if epoll_err != nil { return epoll_err }
	defer if err != nil { _ = linux.close(epoll_fd) }
	ev := linux.EPoll_Event{events = {.IN}, data = {fd = server.fd}}
	if ctl_err := linux.epoll_ctl(epoll_fd, .ADD, server.fd, &ev); ctl_err != nil { return ctl_err }
	ev = linux.EPoll_Event{events = {.IN}, data = {fd = signal_fd}}
	if ctl_err := linux.epoll_ctl(epoll_fd, .ADD, signal_fd, &ev); ctl_err != nil { return ctl_err }
	d^ = {server = server, epoll_fd = epoll_fd, signal_fd = signal_fd, old_mask = old_mask, open = true}
	return nil
}

// Closes daemon resources and restores the previous signal mask.
daemon_close :: proc(d: ^Daemon) {
	if d.open {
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
		if err == .EINTR { continue }
		if err == .EAGAIN { return nil }
		if err != nil { return err }
		d.app.quit = true
	}
}

// Serves one request, logging errors without stopping the daemon.
@(private)
serve_connection :: proc(d: ^Daemon, conn: linux.Fd) {
	defer _ = linux.close(conn)
	header, _, err := ipc.read_request(conn, context.temp_allocator)
	if err != nil {
		if socket_err, ok := err.(ipc.Socket_Error); ok && socket_err == .Peer_Closed {
			return
		}
		fmt.eprintfln("opaste: dropped request: %v", err)
		return
	}
	if handle_command(&d.app, header.kind) {
		if write_err := ipc.write_status(conn, status_info(&d.app, u32(linux.getpid()))); write_err != nil {
			fmt.eprintfln("opaste: dropped request: %v", write_err)
		}
	}
}

// Processes one blocking epoll wakeup.
@(require_results)
daemon_step :: proc(d: ^Daemon) -> ipc.Error {
	defer free_all(context.temp_allocator)
	events: [MAX_EVENTS]linux.EPoll_Event
	n, err := linux.epoll_wait(d.epoll_fd, raw_data(events[:]), MAX_EVENTS, -1)
	if err == .EINTR { return nil }
	if err != nil { return err }
	for i in 0 ..< n {
		if events[i].data.fd == d.signal_fd {
			drain_signals(d) or_return
		} else if events[i].data.fd == d.server.fd {
			for {
				conn, ready, accept_err := ipc.accept(&d.server)
				if accept_err != nil {
					fmt.eprintfln("opaste: dropped request: %v", accept_err)
					break
				}
				if !ready { break }
				serve_connection(d, conn)
			}
		}
	}
	return nil
}

// Runs the daemon until a quit command or signal arrives.
@(require_results)
run_daemon :: proc(addr: linux.Sock_Addr_Un) -> ipc.Error {
	d: Daemon
	daemon_open(&d, addr) or_return
	defer daemon_close(&d)
	for !d.app.quit {
		daemon_step(&d) or_return
	}
	return nil
}
