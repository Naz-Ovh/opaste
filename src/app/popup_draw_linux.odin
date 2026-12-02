package app

import "../gui"
import "../gui/popup"
import "../render"
import "../store"
import "core:fmt"
import "core:time"

// Draws the current popup after synchronizing its logical size.
@(private)
popup_draw :: proc(v: ^Popup_View, d: ^Popup_Child) {
	_, screen_h := gui.screen_bounds(&v.win)
	clear(&v.heights)
	for handle in v.state.results {
		meta, value, ok := store.get(&d.app.store, handle)
		height: i32 = EMPTY_HEIGHT
		if ok {
			height = row_height(row_kind(meta, value))
		}
		if _, err := append(&v.heights, height); err != nil {
			fmt.eprintfln("opaste: popup: %v", err)
			return
		}
	}
	if err := popup.paginate(&v.state, v.heights[:], list_room(screen_h), LIST_GAP); err != nil {
		fmt.eprintfln("opaste: popup: %v", err)
		return
	}
	want := window_height(v.state.page_height)
	if v.state.screen == .Settings {
		want = max(want, settings_height())
	}
	w, h := gui.logical_size(&v.win)
	if w != POPUP_WIDTH || h != want {
		if err := gui.resize(&v.win, POPUP_WIDTH, want, window_top(screen_h)); err != nil {
			fmt.eprintfln("opaste: popup: %v", err)
		}
		// xdg-shell resizes at once; layer shell waits for a configure that brings a new frame.
		w, h = gui.logical_size(&v.win)
		if w != POPUP_WIDTH || h != want {
			return
		}
	}
	c, ok := gui.begin_frame(&v.win)
	if !ok {
		return
	}
	render.clear(&c, render.rgba(0, 0, 0, 0))
	clear(&v.hits)
	ui := Ui {
		canvas = &c,
		engine = &v.engine,
		pal    = v.pal,
		scale  = i32(gui.scale_120(&v.win)),
		hits   = &v.hits,
	}
	ui_box(
		&ui,
		{0, 0, c.width, c.height},
		{
			fill = ui.pal.panel,
			border = ui.pal.border,
			radius = POPUP_RADIUS,
			border_width = POPUP_BORDER,
		},
	)
	if v.state.screen == .Settings {
		popup_draw_settings(v, d, &ui)
		popup_present(v, d)
		return
	}
	pad := ui_px(&ui, POPUP_PAD + POPUP_BORDER)
	content_w := c.width - 2 * pad
	top_h := ui_px(&ui, TOP_HEIGHT)
	settings_w := ui_px(&ui, 44)
	search := Popup_Rect{pad, pad, content_w - settings_w - ui_px(&ui, 8), top_h}
	ui_box(&ui, search, {fill = ui.pal.field, border = ui.pal.line, radius = 10, border_width = 1})
	ui_hit(&ui, search, Hit_Search{})
	icon_x := search.x + ui_px(&ui, 14)
	icon_w := ui_px(&ui, 16)
	ui_icon(&ui, .Search, {icon_x, search.y, icon_w, search.h}, 16, ui.pal.muted)
	text_x := icon_x + icon_w + ui_px(&ui, 10)
	query := popup.query(&v.state)
	label := query
	color := ui.pal.text
	if label == "" {
		label, color = "Search clipboard", ui.pal.muted
	}
	available := max(0, search.x + search.w - ui_px(&ui, 14) - text_x)
	drawn := ui_text(
		&ui,
		text_x,
		search.y + search.h / 2,
		available,
		label,
		{size = 15, color = color},
	)
	if v.state.focus == .List {
		caret_x := text_x
		if query != "" {
			caret_x += drawn
		}
		render.fill_rect(
			&c,
			{
				min(caret_x, search.x + search.w - ui_px(&ui, 14)),
				search.y + (search.h - ui_px(&ui, 18)) / 2,
				max(1, ui_px(&ui, 1)),
				ui_px(&ui, 18),
			},
			ui.pal.text,
		)
	}
	ui_button(
		&ui,
		{
			rect = {search.x + search.w + ui_px(&ui, 8), pad, settings_w, top_h},
			kind = .Field,
			icon = .Settings,
			icon_size = 18,
			radius = 10,
			focused = v.state.focus == .Settings_Button,
			target = Hit_Settings_Button{},
		},
	)
	nav_y := pad + top_h + ui_px(&ui, POPUP_GAP)
	nav_h := ui_px(&ui, NAV_HEIGHT)
	slots: [MAX_PAGE_SLOTS]int
	count := page_slots(popup.page_count(&v.state), v.state.page, &slots)
	widths: [MAX_PAGE_SLOTS]i32
	total: i32
	for slot, i in slots[:count] {
		label_buf: [32]byte
		s := "…"
		if slot >= 0 {
			s = fmt.bprintf(label_buf[:], "%d", slot + 1)
		}
		widths[i] = ui_text_width(&ui, s, 13)
		if slot >= 0 {
			widths[i] = max(ui_px(&ui, 28), widths[i] + ui_px(&ui, 16))
		}
		total += widths[i]
	}
	if count > 1 {
		total += i32(count - 1) * ui_px(&ui, 6)
	}
	hint_w := ui_text_width(&ui, "← →", 12)
	total += ui_px(&ui, 8) + hint_w
	x := pad + (content_w - total) / 2
	for slot, i in slots[:count] {
		if i > 0 {
			x += ui_px(&ui, 6)
		}
		if slot < 0 {
			_ = ui_text(
				&ui,
				x,
				nav_y + nav_h / 2,
				widths[i],
				"…",
				{size = 13, color = ui.pal.muted, align = .Center},
			)
		} else {
			label_buf: [32]byte
			page_label := fmt.bprintf(label_buf[:], "%d", slot + 1)
			kind := Button_Kind.Outline
			if slot == v.state.page {
				kind = .Accent
			}
			ui_button(
				&ui,
				{
					rect = {x, nav_y, widths[i], nav_h},
					kind = kind,
					label = page_label,
					label_size = 13,
					radius = 7,
					target = Hit_Page{slot},
				},
			)
		}
		x += widths[i]
	}
	x += ui_px(&ui, 8)
	_ = ui_text(&ui, x, nav_y + nav_h / 2, hint_w, "← →", {size = 12, color = ui.pal.muted})
	list_y := nav_y + nav_h + ui_px(&ui, POPUP_GAP)
	rows := popup.visible(&v.state)
	if len(rows) == 0 {
		message := "No matches"
		if store.count(&d.app.store) == 0 {
			message = "No clipboard history"
		}
		_ = ui_text(
			&ui,
			pad,
			list_y + ui_px(&ui, EMPTY_HEIGHT) / 2,
			content_w,
			message,
			{size = 14, color = ui.pal.muted, align = .Center},
		)
	}
	now := time.time_to_unix(time.now())
	start := v.state.pages[v.state.page].start
	selected := popup.selected_row(&v.state)
	for handle, i in rows {
		height := ui_px(&ui, v.heights[start + i])
		popup_draw_row(
			v,
			d,
			&ui,
			{pad, list_y, content_w, height},
			handle,
			i,
			selected == i,
			(selected == i && v.state.focus == .Delete) || i == v.hover_delete,
			now,
		)
		list_y += height + ui_px(&ui, LIST_GAP)
	}
	popup_present(v, d)
}

// Commits the frame and reports the first successful submission to the daemon.
@(private)
popup_present :: proc(v: ^Popup_View, d: ^Popup_Child) {
	if err := gui.end_frame(&v.win); err != nil {
		fmt.eprintfln("opaste: popup: %v", err)
		return
	}
	if !v.first_frame_sent {
		v.first_frame_sent = true
		if !popup_send_command(d.channel, .Popup_Ready) {
			d.running = false
		}
	}
}
