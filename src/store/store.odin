package store

import "base:runtime"
import hm "core:container/handle_map"
import "core:hash/xxhash"
import "core:io"
import vmem "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:unicode/utf8"

// Largest text payload kept in RAM; bigger payloads spill to disk.
INLINE_MAX :: 8 * 1024
// Default most entries kept before eviction.
DEFAULT_MAX_ITEMS :: 500
// Longest preview kept per entry, in bytes.
PREVIEW_MAX :: 256
// Largest payload accepted for disk spill.
BLOB_MAX :: 64 * 1024 * 1024
// Compaction never runs while fewer than this many arena bytes are dead.
COMPACT_MIN_DEAD :: 64 * 1024

// Generational reference to one history entry.
Clip_Handle :: distinct hm.Handle32

// Content type of an entry.
Clip_Kind :: enum u8 {
	Text,  // Plain text.
	Image, // An image.
	Files, // A text/uri-list of copied files or folders.
}

// Hot per-entry data scanned by search; stored in `Store.meta` at index `handle.idx`.
Clip_Meta :: struct {
	hash:      u64,
	identity:  u64,
	timestamp: i64,
	size:      u64,
	kind:      Clip_Kind,
	pinned:    bool,
	spilled:   bool,
	preview:   string,
}

// Cold per-entry data owned by the handle map.
Clip_Slot :: struct {
	handle: Clip_Handle,
	text:   string,
}

// Domain failures of the store package.
Store_Error :: enum u8 {
	None,
	Empty_Payload,
	Payload_Too_Large,
	Not_Found,
	Corrupt_Index,
	Unsupported_Version,
}

// Every failure a store procedure can return.
Error :: union #shared_nil {
	Store_Error,
	os.Error,
	io.Error,
	runtime.Allocator_Error,
}

// Clipboard history: handle map slots, slot-aligned #soa metadata, recency order, and a text arena.
Store :: struct {
	allocator:  runtime.Allocator,
	blob_dir:   string,
	slots:      hm.Dynamic_Handle_Map(Clip_Slot, Clip_Handle),
	meta:       #soa[dynamic]Clip_Meta,
	order:      [dynamic]Clip_Handle,
	arena:      vmem.Arena,
	live_bytes: int,
	dead_bytes: int,
	max_items:  int, // Most entries kept; 0 means DEFAULT_MAX_ITEMS.
}

// Prepares an empty store whose spilled blobs live in `blob_dir` (created if missing).
@(require_results)
init :: proc(s: ^Store, blob_dir: string, allocator := context.allocator) -> (err: Error) {
	s^ = {}
	s.allocator = allocator
	defer if err != nil {
		destroy(s)
	}
	if mkdir_err := os.make_directory_all(blob_dir); mkdir_err != nil && mkdir_err != .Exist {
		return mkdir_err
	}
	s.blob_dir = strings.clone(blob_dir, allocator) or_return
	hm.dynamic_init(&s.slots, allocator)
	s.meta = make_soa(#soa[dynamic]Clip_Meta, allocator) or_return
	s.order = make([dynamic]Clip_Handle, 0, 64, allocator) or_return
	return nil
}

// Frees all memory; blob files stay on disk. Safe on a zero Store.
destroy :: proc(s: ^Store) {
	hm.dynamic_destroy(&s.slots)
	delete_soa(s.meta)
	delete(s.order)
	vmem.arena_destroy(&s.arena)
	delete(s.blob_dir, s.allocator)
	s^ = {}
}

// Returns the configured history limit or its default.
item_limit :: proc(s: ^Store) -> int {
	return s.max_items if s.max_items > 0 else DEFAULT_MAX_ITEMS
}

// Sets the history limit and evicts excess unpinned entries.
@(require_results)
set_max_items :: proc(s: ^Store, n: int) -> Error {
	s.max_items = max(n, 1)
	evict_over_cap(s) or_return
	return compact_if_wasteful(s)
}

// Copies text into the store or promotes an identical entry.
@(require_results)
push_text :: proc(s: ^Store, text: string, timestamp: i64) -> (h: Clip_Handle, err: Error) {
	return push_inline(s, .Text, text, timestamp)
}

// Copies a URI list into the store or promotes an identical entry.
@(require_results)
push_files :: proc(s: ^Store, uri_list: string, timestamp: i64) -> (h: Clip_Handle, err: Error) {
	return push_inline(s, .Files, uri_list, timestamp)
}

// Stores an inline payload or promotes an identical entry.
@(private, require_results)
push_inline :: proc(s: ^Store, kind: Clip_Kind, text: string, timestamp: i64) -> (h: Clip_Handle, err: Error) {
	if len(text) == 0 {
		return {}, .Empty_Payload
	}
	if len(text) > INLINE_MAX {
		return {}, .Payload_Too_Large
	}
	hash := xxhash.XXH3_64(transmute([]u8)text)
	identity := payload_identity(kind, transmute([]u8)text, hash)
	if existing, found := find_by_identity(s, kind, identity, hash); found {
		touch(s, existing, timestamp)
		return existing, nil
	}
	stored := strings.clone(text, vmem.arena_allocator(&s.arena)) or_return
	meta := Clip_Meta {
		hash      = hash,
		identity  = identity,
		timestamp = timestamp,
		size      = u64(len(stored)),
		kind      = kind,
		preview   = preview_of(stored),
	}
	return add_entry(s, meta, stored)
}

// Removes `h` and its blob file; `found` is false for a stale handle.
@(require_results)
remove :: proc(s: ^Store, h: Clip_Handle) -> (found: bool, err: Error) {
	slot, ok := hm.get(&s.slots, h)
	if !ok {
		return false, nil
	}
	meta := s.meta[h.idx]
	if meta.spilled {
		remove_blob(s, meta.hash) or_return
	}
	owned := owned_bytes(meta, slot.text)
	s.live_bytes -= owned
	s.dead_bytes += owned
	for oh, i in s.order {
		if oh == h {
			ordered_remove(&s.order, i)
			break
		}
	}
	s.meta[h.idx] = {}
	_ = hm.remove(&s.slots, h) or_return
	compact_if_wasteful(s) or_return
	return true, nil
}

// Number of live entries.
count :: proc(s: ^Store) -> int {
	return len(s.order)
}

// Live handles, most recent first; the slice is valid until the next mutation.
ordered :: proc(s: ^Store) -> []Clip_Handle {
	return s.order[:]
}

// Reports whether `h` still names a live entry.
is_valid :: proc(s: ^Store, h: Clip_Handle) -> bool {
	return hm.is_valid(&s.slots, h)
}

// Returns the metadata and inline text of `h`; `text` is empty for spilled entries.
@(require_results)
get :: proc(s: ^Store, h: Clip_Handle) -> (meta: Clip_Meta, text: string, ok: bool) {
	slot := hm.get(&s.slots, h) or_return
	return s.meta[h.idx], slot.text, true
}

// Flips the pinned flag of `h` and returns the new value.
@(require_results)
toggle_pin :: proc(s: ^Store, h: Clip_Handle) -> (pinned: bool, ok: bool) {
	if !hm.is_valid(&s.slots, h) {
		return false, false
	}
	s.meta[h.idx].pinned = !s.meta[h.idx].pinned
	return s.meta[h.idx].pinned, true
}

// Removes every unpinned entry and its blob file.
@(require_results)
clear_unpinned :: proc(s: ^Store) -> Error {
	for i := len(s.order) - 1; i >= 0; i -= 1 {
		h := s.order[i]
		if !s.meta[h.idx].pinned {
			_ = remove(s, h) or_return
		}
	}
	return nil
}

// Moves a live entry to the front and refreshes its timestamp.
@(require_results)
promote :: proc(s: ^Store, h: Clip_Handle, timestamp: i64) -> bool {
	if !hm.is_valid(&s.slots, h) {
		return false
	}
	touch(s, h, timestamp)
	return true
}

// Arena bytes held by one entry; an inline preview is a view into its text.
@(private)
owned_bytes :: proc(meta: Clip_Meta, text: string) -> int {
	return len(text) + (len(meta.preview) if meta.spilled else 0)
}

// Returns the live entry whose payload hash equals `hash`.
@(private)
find_by_hash :: proc(s: ^Store, hash: u64) -> (h: Clip_Handle, found: bool) {
	for oh in s.order {
		if s.meta[oh.idx].hash == hash {
			return oh, true
		}
	}
	return {}, false
}

// Moves `h` to the front of the recency order and refreshes its timestamp.
@(private)
touch :: proc(s: ^Store, h: Clip_Handle, timestamp: i64) {
	for oh, i in s.order {
		if oh == h {
			copy(s.order[1:i + 1], s.order[:i])
			s.order[0] = h
			break
		}
	}
	s.meta[h.idx].timestamp = timestamp
}

// Inserts a new entry at the front, then enforces the cap and compacts the arena.
@(private)
@(require_results)
add_entry :: proc(s: ^Store, meta: Clip_Meta, text: string) -> (h: Clip_Handle, err: Error) {
	h = hm.add(&s.slots, Clip_Slot{text = text}) or_return
	if int(h.idx) >= len(s.meta) {
		if resize_err := resize_soa(&s.meta, int(h.idx) + 1); resize_err != nil {
			_, _ = hm.remove(&s.slots, h)
			return {}, resize_err
		}
	}
	if _, inject_err := inject_at(&s.order, 0, h); inject_err != nil {
		_, _ = hm.remove(&s.slots, h)
		return {}, inject_err
	}
	s.meta[h.idx] = meta
	s.live_bytes += owned_bytes(meta, text)
	evict_over_cap(s) or_return
	compact_if_wasteful(s) or_return
	return h, nil
}

// Removes the oldest unpinned entries, never the newest, until the cap holds.
@(private)
@(require_results)
evict_over_cap :: proc(s: ^Store) -> Error {
	for len(s.order) > item_limit(s) {
		victim: Clip_Handle
		found := false
		for i := len(s.order) - 1; i >= 1; i -= 1 {
			if !s.meta[s.order[i].idx].pinned {
				victim, found = s.order[i], true
				break
			}
		}
		if !found {
			return nil
		}
		_ = remove(s, victim) or_return
	}
	return nil
}

// Copies live arena bytes into a fresh arena when dead bytes outweigh live ones.
@(private)
@(require_results)
compact_if_wasteful :: proc(s: ^Store) -> (err: Error) {
	if s.dead_bytes < COMPACT_MIN_DEAD || s.dead_bytes <= s.live_bytes {
		return nil
	}
	fresh_arena: vmem.Arena
	defer if err != nil {
		vmem.arena_destroy(&fresh_arena)
	}
	fresh := make([]string, len(s.order), s.allocator) or_return
	defer delete(fresh, s.allocator)
	for h, i in s.order {
		slot := hm.get(&s.slots, h)
		owned := slot.text if !s.meta[h.idx].spilled else s.meta[h.idx].preview
		fresh[i] = strings.clone(owned, vmem.arena_allocator(&fresh_arena)) or_return
	}
	for h, i in s.order {
		slot := hm.get(&s.slots, h)
		meta := &s.meta[h.idx]
		if meta.spilled {
			meta.preview = fresh[i]
		} else {
			slot.text = fresh[i]
			meta.preview = fresh[i][:len(meta.preview)]
		}
	}
	vmem.arena_destroy(&s.arena)
	s.arena = fresh_arena
	s.dead_bytes = 0
	return nil
}

// Returns the first PREVIEW_MAX bytes of `text`, cut back to a UTF-8 rune start.
@(private)
preview_of :: proc(text: string) -> string {
	if len(text) <= PREVIEW_MAX {
		return text
	}
	end := PREVIEW_MAX
	for end > 0 && !utf8.rune_start(text[end]) {
		end -= 1
	}
	return text[:end]
}
