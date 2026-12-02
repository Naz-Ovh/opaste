#+private
package app

import "core:testing"
import "../ipc"

@(test)
test_commands :: proc(t: ^testing.T) {
	a: App
	testing.expect(t, !handle_command(&a, .Toggle) && a.popup_visible)
	testing.expect(t, !handle_command(&a, .Toggle) && !a.popup_visible)
	for _ in 0 ..< 2 {
		testing.expect(t, !handle_command(&a, .Show) && a.popup_visible)
	}
	before := a
	testing.expect(t, handle_command(&a, .Status) && a == before)
	kinds := [3]ipc.Command_Kind{.Push_Clipboard, .None, .Status_Reply}
	for kind in kinds {
		testing.expect(t, !handle_command(&a, kind) && a == before)
	}
	info := status_info(&a, 123)
	testing.expect_value(t, info, ipc.Status_Info{pid = 123, item_count = 0, popup_visible = true})
	for _ in 0 ..< 2 {
		testing.expect(t, !handle_command(&a, .Hide) && !a.popup_visible)
	}
	testing.expect(t, !handle_command(&a, .Quit) && a.quit)
}

