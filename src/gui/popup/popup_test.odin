#+private
package popup

import "../../store"
import "core:os"
import "core:strings"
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

@(test)
// Exercises lifecycle and selection navigation.
test_open_navigation :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: store.Store
	testing.expect(t, store.init(&s, dir) == nil)
	defer store.destroy(&s)
	a := push(t, &s, "a")
	b := push(t, &s, "b")
	c := push(t, &s, "c")
	p: Popup
	close(&p)
	testing.expect(t, open(&p, &s) == nil)
	defer close(&p)
	testing.expect(
		t,
		len(p.results) == 3 && p.results[0] == c && p.results[1] == b && p.results[2] == a,
	)
	set_visible_rows(&p, 2)
	testing.expect(t, key(t, &p, &s, {key = .Down}) != nil && p.selected == 1 && p.top == 0)
	testing.expect(t, key(t, &p, &s, {key = .Page_Down}) != nil && p.selected == 2 && p.top == 1)
	testing.expect(t, key(t, &p, &s, {key = .End}) == nil)
	testing.expect(t, key(t, &p, &s, {key = .Up}) != nil && p.selected == 1)
	testing.expect(t, key(t, &p, &s, {key = .Home}) != nil && p.selected == 0 && p.top == 0)
	testing.expect(t, key(t, &p, &s, {key = .Up}) == nil)
	close(&p)
	close(&p)
}

@(test)
// Exercises query editing and ignored input.
test_query :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: store.Store
	testing.expect(t, store.init(&s, dir) == nil)
	defer store.destroy(&s)
	_ = push(t, &s, "বাংলা")
	_ = push(t, &s, "other")
	p: Popup
	testing.expect(t, open(&p, &s) == nil)
	defer close(&p)
	_ = key(t, &p, &s, {key = .Down})
	testing.expect(t, key(t, &p, &s, {text = "বাং"}) != nil)
	testing.expect(
		t,
		query(&p) == "বাং" && len(p.results) == 1 && p.selected == 0 && p.top == 0,
	)
	_ = key(t, &p, &s, {key = .Backspace})
	testing.expect_value(t, query(&p), "বা")
	_ = key(t, &p, &s, {key = .Backspace, mods = {.Ctrl}})
	testing.expect(t, query(&p) == "" && len(p.results) == 2)
	testing.expect(t, key(t, &p, &s, {text = "a\nb"}) == nil)
	testing.expect(t, key(t, &p, &s, {mods = {.Ctrl}, text = "x"}) == nil)
	full := strings.repeat("x", QUERY_MAX)
	defer delete(full)
	_ = key(t, &p, &s, {text = full})
	testing.expect(t, len(query(&p)) == QUERY_MAX)
	testing.expect(t, key(t, &p, &s, {text = "x"}) == nil && len(query(&p)) == QUERY_MAX)
}

@(test)
// Exercises actions that mutate history and copy or close.
test_actions :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: store.Store
	testing.expect(t, store.init(&s, dir) == nil)
	defer store.destroy(&s)
	a := push(t, &s, "a")
	b := push(t, &s, "b")
	p: Popup
	testing.expect(t, open(&p, &s) == nil)
	defer close(&p)
	action := key(t, &p, &s, {key = .Enter})
	copy_action, ok := action.(Copy)
	testing.expect(t, ok && copy_action.handle == b)
	_ = key(t, &p, &s, {key = .End})
	action = key(t, &p, &s, {mods = {.Ctrl}, text = "P"})
	pin_action, pin_ok := action.(Toggle_Pin)
	testing.expect(t, pin_ok && pin_action.handle == a)
	meta, _, valid := store.get(&s, a)
	testing.expect(t, valid && !meta.pinned && store.count(&s) == 2)
	action = key(t, &p, &s, {key = .Delete})
	delete_action, delete_ok := action.(Delete)
	testing.expect(t, delete_ok && delete_action.handle == a)
	testing.expect(t, store.is_valid(&s, a) && store.is_valid(&s, b) && store.count(&s) == 2)
	action = key(t, &p, &s, {key = .Escape})
	_, ok = action.(Close)
	testing.expect(t, ok)
}

@(test)
// Exercises mouse selection and viewport clamping.
test_scroll_click :: proc(t: ^testing.T) {
	dir := make_test_dir(t)
	defer remove_test_dir(dir)
	s: store.Store
	testing.expect(t, store.init(&s, dir) == nil)
	defer store.destroy(&s)
	a := push(t, &s, "a")
	_ = push(t, &s, "b")
	_ = push(t, &s, "c")
	p: Popup
	testing.expect(t, open(&p, &s) == nil)
	defer close(&p)
	set_visible_rows(&p, 2)
	testing.expect(t, scroll(&p, 100) != nil && p.top == 1 && p.selected == 0)
	testing.expect(t, scroll(&p, 1) == nil)
	testing.expect(t, click_row(&p, -1) == nil && click_row(&p, 2) == nil)
	action := click_row(&p, 1)
	copy_action, ok := action.(Copy)
	testing.expect(t, ok && copy_action.handle == a && p.selected == 2)
	testing.expect(t, scroll(&p, -100) != nil && p.top == 0 && p.selected == 2)
	testing.expect(t, scroll(&p, -1) == nil)
}
