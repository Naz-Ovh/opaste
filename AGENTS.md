# Agent Rules

## Important Rules — Must Follow

- **Coding Style:** Avoid unnecessary complexity. Never take the short, easy path over a proper implementation. Avoid tricks; implement things properly using structural abstractions rather than random helper functions.
- **Code File Size:** Sweet spot is 300–500 lines; hard cap is 800 lines. When a file exceeds the sweet spot, find logical seams to split it.
- **Feature Implementation:** Focus on what you were asked to build. If a simpler, better, or more modern approach exists, tell the user and ask for permission before switching.
- **Code Documentation:** Prefer one-line comments for functions, methods, classes, and types. Multi-line comments are acceptable for complex items, capped at 5 lines in code files. Put detailed documentation in `docs/code/*.md` and `docs/feature/*.md`.
- **English Clarity:** Write unambiguous English in docs and chat responses. Keep paragraphs short with proper punctuation, sentence breaks, and formatting for an enjoyable reading experience.
- **Refactoring:** Only change what you were asked to change. Never silently modify vulnerabilities, security loopholes, outdated code, or unused code—flag them and ask first.
- **Dependencies:** Never add or install a dependency silently; ask first. Prefer modern toolchains and the latest dependencies over older or slower ones (bleeding-edge or less-stable dependencies are acceptable).
- **Trakit Board:** Always set `--actor` to the coding agent name (`Antigravity`, `codex`, `opencode`, `claude`, `commandcode`, etc.), pass `--model <model>` when using CLI, and use `-p CLIP` (not `--project`). Claim tasks via `trakit task next -p CLIP --actor <Agent> --model <Model>` or MCP `trakit_query`.

# ODIN coding rules - Must follow
- **Zero Idle CPU & 1–2 MB RSS:** Block idle daemon on OS events (`epoll`/`poll`); never poll or sleep-loop. Lazily allocate popup UI/buffers on shortcut and decommit (`vmem.arena_destroy`/`vmem.arena_trim`) on hide; spill large payloads to disk.
- **Wayland-Only Linux & Cross-Platform Split:** Linux backend is strictly Wayland—never add X11 code or bindings. Keep core logic OS-agnostic; isolate OS code behind thin procedural interfaces via `_linux.odin`/`_windows.odin`/`_darwin.odin` suffixes or `#+build` tags.
- **Explicit Allocators & Arenas:** Group lifetimes with `core:mem/virtual` arenas and `context.temp_allocator` (`free_all(context.temp_allocator)` per event/frame). Allocating procs accept `allocator := context.allocator` and pair resources with immediate `defer`. Enable `mem.Tracking_Allocator` under `when ODIN_DEBUG`.
- **Modern 2026 Odin Only:** Target `odin dev-2026-12+`. Use new `core:os` (explicit allocator, returns `os.Error`; never `core:os/old` or `(data, bool)`). Use `#+build`/`#+private`/`#+vet` tags, never `//+`. Ban `do` and `using` statements/params (`using` on struct fields only).
- **Data-Oriented Flat Layouts:** Use flat contiguous storage (`[]T`, `[dynamic]T`, `#soa`, ring buffers, `core:container/small_array`) and generational index handles—never raw pointers into resized arrays or linked lists. Use tagged `union`/`enum` + `switch`, not OOP/vtables.
- **Explicit Errors & Valid Zero-Init:** Make `T{}` a valid initial state. Return named `(value, Error)` or `(value, bool)` and propagate with `or_return`, `or_else`, `or_break`, `or_continue`. Mark fallible/allocating procs `@(require_results)`. Zero hidden control flow or allocations.
- **Idiomatic Style & Exhaustive Switches:** Use `Ada_Case` types, `snake_case` procs/vars/fields/packages, `SCREAMING_SNAKE_CASE` constants, hard tabs, trailing commas on multiline literals, no unnecessary semicolons. Keep `switch` exhaustive on enums/unions (`#partial switch` only when intentional).
- **Mandatory Vet & Test Gate:** Every change must pass `just check` (`odin check src -vet -vet-style -vet-semicolon -vet-tabs -vet-using-param -vet-nil-deref -vet-uninitialized -vet-atomic-access -disallow-do -warnings-as-errors`) and `just test` (`odin test src -all-packages` with the same flags). The lefthook pre-commit hook enforces both. Release builds use `-o:size` (or `-o:speed`) `-lto:thin -min-link-libs`.
- **Minimal Dependencies & Strict C FFI:** Prefer `core:` (`core:sys/linux`), `base:`, and lean `vendor:`; never add GTK/Qt/Electron/X11. Isolate `foreign` bindings in dedicated files, convert `cstring`/`[^]T` to Odin `string`/`[]T` at the boundary, prefer `proc "contextless"` callbacks.
- **Verify Local Stdlib & Stay Flat:** Never guess `core:`/`vendor:` signatures—check `/usr/local/Odin/core/` and `/usr/local/Odin/vendor/`. Keep packages flat and single-purpose; implement strictly what the plan specifies without speculative abstractions.

> **Detailed Reference:** Read [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) for system design, [`.agents/docs/ODIN_RULES.md`](.agents/docs/ODIN_RULES.md) on any confusion or major decisions, and [`.agents/docs/ODIN_PATTERNS.md`](.agents/docs/ODIN_PATTERNS.md) for 20 hard-scenario standards. Run `just check` and `just test` as the verification gate.
