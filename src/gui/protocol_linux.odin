package gui

// Wayland interface name.
WL_CALLBACK_INTERFACE :: "wl_callback"
// wl_callback event opcode.
WL_CALLBACK_EVENT_DONE :: 0
// Wayland interface name.
WL_COMPOSITOR_INTERFACE :: "wl_compositor"
// wl_compositor request opcode.
WL_COMPOSITOR_REQUEST_CREATE_SURFACE :: 0
// wl_compositor request opcode.
WL_COMPOSITOR_REQUEST_CREATE_REGION :: 1
// wl_compositor request opcode.
WL_COMPOSITOR_REQUEST_RELEASE :: 2
// Wayland interface name.
WL_SHM_POOL_INTERFACE :: "wl_shm_pool"
// wl_shm_pool request opcode.
WL_SHM_POOL_REQUEST_CREATE_BUFFER :: 0
// wl_shm_pool request opcode.
WL_SHM_POOL_REQUEST_DESTROY :: 1
// wl_shm_pool request opcode.
WL_SHM_POOL_REQUEST_RESIZE :: 2
// Wayland interface name.
WL_SHM_INTERFACE :: "wl_shm"
// wl_shm request opcode.
WL_SHM_REQUEST_CREATE_POOL :: 0
// wl_shm request opcode.
WL_SHM_REQUEST_RELEASE :: 1
// wl_shm event opcode.
WL_SHM_EVENT_FORMAT :: 0
// Wayland interface name.
WL_BUFFER_INTERFACE :: "wl_buffer"
// wl_buffer request opcode.
WL_BUFFER_REQUEST_DESTROY :: 0
// wl_buffer event opcode.
WL_BUFFER_EVENT_RELEASE :: 0
// Wayland interface name.
WL_DATA_DEVICE_MANAGER_INTERFACE :: "wl_data_device_manager"
// wl_data_device_manager request opcode.
WL_DATA_DEVICE_MANAGER_REQUEST_CREATE_DATA_SOURCE :: 0
// wl_data_device_manager request opcode.
WL_DATA_DEVICE_MANAGER_REQUEST_GET_DATA_DEVICE :: 1
// wl_data_device_manager request opcode.
WL_DATA_DEVICE_MANAGER_REQUEST_RELEASE :: 2
// Wayland interface name.
WL_SURFACE_INTERFACE :: "wl_surface"
// wl_surface request opcode.
WL_SURFACE_REQUEST_DESTROY :: 0
// wl_surface request opcode.
WL_SURFACE_REQUEST_ATTACH :: 1
// wl_surface request opcode.
WL_SURFACE_REQUEST_DAMAGE :: 2
// wl_surface request opcode.
WL_SURFACE_REQUEST_FRAME :: 3
// wl_surface request opcode.
WL_SURFACE_REQUEST_SET_OPAQUE_REGION :: 4
// wl_surface request opcode.
WL_SURFACE_REQUEST_SET_INPUT_REGION :: 5
// wl_surface request opcode.
WL_SURFACE_REQUEST_COMMIT :: 6
// wl_surface request opcode.
WL_SURFACE_REQUEST_SET_BUFFER_TRANSFORM :: 7
// wl_surface request opcode.
WL_SURFACE_REQUEST_SET_BUFFER_SCALE :: 8
// wl_surface request opcode.
WL_SURFACE_REQUEST_DAMAGE_BUFFER :: 9
// wl_surface request opcode.
WL_SURFACE_REQUEST_OFFSET :: 10
// wl_surface request opcode.
WL_SURFACE_REQUEST_GET_RELEASE :: 11
// wl_surface event opcode.
WL_SURFACE_EVENT_ENTER :: 0
// wl_surface event opcode.
WL_SURFACE_EVENT_LEAVE :: 1
// wl_surface event opcode.
WL_SURFACE_EVENT_PREFERRED_BUFFER_SCALE :: 2
// wl_surface event opcode.
WL_SURFACE_EVENT_PREFERRED_BUFFER_TRANSFORM :: 3
// Wayland interface name.
WL_SEAT_INTERFACE :: "wl_seat"
// wl_seat request opcode.
WL_SEAT_REQUEST_GET_POINTER :: 0
// wl_seat request opcode.
WL_SEAT_REQUEST_GET_KEYBOARD :: 1
// wl_seat request opcode.
WL_SEAT_REQUEST_GET_TOUCH :: 2
// wl_seat request opcode.
WL_SEAT_REQUEST_RELEASE :: 3
// wl_seat event opcode.
WL_SEAT_EVENT_CAPABILITIES :: 0
// wl_seat event opcode.
WL_SEAT_EVENT_NAME :: 1
// Wayland interface name.
WL_POINTER_INTERFACE :: "wl_pointer"
// wl_pointer request opcode.
WL_POINTER_REQUEST_SET_CURSOR :: 0
// wl_pointer request opcode.
WL_POINTER_REQUEST_RELEASE :: 1
// wl_pointer event opcode.
WL_POINTER_EVENT_ENTER :: 0
// wl_pointer event opcode.
WL_POINTER_EVENT_LEAVE :: 1
// wl_pointer event opcode.
WL_POINTER_EVENT_MOTION :: 2
// wl_pointer event opcode.
WL_POINTER_EVENT_BUTTON :: 3
// wl_pointer event opcode.
WL_POINTER_EVENT_AXIS :: 4
// wl_pointer event opcode.
WL_POINTER_EVENT_FRAME :: 5
// wl_pointer event opcode.
WL_POINTER_EVENT_AXIS_SOURCE :: 6
// wl_pointer event opcode.
WL_POINTER_EVENT_AXIS_STOP :: 7
// wl_pointer event opcode.
WL_POINTER_EVENT_AXIS_DISCRETE :: 8
// wl_pointer event opcode.
WL_POINTER_EVENT_AXIS_VALUE120 :: 9
// wl_pointer event opcode.
WL_POINTER_EVENT_AXIS_RELATIVE_DIRECTION :: 10
// wl_pointer event opcode.
WL_POINTER_EVENT_WARP :: 11
// Wayland interface name.
WL_KEYBOARD_INTERFACE :: "wl_keyboard"
// wl_keyboard request opcode.
WL_KEYBOARD_REQUEST_RELEASE :: 0
// wl_keyboard event opcode.
WL_KEYBOARD_EVENT_KEYMAP :: 0
// wl_keyboard event opcode.
WL_KEYBOARD_EVENT_ENTER :: 1
// wl_keyboard event opcode.
WL_KEYBOARD_EVENT_LEAVE :: 2
// wl_keyboard event opcode.
WL_KEYBOARD_EVENT_KEY :: 3
// wl_keyboard event opcode.
WL_KEYBOARD_EVENT_MODIFIERS :: 4
// wl_keyboard event opcode.
WL_KEYBOARD_EVENT_REPEAT_INFO :: 5
// Wayland interface name.
XDG_WM_BASE_INTERFACE :: "xdg_wm_base"
// xdg_wm_base request opcode.
XDG_WM_BASE_REQUEST_DESTROY :: 0
// xdg_wm_base request opcode.
XDG_WM_BASE_REQUEST_CREATE_POSITIONER :: 1
// xdg_wm_base request opcode.
XDG_WM_BASE_REQUEST_GET_XDG_SURFACE :: 2
// xdg_wm_base request opcode.
XDG_WM_BASE_REQUEST_PONG :: 3
// xdg_wm_base event opcode.
XDG_WM_BASE_EVENT_PING :: 0
// Wayland interface name.
XDG_SURFACE_INTERFACE :: "xdg_surface"
// xdg_surface request opcode.
XDG_SURFACE_REQUEST_DESTROY :: 0
// xdg_surface request opcode.
XDG_SURFACE_REQUEST_GET_TOPLEVEL :: 1
// xdg_surface request opcode.
XDG_SURFACE_REQUEST_GET_POPUP :: 2
// xdg_surface request opcode.
XDG_SURFACE_REQUEST_SET_WINDOW_GEOMETRY :: 3
// xdg_surface request opcode.
XDG_SURFACE_REQUEST_ACK_CONFIGURE :: 4
// xdg_surface event opcode.
XDG_SURFACE_EVENT_CONFIGURE :: 0
// Wayland interface name.
XDG_TOPLEVEL_INTERFACE :: "xdg_toplevel"
// xdg_toplevel request opcode.
XDG_TOPLEVEL_REQUEST_DESTROY :: 0
// xdg_toplevel request opcode.
XDG_TOPLEVEL_REQUEST_SET_PARENT :: 1
// xdg_toplevel request opcode.
XDG_TOPLEVEL_REQUEST_SET_TITLE :: 2
// xdg_toplevel request opcode.
XDG_TOPLEVEL_REQUEST_SET_APP_ID :: 3
// xdg_toplevel request opcode.
XDG_TOPLEVEL_REQUEST_SHOW_WINDOW_MENU :: 4
// xdg_toplevel request opcode.
XDG_TOPLEVEL_REQUEST_MOVE :: 5
// xdg_toplevel request opcode.
XDG_TOPLEVEL_REQUEST_RESIZE :: 6
// xdg_toplevel request opcode.
XDG_TOPLEVEL_REQUEST_SET_MAX_SIZE :: 7
// xdg_toplevel request opcode.
XDG_TOPLEVEL_REQUEST_SET_MIN_SIZE :: 8
// xdg_toplevel request opcode.
XDG_TOPLEVEL_REQUEST_SET_MAXIMIZED :: 9
// xdg_toplevel request opcode.
XDG_TOPLEVEL_REQUEST_UNSET_MAXIMIZED :: 10
// xdg_toplevel request opcode.
XDG_TOPLEVEL_REQUEST_SET_FULLSCREEN :: 11
// xdg_toplevel request opcode.
XDG_TOPLEVEL_REQUEST_UNSET_FULLSCREEN :: 12
// xdg_toplevel request opcode.
XDG_TOPLEVEL_REQUEST_SET_MINIMIZED :: 13
// xdg_toplevel event opcode.
XDG_TOPLEVEL_EVENT_CONFIGURE :: 0
// xdg_toplevel event opcode.
XDG_TOPLEVEL_EVENT_CLOSE :: 1
// xdg_toplevel event opcode.
XDG_TOPLEVEL_EVENT_CONFIGURE_BOUNDS :: 2
// xdg_toplevel event opcode.
XDG_TOPLEVEL_EVENT_WM_CAPABILITIES :: 3
// Wayland interface name.
WP_VIEWPORTER_INTERFACE :: "wp_viewporter"
// wp_viewporter request opcode.
WP_VIEWPORTER_REQUEST_DESTROY :: 0
// wp_viewporter request opcode.
WP_VIEWPORTER_REQUEST_GET_VIEWPORT :: 1
// Wayland interface name.
WP_VIEWPORT_INTERFACE :: "wp_viewport"
// wp_viewport request opcode.
WP_VIEWPORT_REQUEST_DESTROY :: 0
// wp_viewport request opcode.
WP_VIEWPORT_REQUEST_SET_SOURCE :: 1
// wp_viewport request opcode.
WP_VIEWPORT_REQUEST_SET_DESTINATION :: 2
// Wayland interface name.
WP_FRACTIONAL_SCALE_MANAGER_V1_INTERFACE :: "wp_fractional_scale_manager_v1"
// wp_fractional_scale_manager_v1 request opcode.
WP_FRACTIONAL_SCALE_MANAGER_V1_REQUEST_DESTROY :: 0
// wp_fractional_scale_manager_v1 request opcode.
WP_FRACTIONAL_SCALE_MANAGER_V1_REQUEST_GET_FRACTIONAL_SCALE :: 1
// Wayland interface name.
WP_FRACTIONAL_SCALE_V1_INTERFACE :: "wp_fractional_scale_v1"
// wp_fractional_scale_v1 request opcode.
WP_FRACTIONAL_SCALE_V1_REQUEST_DESTROY :: 0
// wp_fractional_scale_v1 event opcode.
WP_FRACTIONAL_SCALE_V1_EVENT_PREFERRED_SCALE :: 0
// Wayland interface name.
XDG_ACTIVATION_V1_INTERFACE :: "xdg_activation_v1"
// xdg_activation_v1 request opcode.
XDG_ACTIVATION_V1_REQUEST_DESTROY :: 0
// xdg_activation_v1 request opcode.
XDG_ACTIVATION_V1_REQUEST_GET_ACTIVATION_TOKEN :: 1
// xdg_activation_v1 request opcode.
XDG_ACTIVATION_V1_REQUEST_ACTIVATE :: 2
// Wayland interface name.
WP_CURSOR_SHAPE_MANAGER_V1_INTERFACE :: "wp_cursor_shape_manager_v1"
// wp_cursor_shape_manager_v1 request opcode.
WP_CURSOR_SHAPE_MANAGER_V1_REQUEST_DESTROY :: 0
// wp_cursor_shape_manager_v1 request opcode.
WP_CURSOR_SHAPE_MANAGER_V1_REQUEST_GET_POINTER :: 1
// wp_cursor_shape_manager_v1 request opcode.
WP_CURSOR_SHAPE_MANAGER_V1_REQUEST_GET_TABLET_TOOL_V2 :: 2
// Wayland interface name.
WP_CURSOR_SHAPE_DEVICE_V1_INTERFACE :: "wp_cursor_shape_device_v1"
// wp_cursor_shape_device_v1 request opcode.
WP_CURSOR_SHAPE_DEVICE_V1_REQUEST_DESTROY :: 0
// wp_cursor_shape_device_v1 request opcode.
WP_CURSOR_SHAPE_DEVICE_V1_REQUEST_SET_SHAPE :: 1
// Wayland interface name.
ZWLR_LAYER_SHELL_V1_INTERFACE :: "zwlr_layer_shell_v1"
// zwlr_layer_shell_v1 request opcode.
ZWLR_LAYER_SHELL_V1_REQUEST_GET_LAYER_SURFACE :: 0
// zwlr_layer_shell_v1 request opcode.
ZWLR_LAYER_SHELL_V1_REQUEST_DESTROY :: 1
// Wayland interface name.
ZWLR_LAYER_SURFACE_V1_INTERFACE :: "zwlr_layer_surface_v1"
// zwlr_layer_surface_v1 request opcode.
ZWLR_LAYER_SURFACE_V1_REQUEST_SET_SIZE :: 0
// zwlr_layer_surface_v1 request opcode.
ZWLR_LAYER_SURFACE_V1_REQUEST_SET_ANCHOR :: 1
// zwlr_layer_surface_v1 request opcode.
ZWLR_LAYER_SURFACE_V1_REQUEST_SET_EXCLUSIVE_ZONE :: 2
// zwlr_layer_surface_v1 request opcode.
ZWLR_LAYER_SURFACE_V1_REQUEST_SET_MARGIN :: 3
// zwlr_layer_surface_v1 request opcode.
ZWLR_LAYER_SURFACE_V1_REQUEST_SET_KEYBOARD_INTERACTIVITY :: 4
// zwlr_layer_surface_v1 request opcode.
ZWLR_LAYER_SURFACE_V1_REQUEST_GET_POPUP :: 5
// zwlr_layer_surface_v1 request opcode.
ZWLR_LAYER_SURFACE_V1_REQUEST_ACK_CONFIGURE :: 6
// zwlr_layer_surface_v1 request opcode.
ZWLR_LAYER_SURFACE_V1_REQUEST_DESTROY :: 7
// zwlr_layer_surface_v1 request opcode.
ZWLR_LAYER_SURFACE_V1_REQUEST_SET_LAYER :: 8
// zwlr_layer_surface_v1 request opcode.
ZWLR_LAYER_SURFACE_V1_REQUEST_SET_EXCLUSIVE_EDGE :: 9
// zwlr_layer_surface_v1 event opcode.
ZWLR_LAYER_SURFACE_V1_EVENT_CONFIGURE :: 0
// zwlr_layer_surface_v1 event opcode.
ZWLR_LAYER_SURFACE_V1_EVENT_CLOSED :: 1

// Top layer surface anchor.
LAYER_ANCHOR_TOP :: 1
// Bottom layer surface anchor.
LAYER_ANCHOR_BOTTOM :: 2
// Overlay layer value.
LAYER_OVERLAY :: 3
// Exclusive keyboard interactivity value.
KEYBOARD_INTERACTIVITY_EXCLUSIVE :: 1
// Shared memory ARGB8888 pixel format.
SHM_FORMAT_ARGB8888 :: 0
// Seat pointer capability bit.
SEAT_CAPABILITY_POINTER :: 1
// Seat keyboard capability bit.
SEAT_CAPABILITY_KEYBOARD :: 2
// XKB v1 keymap format.
KEYMAP_FORMAT_XKB_V1 :: 1
// Pressed key or button state.
INPUT_STATE_PRESSED :: 1
// Vertical pointer axis.
POINTER_AXIS_VERTICAL :: 0
// Default cursor shape.
CURSOR_SHAPE_DEFAULT :: 1
// Linux left button code.
BUTTON_LEFT :: 0x110

// Core selection request and event opcodes.
WL_DATA_SOURCE_REQUEST_OFFER :: 0
WL_DATA_SOURCE_REQUEST_DESTROY :: 1
WL_DATA_SOURCE_EVENT_SEND :: 1
WL_DATA_SOURCE_EVENT_CANCELLED :: 2
WL_DATA_DEVICE_REQUEST_SET_SELECTION :: 1
WL_DATA_DEVICE_REQUEST_RELEASE :: 2
WL_DATA_DEVICE_EVENT_DATA_OFFER :: 0
WL_DATA_OFFER_REQUEST_DESTROY :: 2
