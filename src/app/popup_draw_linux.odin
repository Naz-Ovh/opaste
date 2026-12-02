package app

import "../gui"
import "../gui/popup"
import "../render"
import "../store"
import "../text"
import "core:fmt"
import vmem "core:mem/virtual"

// Thumbnail stores scaled pixels for one entry and display scale.
Thumbnail :: struct {
	handle:        store.Clip_Handle,
	size:          i32,
	width, height: i32,
	pixels:        []u32,
}

// Decodes and scales an eligible image into popup arena storage.
@(require_results)
popup_decode_thumbnail :: proc(
	v: ^Popup_View,
	d: ^Popup_Child,
	handle: store.Clip_Handle,
	size: i32,
) -> (
	Thumbnail,
	bool,
) {
	thumb := Thumbnail {
		handle = handle,
		size   = size,
	}
	meta, _, ok := store.get(&d.app.store, handle)
	if !ok || meta.size > 16 * 1024 * 1024 {
		return thumb, false
	}
	allocator := vmem.arena_allocator(&v.arena)
	width, height, source, err := store.load_thumb(&d.app.store, meta.hash, allocator)
	if err != nil {
		return thumb, false
	}
	thumb.width, thumb.height = render.fit_size(i32(width), i32(height), size, size)
	if thumb.width <= 0 || thumb.height <= 0 {
		return thumb, false
	}
	pixels, alloc_err := make([]u32, int(thumb.width) * int(thumb.height), allocator)
	if alloc_err != nil {
		return thumb, false
	}
	thumb.pixels = pixels
	render.scale_image(pixels, thumb.width, thumb.height, source, i32(width), i32(height), 4)
	return thumb, true
}

// Returns a cached thumbnail, remembering failed decodes as empty thumbnails.
popup_thumbnail :: proc(
	v: ^Popup_View,
	d: ^Popup_Child,
	handle: store.Clip_Handle,
	size: i32,
) -> Thumbnail {
	for thumb in v.thumbnails {
		if thumb.handle == handle && thumb.size == size {
			return thumb
		}
	}
	thumb, _ := popup_decode_thumbnail(v, d, handle, size)
	if v.thumbnails == nil {
		v.thumbnails = make([dynamic]Thumbnail, vmem.arena_allocator(&v.arena))
	}
	_ = append(&v.thumbnails, thumb)
	return thumb
}

// Converts popup geometry to renderer geometry.
popup_rect :: proc(r: Popup_Rect) -> render.Rect {
	return {r.x, r.y, r.w, r.h}
}

// Draws the current popup state when a buffer is available.
popup_draw :: proc(v: ^Popup_View, d: ^Popup_Child) {
	c, ok := gui.begin_frame(&v.win)
	if !ok {
		return
	}
	w, h := gui.logical_size(&v.win)
	l := popup_layout(w, h, gui.scale_120(&v.win))
	popup.set_visible_rows(&v.state, l.visible_rows)
	pixel_size := max(1, px(l, 15))
	if v.pixel_size != pixel_size {
		err := text.set_pixel_size(&v.engine, pixel_size)
		if err != nil {
			fmt.eprintfln("opaste: popup: %v", err)
			return
		}
		v.pixel_size = pixel_size
	}
	render.clear(&c, render.rgba(0, 0, 0, 0))
	render.fill_rounded_rect(
		&c,
		{0, 0, c.width, c.height},
		px(l, 12),
		render.rgba(28, 28, 32, 255),
	)
	render.fill_rounded_rect(&c, popup_rect(l.search), px(l, 8), render.rgba(44, 44, 50, 255))
	ascent, descent, _ := text.metrics(&v.engine)
	query := popup.query(&v.state)
	color := render.rgba(230, 230, 235, 255)
	if query == "" {
		query = "Search clipboard"
		color = render.rgba(145, 145, 155, 255)
	}
	pad := px(l, 12)
	_, _ = text.draw(
		&v.engine,
		&c,
		l.search.x + pad,
		popup_baseline(l.search, ascent, descent),
		query,
		color,
		l.search.w - 2 * pad,
	)
	rows := popup.visible(&v.state)
	selected, selected_ok := popup.selected_handle(&v.state)
	if len(rows) == 0 {
		message := "No matches"
		if store.count(&d.app.store) == 0 {
			message = "No clipboard history"
		}
		empty_row := popup_row_rect(l, 0)
		_, _ = text.draw(
			&v.engine,
			&c,
			l.list.x + pad,
			popup_baseline(empty_row, ascent, descent),
			message,
			render.rgba(145, 145, 155, 255),
			l.list.w - 2 * pad,
		)
	}
	for handle, i in rows {
		meta, _, valid := store.get(&d.app.store, handle)
		if !valid {
			continue
		}
		r := popup_row_rect(l, i)
		if selected_ok && handle == selected {
			render.fill_rounded_rect(&c, popup_rect(r), px(l, 8), render.rgba(60, 90, 160, 255))
		}
		label := meta.preview
		has_image := false
		if meta.kind == .Image {
			thumb := popup_thumbnail(v, d, handle, px(l, 36))
			if len(thumb.pixels) > 0 {
				render.blend_bitmap(
					&c,
					r.x + pad,
					r.y + (r.h - thumb.height) / 2,
					thumb.pixels,
					thumb.width,
					thumb.height,
					thumb.width,
				)
				has_image = true
			} else {
				label = "[image]"
			}
		}
		if !has_image {
			max_width := r.w - 2 * pad
			if meta.pinned {
				max_width -= pad
			}
			_, _ = text.draw(
				&v.engine,
				&c,
				r.x + pad,
				popup_baseline(r, ascent, descent),
				label,
				render.rgba(230, 230, 235, 255),
				max_width,
			)
		}
		if meta.pinned {
			_, _ = text.draw(
				&v.engine,
				&c,
				r.x + r.w - 2 * pad,
				popup_baseline(r, ascent, descent),
				"*",
				render.rgba(230, 230, 235, 255),
				pad,
			)
		}
	}
	err := gui.end_frame(&v.win)
	if err != nil {
		fmt.eprintfln("opaste: popup: %v", err)
	}
}
