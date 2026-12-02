package platform

import "../wayland"
import "core:bytes"
import "core:strings"
import "core:sys/linux"

// Display readiness tag.
TAG_DISPLAY :: 1
// Incoming transfer readiness tag.
TAG_INCOMING :: 2
// First outgoing transfer readiness tag.
TAG_OUTGOING_BASE :: 16

// A nonblocking incoming selection transfer.
Incoming :: struct {
	fd:     linux.Fd,
	mime:   Mime_Kind,
	buf:    [dynamic]byte,
	active: bool,
}

// A nonblocking outgoing selection transfer.
Outgoing :: struct {
	fd:     linux.Fd,
	offset: int,
	active: bool,
}

// Cancels the active incoming transfer.
@(private)
cancel_incoming :: proc(b: ^Backend) {
	if b.incoming.active {
		_ = linux.epoll_ctl(b.epoll_fd, .DEL, b.incoming.fd, nil)
		_ = linux.close(b.incoming.fd)
		b.incoming.active = false
	}
	clear(&b.incoming.buf)
}

// Starts receiving a selection on a nonblocking pipe.
@(private, require_results)
start_incoming :: proc(b: ^Backend, id: u32, mime: Mime_Kind) -> Error {
	cancel_incoming(b)
	pipes: [2]linux.Fd
	if linux.pipe2(&pipes, {.NONBLOCK, .CLOEXEC}) != nil {
		return nil
	}
	m: wayland.Message
	names := MIME_NAMES
	wayland.message_begin(&m, id, OFFER_RECEIVE)
	wayland.put_string(&m, names[mime])
	if !wayland.put_fd(&m, i32(pipes[1])) {
		_ = linux.close(pipes[0])
		_ = linux.close(pipes[1])
		return Platform_Error.Connection_Lost
	}
	if e := wayland.send(&b.conn, &m); e != nil {
		_ = linux.close(pipes[0])
		return map_error(e)
	}
	if e := wayland.flush(&b.conn); e != nil {
		_ = linux.close(pipes[0])
		return map_error(e)
	}
	return begin_incoming(b, pipes[0], mime)
}

// Takes ownership of a descriptor and registers an incoming transfer.
@(private, require_results)
begin_incoming :: proc(b: ^Backend, fd: linux.Fd, mime: Mime_Kind) -> Error {
	cancel_incoming(b)
	ev := linux.EPoll_Event {
		events = {.IN},
		data = {u64 = TAG_INCOMING},
	}
	if linux.epoll_ctl(b.epoll_fd, .ADD, fd, &ev) != nil {
		_ = linux.close(fd)
		return nil
	}
	b.incoming.fd = fd
	b.incoming.mime = mime
	b.incoming.active = true
	return nil
}

// Drains the incoming pipe and emits a complete selection.
@(private, require_results)
read_incoming :: proc(b: ^Backend, events: ^[dynamic]Clipboard_Event) -> Error {
	if !b.incoming.active {
		return nil
	}
	chunk: [16 * 1024]byte
	for {
		n, e := linux.read(b.incoming.fd, chunk[:])
		if e == .EINTR {
			continue
		}
		if e == .EAGAIN {
			return nil
		}
		if e != nil || len(b.incoming.buf) + n > TRANSFER_MAX {
			cancel_incoming(b)
			return nil
		}
		if n == 0 {
			break
		}
		if _, ae := append(&b.incoming.buf, ..chunk[:n]); ae != nil {
			cancel_incoming(b)
			return ae
		}
	}
	kind := b.incoming.mime
	names := MIME_NAMES
	if kind == .Png && len(b.incoming.buf) > 0 {
		b.blob = b.incoming.buf
		b.incoming.buf = make([dynamic]byte, b.allocator)
		stream := bytes.reader_init(&b.blob_reader, b.blob[:])
		if _, e := append(
			events,
			Clipboard_Event(Blob_Copied{mime = names[kind], source = stream}),
		); e != nil {
			cancel_incoming(b)
			return e
		}
	} else if kind != .Png && len(b.incoming.buf) > 0 {
		text, e := strings.clone(string(b.incoming.buf[:]), context.temp_allocator)
		if e != nil {
			cancel_incoming(b)
			return e
		}
		if _, ae := append(events, Clipboard_Event(Text_Copied{mime = names[kind], text = text}));
		   ae != nil {
			cancel_incoming(b)
			return ae
		}
	}
	cancel_incoming(b)
	return nil
}

// Closes one outgoing transfer.
@(private)
close_send :: proc(b: ^Backend, slot: int) {
	if b.sends[slot].active {
		_ = linux.epoll_ctl(b.epoll_fd, .DEL, b.sends[slot].fd, nil)
		_ = linux.close(b.sends[slot].fd)
		b.sends[slot] = {}
	}
}

// Cancels all outgoing transfers.
@(private)
abort_sends :: proc(b: ^Backend) {
	for i in 0 ..< MAX_SENDS {
		close_send(b, i)
	}
}

// Registers a source send descriptor for nonblocking writes.
@(private)
start_outgoing :: proc(b: ^Backend, fd: linux.Fd, mime: string) {
	if mime != OWNED_MIME {
		for i in 0 ..< MAX_SENDS {
			if !b.sends[i].active {
				flags, e := linux.fcntl_getfl(fd, .GETFL)
				if e != nil {
					break
				}
				flags += {.NONBLOCK}
				if linux.fcntl_setfl(fd, .SETFL, flags) != nil {
					break
				}
				ev := linux.EPoll_Event {
					events = {.OUT},
					data = {u64 = TAG_OUTGOING_BASE + u64(i)},
				}
				if linux.epoll_ctl(b.epoll_fd, .ADD, fd, &ev) != nil {
					break
				}
				b.sends[i] = {
					fd     = fd,
					active = true,
				}
				return
			}
		}
	}
	_ = linux.close(fd)
}

// Writes available owned data to an outgoing pipe.
// The host process must ignore SIGPIPE; a closed reader then yields EPIPE.
@(private)
write_outgoing :: proc(b: ^Backend, slot: int) {
	send := &b.sends[slot]
	if !send.active {
		return
	}
	for send.offset < len(b.owned) {
		n, e := linux.write(send.fd, b.owned[send.offset:])
		if e == .EINTR {
			continue
		}
		if e == .EAGAIN {
			return
		}
		if e != nil || n == 0 {
			close_send(b, slot)
			return
		}
		send.offset += n
	}
	close_send(b, slot)
}
