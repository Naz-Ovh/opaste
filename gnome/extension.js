import GLib from 'gi://GLib';
import Gio from 'gi://Gio';
import Meta from 'gi://Meta';
import St from 'gi://St';
import Clutter from 'gi://Clutter';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';

const SOCKET = GLib.get_user_runtime_dir() + '/opaste.sock';
const ICON_FLAG = GLib.get_user_config_dir() + '/opaste/gnome-icon';
const MIMES = ['text/uri-list', 'text/plain;charset=utf-8', 'UTF8_STRING', 'text/plain', 'image/png'];
const SKIP = ['application/x-opaste-owned', 'x-kde-passwordManagerHint'];
const MAX = 64 * 1024 * 1024 - 256;
// A capture that has not finished by then is abandoned, so one stuck app cannot block later copies.
const CAPTURE_TIMEOUT = 10;

export default class Opaste extends Extension {
    // Connect clipboard and icon events.
    enable() {
        this._cancel = new Gio.Cancellable();
        this._selection = global.display.get_selection();
        this._signal = this._selection.connect('owner-changed', this._guard((_sel, type, source) => {
            if (type === Meta.SelectionType.SELECTION_CLIPBOARD && source)
                this._capture();
        }));
        this._monitor = Gio.File.new_for_path(ICON_FLAG).monitor_file(Gio.FileMonitorFlags.NONE, this._cancel);
        this._monitor.connect('changed', this._guard(() => this._syncIcon()));
        this._syncIcon();
    }
    // Catch errors from shell event callbacks.
    _guard(callback) {
        return (...args) => {
            try {
                return callback(...args);
            } catch (e) {
                this._error();
            }
        };
    }
    // Warn once for errors while enabled.
    _error() {
        if (this._cancel && !this._cancel.is_cancelled() && !this._warned) {
            this._warned = true;
            console.warn('opaste: daemon not reachable');
        }
    }
    // Capture one clipboard selection at a time, giving up after CAPTURE_TIMEOUT seconds.
    _capture() {
        if (this._busy) {
            this._pending = true;
            return;
        }
        this._busy = true;
        const cancel = this._cancel;
        const op = new Gio.Cancellable();
        let finished = false;
        const done = () => {
            if (finished)
                return;
            finished = true;
            if (this._cancel !== cancel)
                return;
            if (this._timeout) {
                GLib.Source.remove(this._timeout);
                this._timeout = 0;
            }
            this._op = null;
            this._busy = false;
            if (this._pending) {
                this._pending = false;
                this._capture();
            }
        };
        this._op = op;
        this._timeout = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, CAPTURE_TIMEOUT, () => {
            this._timeout = 0;
            console.warn('opaste: clipboard capture timed out');
            op.cancel();
            done();
            return GLib.SOURCE_REMOVE;
        });
        try {
            const clipboard = St.Clipboard.get_default();
            const types = clipboard.get_mimetypes(St.ClipboardType.CLIPBOARD);
            const mime = !SKIP.some(type => types.includes(type)) && MIMES.find(type => types.includes(type));
            if (!mime)
                return done();
            clipboard.get_content(St.ClipboardType.CLIPBOARD, mime, (_c, bytes) => {
                try {
                    if (this._cancel !== cancel || op.is_cancelled())
                        return;
                    const size = bytes?.get_size() ?? 0;
                    if (!size || size > MAX)
                        return done();
                    const header = new Uint8Array(6 + mime.length);
                    header[0] = 6;
                    new DataView(header.buffer).setUint32(1, 1 + mime.length + size, true);
                    header[5] = mime.length;
                    let offset = 6;
                    for (const char of mime)
                        header[offset++] = char.charCodeAt(0);
                    this._send(header, bytes, done, op);
                } catch (e) {
                    this._error();
                    done();
                }
            });
        } catch (e) {
            this._error();
            done();
        }
    }
    // Stream a frame to the daemon; op cancels it when a capture times out.
    _send(header, bytes, done = () => {}, op = this._cancel) {
        const cancel = this._cancel;
        let conn = null;
        const fail = () => {
            if (this._cancel === cancel && !op.is_cancelled())
                this._error();
            try {
                conn?.close(null);
            } catch (e) {
            }
            done();
        };
        try {
            const input = Gio.MemoryInputStream.new_from_bytes(new GLib.Bytes(header));
            if (bytes)
                input.add_bytes(bytes);
            new Gio.SocketClient().connect_async(Gio.UnixSocketAddress.new(SOCKET), op, (client, result) => {
                try {
                    conn = client.connect_finish(result);
                    if (this._cancel !== cancel || op.is_cancelled())
                        return conn.close(null);
                    conn.get_output_stream().splice_async(input, Gio.OutputStreamSpliceFlags.CLOSE_SOURCE | Gio.OutputStreamSpliceFlags.CLOSE_TARGET, GLib.PRIORITY_DEFAULT, op, (stream, result) => {
                        try {
                            stream.splice_finish(result);
                            done();
                        } catch (e) {
                            fail();
                        }
                    });
                } catch (e) {
                    fail();
                }
            });
        } catch (e) {
            fail();
        }
    }
    // Show or remove the optional panel icon.
    _syncIcon() {
        if (GLib.file_test(ICON_FLAG, GLib.FileTest.EXISTS) && !this._icon) {
            this._icon = new PanelMenu.Button(0.0, 'opaste', true);
            const gicon = Gio.icon_new_for_string(`${this.path}/opaste-symbolic.svg`);
            this._icon.add_child(new St.Icon({gicon, style_class: 'system-status-icon'}));
            this._icon.connect('button-press-event', this._guard(() => {
                this._send(new Uint8Array([1, 0, 0, 0, 0]), null);
                return Clutter.EVENT_STOP;
            }));
            Main.panel.addToStatusArea(this.uuid, this._icon);
        } else if (!GLib.file_test(ICON_FLAG, GLib.FileTest.EXISTS) && this._icon) {
            this._icon.destroy();
            this._icon = null;
        }
    }
    // Disconnect and release all extension state.
    disable() {
        this._cancel.cancel();
        this._op?.cancel();
        if (this._timeout)
            GLib.Source.remove(this._timeout);
        this._selection.disconnect(this._signal);
        this._monitor.cancel();
        this._icon?.destroy();
        this._cancel = this._selection = this._signal = this._monitor = this._icon = this._op = null;
        this._busy = this._pending = this._warned = null;
        this._timeout = 0;
    }
}
