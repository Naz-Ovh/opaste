package app

import "core:fmt"
import "core:os"
import "core:strings"

GNOME_METADATA :: #load("../../build/gnome-extension/metadata.json", string)
GNOME_EXTENSION :: #load("../../build/gnome-extension/extension.js", string)
// The panel icon uses the user's icon theme so GNOME can recolor it.
GNOME_PANEL_ICON :: #load("../../design/logo/opaste-symbolic.svg", string)
GNOME_PANEL_ICON_FILE :: "opaste-symbolic.svg"

// What GNOME setup did to the extension files; GNOME Shell loads new files only at login.
Gnome_Setup_Result :: enum {
	Unchanged,
	Installed,
	Updated,
}

// Installs the embedded extension files, rewriting only those that differ.
@(require_results)
install_extension_files :: proc(ext_dir: string) -> (result: Gnome_Setup_Result, err: Error) {
	names := [2]string{"metadata.json", "extension.js"}
	contents := [2]string{GNOME_METADATA, GNOME_EXTENSION}
	for name, i in names {
		path, e := os.join_path({ext_dir, name}, context.temp_allocator)
		if e != nil {
			return result, e
		}
		existed := os.exists(path)
		changed, we := write_file_if_changed(path, contents[i])
		if we != nil {
			return result, we
		}
		if !changed {
			continue
		}
		if !existed {
			result = .Installed
		} else if result != .Installed {
			result = .Updated
		}
	}
	// Older versions installed the panel icon beside extension.js.
	legacy_icon := os.join_path({ext_dir, GNOME_PANEL_ICON_FILE}, context.temp_allocator) or_return
	if remove_err := os.remove(legacy_icon); remove_err != nil && remove_err != .Not_Exist {
		return result, remove_err
	}
	return result, nil
}

// Removes the installed extension directory.
@(require_results)
remove_extension_files :: proc(ext_dir: string) -> Error {
	err := os.remove_all(ext_dir)
	if err == .Not_Exist {
		return nil
	}
	return err
}

// Changes the extension's optional panel icon flag.
@(require_results)
set_gnome_icon :: proc(config_dir: string, enabled: bool) -> Error {
	path, err := os.join_path({config_dir, GNOME_ICON_FILE}, context.temp_allocator)
	if err != nil {
		return err
	}
	if enabled {
		if e := os.make_directory_all(config_dir); e != nil && e != .Exist {
			return e
		}
		file, e := os.open(path, {.Write, .Create, .Excl}, os.perm(0o644))
		if e == .Exist {
			return nil
		}
		if e != nil {
			return e
		}
		return os.close(file)
	}
	e := os.remove(path)
	if e == .Not_Exist {
		return nil
	}
	return e
}

// Runs the GNOME extension management tool.
@(require_results)
gnome_extensions_tool :: proc(action: string) -> (ok: bool, message: string) {
	state, _, stderr, err := os.process_exec(
		{command = {"gnome-extensions", action, GNOME_EXTENSION_UUID}},
		context.temp_allocator,
	)
	if err != nil {
		return false, fmt.tprintf("%v", err)
	}
	message = string(stderr)
	if i := strings.index_byte(message, '\n'); i >= 0 {
		message = message[:i]
	}
	return state.exited && state.exit_code == 0, message
}

// Installs and enables the GNOME extension; safe to repeat, as each step skips what already matches.
@(require_results)
gnome_setup :: proc() -> (result: Gnome_Setup_Result, err: Error) {
	dir, ok := gnome_extension_dir(context.temp_allocator)
	if !ok {
		return result, Daemon_Error.No_Data_Dir
	}
	icon, icon_ok := app_icon_path(context.temp_allocator)
	panel_icon, panel_icon_ok := app_icon_path(context.temp_allocator, name = GNOME_PANEL_ICON_FILE)
	entry, entry_ok := desktop_entry_path(context.temp_allocator)
	if !icon_ok || !panel_icon_ok || !entry_ok {
		return result, Daemon_Error.No_Data_Dir
	}
	_ = write_file_if_changed(panel_icon, GNOME_PANEL_ICON) or_return
	result = install_extension_files(dir) or_return
	if desktop_err := install_desktop_files(icon, entry); desktop_err != nil {
		return result, desktop_err
	}
	config, found := config_dir(context.temp_allocator)
	if !found {
		return result, Daemon_Error.No_Data_Dir
	}
	// The extension watches a file in this folder; a missing folder makes GLib poll for it.
	if dir_err := os.make_directory_all(config); dir_err != nil && dir_err != .Exist {
		return result, dir_err
	}
	message, enabled := update_gsettings_list(
		"org.gnome.shell",
		"enabled-extensions",
		GNOME_EXTENSION_UUID,
		true,
	)
	if enabled {
		message, enabled = update_gsettings_list(
			"org.gnome.shell",
			"disabled-extensions",
			GNOME_EXTENSION_UUID,
			false,
		)
	}
	if enabled {
		message, enabled = gsettings("get", "org.gnome.shell", "disable-user-extensions")
		if enabled && strings.trim_space(message) == "true" {
			message, enabled = gsettings(
				"set",
				"org.gnome.shell",
				"disable-user-extensions",
				"false",
			)
			if enabled {
				fmt.eprintln("opaste: turned on GNOME user extensions")
			}
		}
	}
	if !enabled {
		fmt.eprintfln("opaste: GNOME extension installed, but enabling it failed: %s", message)
		return result, Daemon_Error.Gnome_Enable_Failed
	}
	message, enabled = gnome_shortcut_setup()
	if !enabled {
		fmt.eprintfln("opaste: GNOME extension enabled, but setting Super+V failed: %s", message)
		return result, Daemon_Error.Gnome_Shortcut_Failed
	}
	path, path_ok := autostart_path(context.temp_allocator)
	if !path_ok {
		return result, Daemon_Error.No_Data_Dir
	}
	if write_err := write_autostart(path); write_err != nil {
		fmt.eprintfln("opaste: could not write the login autostart entry: %v", write_err)
		return result, Daemon_Error.Autostart_Failed
	}
	return result, nil
}

// Disables and removes the GNOME extension.
@(require_results)
gnome_remove :: proc() -> Error {
	gnome_shortcut_remove()
	path, found := autostart_path(context.temp_allocator)
	if !found {
		return Daemon_Error.No_Data_Dir
	}
	if err := remove_autostart(path); err != nil {
		return err
	}
	icon, icon_ok := app_icon_path(context.temp_allocator)
	panel_icon, panel_icon_ok := app_icon_path(context.temp_allocator, name = GNOME_PANEL_ICON_FILE)
	entry, entry_ok := desktop_entry_path(context.temp_allocator)
	if !icon_ok || !panel_icon_ok || !entry_ok {
		return Daemon_Error.No_Data_Dir
	}
	if err := remove_desktop_files(icon, entry); err != nil {
		return err
	}
	if err := os.remove(panel_icon); err != nil && err != .Not_Exist {
		return err
	}
	_, _ = gnome_extensions_tool("disable")
	_, _ = update_gsettings_list(
		"org.gnome.shell",
		"enabled-extensions",
		GNOME_EXTENSION_UUID,
		false,
	)
	dir, ok := gnome_extension_dir(context.temp_allocator)
	if !ok {
		return Daemon_Error.No_Data_Dir
	}
	return remove_extension_files(dir)
}

// Changes the panel icon setting in the default configuration directory.
@(require_results)
gnome_icon :: proc(enabled: bool) -> Error {
	dir, ok := config_dir(context.temp_allocator)
	if !ok {
		return Daemon_Error.No_Data_Dir
	}
	return set_gnome_icon(dir, enabled)
}
