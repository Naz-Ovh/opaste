package store

import "core:hash/xxhash"
import "core:image/png"
import "core:mem"
import vmem "core:mem/virtual"
import "core:os"

// Finds the same content while preserving the blob key of the first capture.
@(private)
find_by_identity :: proc(s: ^Store, kind: Clip_Kind, identity, hash: u64) -> (Clip_Handle, bool) {
	for h in s.order {
		meta := s.meta[h.idx]
		if meta.hash == hash || (meta.kind == kind && meta.identity == identity) {
			return h, true
		}
	}
	return {}, false
}

// Hashes a spilled payload in scratch memory that is released after comparison.
@(private)
file_identity :: proc(kind: Clip_Kind, path: string, hash: u64) -> u64 {
	if kind == .Files {
		return hash
	}
	arena: vmem.Arena
	defer vmem.arena_destroy(&arena)
	if vmem.arena_init_growing(&arena) != nil {
		return hash
	}
	data, err := os.read_entire_file(path, vmem.arena_allocator(&arena))
	if err != nil {
		return hash
	}
	return payload_identity(kind, data, hash)
}

// Hashes text with consistent line endings while keeping the captured bytes for paste.
@(private)
text_identity :: proc(data: []byte, hash: u64) -> u64 {
	end := len(data)
	for end > 0 && data[end - 1] == 0 {
		end -= 1
	}
	state: xxhash.XXH3_state
	start := 0
	normalized := false
	for i in 0 ..< max(end - 1, 0) {
		if data[i] == '\r' && data[i + 1] == '\n' {
			if !normalized {
				xxhash.XXH3_init_state(&state)
				_ = xxhash.XXH3_64_reset(&state)
				normalized = true
			}
			_ = xxhash.XXH3_64_update(&state, data[start:i])
			start = i + 1
		}
	}
	if normalized {
		_ = xxhash.XXH3_64_update(&state, data[start:end])
		return xxhash.XXH3_64_digest(&state)
	}
	return xxhash.XXH3_64(data[:end]) if end != len(data) else hash
}

// Uses decoded PNG pixels and dimensions for identity, with a byte hash fallback.
@(private)
payload_identity :: proc(kind: Clip_Kind, data: []byte, hash: u64) -> u64 {
	switch kind {
	case .Text:
		return text_identity(data, hash)
	case .Image:
		arena: vmem.Arena
		defer vmem.arena_destroy(&arena)
		if vmem.arena_init_growing(&arena) != nil {
			return hash
		}
		img, err := png.load_from_bytes(data, {.alpha_add_if_missing}, vmem.arena_allocator(&arena))
		if err != nil || img == nil || len(img.pixels) == 0 {
			return hash
		}
		header := [4]u32le{u32le(img.width), u32le(img.height), u32le(img.depth), u32le(img.channels)}
		state: xxhash.XXH3_state
		xxhash.XXH3_init_state(&state)
		_ = xxhash.XXH3_64_reset(&state)
		_ = xxhash.XXH3_64_update(&state, mem.ptr_to_bytes(&header))
		_ = xxhash.XXH3_64_update(&state, img.pixels[:])
		return xxhash.XXH3_64_digest(&state)
	case .Files:
		return hash
	}
	return hash
}
