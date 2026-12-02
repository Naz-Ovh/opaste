package app

import "../ipc"
import "../platform"
import "../store"
import "core:bytes"
import "core:strings"

// Daemon startup failures.
Daemon_Error :: enum u8 {
	None, // No error.
	No_Data_Dir, // No user data directory is available.
	Store_Failed, // History initialization failed.
	Gnome_Enable_Failed, // Enabling the installed GNOME extension failed.
}

// App holds the daemon's command state.
App :: struct {
	store:         store.Store,
	index_path:    string,
	history:       bool,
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
	case .None, .Status_Reply:
	}
	return false
}

// Converts a pushed clipboard payload into a platform event.
@(require_results)
push_event :: proc(
	push: ipc.Push_Clipboard,
	reader: ^bytes.Reader,
) -> (
	ev: platform.Clipboard_Event,
	ok: bool,
) {
	switch push.mime {
	case "text/plain;charset=utf-8", "UTF8_STRING", "text/plain":
		return platform.Text_Copied{mime = push.mime, text = string(push.data)}, true
	case "image/png":
		return platform.Blob_Copied {
				mime = push.mime,
				source = bytes.reader_init(reader, push.data),
			},
			true
	case:
		return nil, false
	}
}

// Handles a clipboard event and persists successful captures.
@(require_results)
handle_clipboard :: proc(a: ^App, ev: platform.Clipboard_Event, timestamp: i64) -> store.Error {
	push_err: store.Error
	switch event in ev {
	case platform.Text_Copied:
		if !a.history {
			return nil
		}
		_, push_err = store.push_text(&a.store, event.text, timestamp)
	case platform.Blob_Copied:
		if !a.history {
			return nil
		}
		kind :=
			store.Clip_Kind.Image if strings.has_prefix(event.mime, "image/") else store.Clip_Kind.Text
		_, push_err = store.push_reader(&a.store, kind, event.source, timestamp)
	case platform.Toggle_Popup:
		a.popup_visible = !a.popup_visible
		return nil
	case platform.Quit_Requested:
		a.quit = true
		return nil
	case nil:
		return nil
	}
	if push_err != nil {
		if domain, ok := push_err.(store.Store_Error);
		   ok && (domain == .Empty_Payload || domain == .Payload_Too_Large) {
			return nil
		}
		return push_err
	}
	if a.index_path != "" {
		return store.save_index(&a.store, a.index_path)
	}
	return nil
}

// Builds a status response from the current state.
@(require_results)
status_info :: proc(a: ^App, pid: u32) -> ipc.Status_Info {
	return {pid = pid, item_count = u32(store.count(&a.store)), popup_visible = a.popup_visible}
}
