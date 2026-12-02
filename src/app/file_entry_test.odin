#+private
package app

import "../platform"
import "../store"
import "core:bytes"
import "core:os"
import "core:strings"
import "core:testing"

// Releases strings belonging to a file entry.
free_file_entry :: proc(entry: File_Entry) {
	delete(entry.name)
	delete(entry.location)
	delete(entry.detail)
	delete(entry.uri)
}

// Checks file URI parsing and presentation.
@(test)
test_file_descriptions :: proc(t: ^testing.T) {
	entry, ok := describe_files("file:///home/u/report.pdf", "/home/u")
	if testing.expect(t, ok) {
		defer free_file_entry(entry)
		testing.expect(
			t,
			entry.kind == .Document && entry.name == "report.pdf" && entry.location == "~",
		)
	}
	encoded, encoded_ok := describe_files(
		"# comment\r\nfile://localhost/home/u/caf%C3%A9%20file.png\r\n",
		"/home/u",
	)
	if testing.expect(t, encoded_ok) {
		defer free_file_entry(encoded)
		testing.expect(
			t,
			encoded.name == "café file.png" &&
			encoded.uri == "file://localhost/home/u/caf%C3%A9%20file.png",
		)
	}
	many, many_ok := describe_files("file:///a\r\nfile:///b\nfile:///c\nfile:///d", "/home/u")
	if testing.expect(t, many_ok) {
		defer free_file_entry(many)
		testing.expect(
			t,
			many.kind == .Many &&
			many.count == 4 &&
			many.name == "4 items: a, b, c, …" &&
			many.location == "/",
		)
	}
	for bad in ([3]string{"", "https://example.com/x", "file:///bad%zz"}) {
		_, valid := describe_files(bad, "")
		testing.expect(t, !valid)
	}
	list := "# hello\r\nfile:///a%20b\r\nfile://localhost/c\n"
	paths, paths_ok := file_paths(list)
	if testing.expect(t, paths_ok) {
		defer {
			for path in paths {
				delete(path)
			}
			delete(paths)
		}
		testing.expect(t, len(paths) == 2 && paths[0] == "/a b" && paths[1] == "/c")
	}
	gnome, plain, offers_ok := file_offers_text(list)
	if testing.expect(t, offers_ok) {
		defer delete(gnome)
		defer delete(plain)
		testing.expect(
			t,
			gnome == "copy\nfile:///a%20b\nfile://localhost/c" && plain == "/a b\n/c",
		)
	}
	testing.expect(t, file_is_media("file:///foo.MP4"))
	for bad in ([3]string{"file:///a.mp4\nfile:///b", "file:///a.pdf", "file:///bad%zz.mp4"}) {
		testing.expect(t, !file_is_media(bad))
	}
}

// Checks metadata for real files and directories.
@(test)
test_file_metadata :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "file-entry-", context.allocator)
	if !testing.expect(t, err == nil) {
		return
	}
	defer delete(dir)
	defer _ = os.remove_all(dir)
	dir_uri := strings.concatenate({"file://", dir}, context.allocator) or_else ""
	defer delete(dir_uri)
	folder, ok := describe_files(dir_uri, "")
	if testing.expect(t, ok) {
		defer free_file_entry(folder)
		testing.expect(t, folder.kind == .Folder && !folder.missing)
	}
	path := strings.concatenate({dir, "/clip.mp4"}, context.allocator) or_else ""
	defer delete(path)
	data: [1500]byte
	testing.expect(t, os.write_entire_file(path, data[:]) == nil)
	uri := strings.concatenate({"file://", path}, context.allocator) or_else ""
	defer delete(uri)
	video, video_ok := describe_files(uri, dir)
	if testing.expect(t, video_ok) {
		defer free_file_entry(video)
		testing.expect(t, video.kind == .Video && video.detail == "MP4 · 1.5 KB")
	}
	testing.expect(t, os.remove(path) == nil)
	missing, missing_ok := describe_files(uri, dir)
	if testing.expect(t, missing_ok) {
		defer free_file_entry(missing)
		testing.expect(t, missing.missing)
	}
}

// Checks that URI clipboard events are stored as file entries.
@(test)
test_file_clipboard_routing :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "file-capture-", context.allocator)
	if !testing.expect(t, err == nil) {
		return
	}
	defer delete(dir)
	defer _ = os.remove_all(dir)
	a: App
	if !testing.expect(t, store.init(&a.store, dir) == nil) {
		return
	}
	defer store.destroy(&a.store)
	a.history = true
	a.index_path, err = os.join_path({dir, "index.bin"}, context.allocator)
	if !testing.expect(t, err == nil) {
		return
	}
	defer delete(a.index_path)
	testing.expect(
		t,
		handle_clipboard(
			&a,
			platform.Text_Copied{mime = "text/uri-list", text = "file:///tmp/a"},
			1,
		) ==
		nil,
	)
	reader: bytes.Reader
	pushed, push_ok := push_event(
		{mime = "text/uri-list", data = transmute([]byte)string("file:///tmp/b")},
		&reader,
	)
	testing.expect(t, push_ok && handle_clipboard(&a, pushed, 2) == nil)
	meta, _, found := store.get(&a.store, store.ordered(&a.store)[0])
	testing.expect(t, found && meta.kind == .Files)
}

// Checks decimal size formatting and insufficient buffers.
@(test)
test_format_size :: proc(t: ^testing.T) {
	cases := [?]struct {
		bytes:    i64,
		expected: string,
	} {
		{900, "900 B"},
		{1500, "1.5 KB"},
		{18_400_000, "18.4 MB"},
		{212_000_000, "212 MB"},
		{3_000_000_000, "3.0 GB"},
	}
	for item in cases {
		buf: [64]byte
		testing.expect_value(t, format_size(item.bytes, buf[:]), item.expected)
		testing.expect_value(t, format_size(item.bytes, buf[:1]), "")
	}
}
