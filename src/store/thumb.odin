package store

import "core:io"
import "core:mem"
import "core:os"
import "core:strings"

// Maximum thumbnail width and height.
THUMB_MAX :: 128

THUMB_MAGIC :: [4]u8{'O', 'P', 'T', 'H'}

// Thumbnail file header.
Thumb_Header :: struct #packed {
	magic:  [4]u8,
	width:  u16le,
	height: u16le,
}

// Builds the sidecar path from the blob path.
@(require_results)
thumb_path :: proc(s: ^Store, hash: u64) -> (path_out: string, err: Error) {
	path := blob_path(s, hash, s.allocator) or_return
	defer delete(path, s.allocator)
	return strings.concatenate({path, ".thumb"}, s.allocator)
}

// Atomically writes straight RGBA pixels alongside a blob.
@(require_results)
save_thumb :: proc(s: ^Store, hash: u64, width, height: int, rgba: []u8) -> (err: Error) {
	if width < 1 ||
	   height < 1 ||
	   width > THUMB_MAX ||
	   height > THUMB_MAX ||
	   len(rgba) != width * height * 4 {
		return .Corrupt_Index
	}
	path := thumb_path(s, hash) or_return
	defer delete(path, s.allocator)
	file := os.create_temp_file(s.blob_dir, "thumb-*.tmp") or_return
	file_open := true
	tmp := strings.clone(os.name(file), s.allocator) or_return
	defer delete(tmp, s.allocator)
	defer {
		if file_open {
			_ = os.close(file)
		}
		if err != nil {
			_ = os.remove(tmp)
		}
	}
	header := Thumb_Header {
		magic  = {'O', 'P', 'T', 'H'},
		width  = u16le(width),
		height = u16le(height),
	}
	io.write_full(os.to_writer(file), mem.ptr_to_bytes(&header)) or_return
	io.write_full(os.to_writer(file), rgba) or_return
	os.sync(file) or_return
	file_open = false
	os.close(file) or_return
	return os.rename(tmp, path)
}

// Loads and validates a thumbnail sidecar.
@(require_results)
load_thumb :: proc(
	s: ^Store,
	hash: u64,
	allocator := context.allocator,
) -> (
	width, height: int,
	rgba: []u8,
	err: Error,
) {
	path := thumb_path(s, hash) or_return
	defer delete(path, s.allocator)
	file := os.open(path) or_return
	defer _ = os.close(file)
	header: Thumb_Header
	if _, read_err := io.read_full(os.to_reader(file), mem.ptr_to_bytes(&header));
	   read_err != nil {
		return 0, 0, nil, .Corrupt_Index
	}
	width, height = int(header.width), int(header.height)
	if header.magic != THUMB_MAGIC ||
	   width < 1 ||
	   height < 1 ||
	   width > THUMB_MAX ||
	   height > THUMB_MAX {
		return 0, 0, nil, .Corrupt_Index
	}
	rgba = make([]u8, width * height * 4, allocator) or_return
	if _, read_err := io.read_full(os.to_reader(file), rgba); read_err != nil {
		delete(rgba, allocator)
		return 0, 0, nil, .Corrupt_Index
	}
	extra: [1]u8
	if _, read_err := io.read(os.to_reader(file), extra[:]); read_err != .EOF {
		delete(rgba, allocator)
		return 0, 0, nil, .Corrupt_Index
	}
	return width, height, rgba, nil
}
