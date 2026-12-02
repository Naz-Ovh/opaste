# Submodules

Each submodule is its own repo with its own commit. Continue until every change is committed, then update the root last.

1. Find every submodule with changes inside it or a moved pointer, including nested ones. Inspect each one from inside. Never judge a submodule from its parent's diff.
2. Cover **all** changes in every repo, staged or not. The staged-only rule does not apply here. If the user named what to commit, cover only that, as in `REQUESTS.md`.
3. Follow Choose Commit Format in SKILL.md once per changed repo, using only its own changes. Each repo has its own kind and size.
4. A submodule that gets a commit, or whose pointer moved, adds one entry to its parent. Use this exact wording, where `<name>` is the submodule's folder name:
   - Single app: `chore: bump <name> submodule`
   - Monorepo: `chore(<name>): bump <name> submodule`
5. Never describe a submodule's inner changes in its parent's message.
6. A submodule with only a moved pointer gets no commit of its own, so a detached HEAD there is fine.

## Output

Return one block, run from the repo root: deepest submodule first, root last. Each repo lists its own changed files in `git add`, and each parent also adds the path of every changed submodule. Join everything with `&&`, so a failure stops the rest.

```bash
cd path/to/submodule && git add <files> && git commit -m "message" && cd ../../.. &&
git add <root files> path/to/submodule && git commit -m "root message"
```

- `cd` back with one `..` per folder in the path.
- If only the root changed, return only the last line.

Example:

```bash
cd tools/parser && git add src/a.ts src/b.ts && git commit -m "fix: handle empty input" && cd ../.. &&
git add README.md tools/parser && git commit -m "Document parser limits and update the parser" -m "The README did not say how the parser treats empty input, which is now handled.

- docs: describe parser input limits
- chore: bump parser submodule"
```
