package app

import "../config"
import "../gui"
import "../gui/popup"
import "../platform"
import "../store"
import "../text"
import "core:fmt"
import vmem "core:mem/virtual"
import "core:strings"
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
	first_frame_sent:       bool,
	registered_fd:          linux.Fd,
	settings:               config.Settings,
	pal:                    Palette,
	hits:                   [dynamic]Hit,
	heights:                [dynamic]i32,
	hover_delete:           int,
	thumbnails:             [dynamic]Thumbnail,
}

// Returns the selection MIME type for a history kind.
popup_mime :: proc(kind: store.Clip_Kind) -> string {
	switch kind {
	case .Text:
		return "text/plain;charset=utf-8"
	case .Image:
		return "image/png"
	case .Files:
		return "text/uri-list"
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
	v.hover_delete = -1
	v.show_error = nil
	vmem.arena_init_growing(&v.arena) or_return
	allocator := vmem.arena_allocator(&v.arena)
	popup_gui_error(
		v,
		gui.open(&v.win, {"opaste", "opaste", POPUP_WIDTH, 480}, context.allocator),
	) or_return
	popup_text_error(v, text.load(&v.engine, allocator)) or_return
	popup.open(&v.state, &d.app.store, allocator) or_return
	v.hits = make([dynamic]Hit, allocator)
	v.heights = make([dynamic]i32, allocator)
	v.thumbnails = make([dynamic]Thumbnail, allocator)
	v.settings = {}
	if dir, ok := config_dir(context.temp_allocator); ok {
		path, path_err := strings.concatenate({dir, "/config"}, context.temp_allocator)
		if path_err == nil {
			settings, load_err := config.load(path)
			if load_err == nil {
				v.settings = settings
			} else {
				fmt.eprintfln("opaste: popup: %v", load_err)
			}
		} else {
			fmt.eprintfln("opaste: popup: %v", path_err)
		}
	} else {
		fmt.eprintfln("opaste: popup: cannot locate configuration directory")
	}
	v.pal = palette(v.settings.theme)
	popup.set_settings(
		&v.state,
		int(v.settings.theme),
		len(config.Theme),
		config.limit_index(v.settings),
		len(config.HISTORY_LIMITS),
		config.hotkey(&v.settings),
	)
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
	popup_draw(v, d)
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
	v.hits = nil
	v.heights = nil
	if gui.wait_fd(&v.win) == -1 {
		popup_release_window(v, d)
	}
	v.hover_delete = -1
	v.shown = false
	v.first_frame_sent = false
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
	case popup.Set_Theme, popup.Set_Limit, popup.Set_Hotkey, popup.Reset_Hotkey:
		popup_apply_setting(v, d, action)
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
		offers: [3]gui.Selection_Offer
		offers[0] = {
			mime = popup_mime(meta.kind),
			data = data,
		}
		count := 1
		if meta.kind == .Files {
			gnome, plain, valid := file_offers_text(string(data), context.temp_allocator)
			if !valid {
				fmt.eprintfln("opaste: popup: cannot prepare file offers")
				return
			}
			offers[1] = {
				mime = "x-special/gnome-copied-files",
				data = transmute([]byte)gnome,
			}
			offers[2] = {
				mime = "text/plain;charset=utf-8",
				data = transmute([]byte)plain,
			}
			count = 3
		}
		selection_err := gui.set_selection(&v.win, offers[:count])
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
			scale := i32(gui.scale_120(&v.win))
			target, ok := ui_hit_at(v.hits[:], px(scale, e.x), px(scale, e.y))
			if ok {
				switch hit in target {
				case Hit_Row:
					popup_action(v, d, popup.click_row(&v.state, hit.row))
				case Hit_Delete:
					popup_action(v, d, popup.click_delete(&v.state, hit.row))
				case Hit_Page:
					popup_action(v, d, popup.pick_page(&v.state, hit.page))
				case Hit_Settings_Button:
					popup_action(v, d, popup.open_settings(&v.state))
				case Hit_Back:
					popup_action(v, d, popup.close_settings(&v.state))
				case Hit_Theme:
					popup_action(v, d, popup.choose_theme(&v.state, hit.theme))
				case Hit_Limit_Step:
					popup_action(v, d, popup.step_limit(&v.state, hit.delta))
				case Hit_Hotkey:
					popup_action(v, d, popup.start_recording(&v.state))
				case Hit_Reset:
					popup_action(v, d, popup.reset_hotkey(&v.state))
				case Hit_Search:
					v.state.focus = .List
					popup_action(v, d, popup.Redraw{})
				case nil:
				}
			}
		case gui.Pointer_Motion:
			if v.state.screen == .List {
				scale := i32(gui.scale_120(&v.win))
				target, ok := ui_hit_at(v.hits[:], px(scale, e.x), px(scale, e.y))
				new_hover := -1
				action: popup.Action
				if ok {
					#partial switch hit in target {
					case Hit_Row:
						action = popup.hover_row(&v.state, hit.row)
					case Hit_Delete:
						new_hover = hit.row
						action = popup.hover_row(&v.state, hit.row)
					}
				}
				if new_hover != v.hover_delete {
					v.hover_delete = new_hover
					if action == nil {
						action = popup.Redraw{}
					}
				}
				popup_action(v, d, action)
			}
		case gui.Pointer_Leave:
			if v.hover_delete != -1 {
				v.hover_delete = -1
				popup_action(v, d, popup.Redraw{})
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
