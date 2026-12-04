class_name TvControls

const GUIDE := "Up / Down: walk  |  Hold Up: run  |  Left / Right: turn\nOK: attack or interact  |  Hold OK: toggle aim\nBack: pause, change weapon or jump"
const WALK_HINT := "↑ ↓ Walk    ← → Turn    OK Act    Hold OK to aim    Back Pause"
const AIM_HINT := "D-pad Aim    OK Act    Hold OK to walk    Back Pause"

static var _enabled: Variant = null


static func enabled() -> bool:
	if _enabled == null:
		_enabled = OS.get_cmdline_user_args().has("--tv") or _is_television()
	return _enabled


static func _is_television() -> bool:
	if not Engine.has_singleton("AndroidRuntime"):
		return false
	var runtime = Engine.get_singleton("AndroidRuntime")
	var context = runtime.getApplicationContext()
	var ui_mode = context.getSystemService("uimode")
	return ui_mode != null and ui_mode.getCurrentModeType() == 4 # UI_MODE_TYPE_TELEVISION


static func is_back(event: InputEvent) -> bool:
	if not enabled() or not event.is_pressed() or event.is_echo():
		return false
	if event is InputEventKey:
		return event.keycode in [KEY_ESCAPE, KEY_BACK]
	return event is InputEventJoypadButton and event.button_index == JOY_BUTTON_B


static func is_ok(event: InputEvent) -> bool:
	if event is InputEventKey:
		return event.keycode in [KEY_ENTER, KEY_KP_ENTER]
	return event is InputEventJoypadButton and event.button_index == JOY_BUTTON_A


static func focus_mode() -> Control.FocusMode:
	return Control.FOCUS_ALL if enabled() else Control.FOCUS_NONE


static func focus(button: Control) -> void:
	if enabled():
		button.grab_focus.call_deferred()


## The modal takes focus until it leaves the tree. Restore the exact opener.
static func open_modal(background: Control, overlay: Control, previous: Control) -> void:
	if not enabled():
		return
	background.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED
	overlay.tree_exited.connect(func() -> void:
		if not is_instance_valid(background) or not background.is_inside_tree():
			return
		background.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_INHERITED
		if is_instance_valid(previous) and previous.is_visible_in_tree():
			focus(previous))
