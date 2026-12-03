/// <reference path="./gjs.d.ts" />

// Runs inside GNOME Shell, forwards clipboard copies to the Odin daemon, and customizes the popup.
import GLib from "gi://GLib";
import Gio from "gi://Gio";
import GObject from "gi://GObject";
import Meta from "gi://Meta";
import St from "gi://St";
import Clutter from "gi://Clutter";
import { Extension, InjectionManager } from "resource:///org/gnome/shell/extensions/extension.js";
import * as Main from "resource:///org/gnome/shell/ui/main.js";
import * as PanelMenu from "resource:///org/gnome/shell/ui/panelMenu.js";

const SOCKET = GLib.get_user_runtime_dir() + "/opaste.sock";
const ICON_FLAG = GLib.get_user_config_dir() + "/opaste/gnome-icon";
// Pick the first supported format so a copied file list keeps its URI representation.
const MIMES = [
  "text/uri-list",
  "text/plain;charset=utf-8",
  "UTF8_STRING",
  "text/plain",
  "image/png",
];
// Ignore opaste's own selections and clipboard data marked by password managers.
const SKIP = ["application/x-opaste-owned", "x-kde-passwordManagerHint"];
// Leave room for the MIME prefix under the daemon's 64 MiB payload limit.
const MAX = 64 * 1024 * 1024 - 256;
// A capture that has not finished by then is abandoned, so one stuck app cannot block later copies.
const CAPTURE_TIMEOUT = 10;
const POPUP_CLOSE_MS = 85;
const POPUP_CLOSE_DISTANCE = 14;

// The Shell window manager uses this internal hook for its window effects.
interface WindowManagerHooks {
  _shouldAnimateActor(actor: Meta.WindowActor, types: Meta.WindowType[]): boolean;
}

// Mutter exposes the Wayland application ID through get_wm_class().
function isOpastePopup(actor: Meta.WindowActor): boolean {
  const window = actor.get_meta_window?.();
  return (
    window?.get_client_type() === Meta.WindowClientType.WAYLAND &&
    window.get_wm_class() === "opaste"
  );
}

// Reads the active compositor signal because the shared animation hooks also run for other effects.
function windowEffectSignal() {
  const hint = GObject.signal_get_invocation_hint(global.window_manager);
  return hint ? GObject.signal_name(hint.signal_id) : null;
}

export default class Opaste extends Extension {
  declare private _cancel: Gio.Cancellable | null;
  declare private _selection: Meta.Selection | null;
  declare private _signal: number | null;
  declare private _monitor: Gio.FileMonitor | null;
  declare private _icon: PanelMenu.Button | null;
  declare private _motion: InjectionManager | null;
  declare private _op: Gio.Cancellable | null;
  declare private _timeout: number;
  declare private _busy: boolean | null;
  declare private _pending: boolean | null;
  declare private _warned: boolean | null;

  // Starts listening for copies and installs the optional GNOME UI integration.
  enable() {
    // This cancellable doubles as the identity of the current enabled session.
    this._cancel = new Gio.Cancellable();
    this._selection = global.display.get_selection();
    this._signal = this._selection.connect(
      "owner-changed",
      this._guard((_sel, type, source) => {
        // Ignore primary selections and notifications that only clear the clipboard.
        if (type === Meta.SelectionType.SELECTION_CLIPBOARD && source) this._capture();
      }),
    );
    // The CLI creates or removes this flag to toggle the panel icon live.
    this._monitor = Gio.File.new_for_path(ICON_FLAG).monitor_file(
      Gio.FileMonitorFlags.NONE,
      this._cancel,
    );
    this._monitor.connect(
      "changed",
      this._guard(() => this._syncIcon()),
    );
    this._syncIcon();
    this._enablePopupMotion();
  }
  // Keeps the temporary popup out of GNOME's window list and adjusts its transitions.
  private _enablePopupMotion() {
    const wm = Main.wm as typeof Main.wm & WindowManagerHooks;
    const actorPrototype = Meta.WindowActor?.prototype;
    // Clipboard capture still works if this Shell version lacks either animation hook.
    if (typeof wm?._shouldAnimateActor !== "function" || typeof actorPrototype?.ease !== "function")
      return;

    this._motion = new InjectionManager();
    this._motion.overrideMethod(
      wm,
      "_shouldAnimateActor",
      (original) =>
        function (actor, types) {
          const openingPopup = isOpastePopup(actor) && windowEffectSignal() === "map";
          // GNOME 49+ can hide the popup from the dock as the window maps.
          if (openingPopup) actor.get_meta_window()?.hide_from_window_list?.();
          // Let Shell run its usual bookkeeping before suppressing the opaste entrance.
          return original.call(this, actor, types) && !openingPopup;
        },
    );
    this._motion.overrideMethod(
      actorPrototype,
      "ease",
      (original) =>
        function (params) {
          // Keep the original animation for other windows and compositor effects.
          if (!isOpastePopup(this) || windowEffectSignal() !== "destroy")
            return original.call(this, params);

          const settings = St.Settings.get();
          // Reduced motion keeps the quick fade and removes the downward slide.
          const reduceMotion =
            St.ReducedMotion && settings.reducedMotion === St.ReducedMotion.REDUCE;
          return original.call(this, {
            // Preserve Shell's completion callback so Mutter can finish destroying the window.
            ...params,
            opacity: 0,
            scale_x: 1,
            scale_y: 1,
            translation_y: this.translation_y + (reduceMotion ? 0 : POPUP_CLOSE_DISTANCE),
            duration: POPUP_CLOSE_MS,
            mode: Clutter.AnimationMode.EASE_IN_QUAD,
          });
        },
    );
  }
  // Catch errors from shell event callbacks.
  private _guard<Args extends unknown[], Result>(callback: (...args: Args) => Result) {
    return (...args: Args) => {
      try {
        return callback(...args);
      } catch (e) {
        this._error();
      }
    };
  }
  // Warn once for errors while enabled.
  private _error() {
    if (this._cancel && !this._cancel.is_cancelled() && !this._warned) {
      this._warned = true;
      console.warn("opaste: daemon not reachable");
    }
  }
  // Capture one clipboard selection at a time, giving up after CAPTURE_TIMEOUT seconds.
  private _capture() {
    if (this._busy) {
      // Coalesce overlapping copies into one follow-up read of the latest selection.
      this._pending = true;
      return;
    }
    this._busy = true;
    const cancel = this._cancel;
    const op = new Gio.Cancellable();
    let finished = false;
    const done = () => {
      // A timeout and a late socket callback can both reach this cleanup.
      if (finished) return;
      finished = true;
      // Callbacks from an earlier enable must leave the current capture state alone.
      if (this._cancel !== cancel) return;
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
      // Returning SOURCE_REMOVE retires this timer after the callback finishes.
      this._timeout = 0;
      console.warn("opaste: clipboard capture timed out");
      op.cancel();
      done();
      return GLib.SOURCE_REMOVE;
    });
    try {
      const clipboard = St.Clipboard.get_default();
      const types = clipboard.get_mimetypes(St.ClipboardType.CLIPBOARD);
      const mime =
        !SKIP.some((type) => types.includes(type)) && MIMES.find((type) => types.includes(type));
      if (!mime) return done();
      clipboard.get_content(St.ClipboardType.CLIPBOARD, mime, (_c, bytes) => {
        try {
          // St may deliver bytes after a timeout because get_content takes no cancellable.
          if (this._cancel !== cancel || op.is_cancelled()) return;
          const size = bytes?.get_size() ?? 0;
          if (!size || size > MAX) return done();
          // The IPC frame in src/ipc/ipc.odin starts with the command and little-endian payload length.
          // The payload starts with the MIME length and MIME bytes, followed by the clipboard bytes.
          const header = new Uint8Array(6 + mime.length);
          header[0] = 6; // Push_Clipboard
          new DataView(header.buffer).setUint32(1, 1 + mime.length + size, true);
          header[5] = mime.length;
          let offset = 6;
          for (const char of mime) header[offset++] = char.charCodeAt(0);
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
  private _send(header: Uint8Array, bytes: GLib.Bytes | null, done = () => {}, op = this._cancel!) {
    const cancel = this._cancel;
    let conn: Gio.SocketConnection | null = null;
    const fail = () => {
      // Cancellation is expected on timeout and extension shutdown.
      if (this._cancel === cancel && !op.is_cancelled()) this._error();
      try {
        conn?.close(null);
      } catch (e) {}
      done();
    };
    try {
      // Chain the header and payload in one stream without building a second combined buffer.
      const input = Gio.MemoryInputStream.new_from_bytes(new GLib.Bytes(header));
      if (bytes) input.add_bytes(bytes);
      const client = new Gio.SocketClient();
      client.connect_async(Gio.UnixSocketAddress.new(SOCKET), op, (_client, result) => {
        try {
          conn = client.connect_finish(result);
          // The connection may finish after the capture or extension has stopped.
          if (this._cancel !== cancel || op.is_cancelled()) return conn.close(null);
          // Async splicing avoids blocking Shell on socket writes and closes both streams on success.
          const output = conn.get_output_stream();
          output.splice_async(
            input,
            Gio.OutputStreamSpliceFlags.CLOSE_SOURCE | Gio.OutputStreamSpliceFlags.CLOSE_TARGET,
            GLib.PRIORITY_DEFAULT,
            op,
            (_stream, result) => {
              try {
                output.splice_finish(result);
                done();
              } catch (e) {
                fail();
              }
            },
          );
        } catch (e) {
          fail();
        }
      });
    } catch (e) {
      fail();
    }
  }
  // Show or remove the optional panel icon.
  private _syncIcon() {
    if (GLib.file_test(ICON_FLAG, GLib.FileTest.EXISTS) && !this._icon) {
      this._icon = new PanelMenu.Button(0.0, "opaste", true);
      this._icon.add_child(
        new St.Icon({ icon_name: "opaste-symbolic", style_class: "system-status-icon" }),
      );
      this._icon.connect(
        "button-press-event",
        this._guard(() => {
          // Toggle uses the five-byte IPC header with a zero-length payload.
          this._send(new Uint8Array([1, 0, 0, 0, 0]), null);
          return Clutter.EVENT_STOP;
        }),
      );
      Main.panel.addToStatusArea(this.uuid, this._icon);
    } else if (!GLib.file_test(ICON_FLAG, GLib.FileTest.EXISTS) && this._icon) {
      this._icon.destroy();
      this._icon = null;
    }
  }
  // Disconnect and release all extension state.
  disable() {
    // Restore Shell's original methods and cancel work before clearing shared state.
    this._motion?.clear();
    this._motion = null;
    this._cancel!.cancel();
    this._op?.cancel();
    if (this._timeout) GLib.Source.remove(this._timeout);
    this._selection!.disconnect(this._signal!);
    this._monitor!.cancel();
    this._icon?.destroy();
    this._cancel = this._selection = this._signal = this._monitor = this._icon = this._op = null;
    this._busy = this._pending = this._warned = null;
    this._timeout = 0;
  }
}
