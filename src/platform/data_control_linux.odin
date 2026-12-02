package platform

import "../wayland"
import "core:sys/linux"

// Creates a data source.
MANAGER_CREATE_SOURCE :: 0
// Gets a data device for a seat.
MANAGER_GET_DEVICE :: 1
// Sets the clipboard selection.
DEVICE_SET_SELECTION :: 0
// Destroys the data device.
DEVICE_DESTROY :: 1
// Announces a data offer.
DEVICE_DATA_OFFER :: 0
// Announces the clipboard selection.
DEVICE_SELECTION :: 1
// Announces that the device is finished.
DEVICE_FINISHED :: 2
// Announces the primary selection.
DEVICE_PRIMARY_SELECTION :: 3
// Offers a MIME type on a source.
SOURCE_OFFER :: 0
// Destroys a data source.
SOURCE_DESTROY :: 1
// Requests data from a source.
SOURCE_SEND :: 0
// Cancels a source.
SOURCE_CANCELLED :: 1
// Requests data from an offer.
OFFER_RECEIVE :: 0
// Destroys a data offer.
OFFER_DESTROY :: 1
// Announces an offered MIME type.
OFFER_OFFER :: 0
// Preferred data-control manager interface.
EXT_MANAGER :: "ext_data_control_manager_v1"
// Fallback data-control manager interface.
WLR_MANAGER :: "zwlr_data_control_manager_v1"
// Marker identifying this application's selections.
OWNED_MIME :: "application/x-opaste-owned"
// Marker identifying a secret selection.
SECRET_MIME :: "x-kde-passwordManagerHint"
// Maximum tracked offers.
MAX_OFFERS :: 8
// Maximum live sources.
MAX_SOURCES :: 4
// Maximum simultaneous sends.
MAX_SENDS :: 4
// Maximum incoming transfer size in bytes.
TRANSFER_MAX :: 64 * 1024 * 1024
// Startup roundtrip timeout in milliseconds.
INIT_TIMEOUT_MS :: 1000

// Supported data-control protocols.
Control_Protocol :: enum u8 {
	None,
	Ext,
	Wlr,
}

// Recognized selection MIME types.
Mime_Kind :: enum u8 {
	Uri_List,
	Text_Utf8,
	Utf8_String,
	Text,
	Png,
	Owned,
	Secret,
}

// Set of recognized MIME types.
Mime_Set :: bit_set[Mime_Kind;u8]

// Wire names for recognized MIME types.
MIME_NAMES :: [Mime_Kind]string {
	.Uri_List    = "text/uri-list",
	.Text_Utf8   = "text/plain;charset=utf-8",
	.Utf8_String = "UTF8_STRING",
	.Text        = "text/plain",
	.Png         = "image/png",
	.Owned       = OWNED_MIME,
	.Secret      = SECRET_MIME,
}

// Finds a recognized MIME type.
@(private, require_results)
mime_kind :: proc(mime: string) -> (Mime_Kind, bool) {
	for name, kind in MIME_NAMES {
		if mime == name {
			return kind, true
		}
	}
	return {}, false
}

// Selects the highest-priority supported selection type.
@(private, require_results)
preferred_mime :: proc(mimes: Mime_Set) -> (Mime_Kind, bool) {
	for kind in ([5]Mime_Kind{.Uri_List, .Text_Utf8, .Utf8_String, .Text, .Png}) {
		if kind in mimes {
			return kind, true
		}
	}
	return {}, false
}

// A server-created offer and its advertised MIME types.
Offer :: struct {
	id:    u32,
	mimes: Mime_Set,
}

// Sends an argument-free request.
@(private, require_results)
simple_request :: proc(b: ^Backend, object: u32, opcode: u16) -> Error {
	m: wayland.Message
	wayland.message_begin(&m, object, opcode)
	return map_error(wayland.send(&b.conn, &m))
}

// Advertises one MIME type on the current source.
@(private, require_results)
offer_source :: proc(b: ^Backend, mime: string) -> Error {
	m: wayland.Message
	wayland.message_begin(&m, b.source, SOURCE_OFFER)
	wayland.put_string(&m, mime)
	return map_error(wayland.send(&b.conn, &m))
}

// Finds an offer by its server object ID.
@(private, require_results)
find_offer :: proc(b: ^Backend, id: u32) -> ^Offer {
	for &offer in b.offers {
		if offer.id == id && id != 0 {
			return &offer
		}
	}
	return nil
}

// Routes a compositor event to the relevant data-control object.
@(private, require_results)
handle_event :: proc(b: ^Backend, ev: ^wayland.Event) -> Error {
	if ev.object == b.registry && ev.opcode == wayland.REGISTRY_GLOBAL_REMOVE {
		name, e := wayland.read_uint(&ev.args)
		if e != .None || name == b.seat_name || name == b.manager_name {
			return Platform_Error.Connection_Lost
		}
	} else if ev.object == b.device {
		switch ev.opcode {
		case DEVICE_DATA_OFFER:
			id, e := wayland.read_new_id(&ev.args)
			if e != .None {
				return Platform_Error.Connection_Lost
			}
			for &offer in b.offers {
				if offer.id == 0 {
					offer = {
						id = id,
					}
					return nil
				}
			}
			return simple_request(b, id, OFFER_DESTROY)
		case DEVICE_SELECTION:
			id, e := wayland.read_object(&ev.args)
			if e != .None {
				return Platform_Error.Connection_Lost
			}
			if id == 0 {
				cancel_incoming(b)
				return nil
			}
			offer := find_offer(b, id)
			if offer == nil {
				return nil
			}
			cancel_incoming(b)
			for &other in b.offers {
				if other.id != 0 && other.id != id {
					if de := simple_request(b, other.id, OFFER_DESTROY); de != nil {
						return de
					}
					other = {}
				}
			}
			b.current_offer = id
			if .Owned in offer.mimes || .Secret in offer.mimes {
				return nil
			}
			if kind, ok := preferred_mime(offer.mimes); ok {
				return start_incoming(b, id, kind)
			}
		case DEVICE_PRIMARY_SELECTION:
			id, e := wayland.read_object(&ev.args)
			if e != .None {
				return Platform_Error.Connection_Lost
			}
			if offer := find_offer(b, id); offer != nil {
				offer^ = {}
				return simple_request(b, id, OFFER_DESTROY)
			}
		case DEVICE_FINISHED:
			_ = simple_request(b, b.device, DEVICE_DESTROY)
			_ = wayland.flush(&b.conn)
			return Platform_Error.Connection_Lost
		case:
		}
	} else if offer := find_offer(b, ev.object); offer != nil {
		if ev.opcode == OFFER_OFFER {
			mime, e := wayland.read_string(&ev.args)
			if e != .None {
				return Platform_Error.Connection_Lost
			}
			if kind, ok := mime_kind(mime); ok {
				offer.mimes += {kind}
			}
		}
	} else {
		for i in 0 ..< MAX_SOURCES {
			if b.sources[i] == 0 || ev.object != b.sources[i] {
				continue
			}
			switch ev.opcode {
			case SOURCE_SEND:
				fd, e := wayland.take_fd(&b.conn)
				if e != nil {
					return map_error(e)
				}
				if ev.object != b.source {
					_ = linux.close(fd)
					return nil
				}
				mime, me := wayland.read_string(&ev.args)
				if me != .None {
					_ = linux.close(fd)
					return Platform_Error.Connection_Lost
				}
				start_outgoing(b, fd, mime)
			case SOURCE_CANCELLED:
				e := simple_request(b, ev.object, SOURCE_DESTROY)
				if ev.object == b.source {
					abort_sends(b)
					b.source = 0
					clear(&b.owned)
				}
				for j in i ..< MAX_SOURCES - 1 {
					b.sources[j] = b.sources[j + 1]
				}
				b.sources[MAX_SOURCES - 1] = 0
				return e
			case:
			}
			break
		}
	}
	return nil
}
