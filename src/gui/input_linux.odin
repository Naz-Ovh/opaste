package gui

import "../wayland"
import "../xkb"
import "base:runtime"
import "core:strings"
import "core:sys/linux"
import "core:unicode/utf8"
import "popup"

// Converts XKB modifiers to the popup's modifier set.
modifiers_for :: proc(mods: xkb.Modifiers) -> popup.Modifiers {
	result: popup.Modifiers
	if .Ctrl in mods {
		result += {.Ctrl}
	}
	if .Shift in mods {
		result += {.Shift}
	}
	if .Alt in mods {
		result += {.Alt}
	}
	if .Super in mods {
		result += {.Super}
	}
	return result
}

// Translates a keysym and copies text into the supplied allocator.
@(require_results)
translate :: proc(
	sym: u32,
	mods: popup.Modifiers,
	text: string,
	name: string,
	sym_rune: rune,
	allocator := context.allocator,
) -> (
	event: popup.Key_Event,
	err: runtime.Allocator_Error,
) {
	event = popup.Key_Event {
		mods = mods,
	}
	event.name = strings.clone(name, allocator) or_return
	defer if err != nil {
		delete(event.name, allocator)
	}
	switch sym {
	case xkb.KEY_UP:
		event.key = .Up
	case xkb.KEY_DOWN:
		event.key = .Down
	case xkb.KEY_LEFT:
		event.key = .Left
	case xkb.KEY_RIGHT:
		event.key = .Right
	case xkb.KEY_TAB, xkb.KEY_ISO_LEFT_TAB:
		event.key = .Tab
	case xkb.KEY_PAGE_UP:
		event.key = .Page_Up
	case xkb.KEY_PAGE_DOWN:
		event.key = .Page_Down
	case xkb.KEY_HOME:
		event.key = .Home
	case xkb.KEY_END:
		event.key = .End
	case xkb.KEY_RETURN, xkb.KEY_KP_ENTER:
		event.key = .Enter
	case xkb.KEY_ESCAPE:
		event.key = .Escape
	case xkb.KEY_BACKSPACE:
		event.key = .Backspace
	case xkb.KEY_DELETE:
		event.key = .Delete
	case:
		if .Ctrl in mods {
			if sym_rune != 0 {
				encoded, n := utf8.encode_rune(sym_rune)
				event.text = strings.clone(string(encoded[:n]), allocator) or_return
			}
		} else {
			event.text = strings.clone(text, allocator) or_return
		}
	}
	return event, nil
}

// Accumulates vertical axis values and returns complete 15-unit rows.
scroll_rows :: proc(acc: ^f64, value: f64) -> i32 {
	acc^ += value
	rows := i32(acc^ / 15.0)
	acc^ -= f64(rows) * 15.0
	return rows
}

// Sets the repeat timer for the currently held key.
@(private, require_results)
set_repeat :: proc(w: ^Window, enabled: bool) -> Error {
	spec: linux.ITimer_Spec
	if enabled && w.repeat_rate > 0 {
		delay := max(w.repeat_delay, 1)
		interval := max(1000 / w.repeat_rate, 1)
		spec.value = {uint(delay / 1000), uint(delay % 1000) * 1000000}
		spec.interval = {uint(interval / 1000), uint(interval % 1000) * 1000000}
	}
	w.repeating = enabled && w.repeat_rate > 0
	return linux.timerfd_settime(w.timer, {}, &spec, nil)
}

// Translates one key using the current keyboard state.
@(private, require_results)
emit_key :: proc(w: ^Window, code: u32, events: ^[dynamic]Event) -> (sym: u32, err: Error) {
	buf: [128]byte
	text: string
	name_buf: [64]byte
	sym, text = xkb.key(&w.xkb, code, buf[:])
	event, e := translate(
		sym,
		modifiers_for(xkb.modifiers(&w.xkb)),
		text,
		xkb.keysym_name(&w.xkb, sym, name_buf[:]),
		xkb.keysym_rune(&w.xkb, sym),
		context.temp_allocator,
	)
	if e != nil {
		return 0, e
	}
	append(events, event) or_return
	return sym, nil
}

// Reads timer expirations and emits at most eight repeats.
@(private, require_results)
read_repeat :: proc(w: ^Window, events: ^[dynamic]Event) -> (err: Error) {
	if !w.timer_open {
		return nil
	}
	count: u64
	bytes := (cast([^]byte)&count)[:size_of(u64)]
	n, e := linux.read(w.timer, bytes)
	if e == .EAGAIN {
		return nil
	}
	if e != nil {
		return e
	}
	if n != size_of(u64) {
		return linux.Errno.EIO
	}
	if w.repeating {
		for _ in 0 ..< min(count, 8) {
			_ = emit_key(w, w.repeat_key, events) or_return
		}
	}
	return nil
}

// Handles seat, keyboard, and pointer protocol events.
@(private, require_results)
handle_input :: proc(w: ^Window, ev: ^wayland.Event, events: ^[dynamic]Event) -> (err: Error) {
	if ev.object == w.seat && ev.opcode == WL_SEAT_EVENT_CAPABILITIES {
		caps := arg_uint(ev) or_return
		w.seat_caps = caps
		if w.surface != 0 {
			update_capabilities(w, caps) or_return
		}
		return nil
	}
	if ev.object == w.keyboard && w.keyboard != 0 {
		return keyboard_event(w, ev, events)
	}
	if ev.object == w.pointer && w.pointer != 0 {
		return pointer_event(w, ev, events)
	}
	return nil
}

// Reconciles input objects with the last seat capabilities.
@(private, require_results)
update_capabilities :: proc(w: ^Window, caps: u32) -> Error {
	if caps & SEAT_CAPABILITY_KEYBOARD != 0 && w.keyboard == 0 {
		w.keyboard = create_child(w, w.seat, WL_SEAT_REQUEST_GET_KEYBOARD, 0) or_return
	} else if caps & SEAT_CAPABILITY_KEYBOARD == 0 && w.keyboard != 0 {
		if w.seat_version >= 3 {
			request_empty(w, w.keyboard, WL_KEYBOARD_REQUEST_RELEASE) or_return
		}
		w.keyboard = 0
		set_repeat(w, false) or_return
	}
	if caps & SEAT_CAPABILITY_POINTER != 0 && w.pointer == 0 {
		w.pointer = create_child(w, w.seat, WL_SEAT_REQUEST_GET_POINTER, 0) or_return
		if w.cursor_manager != 0 {
			w.cursor_device = create_child(
				w,
				w.cursor_manager,
				WP_CURSOR_SHAPE_MANAGER_V1_REQUEST_GET_POINTER,
				w.pointer,
			) or_return
		}
	} else if caps & SEAT_CAPABILITY_POINTER == 0 && w.pointer != 0 {
		if w.cursor_device != 0 {
			request_empty(w, w.cursor_device, WP_CURSOR_SHAPE_DEVICE_V1_REQUEST_DESTROY) or_return
			w.cursor_device = 0
		}
		if w.seat_version >= 3 {
			request_empty(w, w.pointer, WL_POINTER_REQUEST_RELEASE) or_return
		}
		w.pointer = 0
	}
	return nil
}

// Handles keyboard state, focus, and repeat settings.
@(private, require_results)
keyboard_event :: proc(w: ^Window, ev: ^wayland.Event, events: ^[dynamic]Event) -> (err: Error) {
	switch ev.opcode {
	case WL_KEYBOARD_EVENT_KEYMAP:
		format := arg_uint(ev) or_return
		size := arg_uint(ev) or_return
		fd, fe := wayland.take_fd(&w.conn)
		if fe != nil {
			return fe
		}
		if format == KEYMAP_FORMAT_XKB_V1 {
			return xkb.set_keymap_fd(&w.xkb, fd, size)
		}
		_ = linux.close(fd)
	case WL_KEYBOARD_EVENT_ENTER:
		w.last_serial = arg_uint(ev) or_return
		w.focused = true
	case WL_KEYBOARD_EVENT_LEAVE:
		if w.focused {
			append(events, Focus_Lost{}) or_return
		}
		w.focused = false
		set_repeat(w, false) or_return
	case WL_KEYBOARD_EVENT_KEY:
		serial := arg_uint(ev) or_return
		_ = arg_uint(ev) or_return
		code := arg_uint(ev) or_return
		state := arg_uint(ev) or_return
		if state == INPUT_STATE_PRESSED {
			w.last_serial = serial
			sym := emit_key(w, code, events) or_return
			if sym != xkb.KEY_RETURN && sym != xkb.KEY_KP_ENTER && sym != xkb.KEY_ESCAPE {
				w.repeat_key = code
				set_repeat(w, true) or_return
			}
		} else if w.repeating && w.repeat_key == code {
			set_repeat(w, false) or_return
		}
	case WL_KEYBOARD_EVENT_MODIFIERS:
		_ = arg_uint(ev) or_return
		depressed := arg_uint(ev) or_return
		latched := arg_uint(ev) or_return
		locked := arg_uint(ev) or_return
		group := arg_uint(ev) or_return
		xkb.update_mods(&w.xkb, depressed, latched, locked, group)
	case WL_KEYBOARD_EVENT_REPEAT_INFO:
		rate := arg_int(ev) or_return
		delay := arg_int(ev) or_return
		w.repeat_rate = max(rate, 0)
		w.repeat_delay = max(delay, 0)
		if w.repeat_rate == 0 {
			set_repeat(w, false) or_return
		}
	case:
	}
	return nil
}

// Handles pointer location, left clicks, scrolling, and cursor shape.
@(private, require_results)
pointer_event :: proc(w: ^Window, ev: ^wayland.Event, events: ^[dynamic]Event) -> (err: Error) {
	switch ev.opcode {
	case WL_POINTER_EVENT_ENTER:
		serial := arg_uint(ev) or_return
		_ = arg_object(ev) or_return
		x := arg_int(ev) or_return
		y := arg_int(ev) or_return
		w.pointer_x = x >> 8
		w.pointer_y = y >> 8
		if w.cursor_device != 0 {
			m: wayland.Message
			wayland.message_begin(&m, w.cursor_device, WP_CURSOR_SHAPE_DEVICE_V1_REQUEST_SET_SHAPE)
			wayland.put_uint(&m, serial)
			wayland.put_uint(&m, CURSOR_SHAPE_DEFAULT)
			wayland.send(&w.conn, &m) or_return
		}
		coalesced := false
		if len(events^) > 0 {
			_, is_motion := events^[len(events^) - 1].(Pointer_Motion)
			if is_motion {
				events^[len(events^) - 1] = Pointer_Motion{w.pointer_x, w.pointer_y}
				coalesced = true
			}
		}
		if !coalesced {
			append(events, Pointer_Motion{w.pointer_x, w.pointer_y}) or_return
		}
	case WL_POINTER_EVENT_LEAVE:
		append(events, Pointer_Leave{}) or_return
	case WL_POINTER_EVENT_MOTION:
		_ = arg_uint(ev) or_return
		x := arg_int(ev) or_return
		y := arg_int(ev) or_return
		w.pointer_x = x >> 8
		w.pointer_y = y >> 8
		coalesced := false
		if len(events^) > 0 {
			_, is_motion := events^[len(events^) - 1].(Pointer_Motion)
			if is_motion {
				events^[len(events^) - 1] = Pointer_Motion{w.pointer_x, w.pointer_y}
				coalesced = true
			}
		}
		if !coalesced {
			append(events, Pointer_Motion{w.pointer_x, w.pointer_y}) or_return
		}
	case WL_POINTER_EVENT_BUTTON:
		serial := arg_uint(ev) or_return
		_ = arg_uint(ev) or_return
		button := arg_uint(ev) or_return
		state := arg_uint(ev) or_return
		if button == BUTTON_LEFT && state == INPUT_STATE_PRESSED {
			w.last_serial = serial
			append(events, Click{w.pointer_x, w.pointer_y}) or_return
		}
	case WL_POINTER_EVENT_AXIS:
		_ = arg_uint(ev) or_return
		axis := arg_uint(ev) or_return
		value := arg_int(ev) or_return
		if axis == POINTER_AXIS_VERTICAL {
			rows := scroll_rows(&w.scroll_acc, f64(value) / 256)
			if rows != 0 {
				append(events, Scroll{rows}) or_return
			}
		}
	case:
	}
	return nil
}
