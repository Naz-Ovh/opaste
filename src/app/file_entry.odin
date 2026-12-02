package app

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"

// How a copied-files entry is shown.
File_Kind :: enum u8 {
	Document,
	Folder,
	Image,
	Video,
	Many,
}
// A described copied-files entry; strings live in the caller's allocator.
File_Entry :: struct {
	kind:     File_Kind,
	count:    int,
	name:     string,
	location: string,
	detail:   string,
	missing:  bool,
	uri:      string,
}

// Returns a hexadecimal digit, or -1 for an invalid digit.
@(private)
hex_digit :: proc(c: byte) -> int {
	if c >= '0' && c <= '9' {
		return int(c - '0')
	}
	if c >= 'a' && c <= 'f' {
		return int(c - 'a') + 10
	}
	if c >= 'A' && c <= 'F' {
		return int(c - 'A') + 10
	}
	return -1
}

// Validates a local file URI and returns its encoded path.
@(private, require_results)
uri_path :: proc(uri: string) -> (string, bool) {
	if !strings.has_prefix(uri, "file://") {
		return "", false
	}
	path := uri[len("file://"):]
	if strings.has_prefix(path, "localhost/") {
		path = path[len("localhost"):]
	}
	if len(path) == 0 || path[0] != '/' {
		return "", false
	}
	for i := 0; i < len(path); i += 1 {
		if path[i] == '%' {
			if i + 2 >= len(path) || hex_digit(path[i + 1]) < 0 || hex_digit(path[i + 2]) < 0 {
				return "", false
			}
			i += 2
		}
	}
	return path, true
}

// Iterates meaningful lines without allocating.
@(private, require_results)
next_file_uri :: proc(list: string, offset: ^int) -> (uri: string, found: bool) {
	for offset^ < len(list) {
		start := offset^
		for offset^ < len(list) && list[offset^] != '\n' {
			offset^ += 1
		}
		line := list[start:offset^]
		if offset^ < len(list) {
			offset^ += 1
		}
		if len(line) > 0 && line[len(line) - 1] == '\r' {
			line = line[:len(line) - 1]
		}
		if len(line) > 0 && line[0] != '#' {
			return line, true
		}
	}
	return "", false
}

// Decodes a validated URI path.
@(private, require_results)
decode_file_path :: proc(path: string, allocator := context.allocator) -> (string, bool) {
	buf, err := make([]byte, len(path), allocator)
	if err != nil {
		return "", false
	}
	n := 0
	for i := 0; i < len(path); i += 1 {
		if path[i] == '%' {
			buf[n] = byte(hex_digit(path[i + 1]) * 16 + hex_digit(path[i + 2]))
			i += 2
		} else {
			buf[n] = path[i]
		}
		n += 1
	}
	result, e := strings.clone(string(buf[:n]), allocator)
	delete(buf, allocator)
	return result, e == nil
}

// Returns every decoded local path in the list.
@(require_results)
file_paths :: proc(
	uri_list: string,
	allocator := context.allocator,
) -> (
	paths: []string,
	ok: bool,
) {
	count, offset := 0, 0
	for uri, found := next_file_uri(uri_list, &offset);
	    found;
	    uri, found = next_file_uri(uri_list, &offset) {
		_, valid := uri_path(uri)
		if !valid {
			return nil, false
		}
		count += 1
	}
	if count == 0 {
		return nil, false
	}
	err: runtime.Allocator_Error
	paths, err = make([]string, count, allocator)
	if err != nil {
		return nil, false
	}
	offset = 0
	for i in 0 ..< count {
		uri, _ := next_file_uri(uri_list, &offset)
		path, _ := uri_path(uri)
		decoded, valid := decode_file_path(path, allocator)
		if !valid {
			for item in paths[:i] {
				delete(item, allocator)
			}
			delete(paths, allocator)
			return nil, false
		}
		paths[i] = decoded
	}
	return paths, true
}

// Builds GNOME and plain-text clipboard offers for local files.
@(require_results)
file_offers_text :: proc(
	uri_list: string,
	allocator := context.allocator,
) -> (
	gnome_copied, plain: string,
	ok: bool,
) {
	paths, valid := file_paths(uri_list, context.temp_allocator)
	if !valid {
		return "", "", false
	}
	defer {
		for path in paths {
			delete(path, context.temp_allocator)
		}
		delete(paths, context.temp_allocator)
	}
	uris, err := make([]string, len(paths) + 1, context.temp_allocator)
	if err != nil {
		return "", "", false
	}
	defer delete(uris, context.temp_allocator)
	uris[0] = "copy"
	offset := 0
	for i in 0 ..< len(paths) {
		uris[i + 1], _ = next_file_uri(uri_list, &offset)
	}
	gnome_copied, err = strings.join(uris, "\n", allocator)
	if err != nil {
		return "", "", false
	}
	plain, err = strings.join(paths, "\n", allocator)
	if err != nil {
		delete(gnome_copied, allocator)
		return "", "", false
	}
	return gnome_copied, plain, true
}

// Classifies a file by its extension.
file_kind_by_name :: proc(name: string) -> File_Kind {
	ext := os.ext(name)
	for video in ([7]string{".mp4", ".webm", ".mkv", ".mov", ".avi", ".m4v", ".ogv"}) {
		if strings.equal_fold(ext, video) {
			return .Video
		}
	}
	for image in ([8]string{".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg", ".bmp", ".avif"}) {
		if strings.equal_fold(ext, image) {
			return .Image
		}
	}
	return .Document
}

// Checks whether a valid URI list contains exactly one media file.
file_is_media :: proc(uri_list: string) -> bool {
	offset := 0
	uri, found := next_file_uri(uri_list, &offset)
	if !found {
		return false
	}
	path, valid := uri_path(uri)
	if !valid {
		return false
	}
	_, more := next_file_uri(uri_list, &offset)
	if more {
		return false
	}
	kind := file_kind_by_name(path)
	return kind == .Image || kind == .Video
}

// Formats a byte count into the supplied buffer using decimal units.
format_size :: proc(bytes: i64, buf: []byte) -> string {
	size := f64(bytes)
	units := [4]string{"B", "KB", "MB", "GB"}
	unit := 0
	for size >= 1000 && unit < 3 {
		size /= 1000
		unit += 1
	}
	tmp: [64]byte
	formatted: string
	if unit > 0 && size < 100 {
		formatted = fmt.bprintf(tmp[:], "%.1f %s", size, units[unit])
	} else {
		formatted = fmt.bprintf(tmp[:], "%.0f %s", size, units[unit])
	}
	if len(formatted) > len(buf) {
		return ""
	}
	copy(buf, transmute([]byte)formatted)
	return string(buf[:len(formatted)])
}

// Describes a list of copied local files.
@(require_results)
describe_files :: proc(
	uri_list, home: string,
	allocator := context.allocator,
) -> (
	entry: File_Entry,
	ok: bool,
) {
	paths, valid := file_paths(uri_list, context.temp_allocator)
	if !valid {
		return {}, false
	}
	defer {
		for path in paths {
			delete(path, context.temp_allocator)
		}
		delete(paths, context.temp_allocator)
	}
	offset := 0
	uri, _ := next_file_uri(uri_list, &offset)
	entry.count = len(paths)
	entry.missing = !os.exists(paths[0])
	if len(paths) > 1 {
		entry.kind = .Many
	} else if os.is_dir(paths[0]) {
		entry.kind = .Folder
	} else {
		entry.kind = file_kind_by_name(paths[0])
	}
	name := os.base(paths[0])
	if len(paths) > 1 {
		names: [3]string
		for i in 0 ..< min(3, len(paths)) {
			names[i] = os.base(paths[i])
		}
		joined, err := strings.join(names[:min(3, len(paths))], ", ", context.temp_allocator)
		if err != nil {
			return {}, false
		}
		defer delete(joined, context.temp_allocator)
		name = fmt.aprintf(
			"%d items: %s%s",
			len(paths),
			joined,
			", …" if len(paths) > 3 else "",
			allocator = context.temp_allocator,
		)
	}
	location := os.dir(paths[0])
	if home != "" &&
	   (location == home ||
			   (strings.has_prefix(location, home) &&
					   len(location) > len(home) &&
					   location[len(home)] == '/')) {
		loc, err := strings.concatenate({"~", location[len(home):]}, context.temp_allocator)
		if err != nil {
			return {}, false
		}
		location = loc
	}
	name_copy, name_err := strings.clone(name, allocator)
	if name_err != nil {
		return {}, false
	}
	entry.name = name_copy
	alloc_err: runtime.Allocator_Error
	entry.location, alloc_err = strings.clone(location, allocator)
	if alloc_err != nil {
		delete(entry.name, allocator)
		return {}, false
	}
	entry.uri, alloc_err = strings.clone(uri, allocator)
	if alloc_err != nil {
		delete(entry.name, allocator)
		delete(entry.location, allocator)
		return {}, false
	}
	if !entry.missing && (entry.kind == .Image || entry.kind == .Video) {
		info, err := os.stat(paths[0], context.temp_allocator)
		if err == nil {
			defer os.file_info_delete(info, context.temp_allocator)
			ext := os.ext(paths[0])
			upper := strings.to_upper(ext[1:], context.temp_allocator) or_else ""
			defer delete(upper, context.temp_allocator)
			buf: [64]byte
			size := format_size(info.size, buf[:])
			entry.detail, alloc_err = strings.concatenate({upper, " · ", size}, allocator)
			if alloc_err != nil {
				delete(entry.name, allocator)
				delete(entry.location, allocator)
				delete(entry.uri, allocator)
				return {}, false
			}
		}
	}
	return entry, true
}
