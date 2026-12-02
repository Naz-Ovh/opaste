# IPC (`ipc`)

The [IPC package](../../src/ipc/ipc.odin) encodes and decodes allocation-free binary frames shared by clients and the daemon. It validates frame headers and individual payloads without performing socket or operating system operations.

| Offset | Size | Field |
| --- | --- | --- |
| 0 | 1 | Command kind |
| 1 | 4 | Payload length, unsigned little-endian |
| 5 | payload length | Payload |

The maximum payload is 64 MiB. `Toggle` (1) carries an activation token of 0 to 256 bytes; control bytes below 0x20 and 0x7f are invalid. `Show` (2), `Hide` (3), `Quit` (4), and `Status` (5) have empty payloads. `Push_Clipboard` (6) contains a one-byte MIME length from 1 to 255, the MIME bytes, and zero or more data bytes. `Status_Reply` (7) contains a little-endian u32 PID, a little-endian u32 item count, and a popup visibility byte of 0 or 1. `Popup_Copied` (8), `Popup_Pin` (9), and `Popup_Delete` (10) carry a little-endian u64 entry hash. `Popup_Hidden` (11) and `Popup_Reload` (12) have empty payloads. Kind 0 and other unlisted kinds are invalid.

Decoded `Push_Clipboard` fields are views into the payload buffer and remain valid only while that buffer does. Decode the header and ensure the complete declared payload has arrived before decoding its contents.

`Frame_Error.None` means success. `Truncated` means required bytes are missing; `Unknown_Kind` means the kind is invalid; `Bad_Payload_Length` means the length does not match the kind; `Payload_Too_Large` means it exceeds the maximum; `Bad_Mime` means the MIME length is invalid; `Bad_Value` means a payload value is invalid; and `Buffer_Too_Small` means the output buffer cannot hold the encoded frame.

## Linux socket

The default socket path is `$XDG_RUNTIME_DIR/opaste.sock`. The full path including its terminating NUL must fit in the 108-byte Unix socket address. The socket file has mode 0600.

On startup, the listener probes an existing socket: a live listener causes an `Already_Running` error, while a refused connection identifies a stale socket that is removed before retrying the bind. The listener is non-blocking; accepted connections are blocking and have a one-second receive timeout.

Writes use `MSG_NOSIGNAL`, so a client that hangs up early yields `EPIPE` instead of killing the daemon.

Clients use `send_toggle` for a token-bearing toggle, `send_command` for a command without a response or `request_status` for a status reply. The `Error` union carries socket errors, frame errors, Linux errnos, and allocator errors.
