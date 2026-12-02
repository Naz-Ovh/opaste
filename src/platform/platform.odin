package platform

import "base:runtime"
import "core:io"

// Text selection held in the current wakeup's temporary allocator.
Text_Copied :: struct {
	mime: string,
	text: string,
}

// Large or binary selection whose source remains valid until the next dispatch.
Blob_Copied :: struct {
	mime:   string,
	source: io.Reader,
}

// Request to show or hide the popup from a shortcut or bridge.
Toggle_Popup :: struct {}

// Request to exit after the session or compositor goes away.
Quit_Requested :: struct {}

// Clipboard backend event; nil means no event.
Clipboard_Event :: union {
	Text_Copied,
	Blob_Copied,
	Toggle_Popup,
	Quit_Requested,
}

// Domain failures of a platform backend.
Platform_Error :: enum u8 {
	None,             // No platform error.
	No_Display,       // No compositor or display to connect to.
	Protocol_Missing, // The compositor lacks a required protocol.
	Connection_Lost,  // The display connection dropped.
	Offer_Failed,     // Reading or serving a selection failed.
}

// Every failure a platform backend procedure can return.
Error :: union #shared_nil {
	Platform_Error,
	io.Error,
	runtime.Allocator_Error,
}

// OS waitable object on which the app blocks, such as a Linux file descriptor.
Wait_Handle :: distinct uintptr

// Backend contract: every <os> backend file defines `Backend :: struct` and these procedures:
// init          :: proc(b: ^Backend, allocator := context.allocator) -> Error
// destroy       :: proc(b: ^Backend)                       // safe on a zero Backend
// wait_handle   :: proc(b: ^Backend) -> Wait_Handle        // registered once in the app's wait set
// dispatch      :: proc(b: ^Backend, events: ^[dynamic]Clipboard_Event) -> Error  // drain ready input; append events allocated from context.temp_allocator
// set_clipboard :: proc(b: ^Backend, mime: string, data: []byte) -> Error        // take selection ownership; copies mime and data, caller keeps ownership
// Files are named `platform_linux.odin`, `platform_windows.odin`, and `platform_darwin.odin`; Linux is Wayland-only.
