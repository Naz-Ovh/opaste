# Odin Complex Scenarios — 20 Gold-Standard Patterns

**Mandate:** When solving hard systems, memory, Wayland/Linux I/O, FFI, concurrency, or error-handling problems, follow these 20 standards instead of improvising C/Go/Rust idioms.
All signatures are verified against local **Odin `dev-2026-12`** (`/usr/local/Odin/core/`) and proven production repos (`odin-lang/Odin` `core/`, `DanielGavin/ols`, Karl Zylinski's patterns, `laytan/odin-http`).

---

## Memory, Lifetimes & Allocation

### 1. Scoped Virtual Arena & Physical RSS Trim (`core:mem/virtual`)
**Use when:** Popup UI opens/closes and must release physical RAM back to the OS to stay within 1–2 MB idle RSS.
```odin
import vmem "core:mem/virtual"

render_popup_frame :: proc(ui_arena: ^vmem.Arena) {
	scratch := vmem.arena_temp_begin(ui_arena)
	defer vmem.arena_temp_end(scratch)

	alloc := vmem.arena_allocator(ui_arena)
	labels := make([]string, 32, alloc)
	_ = labels
}

on_popup_hide :: proc(ui_arena: ^vmem.Arena) {
	vmem.arena_free_all(ui_arena)
	_ = vmem.arena_trim(ui_arena, 0) // Decommit pages back to OS.
}
```

### 2. Self-Bootstrapping Arena Subsystem (`core:mem/virtual`)
**Use when:** A transient subsystem (like the popup UI) owns its own arena so creation and destruction take a single call with zero outer heap wrapper.
```odin
import vmem "core:mem/virtual"

Popup_UI :: struct {
	arena:  vmem.Arena,
	width:  i32,
	height: i32,
}

@(require_results)
popup_create :: proc() -> (ui: ^Popup_UI, err: vmem.Allocator_Error) {
	ui = vmem.arena_growing_bootstrap_new_by_name(Popup_UI, "arena") or_return
	return ui, nil
}

popup_destroy :: proc(ui: ^Popup_UI) {
	if ui == nil {
		return
	}
	arena := ui.arena // Copy before destroying backing memory.
	vmem.arena_destroy(&arena)
}
```

### 3. Hard-Budget O(1) Heap with TLSF (`core:mem/tlsf`)
**Use when:** You need general alloc/free inside a strict, fixed memory ceiling with zero OS syscalls and deterministic O(1) time.
```odin
import "core:mem/tlsf"

slab: [512 * 1024]byte
pool: tlsf.Allocator
if err := tlsf.init_from_buffer(&pool, slab[:]); err != nil {
	return
}
defer tlsf.destroy(&pool)

alloc := tlsf.allocator(&pool)
buf := make([]u8, 4096, alloc)
defer delete(buf, alloc)
```

### 4. Custom `runtime.Allocator` Proc (`base:runtime`)
**Use when:** Wrapping a specialized backing buffer, counting bytes, or enforcing a hard allocation cap across third-party/core calls (`core:mem` idiom).
```odin
import "base:runtime"

Capped_Allocator :: struct {
	backing: runtime.Allocator,
	used:    int,
	limit:   int,
}

capped_allocator_proc :: proc(
	allocator_data: rawptr,
	mode: runtime.Allocator_Mode,
	size, alignment: int,
	old_memory: rawptr,
	old_size: int,
	loc := #caller_location,
) -> ([]byte, runtime.Allocator_Error) {
	c := (^Capped_Allocator)(allocator_data)
	switch mode {
	case .Alloc, .Alloc_Non_Zeroed:
		if c.used + size > c.limit {
			return nil, .Out_Of_Memory
		}
		data, err := c.backing.procedure(c.backing.data, mode, size, alignment, old_memory, old_size, loc)
		if err == nil {
			c.used += len(data)
		}
		return data, err
	case .Free:
		c.used = max(0, c.used - old_size)
		return c.backing.procedure(c.backing.data, mode, size, alignment, old_memory, old_size, loc)
	case .Resize, .Resize_Non_Zeroed:
		delta := size - old_size
		if delta > 0 && c.used + delta > c.limit {
			return nil, .Out_Of_Memory
		}
		data, err := c.backing.procedure(c.backing.data, mode, size, alignment, old_memory, old_size, loc)
		if err == nil {
			c.used = max(0, c.used + delta)
		}
		return data, err
	case .Free_All:
		c.used = 0
		return c.backing.procedure(c.backing.data, mode, size, alignment, old_memory, old_size, loc)
	case .Query_Features, .Query_Info:
		return c.backing.procedure(c.backing.data, mode, size, alignment, old_memory, old_size, loc)
	}
	return nil, .Mode_Not_Implemented
}
```

### 5. Zero-Leak Verification in Debug & Unit Tests (`core:mem` + `core:testing`)
**Use when:** Every test and debug run must guarantee zero leaks and zero bad frees.
```odin
import "core:mem"
import "core:testing"

@(test)
test_store_no_leaks :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	context.allocator = mem.tracking_allocator(&track)

	buf := make([]byte, 128)
	delete(buf)

	testing.expect_value(t, len(track.allocation_map), 0)
	testing.expect_value(t, len(track.bad_free_array), 0)
}
```

---

## Data-Oriented Containers & Generational Safety

### 6. Generational Handles Over Raw Pointers (`core:container/handle_map`)
**Use when:** Async callbacks, UI rows, or clipboard selections reference mutable items whose backing storage can grow or recycle (Karl Zylinski / `core:container/handle_map` standard).
```odin
import hm "core:container/handle_map"

Clip_Handle :: distinct hm.Handle32

Clip_Entry :: struct {
	handle: Clip_Handle,
	hash:   u64,
	size:   u32,
}

use_handle_map :: proc(allocator := context.allocator) {
	entries: hm.Dynamic_Handle_Map(Clip_Entry, Clip_Handle)
	hm.dynamic_init(&entries, allocator)
	defer hm.dynamic_destroy(&entries)

	h, err := hm.add(&entries, Clip_Entry{hash = 42, size = 16})
	if err != nil {
		return
	}
	if entry, ok := hm.get(&entries, h); ok {
		entry.size = 32
	}
	it := hm.iterator_make(&entries)
	for entry, eh in hm.iterate(&it) {
		_ = entry
		_ = eh
	}
}
```

### 7. Pointer-Stable Exponential Array (`core:container/xar`)
**Use when:** Growing a collection where existing element pointers must never invalidate on append, without over-reserving giant address space.
```odin
import "core:container/xar"

items: xar.Array(Clip_Entry, 4) // First chunk holds 16 items; chunks double.
xar.array_init(&items, context.allocator)
defer xar.array_destroy(&items)

ptr, err := xar.array_push_back_elem_and_get_ptr(&items, Clip_Entry{size = 64})
if err == nil {
	ptr.hash = 99 // Pointer stays valid across future pushes.
}
```

### 8. Zero-Heap Bounded Containers (`core:container/small_array` & `core:container/queue`)
**Use when:** Storing bounded lists (MIME types, shortcut modifiers, recent ring buffer) entirely on the stack or inside a struct with zero heap allocation.
```odin
import sa "core:container/small_array"
import "core:container/queue"

Mime_List :: sa.Small_Array(16, string)

collect_mimes :: proc() -> Mime_List {
	list: Mime_List
	sa.push_back(&list, "text/plain;charset=utf-8")
	sa.push_back(&list, "image/png")
	return list
}

ring_example :: proc() {
	backing: [64]u32
	q: queue.Queue(u32)
	queue.init_from_slice(&q, backing[:])
	_, _ = queue.push_back(&q, 10)
	if v, ok := queue.pop_front_safe(&q); ok {
		_ = v
	}
}
```

### 9. Bounded Payload Cache with Eviction Hook (`core:container/lru`)
**Use when:** Caching decoded thumbnails or text previews with automatic eviction when exceeding memory budget.
```odin
import "core:container/lru"

Blob :: struct {
	bytes: []byte,
}

evict_blob :: proc(key: u64, val: Blob, user_data: rawptr) {
	_ = key
	alloc := (^runtime.Allocator)(user_data)^
	delete(val.bytes, alloc)
}

init_blob_cache :: proc(cache: ^lru.Cache(u64, Blob), alloc_ptr: ^runtime.Allocator) {
	lru.init(cache, capacity = 32, entries_allocator = alloc_ptr^, node_allocator = alloc_ptr^)
	cache.on_remove = evict_blob
	cache.on_remove_user_data = alloc_ptr
}
```

### 10. `#soa` Layout & O(1) Content Deduplication (`core:hash/xxhash`)
**Use when:** Scanning hundreds of clipboard entries during instant fuzzy filter and deduplicating newly copied blobs at wire speed.
```odin
import "core:hash/xxhash"

Clip_Meta :: struct {
	hash:      u64,
	timestamp: i64,
	preview:   string,
	pinned:    bool,
}

find_duplicate :: proc(metas: #soa[]Clip_Meta, payload: []u8) -> (idx: int, found: bool) {
	target := xxhash.XXH3_64(payload)
	for i in 0 ..< len(metas) {
		if metas[i].hash == target {
			return i, true
		}
	}
	return -1, false
}
```

---

## Zero-Idle-CPU Linux/Wayland I/O & FFI

### 11. Zero-Idle-CPU `epoll` Multiplexing (`core:sys/linux`)
**Use when:** Blocking the Linux daemon on Wayland display fd + wakeup `eventfd` / IPC fd with 0% CPU usage and clean `EINTR` handling.
```odin
import "core:sys/linux"

wait_for_events :: proc(wl_fd, wake_fd: linux.Fd) -> linux.Errno {
	epfd, err := linux.epoll_create1({.FDCLOEXEC})
	if err != .NONE {
		return err
	}
	defer _ = linux.close(epfd)

	ev := linux.EPoll_Event{events = {.IN}, data = {fd = wl_fd}}
	if ctl_err := linux.epoll_ctl(epfd, .ADD, wl_fd, &ev); ctl_err != .NONE {
		return ctl_err
	}
	ev = linux.EPoll_Event{events = {.IN}, data = {fd = wake_fd}}
	if ctl_err := linux.epoll_ctl(epfd, .ADD, wake_fd, &ev); ctl_err != .NONE {
		return ctl_err
	}

	ready: [8]linux.EPoll_Event
	for {
		n, wait_err := linux.epoll_wait(epfd, raw_data(ready[:]), i32(len(ready)), -1)
		if wait_err == .EINTR {
			continue
		}
		if wait_err != .NONE {
			return wait_err
		}
		for i in 0 ..< n {
			_ = ready[i].data.fd // Dispatch Wayland or IPC wakeup.
		}
	}
}
```

### 12. Zero-Copy Wayland SHM Buffer (`core:sys/linux`)
**Use when:** Creating anonymous shared-memory pixel buffers for `wl_shm_pool` without touching `/tmp` disk.
```odin
import "core:sys/linux"

Shm_Buffer :: struct {
	fd:     linux.Fd,
	pixels: []u8,
}

@(require_results)
shm_buffer_create :: proc(size: int) -> (buf: Shm_Buffer, err: linux.Errno) {
	fd := linux.memfd_create("clip-ui", {.CLOEXEC}) or_return
	defer if err != .NONE {
		_ = linux.close(fd)
	}
	linux.ftruncate(fd, i64(size)) or_return
	ptr := linux.mmap(0, uint(size), {.READ, .WRITE}, {.SHARED}, fd, 0) or_return
	return Shm_Buffer{fd = fd, pixels = ([^]u8)(ptr)[:size]}, .NONE
}

shm_buffer_destroy :: proc(buf: ^Shm_Buffer) {
	if len(buf.pixels) > 0 {
		_ = linux.munmap(raw_data(buf.pixels), uint(len(buf.pixels)))
	}
	if buf.fd >= 0 {
		_ = linux.close(buf.fd)
	}
	buf^ = {}
}
```

### 13. Cross-Platform Non-Blocking Reactor (`core:nbio` / `laytan/odin-http`)
**Use when:** Driving async socket/file I/O cleanly across Linux (`io_uring`), Windows (`IOCP`), and macOS (`kqueue`) with zero busy loops.
```odin
import "core:nbio"

run_async_loop :: proc(stop: ^bool) -> nbio.General_Error {
	nbio.acquire_thread_event_loop() or_return
	defer nbio.release_thread_event_loop()

	for !stop^ {
		nbio.tick() or_return
		free_all(context.temp_allocator)
	}
	return nil
}
```

### 14. Strict C Callback Boundary (`proc "c"` & `proc "contextless"`)
**Use when:** Implementing Wayland listener callbacks (`libwayland-client`) cleanly without corrupting Odin's `context` or leaking `cstring` pointers.
```odin
import "base:runtime"

Wayland_State :: struct {
	ctx: runtime.Context,
}

// Pure callback: no Odin context needed.
on_ping_pure :: proc "contextless" (data: rawptr, serial: u32) {
	_ = data
	_ = serial
}

// Allocating/logging callback: restore stored Odin context explicitly.
on_offer_mime :: proc "c" (data: rawptr, mime_cstr: cstring) {
	state := (^Wayland_State)(data)
	context = state.ctx
	mime := string(mime_cstr) // Convert immediately at FFI boundary.
	_ = mime
}
```

### 15. Runtime Dynamic Library Binding (`core:dynlib`)
**Use when:** Loading optional system libraries (e.g., `libwayland-client.so.0` or `libxkbcommon.so.0`) cleanly at startup via reflection-driven symbol tables (`core:dynlib` idiom).
```odin
import "core:dynlib"

Wayland_API :: struct {
	__handle:           dynlib.Library,
	display_connect:    proc "c" (name: cstring) -> rawptr,
	display_disconnect: proc "c" (display: rawptr),
}

@(require_results)
load_wayland_api :: proc(api: ^Wayland_API) -> bool {
	count, ok := dynlib.initialize_symbols(api, "libwayland-client.so.0", "wl_")
	return ok && count > 0
}
```

---

## Errors, Persistence, Streams, Concurrency & Architecture

### 16. Unified Union Error & Rollback `defer` (`or_return` / `#shared_nil`)
**Use when:** A complex procedure spans OS I/O, allocation, and domain validation and must roll back partial state on any failure.
```odin
import "base:runtime"
import "core:os"

Store_Error :: enum {
	None,
	Corrupt_Header,
	Payload_Too_Large,
}

Error :: union #shared_nil {
	Store_Error,
	os.Error,
	runtime.Allocator_Error,
}

@(require_results)
load_index :: proc(path: string, allocator := context.allocator) -> (buf: []byte, err: Error) {
	raw := os.read_entire_file(path, allocator) or_return
	defer if err != nil {
		delete(raw, allocator)
	}
	if len(raw) < 4 {
		return nil, Store_Error.Corrupt_Header
	}
	return raw, nil
}
```

### 17. Crash-Safe Atomic Persistence (`core:os` 2026 API)
**Use when:** Persisting clipboard metadata to disk so power loss or crashes never corrupt the history file.
```odin
import "core:os"

@(require_results)
save_atomic :: proc(dir, final_path: string, payload: []byte) -> (err: os.Error) {
	tmp := os.create_temp_file(dir, ".clip-tmp-*") or_return
	tmp_path := os.name(tmp)
	closed := false
	defer {
		if !closed {
			_ = os.close(tmp)
		}
		if err != nil {
			_ = os.remove(tmp_path)
		}
	}

	_, err = os.write(tmp, payload)
	if err != nil {
		return err
	}
	os.close(tmp) or_return
	closed = true
	return os.rename(tmp_path, final_path)
}
```

### 18. Zero-Allocation Custom `io.Stream` (`core:io`)
**Use when:** Piping large clipboard payloads (e.g., images) between Wayland pipes, hashing, compression, and disk using a fixed stack buffer without loading the whole blob into RAM.
```odin
import "core:io"

copy_bounded :: proc(dst: io.Writer, src: io.Reader, max_bytes: i64) -> (total: i64, err: io.Error) {
	buf: [16 * 1024]byte
	for total < max_bytes {
		want := min(i64(len(buf)), max_bytes - total)
		n, rerr := io.read(src, buf[:want])
		if n > 0 {
			_, werr := io.write_full(dst, buf[:n])
			if werr != nil {
				return total, werr
			}
			total += i64(n)
		}
		if rerr == .EOF {
			return total, nil
		}
		if rerr != nil {
			return total, rerr
		}
	}
	return total, nil
}
```

### 19. Scoped Guards (`@(deferred_in)`) & `-vet-atomic-access` Clean Concurrency (`core:sync`)
**Use when:** Protecting shared state or signaling shutdown across threads while passing `-vet-atomic-access` strictly (`core:sync` idiom).
```odin
import "core:sync"

Shared_State :: struct {
	mu:      sync.Mutex,
	running: bool, // Accessed exclusively via sync.atomic_* everywhere.
	count:   int,
}

increment_safe :: proc(s: ^Shared_State) {
	if sync.mutex_guard(&s.mu) { // Automatically calls sync.mutex_unlock(&s.mu) on scope exit.
		s.count += 1
	}
}

request_stop :: proc "contextless" (s: ^Shared_State) {
	sync.atomic_store_explicit(&s.running, false, .Release)
}

is_running :: proc "contextless" (s: ^Shared_State) -> bool {
	return sync.atomic_load_explicit(&s.running, .Acquire)
}
```

### 20. Cross-Platform Split, `proc{}` Overloads & `core:simd` Hot Loops
**Use when:** Separating Wayland-only Linux code from future OSes cleanly, exposing ergonomic type-safe overloads, and accelerating ASCII/byte scans (`DanielGavin/ols` & `core:` idiom).
```odin
// platform.odin (OS-agnostic interface)
package platform

Clipboard_Event :: union {
	Text_Copied,
	Hotkey_Triggered,
	Quit_Requested,
}

Text_Copied :: struct {
	mime: string,
	data: []byte,
}
Hotkey_Triggered :: struct {}
Quit_Requested :: struct {}

// Implemented per-OS in platform_linux.odin (Wayland-only), platform_windows.odin, platform_darwin.odin:
// backend_init :: proc(allocator := context.allocator) -> (Backend, Error)
// backend_wait :: proc(b: ^Backend) -> (Clipboard_Event, Error)
```
```odin
// Polymorphic overload group + SIMD byte search
import "core:simd"

has_newline_16 :: proc "contextless" (chunk: [16]u8) -> bool {
	v := simd.from_array(chunk)
	eq := simd.lanes_eq(v, simd.u8x16('\n'))
	return simd.reduce_or(eq) != 0
}
```
