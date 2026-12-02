# Review

A report is a claim, not proof. Review every task, and accept none on its word.

1. Read the **real diff** of the task's files since it started, new files included. Leave out changes the user already had.
2. Look for changes outside its file list. Someone else may own them: check the other tasks and ask the user before you undo anything.
3. Run its checks yourself, or read their real output. Do not trust a reported pass.
4. Compare with the prompt: every step done, nothing added, edge cases and callers handled, no test or type weakened, no stray file left behind.
5. Answer the worker's questions from the project. Ask the user only what the project cannot answer, and keep the other workers going.

A finding is something that breaks the goal, the checks, the rules, or a caller. Taste is not a finding. If your prompt caused the problem, correct the prompt and do not count the round.

## Next step

- **No findings:** accept it and start the tasks that were waiting for it.
- **Findings after R1 or R2:** send a fix prompt to the **same worker session** as the next round.
- **Findings after R3:** give a **stronger model** a new full prompt once. Say what the code looks like now, and what was tried and failed.
- **Findings from the stronger model:** stop that task and ask the user. Show what fails and the choices. Never finish it yourself.

A fix prompt contains only the fixes:

```text
# T1 R2: fixes

Fix only these. Keep everything else as it is.

1. `<path>`, <function>: <what is wrong>. Expected: <exact behavior>. Do: <exact change>.

Check: run `<exact command>` and expect <result>.
Report with the same block as before, as `=== WORKER REPORT T1 R2 ===`.
```

If two tasks show the same mistake, add it to `Avoid` in every prompt you have not sent yet.
