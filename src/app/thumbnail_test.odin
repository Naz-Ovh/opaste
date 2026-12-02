#+private
package app

import "core:image/png"
import "core:testing"

// Encodes and decodes an image before checking thumbnail size and color.
@(test)
test_make_thumbnail :: proc(t: ^testing.T) {
	pixels := make([dynamic]u8, 300 * 100 * 4)
	defer delete(pixels)
	for i in 0 ..< 300 * 100 {
		pixels[i * 4] = 120
		pixels[i * 4 + 1] = 40
		pixels[i * 4 + 2] = 20
		pixels[i * 4 + 3] = 128
	}
	img := png.Image {
		width    = 300,
		height   = 100,
		channels = 4,
		depth    = 8,
		pixels   = pixels,
	}
	encoded := make([dynamic]u8)
	defer delete(encoded)
	testing.expect(t, png.save_to_buffer(&encoded, &img) == nil)
	w, h, rgba, ok := make_thumbnail(encoded[:])
	defer delete(rgba)
	testing.expect(t, ok && w == 128 && h == 42)
	if ok {
		testing.expect(t, rgba[0] == 120 && rgba[1] == 40 && rgba[2] == 20 && rgba[3] == 128)
	}
}
