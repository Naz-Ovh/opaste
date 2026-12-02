# Wayland client (`wayland`)

## Purpose

The client speaks the Wayland wire protocol directly, without C libraries. The daemon can register its single socket in `epoll`, keeping idle memory use low.

## Wire format

Messages start with a little-endian object ID and a word containing the byte size in the upper 16 bits and opcode in the lower 16 bits. Integers and object IDs occupy four bytes. Strings and arrays have a four-byte length and are padded to a four-byte boundary; string lengths include the terminating NUL. File descriptors travel separately through `SCM_RIGHTS` and are consumed in order.

## Descriptor ownership

`put_fd` accepts and takes ownership of a descriptor whenever the message has fewer than four descriptors, even if the message already has an error. When full, it returns false and the caller must close the rejected descriptor. `send` closes accepted descriptors on a message error; otherwise it transfers them to the connection, which closes them after a successful send or on close. `take_fd` transfers a received descriptor to the caller, who must close it.

## Object identifiers

Client identifiers start at 2. The connection reuses an identifier only after a `wl_display.delete_id` event. Server-allocated IDs begin at `0xff000000` and are not recycled.

## Buffers and views

Messages are limited to 4096 bytes and four descriptors; the connection holds 16384 input bytes, 8192 output bytes, and 28 descriptors in each direction. Strings and arrays decoded from an event are views into the input buffer. They remain valid only until the connection reads more input.

## Errors

`Error` is a shared-nil union of `Wayland_Error`, `linux.Errno`, and `runtime.Allocator_Error`. A display protocol error also populates `error_object`, `error_code`, and `error_message`.

## Example

```odin
registry, err := wayland.get_registry(&connection)
if err != nil {
    return err
}
if err = wayland.flush(&connection); err != nil {
    return err
}
// After epoll signals readability:
_, err = wayland.read_events(&connection)
if err != nil {
    return err
}
event, ok, err := wayland.next_event(&connection)
// Handle the event if ok, or propagate err.
```
