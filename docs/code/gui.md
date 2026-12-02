# GUI window layer (`src/gui`)

The `gui` package opens its own Wayland connection and keeps its registry, object IDs, and display descriptor in `Window`. It performs a registry roundtrip before creating the surface. The compositor, shared-memory, and seat globals are required, as is at least one shell. The compositor must support version 4 or later for `damage_buffer`.

The package binds the following globals at the lower of the advertised version and the listed maximum:

| Global | Maximum version |
| --- | ---: |
| `wl_compositor` | 6 |
| `wl_shm` | 1 |
| `wl_seat` | 7 |
| `xdg_wm_base` | 6 |
| `zwlr_layer_shell_v1` | 4 |
| `wp_viewporter` | 1 |
| `wp_fractional_scale_manager_v1` | 1 |
| `xdg_activation_v1` | 1 |
| `wp_cursor_shape_manager_v1` | 1 |
| `wl_data_device_manager` | 3 |

When layer shell is present, the surface uses the overlay layer, no anchors, the configured logical size, and exclusive keyboard interactivity. Otherwise an `xdg_toplevel` uses the configured title and application ID, with matching minimum and maximum logical sizes. The package acknowledges role configure events, responds to `xdg_wm_base` pings, and reports compositor close events. Opening waits up to one second for the first configure.

## Scale and buffers

Scale starts at 120 units per logical pixel. When both fractional-scale and viewporter are present, the preferred fractional scale determines the pixel dimensions and the viewport destination is set to the logical dimensions. The surface buffer scale remains 1. Without fractional-scale, a `preferred_buffer_scale` event changes the scale in integer multiples of 120. When no viewport is present, commits set the corresponding integer buffer scale. Each device-pixel dimension is rounded with `(logical * scale + 60) / 120`.

One memfd and one shared-memory pool back two premultiplied ARGB8888 buffers. `begin_frame` exposes an available buffer as a canvas, and `end_frame` attaches it and damages the full buffer. A compositor buffer-release event marks that buffer available again. A scale change destroys the old buffer objects and pool, unmaps and closes their storage, then creates a new pool and two buffers at the new pixel dimensions.

## Frame pacing

`end_frame` requests a surface frame callback and sets `frame_pending`. While that callback is outstanding, `begin_frame` returns false and sets `frame_wanted`; it also sets `frame_wanted` if both buffers are busy. A callback completion clears `frame_pending`. When a frame is wanted, callback completion, or a buffer release after the callback, sets `queued_frame`. Dispatch emits a `Frame` event for `queued_frame`. The initial configure also queues a frame.

## Input

Seat capabilities create or release keyboard and pointer objects. The keyboard keymap descriptor is passed to XKB for a supported keymap format and otherwise closed. Modifier events update XKB state; key presses produce UI key events. Keyboard enter stores the compositor serial and marks the window focused, and a subsequent leave emits `Focus_Lost`. Key event text uses the temporary allocator.

A nonblocking monotonic timerfd drives keyboard repeat. The compositor's repeat rate and delay replace the defaults; a rate of zero disables repeat. Timer expirations produce at most eight repeated events per dispatch. Releasing the repeating key disarms the timer.

Pointer motion records logical coordinates. A left-button press emits a click, and vertical axis values accumulate until they reach 15 units per scroll row. When cursor-shape support is present, pointer entry sets the default cursor shape.

## Teardown

`destroy_surface` destroys the cursor-shape device, pointer, keyboard, fractional-scale and viewport objects, role objects, buffers, pool, and surface. It unmaps the shared memory and closes its memfd. `close` also destroys supported bound globals, closes the repeat timer, unloads XKB, closes the Wayland connection, and resets the window. It is safe to call on a zero window or more than once.

Requests are sent through the project's Wayland transport. Its `flush` can wait up to the transport timeout when the socket is under backpressure.

## Clipboard selection and waiting

`set_selection` uses the core data device on the window connection and requires a seat, data-device manager, and a recent input serial. The window owns a copy of the payload and MIME type. Text selections advertise the five common text aliases, and every selection advertises the private ownership MIME marker. Up to four nonblocking transfers can run concurrently. Incoming offers are immediately destroyed; the window does not consume selections from other clients.

`wait_fd` returns one epoll descriptor for the display, repeat timer, and active outgoing transfers. Dispatch drains ready descriptors without waiting and flushes queued Wayland requests. The daemon ignores SIGPIPE, so a closed transfer reader produces EPIPE and closes that transfer.

`hide` destroys the popup and unloads XKB. If a selection is live, it retains the connection and continues serving it; otherwise it closes the window. Reopening a hidden serving window reuses the connection and recreates its surface and input objects. `serving` reports whether the source remains live. Cancellation releases its payload and active transfers, while `close` releases all selection and epoll resources.
