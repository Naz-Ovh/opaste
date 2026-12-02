#+build linux
#+private
package platform

import "../wayland"
import "core:io"
import "core:sys/linux"
import "core:testing"

// Opens a fake compositor pair and announces the requested manager.
@(require_results)
test_setup :: proc(b: ^Backend, server: ^wayland.Connection, manager: string) -> bool {
	pair: [2]linux.Fd
	if linux.socketpair(.UNIX, .STREAM, .HOPOPT, &pair) != nil {
		return false
	}
	if linux.fcntl(pair[0], .SETFL, linux.Open_Flags{.NONBLOCK}) != nil ||
	   linux.fcntl(pair[1], .SETFL, linux.Open_Flags{.NONBLOCK}) != nil {
		_ = linux.close(pair[0])
		_ = linux.close(pair[1])
		return false
	}
	wayland.connect_fd(&b.conn, pair[0])
	wayland.connect_fd(server, pair[1])
	m: wayland.Message
	wayland.message_begin(&m, 2, 0)
	wayland.put_uint(&m, 1)
	wayland.put_string(&m, "wl_seat")
	wayland.put_uint(&m, 7)
	if wayland.send(server, &m) != nil {
		return false
	}
	if manager != "" {
		wayland.message_begin(&m, 2, 0)
		wayland.put_uint(&m, 2)
		wayland.put_string(&m, manager)
		wayland.put_uint(&m, 1)
		if wayland.send(server, &m) != nil {
			return false
		}
	}
	wayland.message_begin(&m, 3, 0)
	wayland.put_uint(&m, 0)
	return wayland.send(server, &m) == nil && wayland.flush(server) == nil
}

// Reads the next server-side request.
@(require_results)
test_next :: proc(server: ^wayland.Connection) -> (wayland.Event, bool) {
	if server.in_end - server.in_start < wayland.HEADER_SIZE {
		_, err := wayland.read_events(server)
		if err != nil {
			return {}, false
		}
	}
	if server.in_end - server.in_start < wayland.HEADER_SIZE {
		return {}, false
	}
	object, opcode, size, err := wayland.decode_header(server.input[server.in_start:server.in_end])
	if err != .None || size > server.in_end - server.in_start {
		return {}, false
	}
	ev := wayland.Event {
		object = object,
		opcode = opcode,
		args = {body = server.input[server.in_start + wayland.HEADER_SIZE:server.in_start + size]},
	}
	server.in_start += size
	return ev, true
}

// Sends a compositor event with one object argument.
@(require_results)
test_object :: proc(server: ^wayland.Connection, object: u32, opcode: u16, id: u32) -> bool {
	m: wayland.Message
	wayland.message_begin(&m, object, opcode)
	wayland.put_object(&m, id)
	return wayland.send(server, &m) == nil
}

// Sends an offer MIME advertisement.
@(require_results)
test_mime :: proc(server: ^wayland.Connection, id: u32, mime: string) -> bool {
	m: wayland.Message
	wayland.message_begin(&m, id, OFFER_OFFER)
	wayland.put_string(&m, mime)
	return wayland.send(server, &m) == nil
}

// Verifies startup requests, fallback, and missing protocol cleanup.
@(test)
test_attach :: proc(t: ^testing.T) {
	for manager in ([3]string{EXT_MANAGER, WLR_MANAGER, ""}) {
		b: Backend
		server: wayland.Connection
		defer destroy(&b)
		defer wayland.close(&server)
		if !testing.expect(t, test_setup(&b, &server, manager)) {
			return
		}
		err := attach(&b)
		if manager == "" {
			testing.expect(t, err == Error(Platform_Error.Protocol_Missing))
			continue
		}
		if !testing.expect(t, err == nil) {
			return
		}
		for i in 0 ..< 5 {
			ev, ok := test_next(&server)
			if !testing.expect(t, ok) {
				return
			}
			if i < 2 {
				testing.expect_value(t, ev.object, u32(1))
				id, e := wayland.read_new_id(&ev.args)
				testing.expect(t, e == .None && id == u32(i + 2))
			} else if i < 4 {
				name, e := wayland.read_uint(&ev.args)
				iface, e2 := wayland.read_string(&ev.args)
				version, e3 := wayland.read_uint(&ev.args)
				id, e4 := wayland.read_new_id(&ev.args)
				expected := manager
				if i == 2 {
					expected = "wl_seat"
				}
				testing.expect(t, e == .None && e2 == .None && e3 == .None && e4 == .None)
				testing.expect(
					t,
					ev.object == 2 &&
					ev.opcode == 0 &&
					name == u32(i - 1) &&
					iface == expected &&
					version == 1 &&
					id == u32(i + 2),
				)
			} else {
				id, e := wayland.read_new_id(&ev.args)
				seat, e2 := wayland.read_object(&ev.args)
				testing.expect(
					t,
					e == .None &&
					e2 == .None &&
					ev.object == 5 &&
					ev.opcode == MANAGER_GET_DEVICE &&
					id == 6 &&
					seat == 4,
				)
			}
		}
	}
}

// Verifies incoming text and PNG transfers and marker skipping.
@(test)
test_capture :: proc(t: ^testing.T) {
	b: Backend
	server: wayland.Connection
	defer destroy(&b)
	defer wayland.close(&server)
	if !testing.expect(t, test_setup(&b, &server, EXT_MANAGER) && attach(&b) == nil) {
		return
	}
	for _ in 0 ..< 5 {
		_, _ = test_next(&server)
	}
	events := make([dynamic]Clipboard_Event, context.temp_allocator)
	for i in 0 ..< 4 {
		id := u32(0xff000000 + i)
		mime := "text/plain"
		if i == 1 {
			mime = "image/png"
		}
		testing.expect(t, test_object(&server, 6, DEVICE_DATA_OFFER, id))
		testing.expect(t, test_mime(&server, id, mime))
		if i == 0 {
			testing.expect(t, test_mime(&server, id, "text/plain;charset=utf-8"))
		} else if i == 2 {
			testing.expect(t, test_mime(&server, id, OWNED_MIME))
		} else if i == 3 {
			testing.expect(t, test_mime(&server, id, SECRET_MIME))
		}
		testing.expect(
			t,
			test_object(&server, 6, DEVICE_SELECTION, id) && wayland.flush(&server) == nil,
		)
		testing.expect(t, dispatch(&b, &events) == nil && len(events) == 0)
		for {
			ev, ok := test_next(&server)
			if !ok {
				break
			}
			if ev.opcode == OFFER_RECEIVE && ev.object == id {
				testing.expect(t, i < 2)
				selected, e := wayland.read_string(&ev.args)
				testing.expect(t, e == .None)
				if i == 0 {
					testing.expect_value(t, selected, "text/plain;charset=utf-8")
				}
				fd, fe := wayland.take_fd(&server)
				if testing.expect(t, fe == nil) {
					_, we := linux.write(fd, transmute([]byte)string("hello"))
					testing.expect(t, we == nil)
					_ = linux.close(fd)
				}
			}
		}
		if i < 2 {
			testing.expect(t, dispatch(&b, &events) == nil && len(events) == 1)
			if len(events) == 1 {
				if i == 0 {
					value, ok := events[0].(Text_Copied)
					testing.expect(t, ok && value.text == "hello")
				} else {
					value, ok := events[0].(Blob_Copied)
					buf: [5]byte
					n, e := io.read(value.source, buf[:])
					testing.expect(t, ok && e == nil && n == 5 && string(buf[:]) == "hello")
				}
			}
			clear(&events)
		}
	}
}

// Verifies owned selection serving, cancellation, and device finish.
@(test)
test_serve :: proc(t: ^testing.T) {
	b: Backend
	server: wayland.Connection
	defer destroy(&b)
	defer wayland.close(&server)
	if !testing.expect(t, test_setup(&b, &server, EXT_MANAGER) && attach(&b) == nil) {
		return
	}
	for _ in 0 ..< 5 {
		_, _ = test_next(&server)
	}
	data := []byte{'a', 'b', 'c'}
	testing.expect(t, set_clipboard(&b, "text/plain;charset=utf-8", data) == nil)
	data[0] = 'x'
	for i in 0 ..< 8 {
		ev, ok := test_next(&server)
		if !testing.expect(t, ok) {
			return
		}
		if i == 0 {
			id, e := wayland.read_new_id(&ev.args)
			testing.expect(
				t,
				e == .None && ev.object == 5 && ev.opcode == MANAGER_CREATE_SOURCE && id == 7,
			)
		} else if i < 7 {
			mime, e := wayland.read_string(&ev.args)
			names := [6]string {
				"text/plain;charset=utf-8",
				"text/plain",
				"UTF8_STRING",
				"TEXT",
				"STRING",
				OWNED_MIME,
			}
			testing.expect(
				t,
				e == .None && ev.object == 7 && ev.opcode == SOURCE_OFFER && mime == names[i - 1],
			)
		} else {
			id, e := wayland.read_object(&ev.args)
			testing.expect(
				t,
				e == .None && ev.object == 6 && ev.opcode == DEVICE_SET_SELECTION && id == 7,
			)
		}
	}
	pipes: [2]linux.Fd
	if !testing.expect(t, linux.pipe2(&pipes, {.NONBLOCK, .CLOEXEC}) == nil) {
		return
	}
	defer _ = linux.close(pipes[0])
	m: wayland.Message
	wayland.message_begin(&m, 7, SOURCE_SEND)
	wayland.put_string(&m, "text/plain")
	testing.expect(t, wayland.put_fd(&m, i32(pipes[1])))
	testing.expect(t, wayland.send(&server, &m) == nil && wayland.flush(&server) == nil)
	events := make([dynamic]Clipboard_Event, context.temp_allocator)
	buf: [3]byte
	got := 0
	for _ in 0 ..< 10 {
		testing.expect(t, dispatch(&b, &events) == nil)
		n, e := linux.read(pipes[0], buf[got:])
		if e == nil {
			got += n
			if got == 3 {
				break
			}
		}
	}
	testing.expect(t, got == 3 && string(buf[:]) == "abc")
	eof_buf: [1]byte
	n, eof_err := linux.read(pipes[0], eof_buf[:])
	testing.expect(t, eof_err == nil && n == 0)
	testing.expect(t, set_clipboard(&b, "text/plain", transmute([]byte)string("new")) == nil)
	for i in 0 ..< 8 {
		ev, ok := test_next(&server)
		if !testing.expect(t, ok) {
			return
		}
		if i == 0 {
			id, err := wayland.read_new_id(&ev.args)
			testing.expect(
				t,
				err == .None && ev.object == 5 && ev.opcode == MANAGER_CREATE_SOURCE && id == 8,
			)
		} else if i < 7 {
			testing.expect(t, ev.object == 8 && ev.opcode == SOURCE_OFFER)
		} else {
			id, err := wayland.read_object(&ev.args)
			testing.expect(
				t,
				err == .None && ev.object == 6 && ev.opcode == DEVICE_SET_SELECTION && id == 8,
			)
		}
	}
	_, extra := test_next(&server)
	testing.expect(t, !extra)
	stale_pipe: [2]linux.Fd
	if !testing.expect(t, linux.pipe2(&stale_pipe, {.NONBLOCK, .CLOEXEC}) == nil) {
		return
	}
	defer _ = linux.close(stale_pipe[0])
	wayland.message_begin(&m, 7, SOURCE_SEND)
	wayland.put_string(&m, "text/plain")
	testing.expect(t, wayland.put_fd(&m, i32(stale_pipe[1])))
	testing.expect(t, wayland.send(&server, &m) == nil && wayland.flush(&server) == nil)
	testing.expect(t, dispatch(&b, &events) == nil)
	stale_n, stale_err := linux.read(stale_pipe[0], eof_buf[:])
	testing.expect(t, stale_err == nil && stale_n == 0)
	wayland.message_begin(&m, 7, SOURCE_CANCELLED)
	testing.expect(t, wayland.send(&server, &m) == nil && wayland.flush(&server) == nil)
	testing.expect(t, dispatch(&b, &events) == nil)
	ev, ok := test_next(&server)
	testing.expect(t, ok && ev.object == 7 && ev.opcode == SOURCE_DESTROY)
	wayland.message_begin(&m, 6, DEVICE_FINISHED)
	testing.expect(t, wayland.send(&server, &m) == nil && wayland.flush(&server) == nil)
	testing.expect(t, dispatch(&b, &events) == Error(Platform_Error.Connection_Lost))
}

// Verifies destruction of an inert backend.
@(test)
test_zero_destroy :: proc(t: ^testing.T) {
	b: Backend
	destroy(&b)
	destroy(&b)
	testing.expect(t, !b.open)
}

// Prefers file lists over all other supported MIME types.
@(test)
test_file_mime_preference :: proc(t: ^testing.T) {
	kind, ok := preferred_mime({.Uri_List, .Text_Utf8, .Utf8_String, .Text, .Png})
	testing.expect(t, ok && kind == .Uri_List)
	kind, ok = preferred_mime({.Text_Utf8, .Utf8_String, .Text, .Png})
	testing.expect(t, ok && kind == .Text_Utf8)
}
