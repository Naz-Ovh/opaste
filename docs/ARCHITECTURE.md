# Architecture — opaste

This document defines the system architecture for an ultra-lightweight, Wayland-first clipboard manager written in Odin (`dev-2026-12+`).

---

## 1. Core Goals & Hard Budgets

- **Idle CPU:** `0%`. The background daemon sleeps inside blocking OS event calls (`epoll_wait` with `-1` timeout on Linux). Never poll or sleep-loop.
- **Idle Memory (RSS):** `1–2 MB`. Keep resident state compact. Allocate popup UI memory lazily on activation, and decommit it immediately on hide.
- **Linux Display Server:** **Wayland only**. Never add X11 code, X11 fallbacks, or X11 dependencies.
- **Cross-Platform Ready:** Keep core logic OS-agnostic. Isolate platform backends behind thin procedural interfaces using `_linux.odin`, `_windows.odin`, and `_darwin.odin` suffixes.
- **User Experience:** A global shortcut opens a centered, keyboard-driven popup to search, navigate, pin, delete, and paste clipboard items.

---

## 2. Process Model

A single compiled binary serves three roles. The daemon watches clipboard changes and listens on `$XDG_RUNTIME_DIR/opaste.sock`. The short-lived `opaste toggle` command sends a request to it. The daemon starts `opaste popup` as a child for each opening and passes the activation token in its environment.

The daemon and child communicate over a framed Unix socket pair. The child reads the history index, renders the window, and sends copy, pin, delete, and hidden events to the daemon. The daemon applies history changes, saves the index, and asks the child to reload it. A process descriptor in the daemon's epoll set reports each child exit for reaping.

On copy, the child destroys the window and retains its Wayland connection until it loses clipboard ownership. The daemon can start another popup while an older child serves a selection; it tracks up to four such children and terminates the oldest on overflow. The daemon terminates and reaps all children on shutdown.
---

## 3. Linux Wayland Strategy (GNOME vs. Standard Compositors)

Wayland compositors fall into two groups for background clipboard access and centered overlays. Our Linux backend supports both behind one clean `platform` interface, with zero X11.

### A. Standard Wayland Compositors (KWin, Hyprland, Sway, Niri, COSMIC)
- **Clipboard monitoring:** Bind `ext-data-control-v1` (modern standard) with automatic fallback to `zwlr-data-control-v1`.
- **Centered popup:** Use `zwlr-layer-shell-v1` on the overlay layer with exclusive keyboard focus and centered margins.

### B. GNOME Wayland (Mutter, e.g., Ubuntu GNOME)
- **Protocol limitation:** GNOME's Mutter intentionally omits both `ext-data-control-v1` and `zwlr-layer-shell-v1` for focus-security reasons.
- **GNOME bridge:** A tiny opaste Shell extension forwards copies with an optional panel icon. See [GNOME capture](feature/gnome.md).
- **Centered popup:** Use a standard `xdg-shell` toplevel window. Mutter centers and focuses new windows, and a popup child creates the window fresh on every open.
- **The extension is a copy bridge only.** Nothing else relies on it: the popup, focus, shortcut and clipboard ownership all work without it, and opaste must stay fully functional if it is missing. It may at most add optional extras, such as the panel icon.

Both adapters emit the exact same OS-agnostic `Clipboard_Event` union into the core application loop.

---

## 4. Popup Rendering & Why Pure `wl_shm`

Loading OpenGL, Vulkan, or Mesa graphics drivers inside the daemon process typically adds **40–80 MB of resident RSS** that cannot be fully reclaimed. That breaks the 1–2 MB idle budget.

To stay within 1–2 MB idle RSS, the popup uses pure CPU software rendering:

- **Pixel buffer:** Create an anonymous shared-memory buffer with `linux.memfd_create` + `linux.mmap` and attach it via `wl_shm_pool`.
- **Drawing:** Draw clean flat UI primitives directly into the pixel slice. PNG thumbnails decode with `core:image/png`.
- **Fonts:** fontconfig (`libfontconfig.so.1`) supplies the font fallback list, HarfBuzz (`libharfbuzz.so.0`) shapes each font run, and FreeType (`libfreetype.so.6`) rasterizes grayscale glyphs and color emoji.
- **Keyboard decoding:** The compositor sends the user's XKB keymap. `libxkbcommon.so.0` maps keycodes to keysyms and UTF-8 for any layout.
- **Lazy libraries:** The popup child loads the keyboard and font libraries with `core:dynlib`; the daemon does not load them.
- **HiDPI:** Use `wp_fractional_scale_v1` with `wp_viewporter` to render at the real pixel size on scaled displays.
- **Clipboard:** Enter sets the selection through the child's `wl_data_device`. The child keeps its connection and data source after the popup closes, so the entry stays pasteable. No auto-paste: Wayland forbids typing into other apps.
- **Complete teardown on hide:** On `Esc`, `Enter`, or focus loss, destroy the Wayland surface and SHM buffer, call `linux.munmap` + `linux.close`, and call `vmem.arena_destroy` on the popup arena. Resident memory drops straight back to idle levels.

---

## 5. Memory & Storage Architecture

Memory is strictly separated by lifetime:

| Lifetime | Allocator | Contents | Cleanup |
| :--- | :--- | :--- | :--- |
| **Daemon lifetime** | Growing `vmem.Arena` + `handle_map` | `#soa` item metadata, dedup hashes, small text items | Destroyed on process exit |
| **Per-event / frame** | `context.temp_allocator` | Temporary strings, filter matches, path joins | `free_all` every loop tick |
| **Popup open** | Self-bootstrapped `Popup_UI` `vmem.Arena` | Layout state, glyph cache, filtered row indices | `vmem.arena_destroy` on hide |
| **Popup pixels** | `memfd_create` + `mmap` | Wayland `wl_shm` ARGB8888 surface buffer | `munmap` + `close` on hide |

### Deduplication & Disk Spill
- **Fast deduplication:** Hash every incoming payload with `xxhash.XXH3_64`. Matching entries move to the front instead of duplicating memory.
- **Bounded RAM:** Small UTF-8 text entries (up to 8 KB, capped at 200 items) live in compact memory (~1 MB ceiling).
- **Lazy disk spill:** Payloads larger than 8 KB (such as screenshots or large text dumps) stream through a 16 KB stack buffer (`core:io`) to `$XDG_DATA_HOME/opaste/blobs/<hash>` and load only when pasted or previewed.
- **Atomic persistence:** Save the history index using `os.create_temp_file`, write, close, and `os.rename` so crashes never corrupt stored history.

---

## 6. Flat Package Layout

Keep packages flat, single-purpose, and within the 300–500 line file size sweet spot:

```text
src/
├── main.odin               # CLI entry (daemon / toggle), debug Tracking_Allocator
├── app/
│   └── app.odin            # Main event loop wiring platform, store, and ui
├── store/
│   ├── store.odin          # History ring, handle_map, #soa metadata, xxhash dedup
│   ├── filter.odin         # Subsequence / fuzzy search over metadata
│   ├── spill.odin          # Streams payloads over 8 KB to blob files; lazy load
│   └── persist.odin        # Crash-safe atomic index load/save
├── platform/
│   ├── platform.odin       # OS-agnostic Clipboard_Event union & Backend interface
│   └── platform_linux.odin # Wayland data-control backend
├── wayland/
│   ├── wire.odin           # OS-free Wayland wire encoding and decoding
│   └── connection_linux.odin # Socket, SCM_RIGHTS fd passing, ids, events
├── ipc/
│   ├── ipc.odin            # Minimal binary IPC message definitions
│   └── ipc_linux.odin      # Unix socket ($XDG_RUNTIME_DIR/opaste.sock) server/client
└── ui/
    ├── state.odin          # OS-agnostic keyboard navigation & selection state
    ├── render.odin         # Software 2D pixel renderer + stb/truetype glyphs
    └── popup_linux.odin    # Lazy wl_shm + layer-shell / xdg-shell lifecycle
```

Future Windows (`*_windows.odin`) and macOS (`*_darwin.odin`) backends drop into `platform/`, `ipc/`, and `ui/` without changing `store/` or `app/`.

---

## 7. Dependencies & Design

Per project rules, no external dependency is installed without user approval.

- **Included with Odin (zero installs):** `core:sys/linux`, `core:mem/virtual`, `core:container/*`, `core:hash/xxhash`, `core:os`, `core:io`, `core:dynlib`, `core:image/png`.
- **System libraries loaded on popup open:** `libxkbcommon.so.0`, `libfontconfig.so.1`, `libfreetype.so.6`, `libharfbuzz.so.0`. All are present on every GNOME and KDE system.

### Design
1. **Wayland transport:** The daemon speaks the Wayland wire protocol in pure Odin (`src/wayland/`, see `docs/code/wayland.md`). It does not load libwayland-client or libffi, which gives the lowest RSS and a single fd in `epoll`. The popup's keyboard and font libraries load with `core:dynlib` only while it is open.

2. **GNOME:** The tiny bridge extension forwards copies and offers an optional icon; nothing else relies on it. See [GNOME capture](feature/gnome.md).
3. **Popup (Phase 4):** A native Odin window opened with Super+V (bound by `opaste gnome setup` on GNOME). Enter copies the entry; the user pastes with Ctrl+V. See [Popup](feature/popup.md).
4. **Setup:** opaste performs every setup step itself. The only manual step is one logout after the first GNOME setup.

---

## 8. Phased Roadmap

1. **Phase 1 — Core Store (`src/store/`):** `handle_map` + `#soa` metadata, `xxhash` deduplication, fuzzy filter, disk spill, atomic persistence, and zero-leak `@(test)` coverage.
2. **Phase 2 — IPC & Idle Daemon (`src/ipc/`, `src/main.odin`):** `epoll_wait` daemon + `opaste toggle` CLI proving `0%` idle CPU and `<2 MB` idle RSS.
3. **Phase 3 — Linux Wayland Capture (`src/platform/`):** Data-control backend and GNOME bridge extension with an optional icon.
4. **Phase 4 — Lazy Centered Popup (`src/gui/`):** `wl_shm` software renderer, FreeType + HarfBuzz text, `xkbcommon` keyboard input, fractional scaling, and a short-lived child process for popup resources.

