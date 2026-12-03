#+private
package app

import "../ipc"
import "../platform"
import "../store"
import "core:bytes"
import "core:os"
import "core:testing"

@(test)
test_commands :: proc(t: ^testing.T) {
	a: App
	testing.expect(t, !handle_command(&a, .Toggle) && a.popup_visible)
	testing.expect(t, !handle_command(&a, .Toggle) && !a.popup_visible)
	for _ in 0 ..< 2 {
		testing.expect(t, !handle_command(&a, .Show) && a.popup_visible)
	}
	before := a
	testing.expect(
		t,
		handle_command(&a, .Status) &&
		a.popup_visible == before.popup_visible &&
		a.quit == before.quit,
	)
	kinds := [3]ipc.Command_Kind{.Push_Clipboard, .None, .Status_Reply}
	for kind in kinds {
		testing.expect(
			t,
			!handle_command(&a, kind) &&
			a.popup_visible == before.popup_visible &&
			a.quit == before.quit,
		)
	}
	info := status_info(&a, 123)
	testing.expect_value(t, info, ipc.Status_Info{pid = 123, item_count = 0, popup_visible = true})
	for _ in 0 ..< 2 {
		testing.expect(t, !handle_command(&a, .Hide) && !a.popup_visible)
	}
	testing.expect(t, !handle_command(&a, .Quit) && a.quit)
}


// Captures and reloads clipboard history.
@(test)
test_clipboard_history :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "app-history-", context.allocator)
	testing.expect(t, err == nil)
	if err != nil {
		return
	}
	defer delete(dir)
	defer _ = os.remove_all(dir)
	a: App
	testing.expect(t, store.init(&a.store, dir) == nil)
	defer store.destroy(&a.store)
	a.history = true
	a.index_path, err = os.join_path({dir, "index.bin"}, context.allocator)
	testing.expect(t, err == nil)
	defer delete(a.index_path)
	texts := [3]string{"a", "a", "b"}
	for text, i in texts {
		testing.expect(t, handle_clipboard(&a, platform.Text_Copied{text = text}, 1) == nil)
		if i == 1 {
			testing.expect_value(t, store.count(&a.store), 1)
		}
	}
	testing.expect_value(t, store.count(&a.store), 2)
	reader: bytes.Reader
	payload: string = "image data"
	stream := bytes.reader_init(&reader, transmute([]byte)payload)
	testing.expect(
		t,
		handle_clipboard(&a, platform.Blob_Copied{mime = "image/png", source = stream}, 2) == nil,
	)
	testing.expect_value(t, store.count(&a.store), 3)
	meta, _, found := store.get(&a.store, store.ordered(&a.store)[0])
	testing.expect(t, found && meta.kind == .Image)
	fresh: store.Store
	testing.expect(t, store.init(&fresh, dir) == nil)
	defer store.destroy(&fresh)
	testing.expect(t, store.load_index(&fresh, a.index_path) == nil)
	testing.expect_value(t, store.count(&fresh), 3)
	testing.expect(t, handle_clipboard(&a, platform.Toggle_Popup{}, 3) == nil && a.popup_visible)
	testing.expect(t, handle_clipboard(&a, platform.Quit_Requested{}, 3) == nil && a.quit)
	testing.expect_value(t, status_info(&a, 123).item_count, 3)
	a.history = false
	testing.expect(t, handle_clipboard(&a, platform.Text_Copied{text = "c"}, 4) == nil)
	testing.expect_value(t, store.count(&a.store), 3)
}

@(test)
test_push_clipboard :: proc(t: ^testing.T) {
	reader: bytes.Reader
	for mime in ([3]string{"text/plain;charset=utf-8", "UTF8_STRING", "text/plain"}) {
		ev, ok := push_event({mime = mime, data = transmute([]byte)string("hello")}, &reader)
		text, is_text := ev.(platform.Text_Copied)
		testing.expect(t, ok && is_text && text.mime == mime && text.text == "hello")
	}
	png := [3]byte{1, 2, 3}
	ev, ok := push_event({mime = "image/png", data = png[:]}, &reader)
	blob, is_blob := ev.(platform.Blob_Copied)
	testing.expect(t, ok && is_blob && blob.mime == "image/png")
	_, ok = push_event({mime = "text/html", data = png[:]}, &reader)
	testing.expect(t, !ok)
	dir, err := os.make_directory_temp("", "app-push-", context.allocator)
	testing.expect(t, err == nil)
	if err != nil {
		return
	}
	defer delete(dir)
	defer _ = os.remove_all(dir)
	a: App
	testing.expect(t, store.init(&a.store, dir) == nil)
	defer store.destroy(&a.store)
	a.history = true
	text_ev, text_ok := push_event(
		{mime = "text/plain", data = transmute([]byte)string("hello")},
		&reader,
	)
	testing.expect(t, text_ok && handle_clipboard(&a, text_ev, 1) == nil)
	testing.expect_value(t, store.count(&a.store), 1)
	image_ev, image_ok := push_event({mime = "image/png", data = png[:]}, &reader)
	testing.expect(t, image_ok && handle_clipboard(&a, image_ev, 2) == nil)
	testing.expect_value(t, store.count(&a.store), 2)
	meta, _, found := store.get(&a.store, store.ordered(&a.store)[0])
	testing.expect(t, found && meta.kind == .Image && meta.size == 3)
}

when ODIN_OS == .Linux {
	@(test)
	test_gnome_files :: proc(t: ^testing.T) {
		dir, err := os.make_directory_temp("", "app-gnome-", context.allocator)
		if !testing.expect(t, err == nil) {
			return
		}
		defer delete(dir)
		defer _ = os.remove_all(dir)
		ext, pe := os.join_path({dir, "nested", "extension"}, context.allocator)
		if !testing.expect(t, pe == nil) {
			return
		}
		defer delete(ext)
		first, first_err := install_extension_files(ext)
		testing.expect(t, first_err == nil)
		testing.expect_value(t, first, Gnome_Setup_Result.Installed)
		again, again_err := install_extension_files(ext)
		testing.expect(t, again_err == nil)
		testing.expect_value(t, again, Gnome_Setup_Result.Unchanged)
		script, script_err := os.join_path({ext, "extension.js"}, context.allocator)
		if !testing.expect(t, script_err == nil) {
			return
		}
		defer delete(script)
		testing.expect(t, write_file_atomic(script, "// an older build") == nil)
		legacy_icon, legacy_err := os.join_path({ext, GNOME_PANEL_ICON_FILE}, context.allocator)
		if !testing.expect(t, legacy_err == nil) {
			return
		}
		defer delete(legacy_icon)
		testing.expect(t, write_file_atomic(legacy_icon, GNOME_PANEL_ICON) == nil)
		updated, updated_err := install_extension_files(ext)
		testing.expect(t, updated_err == nil)
		testing.expect_value(t, updated, Gnome_Setup_Result.Updated)
		files, list_err := os.read_all_directory_by_path(ext, context.allocator)
		if testing.expect(t, list_err == nil) {
			defer os.file_info_slice_delete(files, context.allocator)
			testing.expect_value(t, len(files), 2)
		}
		contents := [2]string{GNOME_METADATA, GNOME_EXTENSION}
		for name, i in ([2]string{"metadata.json", "extension.js"}) {
			path, e := os.join_path({ext, name}, context.allocator)
			if !testing.expect(t, e == nil) {
				return
			}
			defer delete(path)
			data, re := os.read_entire_file(path, context.allocator)
			if testing.expect(t, re == nil) {
				defer delete(data)
				testing.expect_value(t, string(data), contents[i])
			}
			info, se := os.stat(path, context.allocator)
			if testing.expect(t, se == nil) {
				defer os.file_info_delete(info, context.allocator)
				testing.expect_value(t, info.mode, os.perm(0o644))
			}
		}
		testing.expect(t, GNOME_EXTENSION_UUID == "opaste@opaste")
		testing.expect(
			t,
			bytes.contains(
				transmute([]byte)GNOME_METADATA,
				transmute([]byte)string("\"uuid\": \"opaste@opaste\""),
			),
		)
		testing.expect(t, remove_extension_files(ext) == nil)
		_, se := os.stat(ext, context.allocator)
		testing.expect(t, se == .Not_Exist)
		testing.expect(t, remove_extension_files(ext) == nil)
		config, ce := os.join_path({dir, "config"}, context.allocator)
		if !testing.expect(t, ce == nil) {
			return
		}
		defer delete(config)
		icon, ie := os.join_path({config, GNOME_ICON_FILE}, context.allocator)
		if !testing.expect(t, ie == nil) {
			return
		}
		defer delete(icon)
		testing.expect(t, set_gnome_icon(config, true) == nil)
		testing.expect(t, set_gnome_icon(config, true) == nil)
		info, stat_err := os.stat(icon, context.allocator)
		if testing.expect(t, stat_err == nil) {
			defer os.file_info_delete(info, context.allocator)
			testing.expect_value(t, info.mode, os.perm(0o644))
			testing.expect_value(t, info.size, 0)
		}
		testing.expect(t, set_gnome_icon(config, false) == nil)
		_, stat_err = os.stat(icon, context.allocator)
		testing.expect(t, stat_err == .Not_Exist)
		testing.expect(t, set_gnome_icon(config, false) == nil)
	}
}

when ODIN_OS == .Linux {
	@(test)
	test_edit_gsettings_list :: proc(t: ^testing.T) {
		cases := []struct {
			input:    string,
			present:  bool,
			expected: string,
			changed:  bool,
		} {
			{"@as []", true, "['opaste@opaste']", true},
			{"['a', 'b']", true, "['a', 'b', 'opaste@opaste']", true},
			{"['a', 'opaste@opaste']", true, "['a', 'opaste@opaste']", false},
			{"['a', 'opaste@opaste', 'b']", false, "['a', 'b']", true},
			{"['opaste@opaste']", false, "@as []", true},
			{"['a']", false, "['a']", false},
			{" \n [ 'a' , 'b' ] \n", true, "['a', 'b', 'opaste@opaste']", true},
			{"['opaste@opaste', 'opaste@opaste']", false, "@as []", true},
		}
		for c in cases {
			value, changed, ok := edit_gsettings_list(
				c.input,
				GNOME_EXTENSION_UUID,
				c.present,
				context.allocator,
			)
			testing.expect(t, ok)
			testing.expect_value(t, value, c.expected)
			testing.expect_value(t, changed, c.changed)
			if value != "@as []" {
				delete(value)
			}
		}
		for input in ([4]string{"invalid", "['a',]", "[a]", "['a'] trailing"}) {
			_, _, ok := edit_gsettings_list(input, GNOME_EXTENSION_UUID, true, context.allocator)
			testing.expect(t, !ok)
		}
	}
}

when ODIN_OS == .Linux {
	// Checks GVariant string encoding, parsing, and shortcut list edits.
	@(test)
	test_shortcut_gvariant :: proc(t: ^testing.T) {
		cases := [3]struct {
			input, expected: string,
		}{{"plain", "'plain'"}, {"a'b", "'a\\'b'"}, {"a\\b", "'a\\\\b'"}}
		for c in cases {
			value, err := gvariant_string(c.input, context.allocator)
			if testing.expect(t, err == nil) {
				defer delete(value)
				testing.expect_value(t, value, c.expected)
			}
		}
		parsed, ok := parse_gvariant_string("'<Super>v'\n")
		testing.expect(t, ok && parsed == "<Super>v")
		parsed, ok = parse_gvariant_string("''")
		testing.expect(t, ok && parsed == "")
		_, ok = parse_gvariant_string("'missing")
		testing.expect(t, !ok)
		_, ok = parse_gvariant_string("'a\\b'")
		testing.expect(t, !ok)
		value, changed, valid := edit_gsettings_list(
			"['<Super>v', '<Super>m']",
			"<Super>v",
			false,
			context.allocator,
		)
		if testing.expect(t, valid) {
			defer delete(value)
			testing.expect(t, changed && value == "['<Super>m']")
		}
		value, changed, valid = edit_gsettings_list(
			"@as []",
			SHORTCUT_PATH,
			true,
			context.allocator,
		)
		if testing.expect(t, valid) {
			defer delete(value)
			testing.expect(t, changed && value == "['" + SHORTCUT_PATH + "']")
		}
	}
}

when ODIN_OS == .Linux {
	// Checks shell quoting and % escaping in the GNOME shortcut command.
	@(test)
	test_shortcut_command :: proc(t: ^testing.T) {
		cases := [5]struct {
			exe, expected: string,
		} {
			{"/usr/bin/opaste", "/usr/bin/opaste toggle"},
			{"/home/My Name/bin/opaste", "'/home/My Name/bin/opaste' toggle"},
			{"/a/it's/opaste", `'/a/it'\''s/opaste' toggle`},
			{"/100%/opaste", "/100%%/opaste toggle"},
			{"/a $x/opaste", "'/a $x/opaste' toggle"},
		}
		for c in cases {
			command, err := shortcut_command(c.exe, context.allocator)
			if testing.expect(t, err == nil) {
				defer delete(command)
				testing.expect_value(t, command, c.expected)
			}
		}
	}
}

when ODIN_OS == .Linux {
	// Checks the generated login autostart entry.
	@(test)
	test_autostart_entry :: proc(t: ^testing.T) {
		entry, err := autostart_entry("/usr/bin/opaste", context.allocator)
		if testing.expect(t, err == nil) {
			defer delete(entry)
			testing.expect_value(
				t,
				entry,
				"[Desktop Entry]\nType=Application\nName=opaste\nComment=Clipboard history daemon\nExec=/usr/bin/opaste daemon\nNoDisplay=true\nX-GNOME-Autostart-enabled=true\n",
			)
		}
	}
}

when ODIN_OS == .Linux {
	// Checks atomic installation and removal in a temporary directory.
	@(test)
	test_autostart_file :: proc(t: ^testing.T) {
		dir, err := os.make_directory_temp("", "autostart-test-", context.allocator)
		if !testing.expect(t, err == nil) {
			return
		}
		defer delete(dir)
		defer _ = os.remove_all(dir)
		path, join_err := os.join_path({dir, "autostart", "opaste.desktop"}, context.allocator)
		if !testing.expect(t, join_err == nil) {
			return
		}
		defer delete(path)
		testing.expect(t, write_autostart(path) == nil)
		data, read_err := os.read_entire_file(path, context.allocator)
		if testing.expect(t, read_err == nil) {
			defer delete(data)
			exe, exe_err := os.get_executable_path(context.allocator)
			if testing.expect(t, exe_err == nil) {
				defer delete(exe)
				entry, entry_err := autostart_entry(exe, context.allocator)
				if testing.expect(t, entry_err == nil) {
					defer delete(entry)
					testing.expect_value(t, string(data), entry)
				}
			}
		}
		info, stat_err := os.stat(path, context.allocator)
		if testing.expect(t, stat_err == nil) {
			defer os.file_info_delete(info, context.allocator)
			testing.expect_value(t, info.mode, os.perm(0o644))
		}
		testing.expect(t, remove_autostart(path) == nil)
		testing.expect(t, remove_autostart(path) == nil)
	}
}

// Checks selection MIME mapping and zero-value teardown.
when ODIN_OS == .Linux {
	@(test)
	test_popup_mime_and_zero_hide :: proc(t: ^testing.T) {
		testing.expect_value(t, popup_mime(.Text), "text/plain;charset=utf-8")
		testing.expect_value(t, popup_mime(.Image), "image/png")
		v: Popup_View
		d: Daemon
		popup_hide(&v, &d)
		testing.expect(t, !v.shown && !d.app.popup_visible && !v.wait_registered)
	}
}
