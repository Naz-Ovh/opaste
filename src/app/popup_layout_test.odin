package app

import "core:testing"

// Checks scaled geometry and pointer boundaries.
@(test)
test_popup_layout :: proc(t: ^testing.T) {
	scales := [2]u32{120, 180}
	for scale in scales {
		l := popup_layout(640, 440, scale)
		testing.expect_value(t, l.visible_rows, 8)
		_, search_ok := popup_row_at(l, 12)
		testing.expect(t, !search_ok)
		row, first_ok := popup_row_at(l, 68)
		testing.expect(t, first_ok && row == 0)
		next_row, next_ok := popup_row_at(l, 112)
		testing.expect(t, next_ok && next_row == 1)
		_, below_ok := popup_row_at(l, 420)
		testing.expect(t, !below_ok)
	}
}

// Checks fractional rounding and vertical text alignment.
@(test)
test_popup_layout_helpers :: proc(t: ^testing.T) {
	l := popup_layout(640, 440, 180)
	testing.expect_value(t, px(l, 15), i32(23))
	testing.expect_value(t, px(l, 12), i32(18))
	testing.expect_value(t, popup_baseline(Popup_Rect{0, 10, 100, 44}, 12, 4), i32(36))
}
