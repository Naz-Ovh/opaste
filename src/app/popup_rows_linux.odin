package app

import "../render"
import "../store"
import "core:fmt"
import vmem "core:mem/virtual"
import "core:os"
import "core:strings"

// Cached fitted pixels for one entry and box size.
Thumbnail :: struct {
	handle:                      store.Clip_Handle,
	max_w, max_h, width, height: i32,
	pixels:                      []u32,
}

// Loads and caches a fitted store or file thumbnail, including failures.
@(private)
popup_thumbnail :: proc(
	v: ^Popup_View,
	d: ^Popup_Child,
	handle: store.Clip_Handle,
	max_w, max_h: i32,
	uri: string,
) -> Thumbnail {
	for thumb in v.thumbnails {
		if thumb.handle == handle && thumb.max_w == max_w && thumb.max_h == max_h {
			return thumb
		}
	}
	thumb := Thumbnail {
		handle = handle,
		max_w  = max_w,
		max_h  = max_h,
	}
	allocator := vmem.arena_allocator(&v.arena)
	meta, _, ok := store.get(&d.app.store, handle)
	if ok {
		width, height: int
		source: []u8
		loaded := false
		if uri != "" {
			width, height, source, loaded = load_cached_thumbnail(uri, context.temp_allocator)
		} else {
			err: store.Error
			width, height, source, err = store.load_thumb(
				&d.app.store,
				meta.hash,
				context.temp_allocator,
			)
			loaded = err == nil
		}
		if loaded {
			thumb.width, thumb.height = render.fit_size(i32(width), i32(height), max_w, max_h)
			if thumb.width > 0 && thumb.height > 0 {
				pixels, err := make([]u32, int(thumb.width) * int(thumb.height), allocator)
				if err == nil {
					thumb.pixels = pixels
					render.scale_image(
						pixels,
						thumb.width,
						thumb.height,
						source,
						i32(width),
						i32(height),
						4,
					)
				}
			}
		}
	}
	if _, err := append(&v.thumbnails, thumb); err != nil {
		fmt.eprintfln("opaste: popup: %v", err)
	}
	return thumb
}
// Formats the age of an entry into the caller's buffer.
@(private)
popup_age :: proc(timestamp, now: i64, buf: []byte) -> string {
	seconds := max(0, now - timestamp)
	if seconds < 60 {
		return "now"
	}
	if seconds < 3600 {
		return fmt.bprintf(buf, "%dm", seconds / 60)
	}
	if seconds < 86400 {
		return fmt.bprintf(buf, "%dh", seconds / 3600)
	}
	if seconds < 172800 {
		return "yesterday"
	}
	return fmt.bprintf(buf, "%dd", seconds / 86400)
}
// Draws a file location and optional missing-file badge.
@(private)
popup_file_location :: proc(ui: ^Ui, x, y, width: i32, entry: File_Entry) {
	icon_w := ui_px(ui, 12)
	ui_icon(ui, .Folder_Small, {x, y - icon_w / 2, icon_w, icon_w}, 12, ui.pal.muted)
	text_x := x + icon_w + ui_px(ui, 4)
	text_width := max(0, width - icon_w - ui_px(ui, 4))
	badge_w: i32
	if entry.missing {
		badge_w = ui_text_width(ui, "Moved or deleted", 11) + ui_px(ui, 14 + 8)
	}
	used := ui_text(
		ui,
		text_x,
		y,
		max(0, text_width - badge_w),
		entry.location,
		{size = 12, color = ui.pal.muted},
	)
	if entry.missing {
		_ = ui_badge(ui, text_x + used + ui_px(ui, 8), y, "Moved or deleted", ui.pal.warn_bg, ui.pal.warn)
	}
}
// Draws a result row and its independent delete button.
@(private)
popup_draw_row :: proc(
	v: ^Popup_View,
	d: ^Popup_Child,
	ui: ^Ui,
	r: Popup_Rect,
	handle: store.Clip_Handle,
	row: int,
	selected, delete_focused: bool,
	now: i64,
) {
	meta, payload, ok := store.get(&d.app.store, handle)
	if !ok {
		return
	}
	box := Box {
		fill   = ui.pal.row,
		radius = 8,
	}
	if selected {
		box.fill, box.border, box.border_width = ui.pal.selected, ui.pal.accent, 1
	}
	ui_box(ui, r, box)
	ui_hit(ui, r, Hit_Row{row})
	del_size := ui_px(ui, 28)
	del := Popup_Rect {
		r.x + r.w - ui_px(ui, 6) - del_size,
		r.y + (r.h - del_size) / 2,
		del_size,
		del_size,
	}
	age_buf: [32]byte
	age := popup_age(meta.timestamp, now, age_buf[:])
	age_w := ui_text_width(ui, age, 12)
	age_x := del.x - ui_px(ui, 12) - age_w
	age_y := r.y + r.h / 2
	if r.h > ui_px(ui, 36) {
		age_y = r.y + ui_px(ui, 4 + 2 + 7)
	}
	_ = ui_text(ui, age_x, age_y, age_w, age, {size = 12, color = ui.pal.muted, align = .Right})
	right := age_x - ui_px(ui, 12)
	if meta.pinned {
		size := ui_px(ui, 14)
		right -= size
		ui_icon(ui, .Pin, {right, r.y, size, r.h}, 14, ui.pal.pin)
		right -= ui_px(ui, 12)
	}
	x := r.x + ui_px(ui, 12)
	width := max(0, right - x)
	center := r.y + r.h / 2
	kind := row_kind(meta, payload)
	switch kind {
	case .Text:
		_ = ui_text(ui, x, center, width, meta.preview, {size = 14, color = ui.pal.text})
	case .Multi:
		value :=
			strings.replace_all(
				meta.preview,
				"\t",
				"  ",
				context.temp_allocator,
			) or_else meta.preview
		first := strings.index_byte(value, '\n')
		if first < 0 {
			first = len(value)
		}
		second := value[first:]
		if len(second) > 0 {
			second = second[1:]
		}
		end := strings.index_byte(second, '\n')
		if end >= 0 {
			second = second[:end]
		}
		_ = ui_text(
			ui,
			x,
			center - ui_px(ui, 19) / 2,
			width,
			value[:first],
			{size = 13, color = ui.pal.text},
		)
		_ = ui_text(
			ui,
			x,
			center + ui_px(ui, 19) / 2,
			width,
			second,
			{size = 13, color = ui.pal.text},
		)
	case .Image:
		thumb_r := Popup_Rect{x, center - ui_px(ui, 62) / 2, ui_px(ui, 100), ui_px(ui, 62)}
		thumb := popup_thumbnail(
			v,
			d,
			handle,
			thumb_r.w - ui_px(ui, 2),
			thumb_r.h - ui_px(ui, 2),
			"",
		)
		ui_thumb_box(
			ui,
			thumb_r,
			ui.pal.thumb,
			ui.pal.thumb_line,
			thumb.pixels,
			thumb.width,
			thumb.height,
			.Image,
			ui.pal.thumb_icon,
		)
		x += thumb_r.w + ui_px(ui, 12)
		width = max(0, right - x)
		_ = ui_text(ui, x, center - ui_px(ui, 9), width, "Image", {size = 14, color = ui.pal.text})
		size_buf: [64]byte
		detail := fmt.tprintf("PNG · %s", format_size(i64(min(meta.size, u64(max(i64)))), size_buf[:]))
		_ = ui_text(ui, x, center + ui_px(ui, 9), width, detail, {size = 12, color = ui.pal.muted})
	case .File, .Media:
		value := payload
		if value == "" {
			value = meta.preview
		}
		home, _ := os.lookup_env("HOME", context.temp_allocator)
		entry, valid := describe_files(value, home, context.temp_allocator)
		if !valid {
			_ = ui_text(ui, x, center, width, meta.preview, {size = 14, color = ui.pal.text})
		} else {
			if kind == .File {
				side := ui_px(ui, 36)
				icon_r := Popup_Rect{x, center - side / 2, side, side}
				ui_box(
					ui,
					icon_r,
					{fill = ui.pal.field, border = ui.pal.line, radius = 7, border_width = 1},
				)
				icon: render.Icon
				color := ui.pal.soft
				switch entry.kind {
				case .Folder:
					icon, color = .Folder, ui.pal.folder
				case .Many:
					icon = .Files
				case .Document, .Image, .Video:
					icon = .File
				}
				if entry.missing {
					color = ui.pal.muted
				}
				ui_icon(ui, icon, icon_r, 18, color)
				x += side + ui_px(ui, 12)
			} else {
				thumb_r := Popup_Rect{x, center - ui_px(ui, 62) / 2, ui_px(ui, 100), ui_px(ui, 62)}
				thumb := popup_thumbnail(
					v,
					d,
					handle,
					thumb_r.w - ui_px(ui, 2),
					thumb_r.h - ui_px(ui, 2),
					entry.uri,
				)
				fill, border, color := ui.pal.thumb, ui.pal.thumb_line, ui.pal.thumb_icon
				icon := render.Icon.Image
				if entry.kind ==
				   .Video {
					fill, border, color, icon = ui.pal.video, ui.pal.line, ui.pal.play, .Play
				}
				ui_thumb_box(
					ui,
					thumb_r,
					fill,
					border,
					thumb.pixels,
					thumb.width,
					thumb.height,
					icon,
					color,
				)
				if entry.kind == .Video &&
				   len(thumb.pixels) > 0 {ui_icon(ui, .Play, thumb_r, 22, ui.pal.play)}
				x += thumb_r.w + ui_px(ui, 12)
			}
			width = max(0, right - x)
			name_y := center - ui_px(ui, 9)
			loc_y := center + ui_px(ui, 9)
			if entry.detail != "" {
				name_y = center - ui_px(ui, 18)
				loc_y = center
			}
			name_color := ui.pal.text
			if entry.missing {
				name_color = ui.pal.muted
			}
			_ = ui_text(
				ui,
				x,
				name_y,
				width,
				entry.name,
				{size = 14, color = name_color, strike = entry.missing},
			)
			popup_file_location(ui, x, loc_y, width, entry)
			if entry.detail !=
			   "" {
				_ = ui_text(ui, x, center + ui_px(ui, 18), width, entry.detail, {size = 12, color = ui.pal.muted})
			}
		}
	}
	button_kind := Button_Kind.Ghost
	if delete_focused {
		button_kind = .Danger
	}
	ui_button(
		ui,
		{
			rect = del,
			kind = button_kind,
			icon = .Trash,
			icon_size = 16,
			radius = 7,
			target = Hit_Delete{row},
		},
	)
}
