# Clipboard store (`store`)

The `store` package holds clipboard history in OS-agnostic, flat data structures with bounded RAM and lazy disk spill. Small text entries stay in a single growing arena, while large text and image payloads stream to content-addressed blob files on disk. The caller chooses the blob directory; the daemon will pass `$XDG_DATA_HOME/opaste/blobs` in Phase 2.

Source: [src/store/store.odin](../../src/store/store.odin), [src/store/spill.odin](../../src/store/spill.odin), [src/store/filter.odin](../../src/store/filter.odin), and [src/store/persist.odin](../../src/store/persist.odin).

## Data layout

`Store` splits entry data across three aligned structures:

- `slots`: a `Dynamic_Handle_Map(Clip_Slot, Clip_Handle)` storing cold per-entry data (`handle` and inline `text`). Generational `Clip_Handle` values detect stale references after removal or eviction.
- `meta`: a `#soa[dynamic]Clip_Meta` array aligned by `h.idx` (`meta[h.idx]`), holding hot fields scanned during search (`hash`, `timestamp`, `size`, `kind`, `pinned`, `spilled`, and `preview`). Dead slots are zeroed on removal.
- `order`: a `[dynamic]Clip_Handle` slice ordered from most recent (`order[0]`) to oldest (`order[len - 1]`).

## Memory and compaction

All inline text and spilled-entry previews live in a single `vmem.Arena` (`Store.arena`). For inline text, `meta.preview` is a slice into `slot.text` (up to `PREVIEW_MAX` bytes, cut back to a UTF-8 rune boundary), so it costs no extra arena bytes. For spilled entries, `slot.text` is empty and only `meta.preview` is cloned into the arena.

`Store` tracks `live_bytes` and `dead_bytes`. When `remove` (including eviction or `clear_unpinned`) frees an entry, its owned bytes move from `live_bytes` to `dead_bytes`. `compact_if_wasteful` copies all live strings into a fresh `vmem.Arena`, updates `slot.text` and `meta.preview`, destroys the old arena, and resets `dead_bytes` to zero. Compaction runs only when `dead_bytes >= COMPACT_MIN_DEAD` (64 KB) and `dead_bytes > live_bytes`, keeping arena memory at most roughly twice the live text. `destroy` frees all memory and leaves blob files intact on disk.

## Dedup, cap, and pins

Deduplication matches strictly on the 64-bit `xxhash.XXH3_64` digest of the payload. When an incoming payload matches an existing entry, `touch` moves that handle to `order[0]` and updates its timestamp without allocating.

The history cap is `MAX_ITEMS` (200). `evict_over_cap` scans from the oldest end (`len(order) - 1` down to `1`) and removes the oldest unpinned entry until the count is within the cap. It never evicts `order[0]` (the newest entry) and never evicts pinned entries, so the store can exceed `MAX_ITEMS` if every entry is pinned.

## Disk spill

`push_reader` reads `src` into a 16 KB stack buffer. If `kind == .Text` and the entire payload fits within `INLINE_MAX` (8 KB), it delegates to `push_text` and keeps the text in RAM. Otherwise—including for all `.Image` payloads regardless of size—it creates a temporary file (`blob-*.tmp`) in `blob_dir`, streams chunks through the 16 KB buffer while updating an `XXH3_state` digest, and writes to disk.

Once the stream reaches EOF:

- If a live entry already has the same hash, the temp file is unlinked and the existing entry is touched.
- Otherwise, the temp file is atomically renamed to `<blob_dir>/<016x hash>`, and a spilled entry is added with an arena-cloned preview (empty for images).
- Payloads exceeding `BLOB_MAX` (64 MiB) abort, close and unlink the temp file, and return `.Payload_Too_Large`.

`load_payload` clones inline text or reads the full blob file from disk when `spilled` is true. `remove`, `evict_over_cap`, and `clear_unpinned` unlink the corresponding blob file (ignoring `.Not_Exist`), while `destroy` leaves blob files on disk.

## Search

`filter` matches `query` as a case-insensitive (Unicode `to_lower`), greedy, leftmost subsequence of each entry's preview. Hits are sorted by score descending, then by recency (newer first). An empty query returns pinned entries first, then unpinned entries, each in recency order. Images have empty previews, so they only appear for an empty query. The returned `[]Clip_Handle` slice is allocated with the caller's `allocator` (which may be `context.temp_allocator`).

| Constant | Value | When applied |
| :--- | :--- | :--- |
| `SCORE_MATCH` | `1` | Each query rune matched in the preview. |
| `SCORE_RUN` | `4` | Match directly follows the previous matched rune. |
| `SCORE_BOUNDARY` | `6` | Match starts a word (after a non-alphanumeric rune or lower-to-upper case change). |
| `SCORE_PREFIX` | `10` | First query rune matches the first rune of the preview. |

## Persistence

`save_index` writes entries oldest-first through a 16 KB `bufio` buffer to `index-*.tmp` in the target's directory, then calls `os.sync`, closes, and renames over the target path. `load_index` builds a fresh `Store` and swaps it in only on success, so any error leaves the existing store unchanged. Blob files are not checked at load time; a missing blob only fails `load_payload`. The daemon will pass `$XDG_DATA_HOME/opaste/index.bin` in Phase 2.

Header (16 bytes, little-endian):

| Field | Type | Description |
| :--- | :--- | :--- |
| `magic` | `[4]u8` | Signature `OPIX`. |
| `version` | `u32le` | Format version (`INDEX_VERSION = 1`). |
| `count` | `u32le` | Number of records following the header. |
| `_` | `u32le` | Reserved padding (0). |

Record (32 bytes, little-endian, followed by `data_len` bytes of inline text or spilled preview):

| Field | Type | Description |
| :--- | :--- | :--- |
| `hash` | `u64le` | XXH3_64 digest of the payload. |
| `timestamp` | `i64le` | Entry timestamp. |
| `size` | `u64le` | Full payload size in bytes. |
| `kind` | `u8` | `Clip_Kind` (`0` = Text, `1` = Image). |
| `flags` | `u8` | Bit 0: `Pinned`; Bit 1: `Spilled`. |
| `_` | `u16le` | Reserved padding (0). |
| `data_len` | `u32le` | Length of the following UTF-8 bytes. |

## Limits

| Constant | Value | Purpose |
| :--- | :--- | :--- |
| `INLINE_MAX` | `8 * 1024` (8 KB) | Largest text payload kept inline in RAM; larger text spills to disk. |
| `MAX_ITEMS` | `200` | Maximum entries before oldest unpinned entries are evicted. |
| `PREVIEW_MAX` | `256` | Maximum bytes kept for `Clip_Meta.preview`, cut at a UTF-8 rune start. |
| `BLOB_MAX` | `64 * 1024 * 1024` (64 MiB) | Maximum payload size accepted by `push_reader`. |
| `COMPACT_MIN_DEAD` | `64 * 1024` (64 KB) | Minimum dead arena bytes required before compaction triggers. |

## Errors

Store procedures return `Error :: union #shared_nil { Store_Error, os.Error, io.Error, runtime.Allocator_Error }`.

| `Store_Error` | When returned |
| :--- | :--- |
| `Empty_Payload` | `push_text` receives `""` or `push_reader` reads 0 bytes. |
| `Payload_Too_Large` | `push_text` receives more than `INLINE_MAX` bytes, or `push_reader` reads more than `BLOB_MAX` bytes. |
| `Not_Found` | `load_payload` is called with a stale or invalid `Clip_Handle`. |
| `Corrupt_Index` | Bad magic, truncation, unknown kind or flag, bad length, duplicate hash, or trailing bytes in `load_index`. |
| `Unsupported_Version` | Index header version is not `1` in `load_index`. |
| `None` | Zero value of `Store_Error`; `Error` uses `nil` for success. |

## Image thumbnails

Image blobs can have a sidecar named `<hash16>.thumb` in the blob directory. Its eight-byte header contains `OPTH`, followed by little-endian 16-bit width and height. Each dimension is between 1 and 128. The remaining bytes are exactly width × height × 4 bytes of straight RGBA8 pixels. Writes use a temporary file, sync, and rename. Removing a blob also removes its sidecar; a missing sidecar is ignored. Loading validates the header, dimensions, and exact file length.
