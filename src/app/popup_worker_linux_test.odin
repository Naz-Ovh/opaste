#+private
package app

import "../store"
import "../text"
import vmem "core:mem/virtual"
import "core:os"
import "core:sys/linux"
import "core:testing"

// Exercises the real worker queue, sidecar scaling, and eventfd handoff.
@(test)
test_popup_worker_publishes_preview :: proc(t: ^testing.T) {
	dir, dir_err := os.make_directory_temp("", "opaste-worker-", context.allocator)
	if !testing.expect(t, dir_err == nil) {
		return
	}
	defer delete(dir)
	defer _ = os.remove_all(dir)

	child: Popup_Child
	defer vmem.arena_destroy(&child.view.arena)
	defer text.unload(&child.view.engine)
	defer store.destroy(&child.app.store)
	index, path_err := os.join_path({dir, "index.bin"}, context.allocator)
	if !testing.expect(t, path_err == nil) {
		return
	}
	defer delete(index)
	child.app.index_path = index
	fd, epoll_err := linux.epoll_create1({.FDCLOEXEC})
	if !testing.expect(t, epoll_err == nil) {
		return
	}
	defer _ = linux.close(fd)
	child.epoll_fd = fd
	if !testing.expect(t, popup_worker_start(&child, dir) == nil) {
		return
	}
	defer popup_worker_destroy(&child.worker)
	popup_worker_wait_ready(&child.worker)
	if !testing.expect(t, child.worker.history_ok) {
		return
	}

	pixel := [4]u8{31, 63, 127, 255}
	key := Popup_Preview_Key{hash = 42, max_w = 1, max_h = 1}
	if !testing.expect(t, store.save_thumb(&child.app.store, key.hash, 1, 1, pixel[:]) == nil) {
		return
	}
	child.view.shown = true
	child.view.previews = make([dynamic]Popup_Preview_Cache)
	defer delete(child.view.previews)
	first := popup_preview(&child, key, .Image)
	testing.expect(t, len(first.pixels) == 0)

	ready: linux.EPoll_Event
	count, wait_err := linux.epoll_wait(fd, &ready, 1, 3000)
	if !testing.expect(t, wait_err == nil && count == 1 && ready.data.fd == child.worker.fd) {
		return
	}
	testing.expect(t, popup_worker_collect(&child))
	preview := popup_preview(&child, key, .Image)
	testing.expect_value(t, preview.width, 1)
	testing.expect_value(t, preview.height, 1)
	testing.expect_value(t, len(preview.pixels), 1)
	testing.expect_value(t, len(child.view.previews), 1)
}
