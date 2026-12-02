package app

import "../gui"
import "../gui/popup"
import "../platform"
import "../store"
import "../text"
import "core:fmt"
import vmem "core:mem/virtual"
import "core:sys/linux"
// Popup_Open_Error retains the original library error for reporting.
Popup_Open_Error :: union #shared_nil {
	gui.Error,
	text.Error,
}

// Popup_View owns resources that exist while the popup is visible.
Popup_View :: struct {
	arena:                  vmem.Arena,
	show_error:             Popup_Open_Error,
	win:                    gui.Window,
	engine:                 text.Engine,
	state:                  popup.Popup,
	shown, wait_registered: bool,
	registered_fd:          linux.Fd,
	pixel_size:             i32,
	thumbnails:             [dynamic]Thumbnail,
}

// Returns the selection MIME type for a history kind.
popup_mime :: proc(kind: store.Clip_Kind) -> string {
	switch kind {
	case .Text:
		return "text/plain;charset=utf-8"
	case .Image:
		return "image/png"
	}
	return ""
}

// Converts a GUI error while retaining its details for the daemon log.
@(private, require_results)
popup_gui_error :: proc(v: ^Popup_View, err: gui.Error) -> Error {
	if err == nil {
		return nil
	}
	v.show_error = err
	return Daemon_Error.Popup_Failed
}

// Converts a text error while retaining its details for the daemon log.
@(private, require_results)
popup_text_error :: proc(v: ^Popup_View, err: text.Error) -> Error {
	if err == nil {
		return nil
	}
	v.show_error = err
	return Daemon_Error.Popup_Failed
}

// Opens the popup and registers its wait descriptor.
@(require_results)
popup_show :: proc(v: ^Popup_View, d: ^Popup_Child) -> (err: Error) {
	defer if err != nil {
		popup_child_hide(v, d)
	}
	defer d.app.activation_token_len = 0
	v.show_error = nil
	vmem.arena_init_growing(&v.arena) or_return
	allocator := vmem.arena_allocator(&v.arena)
	popup_gui_error(
		v,
		gui.open(&v.win, {"opaste", "opaste", 640, 440}, context.allocator),
	) or_return
	popup_text_error(v, text.load(&v.engine, allocator)) or_return
	popup.open(&v.state, &d.app.store, allocator) or_return
	w, h := gui.logical_size(&v.win)
	layout := popup_layout(w, h, gui.scale_120(&v.win))
	popup.set_visible_rows(&v.state, layout.visible_rows)
	token := string(d.app.activation_token[:d.app.activation_token_len])
	popup_gui_error(v, gui.activate(&v.win, token)) or_return
	if !v.wait_registered {
		fd := gui.wait_fd(&v.win)
		ev := linux.EPoll_Event {
			events = {.IN},
			data = {fd = fd},
		}
		linux.epoll_ctl(d.epoll_fd, .ADD, fd, &ev) or_return
		v.wait_registered = true
		v.registered_fd = fd
	}
	v.shown = true
	return nil
}

// Closes the GUI connection and removes its wait descriptor.
@(private)
popup_release_window :: proc(v: ^Popup_View, d: ^Popup_Child) {
	gui.close(&v.win)
	if v.wait_registered {
		_ = linux.epoll_ctl(d.epoll_fd, .DEL, v.registered_fd, nil)
		v.wait_registered = false
		v.registered_fd = 0
	}
}

// Releases popup resources while preserving a live clipboard source.
popup_child_hide :: proc(v: ^Popup_View, d: ^Popup_Child) {
	popup.close(&v.state)
	text.unload(&v.engine)
	gui.hide(&v.win)
	vmem.arena_destroy(&v.arena)
	store.destroy(&d.app.store)
	v.thumbnails = nil
	if gui.wait_fd(&v.win) == -1 {
		popup_release_window(v, d)
	}
	v.shown = false
	v.pixel_size = 0
	d.app.popup_visible = false
	platform.release_memory()
	if d.running {
		if !popup_send_command(d.channel, .Popup_Hidden) {
			d.running = false
		}
		if !gui.serving(&v.win) {
			d.running = false
		}
	}
}

// Applies an action returned by the popup state.
popup_action :: proc(v: ^Popup_View, d: ^Popup_Child, action: popup.Action) {
	switch a in action {
	case popup.Redraw:
		popup_draw(v, d)
	case popup.Close:
		popup_child_hide(v, d)
	case popup.Delete:
		popup_send_action(d, .Popup_Delete, a.handle)
	case popup.Toggle_Pin:
		popup_send_action(d, .Popup_Pin, a.handle)
	case popup.Copy:
		meta, _, ok := store.get(&d.app.store, a.handle)
		if !ok {
			return
		}
		data, err := store.load_payload(&d.app.store, a.handle, context.temp_allocator)
		if err != nil {
			fmt.eprintfln("opaste: popup: %v", err)
			return
		}
		selection_err := gui.set_selection(&v.win, popup_mime(meta.kind), data)
		if selection_err != nil {
			fmt.eprintfln("opaste: popup: %v", selection_err)
			return
		}
		popup_send_action(d, .Popup_Copied, a.handle)
		popup_child_hide(v, d)
	case nil:
	}
}

// Dispatches pending window and clipboard-source events.
popup_dispatch :: proc(v: ^Popup_View, d: ^Popup_Child) {
	events := make([dynamic]gui.Event, context.temp_allocator)
	err := gui.dispatch(&v.win, &events)
	if err != nil {
		fmt.eprintfln("opaste: popup: %v", err)
		if v.shown {
			popup_child_hide(v, d)
		} else {
			popup_release_window(v, d)
		}
		return
	}
	for event in events {
		if !v.shown {
			break
		}
		switch e in event {
		case popup.Key_Event:
			action, key_err := popup.handle_key(&v.state, &d.app.store, e)
			if key_err != nil {
				fmt.eprintfln("opaste: popup: %v", key_err)
			} else {
				popup_action(v, d, action)
			}
		case gui.Click:
			w, h := gui.logical_size(&v.win)
			row, ok := popup_row_at(popup_layout(w, h, gui.scale_120(&v.win)), e.y)
			if ok {
				popup_action(v, d, popup.click_row(&v.state, row))
			}
		case gui.Scroll:
			popup_action(v, d, popup.scroll(&v.state, int(e.rows)))
		case gui.Frame:
			popup_draw(v, d)
		case gui.Focus_Lost, gui.Closed:
			popup_child_hide(v, d)
		case nil:
		}
	}
	if !v.shown && !gui.serving(&v.win) && v.wait_registered {
		popup_release_window(v, d)
	}
}

// Refreshes visible results after a clipboard capture.
popup_refresh :: proc(v: ^Popup_View, d: ^Popup_Child) {
	if !v.shown {
		return
	}
	err := popup.refresh(&v.state, &d.app.store)
	if err != nil {
		fmt.eprintfln("opaste: popup: %v", err)
		return
	}
	popup_draw(v, d)
}
