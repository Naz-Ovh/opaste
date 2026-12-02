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

A single compiled binary serves two roles. This design avoids polling and works across every Wayland compositor.

1. **Daemon (`opaste daemon`):**
   Runs silently in the background. It holds the clipboard history store, watches clipboard changes, and listens on a Unix domain socket (`$XDG_RUNTIME_DIR/opaste.sock`).
2. **Trigger (`opaste toggle`):**
   A short-lived command bound to your desktop shortcut (such as `Super+V`). It sends a single command byte to `$XDG_RUNTIME_DIR/opaste.sock` and exits in under 1 ms.

The daemon wakes from `epoll_wait`, builds the centered popup, handles keyboard input, copies the selected entry back to the clipboard, and tears down the popup UI.

```text
Shortcut (Super+V)
   └─► opaste toggle ─► Unix Socket ($XDG_RUNTIME_DIR/opaste.sock)
                           │
                           ▼ (wakes epoll_wait from 0% CPU sleep)
                      opaste daemon
                      ├── store (compact #soa metadata + handle_map)
                      ├── platform (Wayland clipboard + IPC)
                      └── ui (lazy wl_shm popup; destroyed on hide)
```

---

## 3. Linux Wayland Strategy (GNOME vs. Standard Compositors)

Wayland compositors fall into two groups for background clipboard access and centered overlays. Our Linux backend supports both behind one clean `platform` interface, with zero X11.

### A. Standard Wayland Compositors (KWin, Hyprland, Sway, Niri, COSMIC)
- **Clipboard monitoring:** Bind `ext-data-control-v1` (modern standard) with automatic fallback to `zwlr-data-control-v1`.
- **Centered popup:** Use `zwlr-layer-shell-v1` on the overlay layer with exclusive keyboard focus and centered margins.

### B. GNOME Wayland (Mutter, e.g., Ubuntu GNOME)
- **Protocol limitation:** GNOME's Mutter intentionally omits both `ext-data-control-v1` and `zwlr-layer-shell-v1` for focus-security reasons.
- **Zero-X11 solution:** Pair the Odin daemon with a tiny, optional GNOME Shell extension bridge (~50 lines of JS). The bridge listens to `Meta.Selection` (`owner-changed`) and forwards clipboard updates and shortcut toggles over `$XDG_RUNTIME_DIR/opaste.sock`.
- **Centered popup:** Use a standard `xdg-shell` toplevel window sized and focused as a centered dialog.

Both adapters emit the exact same OS-agnostic `Clipboard_Event` union into the core application loop.

---

## 4. Popup Rendering & Why Pure `wl_shm`

Loading OpenGL, Vulkan, or Mesa graphics drivers inside the daemon process typically adds **40–80 MB of resident RSS** that cannot be fully reclaimed. That breaks the 1–2 MB idle budget.

To stay within 1–2 MB idle RSS, the popup uses pure CPU software rendering:

- **Pixel buffer:** Create an anonymous shared-memory buffer with `linux.memfd_create` + `linux.mmap` and attach it via `wl_shm_pool`.
- **Drawing & fonts:** Draw clean flat UI primitives directly into the pixel slice, and rasterize glyphs with `vendor:stb/truetype` (included with Odin).
- **Keyboard decoding:** Load `libxkbcommon.so.0` dynamically via `core:dynlib` to map Wayland keycodes to UTF-8 and navigation keys.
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
│   ├── platform_linux.odin # epoll loop + Wayland data-control / GNOME bridge
│   └── wayland_linux.odin  # Isolated libwayland-client & xkbcommon FFI bindings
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

## 7. Dependencies & Open Decisions

Per project rules, no external dependency is installed without user approval.

- **Included with Odin (zero installs):** `core:sys/linux`, `core:mem/virtual`, `core:container/*`, `core:hash/xxhash`, `core:os`, `core:io`, `core:dynlib`, `vendor:stb/truetype`.
- **Linux runtime libraries (already present on Wayland systems):** Loaded dynamically via `core:dynlib` (`libwayland-client.so.0`, `libxkbcommon.so.0`), avoiding mandatory `-dev` header packages.

### Decisions to Confirm Before Phase 1
1. **Wayland transport:** Load `libwayland-client.so.0` via `core:dynlib` (standard, minimal code) vs. pure Odin Wayland wire protocol directly over the Unix socket (zero C libraries, more protocol code).
2. **GNOME bridge:** Include the optional ~50-line GNOME Shell extension under `contrib/gnome-extension/` so Ubuntu GNOME works natively without X11.

---

## 8. Phased Roadmap

1. **Phase 1 — Core Store (`src/store/`):** `handle_map` + `#soa` metadata, `xxhash` deduplication, fuzzy filter, disk spill, atomic persistence, and zero-leak `@(test)` coverage.
2. **Phase 2 — IPC & Idle Daemon (`src/ipc/`, `src/main.odin`):** `epoll_wait` daemon + `opaste toggle` CLI proving `0%` idle CPU and `<2 MB` idle RSS.
3. **Phase 3 — Linux Wayland Capture (`src/platform/`):** `ext-data-control-v1` / `zwlr-data-control-v1` backend plus the optional GNOME Shell bridge.
4. **Phase 4 — Lazy Centered Popup (`src/ui/`):** `wl_shm` software renderer, `stb/truetype` text, `xkbcommon` keyboard navigation, and verified post-hide RSS decommit.
