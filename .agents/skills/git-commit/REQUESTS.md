# Requests

Do what the user asked. Rules combine: `only authentication and push` narrows, commits, and pushes.

## What to commit

- **A specific feature, path, or kind of change:** inspect the changes and pick only the files that belong to it, staged or not. Choose the type, format, and size from those files alone.
- **Specific submodules:** commit only those, as in `SUBMODULES.md`. The root commit holds **only** their pointers.
- **No submodules:** ignore every submodule and its pointer. Treat the repo as if it had none.
- **No match:** say so and stop.

A narrowed commit (a feature, path, kind of change, or specific submodules) always lists its files twice, so nothing else gets in:

```bash
git add <files> && git commit -m "message" -- <files>
```

- Paths are relative to the repo being committed. Quote paths that contain spaces.
- For a rename, list both the old and the new path.
- A deleted or renamed-away path that is already staged goes only after `--`, not in `git add`. If nothing is left to add, drop `git add`.
- If a file mixes the request with other changes, include the whole file and name it in one line after the command or in the reply.

## Whether to run it

- **Nothing said:** give the command. Do not run it.
- **Do it**, or similar: run it. This never means push.
- **Push:** run it, then push. This includes do it.

When you run it:

1. If the command has no `git add` and nothing is staged, stage the covered files first.
2. If a command fails, stop and report it in the reply. Never skip hooks, amend, or force push.
3. Push only after every commit succeeds. Push submodules first, deepest first, then root with `git push --recurse-submodules=check`. If a branch has no upstream, use `git push -u origin <branch>`.
4. Never push a detached HEAD, unless the user names the branch to push to. Do not push its parent repos either.

## Reply after running

Reply with only the result, in plain markdown. **Never use a code block, a heading, or a quote here**, and do not print the command: a `bash` block means the user still has to run it.

Start with the one line that matches the result:

- Committed: ✅ **Committed** · `<hash>` on `<branch>` · not pushed
- Pushed: 🚀 **Committed and pushed** · `<hash>` to `<remote>/<branch>`
- Push failed: ⚠️ **Committed, push failed** · `<hash>` on `<branch>`
- Some commits failed: ⚠️ **Partly committed** · `<done>` of `<total>` repos
- Nothing committed: ❌ **Not committed**

Then a blank line and the message:

- **Small commit:** one list item, such as `- fix(web): reject expired sessions`.
- **Big commit:** the subject in bold, a blank line, then its typed list. Leave out the paragraph.
- **Submodules:** replace the hash and branch in the first line with the repo count, such as ✅ **Committed** · 2 repos · not pushed. Then one list item per repo in commit order, with the repo path, hash, and subject.
- **Failure:** end with a list item `- Reason: <short reason>`. With nothing committed, list only the reason.
- **Mixed file:** end with a list item `- Mixed file: <path>`.

Example of a big commit:

✅ **Committed** · `a1b2c3d` on `main` · not pushed

**Add passkey sign-in**

- feat(server): add passkey registration and login endpoints
- feat(web): add a passkey button to the sign-in page
