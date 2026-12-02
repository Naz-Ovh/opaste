# Code docs

Detailed explanations of how specific code works, too long for in-code comments.

Code comments stay short (one line, at most five for complex items, per [AGENTS.md](../../AGENTS.md)). When something needs more, write it here and point to it from the code.

## Conventions

- One file per package or subsystem, named after it: `store.md`, `ipc.md`, `platform-linux.md`.
- Start with a one-paragraph summary, then cover data layout, lifetimes, and error paths.
- Link to source as `src/<package>/<file>.odin`.
- Update the doc in the same commit as the code it describes.
