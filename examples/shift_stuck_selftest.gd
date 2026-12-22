extends Node

## Shift left held on Windows: a press or key repeat applied after the release. Replays that order and
## checks that the next event saying Shift is up releases it, and that nothing else is released.

const SPRINT := &"gs_fps_sprint"

var _failures := 0
var _sampler := GSFpsSampler.new(GSFpsTunables.new())


func _ready() -> void:
	GSFpsSampler.register_default_actions()
	var other := InputEventKey.new()
	other.physical_keycode = KEY_F
	InputMap.action_add_event(SPRINT, other)
	GSFpsSampler.shift_can_stick = true

	await _stick(false)
	await _feed(_motion(true))
	_check(Input.is_action_pressed(SPRINT), "a motion with Shift down keeps sprint")
	await _feed(_motion(false))
	_check(not Input.is_action_pressed(SPRINT), "a motion with Shift up releases a late press")

	await _stick(true)
	await _feed(_motion(false))
	_check(not Input.is_action_pressed(SPRINT), "a late key repeat is released too")

	await _stick(false)
	_sampler.suspended = true
	await _feed(_motion(false))
	_sampler.suspended = false
	_check(not Input.is_action_pressed(SPRINT), "a suspended sampler releases it")

	await _stick(false)
	_check(GSFpsSampler.release_stuck_shift(_motion(false), SPRINT), "a game releases it for its own action")
	await _frames()

	await _key(KEY_F, true)
	await _feed(_motion(false))
	_check(Input.is_action_pressed(SPRINT), "another key on the action stays held")
	await _key(KEY_F, false)

	GSFpsSampler.shift_can_stick = false
	await _stick(false)
	await _feed(_motion(false))
	_check(Input.is_action_pressed(SPRINT), "off Windows nothing is released")
	await _key(KEY_SHIFT, false)

	print("shift_stuck_selftest: %s" % ("ok" if _failures == 0 else "%d FAILED" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


## Press, release, then a late press or repeat: the order Windows delivers them in.
func _stick(echo: bool) -> void:
	await _key(KEY_SHIFT, true)
	await _key(KEY_SHIFT, false)
	await _key(KEY_SHIFT, true, echo)
	_check(Input.is_action_pressed(SPRINT), "the late %s leaves sprint held" % ("repeat" if echo else "press"))


func _key(code: Key, pressed: bool, echo: bool = false) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = pressed
	event.echo = echo
	event.shift_pressed = pressed and code == KEY_SHIFT
	Input.parse_input_event(event)
	await _frames()


func _motion(shift: bool) -> InputEventMouseMotion:
	var event := InputEventMouseMotion.new()
	event.shift_pressed = shift
	return event


func _feed(event: InputEvent) -> void:
	_sampler.handle_event(event)
	await _frames()


func _frames() -> void:
	Input.flush_buffered_events()
	await get_tree().process_frame
	await get_tree().process_frame


func _check(passed: bool, what: String) -> void:
	if not passed:
		_failures += 1
		printerr("FAIL: " + what)
