package app

import "../render"
import "../store"
import "../text"
import "base:runtime"
import "core:mem"
import vmem "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:sync"
import "core:sys/linux"
import "core:thread"

POPUP_PREVIEW_LIMIT :: 16

// The render thread uses immutable preview data published by the worker.
Popup_Preview :: struct {
	file:          File_Entry,
	file_valid:    bool,
	width, height: i32,
	pixels:        []u32,
}

Popup_Preview_Key :: struct {
	hash:         u64,
	max_w, max_h: i32,
}

Popup_Preview_Cache :: struct {
	key:     Popup_Preview_Key,
	preview: Popup_Preview,
}

Popup_Preview_Request :: struct {
	key:   Popup_Preview_Key,
	kind:  Row_Kind,
	files: string,
	slot:  int,
}

Popup_Preview_Result :: struct {
	slot:    int,
	preview: Popup_Preview,
}

// The queue bound covers pending, active, and finished work together.
Popup_Worker :: struct {
	handle:      ^thread.Thread,
	fd:          linux.Fd,
	dir:         string,
	blob_dir:    string,
	mutex:       sync.Mutex,
	changed:     sync.Cond,
	finished:    [POPUP_PREVIEW_LIMIT]Popup_Preview_Result,
	pending:     [POPUP_PREVIEW_LIMIT]Popup_Preview_Request,
	ready_count: int,
	queued:      int,
	head:        int,
	outstanding: int,
	initialized: bool,
	history_ok:  bool,
	font_error:  text.Error,
	stopping:    bool,
}

// Starts preparation before the render thread completes the Wayland handshake.
@(private, require_results)
popup_worker_start :: proc(c: ^Popup_Child, dir: string) -> (err: Error) {
	w := &c.worker
	w.dir = dir
	w.blob_dir = strings.concatenate({dir, "/blobs"}, runtime.heap_allocator()) or_return
	defer if err != nil {
		delete(w.blob_dir, runtime.heap_allocator())
		w.blob_dir = ""
	}
	fd := linux.eventfd(0, {.NONBLOCK, .CLOEXEC}) or_return
	w.fd = fd
	defer if err != nil {
		_ = linux.close(fd)
	}
	ev := linux.EPoll_Event{events = {.IN}, data = {fd = fd}}
	linux.epoll_ctl(c.epoll_fd, .ADD, fd, &ev) or_return
	w.handle = thread.create_and_start_with_data(c, popup_worker_run, name = "opaste-preview")
	if w.handle == nil {
		return Daemon_Error.Popup_Failed
	}
	return nil
}

// Waits for the cold-start inputs once, before the first content frame.
@(private)
popup_worker_wait_ready :: proc(w: ^Popup_Worker) {
	sync.mutex_lock(&w.mutex)
	defer sync.mutex_unlock(&w.mutex)
	for !w.initialized {
		sync.cond_wait(&w.changed, &w.mutex)
	}
}

// Releases the worker asynchronously on hide so it cannot delay clipboard service.
@(private)
popup_worker_stop :: proc(w: ^Popup_Worker) {
	if w.handle == nil {
		return
	}
	sync.mutex_lock(&w.mutex)
	defer sync.mutex_unlock(&w.mutex)
	w.stopping = true
	sync.cond_signal(&w.changed)
}

// Reaps the worker before its queue and startup inputs go out of scope.
@(private)
popup_worker_destroy :: proc(w: ^Popup_Worker) {
	if w.handle == nil {
		return
	}
	popup_worker_stop(w)
	thread.destroy(w.handle)
	_ = linux.close(w.fd)
	delete(w.blob_dir, runtime.heap_allocator())
	w^ = {}
}

// Queues one visible preview and returns an icon or text fallback while it is prepared.
@(private)
popup_preview :: proc(
	c: ^Popup_Child,
	key: Popup_Preview_Key,
	kind: Row_Kind,
	files := "",
) -> Popup_Preview {
	cache := &c.view.previews
	for entry in cache^ {
		if entry.key == key {
			return entry.preview
		}
	}
	w := &c.worker
	sync.mutex_lock(&w.mutex)
	defer sync.mutex_unlock(&w.mutex)
	if w.outstanding == POPUP_PREVIEW_LIMIT {
		return {}
	}
	owned, err := strings.clone(files, runtime.heap_allocator())
	if err != nil {
		return {}
	}
	slot := len(cache^)
	if _, append_err := append(cache, Popup_Preview_Cache{key = key}); append_err != nil {
		delete(owned, runtime.heap_allocator())
		return {}
	}
	tail := (w.head + w.queued) % POPUP_PREVIEW_LIMIT
	w.pending[tail] = {key = key, kind = kind, files = owned, slot = slot}
	w.queued += 1
	w.outstanding += 1
	sync.cond_signal(&w.changed)
	return {}
}

// Copies ready results to the foreground cache and reports whether it changed.
@(private, require_results)
popup_worker_collect :: proc(c: ^Popup_Child) -> bool {
	w := &c.worker
	counter: u64
	for {
		_, err := linux.read(w.fd, mem.ptr_to_bytes(&counter))
		if err != .EINTR {
			break
		}
	}
	sync.mutex_lock(&w.mutex)
	for result in w.finished[:w.ready_count] {
		if c.view.shown {
			c.view.previews[result.slot].preview = result.preview
		}
	}
	w.outstanding -= w.ready_count
	updated := w.ready_count != 0
	w.ready_count = 0
	sync.mutex_unlock(&w.mutex)
	return updated && c.view.shown
}

// Initializes history and fonts, then blocks between preview requests.
@(private)
popup_worker_run :: proc(data: rawptr) {
	c := cast(^Popup_Child)data
	w := &c.worker
	history_ok := popup_child_load(c, w.dir, &c.view.settings)
	font_error: text.Error
	if history_ok {
		font_error = text.load(&c.view.engine, vmem.arena_allocator(&c.view.arena))
	}
	free_all(context.temp_allocator)
	arena: vmem.Arena
	defer vmem.arena_destroy(&arena)
	allocator := vmem.arena_allocator(&arena)
	sync.mutex_lock(&w.mutex)
	w.history_ok, w.font_error, w.initialized = history_ok, font_error, true
	sync.cond_signal(&w.changed)
	for {
		for w.queued == 0 && !w.stopping {
			sync.cond_wait(&w.changed, &w.mutex)
		}
		if w.stopping {
			for i in 0 ..< w.queued {
				delete(w.pending[(w.head + i) % POPUP_PREVIEW_LIMIT].files, runtime.heap_allocator())
			}
			sync.mutex_unlock(&w.mutex)
			return
		}
		request := w.pending[w.head]
		w.head = (w.head + 1) % POPUP_PREVIEW_LIMIT
		w.queued -= 1
		sync.mutex_unlock(&w.mutex)
		preview := popup_prepare_preview(w.blob_dir, request, allocator)
		delete(request.files, runtime.heap_allocator())
		free_all(context.temp_allocator)

		sync.mutex_lock(&w.mutex)
		w.finished[w.ready_count] = {slot = request.slot, preview = preview}
		w.ready_count += 1
		counter: u64 = 1
		for {
			_, err := linux.write(w.fd, mem.ptr_to_bytes(&counter))
			if err != .EINTR {
				break
			}
		}
	}
}

// Resolves file metadata and converts source pixels for a single visible row.
@(private)
popup_prepare_preview :: proc(blob_dir: string, request: Popup_Preview_Request, allocator: mem.Allocator) -> (preview: Popup_Preview) {
	width, height: int
	source: []u8
	switch request.kind {
	case .File, .Media:
		home, _ := os.lookup_env("HOME", context.temp_allocator)
		preview.file, preview.file_valid = describe_files(request.files, home, allocator)
		if request.kind == .File || !preview.file_valid {
			return
		}
		loaded: bool
		width, height, source, loaded = load_cached_thumbnail(preview.file.uri, context.temp_allocator)
		if !loaded {
			return
		}
	case .Image:
		sidecars := store.Store{blob_dir = blob_dir, allocator = context.temp_allocator}
		err: store.Error
		width, height, source, err = store.load_thumb(&sidecars, request.key.hash, context.temp_allocator)
		if err != nil {
			return
		}
	case .Text, .Multi:
		return
	}
	w, h := render.fit_size(i32(width), i32(height), request.key.max_w, request.key.max_h)
	if w <= 0 || h <= 0 {
		return
	}
	pixels, err := make([]u32, int(w) * int(h), allocator)
	if err == nil {
		render.scale_image(pixels, w, h, source, i32(width), i32(height), 4)
		preview.width, preview.height, preview.pixels = w, h, pixels
	}
	return
}
