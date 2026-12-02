package main

import "./app"
import "./ipc"
import "core:fmt"
import "core:mem"
import "core:os"

// Subcommands of the single opaste binary; the zero value means "unknown".
Command :: enum u8 {
	None,
	Daemon,
	Popup,
	Toggle,
	Quit,
	Status,
	Gnome_Setup,
	Gnome_Remove,
	Gnome_Icon_On,
	Gnome_Icon_Off,
}

USAGE :: `usage: opaste <command>

commands:
  daemon             run the background clipboard daemon
  toggle             show or hide the popup (bind this to a shortcut)
  quit               stop the daemon
  status             show whether the daemon is running
  gnome setup        install the GNOME extension (log out and in after)
  gnome remove       remove the GNOME extension
  gnome icon on|off  show or hide its panel icon
`

// Maps a CLI word to its Command, or .None when the word is unknown.
@(require_results)
parse_command :: proc(word: string) -> Command {
	switch word {
	case "daemon":
		return .Daemon
	case "popup":
		return .Popup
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

// Parses the complete command line without the program name.
@(require_results)
parse_args :: proc(args: []string) -> Command {
	if len(args) == 1 {
		return parse_command(args[0])
	}
	if len(args) == 2 && args[0] == "gnome" {
		switch args[1] {
		case "setup":
			return .Gnome_Setup
		case "remove":
			return .Gnome_Remove
		}
	}
	if len(args) == 3 && args[0] == "gnome" && args[1] == "icon" {
		switch args[2] {
		case "on":
			return .Gnome_Icon_On
		case "off":
			return .Gnome_Icon_Off
		}
	}
	return .None
}

// Dispatches CLI arguments (without the program name) and returns the exit code.
@(require_results)
run :: proc(args: []string) -> int {
	defer free_all(context.temp_allocator)
	command := parse_args(args)
	switch command {
	case .None:
		fmt.eprint(USAGE)
		return 2
	case .Daemon:
		if err := app.daemon(); err != nil {
			return report_app_error("daemon", err)
		}
	case .Popup:
		if err := app.popup_main(); err != nil {
			return report_app_error("popup", err)
		}
	case .Gnome_Setup:
		result, err := app.gnome_setup()
		if err != nil {
			return report_app_error("gnome", err)
		}
		switch result {
		case .Installed:
			fmt.println(
				"opaste: GNOME extension installed and enabled. Log out and back in once so GNOME Shell loads it.",
			)
		case .Updated:
			fmt.println(
				"opaste: GNOME extension updated. Log out and back in so GNOME Shell loads the new version.",
			)
		case .Unchanged:
			fmt.println("opaste: GNOME setup is already up to date.")
		}
	case .Gnome_Remove:
		if err := app.gnome_remove(); err != nil {
			return report_app_error("gnome", err)
		}
		fmt.println("opaste: GNOME extension removed.")
	case .Gnome_Icon_On, .Gnome_Icon_Off:
		enabled := command == .Gnome_Icon_On
		if err := app.gnome_icon(enabled); err != nil {
			return report_app_error("gnome", err)
		}
		if enabled {
			fmt.println("opaste: GNOME panel icon shown.")
		} else {
			fmt.println("opaste: GNOME panel icon hidden.")
		}
	case .Toggle:
		if err := app.toggle(); err != nil {
			return report_error("toggle", err)
		}
	case .Quit:
		if err := app.send(.Quit); err != nil {
			return report_error("quit", err)
		}
	case .Status:
		info, err := app.query_status()
		if err != nil {
			return report_error("status", err)
		}
		visibility := "visible" if info.popup_visible else "hidden"
		fmt.printf(
			"opaste: running (pid %d), popup %s, %d items\n",
			info.pid,
			visibility,
			info.item_count,
		)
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
