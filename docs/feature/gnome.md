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

Setup also installs the opaste icon. The app icon goes into the user's icon theme with a hidden desktop entry, so the popup window shows the opaste icon in GNOME. The entry adds no launcher to the app grid. The panel icon is a one-color symbolic icon that ships with the extension; GNOME recolors it to match the panel. Removal deletes both icons and the entry. The installer runs setup on GNOME, so a GNOME install gets the icons automatically.
