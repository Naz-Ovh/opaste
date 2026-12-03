package store

import "core:bufio"
import hm "core:container/handle_map"
import "core:io"
import "core:mem"
import vmem "core:mem/virtual"
import "core:os"
import "core:strings"

// File signature of the history index.
INDEX_MAGIC :: [4]u8{'O', 'P', 'I', 'X'}
// Current index format version.
INDEX_VERSION :: 2

// Index file header, little-endian on disk.
@(private)
Index_Header :: struct #packed {
	magic:   [4]u8,
	version: u32le,
	count:   u32le,
	_:       u32le,
}

// Per-entry record header, followed by `data_len` bytes: inline text, or the preview when spilled.
@(private)
Index_Record :: struct #packed {
	hash:      u64le,
	timestamp: i64le,
	size:      u64le,
	kind:      u8,
	flags:     Index_Flags,
	_:         u16le,
	data_len:  u32le,
}

// Per-record flag bits.
@(private)
Index_Flag :: enum u8 {
	Pinned,
	Spilled,
}

// Set of per-record flags, stored as one byte.
@(private)
Index_Flags :: bit_set[Index_Flag;u8]

// Writes every entry, oldest first, to `path` through a temp file, fsync, and rename.
@(require_results)
save_index :: proc(s: ^Store, path: string) -> (err: Error) {
	dir, _ := os.split_path(path)
	file := os.create_temp_file(dir, "index-*.tmp") or_return
	file_open := true
	tmp_path := strings.clone(os.name(file), s.allocator) or_return
	defer delete(tmp_path, s.allocator)
	defer {
		if file_open {
			_ = os.close(file)
		}
		if err != nil {
			_ = os.remove(tmp_path)
		}
	}

	buf: [16 * 1024]u8
	w: bufio.Writer
	bufio.writer_init_with_buf(&w, os.to_writer(file), buf[:])
	out := bufio.writer_to_writer(&w)

	header := Index_Header {
		magic   = INDEX_MAGIC,
		version = INDEX_VERSION,
		count   = u32le(len(s.order)),
	}
	io.write_full(out, mem.ptr_to_bytes(&header)) or_return
	for i := len(s.order) - 1; i >= 0; i -= 1 {
		h := s.order[i]
		meta := s.meta[h.idx]
		slot := hm.get(&s.slots, h)
		data := meta.preview if meta.spilled else slot.text
		flags: Index_Flags
		if meta.pinned {
			flags += {.Pinned}
		}
		if meta.spilled {
			flags += {.Spilled}
		}
		record := Index_Record {
			hash      = u64le(meta.hash),
			timestamp = i64le(meta.timestamp),
			size      = u64le(meta.size),
			kind      = u8(meta.kind),
			flags     = flags,
			data_len  = u32le(len(data)),
		}
		io.write_full(out, mem.ptr_to_bytes(&record)) or_return
		identity := u64le(meta.identity)
		io.write_full(out, mem.ptr_to_bytes(&identity)) or_return
		io.write_full(out, transmute([]u8)data) or_return
	}
	bufio.writer_flush(&w) or_return
	os.sync(file) or_return
	file_open = false
	os.close(file) or_return
	return os.rename(tmp_path, path)
}

// Replaces the contents of `s` with the index at `path`; on any error `s` is left unchanged.
@(require_results)
load_index :: proc(s: ^Store, path: string, migrated: ^bool = nil) -> (err: Error) {
	file := os.open(path) or_return
	defer _ = os.close(file)

	buf: [16 * 1024]u8
	r: bufio.Reader
	bufio.reader_init_with_buf(&r, os.to_reader(file), buf[:])
	src := bufio.reader_to_stream(&r)

	header: Index_Header
	read_exact(src, mem.ptr_to_bytes(&header)) or_return
	if header.magic != INDEX_MAGIC {
		return .Corrupt_Index
	}
	legacy := header.version == 1
	if !legacy && header.version != INDEX_VERSION {
		return .Unsupported_Version
	}

	fresh: Store
	init(&fresh, s.blob_dir, s.allocator) or_return
	fresh.max_items = s.max_items
	defer if err != nil {
		destroy(&fresh)
	}
	for _ in 0 ..< header.count {
		load_record(&fresh, src, legacy) or_return
	}
	extra: [1]u8
	if _, extra_err := io.read(src, extra[:]); extra_err != .EOF {
		return .Corrupt_Index
	}
	destroy(s)
	s^ = fresh
	if migrated != nil {
		migrated^ = legacy
	}
	return nil
}

// Reads one record from `src` and appends it as the newest entry of `s`.
@(private)
@(require_results)
load_record :: proc(s: ^Store, src: io.Reader, legacy: bool) -> Error {
	record: Index_Record
	read_exact(src, mem.ptr_to_bytes(&record)) or_return
	if record.kind > u8(max(Clip_Kind)) || record.flags - {.Pinned, .Spilled} != {} {
		return .Corrupt_Index
	}
	spilled := .Spilled in record.flags
	data_len := int(record.data_len)
	if spilled && data_len > PREVIEW_MAX {
		return .Corrupt_Index
	}
	if !spilled && (data_len == 0 || data_len > INLINE_MAX || u64(record.size) != u64(data_len)) {
		return .Corrupt_Index
	}
	if _, found := find_by_hash(s, u64(record.hash)); found {
		return .Corrupt_Index
	}
	identity: u64le
	if !legacy {
		read_exact(src, mem.ptr_to_bytes(&identity)) or_return
	}
	buffer: [INLINE_MAX]u8
	data := buffer[:data_len]
	read_exact(src, data) or_return
	meta := Clip_Meta {
		hash      = u64(record.hash),
		identity  = u64(identity),
		timestamp = i64(record.timestamp),
		size      = u64(record.size),
		kind      = Clip_Kind(record.kind),
		pinned    = .Pinned in record.flags,
		spilled   = spilled,
	}
	if legacy {
		meta.identity = payload_identity(meta.kind, data, meta.hash) if !spilled else meta.hash
		if spilled && meta.kind != .Files {
			path := blob_path(s, meta.hash, s.allocator) or_return
			defer delete(path, s.allocator)
			meta.identity = file_identity(meta.kind, path, meta.hash)
		}
	}
	if existing, found := find_by_identity(s, meta.kind, meta.identity, meta.hash); found {
		s.meta[existing.idx].pinned ||= meta.pinned
		touch(s, existing, meta.timestamp)
		return nil
	}
	text := strings.clone(string(data), vmem.arena_allocator(&s.arena)) or_return
	if spilled {
		meta.preview = text
		_ = add_entry(s, meta, "") or_return
	} else {
		meta.preview = preview_of(text)
		_ = add_entry(s, meta, text) or_return
	}
	return nil
}

// Fills `buf` completely; a short or empty read means the index is truncated.
@(private)
@(require_results)
read_exact :: proc(src: io.Reader, buf: []u8) -> Error {
	_, err := io.read_full(src, buf)
	if err == .EOF || err == .Unexpected_EOF {
		return .Corrupt_Index
	}
	if err != .None {
		return err
	}
	return nil
}
