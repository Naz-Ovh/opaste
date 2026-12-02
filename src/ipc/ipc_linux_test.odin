#+build linux
#+private
package ipc

import "core:os"
import "core:sys/linux"
import "core:testing"

// Checks address construction and limits.
@(test)
test_socket_address :: proc(t: ^testing.T) {
	_, empty_err := socket_address("")
	testing.expect_value(t, empty_err, .No_Runtime_Dir)
	dirs := [2]string{"/run/user/1000", "/run/user/1000/"}
	for dir in dirs {
		addr, err := socket_address(dir)
		testing.expect_value(t, err, .None)
		testing.expect_value(t, string(address_cstring(&addr)), "/run/user/1000/opaste.sock")
	}
	long: [120]byte
	_, long_err := socket_address(string(long[:]))
	testing.expect_value(t, long_err, .Path_Too_Long)
}

// Checks listener lifecycle, permissions, and command transport.
@(test)
test_socket_listener :: proc(t: ^testing.T) {
	dir, dir_err := os.make_directory_temp("", "ipc-test-", context.allocator)
	testing.expect(t, dir_err == nil)
	defer delete(dir)
	defer _ = os.remove_all(dir)
	addr, addr_err := socket_address(dir)
	testing.expect_value(t, addr_err, .None)
	server: Server
	defer close_server(&server)
	testing.expect(t, listen(&server, addr) == nil)
	stat: linux.Stat
	testing.expect(t, linux.stat(address_cstring(&addr), &stat) == nil)
	testing.expect_value(t, transmute(u32)stat.mode & 0o777, u32(0o600))
	_, ready, accept_err := accept(&server)
	testing.expect(t, !ready && accept_err == nil)
	testing.expect(t, send_toggle(addr, "activation-token") == nil)
	conn, connected, conn_err := accept(&server)
	testing.expect(t, connected && conn_err == nil)
	if connected {
		defer _ = linux.close(conn)
		header, payload, read_err := read_request(conn)
		defer delete(payload)
		testing.expect(t, read_err == nil)
		testing.expect_value(t, header.kind, .Toggle)
		testing.expect_value(t, string(payload), "activation-token")
	}
	close_server(&server)
	close_server(&server)
	testing.expect_value(t, linux.stat(address_cstring(&addr), &stat), linux.Errno.ENOENT)
	testing.expect(t, send_command(addr, .Toggle) == Error(Socket_Error.Not_Running))
}

// Checks status framing over a manually connected client.
@(test)
test_socket_status :: proc(t: ^testing.T) {
	dir, dir_err := os.make_directory_temp("", "ipc-test-", context.allocator)
	testing.expect(t, dir_err == nil)
	defer delete(dir)
	defer _ = os.remove_all(dir)
	addr, _ := socket_address(dir)
	server: Server
	defer close_server(&server)
	testing.expect(t, listen(&server, addr) == nil)
	client, socket_err := linux.socket(.UNIX, .STREAM, {.CLOEXEC}, .HOPOPT)
	testing.expect(t, socket_err == nil)
	defer _ = linux.close(client)
	testing.expect(t, linux.connect(client, &addr) == nil)
	buf: [HEADER_SIZE]byte
	_, frame_err := encode_command(buf[:], .Status)
	testing.expect_value(t, frame_err, .None)
	testing.expect(t, write_all(client, buf[:]) == nil)
	conn, ready, accept_err := accept(&server)
	testing.expect(t, ready && accept_err == nil)
	if !ready {
		return
	}
	defer _ = linux.close(conn)
	header, payload, read_err := read_request(conn)
	defer delete(payload)
	testing.expect(t, read_err == nil)
	testing.expect_value(t, header.kind, .Status)
	expected := Status_Info{123, 45, true}
	testing.expect(t, write_status(conn, expected) == nil)
	testing.expect(t, read_exact(client, buf[:]) == nil)
	reply, reply_err := decode_header(buf[:])
	testing.expect_value(t, reply_err, .None)
	testing.expect_value(t, reply.kind, .Status_Reply)
	status_buf: [STATUS_PAYLOAD_SIZE]byte
	testing.expect(t, read_exact(client, status_buf[:]) == nil)
	info, decode_err := decode_status(status_buf[:])
	testing.expect_value(t, decode_err, .None)
	testing.expect_value(t, info, expected)
}

// Checks live listener refusal and stale socket recovery.
@(test)
test_socket_existing :: proc(t: ^testing.T) {
	dir, dir_err := os.make_directory_temp("", "ipc-test-", context.allocator)
	testing.expect(t, dir_err == nil)
	defer delete(dir)
	defer _ = os.remove_all(dir)
	addr, _ := socket_address(dir)
	a, b: Server
	defer close_server(&a)
	defer close_server(&b)
	testing.expect(t, listen(&a, addr) == nil)
	testing.expect(t, listen(&b, addr) == Error(Socket_Error.Already_Running))
	stat: linux.Stat
	testing.expect(t, linux.stat(address_cstring(&addr), &stat) == nil)
	_ = linux.close(a.fd)
	a = {}
	testing.expect(t, listen(&b, addr) == nil)
}
