extends Node

## GSFpsSampler reads its actions table on every sample: a role changed in place applies at once, and a missing action reads as released.

const CHECKS := 4
const SECTIONS := 2
const STEP := 1.0 / 60.0

var _passed := 0
var _failed := 0
var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.WARN)
	_run.call_deferred()


func _run() -> void:
	print("gs-player-controller sampler cache self-test")
	var _added := GSFpsSampler.register_default_actions()
	for action: StringName in [&"gs_fps_look_left", &"gs_fps_look_right", &"gs_fps_look_up", &"gs_fps_look_down"]:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
	await _test_in_place_role()
	await _test_missing_action()
	print("%d passed, %d failed" % [_passed, _failed])
	if _entered != SECTIONS or _completed != _entered:
		print("ERROR: %d sections entered, %d completed, %d expected." % [_entered, _completed, SECTIONS])
		get_tree().quit(1)
		return
	if _passed + _failed != CHECKS:
		print("ERROR: %d checks ran, %d expected." % [_passed + _failed, CHECKS])
		get_tree().quit(1)
		return
	get_tree().quit(1 if _failed > 0 else 0)


func _test_in_place_role() -> void:
	_section("a role renamed in place")
	var sampler := GSFpsSampler.new(GSFpsTunables.with_profile("legacy"))
	var _warm := sampler.sample(STEP)
	sampler.actions["jump"] = &""
	Input.action_press(&"gs_fps_jump")
	await get_tree().process_frame
	_check(not sampler.sample(STEP).is_pressed(GSFpsCommand.BUTTON_JUMP), "unbound in place, the key no longer jumps")
	sampler.actions = {"jump": &"gs_fps_jump"}
	_check(sampler.sample(STEP).is_pressed(GSFpsCommand.BUTTON_JUMP), "a new actions table applies on the next sample")
	Input.action_release(&"gs_fps_jump")
	_completed += 1


func _test_missing_action() -> void:
	_section("a missing action")
	var sampler := GSFpsSampler.new(GSFpsTunables.with_profile("legacy"))
	sampler.actions["forward"] = &"gs_fps_no_such_action"
	Input.action_press(&"gs_fps_back")
	await get_tree().process_frame
	var command := sampler.sample(STEP)
	_check(command.move.y < -0.99, "reads as released while the others still move", str(command.move))
	Input.action_release(&"gs_fps_back")
	await get_tree().process_frame
	_check(sampler.sample(STEP).move == Vector2.ZERO, "and nothing moves once released")
	_completed += 1


func _section(title: String) -> void:
	_entered += 1
	print(title)


func _check(ok: bool, what: String, detail: String = "") -> void:
	if ok:
		_passed += 1
		print("  ok    %s" % what)
	else:
		_failed += 1
		print("  FAIL  %s %s" % [what, detail])
