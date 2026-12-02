extends Node

## GSFpsSampler.cache_actions: the cached path builds the same command as the per-role lookups, frame by frame, over a seeded run of
## presses, analogue strengths, latched wheel presses and mouse motion; a role changed in place applies after refresh_actions; a missing action reads as released.

const CHECKS := 6
const SECTIONS := 3
const FRAMES := 400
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
	await _test_seeded_parity()
	await _test_in_place_role()
	await _test_missing_action()
	GSFpsSampler.cache_actions = true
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


func _test_seeded_parity() -> void:
	_section("seeded presses: cached and per-role samplers build the same commands")
	var tunables := GSFpsTunables.with_profile("legacy")
	var cached := GSFpsSampler.new(tunables)
	var plain := GSFpsSampler.new(tunables)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261202
	var actions: Array[StringName] = []
	for role: String in plain.actions:
		actions.append(plain.actions[role])
	var differ := 0
	var pressed_frames := 0
	var first := ""
	for frame in FRAMES:
		for action in actions:
			var roll := rng.randf()
			if roll < 0.15:
				Input.action_press(action, rng.randf_range(0.2, 1.0))
			elif roll < 0.35:
				Input.action_release(action)
		if rng.randf() < 0.3:
			var motion := InputEventMouseMotion.new()
			motion.relative = Vector2(rng.randf_range(-20.0, 20.0), rng.randf_range(-20.0, 20.0))
			cached.handle_event(motion)
			plain.handle_event(motion)
		if rng.randf() < 0.1:
			var wheel := InputEventAction.new()
			wheel.action = &"gs_fps_jump"
			wheel.pressed = true
			cached.handle_event(wheel)
			plain.handle_event(wheel)
		GSFpsSampler.cache_actions = true
		var a := cached.sample(STEP)
		GSFpsSampler.cache_actions = false
		var b := plain.sample(STEP)
		if a.buttons != 0:
			pressed_frames += 1
		if a.buttons != b.buttons or a.move != b.move or a.yaw != b.yaw or a.pitch != b.pitch:
			differ += 1
			if first.is_empty():
				first = "frame %d: %d %s %.3f %.3f vs %d %s %.3f %.3f" % [frame, a.buttons, a.move, a.yaw, a.pitch, b.buttons, b.move, b.yaw, b.pitch]
		await get_tree().process_frame
	for action in actions:
		Input.action_release(action)
	_check(differ == 0, "%d frames, every command equal" % FRAMES, "%d differ; %s" % [differ, first])
	_check(pressed_frames > FRAMES / 4, "and the run pressed buttons (%d frames)" % pressed_frames)
	_completed += 1


func _test_in_place_role() -> void:
	_section("a role renamed in place")
	GSFpsSampler.cache_actions = true
	var sampler := GSFpsSampler.new(GSFpsTunables.with_profile("legacy"))
	var _warm := sampler.sample(STEP)
	sampler.actions["jump"] = &""
	sampler.refresh_actions()
	Input.action_press(&"gs_fps_jump")
	await get_tree().process_frame
	_check(not sampler.sample(STEP).is_pressed(GSFpsCommand.BUTTON_JUMP), "unbound after refresh_actions, the key no longer jumps")
	sampler.actions = {"jump": &"gs_fps_jump"}
	_check(sampler.sample(STEP).is_pressed(GSFpsCommand.BUTTON_JUMP), "a new actions table applies on the next sample")
	Input.action_release(&"gs_fps_jump")
	_completed += 1


func _test_missing_action() -> void:
	_section("a missing action")
	GSFpsSampler.cache_actions = true
	var sampler := GSFpsSampler.new(GSFpsTunables.with_profile("legacy"))
	sampler.actions["forward"] = &"gs_fps_no_such_action"
	sampler.refresh_actions()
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
