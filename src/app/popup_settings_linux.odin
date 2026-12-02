package app

import "../config"
import "../gui/popup"
import "../render"
import "core:fmt"
import "core:os"
import "core:strings"

// Reports whether the current desktop is GNOME.
@(private)
on_gnome :: proc() -> bool {
	desktop, _ := os.lookup_env("XDG_CURRENT_DESKTOP", context.temp_allocator)
	return strings.contains(desktop, "GNOME")
}

// Draws the settings controls in the popup panel.
@(private)
popup_draw_settings :: proc(v: ^Popup_View, d: ^Popup_Child, ui: ^Ui) {
	_ = d
	p := ui_px(ui, POPUP_PAD + POPUP_BORDER)
	w := ui.canvas.width - 2 * p
	y := p
	h := ui_px(ui, 44)
	ui_button(
		ui,
		{
			rect = {p, y, h, h},
			kind = .Field,
			icon = .Back,
			icon_size = 18,
			radius = 10,
			focused = v.state.setting == .Back,
			target = Hit_Back{},
		},
	)
	_ = ui_text(
		ui,
		p + h + ui_px(ui, 10),
		y + h / 2,
		w - h,
		"Settings",
		{size = 16, color = ui.pal.text},
	)
	y += h + ui_px(ui, SETTINGS_SECTION_GAP)
	_ = ui_text(
		ui,
		p,
		y + ui_px(ui, SETTINGS_LABEL_HEIGHT) / 2,
		w,
		"Theme",
		{size = 13, color = ui.pal.soft},
	)
	y += ui_px(ui, SETTINGS_LABEL_HEIGHT + 8)
	gap := ui_px(ui, THEME_TILE_GAP)
	tile_w := (w - 2 * gap) / THEME_COLUMNS
	tile_h := ui_px(ui, THEME_TILE_HEIGHT)
	labels_by_theme := config.THEME_LABELS
	for i in 0 ..< len(config.Theme) {
		r := Popup_Rect {
			p + i32(i % THEME_COLUMNS) * (tile_w + gap),
			y + i32(i / THEME_COLUMNS) * (tile_h + gap),
			tile_w,
			tile_h,
		}
		selected := i == v.state.theme
		if selected {
			grow := ui_px(ui, 1)
			if v.state.setting == .Theme {
				grow = ui_px(ui, 2)
			}
			ui_box(
				ui,
				{r.x - grow, r.y - grow, r.w + 2 * grow, r.h + 2 * grow},
				{fill = ui.pal.accent, radius = 11},
			)
		}
		border := ui.pal.line
		if selected {
			border = ui.pal.accent
		}
		ui_box(ui, r, {fill = ui.pal.row, border = border, border_width = 1, radius = 9})
		inner := ui_px(ui, 8)
		preview := Popup_Rect{r.x + inner, r.y + inner, r.w - 2 * inner, ui_px(ui, 52)}
		pal := palette(config.Theme(i))
		ui_box(
			ui,
			preview,
			{fill = pal.panel, border = render.rgba(0, 0, 0, 46), border_width = 1, radius = 6},
		)
		bar_x := preview.x + ui_px(ui, 7)
		bar_w := preview.w - 2 * ui_px(ui, 7)
		for j in 0 ..< 3 {
			color := pal.field
			width := bar_w
			if j == 1 {
				color = pal.row
				width = bar_w * 70 / 100
			}
			if j == 2 {
				color = pal.accent
				width = bar_w * 40 / 100
			}
			ui_box(
				ui,
				{bar_x, preview.y + ui_px(ui, 7 + i32(j) * 13), width, ui_px(ui, 9)},
				{fill = color, radius = 3},
			)
		}
		_ = ui_text(
			ui,
			r.x + inner,
			preview.y + preview.h + ui_px(ui, 6 + 9),
			r.w - 2 * inner,
			labels_by_theme[config.Theme(i)],
			{size = 13, color = ui.pal.text},
		)
		ui_hit(ui, r, Hit_Theme{i})
	}
	y += 2 * tile_h + gap + ui_px(ui, SETTINGS_SECTION_GAP)
	row_h := ui_px(ui, SETTING_ROW_HEIGHT)
	_ = ui_text(ui, p, y + row_h / 2, w, "History limit", {size = 13, color = ui.pal.soft})
	buf: [32]byte
	limits := config.HISTORY_LIMITS
	value := format_count(limits[v.state.limit_index], buf[:])
	value_w := max(ui_px(ui, 32), ui_text_width(ui, value, 14))
	x := p + w - 2 * row_h - value_w - 2 * ui_px(ui, 6)
	ui_button(
		ui,
		{
			rect = {x, y, row_h, row_h},
			kind = .Field,
			label = "−",
			label_size = 14,
			focused = v.state.setting == .Limit,
			target = Hit_Limit_Step{-1},
		},
	)
	x += row_h + ui_px(ui, 6)
	_ = ui_text(
		ui,
		x,
		y + row_h / 2,
		value_w,
		value,
		{size = 14, color = ui.pal.text, align = .Center},
	)
	x += value_w + ui_px(ui, 6)
	ui_button(
		ui,
		{
			rect = {x, y, row_h, row_h},
			kind = .Field,
			label = "+",
			label_size = 14,
			focused = v.state.setting == .Limit,
			target = Hit_Limit_Step{1},
		},
	)
	y += row_h + ui_px(ui, SETTING_NOTE_GAP)
	y += ui_paragraph(
		ui,
		p,
		y,
		w,
		"Entries kept across restarts. When full, the oldest entry goes first; pinned entries are always kept.",
		{size = 12, color = ui.pal.muted},
	)
	y += ui_px(ui, SETTINGS_SECTION_GAP)
	_ = ui_text(ui, p, y + row_h / 2, w, "Global hotkey", {size = 13, color = ui.pal.soft})
	reset_w := ui_text_width(ui, "Reset", 14) + ui_px(ui, 28)
	labels: [5]string
	count := hotkey_labels(popup.hotkey(&v.state), &labels)
	keys_w: i32
	for label, i in labels[:count] {
		keys_w += ui_text_width(ui, label, 12) + ui_px(ui, 14)
		if i > 0 {
			keys_w += ui_text_width(ui, " + ", 13)
		}
	}
	hot_w := max(ui_px(ui, 150), keys_w + ui_px(ui, 20))
	x = p + w - reset_w - ui_px(ui, 6) - hot_w
	r := Popup_Rect{x, y, hot_w, row_h}
	ui_button(
		ui,
		{rect = r, kind = .Field, focused = v.state.setting == .Hotkey, target = Hit_Hotkey{}},
	)
	if v.state.recording {
		ui_box(ui, r, {border = ui.pal.accent, border_width = 1, radius = 8})
		_ = ui_text(
			ui,
			x,
			y + row_h / 2,
			hot_w,
			"Press keys…",
			{size = 14, color = ui.pal.text, align = .Center},
		)
	} else {
		x += (hot_w - keys_w) / 2
		for label, i in labels[:count] {
			if i > 0 {
				plus := ui_text_width(ui, " + ", 13)
				_ = ui_text(ui, x, y + row_h / 2, plus, " + ", {size = 13, color = ui.pal.muted})
				x += plus
			}
			x += ui_keycap(ui, x, y + row_h / 2, label)
		}
	}
	ui_button(
		ui,
		{
			rect = {p + w - reset_w, y, reset_w, row_h},
			kind = .Field,
			label = "Reset",
			label_size = 14,
			focused = v.state.setting == .Reset,
			target = Hit_Reset{},
		},
	)
	y += row_h + ui_px(ui, SETTING_NOTE_GAP)
	note := "Bind this key to opaste toggle in your compositor settings."
	if v.state.recording {
		note = "Hold Super, Ctrl or Alt and press a key. Esc cancels."
		if v.state.needs_modifier {
			note = "Add Super, Ctrl or Alt to the key. Esc cancels."
		}
	} else if on_gnome() {
		note = "Click the shortcut, then press the new keys. Esc cancels."
	}
	_ = ui_paragraph(ui, p, y, w, note, {size = 12, color = ui.pal.muted})
}

// Saves and applies a settings action.
@(private)
popup_apply_setting :: proc(v: ^Popup_View, d: ^Popup_Child, action: popup.Action) {
	send := false
	#partial switch a in action {
	case popup.Set_Theme:
		v.settings.theme = config.Theme(a.theme)
		v.pal = palette(v.settings.theme)
	case popup.Set_Limit:
		limits := config.HISTORY_LIMITS
		v.settings.history_limit = limits[a.index]
		send = true
	case popup.Set_Hotkey:
		if !config.set_hotkey(&v.settings, a.accel) {
			popup.set_settings(
				&v.state,
				int(v.settings.theme),
				len(config.Theme),
				config.limit_index(v.settings),
				len(config.HISTORY_LIMITS),
				config.hotkey(&v.settings),
			)
			popup_draw(v, d)
			return
		}
		send = true
	case popup.Reset_Hotkey:
		_ = config.set_hotkey(&v.settings, config.DEFAULT_HOTKEY)
		popup.set_settings(
			&v.state,
			int(v.settings.theme),
			len(config.Theme),
			config.limit_index(v.settings),
			len(config.HISTORY_LIMITS),
			config.hotkey(&v.settings),
		)
		send = true
	case:
		return
	}
	if dir, ok := config_dir(context.temp_allocator); ok {
		path, err := strings.concatenate({dir, "/config"}, context.temp_allocator)
		if err == nil {
			if save_err := config.save(path, &v.settings); save_err != nil {
				fmt.eprintfln("opaste: popup: %v", save_err)
			}
		} else {fmt.eprintfln("opaste: popup: %v", err)}
	} else {fmt.eprintln("opaste: popup: cannot locate configuration directory")}
	if send && !popup_send_command(d.channel, .Popup_Settings) {
		d.running = false
	}
	popup_draw(v, d)
}

// Loads settings from the configured path, logging any errors.
@(private)
load_popup_settings :: proc() -> config.Settings {
	dir, ok := config_dir(context.temp_allocator)
	if !ok {
		fmt.eprintln("opaste: cannot locate configuration directory")
		return {}
	}
	path, err := strings.concatenate({dir, "/config"}, context.temp_allocator)
	if err != nil {
		fmt.eprintfln("opaste: settings: %v", err)
		return {}
	}
	s, load_err := config.load(path)
	if load_err != nil {
		fmt.eprintfln("opaste: settings: %v", load_err)
	}
	return s
}
