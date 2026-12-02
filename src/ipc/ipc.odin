package ipc

import "core:encoding/endian"

// Number of bytes in a frame header.
HEADER_SIZE :: 5
// Largest accepted payload in bytes.
MAX_PAYLOAD :: 64 * 1024 * 1024
// Largest activation token in bytes.
MAX_TOKEN :: 256
// Largest MIME string in bytes.
MAX_MIME :: 255
// Number of bytes in a status payload.
STATUS_PAYLOAD_SIZE :: 9

// Identifies the contents of a frame.
Command_Kind :: enum u8 {
	None           = 0,
	Toggle         = 1,
	Show           = 2,
	Hide           = 3,
	Quit           = 4,
	Status         = 5,
	Push_Clipboard = 6,
	Status_Reply   = 7,
	Popup_Copied   = 8,
	Popup_Pin      = 9,
	Popup_Delete   = 10,
	Popup_Hidden   = 11,
	Popup_Reload   = 12,
	// The popup saved new settings.
	Popup_Settings = 13,
	// The popup submitted its first frame.
	Popup_Ready    = 14,
}

// Transport-specific failures.
Socket_Error :: enum u8 {
	None,
	No_Runtime_Dir,
	Path_Too_Long,
	Already_Running,
	Not_Running,
	Peer_Closed,
	Timed_Out,
}

// Failures returned while encoding or decoding frames.
Frame_Error :: enum u8 {
	None,
	Truncated,
	Unknown_Kind,
	Bad_Payload_Length,
	Payload_Too_Large,
	Bad_Mime,
	Bad_Value,
	Buffer_Too_Small,
}

// Identifies a frame and its payload length.
Header :: struct {
	kind:        Command_Kind,
	payload_len: u32,
}

// Decoded fields are views into the payload buffer, valid only while that buffer is.
Push_Clipboard :: struct {
	mime: string,
	data: []byte,
}

// Reports daemon status.
Status_Info :: struct {
	pid:           u32,
	item_count:    u32,
	popup_visible: bool,
}

// Validates a frame kind and its payload length.
@(private)
@(require_results)
validate_header :: proc(header: Header) -> Frame_Error {
	if header.payload_len > MAX_PAYLOAD {
		return .Payload_Too_Large
	}
	switch header.kind {
	case .None:
		return .Unknown_Kind
	case .Toggle:
		if header.payload_len > MAX_TOKEN {
			return .Bad_Payload_Length
		}
	case .Show, .Hide, .Quit, .Status, .Popup_Hidden, .Popup_Reload, .Popup_Settings, .Popup_Ready:
		if header.payload_len != 0 {
			return .Bad_Payload_Length
		}
	case .Push_Clipboard:
		if header.payload_len < 2 {
			return .Bad_Payload_Length
		}
	case .Popup_Copied, .Popup_Pin, .Popup_Delete:
		if header.payload_len != 8 {
			return .Bad_Payload_Length
		}
	case .Status_Reply:
		if header.payload_len != STATUS_PAYLOAD_SIZE {
			return .Bad_Payload_Length
		}
	}
	return .None
}

// Rejects control bytes in an activation token.
@(require_results)
validate_token :: proc(payload: []byte) -> Frame_Error {
	for b in payload {
		if b < 0x20 || b == 0x7f {
			return .Bad_Value
		}
	}
	return .None
}

// Encodes a validated header into the supplied buffer.
@(require_results)
encode_header :: proc(buf: []byte, header: Header) -> (n: int, err: Frame_Error) {
	if validation := validate_header(header); validation != .None {
		return 0, validation
	}
	if len(buf) < HEADER_SIZE {
		return 0, .Buffer_Too_Small
	}
	buf[0] = u8(header.kind)
	_ = endian.put_u32(buf[1:5], .Little, header.payload_len)
	return HEADER_SIZE, .None
}

// Decodes and validates a header from the start of a buffer.
@(require_results)
decode_header :: proc(buf: []byte) -> (header: Header, err: Frame_Error) {
	if len(buf) < HEADER_SIZE {
		return {}, .Truncated
	}
	if buf[0] < 1 || buf[0] > u8(max(Command_Kind)) {
		return {}, .Unknown_Kind
	}
	header.kind = Command_Kind(buf[0])
	header.payload_len, _ = endian.get_u32(buf[1:5], .Little)
	return header, validate_header(header)
}

// Encodes an empty-payload command.
@(require_results)
encode_command :: proc(buf: []byte, kind: Command_Kind) -> (n: int, err: Frame_Error) {
	return encode_header(buf, Header{kind = kind})
}

// Returns the size required to encode a clipboard frame.
@(require_results)
push_frame_size :: proc(push: Push_Clipboard) -> int {
	return HEADER_SIZE + 1 + len(push.mime) + len(push.data)
}

// Encodes a clipboard frame into the supplied buffer.
@(require_results)
encode_push :: proc(buf: []byte, push: Push_Clipboard) -> (n: int, err: Frame_Error) {
	if len(push.mime) == 0 || len(push.mime) > MAX_MIME {
		return 0, .Bad_Mime
	}
	if len(push.data) > MAX_PAYLOAD - 1 - len(push.mime) {
		return 0, .Payload_Too_Large
	}
	payload_len := 1 + len(push.mime) + len(push.data)
	total := push_frame_size(push)
	if len(buf) < total {
		return 0, .Buffer_Too_Small
	}
	_, header_err := encode_header(
		buf,
		Header{kind = .Push_Clipboard, payload_len = u32(payload_len)},
	)
	if header_err != .None {
		return 0, header_err
	}
	buf[HEADER_SIZE] = u8(len(push.mime))
	copy(buf[HEADER_SIZE + 1:], transmute([]byte)push.mime)
	copy(buf[HEADER_SIZE + 1 + len(push.mime):], push.data)
	return total, .None
}

// Decodes clipboard fields as views into the supplied payload.
@(require_results)
decode_push :: proc(payload: []byte) -> (push: Push_Clipboard, err: Frame_Error) {
	if len(payload) < 1 {
		return {}, .Truncated
	}
	mime_len := int(payload[0])
	if mime_len == 0 {
		return {}, .Bad_Mime
	}
	if len(payload) < 1 + mime_len {
		return {}, .Truncated
	}
	return {mime = string(payload[1:1 + mime_len]), data = payload[1 + mime_len:]}, .None
}

// Encodes a status reply into the supplied buffer.
@(require_results)
encode_status :: proc(buf: []byte, info: Status_Info) -> (n: int, err: Frame_Error) {
	if len(buf) < HEADER_SIZE + STATUS_PAYLOAD_SIZE {
		return 0, .Buffer_Too_Small
	}
	_, header_err := encode_header(
		buf,
		Header{kind = .Status_Reply, payload_len = STATUS_PAYLOAD_SIZE},
	)
	if header_err != .None {
		return 0, header_err
	}
	_ = endian.put_u32(buf[5:9], .Little, info.pid)
	_ = endian.put_u32(buf[9:13], .Little, info.item_count)
	buf[13] = 1 if info.popup_visible else 0
	return HEADER_SIZE + STATUS_PAYLOAD_SIZE, .None
}

// Decodes a status reply payload.
@(require_results)
decode_status :: proc(payload: []byte) -> (info: Status_Info, err: Frame_Error) {
	if len(payload) != STATUS_PAYLOAD_SIZE {
		return {}, .Bad_Payload_Length
	}
	if payload[8] > 1 {
		return {}, .Bad_Value
	}
	info.pid, _ = endian.get_u32(payload[:4], .Little)
	info.item_count, _ = endian.get_u32(payload[4:8], .Little)
	info.popup_visible = payload[8] == 1
	return info, .None
}

// Encodes a popup history action and its entry hash.
@(require_results)
encode_popup_hash :: proc(buf: []byte, kind: Command_Kind, hash: u64) -> (int, Frame_Error) {
	if kind != .Popup_Copied && kind != .Popup_Pin && kind != .Popup_Delete {
		return 0, .Unknown_Kind
	}
	if len(buf) < HEADER_SIZE + 8 {
		return 0, .Buffer_Too_Small
	}
	_, err := encode_header(buf, {kind, 8})
	if err != .None {
		return 0, err
	}
	_ = endian.put_u64(buf[HEADER_SIZE:], .Little, hash)
	return HEADER_SIZE + 8, .None
}

// Decodes the hash in a popup history action.
@(require_results)
decode_popup_hash :: proc(payload: []byte) -> (u64, Frame_Error) {
	if len(payload) != 8 {
		return 0, .Bad_Payload_Length
	}
	hash, _ := endian.get_u64(payload, .Little)
	return hash, .None
}
