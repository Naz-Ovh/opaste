#+private
package app

import "core:os"
import "core:sys/linux"
import "core:testing"

// Checks serving child order, removal, and oldest-child overflow.
@(test)
test_popup_host_slots :: proc(t: ^testing.T) {
	host: Popup_Host
	for i in 0 ..< MAX_POPUP_CHILDREN {
		old := popup_host_add_serving(&host, {process = os.Process{pid = i + 1}, used = true})
		testing.expect(t, !old.used)
	}
	old := popup_host_add_serving(&host, {process = os.Process{pid = 5}, used = true})
	testing.expect(t, old.used && old.process.pid == 1 && host.count == MAX_POPUP_CHILDREN)
	testing.expect(t, host.serving[0].process.pid == 2 && host.serving[3].process.pid == 5)
	popup_host_remove_serving(&host, 1)
	testing.expect(t, host.count == 3 && host.serving[1].process.pid == 4)
	testing.expect(t, !host.serving[3].used)
}

@(test)
test_hidden_popup_ignores_queued_reload :: proc(t: ^testing.T) {
	pair: [2]linux.Fd
	err := linux.socketpair(.UNIX, .STREAM, linux.Protocol(0), &pair)
	if !testing.expect(t, err == nil) {
		return
	}
	defer _ = linux.close(pair[0])
	defer _ = linux.close(pair[1])
	child := Popup_Child{channel = pair[0], running = true}

	testing.expect(t, popup_send_command(pair[1], .Popup_Reload))
	popup_child_drain_channel(&child, "")
	testing.expect(t, child.running)

	testing.expect(t, popup_send_command(pair[1], .Hide))
	popup_child_drain_channel(&child, "")
	testing.expect(t, !child.running)
}

// Adapts the legacy zero-value teardown test to the child view.
popup_hide :: proc(v: ^Popup_View, d: ^Daemon) {
	child: Popup_Child
	popup_child_hide(v, &child)
	d.app.popup_visible = false
}
