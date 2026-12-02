# App and daemon

The [app package](../../src/app/app.odin) holds the daemon's popup visibility and quit state. Both start false. Status contains the supplied PID, visibility, and the current history item count.

| Command | Effect |
| --- | --- |
| Toggle | Flip visibility. |
| Show / Hide | Set visibility true / false. |
| Quit | Set the quit flag. |
| Status | Request a status reply without changing state. |
| Push_Clipboard | No effect until Phase 3. |
| None / Status_Reply | No effect; these are not client requests. |

The [Linux daemon](../../src/app/daemon_linux.odin) blocks SIGINT and SIGTERM, creates a signalfd, opens the IPC listener, creates epoll, and registers both descriptors. Each acquired resource has a rollback on failure. Closing releases epoll, signalfd and the listener, restores the old signal mask, and clears the state.

One step waits indefinitely in epoll, drains pending signal records, and accepts queued connections. Blocking signals and receiving them through signalfd integrates shutdown into the same event loop without a signal handler or global flag. The temporary allocator is reset after every wakeup. A malformed request or failed reply is logged and its connection closed, so that client cannot stop the daemon; epoll and signalfd errors terminate the loop.


`handle_clipboard` stores text and streamed blobs, classifies image MIME types, and saves the index after each successful capture. Empty or oversized payloads are ignored. Popup and quit events update the app state even when history is disabled.

`Daemon_Config` supplies the socket address, data directory, and capture switch. `Error` combines daemon, IPC, system, and allocation errors. On Linux, `data_dir` resolves an absolute `XDG_DATA_HOME` to `opaste` beneath it, otherwise uses `$HOME/.local/share/opaste`. The daemon opens history after listening, loads its index, ignores SIGPIPE while open, and registers the platform wait handle when capture starts. Backend failure leaves the event loop running without capture; the daemon continues to block indefinitely in epoll.




`data_dir`, `config_dir`, and `gnome_extension_dir` resolve XDG locations. `install_extension_files` atomically installs the embedded extension, `remove_extension_files` removes it, and `set_gnome_icon` manages the icon flag. `gnome_setup`, `gnome_remove`, and `gnome_icon` implement the CLI operations; `gnome_extensions_tool` invokes GNOME's management tool.

Capture tries data-control first. When the protocol is missing, the daemon checks for the installed GNOME bridge and logs the appropriate guidance; the bridge forwards copies over IPC.

GNOME setup writes the GSettings extension lists and turns on user extensions if they are disabled before the first relogin. Log out and back in once so GNOME Shell loads the extension.
