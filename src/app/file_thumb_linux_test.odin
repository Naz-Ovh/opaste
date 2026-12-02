#+private
package app

import "core:os"
import "core:strings"
import "core:testing"

// Checks the freedesktop URI hash and cache lookup.
@(test)
test_cached_file_thumbnail :: proc(t: ^testing.T) {
	uri := "file:///home/jens/photos/me.png"
	buf: [32]byte
	testing.expect(t, thumbnail_hash(uri, &buf) == "c6ee772d9e49320e97ec29a7eb5b1697")
	dir, err := os.make_directory_temp("", "file-thumb-", context.allocator)
	if !testing.expect(t, err == nil) {
		return
	}
	defer delete(dir)
	defer _ = os.remove_all(dir)
	old, had_old := os.lookup_env("XDG_CACHE_HOME", context.allocator)
	defer delete(old)
	defer {
		if had_old {
			_ = os.set_env("XDG_CACHE_HOME", old)
		} else {
			_ = os.unset_env("XDG_CACHE_HOME")
		}
	}
	testing.expect(t, os.set_env("XDG_CACHE_HOME", dir) == nil)
	folder := strings.concatenate({dir, "/thumbnails/normal"}, context.allocator) or_else ""
	defer delete(folder)
	testing.expect(t, os.make_directory_all(folder) == nil)
	path :=
		strings.concatenate(
			{folder, "/", thumbnail_hash(uri, &buf), ".png"},
			context.allocator,
		) or_else ""
	defer delete(path)
	testing.expect(t, os.write_entire_file(path, []byte{1}) == nil)
	found_path, found := cached_thumbnail_path(uri)
	if testing.expect(t, found) {
		defer delete(found_path)
		testing.expect(t, found_path == path)
	}
	_, absent := cached_thumbnail_path("file:///missing")
	testing.expect(t, !absent)
}
