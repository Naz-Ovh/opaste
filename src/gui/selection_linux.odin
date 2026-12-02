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

// Most MIME types one selection offers.
MAX_OFFERS :: 4
// One MIME type and its bytes offered for a copied entry.
Selection_Offer :: struct {
	mime: string,
	data: []byte,
}

// A nonblocking outgoing selection transfer.
Outgoing :: struct {
	fd:     linux.Fd,
	offset: int,
	offer:  int,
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

// Releases the selection's cloned offers.
@(private)
free_offers :: proc(w: ^Window) {
	for i in 0 ..< w.owned_count {
		delete(w.owned[i])
		delete(w.owned_mime[i], w.allocator)
		w.owned[i] = nil
		w.owned_mime[i] = ""
	}
	w.owned_count = 0
}

// Advertises a selection owned by the window connection.
@(require_results)
set_selection :: proc(w: ^Window, offers: []Selection_Offer) -> (err: Error) {
	if len(offers) == 0 {
		return Window_Error.No_Offers
	}
	if w.data_device_manager == 0 || w.seat == 0 {
		return Window_Error.Protocol_Missing
	}
	if w.last_serial == 0 {
		return Window_Error.No_Serial
	}
	new_mime: [MAX_OFFERS]string
	new_data: [MAX_OFFERS][dynamic]byte
	count := min(len(offers), MAX_OFFERS)
	defer {
		for i in 0 ..< count {
			delete(new_mime[i], w.allocator)
			delete(new_data[i])
		}
	}
	for i in 0 ..< count {
		new_mime[i] = strings.clone(offers[i].mime, w.allocator) or_return
		new_data[i] = make([dynamic]byte, w.allocator)
		_, err = append(&new_data[i], ..offers[i].data)
		if err != nil {
			return err
		}
	}
	if w.data_device == 0 {
		w.data_device, err = create_child(w, w.data_device_manager, WL_DATA_DEVICE_MANAGER_REQUEST_GET_DATA_DEVICE, w.seat)
		if err != nil {
			w.data_device = 0
			return err
		}
	}
	abort_sends(w)
	if w.source != 0 {
		_ = request_empty(w, w.source, WL_DATA_SOURCE_REQUEST_DESTROY)
		w.source = 0
	}
	free_offers(w)
	w.owned_mime, w.owned, w.owned_count = new_mime, new_data, count
	new_mime, new_data = {}, {}
	defer if err != nil {
		if w.source != 0 {
			_ = request_empty(w, w.source, WL_DATA_SOURCE_REQUEST_DESTROY)
			w.source = 0
		}
		free_offers(w)
	}
	w.source = create_child(w, w.data_device_manager, WL_DATA_DEVICE_MANAGER_REQUEST_CREATE_DATA_SOURCE, 0) or_return
	for i in 0 ..< w.owned_count {
		aliases, alias_count := mime_aliases(w.owned_mime[i])
		for alias in aliases[:alias_count] {
			offer_mime(w, alias) or_return
		}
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
	offer := -1
	for i in 0 ..< w.owned_count {
		aliases, count := mime_aliases(w.owned_mime[i])
		for alias in aliases[:count] {
			if mime == alias {
				offer = i
				break
			}
		}
		if offer >= 0 {
			break
		}
	}
	if mime != platform.OWNED_MIME && offer >= 0 {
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
					offer  = offer,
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
	for send.offset < len(w.owned[send.offer]) {
		n, e := linux.write(send.fd, w.owned[send.offer][send.offset:])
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
			free_offers(w)
		case:
		}
	}
	return nil
}
