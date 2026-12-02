# App and daemon

The [app package](../../src/app/app.odin) holds the daemon's popup visibility and quit state. Both start false. Status contains the supplied PID, visibility, and an item count of zero until the store is wired.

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
