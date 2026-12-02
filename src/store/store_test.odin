#+private
package store

import "core:bytes"
import "core:fmt"
import "core:hash/xxhash"
import "core:os"
import "core:strings"
import "core:testing"
import "core:unicode/utf8"

// Creates a fresh temp directory for one test; free it with remove_test_dir.
make_test_dir :: proc(t: ^testing.T) -> string {
	dir, err := os.make_directory_temp("", "opaste-test-*", context.allocator)
	testing.expectf(t, err == nil, "make_directory_temp failed: %v", err)
	return dir
}

// Deletes a directory made by make_test_dir and frees its path.
remove_test_dir :: proc(dir: string) {
	_ = os.remove_all(dir)
	delete(dir)
}

@(test)
test_push_text_and_get :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	h, err := push_text(&s, "hello", 1)
	testing.expect(t, err == nil)
	testing.expect_value(t, count(&s), 1)

	meta, text, ok := get(&s, h)
	testing.expect(t, ok)
	testing.expect_value(t, text, "hello")
	testing.expect_value(t, meta.preview, "hello")
	testing.expect_value(t, meta.size, u64(5))
	testing.expect_value(t, meta.kind, Clip_Kind.Text)
	testing.expect(t, !meta.spilled)
	testing.expect(t, !meta.pinned)
	testing.expect_value(t, meta.timestamp, i64(1))
	testing.expect_value(t, meta.hash, xxhash.XXH3_64(transmute([]u8)string("hello")))
}

@(test)
test_push_text_rejects_empty_and_oversized :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	_, empty_err := push_text(&s, "", 1)
	testing.expect(t, empty_err == Store_Error.Empty_Payload)

	oversized := strings.repeat("a", INLINE_MAX + 1)
	defer delete(oversized)
	_, big_err := push_text(&s, oversized, 2)
	testing.expect(t, big_err == Store_Error.Payload_Too_Large)

	exact := strings.repeat("b", INLINE_MAX)
	defer delete(exact)
	_, ok_err := push_text(&s, exact, 3)
	testing.expect(t, ok_err == nil)
	testing.expect_value(t, count(&s), 1)
}

@(test)
test_push_text_dedup_moves_to_front :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	ha, err_a := push_text(&s, "a", 1)
	testing.expect(t, err_a == nil)
	hb, err_b := push_text(&s, "b", 2)
	testing.expect(t, err_b == nil)
	ha2, err_a2 := push_text(&s, "a", 3)
	testing.expect(t, err_a2 == nil)

	testing.expect_value(t, ha2, ha)
	testing.expect_value(t, count(&s), 2)
	ord := ordered(&s)
	testing.expect_value(t, len(ord), 2)
	testing.expect_value(t, ord[0], ha)
	testing.expect_value(t, ord[1], hb)

	meta, _, ok := get(&s, ha)
	testing.expect(t, ok)
	testing.expect_value(t, meta.timestamp, i64(3))
}

@(test)
test_cap_evicts_oldest_unpinned :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	handles: [DEFAULT_MAX_ITEMS + 6]Clip_Handle
	buf: [32]u8
	for i in 0 ..< DEFAULT_MAX_ITEMS + 6 {
		text := fmt.bprintf(buf[:], "item %d", i)
		h, err := push_text(&s, text, i64(i))
		testing.expect(t, err == nil)
		handles[i] = h
		if i == 0 {
			pinned, ok := toggle_pin(&s, h)
			testing.expect(t, ok)
			testing.expect(t, pinned)
		}
	}

	testing.expect_value(t, count(&s), DEFAULT_MAX_ITEMS)
	testing.expect(t, is_valid(&s, handles[0]))
	for i in 1 ..= 6 {
		testing.expect(t, !is_valid(&s, handles[i]))
	}
	testing.expect(t, is_valid(&s, handles[7]))
}

@(test)
test_cap_keeps_newest_when_all_pinned :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	buf: [32]u8
	for i in 0 ..< DEFAULT_MAX_ITEMS {
		text := fmt.bprintf(buf[:], "pinned %d", i)
		h, err := push_text(&s, text, i64(i))
		testing.expect(t, err == nil)
		pinned, ok := toggle_pin(&s, h)
		testing.expect(t, ok)
		testing.expect(t, pinned)
	}

	newest, err := push_text(&s, "newest", i64(DEFAULT_MAX_ITEMS))
	testing.expect(t, err == nil)
	testing.expect_value(t, count(&s), DEFAULT_MAX_ITEMS + 1)
	testing.expect(t, is_valid(&s, newest))
	testing.expect_value(t, ordered(&s)[0], newest)
}

@(test)
test_remove_and_clear_unpinned :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	ha, err_a := push_text(&s, "a", 1)
	testing.expect(t, err_a == nil)
	hb, err_b := push_text(&s, "b", 2)
	testing.expect(t, err_b == nil)
	_, err_c := push_text(&s, "c", 3)
	testing.expect(t, err_c == nil)

	pinned, pin_ok := toggle_pin(&s, hb)
	testing.expect(t, pin_ok)
	testing.expect(t, pinned)

	found1, rem_err1 := remove(&s, ha)
	testing.expect(t, rem_err1 == nil)
	testing.expect(t, found1)

	found2, rem_err2 := remove(&s, ha)
	testing.expect(t, rem_err2 == nil)
	testing.expect(t, !found2)

	testing.expect(t, clear_unpinned(&s) == nil)
	testing.expect_value(t, count(&s), 1)
	ord := ordered(&s)
	testing.expect_value(t, len(ord), 1)
	testing.expect_value(t, ord[0], hb)
}

@(test)
test_toggle_pin :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	h, err := push_text(&s, "pin me", 1)
	testing.expect(t, err == nil)

	p1, ok1 := toggle_pin(&s, h)
	testing.expect(t, ok1)
	testing.expect(t, p1)

	p2, ok2 := toggle_pin(&s, h)
	testing.expect(t, ok2)
	testing.expect(t, !p2)

	found, rem_err := remove(&s, h)
	testing.expect(t, rem_err == nil)
	testing.expect(t, found)

	_, ok3 := toggle_pin(&s, h)
	testing.expect(t, !ok3)
}

@(test)
test_compaction_keeps_text :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	handles: [20]Clip_Handle
	for i in 0 ..< 20 {
		ch := [1]u8{u8('a') + u8(i)}
		payload := strings.repeat(string(ch[:]), 8000)
		defer delete(payload)
		h, err := push_text(&s, payload, i64(i))
		testing.expect(t, err == nil)
		handles[i] = h
	}

	for i in 0 ..< 15 {
		found, rem_err := remove(&s, handles[i])
		testing.expect(t, rem_err == nil)
		testing.expect(t, found)
	}

	testing.expect_value(t, s.dead_bytes, 32000)
	testing.expect_value(t, s.live_bytes, 40000)

	for i in 15 ..< 20 {
		meta, text, ok := get(&s, handles[i])
		testing.expect(t, ok)
		testing.expect_value(t, len(text), 8000)
		expected_byte := u8('a') + u8(i)
		testing.expect_value(t, text[0], expected_byte)
		testing.expect_value(t, text[len(text) - 1], expected_byte)
		testing.expect_value(t, raw_data(meta.preview), raw_data(text))
	}
}

@(test)
test_preview_cuts_at_rune_boundary :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	tail := strings.repeat("é", 200)
	defer delete(tail)
	payload := strings.concatenate({"a", tail})
	defer delete(payload)

	h, err := push_text(&s, payload, 1)
	testing.expect(t, err == nil)

	meta, _, ok := get(&s, h)
	testing.expect(t, ok)
	testing.expect_value(t, len(meta.preview), 255)
	testing.expect(t, utf8.valid_string(meta.preview))
}

@(test)
test_destroy_zero_store :: proc(t: ^testing.T) {
	s: Store
	destroy(&s)
}

// Checks promotion changes recency and rejects stale handles.
@(test)
test_promote :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)
	first, err := push_text(&s, "first", 1)
	testing.expect(t, err == nil)
	_, err = push_text(&s, "second", 2)
	testing.expect(t, err == nil)
	testing.expect(t, promote(&s, first, 3))
	testing.expect_value(t, ordered(&s)[0], first)
	meta, _, found := get(&s, first)
	testing.expect(t, found && meta.timestamp == 3)
	_, err = remove(&s, first)
	testing.expect(t, err == nil)
	testing.expect(t, !promote(&s, first, 4))
}

// Checks sidecar validation and removal with its image entry.
@(test)
test_thumbnail_sidecar :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)
	reader: bytes.Reader
	h, err := push_reader(&s, .Image, bytes.reader_init(&reader, []u8{1, 2, 3}), 1)
	testing.expect(t, err == nil)
	meta, _, _ := get(&s, h)
	pixels := [8]u8{1, 2, 3, 4, 5, 6, 7, 8}
	testing.expect(t, save_thumb(&s, meta.hash, 2, 1, pixels[:]) == nil)
	w, height, loaded, load_err := load_thumb(&s, meta.hash)
	testing.expect(t, load_err == nil && w == 2 && height == 1 && bytes.equal(loaded, pixels[:]))
	delete(loaded)
	path, path_err := thumb_path(&s, meta.hash)
	testing.expect(t, path_err == nil)
	defer delete(path, s.allocator)
	testing.expect(t, os.write_entire_file(path, []u8{0, 1, 2}) == nil)
	_, _, _, load_err = load_thumb(&s, meta.hash)
	testing.expect(t, load_err != nil)
	testing.expect(t, save_thumb(&s, meta.hash, 2, 1, pixels[:]) == nil)
	bad := [16]u8{'X', 'P', 'T', 'H', 2, 0, 1, 0, 1, 2, 3, 4, 5, 6, 7, 8}
	testing.expect(t, os.write_entire_file(path, bad[:]) == nil)
	_, _, _, load_err = load_thumb(&s, meta.hash)
	testing.expect(t, load_err != nil)
	found, remove_err := remove(&s, h)
	testing.expect(t, found && remove_err == nil)
	_, _, _, load_err = load_thumb(&s, meta.hash)
	missing, is_os := load_err.(os.Error)
	testing.expect(t, is_os && missing == .Not_Exist)
}

@(test)
test_configurable_limit :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)
	testing.expect_value(t, item_limit(&s), 500)
	handles: [5]Clip_Handle
	buf: [16]byte
	for i in 0 ..< 5 {
		h, err := push_text(&s, fmt.bprintf(buf[:], "entry %d", i), i64(i))
		testing.expect(t, err == nil)
		handles[i] = h
	}
	testing.expect(t, set_max_items(&s, 3) == nil)
	testing.expect_value(t, count(&s), 3)
	for i in 0 ..< 5 {
		testing.expect_value(t, is_valid(&s, handles[i]), i >= 2)
	}
	_, ok := toggle_pin(&s, handles[2])
	testing.expect(t, ok)
	testing.expect(t, set_max_items(&s, 2) == nil)
	testing.expect_value(t, count(&s), 2)
	testing.expect(t, is_valid(&s, handles[2]))
	testing.expect(t, !is_valid(&s, handles[3]))
	testing.expect(t, is_valid(&s, handles[4]))
}

@(test)
test_files_round_trip :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)
	payload := "file:///tmp/example\r\n"
	h, err := push_files(&s, payload, 1)
	testing.expect(t, err == nil)
	h2, err2 := push_files(&s, payload, 2)
	testing.expect(t, err2 == nil)
	testing.expect_value(t, h2, h)
	meta, text, ok := get(&s, h)
	testing.expect(t, ok)
	testing.expect_value(t, meta.kind, Clip_Kind.Files)
	testing.expect_value(t, text, payload)
	path, path_err := os.join_path({dir, "index.bin"}, context.allocator)
	testing.expect(t, path_err == nil)
	defer delete(path)
	testing.expect(t, save_index(&s, path) == nil)
	s2: Store
	testing.expect(t, init(&s2, dir) == nil)
	defer destroy(&s2)
	testing.expect(t, load_index(&s2, path) == nil)
	testing.expect_value(t, count(&s2), 1)
	loaded_meta, loaded_text, loaded_ok := get(&s2, ordered(&s2)[0])
	testing.expect(t, loaded_ok)
	testing.expect_value(t, loaded_meta.kind, Clip_Kind.Files)
	testing.expect_value(t, loaded_text, payload)
}

@(test)
test_load_index_preserves_limit :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)
	testing.expect(t, set_max_items(&s, 1000) == nil)
	buf: [32]byte
	for i in 0 ..< 600 {
		_, err := push_text(&s, fmt.bprintf(buf[:], "entry %d", i), i64(i))
		testing.expect(t, err == nil)
	}
	path, path_err := os.join_path({dir, "index.bin"}, context.allocator)
	testing.expect(t, path_err == nil)
	defer delete(path)
	testing.expect(t, save_index(&s, path) == nil)

	configured: Store
	testing.expect(t, init(&configured, dir) == nil)
	defer destroy(&configured)
	testing.expect(t, set_max_items(&configured, 1000) == nil)
	testing.expect(t, load_index(&configured, path) == nil)
	testing.expect_value(t, count(&configured), 600)
	testing.expect_value(t, item_limit(&configured), 1000)

	default_store: Store
	testing.expect(t, init(&default_store, dir) == nil)
	defer destroy(&default_store)
	testing.expect(t, load_index(&default_store, path) == nil)
	testing.expect_value(t, count(&default_store), 500)
}
