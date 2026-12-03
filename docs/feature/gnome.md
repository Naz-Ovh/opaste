# GNOME capture

GNOME does not provide the data-control protocol. A small GNOME Shell extension forwards each copy to the opaste daemon over its socket. All application logic stays in Odin.

The extension only forwards copies. The popup, its focus, the Super+V shortcut and pasting work without it; its one extra is the optional panel icon.

Setup writes the GNOME Shell GSettings extension lists before the first relogin and turns on user extensions if they are disabled. Log out and back in once after the first setup so the shell loads the extension.

Setup also binds Super+V to `opaste toggle` and removes Super+V from GNOME’s notification list, leaving Super+M there. The shortcut works immediately without a relogin. Re-running setup keeps a shortcut changed in GNOME Settings. `opaste gnome remove` removes the custom shortcut and returns Super+V to the notification list.

The extension forwards copies to the daemon, skips password-manager hints and opaste's own selection, and keeps no history. Its optional panel icon can be shown or hidden live; removal disables and removes the extension.

The extension captures one copy at a time. If an app never finishes handing over its clipboard data, the extension gives up on that copy after 10 seconds and logs `opaste: clipboard capture timed out`, so later copies still reach the daemon.

Setup is safe to run again. Each step leaves files and settings alone when they already match. A repeat run reports one of three results:

- **Installed:** the extension was new. Log out and back in once.
- **Updated:** the extension files changed. GNOME Shell keeps running the old version until you log out and back in.
- **Already up to date:** nothing changed.

When data-control is unavailable and the extension is installed, the daemon reports that clipboard capture uses the GNOME extension. Otherwise it reports that clipboard capture is unavailable.

Setup writes an XDG autostart entry to start the daemon at login. Removal deletes the entry.

The extension contains `metadata.json` and `extension.js`. Setup installs the app icon and the optional symbolic panel icon in the user's icon theme. GNOME recolors the symbolic icon to match the panel. Setup also installs a hidden desktop entry for the popup. Removal deletes both icons and the entry.
