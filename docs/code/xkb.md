# XKB keyboard input

The Linux `xkb` package loads `libxkbcommon.so.0` dynamically and translates Wayland key events using the compositor's keymap or a named layout. Load it when the popup opens and unload it when the popup closes; the returned text aliases the caller's buffer.

Wayland keycodes are evdev codes, so translation adds 8 to obtain XKB keycodes. The keymap descriptor is owned and closed by `set_keymap_fd`; the trailing NUL is excluded when compiling its mapped contents.

Loading reports missing libraries, missing symbols, and context creation failures. Keymap or state creation failures preserve the previous keymap and state; mapping failures return the Linux error. Unload is safe on a zero or already unloaded keyboard.
