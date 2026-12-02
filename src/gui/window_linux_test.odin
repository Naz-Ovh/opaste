package gui

import "popup"
import "../wayland"
import "../xkb"
import "core:sys/linux"
import "core:testing"
import "core:strings"

// Checks fractional pixel rounding.
@(test)
test_pixel_size :: proc(t: ^testing.T) {
	scales := [4]i32{120, 150, 180, 240}
	for scale, i in scales {
		want := [4]i32{101, 126, 152, 202}
		testing.expect_value(t, pixel_size_for(101, scale), want[i])
	}
}

// Checks key mappings and copied keyboard text.
@(test)
test_translate :: proc(t: ^testing.T) {
	syms := [?]u32 {
		xkb.KEY_UP,
		xkb.KEY_DOWN,
		xkb.KEY_LEFT,
		xkb.KEY_RIGHT,
		xkb.KEY_TAB,
		xkb.KEY_ISO_LEFT_TAB,
		xkb.KEY_PAGE_UP,
		xkb.KEY_PAGE_DOWN,
		xkb.KEY_HOME,
		xkb.KEY_END,
		xkb.KEY_RETURN,
		xkb.KEY_KP_ENTER,
		xkb.KEY_ESCAPE,
		xkb.KEY_BACKSPACE,
		xkb.KEY_DELETE,
	}
	keys := [?]popup.Key {
		.Up,
		.Down,
		.Left,
		.Right,
		.Tab,
		.Tab,
		.Page_Up,
		.Page_Down,
		.Home,
		.End,
		.Enter,
		.Enter,
		.Escape,
		.Backspace,
		.Delete,
	}
	for sym, i in syms {
		event, err := translate(sym, {}, "ignored", "key", 0, context.temp_allocator)
		testing.expect(t, err == nil)
		testing.expect_value(t, event.key, keys[i])
		testing.expect_value(t, event.text, "")
	}
	event, err := translate(0, {.Ctrl}, "", "", 'p', context.temp_allocator)
	testing.expect(t, err == nil)
	testing.expect_value(t, event.text, "p")
	buf := [3]byte{'a', 'b', 'c'}
	event, err = translate(0, {}, string(buf[:]), string(buf[:]), 0, context.temp_allocator)
	testing.expect(t, err == nil)
	buf[0] = 'z'
	testing.expect_value(t, event.text, "abc")
	testing.expect_value(t, event.name, "abc")
	shifted, se := translate(xkb.KEY_ISO_LEFT_TAB, {.Shift}, "", "ISO_Left_Tab", 0, context.temp_allocator)
	testing.expect(t, se == nil)
	testing.expect_value(t, shifted.key, popup.Key.Tab)
	testing.expect(t, .Shift in shifted.mods)
	testing.expect_value(
		t,
		modifiers_for({.Ctrl, .Shift, .Alt, .Super}),
		popup.Modifiers{.Ctrl, .Shift, .Alt, .Super},
	)
}

// Checks signed scrolling and remainder carry.
@(test)
test_scroll :: proc(t: ^testing.T) {
	acc: f64
	testing.expect_value(t, scroll_rows(&acc, 22), 1)
	testing.expect_value(t, acc, 7)
	testing.expect_value(t, scroll_rows(&acc, 8), 1)
	testing.expect_value(t, scroll_rows(&acc, -31), -2)
	testing.expect_value(t, acc, -1)
}

// Checks that closing an unopened window is repeatable.
@(test)
test_zero_window_close :: proc(t: ^testing.T) {
	w: Window
	close(&w)
	close(&w)
	testing.expect(t, !w.conn.open)
}

// Checks that keyboard entry stores its serial and rejects truncated arguments.
@(test)
test_keyboard_enter_serial :: proc(t: ^testing.T) {
	w: Window
	data := [4]byte{42, 0, 0, 0}
	ev := wayland.Event {
		opcode = WL_KEYBOARD_EVENT_ENTER,
		args = {body = data[:]},
	}
	events := make([dynamic]Event, context.temp_allocator)
	err := keyboard_event(&w, &ev, &events)
	testing.expect(t, err == nil)
	testing.expect_value(t, w.last_serial, 42)
	testing.expect(t, w.focused)
	w.focused = false
	ev.args = {
		body = data[:2],
	}
	err = keyboard_event(&w, &ev, &events)
	testing.expect(t, err != nil)
	testing.expect_value(t, w.last_serial, 42)
	testing.expect(t, !w.focused)
}

// Checks text aliases and preservation of other MIME types.
@(test)
test_mime_aliases :: proc(t: ^testing.T) {
	mimes := [3]string{"text/plain;charset=utf-8", "text/plain", "UTF8_STRING"}
	for mime in mimes {
		aliases, count := mime_aliases(mime)
		testing.expect_value(t, count, 5)
		testing.expect_value(
			t,
			aliases,
			[5]string{"text/plain;charset=utf-8", "text/plain", "UTF8_STRING", "TEXT", "STRING"},
		)
	}
	aliases, count := mime_aliases("image/png")
	testing.expect_value(t, count, 1)
	testing.expect_value(t, aliases[0], "image/png")
}

// Checks hiding an unopened window.
@(test)
test_zero_window_hide :: proc(t: ^testing.T) {
	w: Window
	hide(&w)
	testing.expect_value(t, wait_fd(&w), linux.Fd(-1))
	testing.expect(t, !serving(&w))
}

// Checks the outgoing transfer path using a pipe and epoll.
@(test)
test_outgoing_pipe :: proc(t: ^testing.T) {
	w: Window
	fd, e := linux.epoll_create1({.FDCLOEXEC})
	testing.expect(t, e == nil)
	if e != nil {
		return
	}
	w.epoll_fd = fd
	w.epoll_open = true
	w.allocator = context.allocator
	w.owned_count = 1
	mime, me := strings.clone("text/plain", context.allocator)
	testing.expect(t, me == nil)
	w.owned_mime[0] = mime
	w.owned[0] = make([dynamic]byte, context.allocator)
	defer close(&w)
	_, ae := append(&w.owned[0], "clipboard bytes")
	testing.expect(t, ae == nil)
	pipes: [2]linux.Fd
	pe := linux.pipe2(&pipes, {.CLOEXEC})
	testing.expect(t, pe == nil)
	if pe != nil {
		return
	}
	defer _ = linux.close(pipes[0])
	start_outgoing(&w, pipes[1], "text/plain")
	testing.expect(t, w.sends[0].active)
	write_outgoing(&w, 0)
	testing.expect(t, !w.sends[0].active)
	buf: [64]byte
	n, re := linux.read(pipes[0], buf[:])
	testing.expect(t, re == nil)
	testing.expect_value(t, string(buf[:n]), "clipboard bytes")
}
