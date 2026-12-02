package app

// Popup_Rect stores a device-pixel rectangle.
Popup_Rect :: struct {
	x, y, w, h: i32,
}

// Layout describes the popup geometry in device pixels.
Layout :: struct {
	search, list:      Popup_Rect,
	row_height, scale: i32,
	visible_rows:      int,
}

// Converts logical pixels to rounded device pixels.
px :: proc(l: Layout, logical: i32) -> i32 {
	return (logical * l.scale + 60) / 120
}

// Centers text metrics vertically in a rectangle.
popup_baseline :: proc(r: Popup_Rect, ascent, descent: i32) -> i32 {
	return r.y + (r.h - ascent - descent) / 2 + ascent
}

// Computes popup geometry from logical dimensions and fractional scale.
popup_layout :: proc(width, height: i32, scale: u32) -> Layout {
	l := Layout {
		scale = i32(max(scale, 1)),
	}
	pad := px(l, 12)
	row := max(1, px(l, 44))
	w := px(l, width)
	h := px(l, height)
	list_y := pad + row + pad
	rows := int(max(0, h - list_y - pad) / row)
	l.search = {pad, pad, max(0, w - 2 * pad), row}
	l.list = {pad, list_y, max(0, w - 2 * pad), i32(rows) * row}
	l.row_height = row
	l.visible_rows = rows
	return l
}

// Returns the rectangle for a visible row.
popup_row_rect :: proc(l: Layout, row: int) -> Popup_Rect {
	return {l.list.x, l.list.y + i32(row) * l.row_height, l.list.w, l.row_height}
}

// Maps logical pointer coordinates to a visible row.
popup_row_at :: proc(l: Layout, y: i32) -> (row: int, ok: bool) {
	py := px(l, y)
	if py < l.list.y || py >= l.list.y + l.list.h {
		return 0, false
	}
	return int((py - l.list.y) / l.row_height), true
}
