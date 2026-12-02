package app

import "../ipc"
import "core:os"
import "core:time"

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

// Sends a toggle, starting the daemon if necessary.
@(require_results)
toggle :: proc() -> ipc.Error {
	addr, addr_err := ipc.default_address()
	if addr_err != .None {
		return addr_err
	}
	token, _ := os.lookup_env("XDG_ACTIVATION_TOKEN", context.temp_allocator)
	err := ipc.send_toggle(addr, token)
	if err != ipc.Error(ipc.Socket_Error.Not_Running) {
		return err
	}
	if start_err := start_daemon(); start_err != nil {
		return start_err
	}
	start := time.tick_now()
	for time.tick_since(start) < 2 * time.Second {
		time.sleep(20 * time.Millisecond)
		err = ipc.send_toggle(addr, token)
		if err == nil {
			return nil
		}
	}
	return err
}
