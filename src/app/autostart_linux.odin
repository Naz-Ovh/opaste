package app

import "base:runtime"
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
	entry: string,
	err: runtime.Allocator_Error,
) {
	arg := desktop_exec_arg(exe, context.temp_allocator) or_return
	return strings.concatenate(
		{
			"[Desktop Entry]\nType=Application\nName=opaste\nComment=Clipboard history daemon\nExec=",
			arg,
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
	_, write_err := write_file_if_changed(path, entry)
	return write_err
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
