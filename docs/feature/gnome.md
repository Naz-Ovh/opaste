# GNOME capture

GNOME does not provide the data-control protocol. Shell extensions can only be JavaScript, so opaste uses a minimal JavaScript bridge and keeps application logic in Odin. The portal was rejected because GNOME shows a remote-desktop indicator for the whole session. X11 is never used.

Setup writes the GNOME Shell GSettings extension lists before the first relogin and turns on user extensions if they are disabled. Log out and back in once after the first setup so the shell loads the extension.

The extension forwards copies to the daemon, skips password-manager hints and opaste's own selection, and keeps no history. Its optional panel icon can be shown or hidden live; removal disables and removes the extension.

When data-control is unavailable and the extension is installed, the daemon reports that clipboard capture uses the GNOME extension. Otherwise it reports that clipboard capture is unavailable.
