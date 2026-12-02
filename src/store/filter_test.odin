#+private
package store

import "core:bytes"
import "core:testing"

@(test)
test_filter_empty_query_pinned_first :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	ha, ea := push_text(&s, "a", 1)
	hb, eb := push_text(&s, "b", 2)
	hc, ec := push_text(&s, "c", 3)
	testing.expect(t, ea == nil && eb == nil && ec == nil)
	_, pin_ok := toggle_pin(&s, ha)
	testing.expect(t, pin_ok)

	res, err := filter(&s, "")
	testing.expect(t, err == nil)
	defer delete(res)
	testing.expect_value(t, len(res), 3)
	testing.expect_value(t, res[0], ha)
	testing.expect_value(t, res[1], hc)
	testing.expect_value(t, res[2], hb)
}

@(test)
test_filter_case_insensitive_subsequence :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	hw, e1 := push_text(&s, "Hello World", 1)
	hp, e2 := push_text(&s, "help", 2)
	_, e3 := push_text(&s, "xyz", 3)
	testing.expect(t, e1 == nil && e2 == nil && e3 == nil)

	res_hw, err1 := filter(&s, "HW")
	testing.expect(t, err1 == nil)
	defer delete(res_hw)
	testing.expect_value(t, len(res_hw), 1)
	testing.expect_value(t, res_hw[0], hw)

	res_hel, err2 := filter(&s, "hel")
	testing.expect(t, err2 == nil)
	defer delete(res_hel)
	testing.expect_value(t, len(res_hel), 2)
	testing.expect_value(t, res_hel[0], hp)
	testing.expect_value(t, res_hel[1], hw)
}

@(test)
test_filter_prefix_beats_recency :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	h1, e1 := push_text(&s, "foobar", 1)
	h2, e2 := push_text(&s, "xfoo", 2)
	testing.expect(t, e1 == nil && e2 == nil)

	res, err := filter(&s, "foo")
	testing.expect(t, err == nil)
	defer delete(res)
	testing.expect_value(t, len(res), 2)
	testing.expect_value(t, res[0], h1)
	testing.expect_value(t, res[1], h2)
}

@(test)
test_filter_word_boundary_beats_recency :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	h1, e1 := push_text(&s, "the_file", 1)
	h2, e2 := push_text(&s, "theafile", 2)
	testing.expect(t, e1 == nil && e2 == nil)

	res, err := filter(&s, "file")
	testing.expect(t, err == nil)
	defer delete(res)
	testing.expect_value(t, len(res), 2)
	testing.expect_value(t, res[0], h1)
	testing.expect_value(t, res[1], h2)
}

@(test)
test_filter_camel_case_boundary :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	h1, e1 := push_text(&s, "openFile", 1)
	h2, e2 := push_text(&s, "openfile", 2)
	testing.expect(t, e1 == nil && e2 == nil)

	res, err := filter(&s, "file")
	testing.expect(t, err == nil)
	defer delete(res)
	testing.expect_value(t, len(res), 2)
	testing.expect_value(t, res[0], h1)
	testing.expect_value(t, res[1], h2)
}

@(test)
test_filter_contiguous_run_beats_scattered :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	h1, e1 := push_text(&s, "xabcx", 1)
	h2, e2 := push_text(&s, "xaxbxc", 2)
	testing.expect(t, e1 == nil && e2 == nil)

	res, err := filter(&s, "abc")
	testing.expect(t, err == nil)
	defer delete(res)
	testing.expect_value(t, len(res), 2)
	testing.expect_value(t, res[0], h1)
	testing.expect_value(t, res[1], h2)
}

@(test)
test_filter_ties_newest_first :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	h1, e1 := push_text(&s, "ab1", 1)
	h2, e2 := push_text(&s, "ab2", 2)
	testing.expect(t, e1 == nil && e2 == nil)

	res, err := filter(&s, "ab")
	testing.expect(t, err == nil)
	defer delete(res)
	testing.expect_value(t, len(res), 2)
	testing.expect_value(t, res[0], h2)
	testing.expect_value(t, res[1], h1)
}

@(test)
test_filter_unicode_case :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	h, e := push_text(&s, "ÉCOLE", 1)
	testing.expect(t, e == nil)

	res, err := filter(&s, "éc")
	testing.expect(t, err == nil)
	defer delete(res)
	testing.expect_value(t, len(res), 1)
	testing.expect_value(t, res[0], h)
}

@(test)
test_filter_no_match_and_image :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	ha, ea := push_text(&s, "abc", 1)
	testing.expect(t, ea == nil)

	img := [10]u8{1, 2, 3, 4, 5, 6, 7, 8, 9, 10}
	r: bytes.Reader
	_, ei := push_reader(&s, .Image, bytes.reader_init(&r, img[:]), 2)
	testing.expect(t, ei == nil)

	res_none, err1 := filter(&s, "zzz")
	testing.expect(t, err1 == nil)
	defer delete(res_none)
	testing.expect_value(t, len(res_none), 0)

	res_a, err2 := filter(&s, "a")
	testing.expect(t, err2 == nil)
	defer delete(res_a)
	testing.expect_value(t, len(res_a), 1)
	testing.expect_value(t, res_a[0], ha)

	res_all, err3 := filter(&s, "")
	testing.expect(t, err3 == nil)
	defer delete(res_all)
	testing.expect_value(t, len(res_all), 2)
}

@(test)
test_filter_temp_allocator :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	_, e := push_text(&s, "abc", 1)
	testing.expect(t, e == nil)

	res, err := filter(&s, "", context.temp_allocator)
	defer free_all(context.temp_allocator)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(res), 1)
}
