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

## Adding a backend

Create `platform_<os>.odin` and define `Backend` and all five procedures with the exact signatures documented in [src/platform/platform.odin](../../src/platform/platform.odin). Keep OS types out of `platform.odin`. The Linux backend is Wayland-only.
