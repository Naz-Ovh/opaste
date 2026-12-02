package app

import "../render"
import "../store"
import "core:image/png"
import vmem "core:mem/virtual"

// Decodes a PNG and returns a box-filtered straight RGBA thumbnail.
@(require_results)
make_thumbnail :: proc(
	data: []u8,
	allocator := context.allocator,
) -> (
	width, height: int,
	rgba: []u8,
	ok: bool,
) {
	if len(data) > 16 * 1024 * 1024 {
		return 0, 0, nil, false
	}
	arena: vmem.Arena
	if vmem.arena_init_growing(&arena) != nil {
		return 0, 0, nil, false
	}
	defer vmem.arena_destroy(&arena)
	scratch := vmem.arena_allocator(&arena)
	img, err := png.load_from_bytes(data, {}, scratch)
	if err != nil || img == nil {
		return 0, 0, nil, false
	}
	defer png.destroy(img)
	if (img.channels != 3 && img.channels != 4) || (img.depth != 8 && img.depth != 16) {
		return 0, 0, nil, false
	}
	source := img.pixels[:]
	if img.depth == 16 {
		converted, alloc_err := make([]u8, len(img.pixels) / 2, scratch)
		if alloc_err != nil {
			return 0, 0, nil, false
		}
		source = converted
		for &b, i in source {
			b = img.pixels[i * 2 + 1]
		}
	}
	w, h := render.fit_size(i32(img.width), i32(img.height), store.THUMB_MAX, store.THUMB_MAX)
	if w <= 0 || h <= 0 {
		return 0, 0, nil, false
	}
	out, alloc_err := make([]u8, int(w) * int(h) * 4, allocator)
	if alloc_err != nil {
		return 0, 0, nil, false
	}
	for y in 0 ..< int(h) {
		y0, y1 := y * int(img.height) / int(h), (y + 1) * int(img.height) / int(h)
		for x in 0 ..< int(w) {
			x0, x1 := x * int(img.width) / int(w), (x + 1) * int(img.width) / int(w)
			sum: [4]u64
			for sy in y0 ..< y1 {
				for sx in x0 ..< x1 {
					idx := (sy * int(img.width) + sx) * int(img.channels)
					for c in 0 ..< 3 {
						sum[c] += u64(source[idx + c])
					}
					sum[3] += u64(source[idx + 3]) if img.channels == 4 else 255
				}
			}
			count := u64((x1 - x0) * (y1 - y0))
			for c in 0 ..< 4 {
				out[(y * int(w) + x) * 4 + c] = u8((sum[c] + count / 2) / count)
			}
		}
	}
	return int(w), int(h), out, true
}
