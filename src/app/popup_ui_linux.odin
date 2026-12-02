package app

import "../render"
import "../text"
import "core:fmt"

// Click targets for popup controls.
Hit_Target :: union {
	Hit_Row,
	Hit_Delete,
	Hit_Page,
	Hit_Settings_Button,
	Hit_Search,
	Hit_Back,
	Hit_Theme,
	Hit_Limit_Step,
	Hit_Hotkey,
	Hit_Reset,
}
// A result row target.
Hit_Row :: struct {
	row: int,
}
// A row deletion target.
Hit_Delete :: struct {
	row: int,
}
// A page selection target.
Hit_Page :: struct {
	page: int,
}
// The settings button target.
Hit_Settings_Button :: struct {}
// The search field target.
Hit_Search :: struct {}
// The settings back button target.
Hit_Back :: struct {}
// A theme tile target.
Hit_Theme :: struct {
	theme: int,
}
// A history limit step target.
Hit_Limit_Step :: struct {
	delta: int,
}
// The hotkey recorder target.
Hit_Hotkey :: struct {}
// The hotkey reset target.
Hit_Reset :: struct {}
// A recorded clickable rectangle.
Hit :: struct {
	rect:   Popup_Rect,
	target: Hit_Target,
}
// Drawing state shared by popup controls.
Ui :: struct {
	canvas: ^render.Canvas,
	engine: ^text.Engine,
	pal:    Palette,
	scale:  i32,
	hits:   ^[dynamic]Hit,
}
// Rectangle fill, border, and logical corner geometry.
Box :: struct {
	fill, border:         render.Color,
	radius, border_width: i32,
}
// Button visual variants.
Button_Kind :: enum u8 {
	Field,
	Outline,
	Ghost,
	Accent,
	Danger,
}
// Button appearance, content, and optional target.
Button :: struct {
	rect:       Popup_Rect,
	kind:       Button_Kind,
	icon:       Maybe(render.Icon),
	icon_size:  i32,
	label:      string,
	label_size: i32,
	radius:     i32,
	focused:    bool,
	target:     Hit_Target,
}
// Text alignment inside a line.
Align :: enum u8 {
	Left,
	Center,
	Right,
}
// Text size, color, alignment, and decoration.
Text_Style :: struct {
	size:      i32,
	color:     render.Color,
	max_width: i32,
	align:     Align,
	strike:    bool,
}

// Converts logical pixels to device pixels.
@(private)
ui_px :: proc(ui: ^Ui, logical: i32) -> i32 {return px(ui.scale, logical)}
// Converts a popup rectangle to renderer geometry.
@(private)
popup_rect :: proc(r: Popup_Rect) -> render.Rect {return {r.x, r.y, r.w, r.h}}
// Draws a filled, optionally bordered box.
@(private)
ui_box :: proc(ui: ^Ui, r: Popup_Rect, box: Box) {
	render.fill_rounded_rect(ui.canvas, popup_rect(r), ui_px(ui, box.radius), box.fill)
	if box.border_width > 0 && u32(box.border) >> 24 != 0 {
		render.stroke_rounded_rect(
			ui.canvas,
			popup_rect(r),
			ui_px(ui, box.radius),
			max(1, ui_px(ui, box.border_width)),
			box.border,
		)
	}
}
// Measures a line at a logical font size.
@(private)
ui_text_width :: proc(ui: ^Ui, s: string, size: i32) -> i32 {
	err := text.set_pixel_size(ui.engine, max(1, ui_px(ui, size)))
	if err != nil {
		fmt.eprintfln("opaste: popup: %v", err)
		return 0
	}
	width, measure_err := text.measure(ui.engine, s)
	if measure_err != nil {
		fmt.eprintfln("opaste: popup: %v", measure_err)
		return 0
	}
	return width
}
// Draws a vertically centered, optionally aligned and struck-through line.
@(private)
ui_text :: proc(ui: ^Ui, x, y_center, width: i32, s: string, style: Text_Style) -> (drawn: i32) {
	err := text.set_pixel_size(ui.engine, max(1, ui_px(ui, style.size)))
	if err != nil {
		fmt.eprintfln("opaste: popup: %v", err)
		return 0
	}
	limit := width
	if style.max_width > 0 {
		limit = min(width, style.max_width)
	}
	if limit <= 0 {
		return 0
	}
	start := x
	if style.align != .Left {
		measured, measure_err := text.measure(ui.engine, s)
		if measure_err != nil {
			fmt.eprintfln("opaste: popup: %v", measure_err)
			return 0
		}
		measured = min(measured, limit)
		switch style.align {
		case .Left:
		case .Center:
			start += (width - measured) / 2
		case .Right:
			start += width - measured
		}
	}
	ascent, descent, _ := text.metrics(ui.engine)
	baseline := y_center + (ascent - descent) / 2
	drawn, err = text.draw(ui.engine, ui.canvas, start, baseline, s, style.color, limit)
	if err != nil {
		fmt.eprintfln("opaste: popup: %v", err)
		return 0
	}
	if style.strike && drawn > 0 {
		y := y_center
		render.fill_rect(ui.canvas, {start, y, drawn, max(1, ui_px(ui, 1))}, style.color)
	}
	return drawn
}
// Draws an icon centered within a rectangle.
@(private)
ui_icon :: proc(ui: ^Ui, icon: render.Icon, r: Popup_Rect, size: i32, color: render.Color) {
	s := ui_px(ui, size)
	render.draw_icon(ui.canvas, icon, r.x + (r.w - s) / 2, r.y + (r.h - s) / 2, s, color)
}
// Records a clickable rectangle.
@(private)
ui_hit :: proc(ui: ^Ui, r: Popup_Rect, target: Hit_Target) {
	if target != nil {
		if _, err := append(ui.hits, Hit{r, target}); err != nil {
			fmt.eprintfln("opaste: popup: %v", err)
		}
	}
}
// Finds the most recently drawn target containing a point.
@(private)
ui_hit_at :: proc(hits: []Hit, x, y: i32) -> (Hit_Target, bool) {
	for i := len(hits) - 1; i >= 0; i -= 1 {
		r := hits[i].rect
		if x >= r.x && y >= r.y && x < r.x + r.w && y < r.y + r.h {
			return hits[i].target, true
		}
	}
	return nil, false
}
// Draws a button and records its click target.
@(private)
ui_button :: proc(ui: ^Ui, b: Button) {
	box: Box
	color := ui.pal.soft
	switch b.kind {
	case .Field:
		box.fill, box.border, box.border_width = ui.pal.field, ui.pal.line, 1
	case .Outline:
		box.border, box.border_width = ui.pal.line, 1
	case .Ghost:
		color = ui.pal.muted
	case .Accent:
		box.fill, box.border, box.border_width, color =
			ui.pal.accent, ui.pal.accent, 1, ui.pal.on_accent
	case .Danger:
		box.fill, box.border, box.border_width, color =
			ui.pal.danger_bg, ui.pal.danger_line, 1, ui.pal.danger
	}
	box.radius = b.radius
	if box.radius == 0 {
		box.radius = 8
	}
	ui_box(ui, b.rect, box)
	if b.focused {
		grow := ui_px(ui, 2)
		r := Popup_Rect{b.rect.x - grow, b.rect.y - grow, b.rect.w + 2 * grow, b.rect.h + 2 * grow}
		render.stroke_rounded_rect(
			ui.canvas,
			popup_rect(r),
			ui_px(ui, box.radius + 2),
			max(1, ui_px(ui, 2)),
			ui.pal.accent,
		)
	}
	label_width: i32
	if b.label != "" {
		label_width = ui_text_width(ui, b.label, b.label_size)
	}
	icon_size: i32
	if _, ok := b.icon.?; ok {
		icon_size = ui_px(ui, b.icon_size)
	}
	gap: i32
	if icon_size > 0 && b.label != "" {
		gap = ui_px(ui, 6)
	}
	x := b.rect.x + (b.rect.w - icon_size - gap - label_width) / 2
	if icon, ok := b.icon.?; ok {
		ui_icon(ui, icon, {x, b.rect.y, icon_size, b.rect.h}, b.icon_size, color)
		x += icon_size + gap
	}
	if b.label != "" {
		_ = ui_text(
			ui,
			x,
			b.rect.y + b.rect.h / 2,
			max(0, b.rect.x + b.rect.w - x),
			b.label,
			{size = b.label_size, color = color},
		)
	}
	ui_hit(ui, b.rect, b.target)
}
// Draws a compact labeled pill and returns its width.
@(private)
ui_badge :: proc(
	ui: ^Ui,
	x, y_center: i32,
	label: string,
	fill, color: render.Color,
) -> (
	width: i32,
) {
	width = ui_text_width(ui, label, 11) + ui_px(ui, 14)
	height := ui_px(ui, 17)
	r := Popup_Rect{x, y_center - height / 2, width, height}
	ui_box(ui, r, {fill = fill, radius = 9})
	_ = ui_text(ui, x, y_center, width, label, {size = 11, color = color, align = .Center})
	return
}
// Draws a keyboard keycap and returns its width.
@(private)
ui_keycap :: proc(ui: ^Ui, x, y_center: i32, label: string) -> (width: i32) {
	width = ui_text_width(ui, label, 12) + ui_px(ui, 14)
	height := ui_px(ui, 21)
	r := Popup_Rect{x, y_center - height / 2, width, height}
	ui_box(ui, r, {fill = ui.pal.row, border = ui.pal.line, radius = 5, border_width = 1})
	render.fill_rect(
		ui.canvas,
		{
			x + ui_px(ui, 5),
			r.y + height - ui_px(ui, 2),
			max(0, width - ui_px(ui, 10)),
			max(1, ui_px(ui, 1)),
		},
		ui.pal.line,
	)
	_ = ui_text(ui, x, y_center, width, label, {size = 12, color = ui.pal.text, align = .Center})
	return
}
// Draws a thumbnail frame, fitted bitmap, or fallback icon.
@(private)
ui_thumb_box :: proc(
	ui: ^Ui,
	r: Popup_Rect,
	fill, border: render.Color,
	pixels: []u32,
	w, h: i32,
	fallback: Maybe(render.Icon),
	icon_color: render.Color,
) {
	ui_box(ui, r, {fill = fill, border = border, radius = 6, border_width = 1})
	if len(pixels) > 0 {
		render.blend_bitmap(ui.canvas, r.x + (r.w - w) / 2, r.y + (r.h - h) / 2, pixels, w, h, w)
	} else if icon, ok := fallback.?; ok {
		ui_icon(ui, icon, r, 22, icon_color)
	}
}

// Draws greedily wrapped words and returns the device-pixel height.
@(private)
ui_paragraph :: proc(ui: ^Ui, x, y, width: i32, s: string, style: Text_Style) -> (height: i32) {
	start, end := 0, 0
	line := ui_px(ui, SETTING_NOTE_LINE)
	for end < len(s) {
		next := end
		for next < len(s) && s[next] != ' ' {
			next += 1
		}
		if end > start && ui_text_width(ui, s[start:next], style.size) > width {
			_ = ui_text(ui, x, y + height + line / 2, width, s[start:end - 1], style)
			height += line
			start = end
		}
		end = next
		if end < len(s) {
			end += 1
		}
	}
	if start < len(s) {
		_ = ui_text(ui, x, y + height + line / 2, width, s[start:], style)
		height += line
	}
	return
}
