# Code docs

Detailed explanations of how specific code works, too long for in-code comments.

Code comments stay short (one line, at most five for complex items, per [AGENTS.md](../../AGENTS.md)). When something needs more, write it here and point to it from the code.

## Conventions

- One file per package or subsystem, named after it: `store.md`, `ipc.md`, `platform-linux.md`.
- Start with a one-paragraph summary, then cover data layout, lifetimes, and error paths.
- Link to source as `src/<package>/<file>.odin`.
- Update the doc in the same commit as the code it describes.

## Index

- [app.md](app.md): CLI commands, the daemon loop, GNOME setup, autostart, and the popup view.
- [store.md](store.md): clipboard history storage, search, pins, and disk spill.
- [ipc.md](ipc.md): the local socket protocol between the CLI and the daemon.
- [platform.md](platform.md): the OS clipboard interface and its Linux backend.
- [wayland.md](wayland.md): the Wayland wire-protocol client.
- [gui.md](gui.md): native windows, input, buffers, and clipboard serving (`src/gui`).
- [popup.md](popup.md): popup state, keys, and actions (`src/gui/popup`).
- [render.md](render.md): the software pixel renderer.
- [text.md](text.md): font matching, shaping, and glyph drawing.
- [xkb.md](xkb.md): keyboard keymaps and key translation.
