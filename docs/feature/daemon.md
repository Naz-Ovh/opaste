# Daemon commands

Run `opaste daemon` to start the foreground background-service process. It listens at `$XDG_RUNTIME_DIR/opaste.sock`. Run `opaste toggle` to start the daemon if needed and change the tracked popup visibility, `opaste status` to display the PID, visibility and item count, or `opaste quit` to stop it. The popup itself is not implemented yet. The item count reflects saved clipboard history.

Only one daemon can listen at the socket. Starting another reports `opaste: daemon is already running`. A client other than `toggle` without a daemon reports `opaste: daemon is not running`; an unset or empty runtime directory reports `opaste: XDG_RUNTIME_DIR is not set`. These and other command errors exit 1. Invalid arguments print usage and exit 2; successful commands exit 0. Other errors identify the command and error.

SIGINT and SIGTERM stop the daemon and remove the socket, as does `quit`. See the [app code documentation](../code/app.md) for implementation details.


History lives in `$XDG_DATA_HOME/opaste` when `XDG_DATA_HOME` is absolute and non-empty, otherwise in `$HOME/.local/share/opaste`. The index is `index.bin` and spilled payloads are in `blobs/`. The daemon listens before opening history, so a second daemon never touches the history files. It saves the index after each captured item.

Capture starts with the daemon. If the backend is unavailable, it logs `opaste: clipboard capture unavailable: <error>` and continues without capture. If capture stops later, it logs `opaste: clipboard capture stopped: <error>` and continues without capture. A failed item logs `opaste: dropped clipboard item: <error>`. An unreadable index logs `opaste: history index unreadable, starting empty: <error>`. A history initialization failure logs `opaste: cannot open history in <data directory>: <error>` and stops startup.


## GNOME

See [GNOME capture](gnome.md) for setup. The daemon logs `opaste: clipboard capture through the opaste GNOME extension` when the extension is installed, or `opaste: clipboard capture unavailable: Protocol_Missing; on GNOME run 'opaste gnome setup', then log out and back in` otherwise.

GNOME setup installs a login autostart entry so the daemon starts when the user logs in. The toggle command also starts it on demand and forwards the shortcut’s activation token for popup focus.
