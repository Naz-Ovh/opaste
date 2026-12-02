#+private
package main

import "core:testing"

@(test)
test_parse_command_known_words :: proc(t: ^testing.T) {
	testing.expect_value(t, parse_command("daemon"), Command.Daemon)
	testing.expect_value(t, parse_command("toggle"), Command.Toggle)
	testing.expect_value(t, parse_command("quit"), Command.Quit)
	testing.expect_value(t, parse_command("status"), Command.Status)
}

@(test)
test_parse_command_unknown_words :: proc(t: ^testing.T) {
	testing.expect_value(t, parse_command(""), Command.None)
	testing.expect_value(t, parse_command("Daemon"), Command.None)
	testing.expect_value(t, parse_command("paste"), Command.None)
}

@(test)
test_run_rejects_bad_arguments :: proc(t: ^testing.T) {
	testing.expect_value(t, run({}), 2)
	testing.expect_value(t, run({"daemon", "extra"}), 2)
	testing.expect_value(t, run({"bogus"}), 2)
}
