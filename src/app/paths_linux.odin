package app

import "core:os"
import "core:strings"

GNOME_EXTENSION_UUID :: "opaste@opaste"
GNOME_ICON_FILE :: "gnome-icon"

// Resolves an XDG base directory or its home-directory fallback.
@(require_results)
base_dir :: proc(
	variable, fallback: string,
	allocator := context.allocator,
) -> (
	dir: string,
	ok: bool,
) {
	xdg, _ := os.lookup_env(variable, context.temp_allocator)
	if len(xdg) > 0 && xdg[0] == '/' {
		result, err := strings.clone(xdg, allocator)
		return result, err == nil
	}
	home, _ := os.lookup_env("HOME", context.temp_allocator)
	if home == "" {
		return "", false
	}
	result, err := strings.concatenate({home, fallback}, allocator)
	return result, err == nil
}

// Resolves the user's history data directory.
@(require_results)
data_dir :: proc(allocator := context.allocator) -> (dir: string, ok: bool) {
	base, found := base_dir("XDG_DATA_HOME", "/.local/share", context.temp_allocator)
	if !found {
		return "", false
	}
	result, err := strings.concatenate({base, "/opaste"}, allocator)
	return result, err == nil
}

// Resolves the user's configuration directory.
@(require_results)
config_dir :: proc(allocator := context.allocator) -> (dir: string, ok: bool) {
	base, found := base_dir("XDG_CONFIG_HOME", "/.config", context.temp_allocator)
	if !found {
		return "", false
	}
	result, err := strings.concatenate({base, "/opaste"}, allocator)
	return result, err == nil
}

// Resolves the GNOME Shell extension directory.
@(require_results)
gnome_extension_dir :: proc(allocator := context.allocator) -> (dir: string, ok: bool) {
	base, found := base_dir("XDG_DATA_HOME", "/.local/share", context.temp_allocator)
	if !found {
		return "", false
	}
	result, err := strings.concatenate(
		{base, "/gnome-shell/extensions/", GNOME_EXTENSION_UUID},
		allocator,
	)
	return result, err == nil
}

// Resolves the app icon path in the user's hicolor icon theme.
@(require_results)
app_icon_path :: proc(allocator := context.allocator, name := "opaste.svg") -> (path: string, ok: bool) {
	base, found := base_dir("XDG_DATA_HOME", "/.local/share", context.temp_allocator)
	if !found {
		return "", false
	}
	result, err := strings.concatenate({base, "/icons/hicolor/scalable/apps/", name}, allocator)
	return result, err == nil
}

// Resolves the desktop entry path; its name matches the popup window's app_id.
@(require_results)
desktop_entry_path :: proc(allocator := context.allocator) -> (path: string, ok: bool) {
	base, found := base_dir("XDG_DATA_HOME", "/.local/share", context.temp_allocator)
	if !found {
		return "", false
	}
	result, err := strings.concatenate({base, "/applications/opaste.desktop"}, allocator)
	return result, err == nil
}

// Resolves the login autostart entry path.
@(require_results)
autostart_path :: proc(allocator := context.allocator) -> (path: string, ok: bool) {
	base, found := base_dir("XDG_CONFIG_HOME", "/.config", context.temp_allocator)
	if !found {
		return "", false
	}
	result, err := strings.concatenate({base, "/autostart/opaste.desktop"}, allocator)
	return result, err == nil
}
