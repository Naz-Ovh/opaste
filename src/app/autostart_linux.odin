package app

import "base:runtime"
import "core:io"
import "core:os"
import "core:strings"
import "core:sys/linux"

// Starts the daemon without waiting for it.
@(require_results)
start_daemon :: proc() -> os.Error {
	exe, err := os.get_executable_path(context.temp_allocator)
	if err != nil {
		return err
	}
	process, start_err := os.process_start(
		{command = {exe, "daemon"}, stdout = os.stdout, stderr = os.stderr},
	)
	if start_err != nil {
		return start_err
	}
	if process.handle != 0 && process.handle != ~uintptr(0) {
		_ = linux.close(linux.Fd(process.handle))
	}
	return nil
}

// Builds the desktop entry for the daemon executable.
@(require_results)
autostart_entry :: proc(
	exe: string,
	allocator := context.allocator,
) -> (
	string,
	runtime.Allocator_Error,
) {
	return strings.concatenate(
		{
			"[Desktop Entry]\nType=Application\nName=opaste\nComment=Clipboard history daemon\nExec=",
			exe,
			" daemon\nNoDisplay=true\nX-GNOME-Autostart-enabled=true\n",
		},
		allocator,
	)
}

// Atomically installs the login autostart entry.
@(require_results)
write_autostart :: proc(path: string) -> os.Error {
	exe, err := os.get_executable_path(context.temp_allocator)
	if err != nil {
		return err
	}
	entry, alloc_err := autostart_entry(exe, context.temp_allocator)
	if alloc_err != nil {
		return alloc_err
	}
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
	n, write_err := os.write(file, transmute([]byte)entry)
	close_err := os.close(file)
	if mode_err != nil {
		return mode_err
	}
	if write_err != nil {
		return write_err
	}
	if n != len(entry) {
		return io.Error.Short_Write
	}
	if close_err != nil {
		return close_err
	}
	return os.rename(tmp, path)
}

// Removes the login autostart entry if present.
@(require_results)
remove_autostart :: proc(path: string) -> os.Error {
	err := os.remove(path)
	if err == .Not_Exist {
		return nil
	}
	return err
}
