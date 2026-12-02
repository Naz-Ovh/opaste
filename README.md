# opaste

An ultra-lightweight, Wayland-first clipboard manager written in Odin.

A background daemon records your clipboard history. A global shortcut opens a centered, keyboard-driven popup where you can search, pin, delete, and paste entries.

> **Status:** pre-alpha. The clipboard store (Phase 1) and IPC daemon (Phase 2: `daemon`, `toggle`, `quit`, `status`) exist; Wayland capture (Phase 3) is next. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#8-phased-roadmap).

## Goals

- **0% idle CPU.** The daemon sleeps in `epoll_wait` and never polls.
- **1–2 MB idle memory.** Popup memory is allocated on open and released on close.
- **Wayland only on Linux.** No X11 code, fallbacks, or dependencies.
- **Cross-platform core.** OS-specific code sits behind `_linux.odin` / `_windows.odin` / `_darwin.odin` files.

## Requirements

| Tool | Purpose | Notes |
| :--- | :--- | :--- |
| [Odin](https://odin-lang.org) `dev-2026-12+` | Compiler | Expected at `/usr/local/Odin`. |
| [just](https://github.com/casey/just) | Task runner | All build and check commands. |
| [lefthook](https://github.com/evilmartians/lefthook) | Git hooks | `go install github.com/evilmartians/lefthook/v2@latest` |
| [Trakit](https://trakit.naz.ovh) | Task board | The pre-commit hook snapshots the board. |
| `lld` | Release linker | Needed only by `just release` (`-lto:thin`). |
| `odinfmt` | Formatter | Ships with [ols](https://github.com/DanielGavin/ols). |
| `patchelf` | Release post-link step | `just release` removes `libm.so.6`, which the Odin linker always adds and opaste never calls. Distro package `patchelf`. |

## Getting started

```sh
git clone <repo-url> opaste && cd opaste
lefthook install   # enable the pre-commit hook (once per clone)
just check         # strict vet gate
just test          # unit tests
just run toggle    # build a debug binary and run a subcommand
```

## Commands

| Command | What it does |
| :--- | :--- |
| `just check` | Type-check `src/` and every package below it with every vet flag and warnings as errors. |
| `just test` | Run every package's `@(test)` procedures with the same flags; a leak or bad free fails the test. |
| `just fmt` | Format `src/` in place using `odinfmt.json`. |
| `just build` | Debug build to `build/opaste`, with leak tracking enabled. |
| `just run <args>` | Debug build, then run it. |
| `just release` | Size-optimized release build (`-o:size -lto:thin`), with `libm` removed from its library list. |
| `just size` | Release build, then print the binary size. |
| `just install` | Release build, then copy it to `~/.local/bin/opaste`. |
| `just clean` | Delete `build/`. |

If `odinfmt` is not on your `PATH`, point `just` at it: `ODINFMT=/path/to/odinfmt just fmt`. The same works for `PATCHELF`.

## Pre-commit hook

[lefthook.yml](lefthook.yml) runs three jobs in order and stops at the first failure:

1. `just check`
2. `just test`
3. `trakit export -p CLIP`, which writes the task board to `.agents/trakit/` as deterministic JSONL and stages it.

The board therefore travels with the code, and a commit's history shows how tasks moved alongside it.

## Project layout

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

GNOME commands: `opaste gnome setup`, `opaste gnome remove`, `opaste gnome icon on`, and `opaste gnome icon off`. See [GNOME capture](docs/feature/gnome.md).
