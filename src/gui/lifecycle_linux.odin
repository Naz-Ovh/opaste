package gui

import "../wayland"
import "../xkb"
import "core:sys/linux"

// Creates the selected surface role and sets its properties.
@(private, require_results)
create_role :: proc(w: ^Window, cfg: Config) -> Error {
	m: wayland.Message
	if w.layer_shell != 0 {
		w.role = wayland.new_id(&w.conn) or_return
		wayland.message_begin(&m, w.layer_shell, ZWLR_LAYER_SHELL_V1_REQUEST_GET_LAYER_SURFACE)
		wayland.put_new_id(&m, w.role)
		wayland.put_object(&m, w.surface)
		wayland.put_object(&m, 0)
		wayland.put_uint(&m, LAYER_OVERLAY)
		wayland.put_string(&m, "opaste")
		wayland.send(&w.conn, &m) or_return
		request_uint(w, w.role, ZWLR_LAYER_SURFACE_V1_REQUEST_SET_ANCHOR, LAYER_ANCHOR_TOP | LAYER_ANCHOR_BOTTOM) or_return
		request_pair(
			w,
			w.role,
			ZWLR_LAYER_SURFACE_V1_REQUEST_SET_SIZE,
			cfg.width,
			0,
		) or_return
		request_uint(
			w,
			w.role,
			ZWLR_LAYER_SURFACE_V1_REQUEST_SET_KEYBOARD_INTERACTIVITY,
			KEYBOARD_INTERACTIVITY_EXCLUSIVE,
		) or_return
	} else {
		w.role = create_child(
			w,
			w.wm_base,
			XDG_WM_BASE_REQUEST_GET_XDG_SURFACE,
			w.surface,
		) or_return
		w.toplevel = create_child(w, w.role, XDG_SURFACE_REQUEST_GET_TOPLEVEL, 0) or_return
		wayland.message_begin(&m, w.toplevel, XDG_TOPLEVEL_REQUEST_SET_TITLE)
		wayland.put_string(&m, cfg.title)
		wayland.send(&w.conn, &m) or_return
		wayland.message_begin(&m, w.toplevel, XDG_TOPLEVEL_REQUEST_SET_APP_ID)
		wayland.put_string(&m, cfg.app_id)
		wayland.send(&w.conn, &m) or_return
		request_pair(
			w,
			w.toplevel,
			XDG_TOPLEVEL_REQUEST_SET_MIN_SIZE,
			cfg.width,
			cfg.height,
		) or_return
		request_pair(
			w,
			w.toplevel,
			XDG_TOPLEVEL_REQUEST_SET_MAX_SIZE,
			cfg.width,
			cfg.height,
		) or_return
	}
	return nil
}

// Destroys popup surface objects while retaining the connection.
@(private)
destroy_surface :: proc(w: ^Window) {
	if w.cursor_device != 0 {
		_ = request_empty(w, w.cursor_device, WP_CURSOR_SHAPE_DEVICE_V1_REQUEST_DESTROY)
	}
	if w.pointer != 0 && w.seat_version >= 3 {
		_ = request_empty(w, w.pointer, WL_POINTER_REQUEST_RELEASE)
	}
	if w.keyboard != 0 && w.seat_version >= 3 {
		_ = request_empty(w, w.keyboard, WL_KEYBOARD_REQUEST_RELEASE)
	}
	if w.fractional != 0 {
		_ = request_empty(w, w.fractional, WP_FRACTIONAL_SCALE_V1_REQUEST_DESTROY)
	}
	if w.viewport != 0 {
		_ = request_empty(w, w.viewport, WP_VIEWPORT_REQUEST_DESTROY)
	}
	if w.toplevel != 0 {
		_ = request_empty(w, w.toplevel, XDG_TOPLEVEL_REQUEST_DESTROY)
	}
	if w.role != 0 {
		opcode := u16(XDG_SURFACE_REQUEST_DESTROY)
		if w.layer_shell != 0 {
			opcode = ZWLR_LAYER_SURFACE_V1_REQUEST_DESTROY
		}
		_ = request_empty(w, w.role, opcode)
	}
	destroy_buffers(w)
	if w.surface != 0 {
		_ = request_empty(w, w.surface, WL_SURFACE_REQUEST_DESTROY)
	}
	w.cursor_device = 0
	w.pointer = 0
	w.keyboard = 0
	w.fractional = 0
	w.viewport = 0
	w.toplevel = 0
	w.role = 0
	w.surface = 0
	w.callback = 0
	w.configured = false
	w.focused = false
	w.frame_pending = false
	w.frame_wanted = false
	w.queued_frame = false
}

// Hides the popup while retaining a live clipboard selection.
hide :: proc(w: ^Window) {
	if !serving(w) {
		close(w)
		return
	}
	destroy_surface(w)
	if w.timer_open {
		_ = set_repeat(w, false)
	}
	xkb.unload(&w.xkb)
	_ = wayland.flush(&w.conn)
}

// Closes all owned resources; a zero window is safe.
close :: proc(w: ^Window) {
	abort_sends(w)
	if w.conn.open {
		destroy_surface(w)
		if w.source != 0 {
			_ = request_empty(w, w.source, WL_DATA_SOURCE_REQUEST_DESTROY)
		}
		if w.data_device != 0 && w.data_device_version >= 2 {
			_ = request_empty(w, w.data_device, WL_DATA_DEVICE_REQUEST_RELEASE)
		}
		if w.cursor_manager != 0 {
			_ = request_empty(w, w.cursor_manager, WP_CURSOR_SHAPE_MANAGER_V1_REQUEST_DESTROY)
		}
		if w.activation != 0 {
			_ = request_empty(w, w.activation, XDG_ACTIVATION_V1_REQUEST_DESTROY)
		}
		if w.scale_manager != 0 {
			_ = request_empty(w, w.scale_manager, WP_FRACTIONAL_SCALE_MANAGER_V1_REQUEST_DESTROY)
		}
		if w.viewporter != 0 {
			_ = request_empty(w, w.viewporter, WP_VIEWPORTER_REQUEST_DESTROY)
		}
		if w.layer_shell != 0 && w.layer_version >= 3 {
			_ = request_empty(w, w.layer_shell, ZWLR_LAYER_SHELL_V1_REQUEST_DESTROY)
		}
		if w.wm_base != 0 {
			_ = request_empty(w, w.wm_base, XDG_WM_BASE_REQUEST_DESTROY)
		}
		if w.seat != 0 && w.seat_version >= 5 {
			_ = request_empty(w, w.seat, WL_SEAT_REQUEST_RELEASE)
		}
		_ = wayland.flush(&w.conn)
	}
	free_offers(w)
	if w.epoll_open {
		_ = linux.close(w.epoll_fd)
	}
	if w.timer_open {
		_ = linux.close(w.timer)
	}
	xkb.unload(&w.xkb)
	wayland.close(&w.conn)
	w^ = {}
}

// Returns the nested epoll descriptor, or -1 when closed.
wait_fd :: proc(w: ^Window) -> linux.Fd {
	if !w.epoll_open {
		return -1
	}
	return w.epoll_fd
}
// Returns the logical surface dimensions.
logical_size :: proc(w: ^Window) -> (width, height: i32) {
	return w.width, w.height
}
// Returns the preferred scale in 120ths.
scale_120 :: proc(w: ^Window) -> u32 {
	return w.scale
}
// Requests activation using a compositor-provided token.
@(require_results)
activate :: proc(w: ^Window, token: string) -> Error {
	if w.activation == 0 || token == "" {
		return nil
	}
	m: wayland.Message
	wayland.message_begin(&m, w.activation, XDG_ACTIVATION_V1_REQUEST_ACTIVATE)
	wayland.put_string(&m, token)
	wayland.put_object(&m, w.surface)
	wayland.send(&w.conn, &m) or_return
	return wayland.flush(&w.conn)
}

// Returns the compositor's logical usable screen bounds, when known.
screen_bounds :: proc(w: ^Window) -> (width, height: i32) {
	return w.bounds_width, w.bounds_height
}

// Resizes the popup; top is the layer-shell distance from the top edge.
@(require_results)
resize :: proc(w: ^Window, width, height, top: i32) -> Error {
	if width == w.requested_width && height == w.requested_height && top == w.requested_top && !w.resize_pending {
		return nil
	}
	if w.layer_shell != 0 {
		request_uint(w, w.role, ZWLR_LAYER_SURFACE_V1_REQUEST_SET_ANCHOR, LAYER_ANCHOR_TOP) or_return
		m: wayland.Message
		wayland.message_begin(&m, w.role, ZWLR_LAYER_SURFACE_V1_REQUEST_SET_MARGIN)
		wayland.put_int(&m, top)
		wayland.put_int(&m, 0)
		wayland.put_int(&m, 0)
		wayland.put_int(&m, 0)
		wayland.send(&w.conn, &m) or_return
		request_pair(w, w.role, ZWLR_LAYER_SURFACE_V1_REQUEST_SET_SIZE, width, height) or_return
		request_empty(w, w.surface, WL_SURFACE_REQUEST_COMMIT) or_return
		w.requested_width, w.requested_height, w.requested_top = width, height, top
		w.resize_pending = true
		return wayland.flush(&w.conn)
	}
	request_pair(w, w.toplevel, XDG_TOPLEVEL_REQUEST_SET_MIN_SIZE, width, height) or_return
	request_pair(w, w.toplevel, XDG_TOPLEVEL_REQUEST_SET_MAX_SIZE, width, height) or_return
	w.requested_width, w.requested_height, w.requested_top = width, height, top
	w.width, w.height = width, height
	if w.configured {
		create_buffers(w) or_return
		if w.frame_pending {
			w.frame_wanted = true
		} else {
			w.queued_frame = true
		}
	}
	return nil
}
