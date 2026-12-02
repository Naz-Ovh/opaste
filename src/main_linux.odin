package main

import "./app"
import "./ipc"
import "base:runtime"
import "core:fmt"
import "core:os"
import "core:sys/linux"

// Reports an app command failure.
@(private)
@(require_results)
report_app_error :: proc(command: string, err: app.Error) -> int {
	switch value in err {
	case app.Daemon_Error:
		switch value {
		case .No_Data_Dir:
			fmt.eprintln("opaste: cannot find a data directory; set XDG_DATA_HOME or HOME")
		case .Store_Failed,
		     .Gnome_Enable_Failed,
		     .Gnome_Shortcut_Failed,
		     .Autostart_Failed,
		     .Popup_Failed:
		case .None:
			fmt.eprintfln("opaste: %s: %v", command, err)
		}
	case ipc.Socket_Error:
		return report_error(command, ipc.Error(value))
	case ipc.Frame_Error, linux.Errno, runtime.Allocator_Error, os.Error, nil:
		fmt.eprintfln("opaste: %s: %v", command, err)
	}
	return 1
}
