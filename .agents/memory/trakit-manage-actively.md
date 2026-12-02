---
name: trakit-manage-actively
description: Keep the CLIP Trakit board live while working; create missing tasks; status changes need task.move (task.edit ignores status)
metadata:
  type: feedback
---

Manage the Trakit board (project CLIP) actively during work, using the `claude-code` actor and the `claude-opus-5-5` model:
- move a task to `doing` when work starts and to `review` when it is accepted;
- if the work has no card, create one with `task.create`, in the right phase and section (for example `p3`/`p3s3`).

API gotchas:
- `task.edit` changes only the title, description, priority, assignee and human_only. It silently ignores `status` but still bumps the version, and reports success.
- Change status with `{"op":"task.move","params":{"ref":"CLIP-12","status":"review"}}`.
- Batch several ops in one `trakit query` call.

**Why:** The user said: "don't forget the trakit. manage in progress, in review effectively with trakit... if task is not listed then list it." An earlier `task.edit` with a status left CLIP-12 stuck in backlog unnoticed.
**How to apply:** In every orchestrator run, update the cards at each worker launch and acceptance, alongside the run status file. See [[handover-prompts-spec-not-code]].
