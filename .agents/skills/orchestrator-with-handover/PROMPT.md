# Handover Prompt

The prompt must work in any coding agent, alone. Never refer to this chat, to another prompt, or to "the plan".

Use these sections in this order. Leave out a section only if it would be empty. Wrap the whole prompt in a fence longer than any fence inside it, so it copies as one block.

````text
# T1: <task title>

You are the worker. The design is decided, so follow this prompt exactly and do not redesign, refactor, or add anything. If something here does not match the code, or a decision is missing, do not guess: finish what is safe, then report it.

## Goal
<What must be true when this is done, and why. Two or three sentences.>

## Context
<Only what the worker needs: stack and versions, project folder, how the parts connect, and the existing code that matters, pasted as short excerpts with paths.>

## Files
- change `<path>`: <what changes>
- create `<path>`: <what it holds>
- read only `<path>`: <the pattern to copy>

Touch no other file.

## Steps
1. <One exact action: the file, the function, the signature, and the behavior. Include code where the shape matters.>

## Avoid
- <A mistake a fast model is likely to make here, and what to do instead.>

## Check
- Run `<exact command>` and expect <result>.
- <Behavior to confirm, with the input and the expected output.>

If a check fails because of your change, fix it. If it still fails after two tries, stop and report it. Never weaken a test or a type to make a check pass.

## Rules
- Work only in this folder. Keep the existing uncommitted changes.
- Do not commit, push, install dependencies, or start other agents, unless a step says so.
- Leave no extra files: no notes, logs, backups, or test scripts. Use the OS temp folder for those and delete them.

## Report
When you finish or get stuck, reply with only this block, filled in, in one code block, so it can be handed back to the boss:

```text
=== WORKER REPORT T1 R1 ===
Status: done | partial | blocked
Summary: <one or two sentences>
Files:
- <path>: <what changed>
Checks:
- <command>: <pass or fail, and the last lines of output if it failed>
Differences from the prompt: <each one and why, or none>
Problems: <anything wrong, unexpected, or unfinished, or none>
Questions: <what you need answered, or none>
=== END REPORT ===
```
````

## What makes it work

- **Exact beats long.** Give signatures, types, and real excerpts, not advice such as "handle errors properly".
- **One way only.** Never offer options. Never write "if needed", "consider", or "etc".
- **Write `Avoid` for this task.** Think about what would go wrong: an API from an older version, a hand-written copy of an existing helper, a missing caller, an invented import, a wrong path alias, a skipped edge case.
- **Every step is checked.** Use commands that exist in the project. If there are none, describe what to look at.
- **No secrets.** The prompt goes to another provider, so never paste keys, tokens, or personal data. Name the variable instead.
