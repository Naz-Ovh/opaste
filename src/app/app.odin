package app

import "../ipc"
import "../platform"
import "../store"
import "core:bytes"
import "core:fmt"
import vmem "core:mem/virtual"
import "core:strings"

// Daemon startup failures.
Daemon_Error :: enum u8 {
	None, // No error.
	No_Data_Dir, // No user data directory is available.
	Store_Failed, // History initialization failed.
	Gnome_Enable_Failed, // Enabling the installed GNOME extension failed.
	Gnome_Shortcut_Failed, // Setting up the GNOME shortcut failed.
	Autostart_Failed, // Writing the login autostart entry failed.
	Popup_Failed, // Opening the popup window or its text engine failed.
}

// App holds the daemon's command state.
App :: struct {
	// The token from the last toggle; the popup consumes it.
	activation_token:     [ipc.MAX_TOKEN]byte,
	activation_token_len: int,
	store:                store.Store,
	index_path:           string,
	history:              bool,
	popup_visible:        bool,
	quit:                 bool,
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
	case .None,
	     .Status_Reply,
	     .Popup_Copied,
	     .Popup_Pin,
	     .Popup_Delete,
	     .Popup_Hidden,
	     .Popup_Reload,
	     .Popup_Settings,
	     .Popup_Ready:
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
	case "text/uri-list", "text/plain;charset=utf-8", "UTF8_STRING", "text/plain":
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
		if event.mime == "text/uri-list" {
			_, push_err = store.push_files(&a.store, event.text, timestamp)
		} else if len(event.text) > store.INLINE_MAX {
			reader: bytes.Reader
			_, push_err = store.push_reader(
				&a.store,
				.Text,
				bytes.reader_init(&reader, transmute([]u8)event.text),
				timestamp,
			)
		} else {
			_, push_err = store.push_text(&a.store, event.text, timestamp)
		}
	case platform.Blob_Copied:
		if !a.history {
			return nil
		}
		kind :=
			store.Clip_Kind.Image if strings.has_prefix(event.mime, "image/") else store.Clip_Kind.Text
		handle: store.Clip_Handle
		handle, push_err = store.push_reader(&a.store, kind, event.source, timestamp)
		if push_err == nil && kind == .Image {
			if !capture_thumbnail(&a.store, handle) {
				fmt.eprintln("opaste: unable to create image thumbnail")
			}
		}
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

// Creates a sidecar after an image capture without retaining its payload in the heap.
@(require_results)
capture_thumbnail :: proc(s: ^store.Store, handle: store.Clip_Handle) -> bool {
	meta, _, ok := store.get(s, handle)
	if !ok || meta.size > 16 * 1024 * 1024 {
		return false
	}
	arena: vmem.Arena
	if vmem.arena_init_growing(&arena) != nil {
		return false
	}
	defer vmem.arena_destroy(&arena)
	alloc := vmem.arena_allocator(&arena)
	data, err := store.load_payload(s, handle, alloc)
	if err != nil {
		return false
	}
	width, height, rgba, made := make_thumbnail(data, alloc)
	if !made {
		return false
	}
	return store.save_thumb(s, meta.hash, width, height, rgba) == nil
}
