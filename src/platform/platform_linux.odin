package platform

import "../wayland"
import "base:runtime"
import "core:bytes"
import "core:strings"
import "core:sys/linux"

// Linux data-control backend and owned transfer state.
Backend :: struct {
	conn:          wayland.Connection,
	epoll_fd:      linux.Fd,
	open:          bool,
	allocator:     runtime.Allocator,
	protocol:      Control_Protocol,
	registry:      u32,
	seat:          u32,
	seat_name:     u32,
	manager:       u32,
	manager_name:  u32,
	device:        u32,
	source:        u32,
	current_offer: u32,
	sources:       [MAX_SOURCES]u32,
	offers:        [MAX_OFFERS]Offer,
	incoming:      Incoming,
	sends:         [MAX_SENDS]Outgoing,
	owned:         [dynamic]byte,
	owned_mime:    string,
	blob:          [dynamic]byte,
	blob_reader:   bytes.Reader,
}

// Maps Wayland failures onto the platform contract.
@(private, require_results)
map_error :: proc(err: wayland.Error) -> Error {
	switch e in err {
	case nil:
		return nil
	case wayland.Wayland_Error:
		if e == .No_Display {
			return Platform_Error.No_Display
		}
		return Platform_Error.Connection_Lost
	case linux.Errno:
		return Platform_Error.Connection_Lost
	case runtime.Allocator_Error:
		return e
	}
	return nil
}

// Connects to the compositor and initializes the backend.
@(require_results)
init :: proc(b: ^Backend, allocator := context.allocator) -> Error {
	if err := wayland.connect(&b.conn, allocator); err != nil {
		return map_error(err)
	}
	return attach(b, allocator)
}

// Performs the startup registry roundtrip on an established connection.
@(private, require_results)
attach :: proc(b: ^Backend, allocator := context.allocator) -> (err: Error) {
	b.allocator = allocator
	defer if err != nil {
		destroy(b)
	}
	reg, re := wayland.get_registry(&b.conn)
	if re != nil {
		return map_error(re)
	}
	b.registry = reg
	callback, ce := wayland.sync(&b.conn)
	if ce != nil {
		return map_error(ce)
	}
	if e := wayland.flush(&b.conn); e != nil {
		return map_error(e)
	}
	done := false
	for !done {
		if e := wayland.wait_readable(&b.conn, INIT_TIMEOUT_MS); e != nil {
			return map_error(e)
		}
		_, e := wayland.read_events(&b.conn)
		if e != nil {
			return map_error(e)
		}
		for {
			ev, ok, ne := wayland.next_event(&b.conn)
			if ne != nil {
				return map_error(ne)
			}
			if !ok {
				break
			}
			if ev.object == callback && ev.opcode == wayland.CALLBACK_DONE {
				done = true
			} else if ev.object == b.registry && ev.opcode == wayland.REGISTRY_GLOBAL {
				g, ge := wayland.read_global(&ev)
				if ge != .None {
					return Platform_Error.Connection_Lost
				}
				if g.interface == "wl_seat" && b.seat_name == 0 {
					b.seat_name = g.name
				} else if g.interface == EXT_MANAGER && b.protocol != .Ext {
					b.manager_name = g.name
					b.protocol = .Ext
				} else if g.interface == WLR_MANAGER && b.protocol == .None {
					b.manager_name = g.name
					b.protocol = .Wlr
				}
			}
		}
	}
	if b.seat_name == 0 || b.protocol == .None {
		return Platform_Error.Protocol_Missing
	}
	b.seat, re = wayland.bind(&b.conn, b.registry, b.seat_name, "wl_seat", 1)
	if re != nil {
		return map_error(re)
	}
	manager_interface := WLR_MANAGER
	if b.protocol == .Ext {
		manager_interface = EXT_MANAGER
	}
	b.manager, re = wayland.bind(&b.conn, b.registry, b.manager_name, manager_interface, 1)
	if re != nil {
		return map_error(re)
	}
	b.device, re = wayland.new_id(&b.conn)
	if re != nil {
		return map_error(re)
	}
	m: wayland.Message
	wayland.message_begin(&m, b.manager, MANAGER_GET_DEVICE)
	wayland.put_new_id(&m, b.device)
	wayland.put_object(&m, b.seat)
	if e := wayland.send(&b.conn, &m); e != nil {
		return map_error(e)
	}
	if e := wayland.flush(&b.conn); e != nil {
		return map_error(e)
	}
	fd, ee := linux.epoll_create1({.FDCLOEXEC})
	if ee != nil {
		return Platform_Error.Connection_Lost
	}
	b.epoll_fd = fd
	b.open = true
	ev := linux.EPoll_Event {
		events = {.IN},
		data = {u64 = TAG_DISPLAY},
	}
	if linux.epoll_ctl(fd, .ADD, b.conn.fd, &ev) != nil {
		return Platform_Error.Connection_Lost
	}
	b.owned = make([dynamic]byte, allocator)
	b.incoming.buf = make([dynamic]byte, allocator)
	return nil
}

// Releases all backend resources.
destroy :: proc(b: ^Backend) {
	cancel_incoming(b)
	abort_sends(b)
	if b.open {
		_ = linux.close(b.epoll_fd)
	}
	wayland.close(&b.conn)
	delete(b.owned)
	delete(b.owned_mime, b.allocator)
	delete(b.blob)
	delete(b.incoming.buf)
	b^ = {}
}

// Returns the nested epoll descriptor.
@(require_results)
wait_handle :: proc(b: ^Backend) -> Wait_Handle {
	return Wait_Handle(uintptr(b.epoll_fd))
}

// Drains ready backend events without waiting.
@(require_results)
dispatch :: proc(b: ^Backend, events: ^[dynamic]Clipboard_Event) -> Error {
	delete(b.blob)
	b.blob = nil
	ready: [8]linux.EPoll_Event
	n, err := linux.epoll_wait(b.epoll_fd, raw_data(ready[:]), len(ready), 0)
	if err == .EINTR {
		return nil
	}
	if err != nil {
		return Platform_Error.Connection_Lost
	}
	for i in 0 ..< n {
		tag := ready[i].data.u64
		if tag == TAG_DISPLAY {
			_, re := wayland.read_events(&b.conn)
			if re != nil {
				return map_error(re)
			}
			for {
				ev, ok, ne := wayland.next_event(&b.conn)
				if ne != nil {
					return map_error(ne)
				}
				if !ok {
					break
				}
				if e := handle_event(b, &ev); e != nil {
					return e
				}
			}
		} else if tag == TAG_INCOMING {
			if e := read_incoming(b, events); e != nil {
				return e
			}
		} else if tag >= TAG_OUTGOING_BASE && tag < TAG_OUTGOING_BASE + MAX_SENDS {
			write_outgoing(b, int(tag - TAG_OUTGOING_BASE))
		}
	}
	return map_error(wayland.flush(&b.conn))
}

// Copies and advertises a new clipboard selection.
@(require_results)
set_clipboard :: proc(b: ^Backend, mime: string, data: []byte) -> Error {
	new_mime, ae := strings.clone(mime, b.allocator)
	if ae != nil {
		return ae
	}
	clear(&b.owned)
	if _, e := append(&b.owned, ..data); e != nil {
		delete(new_mime, b.allocator)
		return e
	}
	delete(b.owned_mime, b.allocator)
	b.owned_mime = new_mime
	abort_sends(b)
	if b.sources[MAX_SOURCES - 1] != 0 {
		if e := simple_request(b, b.sources[0], SOURCE_DESTROY); e != nil {
			return e
		}
		for i in 0 ..< MAX_SOURCES - 1 {
			b.sources[i] = b.sources[i + 1]
		}
		b.sources[MAX_SOURCES - 1] = 0
	}
	id, e := wayland.new_id(&b.conn)
	if e != nil {
		return map_error(e)
	}
	b.source = id
	for &source in b.sources {
		if source == 0 {
			source = id
			break
		}
	}
	m: wayland.Message
	wayland.message_begin(&m, b.manager, MANAGER_CREATE_SOURCE)
	wayland.put_new_id(&m, id)
	if se := wayland.send(&b.conn, &m); se != nil {
		return map_error(se)
	}
	aliases := [5]string{"text/plain;charset=utf-8", "text/plain", "UTF8_STRING", "TEXT", "STRING"}
	if mime == aliases[0] || mime == aliases[1] || mime == aliases[2] {
		for alias in aliases {
			if se := offer_source(b, alias); se != nil {
				return se
			}
		}
	} else if se := offer_source(b, mime); se != nil {
		return se
	}
	if se := offer_source(b, OWNED_MIME); se != nil {
		return se
	}
	wayland.message_begin(&m, b.device, DEVICE_SET_SELECTION)
	wayland.put_object(&m, id)
	if se := wayland.send(&b.conn, &m); se != nil {
		return map_error(se)
	}
	return map_error(wayland.flush(&b.conn))
}
