package main

import "core:fmt"
import "core:mem"
import "core:os"

// Subcommands of the single opaste binary; the zero value means "unknown".
Command :: enum u8 {
	None,
	Daemon,
	Toggle,
}

USAGE :: `usage: opaste <command>

commands:
  daemon   run the background clipboard daemon
  toggle   show or hide the popup (bind this to a shortcut)
`

// Maps a CLI word to its Command, or .None when the word is unknown.
@(require_results)
parse_command :: proc(word: string) -> Command {
	switch word {
	case "daemon":
		return .Daemon
	case "toggle":
		return .Toggle
	}
	return .None
}

// Dispatches CLI arguments (without the program name) and returns the exit code.
@(require_results)
run :: proc(args: []string) -> int {
	command := parse_command(args[0]) if len(args) == 1 else .None
	switch command {
	case .None:
		fmt.eprint(USAGE)
		return 2
	case .Daemon:
		fmt.eprintln("opaste: daemon is not implemented yet (roadmap Phase 2)")
		return 1
	case .Toggle:
		fmt.eprintln("opaste: toggle is not implemented yet (roadmap Phase 2)")
		return 1
	}
	return 1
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
