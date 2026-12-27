extends "res://examples/fps_controller_selftest_base.gd"

## Holds the roster rows ([code]fp/nodes/gs_fps_roster_rows.gd[/code], API 88) to the loop a game writes by hand: for each
## player the others' hulls stood back by [method GSPlayerHullView.around], the speed scaled, the controller walked, the
## node placed, then the rows due their after-move. Seven players who bump into each other (one keeps its own tick, one has walk hooks,
## one is scaled, one is on stamina, one stops processing now and then, one is left out now and then) run the
## same course by hand and through gs-sim's [code]GSSimRosterLanes[/code]: the same states, signals, hooks, after-moves and
## hull counts to the bit. With no library the native course says so and is skipped;
## [code]GS_SIM_REQUIRE_NATIVE=1[/code] (CI) fails instead.
## Run: [code]godot --headless --path . res://examples/roster_rows_parity.tscn[/code]

const Rows := preload("res://addons/gs_player_controller/fp/nodes/gs_fps_roster_rows.gd")
const Walk := preload("res://addons/gs_player_controller/fp/nodes/gs_fps_roster_walk.gd")
const TICKS := 600
const PLAYERS := 7
const HOOKED := 2
const OWN_TICK := 3
const SCALED := 4
const PAUSED := 5
const LEFT_OUT := 6

## What every course writes its hooks, signals and after-moves into, in order.
var log_rows: Array = []


class HookedController extends GSFpsController:
	const WALK_HOOKS := true
	var log_to: Array = []

	func _on_pre_simulate(tick: int, _delta: float) -> void:
		log_to.append(["pre", tick, state.position, motor.max_speed_scale])

	func _on_post_simulate(tick: int, _delta: float) -> void:
		log_to.append(["post", tick, state.position, motor.max_speed_scale])


class OwnTickController extends GSFpsController:
	var log_to: Array = []

	func simulate_tick(tick: int, delta: float) -> void:
		log_to.append(["own", tick])
		super(tick, delta)


func _ready() -> void:
	print("gs-player-controller roster rows parity")
	GSFpsController.own_walk = false
	var hand := await _course(false)
	_check(hand["ring"] > 0 and hand["moved"] > 0, "the course stands hulls back (%d answers, %d moved)" % [hand["ring"], hand["moved"]])
	if ClassDB.class_exists(Rows.LANES_CLASS):
		var native := await _course(true)
		_same(hand, native, "rows in GSSimRosterLanes")
		_check(native["native"] > native["script"], "it ended most rows itself (%d, the script %d)" % [native["native"], native["script"]])
	else:
		print("  gs-sim's GSSimRosterLanes is not loaded: the native course is skipped")
		if OS.get_environment("GS_SIM_REQUIRE_NATIVE") == "1":
			_check(false, "GS_SIM_REQUIRE_NATIVE: GSSimRosterLanes is loaded")
	print("%d passed, %d failed" % [_passed, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


func _same(a: Dictionary, b: Dictionary, label: String) -> void:
	var la: Array = a["log"]
	var lb: Array = b["log"]
	var first := -1
	for i in range(mini(la.size(), lb.size())):
		if var_to_bytes(la[i]) != var_to_bytes(lb[i]):
			first = i
			break
	_check(la.size() == lb.size() and first < 0, "%s: the same hooks, signals and after-moves in the same order (%d, %d%s)" % [
		label, la.size(), lb.size(), "" if first < 0 else "; first differs at %d: %s vs %s" % [first, la[first], lb[first]]])
	_check(a["states"] == b["states"], "%s: the same states every tick" % label)
	_check(a["counts"] == b["counts"] and a["moved"] == b["moved"], "%s: the same hull answers (%s, %s; moved %d, %d)" % [
		label, a["counts"], b["counts"], a["moved"], b["moved"]])


func _course(native: bool) -> Dictionary:
	log_rows = []
	var world := _make_world()
	var controllers: Array[GSFpsController] = []
	var nodes: Array[Node3D] = []
	var movers: Array = []
	var bodies := {}
	for i in range(PLAYERS):
		var controller := _make_player(world, GSFpsController.Drive.LOCAL, _dress.bind(i))
		controllers.append(controller)
		nodes.append(controller.get_parent() as Node3D)
		movers.append(i)
		bodies[i] = nodes[i]
		(nodes[i] as CharacterBody3D).position = Vector3(i * 3.0, 0.0, 0.0)
	await get_tree().physics_frame
	await get_tree().physics_frame
	for i in range(PLAYERS):
		# A kinematic body moves on the physics server's next step, and no frame runs inside a course.
		PhysicsServer3D.body_set_mode((nodes[i] as CharacterBody3D).get_rid(), PhysicsServer3D.BODY_MODE_STATIC)
		controllers[i].teleport(Vector3(cos(i * TAU / PLAYERS), 0.0, sin(i * TAU / PLAYERS)) * 6.0)
		_listen(controllers[i], i)
	var view := GSPlayerHullView.new()
	view.is_server = true
	view.capacity = 16
	view.snap_fn = func(feet: Vector3) -> Vector3: return (feet * 256.0).round() / 256.0
	var rules := GSPlayerBodyRules.new()
	rules.unlag = true
	var rows := Rows.new()
	rows.set_rows(controllers, nodes, movers)
	rows.view = view
	rows.rules = rules
	rows.bodies = bodies
	var walk := Walk.new()
	var states := PackedByteArray()
	var counted := [Rows.native_rows, Rows.script_rows]
	for t in range(TICKS):
		_fill(rows, controllers, nodes, t)
		if native and not rows.ready():
			_check(false, "the rows are ready at tick %d" % t)
			break
		var due := rows.tick(t, STEP) if native else _by_hand(rows, walk, controllers, nodes, t)
		for row in due:
			_after(row, rows, controllers)
		var feet := {}
		for i in range(PLAYERS):
			var s := controllers[i].state
			feet[i] = s.position
			states.append_array(var_to_bytes([s.position, s.velocity, s.mode, s.crouch_fraction, s.stamina, s.ground_id != 0,
				nodes[i].global_position, controllers[i].motor.max_speed_scale]))
		view.record(t, feet)
	var out := {"log": log_rows.duplicate(), "states": states, "counts": view.counts.duplicate(), "ring": view.counts["ring"],
		"moved": view.rewind.moved_total, "native": Rows.native_rows - counted[0], "script": Rows.script_rows - counted[1]}
	world.queue_free()
	await get_tree().process_frame
	return out


func _dress(controller: GSFpsController, i: int) -> void:
	if i == HOOKED or i == OWN_TICK:
		controller.set_script(HookedController if i == HOOKED else OwnTickController)
		controller.set(&"log_to", log_rows)
		controller.name = "Controller"
		controller.drive = GSFpsController.Drive.LOCAL
		controller.register_default_actions = false


func _listen(controller: GSFpsController, i: int) -> void:
	var _s := controller.simulated.connect(func(tick: int, state: GSFpsState) -> void: log_rows.append(["simulated", i, tick, state.position, state.velocity]))
	var _l := controller.landed.connect(func(speed: float) -> void: log_rows.append(["landed", i, speed]))
	var _j := controller.jumped.connect(func() -> void: log_rows.append(["jumped", i]))
	if i == 1:
		var t := controller.motor.tunables
		t.can_sprint = true
		t.stamina_enabled = true
		t.stamina_drain = 1.1
		t.stamina_recover = 0.9


## Tick [param t]'s commands and per-row columns: everyone runs at the middle and through each other.
func _fill(rows: Rows, controllers: Array[GSFpsController], nodes: Array[Node3D], t: int) -> void:
	var on := PackedByteArray()
	var scales := PackedFloat64Array()
	var after := PackedByteArray()
	var views := PackedInt64Array()
	for i in range(PLAYERS):
		var buttons := 0
		if (t + i * 13) % 90 == 30:
			buttons |= GSFpsCommand.BUTTON_JUMP
		if ((t + i * 40) / 120) % 3 == 1:
			buttons |= GSFpsCommand.BUTTON_CROUCH
		if i == 1 and t % 100 < 80:
			buttons |= GSFpsCommand.BUTTON_SPRINT
		var at := controllers[i].state.position
		var yaw := atan2(at.x, at.z) + 0.3 * sin(t * 0.05 + i)
		controllers[i].apply_command(_command(1.0, 0.4 * sin(t * 0.03 + i), yaw, buttons))
		on.append(int(i != LEFT_OUT or t % 70 < 60))
		scales.append(1.0 if i != SCALED else clampf(0.4 + 0.02 * absf(t % 100 - 50.0), 0.05, 1.0))
		after.append(i % 3)
		views.append_array(PackedInt64Array([-1 if i == 0 else 8 + i, t, 3 + i % 2, 2]))
	nodes[PAUSED].process_mode = Node.PROCESS_MODE_DISABLED if t % 50 > 40 else Node.PROCESS_MODE_INHERIT
	rows.on = on
	rows.scales = scales
	rows.after_rows = after
	rows.views = views
	if t % 200 == 199:
		rows.forget()


## A row's after-move: row 4 moves its player, as a carry does; row 5 has nothing to do on the ground it is on.
func _after(row: int, rows: Rows, controllers: Array[GSFpsController]) -> void:
	log_rows.append(["after", row, controllers[row].state.position])
	if row == SCALED:
		controllers[row].state.position += Vector3(0.001, 0.0, 0.0)
		controllers[row].state.mark_dirty()
	if row == PAUSED:
		rows.grounds[row] = controllers[row].state.ground_id


## The loop the rows replace; answers the rows due their after-move.
func _by_hand(rows: Rows, walk: Walk, controllers: Array[GSFpsController], nodes: Array[Node3D], t: int) -> PackedInt64Array:
	var due := PackedInt64Array()
	for i in range(PLAYERS):
		if rows.on[i] == 0 or not nodes[i].can_process():
			continue
		rows.view.view_fn = func(mover: Variant) -> Array: return Array(rows.views.slice(int(mover) * 4, int(mover) * 4 + 4))
		var _moved: Variant = rows.view.around(rows.rules, i, rows.bodies, t, func() -> void:
			var motor := controllers[i].motor
			var kept := motor.max_speed_scale
			motor.max_speed_scale = kept * rows.scales[i]
			var _w := walk.tick(controllers[i], t, STEP)
			motor.max_speed_scale = kept)
		rows.view.view_fn = Callable()
		var state := controllers[i].state
		nodes[i].global_position = state.position
		var mode := rows.after_rows[i]
		if mode == Rows.After.ALWAYS or (mode == Rows.After.NEW_GROUND and rows.grounds[i] != state.ground_id):
			var _d := due.append(i)
	return due
