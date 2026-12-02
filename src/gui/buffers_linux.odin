package gui

import "../render"
import "../wayland"
import "core:sys/linux"

// Releases the current shared memory buffers and mapping.
@(private)
destroy_buffers :: proc(w: ^Window) {
	for id in w.buffers {
		if id != 0 {
			_ = request_empty(w, id, WL_BUFFER_REQUEST_DESTROY)
		}
	}
	if w.pool != 0 {
		_ = request_empty(w, w.pool, WL_SHM_POOL_REQUEST_DESTROY)
	}
	if w.pixels != nil {
		_ = linux.munmap(w.pixels, w.pixel_bytes)
	}
	if w.memfd_open {
		_ = linux.close(w.memfd)
	}
	w.buffers = {}
	w.busy = {}
	w.pool = 0
	w.pixels = nil
	w.pixel_bytes = 0
	w.memfd_open = false
	w.drawing = -1
}

// Allocates a two-buffer shared memory pool at the current scale.
@(private, require_results)
create_buffers :: proc(w: ^Window) -> (err: Error) {
	destroy_buffers(w)
	if w.width <= 0 || w.height <= 0 || w.scale == 0 || w.scale > 2147483647 {
		return linux.Errno.EINVAL
	}
	wide_width := (i64(w.width) * i64(w.scale) + 60) / 120
	wide_height := (i64(w.height) * i64(w.scale) + 60) / 120
	if wide_width <= 0 ||
	   wide_height <= 0 ||
	   wide_width > 268435455 ||
	   wide_height > 268435455 ||
	   wide_width * wide_height > 268435455 {
		return linux.Errno.EINVAL
	}
	width := i32(wide_width)
	height := i32(wide_height)
	size := wide_width * wide_height * 4
	fd, fe := linux.memfd_create("opaste-popup", {.CLOEXEC})
	if fe != nil {
		return fe
	}
	w.memfd = fd
	w.memfd_open = true
	defer if err != nil {
		destroy_buffers(w)
	}
	if e := linux.ftruncate(fd, size * 2); e != nil {
		return e
	}
	p, me := linux.mmap(0, uint(size * 2), {.READ, .WRITE}, {.SHARED}, fd, 0)
	if me != nil {
		return me
	}
	w.pixels = p
	w.pixel_bytes = uint(size * 2)
	w.pixel_width = width
	w.pixel_height = height
	w.pool = wayland.new_id(&w.conn) or_return
	dup, de := linux.dup(fd)
	if de != nil {
		return de
	}
	m: wayland.Message
	wayland.message_begin(&m, w.shm, WL_SHM_REQUEST_CREATE_POOL)
	wayland.put_new_id(&m, w.pool)
	if !wayland.put_fd(&m, i32(dup)) {
		_ = linux.close(dup)
		return wayland.Error(wayland.Wayland_Error.Too_Many_Fds)
	}
	wayland.put_int(&m, i32(size * 2))
	wayland.send(&w.conn, &m) or_return
	for i in 0 ..< 2 {
		w.buffers[i] = wayland.new_id(&w.conn) or_return
		wayland.message_begin(&m, w.pool, WL_SHM_POOL_REQUEST_CREATE_BUFFER)
		wayland.put_new_id(&m, w.buffers[i])
		wayland.put_int(&m, i32(size) * i32(i))
		wayland.put_int(&m, width)
		wayland.put_int(&m, height)
		wayland.put_int(&m, width * 4)
		wayland.put_uint(&m, SHM_FORMAT_ARGB8888)
		wayland.send(&w.conn, &m) or_return
	}
	return nil
}

// Returns a canvas when a buffer and frame slot are available.
begin_frame :: proc(w: ^Window) -> (canvas: render.Canvas, ok: bool) {
	if !w.configured || w.resize_pending || w.closed || w.frame_pending || w.drawing >= 0 || w.pixels == nil {
		w.frame_wanted = true
		return {}, false
	}
	for i in 0 ..< 2 {
		if !w.busy[i] {
			w.drawing = i
			w.queued_frame = false
			w.frame_wanted = false
			count := int(w.pixel_width) * int(w.pixel_height)
			pixels := ([^]u32)(w.pixels)[i * count:][:count]
			return render.canvas_make(pixels, w.pixel_width, w.pixel_height, w.pixel_width), true
		}
	}
	w.frame_wanted = true
	return {}, false
}

// Commits the drawn buffer and requests the next frame callback.
@(require_results)
end_frame :: proc(w: ^Window) -> Error {
	if w.drawing < 0 || w.pixels == nil {
		return Window_Error.Closed
	}
	i := w.drawing
	w.drawing = -1
	if w.viewport != 0 {
		request_pair(
			w,
			w.viewport,
			WP_VIEWPORT_REQUEST_SET_DESTINATION,
			w.width,
			w.height,
		) or_return
	} else if w.surface_version >= 3 {
		request_uint(w, w.surface, WL_SURFACE_REQUEST_SET_BUFFER_SCALE, w.scale / 120) or_return
	}
	m: wayland.Message
	wayland.message_begin(&m, w.surface, WL_SURFACE_REQUEST_ATTACH)
	wayland.put_object(&m, w.buffers[i])
	wayland.put_int(&m, 0)
	wayland.put_int(&m, 0)
	wayland.send(&w.conn, &m) or_return
	wayland.message_begin(&m, w.surface, WL_SURFACE_REQUEST_DAMAGE_BUFFER)
	wayland.put_int(&m, 0)
	wayland.put_int(&m, 0)
	wayland.put_int(&m, w.pixel_width)
	wayland.put_int(&m, w.pixel_height)
	wayland.send(&w.conn, &m) or_return
	w.callback = create_child(w, w.surface, WL_SURFACE_REQUEST_FRAME, 0) or_return
	w.frame_pending = true
	w.busy[i] = true
	request_empty(w, w.surface, WL_SURFACE_REQUEST_COMMIT) or_return
	return wayland.flush(&w.conn)
}
