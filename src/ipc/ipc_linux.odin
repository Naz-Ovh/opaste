package ipc

import "base:runtime"
import "core:os"
import "core:sys/linux"

// Name of the socket in the runtime directory.
SOCKET_NAME :: "opaste.sock"
// Maximum number of queued connections.
LISTEN_BACKLOG :: 16
// Receive timeout in milliseconds.
IO_TIMEOUT_MS :: 1000

// Errors from transport, framing, system calls, or allocation.
Error :: union #shared_nil {
	Socket_Error,
	Frame_Error,
	linux.Errno,
	runtime.Allocator_Error,
	os.Error,
}

// Listening socket and its address; a zero value is not listening.
Server :: struct {
	fd:        linux.Fd,
	addr:      linux.Sock_Addr_Un,
	listening: bool,
}

// Builds a socket address without allocating.
@(require_results)
socket_address :: proc(runtime_dir: string) -> (addr: linux.Sock_Addr_Un, err: Socket_Error) {
	if len(runtime_dir) == 0 {
		return {}, .No_Runtime_Dir
	}
	separator := 1
	if runtime_dir[len(runtime_dir) - 1] == '/' {
		separator = 0
	}
	if len(runtime_dir) + separator + len(SOCKET_NAME) + 1 > len(addr.sun_path) {
		return {}, .Path_Too_Long
	}
	addr.sun_family = .UNIX
	copy(addr.sun_path[:], transmute([]byte)runtime_dir)
	if separator == 1 {
		addr.sun_path[len(runtime_dir)] = '/'
	}
	copy(addr.sun_path[len(runtime_dir) + separator:], transmute([]byte)string(SOCKET_NAME))
	return addr, .None
}

// Resolves the default address; the caller frees the temp allocator.
@(require_results)
default_address :: proc() -> (addr: linux.Sock_Addr_Un, err: Socket_Error) {
	value, found := os.lookup_env("XDG_RUNTIME_DIR", context.temp_allocator)
	if !found || len(value) == 0 {
		return {}, .No_Runtime_Dir
	}
	return socket_address(value)
}

// Returns the NUL-terminated path in an address.
@(private)
address_cstring :: proc(addr: ^linux.Sock_Addr_Un) -> cstring {
	return cstring(raw_data(addr.sun_path[:]))
}

// Checks whether an existing socket accepts connections.
@(private)
probe_live :: proc(addr: ^linux.Sock_Addr_Un) -> (live: bool, err: linux.Errno) {
	fd, socket_err := linux.socket(.UNIX, .STREAM, {.CLOEXEC}, .HOPOPT)
	if socket_err != nil {
		return false, socket_err
	}
	defer _ = linux.close(fd)
	connect_err := linux.connect(fd, addr)
	if connect_err == nil {
		return true, nil
	}
	if connect_err == .ECONNREFUSED {
		return false, nil
	}
	return false, connect_err
}

// Starts a non-blocking listener at the supplied address.
@(require_results)
listen :: proc(s: ^Server, addr: linux.Sock_Addr_Un) -> (err: Error) {
	addr := addr
	fd, socket_err := linux.socket(.UNIX, .STREAM, {.NONBLOCK, .CLOEXEC}, .HOPOPT)
	if socket_err != nil {
		return socket_err
	}
	defer if err != nil {
		_ = linux.close(fd)
	}
	bind_err := linux.bind(fd, &addr)
	if bind_err == .EADDRINUSE {
		live, probe_err := probe_live(&addr)
		if probe_err != nil {
			return probe_err
		}
		if live {
			return Socket_Error.Already_Running
		}
		unlink_err := linux.unlink(address_cstring(&addr))
		if unlink_err != nil {
			return unlink_err
		}
		bind_err = linux.bind(fd, &addr)
	}
	if bind_err != nil {
		return bind_err
	}
	chmod_err := linux.chmod(address_cstring(&addr), {.IRUSR, .IWUSR})
	if chmod_err != nil {
		return chmod_err
	}
	listen_err := linux.listen(fd, LISTEN_BACKLOG)
	if listen_err != nil {
		return listen_err
	}
	s^ = {fd, addr, true}
	return nil
}

// Closes a listener and removes its socket file.
close_server :: proc(s: ^Server) {
	if s.listening {
		_ = linux.close(s.fd)
		_ = linux.unlink(address_cstring(&s.addr))
	}
	s^ = {}
}

// Sets the receive timeout on a connection.
@(private)
set_receive_timeout :: proc(fd: linux.Fd) -> linux.Errno {
	tv := linux.Time_Val{IO_TIMEOUT_MS / 1000, (IO_TIMEOUT_MS % 1000) * 1000}
	return linux.setsockopt(fd, linux.SOL_SOCKET, .RCVTIMEO, &tv)
}

// Accepts a queued connection without blocking.
@(require_results)
accept :: proc(s: ^Server) -> (conn: linux.Fd, ready: bool, err: Error) {
	peer: linux.Sock_Addr_Un
	for {
		fd, accept_err := linux.accept(s.fd, &peer, {.CLOEXEC})
		if accept_err == .EINTR {
			continue
		}
		if accept_err == .EAGAIN {
			return {}, false, nil
		}
		if accept_err != nil {
			return {}, false, accept_err
		}
		timeout_err := set_receive_timeout(fd)
		if timeout_err != nil {
			_ = linux.close(fd)
			return {}, false, timeout_err
		}
		return fd, true, nil
	}
}

// Writes the complete buffer without raising SIGPIPE, retrying interrupted calls.
@(private)
write_all :: proc(fd: linux.Fd, buf: []byte) -> Error {
	buf := buf
	for len(buf) > 0 {
		n, err := linux.send(fd, buf, {.NOSIGNAL})
		if err == .EINTR {
			continue
		}
		if err != nil {
			return err
		}
		if n == 0 {
			return Socket_Error.Peer_Closed
		}
		buf = buf[n:]
	}
	return nil
}

// Reads the complete buffer, retrying interrupted calls.
@(private)
read_exact :: proc(fd: linux.Fd, buf: []byte) -> Error {
	buf := buf
	for len(buf) > 0 {
		n, err := linux.read(fd, buf)
		if err == .EINTR {
			continue
		}
		if err == .EAGAIN {
			return Socket_Error.Timed_Out
		}
		if err != nil {
			return err
		}
		if n == 0 {
			return Socket_Error.Peer_Closed
		}
		buf = buf[n:]
	}
	return nil
}

// Reads a request; the daemon passes context.temp_allocator.
@(require_results)
read_request :: proc(
	conn: linux.Fd,
	allocator := context.allocator,
) -> (
	header: Header,
	payload: []byte,
	err: Error,
) {
	buf: [HEADER_SIZE]byte
	if read_err := read_exact(conn, buf[:]); read_err != nil {
		return {}, nil, read_err
	}
	decoded, frame_err := decode_header(buf[:])
	if frame_err != .None {
		return {}, nil, frame_err
	}
	header = decoded
	if header.payload_len > 0 {
		payload = make([]byte, int(header.payload_len), allocator) or_return
		if read_err := read_exact(conn, payload); read_err != nil {
			delete(payload, allocator)
			return {}, nil, read_err
		}
	}
	return header, payload, nil
}

// Writes a status response.
@(require_results)
write_status :: proc(conn: linux.Fd, info: Status_Info) -> Error {
	buf: [HEADER_SIZE + STATUS_PAYLOAD_SIZE]byte
	_, frame_err := encode_status(buf[:], info)
	if frame_err != .None {
		return frame_err
	}
	return write_all(conn, buf[:])
}

// Opens a blocking client connection.
@(private)
connect_client :: proc(addr: ^linux.Sock_Addr_Un) -> (linux.Fd, Error) {
	fd, socket_err := linux.socket(.UNIX, .STREAM, {.CLOEXEC}, .HOPOPT)
	if socket_err != nil {
		return {}, socket_err
	}
	connect_err := linux.connect(fd, addr)
	if connect_err != nil {
		_ = linux.close(fd)
		if connect_err == .ENOENT || connect_err == .ECONNREFUSED {
			return {}, Socket_Error.Not_Running
		}
		return {}, connect_err
	}
	return fd, nil
}

// Sends a command without waiting for a reply.
@(require_results)
send_command :: proc(addr: linux.Sock_Addr_Un, kind: Command_Kind) -> Error {
	addr := addr
	fd, err := connect_client(&addr)
	if err != nil {
		return err
	}
	defer _ = linux.close(fd)
	buf: [HEADER_SIZE]byte
	_, frame_err := encode_command(buf[:], kind)
	if frame_err != .None {
		return frame_err
	}
	return write_all(fd, buf[:])
}

// Sends a toggle with its activation token.
@(require_results)
send_toggle :: proc(addr: linux.Sock_Addr_Un, token: string) -> Error {
	addr := addr
	fd, err := connect_client(&addr)
	if err != nil {
		return err
	}
	defer _ = linux.close(fd)
	token := token
	if len(token) > MAX_TOKEN {
		token = ""
	}
	buf: [HEADER_SIZE + MAX_TOKEN]byte
	_, frame_err := encode_header(buf[:], {kind = .Toggle, payload_len = u32(len(token))})
	if frame_err != .None {
		return frame_err
	}
	copy(buf[HEADER_SIZE:], transmute([]byte)token)
	return write_all(fd, buf[:HEADER_SIZE + len(token)])
}

// Requests and reads daemon status.
@(require_results)
request_status :: proc(addr: linux.Sock_Addr_Un) -> (info: Status_Info, err: Error) {
	addr := addr
	fd, connect_err := connect_client(&addr)
	if connect_err != nil {
		return {}, connect_err
	}
	defer _ = linux.close(fd)
	if timeout_err := set_receive_timeout(fd); timeout_err != nil {
		return {}, timeout_err
	}
	buf: [HEADER_SIZE]byte
	_, frame_err := encode_command(buf[:], .Status)
	if frame_err != .None {
		return {}, frame_err
	}
	if write_err := write_all(fd, buf[:]); write_err != nil {
		return {}, write_err
	}
	if read_err := read_exact(fd, buf[:]); read_err != nil {
		return {}, read_err
	}
	header, header_err := decode_header(buf[:])
	if header_err != .None {
		return {}, header_err
	}
	if header.kind != .Status_Reply {
		return {}, Frame_Error.Unknown_Kind
	}
	payload: [STATUS_PAYLOAD_SIZE]byte
	if read_err := read_exact(fd, payload[:]); read_err != nil {
		return {}, read_err
	}
	result, decode_err := decode_status(payload[:])
	if decode_err != .None {
		return {}, decode_err
	}
	return result, nil
}
