# Worker Prompt

The worker has **no memory of this chat**. Think for it, so it only has to execute, on medium effort if you can set that. Use these sections in this order, and leave out only what would be empty.

````text
# T1: <task title>

You are the worker. The design is decided, so follow this prompt exactly and do not redesign, refactor, or add anything. If something here does not match the code, or a decision is missing, do not guess: finish what is safe, then report it.

## Goal
<What must be true when this is done, and why.>

## Context
<Project folder, stack and versions, how the parts connect, and short excerpts of the code that matters, with paths.>

## Files
- change `<path>`: <what changes>
- create `<path>`: <what it holds>
- read only `<path>`: <the pattern to copy>

Touch no other file. Other workers may be editing the rest.

## Steps
1. <One exact action: the file, the function, the signature, and the behavior. Include code where the shape matters.>

## Avoid
- <A mistake a fast model is likely to make here, and what to do instead.>

## Check
- Run `<exact command>` and expect <result>.

If a check fails because of your change, fix it. If it still fails after two tries, stop and report it. Never weaken a test or a type to make a check pass.

## Rules
- Work only in `<folder>`. Keep the existing uncommitted changes.
- Do not commit, push, install dependencies, or start other agents, unless a step says so.
- Leave no extra files: no notes, logs, backups, or test scripts. Use the OS temp folder for those and delete them.

## Report
Your last message must be only this, filled in, under 30 lines:

=== WORKER REPORT T1 R1 ===
Status: done | partial | blocked
Summary: <one or two sentences>
Files: <each path and what changed>
Checks: <each command, pass or fail, and the last lines if it failed>
Differences from the prompt: <each one and why, or none>
Problems: <anything wrong or unfinished, or none>
Questions: <what you need answered, or none>
=== END REPORT ===
````

- **Exact beats long.** Give signatures, types, and real excerpts. Never write a path, name, or command you have not seen.
- **One way only.** Never offer options. Never write "if needed", "consider", or "etc".
- **Write `Avoid` for this task:** an API from an older version, a copy of an existing helper, a missing caller, an invented import, a skipped edge case.
- **Checks fit the task.** While others are working, use checks that cover only these files. Save whole-project checks for the end.
- **Dependencies** are installed by one task that runs alone, before the tasks that need them.
- **No secrets.** The prompt may go to another provider. Name the variable, never its value.
