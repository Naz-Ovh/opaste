#+private
package popup

import "../../store"
import "core:os"
import "core:testing"

// Creates a temporary directory for a store test.
make_test_dir :: proc(t: ^testing.T) -> string {
	dir, err := os.make_directory_temp("", "opaste-ui-test-*", context.allocator)
	testing.expect(t, err == nil)
	return dir
}

// Removes a test directory and frees its path.
remove_test_dir :: proc(dir: string) {
	_ = os.remove_all(dir)
	delete(dir)
}

// Sends a key and checks that processing succeeded.
key :: proc(t: ^testing.T, p: ^Popup, s: ^store.Store, ev: Key_Event) -> Action {
	action, err := handle_key(p, s, ev)
	testing.expect(t, err == nil)
	return action
}

// Creates a history entry and checks that insertion succeeded.
push :: proc(t: ^testing.T, s: ^store.Store, text: string) -> store.Clip_Handle {
	h, err := store.push_text(s, text, 0)
	testing.expect(t, err == nil)
	return h
}

// Populates and opens a five-entry popup with three pages.
setup_pages :: proc(t: ^testing.T, s: ^store.Store, p: ^Popup) {
	for text in ([5]string{"a", "b", "c", "d", "e"}) {
		_ = push(t, s, text)
	}
	testing.expect(t, open(p, s) == nil)
	testing.expect(t, paginate(p, []i32{36, 52, 72, 36, 36}, 120, 4) == nil)
}

@(test)
// Checks mixed-height packing, a single page, and an empty page.
test_paginate :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: store.Store
	testing.expect(t, store.init(&s, dir) == nil)
	defer store.destroy(&s)
	p: Popup
	setup_pages(t, &s, &p)
	defer close(&p)
	// The page heights are 36+4+52=92, 72+4+36=112, and 36.
	testing.expect(t, page_count(&p) == 3 && p.page_height == 112)
	testing.expect(
		t,
		p.pages[0] == (Page{0, 2}) && p.pages[1] == (Page{2, 2}) && p.pages[2] == (Page{4, 1}),
	)
	testing.expect(t, paginate(&p, []i32{36, 52, 72, 36, 36}, 300, 4) == nil)
	testing.expect(t, page_count(&p) == 1 && p.pages[0] == (Page{0, 5}) && p.page_height == 248)
	_ = key(t, &p, &s, {text = "no match"})
	testing.expect(t, paginate(&p, nil, 120, 4) == nil)
	testing.expect(t, page_count(&p) == 1 && p.pages[0] == (Page{0, 0}) && len(visible(&p)) == 0)
}

@(test)
// Checks selection movement across pages and at both ends.
test_selection :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: store.Store
	testing.expect(t, store.init(&s, dir) == nil)
	defer store.destroy(&s)
	p: Popup
	setup_pages(t, &s, &p)
	defer close(&p)
	testing.expect(t, key(t, &p, &s, {key = .Up}) == nil)
	_ = key(t, &p, &s, {key = .Down})
	_ = key(t, &p, &s, {key = .Down})
	testing.expect(t, p.selected == 2 && p.page == 1 && selected_row(&p) == 0)
	_ = key(t, &p, &s, {key = .Up})
	testing.expect(t, p.selected == 1 && p.page == 0)
	p.selected = 4
	p.page = 2
	testing.expect(t, key(t, &p, &s, {key = .Down}) == nil && p.selected == 4)
}

@(test)
// Checks page keys and page-local Home and End.
test_page_keys :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: store.Store
	testing.expect(t, store.init(&s, dir) == nil)
	defer store.destroy(&s)
	p: Popup
	setup_pages(t, &s, &p)
	defer close(&p)
	testing.expect(
		t,
		key(t, &p, &s, {key = .Left}) == nil && key(t, &p, &s, {key = .Page_Up}) == nil,
	)
	_ = key(t, &p, &s, {key = .Right})
	testing.expect(t, p.page == 1 && p.selected == 2)
	_ = key(t, &p, &s, {key = .Page_Down})
	testing.expect(t, p.page == 2 && p.selected == 4)
	testing.expect(
		t,
		key(t, &p, &s, {key = .Right}) == nil && key(t, &p, &s, {key = .Page_Down}) == nil,
	)
	_ = key(t, &p, &s, {key = .Page_Up})
	testing.expect(t, p.page == 1 && p.selected == 2)
	_ = key(t, &p, &s, {key = .End})
	testing.expect(t, p.page == 1 && p.selected == 3)
	_ = key(t, &p, &s, {key = .Home})
	testing.expect(t, p.page == 1 && p.selected == 2)
	_ = key(t, &p, &s, {key = .Left})
	testing.expect(t, p.page == 0 && p.selected == 0)
}

@(test)
// Checks focus cycling in both directions and focused Enter actions.
test_focus :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: store.Store
	testing.expect(t, store.init(&s, dir) == nil)
	defer store.destroy(&s)
	p: Popup
	setup_pages(t, &s, &p)
	defer close(&p)
	copied, copy_ok := key(t, &p, &s, {key = .Enter}).(Copy)
	testing.expect(t, copy_ok && copied.handle == p.results[0])
	_ = key(t, &p, &s, {key = .Tab})
	testing.expect(t, p.focus == .Delete)
	deleted, delete_ok := key(t, &p, &s, {key = .Enter}).(Delete)
	testing.expect(t, delete_ok && deleted.handle == p.results[0])
	_ = key(t, &p, &s, {key = .Tab})
	testing.expect(t, p.focus == .Settings_Button)
	_ = key(t, &p, &s, {key = .Tab})
	testing.expect(t, p.focus == .List)
	_ = key(t, &p, &s, {key = .Tab, mods = {.Shift}})
	testing.expect(t, p.focus == .Settings_Button)
	_ = key(t, &p, &s, {key = .Tab, mods = {.Shift}})
	testing.expect(t, p.focus == .Delete)
	_ = key(t, &p, &s, {key = .Tab, mods = {.Shift}})
	testing.expect(t, p.focus == .List)
	_ = key(t, &p, &s, {key = .Tab, mods = {.Shift}})
	_ = key(t, &p, &s, {key = .Enter})
	testing.expect(t, p.screen == .Settings)
}

@(test)
// Checks row and delete clicks within and outside the current page.
test_clicks :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: store.Store
	testing.expect(t, store.init(&s, dir) == nil)
	defer store.destroy(&s)
	p: Popup
	setup_pages(t, &s, &p)
	defer close(&p)
	_ = pick_page(&p, 1)
	testing.expect(t, click_row(&p, -1) == nil && click_row(&p, 2) == nil)
	testing.expect(t, click_delete(&p, -1) == nil && click_delete(&p, 2) == nil)
	copied, ok := click_row(&p, 1).(Copy)
	testing.expect(t, ok && copied.handle == p.results[3] && p.selected == 3 && p.focus == .List)
	deleted, delete_ok := click_delete(&p, 0).(Delete)
	testing.expect(
		t,
		delete_ok && deleted.handle == p.results[2] && p.selected == 2 && p.focus == .Delete,
	)
}

@(test)
// Checks typing and the two Escape behaviors.
test_query_keys :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: store.Store
	testing.expect(t, store.init(&s, dir) == nil)
	defer store.destroy(&s)
	p: Popup
	setup_pages(t, &s, &p)
	defer close(&p)
	_ = pick_page(&p, 2)
	p.focus = .Delete
	_, redrawn := key(t, &p, &s, {text = "a"}).(Redraw)
	testing.expect(
		t,
		redrawn && query(&p) == "a" && p.selected == 0 && p.page == 0 && p.focus == .List,
	)
	p.selected, p.page = 1, 1
	_, redrawn = key(t, &p, &s, {key = .Escape}).(Redraw)
	testing.expect(t, redrawn && query(&p) == "" && p.selected == 0 && p.page == 0)
	_, closed := key(t, &p, &s, {key = .Escape}).(Close)
	testing.expect(t, closed)
}

@(test)
// Checks settings navigation, theme and limit changes, and Enter actions.
test_settings_navigation :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: store.Store
	testing.expect(t, store.init(&s, dir) == nil)
	defer store.destroy(&s)
	p: Popup
	testing.expect(t, open(&p, &s) == nil)
	defer close(&p)
	set_settings(&p, 0, 6, 0, 6, "<Super>v")
	_, redraw := open_settings(&p).(Redraw)
	testing.expect(t, redraw && p.screen == .Settings && p.setting == .Theme)
	testing.expect(t, key(t, &p, &s, {key = .Left}) == nil)
	theme, ok := key(t, &p, &s, {key = .Right}).(Set_Theme)
	testing.expect(t, ok && theme.theme == 1)
	theme, ok = key(t, &p, &s, {key = .Left}).(Set_Theme)
	testing.expect(t, ok && theme.theme == 0)
	set_settings(&p, 5, 6, 0, 6, "<Super>v")
	testing.expect(t, key(t, &p, &s, {key = .Right}) == nil)
	_ = key(t, &p, &s, {key = .Down})
	testing.expect(t, p.setting == .Limit && key(t, &p, &s, {key = .Left}) == nil)
	limit, limit_ok := key(t, &p, &s, {key = .Right}).(Set_Limit)
	testing.expect(t, limit_ok && limit.index == 1)
	limit, limit_ok = key(t, &p, &s, {key = .Left}).(Set_Limit)
	testing.expect(t, limit_ok && limit.index == 0)
	set_settings(&p, 5, 6, 5, 6, "<Super>v")
	testing.expect(t, key(t, &p, &s, {key = .Right}) == nil)
	_ = key(t, &p, &s, {key = .Down})
	_ = key(t, &p, &s, {key = .Down})
	testing.expect(t, p.setting == .Reset && key(t, &p, &s, {key = .Down}) == nil)
	_, reset := key(t, &p, &s, {key = .Enter}).(Reset_Hotkey)
	testing.expect(t, reset)
	_ = key(t, &p, &s, {key = .Tab})
	testing.expect(t, p.setting == .Back && key(t, &p, &s, {key = .Up}) == nil)
	_ = key(t, &p, &s, {key = .Tab, mods = {.Shift}})
	testing.expect(t, p.setting == .Reset)
	_ = key(t, &p, &s, {key = .Up})
	testing.expect(t, p.setting == .Hotkey)
	_ = key(t, &p, &s, {key = .Tab})
	_ = key(t, &p, &s, {key = .Tab})
	testing.expect(t, p.setting == .Back)
	_, redraw = key(t, &p, &s, {key = .Enter}).(Redraw)
	testing.expect(t, redraw && p.screen == .List && p.focus == .List)
}

@(test)
// Checks recording cancellation, modifier validation, and accelerator formatting.
test_hotkey_recording :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: store.Store
	testing.expect(t, store.init(&s, dir) == nil)
	defer store.destroy(&s)
	p: Popup
	testing.expect(t, open(&p, &s) == nil)
	defer close(&p)
	set_settings(&p, 0, 6, 0, 6, "<Control>x")
	_ = open_settings(&p)
	_ = key(t, &p, &s, {key = .Down})
	_ = key(t, &p, &s, {key = .Down})
	_, redraw := key(t, &p, &s, {key = .Enter}).(Redraw)
	testing.expect(t, redraw && p.setting == .Hotkey && p.recording)
	_, redraw = key(t, &p, &s, {key = .Escape}).(Redraw)
	testing.expect(t, redraw && !p.recording && hotkey(&p) == "<Control>x")
	_ = key(t, &p, &s, {key = .Enter})
	_, redraw = key(t, &p, &s, {name = "v"}).(Redraw)
	testing.expect(t, redraw && p.recording && p.needs_modifier)
	testing.expect(t, key(t, &p, &s, {name = "Super_L", mods = {.Super}}) == nil && p.recording)
	hot, ok := key(t, &p, &s, {name = "V", mods = {.Super, .Shift}}).(Set_Hotkey)
	testing.expect(t, ok && hot.accel == "<Super><Shift>v" && !p.recording && !p.needs_modifier)
	_ = key(t, &p, &s, {key = .Enter})
	hot, ok = key(t, &p, &s, {name = "F5", mods = {.Ctrl, .Alt}}).(Set_Hotkey)
	testing.expect(t, ok && hot.accel == "<Control><Alt>F5" && !p.recording)
}

// Checks hover selection and unchanged focus on the current page.
@(test)
test_hover_row :: proc(t: ^testing.T) {
	s: store.Store
	p: Popup
	setup_pages(t, &s, &p)
	defer store.destroy(&s)
	defer close(&p)
	p.page = 1
	p.focus = .Delete
	action := hover_row(&p, 1)
	_, redraw := action.(Redraw)
	testing.expect(t, redraw && p.selected == 3 && p.page == 1 && p.focus == .Delete)
	testing.expect(t, hover_row(&p, 1) == nil)
	testing.expect(t, hover_row(&p, -1) == nil && hover_row(&p, 2) == nil)
	testing.expect(t, p.selected == 3 && p.page == 1 && p.focus == .Delete)
}
