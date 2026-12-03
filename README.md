<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="design/social/readme-banner-dark.png">
    <img src="design/social/readme-banner-light.png" alt="opaste, clipboard manager" width="100%">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/Naz-Ovh/opaste/releases/latest"><img src="https://img.shields.io/github/v/release/Naz-Ovh/opaste?style=flat-square&color=e5a50a&labelColor=1a1a1a&label=release" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/Linux-Wayland-e5a50a?style=flat-square&labelColor=1a1a1a" alt="Linux, Wayland">
  <a href="https://odin-lang.org"><img src="https://img.shields.io/badge/written%20in-Odin-3882d2?style=flat-square&labelColor=1a1a1a" alt="Written in Odin"></a>
</p>

<p align="center"><b>A blazingly fast, lightweight clipboard manager for Wayland, written in Odin.</b></p>

A background daemon records your clipboard history. Press **Super+V** to open a centered, keyboard-driven popup where you can search, pin, delete, and copy entries.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/Naz-Ovh/opaste/main/install.sh | bash
```

The installer downloads the latest release for Linux x86-64 and asks where to put it: `/usr/bin/opaste`, or `~/.local/bin/opaste` without sudo. You need a Wayland session.

- **GNOME:** the installer runs `opaste gnome setup`. It installs a small capture extension, binds Super+V, and starts the daemon at login. Log out and back in once.
- **Sway, Hyprland, KWin, Niri, COSMIC:** start `opaste daemon` at login and bind a key to `opaste toggle`. For Sway: `bindsym $mod+v exec opaste toggle`.

Pass options after `bash -s --`. For example, `--user` installs to your home folder without asking, and a version installs that release:

```sh
curl -fsSL https://raw.githubusercontent.com/Naz-Ovh/opaste/main/install.sh | bash -s -- --user v0.1.1
```

## Usage

- **Super+V** opens the popup. Type to search, and use the arrow keys to move.
- **Enter** copies the selected entry; paste it with **Ctrl+V** in your app. **Esc** closes the popup.
- Pin and delete entries from the keyboard. Images show a thumbnail.

| Command | What it does |
| :--- | :--- |
| `opaste toggle` | Show or hide the popup, starting the daemon if needed |
| `opaste status` | Show whether the daemon is running and how many items it holds |
| `opaste quit` | Stop the daemon |
| `opaste gnome setup` | Install the GNOME extension, Super+V and autostart; safe to run again |
| `opaste gnome remove` | Remove all of the above |
| `opaste gnome icon on` / `off` | Show or hide the panel icon |

See the [popup guide](docs/feature/popup.md) and [GNOME capture](docs/feature/gnome.md) for details.

> **Status:** early release. Capture works on compositors with the data-control protocol, and on GNOME through a small Shell extension. See the [roadmap](docs/ARCHITECTURE.md#8-phased-roadmap).

## Goals

- **0% idle CPU.** The daemon sleeps in `epoll_wait` and never polls.
- **1–2 MB idle memory.** Popup memory is allocated on open and released on close.
- **Wayland only on Linux.** No X11 code, fallbacks, or dependencies.
- **Cross-platform core.** OS-specific code sits behind `_linux.odin` / `_windows.odin` / `_darwin.odin` files.

## Building from source

### Requirements

| Tool | Purpose | Notes |
| :--- | :--- | :--- |
| [Odin](https://odin-lang.org) `dev-2026-12+` | Compiler | Expected at `/usr/local/Odin`. |
| [just](https://github.com/casey/just) | Task runner | All build and check commands. |
| [Node.js](https://nodejs.org/) and npm | Build the GNOME extension with Rolldown | Node.js 22.12+ or 20.19+ on the 20.x line. |
| [lefthook](https://github.com/evilmartians/lefthook) | Git hooks | `go install github.com/evilmartians/lefthook/v2@latest` |
| [Trakit](https://trakit.naz.ovh) | Task board | The pre-commit hook snapshots the board. |
| `lld` | Release linker | Needed only by `just release` (`-lto:thin`). |
| `odinfmt` | Formatter | Ships with [ols](https://github.com/DanielGavin/ols). |
| `patchelf` | Release post-link step | `just release` removes `libm.so.6`, which the Odin linker always adds. It stops instead if opaste calls libm. Distro package `patchelf`. |

### Getting started

```sh
git clone https://github.com/Naz-Ovh/opaste.git && cd opaste
lefthook install   # enable the pre-commit hook (once per clone)
just check         # strict vet gate
just test          # unit tests
just run toggle    # build a debug binary and run a subcommand
```

### Commands

| Command | What it does |
| :--- | :--- |
| `just check` | Type-check `src/` and every package below it with every vet flag and warnings as errors. |
| `just test` | Run every package's `@(test)` procedures with the same flags; a leak or bad free fails the test. |
| `just fmt` | Format `src/` in place using `odinfmt.json`. |
| `just gnome-extension` | Type-check the GNOME extension and bundle it into `build/gnome-extension/`. |
| `just build` | Debug build to `build/opaste`, with leak tracking enabled. |
| `just run <args>` | Debug build, then run it. |
| `just release` | Size-optimized release build (`-o:size -lto:thin`), with `libm` removed from its library list. |
| `just size` | Release build, then print the binary size. |
| `just install` | Release build, then copy it to `~/.local/bin/opaste`. |
| `just clean` | Delete `build/`. |

If `odinfmt` is outside your `PATH`, run `ODINFMT=/path/to/odinfmt just fmt`. Set `PATCHELF` the same way for `just release`.

Edit `gnome/extension.ts` for GNOME changes. The Odin build embeds the minified `extension.js` and `metadata.json` from `build/gnome-extension/`. You can also pack that directory with `gnome-extensions pack build/gnome-extension`.

### Pre-commit hook

[lefthook.yml](lefthook.yml) runs three jobs in order and stops at the first failure:

1. `just check`
2. `just test`
3. `trakit export -p CLIP`, which writes the task board to `.agents/trakit/` as deterministic JSONL and stages it.

The board therefore travels with the code, and a commit's history shows how tasks moved alongside it.

### Project layout

```text
src/                 Odin sources (package main for now; packages split per the architecture)
docs/                Docs for people and agents
  ARCHITECTURE.md    System design, memory budgets, roadmap
  code/              How specific code works
  feature/           How specific features behave
.agents/             Agent-only material
  docs/              Odin rules and reference patterns
  skills/            Agent skills (also linked from .claude/skills)
  trakit/            Task board config and committed snapshots
AGENTS.md            Rules every coding agent must follow
justfile             Task runner
ols.json             Language server config (same vet flags as `just check`)
odinfmt.json         Formatter config
```

## Contributing

Read [AGENTS.md](AGENTS.md) first. It applies to people as well as agents. Every change must pass `just check` and `just test`, and the hook enforces both.
