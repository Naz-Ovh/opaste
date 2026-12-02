package popup

// Stores the settings displayed by the popup.
set_settings :: proc(
	p: ^Popup,
	theme, theme_count, limit_index, limit_count: int,
	hotkey: string,
) {
	p.theme_count = max(theme_count, 1)
	p.limit_count = max(limit_count, 1)
	p.theme = clamp(theme, 0, p.theme_count - 1)
	p.limit_index = clamp(limit_index, 0, p.limit_count - 1)
	p.hotkey_len = min(len(hotkey), HOTKEY_MAX - 1)
	copy(p.hotkey_buf[:], transmute([]byte)hotkey[:p.hotkey_len])
}
// Returns the stored accelerator as a borrowed string.
hotkey :: proc(p: ^Popup) -> string {return string(p.hotkey_buf[:p.hotkey_len])}
// Opens the settings screen.
open_settings :: proc(p: ^Popup) -> Action {
	p.screen, p.setting = .Settings, .Theme
	p.recording, p.needs_modifier = false, false
	return Redraw{}
}
// Returns to the list screen.
close_settings :: proc(p: ^Popup) -> Action {
	p.screen, p.focus, p.recording = .List, .List, false
	return Redraw{}
}
// Selects a theme and requests its application.
choose_theme :: proc(p: ^Popup, theme: int) -> Action {
	p.setting = .Theme
	value := clamp(theme, 0, max(p.theme_count, 1) - 1)
	if value == p.theme {
		return nil
	}
	p.theme = value
	return Set_Theme{value}
}
// Steps through the available history limits.
step_limit :: proc(p: ^Popup, delta: int) -> Action {
	p.setting = .Limit
	index := clamp(p.limit_index + delta, 0, max(p.limit_count, 1) - 1)
	if index == p.limit_index {
		return nil
	}
	p.limit_index = index
	return Set_Limit{index}
}
// Starts recording an accelerator.
start_recording :: proc(p: ^Popup) -> Action {
	p.setting, p.recording, p.needs_modifier = .Hotkey, true, false
	return Redraw{}
}
// Requests the default accelerator.
reset_hotkey :: proc(p: ^Popup) -> Action {
	p.setting, p.recording, p.needs_modifier = .Reset, false, false
	return Reset_Hotkey{}
}
// Processes settings navigation and accelerator recording.
@(private)
settings_key :: proc(p: ^Popup, ev: Key_Event) -> Action {
	if p.recording {
		if ev.key == .Escape {
			p.recording = false
			return Redraw{}
		}
		switch ev.name {
		case "",
		     "Shift_L",
		     "Shift_R",
		     "Control_L",
		     "Control_R",
		     "Alt_L",
		     "Alt_R",
		     "Meta_L",
		     "Meta_R",
		     "Super_L",
		     "Super_R",
		     "Hyper_L",
		     "Hyper_R",
		     "ISO_Level3_Shift",
		     "ISO_Level5_Shift",
		     "Caps_Lock",
		     "Num_Lock":
			return nil
		}
		if .Ctrl not_in ev.mods && .Alt not_in ev.mods && .Super not_in ev.mods {
			p.needs_modifier = true
			return Redraw{}
		}
		size := len(ev.name)
		if .Super in ev.mods {
			size += len("<Super>")
		}
		if .Ctrl in ev.mods {
			size += len("<Control>")
		}
		if .Alt in ev.mods {
			size += len("<Alt>")
		}
		if .Shift in ev.mods {
			size += len("<Shift>")
		}
		if size >= HOTKEY_MAX {
			return nil
		}
		n := 0
		if .Super in ev.mods {
			n += copy(p.hotkey_buf[n:], transmute([]byte)string("<Super>"))
		}
		if .Ctrl in ev.mods {
			n += copy(p.hotkey_buf[n:], transmute([]byte)string("<Control>"))
		}
		if .Alt in ev.mods {
			n += copy(p.hotkey_buf[n:], transmute([]byte)string("<Alt>"))
		}
		if .Shift in ev.mods {
			n += copy(p.hotkey_buf[n:], transmute([]byte)string("<Shift>"))
		}
		n += copy(p.hotkey_buf[n:], transmute([]byte)ev.name)
		if len(ev.name) == 1 && p.hotkey_buf[n - 1] >= 'A' && p.hotkey_buf[n - 1] <= 'Z' {
			p.hotkey_buf[n - 1] += 'a' - 'A'
		}
		p.hotkey_len = n
		p.recording, p.needs_modifier = false, false
		return Set_Hotkey{hotkey(p)}
	}
	switch ev.key {
	case .Escape:
		return close_settings(p)
	case .Down, .Up, .Tab:
		old := int(p.setting)
		next := old
		if ev.key == .Down ||
		   (ev.key == .Tab && .Shift not_in ev.mods) {
			next += 1
		} else {
			next -= 1
		}
		if ev.key == .Tab {
			next = (next + 5) % 5
		} else {
			next = clamp(next, 0, 4)
		}
		if next != old {
			p.setting = Setting(next)
			return Redraw{}
		}
	case .Left, .Right:
		delta := 1
		if ev.key == .Left {
			delta = -1
		}
		switch p.setting {
		case .Back:
		case .Theme:
			return choose_theme(p, p.theme + delta)
		case .Limit:
			return step_limit(p, delta)
		case .Hotkey:
			if delta > 0 {
				p.setting = .Reset
				return Redraw{}
			}
		case .Reset:
			if delta < 0 {
				p.setting = .Hotkey
				return Redraw{}
			}
		}
	case .Enter:
		switch p.setting {
		case .Back:
			return close_settings(p)
		case .Hotkey:
			return start_recording(p)
		case .Reset:
			return reset_hotkey(p)
		case .Theme, .Limit:
		}
	case .None, .Page_Up, .Page_Down, .Home, .End, .Backspace, .Delete:
	}
	return nil
}
