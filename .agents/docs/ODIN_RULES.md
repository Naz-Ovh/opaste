# Odin Engineering Rules — Detailed Reference

Project targets: **0% idle CPU**, **~1–2 MB idle RSS**, **Wayland-only on Linux** (never X11), **clean cross-platform architecture** (Windows/macOS later), and a **centered keyboard-driven popup** triggered by global shortcut.
Toolchain: **Odin `dev-2026-12`+** (`/usr/local/Odin`). Patterns distilled from `odin-lang/Odin` (`core/`), `odin-lang/examples`, `DanielGavin/ols`, and data-oriented Odin best practices.

---

## 1. Zero Idle CPU & 1–2 MB Idle RSS Budget
- Block the idle daemon on OS event primitives (`epoll`/`poll` on Linux over Wayland display fd, IPC/signal fds, etc.; native event loops on future OSes). **Never** use polling loops, sleep timers, or busy-waits while idle.
- Separate compact, long-lived daemon state (clipboard metadata & bounded text) from transient popup UI state. Lazily create Wayland surfaces, SHM/pixel buffers, and font/UI resources only when the shortcut activates the popup.
- Immediately destroy or decommit UI memory (`vmem.arena_destroy` / `vmem.arena_trim`) and release Wayland buffers when the popup hides so RSS returns to ~1–2 MB.
- Bound in-memory clipboard history and spill large payloads (images, large text/binary blobs) lazily to disk instead of pinning megabytes in RAM.

## 2. Wayland-Only on Linux & Clean Cross-Platform Isolation
- On Linux, target **Wayland exclusively** (e.g., `wl_display`, `wlr-data-control` / `ext-data-control`, `wlr-layer-shell` or `xdg-shell`, SHM buffers). **Never** add X11 code, X11 fallbacks, or `vendor:x11` imports.
- Keep core domain logic (history ring/store, fuzzy search/filtering, keyboard navigation, persistence) 100% OS-agnostic.
- Isolate OS and display-server backends behind thin procedural interfaces using Odin's native OS file suffixes (`_linux.odin`, `_windows.odin`, `_darwin.odin`, `_posix.odin`) or top-of-file `#+build` tags.
- Restrict `when ODIN_OS == ...` to tiny inline branches; never scatter `#ifdef`-style platform branches through core packages.

## 3. Lifetime-Grouped Memory & Explicit Allocators
- Group allocations by lifetime using `core:mem/virtual` arenas (`vmem.Arena`) and `context.temp_allocator` rather than scattered per-item heap `new`/`free`.
- Call `free_all(context.temp_allocator)` at the end of every event-loop iteration or UI frame.
- Every allocating procedure must accept an explicit `allocator := context.allocator` (or `^vmem.Arena`) and pair resource acquisition with an immediate `defer`.
- In debug builds (`when ODIN_DEBUG`), run the program under `mem.Tracking_Allocator` and report leaks/bad frees on shutdown. Keep the tracking in its own always-compiled procedure: if `core:mem` is used only inside a `when ODIN_DEBUG` block, non-debug builds fail the vet gate with "'mem' declared but not used". See `src/main.odin`:
  ```odin
  run_with_leak_report :: proc(args: []string) -> int {
  	track: mem.Tracking_Allocator
  	mem.tracking_allocator_init(&track, context.allocator)
  	defer mem.tracking_allocator_destroy(&track)
  	context.allocator = mem.tracking_allocator(&track)
  	defer {
  		for _, leak in track.allocation_map {
  			fmt.eprintf("%v leaked %m\n", leak.location, leak.size)
  		}
  		for bad in track.bad_free_array {
  			fmt.eprintf("%v bad free\n", bad.location)
  		}
  	}
  	return run(args)
  }

  main :: proc() {
  	when ODIN_DEBUG {
  		exit_code := run_with_leak_report(os.args[1:])
  	} else {
  		exit_code := run(os.args[1:])
  	}
  	if exit_code != 0 {
  		os.exit(exit_code) // os.exit skips defers, so call it only after the report ran.
  	}
  }
  ```

## 4. Modern 2026 Odin Only (No Legacy Idioms)
- Use the modernized `core:os` API where allocating calls take an explicit allocator and return `os.Error`:
  ```odin
  data := os.read_entire_file(path, context.temp_allocator) or_return
  ```
  **Never** import `core:os/old` or assume legacy `(data, bool)` signatures.
- Use `#+build`, `#+private`, and `#+vet` file tags at the top of files; never use deprecated `//+` tags.
- Never use `using` as a statement or procedure parameter modifier (`using` is allowed only for deliberate struct field embedding). Never use the `do` keyword.

## 5. Data-Oriented Flat Layouts & Handles
- Favor contiguous, cache-friendly storage (`[]T`, `[dynamic]T`, `#soa`, fixed arrays, ring buffers, `core:container/small_array`) over pointer-chasing graphs or linked lists.
- Reference stored clipboard items via compact indices or generational handles (`struct { index: u32, gen: u32 }`)—never store raw pointers into dynamically resized arrays.
- Model polymorphism with tagged `union` and `enum` + `switch`, not OOP-style class hierarchies or vtable indirection.

## 6. Explicit Error Flow & Valid Zero-Initialization
- Design structs so zero-initialization (`T{}`) is a valid, safe initial state whenever possible.
- Return `(value, Error)` or `(value, bool)` with named return values and propagate failures idiomatically via `or_return`, `or_else`, `or_break`, and `or_continue`.
- Mark allocating or fallible procedures with `@(require_results)` when discarding the result causes leaks or silent failures. Keep control flow transparent—no hidden work or implicit heap allocations.

## 7. Official Odin Style & Exhaustive Matching
- Naming: `Ada_Case` for types, structs, enums, and unions; `snake_case` for procedures, variables, fields, and packages; `SCREAMING_SNAKE_CASE` for constants.
- Formatting: indent strictly with hard tabs (`\t`), use trailing commas on multiline literals and parameter lists, and omit unnecessary semicolons.
- Keep `switch` statements exhaustive on enums and unions; use `#partial switch` only when intentionally matching a subset.

## 8. Mandatory Strict Vetting & Lean Build Gate
- Every code change must pass strict compiler vetting with zero warnings:
  ```bash
  just check   # odin check src, then each package below it with -no-entry-point, using -vet -vet-style -vet-semicolon -vet-tabs -vet-using-param -vet-nil-deref -vet-uninitialized -vet-atomic-access -disallow-do -warnings-as-errors
  ```
- Cover core logic with focused `@(test)` procedures passing `just test` (`odin test` per package with the same flags and `-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true`, so leaks fail tests).
- Build release binaries with `-o:size` (or `-o:speed`), `-lto:thin`, and `-min-link-libs` to minimize binary size and resident memory.

## 9. Minimal Dependencies & Strict C FFI Boundaries
- Prefer Odin's `core:` (including `core:sys/linux`), `base:`, and lightweight `vendor:` libraries over third-party dependencies. Never pull in GTK, Qt, Electron, WebView, or X11 libraries.
- Isolate `foreign` C bindings (e.g., `libwayland-client` or raw Wayland wire protocol helpers) in dedicated files. Convert `cstring`, `[^]T`, and `rawptr` to Odin `string` and `[]T` immediately at the boundary.
- In `proc "c"` callbacks, prefer `proc "contextless"` when Odin context features are not needed; otherwise restore an explicit context (`context = runtime.default_context()` or a stored user context pointer).

## 10. Verify Local Stdlib, Keep Packages Flat & Follow the Plan
- Never guess `core:` or `vendor:` signatures from stale training data—inspect `/usr/local/Odin/core/` or `/usr/local/Odin/vendor/` directly before calling unfamiliar procedures.
- Keep packages flat, small, and single-purpose (e.g., `store`, `platform`, `ui`, `app`). Implement strictly what the current plan specifies without adding unrequested abstractions or speculative boilerplate.

---

> **Hard & Complex Scenarios:** Follow the 20 verified `core:` and production Odin reference patterns in [`ODIN_PATTERNS.md`](ODIN_PATTERNS.md).
