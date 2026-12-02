# Platform

The [platform package](../../src/platform/platform.odin) defines OS-agnostic clipboard events, errors, and the procedure contract implemented by each OS backend. The app blocks on a backend wait handle and dispatches ready input into events.

## Events and lifetimes

`Clipboard_Event` is a union whose nil value means no event. Backend dispatch appends events allocated from `context.temp_allocator`.

| Variant | When emitted | Memory and lifetime |
| :--- | :--- | :--- |
| `Text_Copied` | A text selection has been read fully into memory. | Its MIME and text strings are owned by the current wakeup's temporary allocator. |
| `Blob_Copied` | A large or binary selection is available for streaming, such as into `store.push_reader`. | Its source reader is valid only until the next `dispatch` call. |
| `Toggle_Popup` | A shortcut or bridge asks to show or hide the popup. | It carries no payload. |
| `Quit_Requested` | The backend asks the app to exit because the session or compositor has gone away. | It carries no payload. |

## Errors

`Error` is a `#shared_nil` union of `Platform_Error`, `io.Error`, and `runtime.Allocator_Error`. `Platform_Error` distinguishes no display, a missing required protocol, a lost connection, and failure to read or serve a selection; `None` is its zero value.

## Backend contract

| Procedure | Purpose | Lifetime notes |
| :--- | :--- | :--- |
| `init` | Initialize a backend with the supplied allocator. | The allocator defaults to `context.allocator`. |
| `destroy` | Release backend resources. | Safe on a zero `Backend`. |
| `wait_handle` | Return the OS waitable object. | Register it once in the app's wait set; on Linux it is a file descriptor. |
| `dispatch` | Drain ready input and append clipboard events. | Events use `context.temp_allocator`; blob readers remain valid until the next dispatch. |
| `set_clipboard` | Take selection ownership and serve the supplied MIME type and data. | The backend copies `mime` and `data`; the caller may free them as soon as the call returns. |

## Linux data-control backend

The Linux backend prefers `ext-data-control-v1` and falls back to `zwlr-data-control-v1`. Both managers and the first seat are bound at version 1. GNOME without either protocol returns `Protocol_Missing`.

Startup requests the registry and a synchronization callback, then collects globals until the callback completes. It binds the seat and preferred manager, creates the data device, and registers the display socket in a nested epoll instance. IDs are assigned in order: registry 2, callback 3, seat 4, manager 5, and device 6.

The backend tracks up to eight offers and destroys obsolete offers when a tracked selection arrives. It skips selections marked `application/x-opaste-owned` or `x-kde-passwordManagerHint`. Otherwise it prefers UTF-8 text, `UTF8_STRING`, plain text, then PNG. A cleared selection cancels the active incoming transfer.

Incoming and outgoing pipes are nonblocking and are registered with the nested epoll descriptor returned to the daemon. Incoming data is capped at 64 MiB. PNG data is exposed through a reader backed by the backend's buffer, valid until the next dispatch. The Wayland client's bounded flush may wait for socket writability when its output buffer is full.

For text selections, `set_clipboard` advertises `text/plain;charset=utf-8`, `text/plain`, `UTF8_STRING`, `TEXT`, and `STRING`; other selections advertise their supplied MIME type. Every source also advertises the owned marker.

A missing display maps to `No_Display`. Other Wayland and system errors map to `Connection_Lost`, while allocator errors pass through. Individual pipe failures cancel their transfers without stopping the daemon. The host process must ignore SIGPIPE so that writing to a closed pipe yields EPIPE.

## Adding a backend

Create `platform_<os>.odin` and define `Backend` and all five procedures with the exact signatures documented in [src/platform/platform.odin](../../src/platform/platform.odin). Keep OS types out of `platform.odin`. The Linux backend is Wayland-only.

