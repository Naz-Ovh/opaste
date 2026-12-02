package gui

import "../wayland"
import "../xkb"
import "base:runtime"
import "core:sys/linux"
import "popup"

// Window lifecycle failures.
Window_Error :: enum u8 {
	None,
	No_Display,
	Protocol_Missing,
	No_Serial,
	Configure_Timeout,
	Closed,
	// No MIME offers were supplied.
	No_Offers,
}
// A window, transport, keyboard, system, or allocation failure.
Error :: union #shared_nil {
	Window_Error,
	wayland.Error,
	xkb.Error,
	linux.Errno,
	runtime.Allocator_Error,
}
// Requested logical window dimensions and identification.
Config :: struct {
	title, app_id: string,
	width, height: i32,
}
// A click in logical pixels.
Click :: struct {
	x, y: i32,
}
// The pointer moved inside the popup (logical px).
Pointer_Motion :: struct {
	x, y: i32,
}
// The pointer left the popup.
Pointer_Leave :: struct {}
// Vertical scrolling in rows.
Scroll :: struct {
	rows: i32,
}
// A frame can be drawn.
Frame :: struct {}
// Keyboard focus left the popup.
Focus_Lost :: struct {}
// The compositor closed the popup.
Closed :: struct {}
// An event delivered to the popup caller.
Event :: union {
	popup.Key_Event,
	Click,
	Pointer_Motion,
	Pointer_Leave,
	Scroll,
	Frame,
	Focus_Lost,
	Closed,
}
// Window owns a separate Wayland connection and its popup resources.
Window :: struct {
	conn:                                             wayland.Connection,
	registry:                                         u32,
	seat:                                             u32,
	data_device_manager:                              u32,
	last_serial:                                      u32,
	seat_caps:                                        u32,
	data_device_version:                              u32,
	data_device:                                      u32,
	source:                                           u32,
	owned:                                            [MAX_OFFERS][dynamic]byte,
	owned_mime:                                       [MAX_OFFERS]string,
	owned_count:                                      int,
	sends:                                            [MAX_SENDS]Outgoing,
	epoll_fd:                                         linux.Fd,
	epoll_open:                                       bool,

	// Bound globals and their advertised versions.
	allocator:                                        runtime.Allocator,
	compositor:                                       u32,
	shm:                                              u32,
	wm_base:                                          u32,
	layer_shell:                                      u32,
	viewporter:                                       u32,
	scale_manager:                                    u32,
	activation:                                       u32,
	cursor_manager:                                   u32,
	seat_version:                                     u32,
	surface_version:                                  u32,
	layer_version:                                    u32,

	// Surface role, dimensions, and frame state.
	surface:                                          u32,
	viewport:                                         u32,
	fractional:                                       u32,
	role:                                             u32,
	toplevel:                                         u32,
	callback:                                         u32,
	width:                                            i32,
	height:                                           i32,
	bounds_width, bounds_height:                      i32,
	requested_width, requested_height, requested_top: i32,
	resize_pending:                                   bool,
	scale:                                            u32,
	configured:                                       bool,
	closed:                                           bool,
	frame_pending:                                    bool,
	frame_wanted:                                     bool,
	queued_frame:                                     bool,

	// Input objects and pointer state.
	keyboard:                                         u32,
	pointer:                                          u32,
	cursor_device:                                    u32,
	focused:                                          bool,
	xkb:                                              xkb.Keyboard,
	pointer_x:                                        i32,
	pointer_y:                                        i32,
	scroll_acc:                                       f64,

	// Keyboard repeat timer and key.
	timer:                                            linux.Fd,
	timer_open:                                       bool,
	repeat_rate:                                      i32,
	repeat_delay:                                     i32,
	repeat_key:                                       u32,
	repeating:                                        bool,

	// Shared-memory buffers and current drawing slot.
	pool:                                             u32,
	buffers:                                          [2]u32,
	busy:                                             [2]bool,
	pixels:                                           rawptr,
	pixel_bytes:                                      uint,
	pixel_width:                                      i32,
	pixel_height:                                     i32,
	memfd:                                            linux.Fd,
	memfd_open:                                       bool,
	drawing:                                          int,
}

// Converts a logical dimension to a rounded device-pixel dimension.
pixel_size_for :: proc(logical, scale_120: i32) -> i32 {
	return i32((i64(logical) * i64(scale_120) + 60) / 120)
}

// Queues a request with no arguments.
@(private, require_results)
request_empty :: proc(w: ^Window, object: u32, opcode: u16) -> Error {
	m: wayland.Message
	wayland.message_begin(&m, object, opcode)
	return wayland.send(&w.conn, &m)
}

// Queues a request containing one unsigned argument.
@(private, require_results)
request_uint :: proc(w: ^Window, object: u32, opcode: u16, value: u32) -> Error {
	m: wayland.Message
	wayland.message_begin(&m, object, opcode)
	wayland.put_uint(&m, value)
	return wayland.send(&w.conn, &m)
}

// Queues a request containing two signed arguments.
@(private, require_results)
request_pair :: proc(w: ^Window, object: u32, opcode: u16, a, b: i32) -> Error {
	m: wayland.Message
	wayland.message_begin(&m, object, opcode)
	wayland.put_int(&m, a)
	wayland.put_int(&m, b)
	return wayland.send(&w.conn, &m)
}

// Creates a protocol object with one parent object argument.
@(private, require_results)
create_child :: proc(w: ^Window, parent: u32, opcode: u16, object: u32) -> (id: u32, err: Error) {
	id = wayland.new_id(&w.conn) or_return
	m: wayland.Message
	wayland.message_begin(&m, parent, opcode)
	wayland.put_new_id(&m, id)
	if object != 0 {
		wayland.put_object(&m, object)
	}
	err = wayland.send(&w.conn, &m)
	return
}

// Binds a supported global at the highest supported version.
@(private, require_results)
bind_global :: proc(w: ^Window, g: wayland.Global) -> Error {
	target: ^u32
	version: u32
	switch g.interface {
	case WL_COMPOSITOR_INTERFACE:
		target = &w.compositor
		version = 6
	case WL_SHM_INTERFACE:
		target = &w.shm
		version = 1
	case WL_SEAT_INTERFACE:
		target = &w.seat
		version = 7
	case XDG_WM_BASE_INTERFACE:
		target = &w.wm_base
		version = 6
	case ZWLR_LAYER_SHELL_V1_INTERFACE:
		target = &w.layer_shell
		version = 4
	case WP_VIEWPORTER_INTERFACE:
		target = &w.viewporter
		version = 1
	case WP_FRACTIONAL_SCALE_MANAGER_V1_INTERFACE:
		target = &w.scale_manager
		version = 1
	case XDG_ACTIVATION_V1_INTERFACE:
		target = &w.activation
		version = 1
	case WP_CURSOR_SHAPE_MANAGER_V1_INTERFACE:
		target = &w.cursor_manager
		version = 1
	case WL_DATA_DEVICE_MANAGER_INTERFACE:
		target = &w.data_device_manager
		version = 3
	case:
		return nil
	}
	if target^ != 0 {
		return nil
	}
	version = min(version, g.version)
	id, err := wayland.bind(&w.conn, w.registry, g.name, g.interface, version)
	if err != nil {
		return err
	}
	target^ = id
	if target == &w.data_device_manager {
		w.data_device_version = version
	}
	if target == &w.compositor {
		w.surface_version = version
	}
	if target == &w.seat {
		w.seat_version = version
	}
	if target == &w.layer_shell {
		w.layer_version = version
	}
	return nil
}

// Opens a popup and waits for its initial configuration.
@(require_results)
open :: proc(w: ^Window, cfg: Config, allocator := context.allocator) -> (err: Error) {
	reopening := w.conn.open
	if !reopening {
		w^ = {}
		w.allocator = allocator
	}
	w.closed = false
	w.width = cfg.width
	w.height = cfg.height
	w.bounds_width, w.bounds_height = 0, 0
	w.requested_width, w.requested_height, w.requested_top = cfg.width, cfg.height, 0
	w.resize_pending = false
	w.scale = 120
	if !reopening {
		w.repeat_rate = 25
		w.repeat_delay = 600
	}
	w.drawing = -1
	defer if err != nil {
		close(w)
	}
	if !reopening {
		ce := wayland.connect(&w.conn, allocator)
		if ce != nil {
			if ce == wayland.Error(wayland.Wayland_Error.No_Display) {
				return Window_Error.No_Display
			}
			return ce
		}
		w.registry = wayland.get_registry(&w.conn) or_return
		sync := wayland.sync(&w.conn) or_return
		wayland.flush(&w.conn) or_return
		done := false
		for !done {
			wayland.wait_readable(&w.conn, 1000) or_return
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
				if ev.object == sync {
					done = true
				} else if ev.object == w.registry && ev.opcode == wayland.REGISTRY_GLOBAL {
					g, ge := wayland.read_global(&ev)
					if ge != .None {
						return wayland.Error(ge)
					}
					bind_global(w, g) or_return
				}
			}
		}
		if w.compositor == 0 ||
		   w.surface_version < 4 ||
		   w.shm == 0 ||
		   w.seat == 0 ||
		   (w.wm_base == 0 && w.layer_shell == 0) {
			return Window_Error.Protocol_Missing
		}
		fd, fe := linux.timerfd_create(.MONOTONIC, {.NONBLOCK, .CLOEXEC})
		if fe != nil {
			return fe
		}
		w.timer = fd
		w.timer_open = true
		efd, ee := linux.epoll_create1({.FDCLOEXEC})
		if ee != nil {
			return ee
		}
		w.epoll_fd = efd
		w.epoll_open = true
		ready := linux.EPoll_Event {
			events = {.IN},
			data = {u64 = TAG_DISPLAY},
		}
		linux.epoll_ctl(efd, .ADD, w.conn.fd, &ready) or_return
		ready.data.u64 = TAG_REPEAT
		linux.epoll_ctl(efd, .ADD, w.timer, &ready) or_return
	}
	xkb.load(&w.xkb) or_return
	w.surface = create_child(w, w.compositor, WL_COMPOSITOR_REQUEST_CREATE_SURFACE, 0) or_return
	if w.viewporter != 0 {
		w.viewport = create_child(
			w,
			w.viewporter,
			WP_VIEWPORTER_REQUEST_GET_VIEWPORT,
			w.surface,
		) or_return
	}
	if w.scale_manager != 0 && w.viewport != 0 {
		w.fractional = create_child(
			w,
			w.scale_manager,
			WP_FRACTIONAL_SCALE_MANAGER_V1_REQUEST_GET_FRACTIONAL_SCALE,
			w.surface,
		) or_return
	}
	create_role(w, cfg) or_return
	if reopening {
		update_capabilities(w, w.seat_caps) or_return
	}
	request_empty(w, w.surface, WL_SURFACE_REQUEST_COMMIT) or_return
	wayland.flush(&w.conn) or_return
	start, te := linux.clock_gettime(.MONOTONIC)
	if te != nil {
		return te
	}
	events := make([dynamic]Event, context.temp_allocator)
	for !w.configured {
		now, e := linux.clock_gettime(.MONOTONIC)
		if e != nil {
			return e
		}
		elapsed :=
			(i64(now.time_sec) - i64(start.time_sec)) * 1000 +
			(i64(now.time_nsec) - i64(start.time_nsec)) / 1000000
		if elapsed >= 1000 {
			return Window_Error.Configure_Timeout
		}
		we := wayland.wait_readable(&w.conn, i32(1000 - elapsed))
		if we == wayland.Error(wayland.Wayland_Error.Timed_Out) {
			return Window_Error.Configure_Timeout
		}
		if we != nil {
			return we
		}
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
			handle_event(w, &ev, &events) or_return
		}
		wayland.flush(&w.conn) or_return
		if w.closed {
			return Window_Error.Closed
		}
	}
	w.queued_frame = true
	return nil
}
