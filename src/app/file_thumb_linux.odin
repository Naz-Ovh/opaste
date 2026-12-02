package app

import "core:crypto/legacy/md5"
import "core:os"
import "core:strings"

// Hashes the exact URI as a lowercase hexadecimal MD5 digest.
thumbnail_hash :: proc(uri: string, buf: ^[32]byte) -> string {
	ctx: md5.Context
	md5.init(&ctx)
	md5.update(&ctx, transmute([]byte)uri)
	hash: [16]byte
	md5.final(&ctx, hash[:])
	digits := "0123456789abcdef"
	for b, i in hash {
		buf[i * 2] = digits[b >> 4]
		buf[i * 2 + 1] = digits[b & 15]
	}
	return string(buf[:])
}

// Returns the cached freedesktop thumbnail path for a URI, if one exists.
@(require_results)
cached_thumbnail_path :: proc(
	uri: string,
	allocator := context.allocator,
) -> (
	path: string,
	ok: bool,
) {
	base, found := base_dir("XDG_CACHE_HOME", "/.cache", context.temp_allocator)
	if !found {
		return "", false
	}
	defer delete(base, context.temp_allocator)
	buf: [32]byte
	hash := thumbnail_hash(uri, &buf)
	for size in ([4]string{"large", "normal", "x-large", "xx-large"}) {
		candidate, err := strings.concatenate(
			{base, "/thumbnails/", size, "/", hash, ".png"},
			allocator,
		)
		if err != nil {
			return "", false
		}
		if os.exists(candidate) {
			return candidate, true
		}
		delete(candidate, allocator)
	}
	return "", false
}

// Loads and downsizes a cached thumbnail into straight RGBA.
@(require_results)
load_cached_thumbnail :: proc(
	uri: string,
	allocator := context.allocator,
) -> (
	width, height: int,
	rgba: []u8,
	ok: bool,
) {
	path, found := cached_thumbnail_path(uri, context.temp_allocator)
	if !found {
		return 0, 0, nil, false
	}
	defer delete(path, context.temp_allocator)
	file, err := os.open(path)
	if err != nil {
		return 0, 0, nil, false
	}
	defer _ = os.close(file)
	size, size_err := os.file_size(file)
	if size_err != nil || size < 0 || size > 4 * 1024 * 1024 {
		return 0, 0, nil, false
	}
	data, alloc_err := make([]byte, int(size), context.temp_allocator)
	if alloc_err != nil {
		return 0, 0, nil, false
	}
	defer delete(data, context.temp_allocator)
	_, read_err := os.read_full(file, data)
	if read_err != nil {
		return 0, 0, nil, false
	}
	return make_thumbnail(data, allocator)
}
