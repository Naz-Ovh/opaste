#+private
package store

import "core:bytes"
import "core:fmt"
import "core:hash/xxhash"
import "core:os"
import "core:strings"
import "core:testing"

@(test)
test_push_reader_small_text_stays_inline :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	r: bytes.Reader
	h, err := push_reader(&s, .Text, bytes.reader_init(&r, transmute([]u8)string("hello")), 1)
	testing.expect(t, err == nil)

	meta, text, ok := get(&s, h)
	testing.expect(t, ok)
	testing.expect(t, !meta.spilled)
	testing.expect_value(t, text, "hello")

	infos, dir_err := os.read_all_directory_by_path(dir, context.allocator)
	testing.expect(t, dir_err == nil)
	defer os.file_info_slice_delete(infos, context.allocator)
	testing.expect_value(t, len(infos), 0)
}

@(test)
test_push_reader_empty :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	r: bytes.Reader
	_, err := push_reader(&s, .Text, bytes.reader_init(&r, nil), 1)
	testing.expect(t, err == Store_Error.Empty_Payload)
}

@(test)
test_push_reader_spills_large_text :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	payload := strings.repeat("x", INLINE_MAX + 1)
	defer delete(payload)
	r: bytes.Reader
	h, err := push_reader(&s, .Text, bytes.reader_init(&r, transmute([]u8)payload), 1)
	testing.expect(t, err == nil)

	meta, text, ok := get(&s, h)
	testing.expect(t, ok)
	testing.expect(t, meta.spilled)
	testing.expect_value(t, text, "")
	testing.expect_value(t, meta.size, u64(INLINE_MAX + 1))
	testing.expect_value(t, len(meta.preview), PREVIEW_MAX)
	testing.expect_value(t, meta.hash, xxhash.XXH3_64(transmute([]u8)payload))

	path, path_err := blob_path(&s, meta.hash)
	testing.expect(t, path_err == nil)
	defer delete(path)
	testing.expect(t, os.exists(path))

	loaded, load_err := load_payload(&s, h)
	testing.expect(t, load_err == nil)
	defer delete(loaded)
	testing.expect(t, bytes.equal(loaded, transmute([]u8)payload))
}

@(test)
test_push_reader_dedups_blob :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	payload := strings.repeat("y", INLINE_MAX + 100)
	defer delete(payload)

	r1: bytes.Reader
	h1, err1 := push_reader(&s, .Text, bytes.reader_init(&r1, transmute([]u8)payload), 1)
	testing.expect(t, err1 == nil)

	r2: bytes.Reader
	h2, err2 := push_reader(&s, .Text, bytes.reader_init(&r2, transmute([]u8)payload), 2)
	testing.expect(t, err2 == nil)

	testing.expect_value(t, h2, h1)
	testing.expect_value(t, count(&s), 1)

	infos, dir_err := os.read_all_directory_by_path(dir, context.allocator)
	testing.expect(t, dir_err == nil)
	defer os.file_info_slice_delete(infos, context.allocator)
	testing.expect_value(t, len(infos), 1)
}

@(test)
test_push_reader_multi_chunk_image :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	payload := make([]u8, 100_000)
	defer delete(payload)
	for i in 0 ..< len(payload) {
		payload[i] = u8(i * 7)
	}

	r: bytes.Reader
	h, err := push_reader(&s, .Image, bytes.reader_init(&r, payload), 1)
	testing.expect(t, err == nil)

	meta, _, ok := get(&s, h)
	testing.expect(t, ok)
	testing.expect_value(t, meta.hash, xxhash.XXH3_64(payload))
	testing.expect_value(t, meta.preview, "")

	loaded, load_err := load_payload(&s, h)
	testing.expect(t, load_err == nil)
	defer delete(loaded)
	testing.expect(t, bytes.equal(loaded, payload))
}

@(test)
test_small_image_still_spills :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	payload := [10]u8{1, 2, 3, 4, 5, 6, 7, 8, 9, 10}
	r: bytes.Reader
	h, err := push_reader(&s, .Image, bytes.reader_init(&r, payload[:]), 1)
	testing.expect(t, err == nil)

	meta, _, ok := get(&s, h)
	testing.expect(t, ok)
	testing.expect(t, meta.spilled)
}

@(test)
test_remove_unlinks_blob :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	payload := strings.repeat("z", INLINE_MAX + 50)
	defer delete(payload)
	r: bytes.Reader
	h, err := push_reader(&s, .Text, bytes.reader_init(&r, transmute([]u8)payload), 1)
	testing.expect(t, err == nil)

	meta, _, ok := get(&s, h)
	testing.expect(t, ok)
	path, path_err := blob_path(&s, meta.hash)
	testing.expect(t, path_err == nil)
	defer delete(path)

	found, rem_err := remove(&s, h)
	testing.expect(t, rem_err == nil)
	testing.expect(t, found)
	testing.expect(t, !os.exists(path))
}

@(test)
test_eviction_unlinks_blob :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	payload := strings.repeat("e", INLINE_MAX + 10)
	defer delete(payload)
	r: bytes.Reader
	blob_h, blob_err := push_reader(&s, .Text, bytes.reader_init(&r, transmute([]u8)payload), 0)
	testing.expect(t, blob_err == nil)

	meta, _, ok := get(&s, blob_h)
	testing.expect(t, ok)
	path, path_err := blob_path(&s, meta.hash)
	testing.expect(t, path_err == nil)
	defer delete(path)

	buf: [32]u8
	for i in 1 ..= DEFAULT_MAX_ITEMS {
		text := fmt.bprintf(buf[:], "small %d", i)
		_, err := push_text(&s, text, i64(i))
		testing.expect(t, err == nil)
	}

	testing.expect(t, !is_valid(&s, blob_h))
	testing.expect(t, !os.exists(path))
	testing.expect_value(t, count(&s), DEFAULT_MAX_ITEMS)
}

@(test)
test_load_payload_inline_and_stale :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	h, err := push_text(&s, "hello", 1)
	testing.expect(t, err == nil)

	loaded, load_err := load_payload(&s, h)
	testing.expect(t, load_err == nil)
	testing.expect_value(t, string(loaded), "hello")
	delete(loaded)

	found, rem_err := remove(&s, h)
	testing.expect(t, rem_err == nil)
	testing.expect(t, found)

	_, stale_err := load_payload(&s, h)
	testing.expect(t, stale_err == Store_Error.Not_Found)
}

@(test)
test_files_reader_inline_and_spilled :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)
	r: bytes.Reader
	h, err := push_reader(&s, .Files, bytes.reader_init(&r, transmute([]byte)string("file:///tmp/a")), 1)
	testing.expect(t, err == nil)
	meta, text, ok := get(&s, h)
	testing.expect(t, ok && !meta.spilled)
	testing.expect_value(t, meta.kind, Clip_Kind.Files)
	testing.expect_value(t, text, "file:///tmp/a")
	large := strings.repeat("x", INLINE_MAX + 1)
	defer delete(large)
	r2: bytes.Reader
	h2, err2 := push_reader(&s, .Files, bytes.reader_init(&r2, transmute([]byte)large), 2)
	testing.expect(t, err2 == nil)
	meta2, _, ok2 := get(&s, h2)
	testing.expect(t, ok2 && meta2.spilled)
	testing.expect_value(t, meta2.kind, Clip_Kind.Files)
	testing.expect_value(t, meta2.preview, large[:PREVIEW_MAX])
}
