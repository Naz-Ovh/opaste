package popup

import "../../store"
import "base:runtime"
import "core:unicode/utf8"

// Maximum search query size in bytes.
QUERY_MAX :: 256
// Maximum accelerator storage size in bytes.
HOTKEY_MAX :: 64
// Keyboard commands understood by the popup.
Key :: enum u8 {
	None,
	Up,
	Down,
	Left,
	Right,
	Page_Up,
	Page_Down,
	Home,
	End,
	Enter,
	Escape,
	Backspace,
	Delete,
	Tab,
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
// A key command, typed text, and keysym name.
Key_Event :: struct {
	key:  Key,
	mods: Modifiers,
	text: string,
	name: string,
}
// Current popup screen.
Screen :: enum u8 {
	List,
	Settings,
}
// Keyboard focus on the list screen.
Focus :: enum u8 {
	List,
	Delete,
	Settings_Button,
}
// Keyboard focus on the settings screen.
Setting :: enum u8 {
	Back,
	Theme,
	Limit,
	Hotkey,
	Reset,
}
// A contiguous run of results.
Page :: struct {
	start, count: int,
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
// Requests changing the theme.
Set_Theme :: struct {
	theme: int,
}
// Requests changing the history limit.
Set_Limit :: struct {
	index: int,
}
// Requests changing the accelerator; the string borrows popup storage.
Set_Hotkey :: struct {
	accel: string,
}
// Requests restoring the default accelerator.
Reset_Hotkey :: struct {}
// An action for the popup's caller; nil means no action.
Action :: union {
	Redraw,
	Copy,
	Close,
	Delete,
	Toggle_Pin,
	Set_Theme,
	Set_Limit,
	Set_Hotkey,
	Reset_Hotkey,
}
// Owned popup state; its zero value is closed.
Popup :: struct {
	// Allocator and search results.
	allocator:                runtime.Allocator,
	query_buf:                [QUERY_MAX]byte,
	query_len:                int,
	results:                  []store.Clip_Handle,
	selected:                 int,
	// Pagination and list focus.
	pages:                    [dynamic]Page,
	page:                     int,
	page_height:              i32,
	screen:                   Screen,
	focus:                    Focus,
	// Settings values and keyboard focus.
	setting:                  Setting,
	theme, theme_count:       int,
	limit_index, limit_count: int,
	hotkey_buf:               [HOTKEY_MAX]byte,
	hotkey_len:               int,
	recording:                bool,
	needs_modifier:           bool,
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
	p.pages = make([dynamic]Page, allocator)
	p.results = store.filter(s, "", allocator) or_return
	return nil
}

// Releases popup results and resets its state.
close :: proc(p: ^Popup) {
	if p.results != nil {
		delete(p.results, p.allocator)
	}
	delete(p.pages)
	p^ = {}
}

// Returns the current query as a borrowed string.
query :: proc(p: ^Popup) -> string {
	return string(p.query_buf[:p.query_len])
}

// Returns the selected handle, if any.
selected_handle :: proc(p: ^Popup) -> (store.Clip_Handle, bool) {
	if p.selected < 0 || p.selected >= len(p.results) {
		return {}, false
	}
	return p.results[p.selected], true
}

// Replaces the result list for the current query.
@(private, require_results)
refilter :: proc(p: ^Popup, s: ^store.Store) -> runtime.Allocator_Error {
	results := store.filter(s, query(p), p.allocator) or_return
	delete(p.results, p.allocator)
	p.results = results
	p.selected = clamp(p.selected, 0, max(len(results) - 1, 0))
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
	if p.screen == .Settings {
		return settings_key(p, ev), nil
	}
	switch ev.key {
	case .Up:
		return move_selection(p, -1), nil
	case .Down:
		return move_selection(p, 1), nil
	case .Left, .Page_Up:
		return pick_page(p, p.page - 1), nil
	case .Right, .Page_Down:
		return pick_page(p, p.page + 1), nil
	case .Home, .End:
		if len(p.pages) > 0 && p.pages[p.page].count > 0 {
			page := p.pages[p.page]
			selected := page.start
			if ev.key == .End {
				selected += page.count - 1
			}
			return move_selection(p, selected - p.selected), nil
		}
	case .Tab:
		delta := 1
		if .Shift in ev.mods {
			delta = -1
		}
		p.focus = Focus((int(p.focus) + delta + 3) % 3)
		return Redraw{}, nil
	case .Enter:
		switch p.focus {
		case .List:
			if h, ok := selected_handle(p); ok {
				return Copy{h}, nil
			}
		case .Delete:
			if h, ok := selected_handle(p); ok {
				return Delete{h}, nil
			}
		case .Settings_Button:
			return open_settings(p), nil
		}
	case .Delete:
		if h, ok := selected_handle(p); ok {
			return Delete{h}, nil
		}
	case .Escape:
		if p.query_len == 0 {
			return Close{}, nil
		}
		p.query_len = 0
		refilter(p, s) or_return
		p.selected, p.page = 0, 0
		return Redraw{}, nil
	case .Backspace:
		p.focus = .List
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
		p.selected, p.page = 0, 0
		return Redraw{}, nil
	case .None:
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
		p.selected, p.page, p.focus = 0, 0, .List
		return Redraw{}, nil
	}
	return nil, nil
}

// Refreshes results after the history changes.
@(require_results)
refresh :: proc(p: ^Popup, s: ^store.Store) -> runtime.Allocator_Error {
	return refilter(p, s)
}
