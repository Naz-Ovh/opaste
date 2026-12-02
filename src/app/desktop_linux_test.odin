package app

import "core:bytes"
import "core:os"
import "core:testing"

// Checks the hidden desktop entry that names the popup window's app and icon.
@(test)
test_desktop_entry :: proc(t: ^testing.T) {
	entry, err := desktop_entry("/usr/bin/opaste", context.allocator)
	if testing.expect(t, err == nil) {
		defer delete(entry)
		testing.expect_value(
			t,
			entry,
			"[Desktop Entry]\nType=Application\nName=opaste\nComment=Clipboard history\nIcon=opaste\nExec=/usr/bin/opaste toggle\nNoDisplay=true\n",
		)
	}
	testing.expect(t, bytes.has_prefix(transmute([]byte)APP_ICON, transmute([]byte)string("<svg")))
	testing.expect(t, bytes.has_prefix(transmute([]byte)GNOME_PANEL_ICON, transmute([]byte)string("<svg")))
}

// Checks Exec quoting and escaping for unusual executable paths.
@(test)
test_desktop_exec_arg :: proc(t: ^testing.T) {
	cases := [7]struct {
		path, expected: string,
	} {
		{"/usr/bin/opaste", "/usr/bin/opaste"},
		{"/home/My Name/.local/bin/opaste", `"/home/My Name/.local/bin/opaste"`},
		{`/a"b$c`, `"/a\\"b\\$c"`},
		{"/a`b", "\"/a\\\\`b\""},
		{`/a\b`, `"/a\\\\b"`},
		{"/100%/opaste", "/100%%/opaste"},
		{"/a\nb\tc", `"/a\nb\tc"`},
	}
	for c in cases {
		arg, err := desktop_exec_arg(c.path, context.allocator)
		if testing.expect(t, err == nil) {
			defer delete(arg)
			testing.expect_value(t, arg, c.expected)
		}
	}
	entry, err := desktop_entry("/home/My Name/opaste", context.allocator)
	if testing.expect(t, err == nil) {
		defer delete(entry)
		testing.expect(
			t,
			bytes.contains(
				transmute([]byte)entry,
				transmute([]byte)string("\nExec=\"/home/My Name/opaste\" toggle\n"),
			),
		)
	}
	auto, auto_err := autostart_entry("/home/My Name/opaste", context.allocator)
	if testing.expect(t, auto_err == nil) {
		defer delete(auto)
		testing.expect(
			t,
			bytes.contains(
				transmute([]byte)auto,
				transmute([]byte)string("\nExec=\"/home/My Name/opaste\" daemon\n"),
			),
		)
	}
}

// Checks atomic installation, replacement and removal of the icon and entry.
@(test)
test_desktop_files :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "desktop-test-", context.allocator)
	if !testing.expect(t, err == nil) {
		return
	}
	defer delete(dir)
	defer _ = os.remove_all(dir)
	icon, ie := os.join_path({dir, "icons", "hicolor", "scalable", "apps", "opaste.svg"}, context.allocator)
	if !testing.expect(t, ie == nil) {
		return
	}
	defer delete(icon)
	entry_path, ee := os.join_path({dir, "applications", "opaste.desktop"}, context.allocator)
	if !testing.expect(t, ee == nil) {
		return
	}
	defer delete(entry_path)
	testing.expect(t, install_desktop_files(icon, entry_path) == nil)
	testing.expect(t, install_desktop_files(icon, entry_path) == nil)
	exe, exe_err := os.get_executable_path(context.allocator)
	if !testing.expect(t, exe_err == nil) {
		return
	}
	defer delete(exe)
	entry, entry_err := desktop_entry(exe, context.allocator)
	if !testing.expect(t, entry_err == nil) {
		return
	}
	defer delete(entry)
	paths := [2]string{icon, entry_path}
	contents := [2]string{APP_ICON, entry}
	for path, i in paths {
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
	testing.expect(t, remove_desktop_files(icon, entry_path) == nil)
	for path in paths {
		_, se := os.stat(path, context.allocator)
		testing.expect(t, se == .Not_Exist)
	}
	testing.expect(t, remove_desktop_files(icon, entry_path) == nil)
}
