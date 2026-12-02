package app

import "../ipc"

// Runs the daemon at the default address.
@(require_results)
daemon :: proc() -> Error {
	addr, err := ipc.default_address()
	if err != .None {return err}
	dir, ok := data_dir(context.temp_allocator)
	if !ok {
		return Daemon_Error.No_Data_Dir
	}
	return run_daemon({addr, dir, true})
}

// Sends a command to the default address.
@(require_results)
send :: proc(kind: ipc.Command_Kind) -> ipc.Error {
	addr, err := ipc.default_address()
	if err != .None {return err}
	return ipc.send_command(addr, kind)
}

// Queries the daemon at the default address.
@(require_results)
query_status :: proc() -> (info: ipc.Status_Info, err: ipc.Error) {
	addr, addr_err := ipc.default_address()
	if addr_err != .None {return {}, addr_err}
	return ipc.request_status(addr)
}
