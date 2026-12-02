package app

import "../ipc"

// App holds the daemon's command state.
App :: struct {
	popup_visible: bool,
	quit:          bool,
}

// Applies a command and reports whether a status reply is required.
@(require_results)
handle_command :: proc(a: ^App, kind: ipc.Command_Kind) -> (reply_status: bool) {
	switch kind {
	case .Toggle:
		a.popup_visible = !a.popup_visible
	case .Show:
		a.popup_visible = true
	case .Hide:
		a.popup_visible = false
	case .Quit:
		a.quit = true
	case .Status:
		return true
	case .Push_Clipboard:
		// The store is wired in Phase 3.
	case .None, .Status_Reply:
	}
	return false
}

// Builds a status response; item_count stays zero until the store is wired.
status_info :: proc(a: ^App, pid: u32) -> ipc.Status_Info {
	return {pid = pid, item_count = 0, popup_visible = a.popup_visible}
}
