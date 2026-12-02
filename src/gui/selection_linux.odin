package gui

import "../platform"
import "../wayland"
import "core:strings"
import "core:sys/linux"

// Readiness tags for the display, timer, and outgoing transfers.
TAG_DISPLAY :: 1
TAG_REPEAT :: 2
TAG_OUTGOING_BASE :: 16
MAX_SENDS :: 4

// A nonblocking outgoing selection transfer.
Outgoing :: struct {
	fd:     linux.Fd,
	offset: int,
	active: bool,
}

// Returns the MIME types advertised for a selection.
mime_aliases :: proc(mime: string) -> (aliases: [5]string, count: int) {
	if mime == "text/plain;charset=utf-8" || mime == "text/plain" || mime == "UTF8_STRING" {
		return {"text/plain;charset=utf-8", "text/plain", "UTF8_STRING", "TEXT", "STRING"}, 5
	}
	aliases[0] = mime
	return aliases, 1
}

// Returns whether this window owns a live selection source.
serving :: proc(w: ^Window) -> bool {
	return w.source != 0
}

// Advertises a selection owned by the window connection.
@(require_results)
set_selection :: proc(w: ^Window, mime: string, data: []byte) -> (err: Error) {
	if w.data_device_manager == 0 || w.seat == 0 {
		return Window_Error.Protocol_Missing
	}
	if w.last_serial == 0 {
		return Window_Error.No_Serial
	}
	new_mime := strings.clone(mime, w.allocator) or_return
	new_data := make([dynamic]byte, w.allocator)
	if _, e := append(&new_data, ..data); e != nil {
		delete(new_mime, w.allocator)
		delete(new_data)
		return e
	}
	if w.data_device == 0 {
		w.data_device, err = create_child(
			w,
			w.data_device_manager,
			WL_DATA_DEVICE_MANAGER_REQUEST_GET_DATA_DEVICE,
			w.seat,
		)
		if err != nil {
			w.data_device = 0
			delete(new_mime, w.allocator)
			delete(new_data)
			return err
		}
	}
	abort_sends(w)
	if w.source != 0 {
		_ = request_empty(w, w.source, WL_DATA_SOURCE_REQUEST_DESTROY)
		w.source = 0
	}
	delete(w.owned)
	delete(w.owned_mime, w.allocator)
	w.owned = new_data
	w.owned_mime = new_mime
	defer if err != nil {
		if w.source != 0 {
			_ = request_empty(w, w.source, WL_DATA_SOURCE_REQUEST_DESTROY)
			w.source = 0
		}
		delete(w.owned)
		w.owned = nil
		delete(w.owned_mime, w.allocator)
		w.owned_mime = ""
	}
	w.source = create_child(
		w,
		w.data_device_manager,
		WL_DATA_DEVICE_MANAGER_REQUEST_CREATE_DATA_SOURCE,
		0,
	) or_return
	aliases, count := mime_aliases(w.owned_mime)
	for alias in aliases[:count] {
		offer_mime(w, alias) or_return
	}
	offer_mime(w, platform.OWNED_MIME) or_return
	m: wayland.Message
	wayland.message_begin(&m, w.data_device, WL_DATA_DEVICE_REQUEST_SET_SELECTION)
	wayland.put_object(&m, w.source)
	wayland.put_uint(&m, w.last_serial)
	wayland.send(&w.conn, &m) or_return
	return wayland.flush(&w.conn)
}

// Offers one MIME type on the live source.
@(private, require_results)
offer_mime :: proc(w: ^Window, mime: string) -> Error {
	m: wayland.Message
	wayland.message_begin(&m, w.source, WL_DATA_SOURCE_REQUEST_OFFER)
	wayland.put_string(&m, mime)
	return wayland.send(&w.conn, &m)
}

// Closes one active transfer.
@(private)
close_send :: proc(w: ^Window, slot: int) {
	if w.sends[slot].active {
		_ = linux.epoll_ctl(w.epoll_fd, .DEL, w.sends[slot].fd, nil)
		_ = linux.close(w.sends[slot].fd)
		w.sends[slot] = {}
	}
}

// Cancels all outgoing transfers.
@(private)
abort_sends :: proc(w: ^Window) {
	for i in 0 ..< MAX_SENDS {
		close_send(w, i)
	}
}

// Takes and registers an outgoing descriptor.
@(private)
start_outgoing :: proc(w: ^Window, fd: linux.Fd, mime: string) {
	if mime != platform.OWNED_MIME {
		for i in 0 ..< MAX_SENDS {
			if !w.sends[i].active {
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
				if linux.epoll_ctl(w.epoll_fd, .ADD, fd, &ev) != nil {
					break
				}
				w.sends[i] = {
					fd     = fd,
					active = true,
				}
				return
			}
		}
	}
	_ = linux.close(fd)
}

// Writes available bytes; the daemon ignores SIGPIPE, so a closed reader yields EPIPE.
@(private)
write_outgoing :: proc(w: ^Window, slot: int) {
	send := &w.sends[slot]
	if !send.active {
		return
	}
	for send.offset < len(w.owned) {
		n, e := linux.write(send.fd, w.owned[send.offset:])
		if e == .EINTR {
			continue
		}
		if e == .EAGAIN {
			return
		}
		if e != nil || n == 0 {
			close_send(w, slot)
			return
		}
		send.offset += n
	}
	close_send(w, slot)
}

// Handles selection source and data-device events.
@(private, require_results)
handle_selection :: proc(w: ^Window, ev: ^wayland.Event) -> Error {
	if w.data_device != 0 &&
	   ev.object == w.data_device &&
	   ev.opcode == WL_DATA_DEVICE_EVENT_DATA_OFFER {
		id, e := wayland.read_new_id(&ev.args)
		if e != .None {
			return wayland.Error(e)
		}
		return request_empty(w, id, WL_DATA_OFFER_REQUEST_DESTROY)
	}
	if w.source != 0 && ev.object == w.source {
		switch ev.opcode {
		case WL_DATA_SOURCE_EVENT_SEND:
			mime, e := wayland.read_string(&ev.args)
			if e != .None {
				return wayland.Error(e)
			}
			fd := wayland.take_fd(&w.conn) or_return
			start_outgoing(w, fd, mime)
		case WL_DATA_SOURCE_EVENT_CANCELLED:
			abort_sends(w)
			request_empty(w, w.source, WL_DATA_SOURCE_REQUEST_DESTROY) or_return
			w.source = 0
			delete(w.owned)
			w.owned = nil
			delete(w.owned_mime, w.allocator)
			w.owned_mime = ""
		case:
		}
	}
	return nil
}
