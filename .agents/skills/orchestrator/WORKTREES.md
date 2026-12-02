# Worktrees

Use a worktree only for tasks that must run at the same time and share files. Running them one after another is simpler, so do that unless the user wants speed.

- **Not for uncommitted work.** A worktree starts from the last commit, without the user's uncommitted changes. If the task needs them, run it in the main folder instead.
- **Place:** one worktree per task, in the run folder (see `TRACKING.md`), never in or next to the project, with no branch (detached at the last commit). Submodules and installed dependencies are not copied, so prepare what its checks need.
- **Prompt:** the folder in `Context` and `Rules` is the worktree, not the project.
- **Review** inside the worktree first. Accept it there before you bring it over.
- **Bring it over** by applying its diff, new and deleted files included, to the main folder, one task at a time. Do not commit to do this. Run the checks after each one.
- **Conflicts:** do not resolve them yourself. Give a worker a task with both diffs and the result you want.
- **Clean up** only worktrees you created, through git so it forgets them too, and only after their changes are in the main folder. Keep one that failed, and tell the user its path.
