---
name: git-commit
description: Generate a git commit message and ready-to-run git commit command from the actual staged/working diff. Use whenever the user asks for a commit message, commit command, "/git-commit", or "commit this". Follows what the user adds, such as a specific feature, specific submodules, "no submodules", "do it", or "and push". Supports small one-line commits, big commits with a typed change list, single-app repos, monorepo scopes, and git submodules committed separately before the root repo.
---

# Inspect the Changes

Find the changes your own way, with read-only tools, in **one call** if you can. User instructions override these rules.

- If anything is staged, cover **only** staged changes. Otherwise cover everything: modified, deleted, renamed, and untracked.
- Read the real diff of every covered file and the full text of new files. Never guess from file names.
- Skip the contents of lockfiles, generated, and binary files.
- Note the changed line counts and the repo structure: workspace config, manifests, app and package folders.
- Look further only if output is cut or a change is unclear.
- If the repo has submodules, read `SUBMODULES.md`, unless the user said no submodules.
- If the user named what to commit, or said no submodules, do it, or push, read `REQUESTS.md`.
- **Detached HEAD** in a repo you would commit to: reply only with ❌ **Not committed** and a list item `- Reason: <repo> is on a detached HEAD`, then stop. Give no command. Continue only if the user explicitly says to commit the detached HEAD.
- If nothing changed, say so and stop.

# Choose Commit Format

Group the changes into entries. An entry is one purpose that could be committed alone.

- Every covered file belongs to an entry. Tests, docs, callers, config, and dependencies join the change they support.
- One feature with its own behavior in several scopes is one entry per scope. One edit repeated across scopes is one entry, scope `repo`.
- Drop typo, whitespace, and comment edits if another entry remains.

Give each entry a type. Go top to bottom; the **first match** wins. Use no other type.

1. `revert`: undoes an earlier commit
2. `docs`: only documentation or comments (prompts and `SKILL.md` are code, not docs)
3. `test`: only tests
4. `ci`: only CI/CD config
5. `build`: only dependencies or build config
6. `style`: only code formatting (CSS and UI changes are never `style`)
7. `fix`: the diff shows the old behavior was wrong
8. `perf`: same behavior, faster or lighter
9. `feat`: adds, changes, or removes behavior a user or caller can notice
10. `refactor`: same behavior, different code
11. `chore`: anything else

Then choose the format:

- **Monorepo**, built to hold several apps or packages even if it has only one now: always `type(scope)`. Scope is the app or package folder name, or `repo` for files outside all of them.
- **Single app:** always `type`, never a scope.
- **Big change:** 2+ entries, a breaking change, a data migration, or over 300 changed lines (skip tests, lockfiles, generated files, renames, and one edit repeated). Read `BIG.md` and follow it.
- **Small change:** anything else. Read `SMALL.md` and follow it.

Return only the command in a `bash` code block. By default it is `git commit` with no `git add`, and you do not run it; only `SUBMODULES.md` and `REQUESTS.md` change that. If you run it, use the reply in `REQUESTS.md` instead of a code block. Never use `"`, `` ` ``, `$`, `\`, or `!` inside a message. Use imperative mood, with no final period in subjects and list items. No AI co-author lines.

!important: even though skill define what to do, but you should listen to user carefully what does it say, if anything wrong could happens then ask them.
