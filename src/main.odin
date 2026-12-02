package main

import "core:fmt"
import "core:mem"
import "core:os"
import "./app"
import "./ipc"

// Subcommands of the single opaste binary; the zero value means "unknown".
Command :: enum u8 {
	None,
	Daemon,
	Toggle,
	Quit,
	Status,
}

USAGE :: `usage: opaste <command>

commands:
  daemon   run the background clipboard daemon
  toggle   show or hide the popup (bind this to a shortcut)
  quit     stop the daemon
  status   show whether the daemon is running
`

// Maps a CLI word to its Command, or .None when the word is unknown.
@(require_results)
parse_command :: proc(word: string) -> Command {
	switch word {
	case "daemon":
		return .Daemon
	case "toggle":
		return .Toggle
	case "quit":
		return .Quit
	case "status":
		return .Status
	}
	return .None
}

// Reports a command failure and returns its exit code.
@(private)
report_error :: proc(command: string, err: ipc.Error) -> int {
	if socket_err, ok := err.(ipc.Socket_Error); ok {
		switch socket_err {
		case .Not_Running:
			fmt.eprintln("opaste: daemon is not running")
			return 1
		case .Already_Running:
			fmt.eprintln("opaste: daemon is already running")
			return 1
		case .No_Runtime_Dir:
			fmt.eprintln("opaste: XDG_RUNTIME_DIR is not set")
			return 1
		case .None, .Path_Too_Long, .Peer_Closed, .Timed_Out:
		}
	}
	fmt.eprintfln("opaste: %s: %v", command, err)
	return 1
}

// Dispatches CLI arguments (without the program name) and returns the exit code.
@(require_results)
run :: proc(args: []string) -> int {
	defer free_all(context.temp_allocator)
	command := parse_command(args[0]) if len(args) == 1 else .None
	switch command {
	case .None:
		fmt.eprint(USAGE)
		return 2
	case .Daemon:
		if err := app.daemon(); err != nil { return report_error("daemon", err) }
	case .Toggle:
		if err := app.send(.Toggle); err != nil { return report_error("toggle", err) }
	case .Quit:
		if err := app.send(.Quit); err != nil { return report_error("quit", err) }
	case .Status:
		info, err := app.query_status()
		if err != nil { return report_error("status", err) }
		visibility := "visible" if info.popup_visible else "hidden"
		fmt.printf("opaste: running (pid %d), popup %s, %d items\n", info.pid, visibility, info.item_count)
	}
	return 0
}

// Runs the CLI under mem.Tracking_Allocator and reports leaks and bad frees before returning.
@(require_results)
run_with_leak_report :: proc(args: []string) -> int {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	context.allocator = mem.tracking_allocator(&track)
	defer {
		for _, leak in track.allocation_map {
			fmt.eprintf("%v leaked %m\n", leak.location, leak.size)
		}
		for bad in track.bad_free_array {
			fmt.eprintf("%v bad free\n", bad.location)
		}
	}
	return run(args)
}

main :: proc() {
	when ODIN_DEBUG {
		exit_code := run_with_leak_report(os.args[1:])
	} else {
		exit_code := run(os.args[1:])
	}
	if exit_code != 0 {
		os.exit(exit_code)
	}
}
