package app

import "../config"
import "../store"
import "core:strings"

// Popup_Rect stores a device-pixel rectangle.
Popup_Rect :: struct {
	x, y, w, h: i32,
}

// Converts logical pixels to rounded device pixels.
@(private)
px :: proc(scale: i32, logical: i32) -> i32 {
	return (logical * scale + 60) / 120
}

// Logical width of the popup.
POPUP_WIDTH :: 560
// Logical panel padding.
POPUP_PAD :: 14
// Logical spacing between panel sections.
POPUP_GAP :: 10
// Logical panel border width.
POPUP_BORDER :: 1
// Logical panel corner radius.
POPUP_RADIUS :: 14
// Logical search bar height.
TOP_HEIGHT :: 44
// Logical navigation height.
NAV_HEIGHT :: 28
// Logical spacing between rows.
LIST_GAP :: 4
// Maximum percentage of the usable screen height.
SCREEN_PERCENT :: 84
// Screen height used when the compositor does not report one.
FALLBACK_SCREEN_HEIGHT :: 800
// Logical height reserved for an empty list.
EMPTY_HEIGHT :: 36
// Maximum number of visible navigation slots.
MAX_PAGE_SLOTS :: 9

// Row_Kind describes the geometry of a clipboard entry.
Row_Kind :: enum u8 {
	Text,
	Multi,
	Image,
	File,
	Media,
}

// Returns the row category for an entry.
@(private)
row_kind :: proc(meta: store.Clip_Meta, text: string) -> Row_Kind {
	switch meta.kind {
	case .Image:
		return .Image
	case .Files:
		value := text
		if value == "" {
			value = meta.preview
		}
		if file_is_media(value) {
			return .Media
		}
		return .File
	case .Text:
		if strings.contains(strings.trim_right_space(meta.preview), "\n") {
			return .Multi
		}
		return .Text
	}
	return .Text
}

// Returns the logical height for a row category.
@(private)
row_height :: proc(kind: Row_Kind) -> i32 {
	switch kind {
	case .Text:
		return 36
	case .Multi, .File:
		return 52
	case .Image, .Media:
		return 72
	}
	return 36
}

// Returns the maximum logical popup height.
@(private)
max_popup_height :: proc(screen_height: i32) -> i32 {
	h := screen_height
	if h <= 0 {
		h = FALLBACK_SCREEN_HEIGHT
	}
	return h * SCREEN_PERCENT / 100
}

// Returns the logical height available to list rows.
@(private)
list_room :: proc(screen_height: i32) -> i32 {
	return max(
		72,
		max_popup_height(screen_height) -
		2 * POPUP_PAD -
		2 * POPUP_BORDER -
		TOP_HEIGHT -
		NAV_HEIGHT -
		2 * POPUP_GAP,
	)
}

// Returns the logical popup height for its tallest page.
@(private)
window_height :: proc(page_height: i32) -> i32 {
	return(
		2 * POPUP_PAD +
		2 * POPUP_BORDER +
		TOP_HEIGHT +
		POPUP_GAP +
		NAV_HEIGHT +
		POPUP_GAP +
		max(page_height, EMPTY_HEIGHT) \
	)
}

// Returns the fixed top offset for a usable screen height.
@(private)
window_top :: proc(screen_height: i32) -> i32 {
	h := screen_height
	if h <= 0 {
		h = FALLBACK_SCREEN_HEIGHT
	}
	return (h - max_popup_height(h)) / 2
}

// Selects page numbers and gap markers for navigation.
@(private)
page_slots :: proc(count, current: int, out: ^[MAX_PAGE_SLOTS]int) -> int {
	if count <= 0 {
		return 0
	}
	if count <= MAX_PAGE_SLOTS {
		for i in 0 ..< count {
			out[i] = i
		}
		return count
	}
	selected := clamp(current, 0, count - 1)
	start := max(1, selected - 2)
	end := min(count - 2, selected + 2)
	n := 0
	out[n] = 0
	n += 1
	if start > 1 {
		out[n] = -1
		n += 1
	}
	for page in start ..= end {
		out[n] = page
		n += 1
	}
	if end < count - 2 {
		out[n] = -1
		n += 1
	}
	out[n] = count - 1
	return n + 1
}

// Logical spacing between settings sections.
SETTINGS_SECTION_GAP :: 18
// Logical settings label height.
SETTINGS_LABEL_HEIGHT :: 18
// Logical theme tile height.
THEME_TILE_HEIGHT :: 92
// Logical spacing between theme tiles.
THEME_TILE_GAP :: 8
// Number of theme tile columns.
THEME_COLUMNS :: 3
// Logical settings row height.
SETTING_ROW_HEIGHT :: 36
// Logical spacing above a settings note.
SETTING_NOTE_GAP :: 6
// Logical height of a settings note line.
SETTING_NOTE_LINE :: 17

// Returns the logical height required by the settings screen.
@(private)
settings_height :: proc() -> i32 {
	return(
		2 * POPUP_PAD +
		2 * POPUP_BORDER +
		44 +
		SETTINGS_SECTION_GAP +
		SETTINGS_LABEL_HEIGHT +
		8 +
		2 * THEME_TILE_HEIGHT +
		THEME_TILE_GAP +
		SETTINGS_SECTION_GAP +
		SETTING_ROW_HEIGHT +
		SETTING_NOTE_GAP +
		2 * SETTING_NOTE_LINE +
		SETTINGS_SECTION_GAP +
		SETTING_ROW_HEIGHT +
		SETTING_NOTE_GAP +
		2 * SETTING_NOTE_LINE \
	)
}

// Parses an accelerator into borrowed display labels.
@(private)
hotkey_labels :: proc(accel: string, out: ^[5]string) -> int {
	if !config.valid_hotkey(accel) {
		return 0
	}
	i, n := 0, 0
	for i < len(accel) && accel[i] == '<' {
		start := i + 1
		i = start
		for i < len(accel) && accel[i] != '>' {
			i += 1
		}
		if i == len(accel) || n >= 4 {
			return 0
		}
		label := accel[start:i]
		if label == "Control" || label == "Primary" {
			label = "Ctrl"
		}
		out[n] = label
		n += 1
		i += 1
	}
	key := accel[i:]
	if len(key) == 1 && key[0] >= 'a' && key[0] <= 'z' {
		letters := "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
		pos := int(key[0] - 'a')
		key = letters[pos:pos + 1]
	} else if key == "space" {
		key = "Space"
	} else if key == "Return" {
		key = "Enter"
	}
	out[n] = key
	return n + 1
}

// Formats a nonnegative count with thousands separators.
@(private)
format_count :: proc(n: int, buf: []byte) -> string {
	if n < 0 || len(buf) == 0 {
		return ""
	}
	i := len(buf)
	value := n
	digits := 0
	for {
		if i == 0 {
			return ""
		}
		i -= 1
		buf[i] = byte('0' + value % 10)
		value /= 10
		digits += 1
		if value == 0 {
			break
		}
		if digits % 3 == 0 {
			if i == 0 {
				return ""
			}
			i -= 1
			buf[i] = ','
		}
	}
	return string(buf[i:])
}
