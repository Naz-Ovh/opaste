package app

import "../store"
import "core:slice"
import "core:testing"

// Checks the new variable-height geometry and fallback screen dimensions.
@(test)
test_popup_variable_geometry :: proc(t: ^testing.T) {
	testing.expect_value(t, max_popup_height(1000), i32(840))
	testing.expect_value(t, max_popup_height(0), i32(672))
	testing.expect_value(t, list_room(1000), i32(718))
	testing.expect_value(t, list_room(1), i32(72))
	testing.expect_value(t, window_height(0), i32(158))
	testing.expect_value(t, window_height(200), i32(322))
	testing.expect_value(t, window_top(1000), i32(80))
	testing.expect_value(t, row_height(.Text), i32(36))
	testing.expect_value(t, row_height(.Multi), i32(52))
	testing.expect_value(t, row_height(.File), i32(52))
	testing.expect_value(t, row_height(.Image), i32(72))
	testing.expect_value(t, row_height(.Media), i32(72))
}

// Checks page slots at the beginning, middle, and end of a long result set.
@(test)
test_popup_page_slots :: proc(t: ^testing.T) {
	slots: [MAX_PAGE_SLOTS]int
	n := page_slots(20, 0, &slots)
	testing.expect(t, slice.equal(slots[:n], []int{0, 1, 2, -1, 19}))
	n = page_slots(20, 10, &slots)
	testing.expect(t, slice.equal(slots[:n], []int{0, -1, 8, 9, 10, 11, 12, -1, 19}))
	n = page_slots(20, 19, &slots)
	testing.expect(t, slice.equal(slots[:n], []int{0, -1, 17, 18, 19}))
	n = page_slots(3, 1, &slots)
	testing.expect(t, slice.equal(slots[:n], []int{0, 1, 2}))
}

// Checks row classification using previews and file payloads.
@(test)
test_popup_row_kind :: proc(t: ^testing.T) {
	testing.expect_value(
		t,
		row_kind(store.Clip_Meta{kind = .Text, preview = "one\n  "}, ""),
		Row_Kind.Text,
	)
	testing.expect_value(
		t,
		row_kind(store.Clip_Meta{kind = .Text, preview = "one\ntwo"}, ""),
		Row_Kind.Multi,
	)
	testing.expect_value(t, row_kind(store.Clip_Meta{kind = .Image}, ""), Row_Kind.Image)
	testing.expect_value(
		t,
		row_kind(store.Clip_Meta{kind = .Files}, "file:///tmp/a.txt"),
		Row_Kind.File,
	)
	testing.expect_value(
		t,
		row_kind(store.Clip_Meta{kind = .Files}, "file:///tmp/a.png"),
		Row_Kind.Media,
	)
}

// Checks settings geometry and accelerator display formatting.
@(test)
test_popup_settings_layout :: proc(t: ^testing.T) {
	testing.expect_value(t, settings_height(), i32(498))
	labels: [5]string
	n := hotkey_labels("<Super>v", &labels)
	testing.expect(t, slice.equal(labels[:n], []string{"Super", "V"}))
	n = hotkey_labels("<Control><Alt>F5", &labels)
	testing.expect(t, slice.equal(labels[:n], []string{"Ctrl", "Alt", "F5"}))
	n = hotkey_labels("<Primary>space", &labels)
	testing.expect(t, slice.equal(labels[:n], []string{"Ctrl", "Space"}))
	testing.expect_value(t, hotkey_labels("invalid", &labels), 0)
	buf: [32]byte
	testing.expect_value(t, format_count(5000, buf[:]), "5,000")
	testing.expect_value(t, format_count(500, buf[:]), "500")
}
