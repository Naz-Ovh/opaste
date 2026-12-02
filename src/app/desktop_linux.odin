package app

import "base:runtime"
import "core:io"
import "core:os"
import "core:strings"

// The app icon, installed into the user's hicolor icon theme as "opaste".
APP_ICON :: #load("../../design/logo/opaste-icon.svg", string)

// Characters that force an Exec argument into double quotes (Desktop Entry spec, plus CR).
EXEC_RESERVED :: " \t\n\r\"'\\><~|&;$*?#()`"

// Encodes a path as one Exec argument: quoted when needed, then escaped for a string value.
@(require_results)
desktop_exec_arg :: proc(
	path: string,
	allocator := context.allocator,
) -> (
	arg: string,
	err: runtime.Allocator_Error,
) {
	b := strings.builder_make(allocator) or_return
	defer if err != nil {
		strings.builder_destroy(&b)
	}
	quoted := strings.contains_any(path, EXEC_RESERVED)
	if quoted {
		strings.write_byte(&b, '"') or_return
	}
	for i in 0 ..< len(path) {
		c := path[i]
		switch c {
		case '%':
			strings.write_string(&b, "%%") or_return
		case '"', '`', '$':
			// Quoting adds one backslash; the string-value escape then doubles it.
			strings.write_string(&b, `\\`) or_return
			strings.write_byte(&b, c) or_return
		case '\\':
			strings.write_string(&b, `\\\\`) or_return
		case '\n':
			strings.write_string(&b, `\n`) or_return
		case '\t':
			strings.write_string(&b, `\t`) or_return
		case '\r':
			strings.write_string(&b, `\r`) or_return
		case:
			strings.write_byte(&b, c) or_return
		}
	}
	if quoted {
		strings.write_byte(&b, '"') or_return
	}
	return strings.to_string(b), nil
}

// Builds the hidden desktop entry that gives the popup window (app_id "opaste") its icon.
@(require_results)
desktop_entry :: proc(
	exe: string,
	allocator := context.allocator,
) -> (
	entry: string,
	err: runtime.Allocator_Error,
) {
	arg := desktop_exec_arg(exe, context.temp_allocator) or_return
	return strings.concatenate(
		{
			"[Desktop Entry]\nType=Application\nName=opaste\nComment=Clipboard history\nIcon=opaste\nExec=",
			arg,
			" toggle\nNoDisplay=true\n",
		},
		allocator,
	)
}

// Atomically writes a 0644 file, creating its folder first.
@(require_results)
write_file_atomic :: proc(path, contents: string) -> os.Error {
	dir, _ := os.split_path(path)
	if dir_err := os.make_directory_all(dir); dir_err != nil && dir_err != .Exist {
		return dir_err
	}
	file, temp_err := os.create_temp_file(dir, ".opaste-*")
	if temp_err != nil {
		return temp_err
	}
	tmp, name_err := strings.clone(os.name(file), context.temp_allocator)
	if name_err != nil {
		_ = os.close(file)
		return name_err
	}
	defer _ = os.remove(tmp)
	mode_err := os.fchmod(file, os.perm(0o644))
	n, write_err := os.write(file, transmute([]byte)contents)
	close_err := os.close(file)
	if mode_err != nil {
		return mode_err
	}
	if write_err != nil {
		return write_err
	}
	if n != len(contents) {
		return io.Error.Short_Write
	}
	if close_err != nil {
		return close_err
	}
	return os.rename(tmp, path)
}

// Writes a file atomically unless it already holds these contents; reports whether it wrote.
@(require_results)
write_file_if_changed :: proc(path, contents: string) -> (changed: bool, err: os.Error) {
	current, read_err := os.read_entire_file(path, context.temp_allocator)
	if read_err == nil && string(current) == contents {
		return false, nil
	}
	return true, write_file_atomic(path, contents)
}

// Installs the app icon and the desktop entry for the running executable.
@(require_results)
install_desktop_files :: proc(icon_path, entry_path: string) -> os.Error {
	exe, exe_err := os.get_executable_path(context.temp_allocator)
	if exe_err != nil {
		return exe_err
	}
	entry, alloc_err := desktop_entry(exe, context.temp_allocator)
	if alloc_err != nil {
		return alloc_err
	}
	_ = write_file_if_changed(icon_path, APP_ICON) or_return
	_ = write_file_if_changed(entry_path, entry) or_return
	return nil
}

// Removes the app icon and the desktop entry if present.
@(require_results)
remove_desktop_files :: proc(icon_path, entry_path: string) -> os.Error {
	for path in ([2]string{entry_path, icon_path}) {
		if err := os.remove(path); err != nil && err != .Not_Exist {
			return err
		}
	}
	return nil
}
