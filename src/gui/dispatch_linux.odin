package gui

import "../wayland"
import "core:sys/linux"

// Reads an unsigned wire argument and converts its error.
@(private, require_results)
arg_uint :: proc(ev: ^wayland.Event) -> (u32, Error) {
	value, err := wayland.read_uint(&ev.args)
	if err != .None {
		return 0, wayland.Error(err)
	}
	return value, nil
}

// Reads a signed wire argument and converts its error.
@(private, require_results)
arg_int :: proc(ev: ^wayland.Event) -> (i32, Error) {
	value, err := wayland.read_int(&ev.args)
	if err != .None {
		return 0, wayland.Error(err)
	}
	return value, nil
}

// Reads an object wire argument and converts its error.
@(private, require_results)
arg_object :: proc(ev: ^wayland.Event) -> (u32, Error) {
	value, err := wayland.read_object(&ev.args)
	if err != .None {
		return 0, wayland.Error(err)
	}
	return value, nil
}

// Drains ready display and repeat events without waiting.
@(require_results)
dispatch :: proc(w: ^Window, events: ^[dynamic]Event) -> (err: Error) {
	if !w.conn.open {
		return Window_Error.Closed
	}
	ready: [8]linux.EPoll_Event
	n, e := linux.epoll_wait(w.epoll_fd, raw_data(ready[:]), len(ready), 0)
	if e != nil && e != .EINTR {
		return e
	}
	for i in 0 ..< n {
		tag := ready[i].data.u64
		if tag == TAG_DISPLAY {
			_, re := wayland.read_events(&w.conn)
			if re != nil {
				return re
			}
			for {
				ev, ok, ee := wayland.next_event(&w.conn)
				if ee != nil {
					return ee
				}
				if !ok {
					break
				}
				handle_event(w, &ev, events) or_return
			}
		} else if tag == TAG_REPEAT {
			read_repeat(w, events) or_return
		} else if tag >= TAG_OUTGOING_BASE && tag < TAG_OUTGOING_BASE + MAX_SENDS {
			write_outgoing(w, int(tag - TAG_OUTGOING_BASE))
		}
	}
	if w.queued_frame {
		append(events, Frame{}) or_return
		w.queued_frame = false
	}
	return wayland.flush(&w.conn)
}

// Handles surface, frame, role, and input protocol events.
@(private, require_results)
handle_event :: proc(w: ^Window, ev: ^wayland.Event, events: ^[dynamic]Event) -> (err: Error) {
	if ev.object == w.wm_base && ev.opcode == XDG_WM_BASE_EVENT_PING {
		serial := arg_uint(ev) or_return
		return request_uint(w, w.wm_base, XDG_WM_BASE_REQUEST_PONG, serial)
	}
	if ev.object == w.toplevel && w.toplevel != 0 && ev.opcode == XDG_TOPLEVEL_EVENT_CONFIGURE_BOUNDS {
		width := arg_int(ev) or_return
		height := arg_int(ev) or_return
		if width > 0 && height > 0 {
			w.bounds_width, w.bounds_height = width, height
		}
		return nil
	}
	if ev.object == w.role && ev.opcode == 0 {
		serial := arg_uint(ev) or_return
		width, height: u32
		if w.layer_shell != 0 {
			width = arg_uint(ev) or_return
			height = arg_uint(ev) or_return
		}
		opcode := u16(XDG_SURFACE_REQUEST_ACK_CONFIGURE)
		if w.layer_shell != 0 {
			opcode = ZWLR_LAYER_SURFACE_V1_REQUEST_ACK_CONFIGURE
		}
		request_uint(w, w.role, opcode, serial) or_return
		if !w.configured {
			if w.layer_shell != 0 {
				w.bounds_height = i32(height)
				w.bounds_width = 0
				w.height = i32(height)
				if width > 0 {
					w.width = i32(width)
				}
				w.requested_width, w.requested_height = w.width, w.height
			}
			w.configured = true
			create_buffers(w) or_return
		} else if w.layer_shell != 0 && w.resize_pending {
			w.width, w.height = w.requested_width, w.requested_height
			if width > 0 {
				w.width = i32(width)
			}
			if height > 0 {
				w.height = i32(height)
			}
			w.resize_pending = false
			create_buffers(w) or_return
			if w.frame_pending {
				w.frame_wanted = true
			} else {
				w.queued_frame = true
			}
		}
		return nil
	}
	if (ev.object == w.role &&
		   w.layer_shell != 0 &&
		   ev.opcode == ZWLR_LAYER_SURFACE_V1_EVENT_CLOSED) ||
	   (ev.object == w.toplevel && w.toplevel != 0 && ev.opcode == XDG_TOPLEVEL_EVENT_CLOSE) {
		w.closed = true
		append(events, Closed{}) or_return
		return nil
	}
	if ev.object == w.fractional &&
	   w.fractional != 0 &&
	   ev.opcode == WP_FRACTIONAL_SCALE_V1_EVENT_PREFERRED_SCALE {
		scale := arg_uint(ev) or_return
		if scale > 0 && scale != w.scale {
			w.scale = scale
			if w.configured && !w.resize_pending {
				create_buffers(w) or_return
				if w.frame_pending {
					w.frame_wanted = true
				} else {
					w.queued_frame = true
				}
			}
		}
		return nil
	}
	if ev.object == w.surface &&
	   ev.opcode == WL_SURFACE_EVENT_PREFERRED_BUFFER_SCALE &&
	   w.fractional == 0 {
		scale := arg_int(ev) or_return
		if scale > 0 && scale <= 100 && u32(scale) * 120 != w.scale {
			w.scale = u32(scale) * 120
			if w.configured && !w.resize_pending {
				create_buffers(w) or_return
				if w.frame_pending {
					w.frame_wanted = true
				} else {
					w.queued_frame = true
				}
			}
		}
		return nil
	}
	if ev.object == w.callback && w.callback != 0 && ev.opcode == WL_CALLBACK_EVENT_DONE {
		w.callback = 0
		w.frame_pending = false
		if w.frame_wanted {
			w.queued_frame = true
			w.frame_wanted = false
		}
		return nil
	}
	for id, i in w.buffers {
		if id != 0 && ev.object == id && ev.opcode == WL_BUFFER_EVENT_RELEASE {
			w.busy[i] = false
			if w.frame_wanted && !w.frame_pending {
				w.queued_frame = true
				w.frame_wanted = false
			}
			return nil
		}
	}
	handle_selection(w, ev) or_return
	return handle_input(w, ev, events)
}
