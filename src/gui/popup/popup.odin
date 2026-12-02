package popup

import "../../store"
import "base:runtime"
import "core:unicode/utf8"

// Maximum search query size in bytes.
QUERY_MAX :: 256
// Keyboard commands understood by the popup.
Key :: enum u8 {
	None,
	Up,
	Down,
	Page_Up,
	Page_Down,
	Home,
	End,
	Enter,
	Escape,
	Backspace,
	Delete,
}
// Keyboard modifiers understood by the popup.
Modifier :: enum u8 {
	Ctrl,
	Shift,
	Alt,
	Super,
}
// Active keyboard modifiers.
Modifiers :: bit_set[Modifier;u8]
// A key command or its unmodified typed text.
Key_Event :: struct {
	key:  Key,
	mods: Modifiers,
	text: string,
}
// Requests a redraw.
Redraw :: struct {}
// Requests copying a history entry.
Copy :: struct {
	handle: store.Clip_Handle,
}
// Requests closing the popup.
Close :: struct {}
// Requests deletion of a history entry.
Delete :: struct {
	handle: store.Clip_Handle,
}
// Requests toggling the pin on a history entry.
Toggle_Pin :: struct {
	handle: store.Clip_Handle,
}
// An action for the popup's caller; nil means no action.
Action :: union {
	Redraw,
	Copy,
	Close,
	Delete,
	Toggle_Pin,
}
// Owned popup state; its zero value is closed.
Popup :: struct {
	allocator:    runtime.Allocator,
	query_buf:    [QUERY_MAX]byte,
	query_len:    int,
	results:      []store.Clip_Handle,
	selected:     int,
	top:          int,
	visible_rows: int,
}

// Opens a popup with all history entries.
@(require_results)
open :: proc(
	p: ^Popup,
	s: ^store.Store,
	allocator := context.allocator,
) -> runtime.Allocator_Error {
	p^ = {}
	p.allocator = allocator
	p.results = store.filter(s, "", allocator) or_return
	return nil
}

// Releases popup results and resets its state.
close :: proc(p: ^Popup) {
	if p.results != nil {
		delete(p.results, p.allocator)
	}
	p^ = {}
}

// Returns the current query as a borrowed string.
query :: proc(p: ^Popup) -> string {
	return string(p.query_buf[:p.query_len])
}

// Returns the currently visible result handles.
visible :: proc(p: ^Popup) -> []store.Clip_Handle {
	start := clamp(p.top, 0, len(p.results))
	return p.results[start:min(start + max(p.visible_rows, 1), len(p.results))]
}

// Returns the selected handle, if any.
selected_handle :: proc(p: ^Popup) -> (store.Clip_Handle, bool) {
	if p.selected < 0 || p.selected >= len(p.results) {
		return {}, false
	}
	return p.results[p.selected], true
}

// Keeps the selected row within the viewport.
@(private)
keep_in_view :: proc(p: ^Popup) {
	rows := max(p.visible_rows, 1)
	if p.selected < p.top {
		p.top = p.selected
	} else if p.selected >= p.top + rows {
		p.top = p.selected - rows + 1
	}
	p.top = max(p.top, 0)
}

// Sets the viewport height and reveals the selected row.
set_visible_rows :: proc(p: ^Popup, rows: int) {
	p.visible_rows = max(rows, 1)
	keep_in_view(p)
}

// Replaces the result list for the current query.
@(private, require_results)
refilter :: proc(p: ^Popup, s: ^store.Store) -> runtime.Allocator_Error {
	results := store.filter(s, query(p), p.allocator) or_return
	delete(p.results, p.allocator)
	p.results = results
	p.selected = clamp(p.selected, 0, max(len(results) - 1, 0))
	keep_in_view(p)
	return nil
}

// Processes one keyboard event and returns the caller's action.
@(require_results)
handle_key :: proc(
	p: ^Popup,
	s: ^store.Store,
	ev: Key_Event,
) -> (
	action: Action,
	err: store.Error,
) {
	if ev.key != .None {
		switch ev.key {
		case .None:
		case .Escape:
			return Close{}, nil
		case .Enter:
			if h, ok := selected_handle(p); ok {
				return Copy{h}, nil
			}
		case .Up, .Down, .Page_Up, .Page_Down, .Home, .End:
			if len(p.results) == 0 {
				return nil, nil
			}
			selected := p.selected
			#partial switch ev.key {
			case .Up:
				selected -= 1
			case .Down:
				selected += 1
			case .Page_Up:
				selected -= max(p.visible_rows, 1)
			case .Page_Down:
				selected += max(p.visible_rows, 1)
			case .Home:
				selected = 0
			case .End:
				selected = len(p.results) - 1
			case:
			}
			selected = clamp(selected, 0, len(p.results) - 1)
			if selected != p.selected {
				p.selected = selected
				keep_in_view(p)
				return Redraw{}, nil
			}
		case .Backspace:
			if p.query_len == 0 {
				return nil, nil
			}
			if .Ctrl in ev.mods {
				p.query_len = 0
			} else {
				_, size := utf8.decode_last_rune_in_string(query(p))
				p.query_len -= size
			}
			refilter(p, s) or_return
			return Redraw{}, nil
		case .Delete:
			if h, ok := selected_handle(p); ok {
				return Delete{h}, nil
			}
		}
		return nil, nil
	}
	if .Ctrl in ev.mods && (ev.text == "p" || ev.text == "P") {
		if h, ok := selected_handle(p); ok {
			return Toggle_Pin{h}, nil
		}
		return nil, nil
	}
	if .Ctrl in ev.mods ||
	   .Alt in ev.mods ||
	   .Super in ev.mods ||
	   len(ev.text) == 0 ||
	   len(ev.text) > QUERY_MAX - p.query_len {
		return nil, nil
	}
	for b in transmute([]u8)ev.text {
		if b < 0x20 || b == 0x7f {
			return nil, nil
		}
	}
	copy(p.query_buf[p.query_len:], transmute([]u8)ev.text)
	p.query_len += len(ev.text)
	refilter(p, s) or_return
	p.selected = 0
	p.top = 0
	return Redraw{}, nil
}

// Selects and copies a visible row.
click_row :: proc(p: ^Popup, row: int) -> Action {
	if row < 0 || row >= len(visible(p)) {
		return nil
	}
	p.selected = p.top + row
	return Copy{p.results[p.selected]}
}

// Scrolls the viewport without changing selection.
scroll :: proc(p: ^Popup, rows: int) -> Action {
	top := clamp(p.top + rows, 0, max(0, len(p.results) - max(p.visible_rows, 1)))
	if top == p.top {
		return nil
	}
	p.top = top
	return Redraw{}
}

// Refreshes results after the history changes.
@(require_results)
refresh :: proc(p: ^Popup, s: ^store.Store) -> runtime.Allocator_Error {
	return refilter(p, s)
}
