package store

import hm "core:container/handle_map"
import "core:fmt"
import "core:hash/xxhash"
import "core:io"
import vmem "core:mem/virtual"
import "core:os"
import "core:strings"

// Reads `src` to the end: small text goes inline, everything else streams to a blob file.
@(require_results)
push_reader :: proc(
	s: ^Store,
	kind: Clip_Kind,
	src: io.Reader,
	timestamp: i64,
) -> (
	h: Clip_Handle,
	err: Error,
) {
	buf: [16 * 1024]u8
	n, read_err := io.read_full(src, buf[:])
	at_end := read_err == .EOF || read_err == .Unexpected_EOF
	if read_err != nil && !at_end {
		return {}, read_err
	}
	if n == 0 {
		return {}, .Empty_Payload
	}
	if (kind == .Text || kind == .Files) && at_end && n <= INLINE_MAX {
		return push_inline(s, kind, string(buf[:n]), timestamp)
	}

	preview_buf: [PREVIEW_MAX]u8
	preview_len := 0
	if kind == .Text || kind == .Files {
		preview_len = copy(preview_buf[:], preview_of(string(buf[:n])))
	}

	file := os.create_temp_file(s.blob_dir, "blob-*.tmp") or_return
	file_open := true
	on_disk := strings.clone(os.name(file), s.allocator) or_return
	defer delete(on_disk, s.allocator)
	defer {
		if file_open {
			_ = os.close(file)
		}
		if err != nil {
			_ = os.remove(on_disk)
		}
	}

	state: xxhash.XXH3_state
	xxhash.XXH3_init_state(&state)
	_ = xxhash.XXH3_64_reset(&state)
	total := 0
	chunk := buf[:n]
	for {
		total += len(chunk)
		if total > BLOB_MAX {
			return {}, .Payload_Too_Large
		}
		_ = xxhash.XXH3_64_update(&state, chunk)
		io.write_full(os.to_writer(file), chunk) or_return
		if at_end {
			break
		}
		m, chunk_err := io.read(src, buf[:])
		chunk = buf[:m]
		if chunk_err == .EOF {
			at_end = true
		} else if chunk_err != nil {
			return {}, chunk_err
		}
	}
	file_open = false
	os.close(file) or_return
	hash := xxhash.XXH3_64_digest(&state)

	if existing, found := find_by_hash(s, hash); found {
		_ = os.remove(on_disk)
		touch(s, existing, timestamp)
		return existing, nil
	}
	identity := file_identity(kind, on_disk, hash)
	if existing, found := find_by_identity(s, kind, identity, hash); found {
		_ = os.remove(on_disk)
		touch(s, existing, timestamp)
		return existing, nil
	}
	final_path := blob_path(s, hash, s.allocator) or_return
	os.rename(on_disk, final_path) or_return
	delete(on_disk, s.allocator)
	on_disk = final_path

	preview := strings.clone(
		string(preview_buf[:preview_len]),
		vmem.arena_allocator(&s.arena),
	) or_return
	meta := Clip_Meta {
		hash      = hash,
		identity  = identity,
		timestamp = timestamp,
		size      = u64(total),
		kind      = kind,
		spilled   = true,
		preview   = preview,
	}
	return add_entry(s, meta, "")
}

// Returns a copy of the full payload of `h`, reading the blob file when spilled.
@(require_results)
load_payload :: proc(
	s: ^Store,
	h: Clip_Handle,
	allocator := context.allocator,
) -> (
	data: []byte,
	err: Error,
) {
	slot, ok := hm.get(&s.slots, h)
	if !ok {
		return nil, .Not_Found
	}
	meta := s.meta[h.idx]
	if !meta.spilled {
		return transmute([]byte)strings.clone(slot.text, allocator) or_return, nil
	}
	path := blob_path(s, meta.hash, s.allocator) or_return
	defer delete(path, s.allocator)
	return os.read_entire_file(path, allocator)
}

// Builds `<blob_dir>/<16 hex digits of hash>`.
@(require_results)
blob_path :: proc(
	s: ^Store,
	hash: u64,
	allocator := context.allocator,
) -> (
	path: string,
	err: Error,
) {
	name_buf: [16]u8
	name := fmt.bprintf(name_buf[:], "%016x", hash)
	return os.join_path({s.blob_dir, name}, allocator)
}

// Deletes the blob file for `hash`; a file that is already gone is not an error.
@(private)
@(require_results)
remove_blob :: proc(s: ^Store, hash: u64) -> Error {
	path := blob_path(s, hash, s.allocator) or_return
	defer delete(path, s.allocator)
	thumb := thumb_path(s, hash) or_return
	defer delete(thumb, s.allocator)
	if err := os.remove(thumb); err != nil && err != .Not_Exist {
		return err
	}
	if err := os.remove(path); err != nil && err != .Not_Exist {
		return err
	}
	return nil
}
