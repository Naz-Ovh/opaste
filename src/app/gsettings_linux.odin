package app

import "core:fmt"
import "core:os"
import "core:strings"

// Edits a GVariant string array without changing the input.
@(require_results)
edit_gsettings_list :: proc(
	input, uuid: string,
	present: bool,
	allocator := context.allocator,
) -> (
	value: string,
	changed, ok: bool,
) {
	text := strings.trim_space(input)
	if strings.has_prefix(text, "@as ") {
		text = strings.trim_space(text[4:])
	}
	if len(text) < 2 || text[0] != '[' || text[len(text) - 1] != ']' {
		return "", false, false
	}
	body := strings.trim_space(text[1:len(text) - 1])
	kept: [dynamic]string
	kept.allocator = allocator
	defer delete(kept)
	found := false
	if body != "" {
		items, err := strings.split(body, ",", allocator)
		if err != nil {
			return "", false, false
		}
		defer delete(items, allocator)
		for raw in items {
			item := strings.trim_space(raw)
			if len(item) < 2 || item[0] != '\'' || item[len(item) - 1] != '\'' {
				return "", false, false
			}
			item = item[1:len(item) - 1]
			if strings.contains(item, "'") ||
			   strings.contains(item, "[") ||
			   strings.contains(item, "]") {
				return "", false, false
			}
			if item == uuid {
				found = true
				if !present {
					continue
				}
			}
			if _, append_err := append(&kept, item); append_err != nil {
				return "", false, false
			}
		}
	}
	if present && !found {
		if _, err := append(&kept, uuid); err != nil {
			return "", false, false
		}
	}
	changed = found != present
	if len(kept) == 0 {
		return "@as []", changed, true
	}
	builder, err := strings.builder_make(allocator)
	if err != nil {
		return "", false, false
	}
	_, _ = strings.write_string(&builder, "[")
	for item, i in kept {
		if i > 0 {
			_, _ = strings.write_string(&builder, ", ")
		}
		_ = fmt.sbprintf(&builder, "'%s'", item)
	}
	_, _ = strings.write_string(&builder, "]")
	return strings.to_string(builder), changed, true
}

// Runs gsettings and returns its output or a diagnostic.
@(require_results)
gsettings :: proc(action, key: string, value: string = "") -> (output: string, ok: bool) {
	args := [5]string{"gsettings", action, "org.gnome.shell", key, value}
	argc := 4 if action == "get" else 5
	state, stdout, stderr, err := os.process_exec({command = args[:argc]}, context.temp_allocator)
	if err != nil {
		return fmt.tprintf("%v", err), false
	}
	if !state.exited || state.exit_code != 0 {
		message := strings.trim_space(string(stderr))
		if message == "" {
			message = fmt.tprintf("gsettings %s failed (exit code %d)", action, state.exit_code)
		}
		return message, false
	}
	return string(stdout), true
}

// Updates one GNOME Shell extension list only when necessary.
@(require_results)
update_gsettings_list :: proc(key: string, present: bool) -> (message: string, ok: bool) {
	current, success := gsettings("get", key)
	if !success {
		return current, false
	}
	value, changed, valid := edit_gsettings_list(
		current,
		GNOME_EXTENSION_UUID,
		present,
		context.temp_allocator,
	)
	if !valid {
		return "invalid GSettings extension list", false
	}
	if changed {
		return gsettings("set", key, value)
	}
	return "", true
}
