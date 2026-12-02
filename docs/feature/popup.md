# Popup

Press **Super+V** to open a centered popup that lists your clipboard history, newest first. The popup is opaste's own native window, drawn by opaste. It never depends on the GNOME extension.

## Using it

- Type to search. The search box accepts any keyboard layout, including Bengali.
- Move the selection with the arrow keys, Page Up, Page Down, Home and End.
- Press **Enter** to copy the selected entry to the clipboard. The popup closes, and you paste with **Ctrl+V** in your app.
- Press **Esc** to close the popup without copying. Clicking another window also closes it.
- Pin and delete entries from the keyboard. Pinned entries survive history clearing.
- Image entries show a small thumbnail.

Wayland does not let one app type into another, so opaste never pastes for you. The copied entry stays on the clipboard after the popup closes, because the popup process keeps serving it.

## Shortcut

opaste uses Super+V. On GNOME, `opaste gnome setup` sets the shortcut itself: it frees Super+V from GNOME's notification list, which keeps Super+M, and binds it to `opaste toggle`. It works immediately without a relogin. You can change it later in GNOME’s keyboard settings; re-running setup keeps your changed key. `opaste gnome remove` removes the custom shortcut and returns Super+V to GNOME’s notification list.

On Sway, Hyprland and other compositors, bind a key to `opaste toggle` in your compositor's config.

## Text and scaling

- Text renders like the rest of the desktop, including Bengali and other complex scripts, and color emoji.
- On scaled displays (for example 125% or 150%), the popup draws at the real pixel size, so text stays sharp.

## Compositor differences

| | GNOME | KWin, Sway, Hyprland, Niri, COSMIC |
| :--- | :--- | :--- |
| Window | Normal window; GNOME centers and focuses it | Overlay layer, centered, with keyboard focus |
| Shortcut | Set by `opaste gnome setup` | Bound in the compositor config |

## Resources

The popup runs in a child process that loads the font and keyboard libraries. Closing the window frees its window, pixel buffer, and popup allocations. After a copy, the child keeps the clipboard selection until another app takes ownership, then exits and releases its remaining resources. See [ARCHITECTURE.md](../ARCHITECTURE.md#4-popup-rendering--why-pure-wl_shm).

Click a row to copy it, or use the mouse wheel to scroll. Image previews are decoded only when visible; images larger than 16 MiB or images that cannot be decoded show an image label instead. New clipboard captures refresh the list while it is open.
