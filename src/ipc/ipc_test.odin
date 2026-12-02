#+private
package ipc

import "core:testing"

// Checks the exact wire representation of a toggle command.
@(test)
test_encode_toggle :: proc(t: ^testing.T) {
	buf: [64]byte
	n, err := encode_command(buf[:], .Toggle)
	testing.expect_value(t, err, .None)
	testing.expect_value(t, n, 5)
	expected := [5]byte{1, 0, 0, 0, 0}
	for value, i in expected {
		testing.expect_value(t, buf[i], value)
	}
}

// Checks every empty command round trips through its header.
@(test)
test_command_round_trip :: proc(t: ^testing.T) {
	kinds := [?]Command_Kind {
		.Toggle,
		.Show,
		.Hide,
		.Quit,
		.Status,
		.Popup_Hidden,
		.Popup_Reload,
		.Popup_Settings,
		.Popup_Ready,
	}
	for kind in kinds {
		buf: [64]byte
		n, err := encode_command(buf[:], kind)
		testing.expect_value(t, err, .None)
		header, decode_err := decode_header(buf[:n])
		testing.expect_value(t, decode_err, .None)
		testing.expect_value(t, header.kind, kind)
		testing.expect_value(t, header.payload_len, 0)
	}
}

// Checks invalid command kinds are rejected.
@(test)
test_encode_command_invalid :: proc(t: ^testing.T) {
	buf: [64]byte
	_, push_err := encode_command(buf[:], .Push_Clipboard)
	_, status_err := encode_command(buf[:], .Status_Reply)
	_, none_err := encode_command(buf[:], .None)
	testing.expect_value(t, push_err, .Bad_Payload_Length)
	testing.expect_value(t, status_err, .Bad_Payload_Length)
	testing.expect_value(t, none_err, .Unknown_Kind)
}

// Checks incomplete headers are rejected.
@(test)
test_header_truncated :: proc(t: ^testing.T) {
	buf: [HEADER_SIZE]byte
	for i in 0 ..< HEADER_SIZE {
		_, err := decode_header(buf[:i])
		testing.expect_value(t, err, .Truncated)
	}
}

// Checks invalid raw kind bytes are rejected.
@(test)
test_header_unknown_kind :: proc(t: ^testing.T) {
	buf: [HEADER_SIZE]byte
	kinds := [3]byte{0, u8(max(Command_Kind)) + 1, 255}
	for kind in kinds {
		buf[0] = kind
		_, err := decode_header(buf[:])
		testing.expect_value(t, err, .Unknown_Kind)
	}
}

// Checks header length restrictions and the maximum payload.
@(test)
test_header_bad_lengths :: proc(t: ^testing.T) {
	buf := [5]byte{1, 1, 1, 0, 0}
	_, command_err := decode_header(buf[:])
	testing.expect_value(t, command_err, .Bad_Payload_Length)
	buf = {6, 1, 0, 0, 4}
	_, large_err := decode_header(buf[:])
	testing.expect_value(t, large_err, .Payload_Too_Large)
	buf = {7, 8, 0, 0, 0}
	_, status_err := decode_header(buf[:])
	testing.expect_value(t, status_err, .Bad_Payload_Length)
}

// Checks clipboard frames with and without data round trip.
@(test)
test_push_round_trip :: proc(t: ^testing.T) {
	values := [2]string{"hello", ""}
	for data in values {
		buf: [64]byte
		original := Push_Clipboard {
			mime = "text/plain;charset=utf-8",
			data = transmute([]byte)data,
		}
		n, err := encode_push(buf[:], original)
		testing.expect_value(t, err, .None)
		header, header_err := decode_header(buf[:n])
		testing.expect_value(t, header_err, .None)
		testing.expect_value(t, header.kind, .Push_Clipboard)
		testing.expect_value(t, int(header.payload_len), n - HEADER_SIZE)
		push, decode_err := decode_push(buf[HEADER_SIZE:n])
		testing.expect_value(t, decode_err, .None)
		testing.expect_value(t, push.mime, original.mime)
		testing.expect_value(t, string(push.data), string(original.data))
	}
}

// Checks clipboard encoding rejects invalid inputs and short output.
@(test)
test_encode_push_errors :: proc(t: ^testing.T) {
	buf: [64]byte
	mime: [256]byte
	_, empty_err := encode_push(buf[:], {})
	_, long_err := encode_push(buf[:], {mime = string(mime[:])})
	_, small_err := encode_push(buf[:5], {mime = "text/plain"})
	testing.expect_value(t, empty_err, .Bad_Mime)
	testing.expect_value(t, long_err, .Bad_Mime)
	testing.expect_value(t, small_err, .Buffer_Too_Small)
}

// Checks malformed clipboard payloads are rejected.
@(test)
test_decode_push_errors :: proc(t: ^testing.T) {
	buf := [2]byte{5, 'a'}
	_, empty_err := decode_push(buf[:0])
	_, short_err := decode_push(buf[:])
	buf[0] = 0
	_, mime_err := decode_push(buf[:1])
	testing.expect_value(t, empty_err, .Truncated)
	testing.expect_value(t, mime_err, .Bad_Mime)
	testing.expect_value(t, short_err, .Truncated)
}

// Checks status replies round trip and reject invalid inputs.
@(test)
test_status :: proc(t: ^testing.T) {
	buf: [64]byte
	original := Status_Info {
		pid           = 4242,
		item_count    = 7,
		popup_visible = true,
	}
	n, err := encode_status(buf[:], original)
	testing.expect_value(t, err, .None)
	testing.expect_value(t, n, 14)
	header, header_err := decode_header(buf[:n])
	testing.expect_value(t, header_err, .None)
	testing.expect_value(t, header.kind, .Status_Reply)
	info, decode_err := decode_status(buf[HEADER_SIZE:n])
	testing.expect_value(t, decode_err, .None)
	testing.expect_value(t, info, original)
	_, length_err := decode_status(buf[HEADER_SIZE:HEADER_SIZE + 8])
	testing.expect_value(t, length_err, .Bad_Payload_Length)
	buf[13] = 2
	_, value_err := decode_status(buf[HEADER_SIZE:n])
	testing.expect_value(t, value_err, .Bad_Value)
	_, small_err := encode_status(buf[:13], original)
	testing.expect_value(t, small_err, .Buffer_Too_Small)
}

// Checks toggle length boundaries and token control bytes.
@(test)
test_toggle_token :: proc(t: ^testing.T) {
	for length in ([3]u32{0, 1, MAX_TOKEN}) {
		testing.expect_value(t, validate_header({.Toggle, length}), .None)
	}
	testing.expect_value(t, validate_header({.Toggle, MAX_TOKEN + 1}), .Bad_Payload_Length)
	testing.expect_value(t, validate_header({.Show, 1}), .Bad_Payload_Length)
	testing.expect_value(t, validate_token(transmute([]byte)string("token-123")), .None)
	for i in 0 ..< 256 {
		b := [1]byte{byte(i)}
		expected := Frame_Error.Bad_Value if i < 0x20 || i == 0x7f else Frame_Error.None
		testing.expect_value(t, validate_token(b[:]), expected)
	}
}

// Checks popup action frames and their payload length restrictions.
@(test)
test_popup_frames :: proc(t: ^testing.T) {
	for kind in ([3]Command_Kind{.Popup_Copied, .Popup_Pin, .Popup_Delete}) {
		buf: [HEADER_SIZE + 8]byte
		n, err := encode_popup_hash(buf[:], kind, 0x123456789abcdef0)
		testing.expect_value(t, err, .None)
		header, header_err := decode_header(buf[:n])
		testing.expect_value(t, header_err, .None)
		testing.expect_value(t, header.kind, kind)
		hash, hash_err := decode_popup_hash(buf[HEADER_SIZE:n])
		testing.expect_value(t, hash_err, .None)
		testing.expect_value(t, hash, u64(0x123456789abcdef0))
		_, short_err := decode_popup_hash(buf[HEADER_SIZE:n - 1])
		testing.expect_value(t, short_err, .Bad_Payload_Length)
		buf[1] = 7
		_, length_err := decode_header(buf[:])
		testing.expect_value(t, length_err, .Bad_Payload_Length)
	}
	for kind in ([?]Command_Kind{.Popup_Hidden, .Popup_Reload, .Popup_Settings, .Popup_Ready}) {
		testing.expect_value(t, validate_header({kind, 1}), .Bad_Payload_Length)
	}
}
