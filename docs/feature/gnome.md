# GNOME capture

GNOME does not provide the data-control protocol. A small GNOME Shell extension forwards each copy to the opaste daemon over its socket. All application logic stays in Odin.

The extension only forwards copies. The popup, its focus, the Super+V shortcut and pasting work without it; its one extra is the optional panel icon.

Setup writes the GNOME Shell GSettings extension lists before the first relogin and turns on user extensions if they are disabled. Log out and back in once after the first setup so the shell loads the extension.

Setup also binds Super+V to `opaste toggle` and removes Super+V from GNOME’s notification list, leaving Super+M there. The shortcut works immediately without a relogin. Re-running setup keeps a shortcut changed in GNOME Settings. `opaste gnome remove` removes the custom shortcut and returns Super+V to the notification list.

The extension forwards copies to the daemon, skips password-manager hints and opaste's own selection, and keeps no history. Its optional panel icon can be shown or hidden live; removal disables and removes the extension.

When data-control is unavailable and the extension is installed, the daemon reports that clipboard capture uses the GNOME extension. Otherwise it reports that clipboard capture is unavailable.

Setup writes an XDG autostart entry to start the daemon at login. Removal deletes the entry.
