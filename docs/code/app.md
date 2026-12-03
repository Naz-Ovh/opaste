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

GNOME setup adds the opaste path to `org.gnome.settings-daemon.plugins.media-keys` `custom-keybindings` and sets the relocatable custom-keybinding `command` to the executable path followed by `toggle`. `shortcut_command` builds that line for GLib's launcher: it wraps the path in single quotes when it has a character outside a plain set, and writes `%` as `%%`. For a new entry it also sets `name` to `opaste` and `binding` to `<Super>v`; on repeat setup it preserves the existing binding. When that binding is Super+V, setup removes both case variants from `org.gnome.shell.keybindings` `toggle-message-tray`. Removal deletes the path from the list, resets `name`, `command`, and `binding`, and adds `<Super>v` back to the notification list if neither case variant is present.

The toggle client forwards `XDG_ACTIVATION_TOKEN` in the Toggle payload. The daemon validates and stores the last token for the popup to consume. If the daemon is not running, the client starts the executable with the `daemon` argument and retries for up to two seconds.

GNOME setup atomically writes an autostart desktop entry under `$XDG_CONFIG_HOME/autostart`, falling back to `$HOME/.config/autostart`. The entry runs the absolute executable path with the `daemon` argument; GNOME removal deletes it.

The logo files in `design/logo/` are embedded at build time. `just gnome-extension` checks `gnome/extension.ts` and uses Rolldown to emit a minified `extension.js` and `metadata.json` into `build/gnome-extension/`. Odin embeds that pair for GNOME setup to install. The icon files `opaste-symbolic.svg` and `opaste.svg` go in the user's `icons/hicolor/scalable/apps/` directory. GNOME setup also installs a hidden `applications/opaste.desktop` entry whose name matches the popup's app ID and whose command runs `opaste toggle`. These paths use `$XDG_DATA_HOME` or `$HOME/.local/share`. GNOME removal deletes both theme icons and the desktop entry.

`write_file_atomic` writes a mode 0644 temporary file in the target folder, then renames it over the target. `write_file_if_changed` wraps it for every installed file (the extension files, the autostart entry, the app icon and the desktop entry): it skips the write when the file already holds the same bytes. `install_extension_files` returns a `Gnome_Setup_Result`: `Installed` when a file was new, `Updated` when an existing file changed, and `Unchanged` otherwise. `gnome_setup` passes it to the CLI, which prints the matching message. `desktop_exec_arg` encodes the executable path for both desktop entries. It wraps the path in double quotes when it has a space or another reserved character, escapes it following the Desktop Entry spec, and writes `%` as `%%`.

The daemon starts `opaste popup` with a socket pair as stdin and forwards the toggle's activation token in its environment. It monitors the child channel and process descriptor in epoll. Copy, pin, and delete messages identify entries by hash; the daemon applies each operation and saves the index. Captures and pin/delete changes prompt an index reload in the active child.

The child loads its own history and opens the GUI and text engine. It destroys the window, text state, and popup arena on hide. A child that copied an entry keeps its Wayland connection until clipboard ownership is lost. The daemon retains the channel and process descriptor for up to four serving children, reaps exits, and kills the oldest on overflow. Shutdown kills and reaps every remaining child.
