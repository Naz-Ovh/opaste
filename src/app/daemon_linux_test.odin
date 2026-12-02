#+build linux
#+private
package app

import "../ipc"
import "core:os"
import "core:sys/linux"
import "core:testing"

@(test)
test_daemon_loopback :: proc(t: ^testing.T) {
	d: Daemon
	daemon_close(&d)
	dir, dir_err := os.make_directory_temp("", "app-test-", context.allocator)
	testing.expect(t, dir_err == nil)
	if dir_err != nil {return}
	defer delete(dir)
	defer _ = os.remove_all(dir)
	addr, addr_err := ipc.socket_address(dir)
	testing.expect_value(t, addr_err, ipc.Socket_Error.None)
	open_err := daemon_open(&d, {addr, dir, false})
	testing.expect(t, open_err == nil)
	if open_err != nil {return}
	defer daemon_close(&d)
	blob_path, path_err := os.join_path({dir, "blobs"}, context.allocator)
	testing.expect(t, path_err == nil)
	defer delete(blob_path)
	blob_info, blob_err := os.stat(blob_path, context.allocator)
	testing.expect(t, blob_err == nil)
	if blob_err == nil {
		defer os.file_info_delete(blob_info, context.allocator)
	}
	testing.expect(t, ipc.send_command(addr, .Toggle) == nil)
	testing.expect(t, ipc.send_command(addr, .Toggle) == nil)
	testing.expect(t, daemon_step(&d) == nil && d.app.popup_visible)
	testing.expect(t, ipc.send_command(addr, .Quit) == nil)
	testing.expect(t, daemon_step(&d) == nil && d.app.quit)
	daemon_close(&d)
	stat: linux.Stat
	testing.expect_value(
		t,
		linux.stat(cstring(raw_data(addr.sun_path[:])), &stat),
		linux.Errno.ENOENT,
	)
}
