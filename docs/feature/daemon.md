# Daemon commands

Run `opaste daemon` to start the foreground background-service process. It listens at `$XDG_RUNTIME_DIR/opaste.sock`. Run `opaste toggle` to change the tracked popup visibility, `opaste status` to display the PID, visibility and item count, or `opaste quit` to stop it. The popup itself and clipboard capture are not implemented yet; the item count is zero.

Only one daemon can listen at the socket. Starting another reports `opaste: daemon is already running`. A client without a daemon reports `opaste: daemon is not running`; an unset or empty runtime directory reports `opaste: XDG_RUNTIME_DIR is not set`. These and other command errors exit 1. Invalid arguments print usage and exit 2; successful commands exit 0. Other errors identify the command and error.

SIGINT and SIGTERM stop the daemon and remove the socket, as does `quit`. See the [app code documentation](../code/app.md) for implementation details.
