# Tracking

Keep everything you create for a run in one **run folder outside the project**. Never put a status, prompt, log, board, or worktree in the project or next to it, and never edit `.gitignore` or the repo's exclude file for this.

Make the run folder `orchestrator/<project name>-<date and time>` inside the user's app data folder:

- **Windows:** `%LOCALAPPDATA%`
- **macOS:** `~/Library/Application Support`
- **Linux:** `$XDG_STATE_HOME`, or `~/.local/state` if it is not set

If you cannot write there, use the OS temp folder. Tell the user the full path once, when the run starts.

Before you create it, look for earlier runs whose `project` is this exact path, in both places. If one is not `done`, ask the user whether to continue it or start over. Delete earlier runs that are `done`, unless they still hold a worktree. Never touch another project's runs.

## Status file

Write `status.js` in the run folder: one assignment, strict JSON after the `=`. It is your memory, so read it again if you lose track or your context was shortened.

```js
window.ORCHESTRATOR = {
  "title": "Passkey login",
  "project": "/home/me/my-app",
  "state": "running",
  "updatedAt": "2026-12-02T10:04:00Z",
  "boss": { "model": "Opus", "doing": "Reviewing T1" },
  "tasks": [
    {
      "id": "T1", "title": "Add passkey table", "worker": "codex", "model": "flash",
      "state": "reviewing", "round": 1, "after": [], "session": "abc123",
      "startedAt": "2026-12-02T10:00:00Z", "endedAt": null, "note": "Migration written"
    }
  ],
  "events": [{ "at": "2026-12-02T10:04:00Z", "text": "T1 reported done" }]
};
```

- Run `state`: `planning`, `running`, `done`, `partial`, or `failed`.
- Task `state`: `queued`, `working`, `reviewing`, `fixing`, `done`, `blocked`, or `failed`. Use no other value.
- `done` means **you accepted it**, not that the worker said so.
- Times are real UTC times, never made up. `note` and `doing` are one short line. Keep the last 30 events.
- Update it at every change: a worker starts or reports, a review starts or ends, a task is accepted or blocked. One write per moment.
- No secrets, and no code or logs.

## Live board

Only if the user asks to watch, or for a UI. Do not design one, because the board is ready:

1. Copy `board.html` from this skill's folder to the run folder, unchanged, by copying the file. Never retype it, which would waste tokens.
2. Open it in the user's default browser, or give the full path if you cannot.
3. Keep writing `status.js`. The board reads it every two seconds, with no server and nothing to install.

If the browser cannot open the file, such as on a remote machine or with a sandboxed browser, serve only `board.html` and `status.js` on localhost and give the address. Stop that server when the run ends. The board shows when the status was last updated, so never edit times to look busy.

When the run ends, set the final state and leave the run folder, so the board stays readable. The next run in this project cleans it up.
