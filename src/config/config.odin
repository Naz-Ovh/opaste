package config

import "core:os"
import "core:strings"
import "core:strconv"

// Popup color themes; the zero value is the default.
Theme :: enum u8 {Graphite, Adwaita, Frost, Mint, Dusk, Light}
// File names for each theme.
THEME_NAMES :: [Theme]string{.Graphite = "graphite", .Adwaita = "adwaita", .Frost = "frost", .Mint = "mint", .Dusk = "dusk", .Light = "light"}
// Labels shown in settings for each theme.
THEME_LABELS :: [Theme]string{.Graphite = "Graphite amber", .Adwaita = "Adwaita dark", .Frost = "Frost", .Mint = "Mint", .Dusk = "Dusk rose", .Light = "Light"}
// History limits offered in settings.
HISTORY_LIMITS :: [6]int{50, 100, 200, 500, 1000, 5000}
// Default history limit.
DEFAULT_HISTORY_LIMIT :: 500
// Default global hotkey as a GNOME accelerator.
DEFAULT_HOTKEY :: "<Super>v"
// Longest stored hotkey in bytes.
HOTKEY_MAX :: 64

// User settings; the zero value means every default.
Settings :: struct {
	theme:         Theme,
	history_limit: int,
	hotkey_buf:    [HOTKEY_MAX]byte,
	hotkey_len:    int,
}

// Returns the selected history limit or the default.
history_limit :: proc(s: Settings) -> int {
	for limit in HISTORY_LIMITS {
		if s.history_limit == limit {
			return limit
		}
	}
	return DEFAULT_HISTORY_LIMIT
}

// Returns the index of the selected history limit.
limit_index :: proc(s: Settings) -> int {
	for limit, i in HISTORY_LIMITS {
		if history_limit(s) == limit {
			return i
		}
	}
	return 0
}

// Returns the stored accelerator or the default.
hotkey :: proc(s: ^Settings) -> string {
	if s.hotkey_len == 0 {
		return DEFAULT_HOTKEY
	}
	return string(s.hotkey_buf[:s.hotkey_len])
}

// Stores a valid accelerator that fits in the buffer.
@(require_results)
set_hotkey :: proc(s: ^Settings, accel: string) -> bool {
	if len(accel) >= HOTKEY_MAX || !valid_hotkey(accel) {
		return false
	}
	s.hotkey_len = copy(s.hotkey_buf[:], accel)
	return true
}

// Checks accelerator modifier groups and the key name.
valid_hotkey :: proc(accel: string) -> bool {
	i := 0
	strong := false
	for i < len(accel) && accel[i] == '<' {
		start := i + 1
		i = start
		for i < len(accel) && accel[i] != '>' {
			i += 1
		}
		if i == len(accel) {
			return false
		}
		modifier := accel[start:i]
		switch modifier {
		case "Super", "Control", "Primary", "Alt":
			strong = true
		case "Shift":
		case:
			return false
		}
		i += 1
	}
	if !strong || i == len(accel) {
		return false
	}
	for c in transmute([]byte)accel[i:] {
		if c <= ' ' || c == 127 || c == '<' || c == '>' || c == '=' {
			return false
		}
	}
	return true
}

// Parses recognized settings without allocating.
parse :: proc(text: string) -> Settings {
	s: Settings
	remaining := text
	for raw_line in strings.split_iterator(&remaining, "\n") {
		line := strings.trim_space(raw_line)
		if len(line) == 0 || line[0] == '#' {
			continue
		}
		eq := strings.index_byte(line, '=')
		if eq < 0 {
			continue
		}
		key := strings.trim_space(line[:eq])
		value := strings.trim_space(line[eq + 1:])
		switch key {
		case "theme":
			for name, i in THEME_NAMES {
				if value == name {
					s.theme = Theme(i)
					break
				}
			}
		case "history_limit":
			if n, ok := strconv.parse_int(value, 10); ok {
				for limit in HISTORY_LIMITS {
					if n == limit {
						s.history_limit = n
						break
					}
				}
			}
		case "hotkey":
			_ = set_hotkey(&s, value)
		case:
		}
	}
	return s
}

// Formats settings into the caller's buffer without allocating.
@(require_results)
format :: proc(s: ^Settings, buf: []byte) -> (text: string, ok: bool) {
	b := strings.builder_from_bytes(buf)
	theme := s.theme
	if int(theme) > int(max(Theme)) {
		theme = .Graphite
	}
	_, e1 := strings.write_string(&b, "theme = ")
	names := THEME_NAMES
	_, e2 := strings.write_string(&b, names[theme])
	_, e3 := strings.write_string(&b, "\nhistory_limit = ")
	_, e4 := strings.write_int(&b, history_limit(s^))
	_, e5 := strings.write_string(&b, "\nhotkey = ")
	_, e6 := strings.write_string(&b, hotkey(s))
	_, e7 := strings.write_string(&b, "\n")
	if e1 != nil || e2 != nil || e3 != nil || e4 != nil || e5 != nil || e6 != nil || e7 != nil {
		return "", false
	}
	return strings.to_string(b), true
}

// Loads up to 4096 bytes of settings, treating a missing file as defaults.
@(require_results)
load :: proc(path: string) -> (s: Settings, err: os.Error) {
	if !os.exists(path) {
		return {}, nil
	}
	file := os.open(path) or_return
	defer _ = os.close(file)
	buf: [4096]byte
	total := 0
	for total < len(buf) {
		n, read_err := os.read(file, buf[total:])
		total += n
		if read_err == .EOF {
			break
		}
		if read_err != nil {
			return {}, read_err
		}
		if n == 0 {
			break
		}
	}
	return parse(string(buf[:total])), nil
}

// Atomically saves settings after creating the parent directory.
@(require_results)
save :: proc(path: string, s: ^Settings) -> (err: os.Error) {
	buf: [4096]byte
	text, ok := format(s, buf[:])
	if !ok {
		return .Invalid_Argument
	}
	if mkdir_err := os.make_directory_all(os.dir(path)); mkdir_err != nil && mkdir_err != .Exist {
		return mkdir_err
	}
	tmp, alloc_err := strings.concatenate({path, ".tmp"}, context.temp_allocator)
	if alloc_err != nil {
		return .Out_Of_Memory
	}
	defer delete(tmp, context.temp_allocator)
	defer if err != nil {
		_ = os.remove(tmp)
	}
	os.write_entire_file(tmp, text) or_return
	return os.rename(tmp, path)
}
