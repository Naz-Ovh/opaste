#+private
package store

import "core:bytes"
import "core:hash/xxhash"
import "core:io"
import "core:mem"
import "core:os"
import "core:strings"
import "core:testing"

@(test)
test_index_round_trip :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	ha, ea := push_text(&s, "a", 1)
	_, eb := push_text(&s, "b", 2)
	testing.expect(t, ea == nil && eb == nil)
	_, pin_ok := toggle_pin(&s, ha)
	testing.expect(t, pin_ok)

	big := strings.repeat("x", INLINE_MAX + 1)
	defer delete(big)
	r: bytes.Reader
	h_big, e_big := push_reader(&s, .Text, bytes.reader_init(&r, transmute([]u8)big), 3)
	testing.expect(t, e_big == nil)
	_, ec := push_text(&s, "c", 4)
	testing.expect(t, ec == nil)

	path, path_err := os.join_path({dir, "index.bin"}, context.allocator)
	testing.expect(t, path_err == nil)
	defer delete(path)

	testing.expect(t, save_index(&s, path) == nil)
	testing.expect(t, save_index(&s, path) == nil)

	s2: Store
	testing.expect(t, init(&s2, dir) == nil)
	defer destroy(&s2)
	_, e_old := push_text(&s2, "old", 0)
	testing.expect(t, e_old == nil)
	testing.expect(t, load_index(&s2, path) == nil)
	testing.expect_value(t, count(&s2), 4)

	ord1 := ordered(&s)
	ord2 := ordered(&s2)
	spilled_idx := -1
	for i in 0 ..< 4 {
		m1, t1, ok1 := get(&s, ord1[i])
		m2, t2, ok2 := get(&s2, ord2[i])
		testing.expect(t, ok1 && ok2)
		testing.expect_value(t, m2.hash, m1.hash)
		testing.expect_value(t, m2.timestamp, m1.timestamp)
		testing.expect_value(t, m2.size, m1.size)
		testing.expect_value(t, m2.kind, m1.kind)
		testing.expect_value(t, m2.pinned, m1.pinned)
		testing.expect_value(t, m2.spilled, m1.spilled)
		testing.expect_value(t, m2.preview, m1.preview)
		testing.expect_value(t, t2, t1)
		if ord1[i] == h_big {
			spilled_idx = i
		}
	}
	testing.expect(t, spilled_idx >= 0)

	loaded, load_err := load_payload(&s2, ord2[spilled_idx])
	testing.expect(t, load_err == nil)
	defer delete(loaded)
	testing.expect(t, bytes.equal(loaded, transmute([]u8)big))

	infos, dir_err := os.read_all_directory_by_path(dir, context.allocator)
	testing.expect(t, dir_err == nil)
	defer os.file_info_slice_delete(infos, context.allocator)
	testing.expect_value(t, len(infos), 2)
}

@(test)
test_index_upgrades_duplicate_legacy_text :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	path, path_err := os.join_path({dir, "index.bin"}, context.allocator)
	testing.expect(t, path_err == nil)
	defer delete(path)
	file, open_err := os.open(path, {.Write, .Create, .Trunc})
	if !testing.expect(t, open_err == nil) {
		return
	}
	writer := os.to_writer(file)
	header := Index_Header{magic = INDEX_MAGIC, version = 1, count = 2}
	_, header_err := io.write_full(writer, mem.ptr_to_bytes(&header))
	testing.expect(t, header_err == nil)
	entries := [2]string{"line 1\r\nline 2", "line 1\nline 2"}
	for text, i in entries {
		record := Index_Record {
			hash      = u64le(xxhash.XXH3_64(transmute([]u8)text)),
			timestamp = i64le(i + 1),
			size      = u64le(len(text)),
			data_len  = u32le(len(text)),
			flags     = {.Pinned} if i == 1 else {},
		}
		_, record_err := io.write_full(writer, mem.ptr_to_bytes(&record))
		_, text_err := io.write_full(writer, transmute([]u8)text)
		testing.expect(t, record_err == nil && text_err == nil)
	}
	testing.expect(t, os.close(file) == nil)

	migrated: bool
	testing.expect(t, load_index(&s, path, &migrated) == nil && migrated)
	if !testing.expect_value(t, count(&s), 1) {
		return
	}
	meta, text, found := get(&s, ordered(&s)[0])
	testing.expect(t, found && meta.pinned)
	testing.expect_value(t, meta.timestamp, 2)
	testing.expect_value(t, text, "line 1\r\nline 2")
	testing.expect(t, save_index(&s, path) == nil)
	testing.expect(t, load_index(&s, path, &migrated) == nil && !migrated)
	_, push_err := push_text(&s, "line 1\nline 2", 3)
	testing.expect(t, push_err == nil)
	testing.expect_value(t, count(&s), 1)
}

@(test)
test_index_missing_file :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	path, path_err := os.join_path({dir, "nope.bin"}, context.allocator)
	testing.expect(t, path_err == nil)
	defer delete(path)

	err := load_index(&s, path)
	testing.expect(t, err == os.Error(.Not_Exist))
}

@(test)
test_index_bad_magic_keeps_store :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	_, ea := push_text(&s, "a", 1)
	_, eb := push_text(&s, "b", 2)
	testing.expect(t, ea == nil && eb == nil)

	path, path_err := os.join_path({dir, "index.bin"}, context.allocator)
	testing.expect(t, path_err == nil)
	defer delete(path)
	testing.expect(t, save_index(&s, path) == nil)

	raw, read_err := os.read_entire_file(path, context.allocator)
	testing.expect(t, read_err == nil)
	defer delete(raw)
	raw[0] = 'X'
	testing.expect(t, os.write_entire_file(path, raw) == nil)

	s2: Store
	testing.expect(t, init(&s2, dir) == nil)
	defer destroy(&s2)
	h_old, e_old := push_text(&s2, "old", 10)
	testing.expect(t, e_old == nil)

	testing.expect(t, load_index(&s2, path) == Store_Error.Corrupt_Index)
	testing.expect_value(t, count(&s2), 1)
	_, old_text, ok := get(&s2, h_old)
	testing.expect(t, ok)
	testing.expect_value(t, old_text, "old")
}

@(test)
test_index_unknown_version :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	_, ea := push_text(&s, "a", 1)
	_, eb := push_text(&s, "b", 2)
	testing.expect(t, ea == nil && eb == nil)

	path, path_err := os.join_path({dir, "index.bin"}, context.allocator)
	testing.expect(t, path_err == nil)
	defer delete(path)
	testing.expect(t, save_index(&s, path) == nil)

	raw, read_err := os.read_entire_file(path, context.allocator)
	testing.expect(t, read_err == nil)
	defer delete(raw)
	raw[4] = INDEX_VERSION + 1
	testing.expect(t, os.write_entire_file(path, raw) == nil)

	testing.expect(t, load_index(&s, path) == Store_Error.Unsupported_Version)
}

@(test)
test_index_truncated :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	_, ea := push_text(&s, "a", 1)
	_, eb := push_text(&s, "b", 2)
	testing.expect(t, ea == nil && eb == nil)

	path, path_err := os.join_path({dir, "index.bin"}, context.allocator)
	testing.expect(t, path_err == nil)
	defer delete(path)
	testing.expect(t, save_index(&s, path) == nil)

	raw, read_err := os.read_entire_file(path, context.allocator)
	testing.expect(t, read_err == nil)
	defer delete(raw)

	testing.expect(t, os.write_entire_file(path, raw[:len(raw) - 3]) == nil)
	testing.expect(t, load_index(&s, path) == Store_Error.Corrupt_Index)

	testing.expect(t, os.write_entire_file(path, raw[:10]) == nil)
	testing.expect(t, load_index(&s, path) == Store_Error.Corrupt_Index)

	testing.expect(t, os.write_entire_file(path, raw[:0]) == nil)
	testing.expect(t, load_index(&s, path) == Store_Error.Corrupt_Index)
}

@(test)
test_index_bad_record :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	_, ea := push_text(&s, "a", 1)
	_, eb := push_text(&s, "b", 2)
	testing.expect(t, ea == nil && eb == nil)

	path, path_err := os.join_path({dir, "index.bin"}, context.allocator)
	testing.expect(t, path_err == nil)
	defer delete(path)
	testing.expect(t, save_index(&s, path) == nil)

	orig, read_err := os.read_entire_file(path, context.allocator)
	testing.expect(t, read_err == nil)
	defer delete(orig)

	bad_kind := make([]u8, len(orig))
	defer delete(bad_kind)
	copy(bad_kind, orig)
	bad_kind[16 + 24] = 7
	testing.expect(t, os.write_entire_file(path, bad_kind) == nil)
	testing.expect(t, load_index(&s, path) == Store_Error.Corrupt_Index)

	bad_flag := make([]u8, len(orig))
	defer delete(bad_flag)
	copy(bad_flag, orig)
	bad_flag[16 + 25] = 0x80
	testing.expect(t, os.write_entire_file(path, bad_flag) == nil)
	testing.expect(t, load_index(&s, path) == Store_Error.Corrupt_Index)
}

@(test)
test_index_trailing_bytes :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: Store
	testing.expect(t, init(&s, dir) == nil)
	defer destroy(&s)

	_, ea := push_text(&s, "a", 1)
	_, eb := push_text(&s, "b", 2)
	testing.expect(t, ea == nil && eb == nil)

	path, path_err := os.join_path({dir, "index.bin"}, context.allocator)
	testing.expect(t, path_err == nil)
	defer delete(path)
	testing.expect(t, save_index(&s, path) == nil)

	raw, read_err := os.read_entire_file(path, context.allocator)
	testing.expect(t, read_err == nil)
	defer delete(raw)

	extra := make([]u8, len(raw) + 1)
	defer delete(extra)
	copy(extra, raw)
	extra[len(raw)] = 0
	testing.expect(t, os.write_entire_file(path, extra) == nil)
	testing.expect(t, load_index(&s, path) == Store_Error.Corrupt_Index)
}
