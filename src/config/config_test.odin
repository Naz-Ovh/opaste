#+private
package config

import "core:os"
import "core:testing"

@(test)
test_defaults_and_parse :: proc(t: ^testing.T) {
	s: Settings
	testing.expect_value(t, s.theme, Theme.Graphite)
	testing.expect_value(t, history_limit(s), 500)
	testing.expect_value(t, limit_index(s), 3)
	testing.expect_value(t, hotkey(&s), "<Super>v")
	parsed := parse("# settings\n theme = dusk \nhistory_limit = 1000\nhotkey = <Control><Shift>x\nunknown = x\n")
	testing.expect_value(t, parsed.theme, Theme.Dusk)
	testing.expect_value(t, history_limit(parsed), 1000)
	testing.expect_value(t, hotkey(&parsed), "<Control><Shift>x")
	bad := parse("theme = pink\nhistory_limit = 300\nhotkey = v\nhotkey = <Shift>v\n")
	testing.expect_value(t, bad.theme, Theme.Graphite)
	testing.expect_value(t, history_limit(bad), 500)
	testing.expect_value(t, hotkey(&bad), DEFAULT_HOTKEY)
}

@(test)
test_hotkeys :: proc(t: ^testing.T) {
	s: Settings
	testing.expect(t, set_hotkey(&s, "<Primary><Alt>space"))
	bad_keys := []string{"", "v", "<Shift>v", "<Meta>v", "<Super>", "<Super>a b", "<Super>a=b", "<Super>a<b", "<Super>a>b"}
	for bad in bad_keys {
		testing.expect(t, !set_hotkey(&s, bad))
	}
	testing.expect_value(t, hotkey(&s), "<Primary><Alt>space")
}

@(test)
test_format_round_trip :: proc(t: ^testing.T) {
	s := parse("theme = mint\nhistory_limit = 50\nhotkey = <Alt>F1\n")
	buf: [256]byte
	text, ok := format(&s, buf[:])
	testing.expect(t, ok)
	testing.expect_value(t, text, "theme = mint\nhistory_limit = 50\nhotkey = <Alt>F1\n")
	parsed := parse(text)
	testing.expect_value(t, parsed.theme, s.theme)
	testing.expect_value(t, history_limit(parsed), history_limit(s))
	testing.expect_value(t, hotkey(&parsed), hotkey(&s))
	small: [4]byte
	_, fits := format(&s, small[:])
	testing.expect(t, !fits)
}

@(test)
test_save_load :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "opaste-config-test-*", context.allocator)
	testing.expect(t, err == nil)
	defer delete(dir)
	defer _ = os.remove_all(dir)
	path, path_err := os.join_path({dir, "nested", "settings"}, context.allocator)
	testing.expect(t, path_err == nil)
	defer delete(path)
	missing, missing_err := load(path)
	testing.expect(t, missing_err == nil)
	testing.expect_value(t, history_limit(missing), 500)
	testing.expect_value(t, hotkey(&missing), DEFAULT_HOTKEY)
	s := parse("theme = frost\nhistory_limit = 5000\nhotkey = <Super>F2\n")
	testing.expect(t, save(path, &s) == nil)
	loaded, load_err := load(path)
	testing.expect(t, load_err == nil)
	testing.expect_value(t, loaded.theme, s.theme)
	testing.expect_value(t, history_limit(loaded), history_limit(s))
	testing.expect_value(t, hotkey(&loaded), hotkey(&s))
}
