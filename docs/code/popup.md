# Popup state

The `popup` package (`src/gui/popup`) manages popup input and returns actions to its caller. It has no window or drawing dependencies.

`Popup` owns a fixed-size UTF-8 query buffer and an allocator-owned slice of store handles. Selection and viewport positions are indices into that slice; a zero value is closed. Open filters the store and close frees the slice. Returned query and visible slices borrow popup storage and must not outlive its next mutation or close.

| Input | Action |
| --- | --- |
| Arrows, Page Up/Down, Home, End | Move selection and redraw if changed |
| Enter, Escape | Copy selection, or close |
| Backspace, Ctrl+Backspace | Remove the last rune, or clear the query |
| Delete, Ctrl+P | Return a delete or pin action for the selection |
| Text | Append search text and filter results |
| Click, scroll | Copy a visible row, or move the viewport |

The popup process sends delete and pin actions to the daemon, which updates and saves history. The popup reloads its store after the daemon notifies it. Filtering allocates with the allocator supplied to `open`; `close` releases the results.

After popup resources and libraries are torn down, the Linux platform calls `malloc_trim(0)` to return free heap pages to the operating system.

Image capture decodes eligible PNG payloads into a local virtual-memory arena and writes a small RGBA thumbnail sidecar. The popup loads the sidecar and scales it for the row, caching the result for that opening. Images without a sidecar have no thumbnail. Decode failures leave the image without a preview. Payloads larger than 16 MiB are skipped.
