package app

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"

SHORTCUT_PATH :: "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/opaste/"
MEDIA_KEYS_SCHEMA :: "org.gnome.settings-daemon.plugins.media-keys"
CUSTOM_KEYBINDING_SCHEMA :: "org.gnome.settings-daemon.plugins.media-keys.custom-keybinding"
SHELL_KEYBINDINGS_SCHEMA :: "org.gnome.shell.keybindings"
MESSAGE_TRAY_KEY :: "toggle-message-tray"
SHORTCUT_BINDING :: "<Super>v"

// Reports whether a path needs no shell quoting; % is handled separately as %%.
@(private = "file")
shell_safe :: proc(path: string) -> bool {
	for i in 0 ..< len(path) {
		switch path[i] {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '/', '.', '_', '-', '+', '=', ':', ',', '@', '%':
		case:
			return false
		}
	}
	return true
}

// Builds the shortcut command for GLib's launcher: shell-quotes the path when needed and writes % as %%.
@(require_results)
shortcut_command :: proc(
	exe: string,
	allocator := context.allocator,
) -> (
	command: string,
	err: runtime.Allocator_Error,
) {
	b := strings.builder_make(allocator) or_return
	defer if err != nil {
		strings.builder_destroy(&b)
	}
	quoted := !shell_safe(exe)
	if quoted {
		strings.write_byte(&b, '\'') or_return
	}
	for i in 0 ..< len(exe) {
		c := exe[i]
		switch c {
		case '\'':
			strings.write_string(&b, `'\''`) or_return
		case '%':
			strings.write_string(&b, "%%") or_return
		case:
			strings.write_byte(&b, c) or_return
		}
	}
	if quoted {
		strings.write_byte(&b, '\'') or_return
	}
	strings.write_string(&b, " toggle") or_return
	return strings.to_string(b), nil
}

// Installs the GNOME custom shortcut and releases its default binding when needed.
@(require_results)
gnome_shortcut_setup :: proc() -> (message: string, ok: bool) {
	current, success := gsettings("get", MEDIA_KEYS_SCHEMA, "custom-keybindings")
	if !success {
		return current, false
	}
	list, fresh, valid := edit_gsettings_list(current, SHORTCUT_PATH, true, context.temp_allocator)
	if !valid {
		return "invalid GSettings list", false
	}
	schema := fmt.tprintf("%s:%s", CUSTOM_KEYBINDING_SCHEMA, SHORTCUT_PATH)
	exe, err := os.get_executable_path(context.temp_allocator)
	if err != nil {
		return fmt.tprintf("%v", err), false
	}
	line, line_err := shortcut_command(exe, context.temp_allocator)
	if line_err != nil {
		return fmt.tprintf("%v", line_err), false
	}
	command, alloc_err := gvariant_string(line, context.temp_allocator)
	if alloc_err != nil {
		return fmt.tprintf("%v", alloc_err), false
	}
	message, success = gsettings("set", schema, "command", command)
	if !success {
		return message, false
	}
	if fresh {
		message, success = gsettings("set", schema, "name", "'opaste'")
		if !success {
			return message, false
		}
		message, success = gsettings("set", schema, "binding", "'<Super>v'")
		if !success {
			return message, false
		}
		message, success = gsettings("set", MEDIA_KEYS_SCHEMA, "custom-keybindings", list)
		if !success {
			return message, false
		}
	}
	binding, got_binding := gsettings("get", schema, "binding")
	if !got_binding {
		return binding, false
	}
	value, parsed := parse_gvariant_string(binding)
	if !parsed {
		return "invalid GSettings shortcut binding", false
	}
	if strings.equal_fold(value, SHORTCUT_BINDING) {
		for item in ([2]string{"<Super>v", "<Super>V"}) {
			message, success = update_gsettings_list(
				SHELL_KEYBINDINGS_SCHEMA,
				MESSAGE_TRAY_KEY,
				item,
				false,
			)
			if !success {
				return message, false
			}
		}
	}
	if fresh {
		fmt.eprintln("opaste: Super+V opens the opaste popup")
	}
	return "", true
}

// Removes the GNOME custom shortcut and restores the notification shortcut.
gnome_shortcut_remove :: proc() {
	_, _ = update_gsettings_list(MEDIA_KEYS_SCHEMA, "custom-keybindings", SHORTCUT_PATH, false)
	schema := fmt.tprintf("%s:%s", CUSTOM_KEYBINDING_SCHEMA, SHORTCUT_PATH)
	for key in ([3]string{"name", "command", "binding"}) {
		_, _ = gsettings("reset", schema, key)
	}
	current, ok := gsettings("get", SHELL_KEYBINDINGS_SCHEMA, MESSAGE_TRAY_KEY)
	if !ok {
		return
	}
	_, lower_missing, valid := edit_gsettings_list(
		current,
		"<Super>v",
		true,
		context.temp_allocator,
	)
	if !valid || !lower_missing {
		return
	}
	_, upper_missing, upper_valid := edit_gsettings_list(
		current,
		"<Super>V",
		true,
		context.temp_allocator,
	)
	if upper_valid && upper_missing {
		_, _ = update_gsettings_list(
			SHELL_KEYBINDINGS_SCHEMA,
			MESSAGE_TRAY_KEY,
			SHORTCUT_BINDING,
			true,
		)
	}
}

// Binds the opaste GNOME shortcut and updates the message tray conflict.
@(require_results)
gnome_shortcut_bind :: proc(accel: string) -> (message: string, ok: bool) {
	current, success := gsettings("get", MEDIA_KEYS_SCHEMA, "custom-keybindings")
	if !success {
		return current, false
	}
	_, missing, valid := edit_gsettings_list(current, SHORTCUT_PATH, true, context.temp_allocator)
	if !valid {
		return "invalid GSettings list", false
	}
	if missing {
		message, success = gnome_shortcut_setup()
		if !success {
			return message, false
		}
	}
	schema := fmt.tprintf("%s:%s", CUSTOM_KEYBINDING_SCHEMA, SHORTCUT_PATH)
	value, err := gvariant_string(accel, context.temp_allocator)
	if err != nil {
		return fmt.tprintf("%v", err), false
	}
	message, success = gsettings("set", schema, "binding", value)
	if !success {
		return message, false
	}
	if strings.equal_fold(accel, SHORTCUT_BINDING) {
		for item in ([2]string{"<Super>v", "<Super>V"}) {
			message, success = update_gsettings_list(
				SHELL_KEYBINDINGS_SCHEMA,
				MESSAGE_TRAY_KEY,
				item,
				false,
			)
			if !success {
				return message, false
			}
		}
	} else {
		current, success = gsettings("get", SHELL_KEYBINDINGS_SCHEMA, MESSAGE_TRAY_KEY)
		if !success {
			return current, false
		}
		_, lower, valid_lower := edit_gsettings_list(
			current,
			"<Super>v",
			true,
			context.temp_allocator,
		)
		_, upper, valid_upper := edit_gsettings_list(
			current,
			"<Super>V",
			true,
			context.temp_allocator,
		)
		if !valid_lower || !valid_upper {
			return "invalid GSettings list", false
		}
		if lower && upper {
			return update_gsettings_list(
				SHELL_KEYBINDINGS_SCHEMA,
				MESSAGE_TRAY_KEY,
				SHORTCUT_BINDING,
				true,
			)
		}
	}
	return "", true
}
