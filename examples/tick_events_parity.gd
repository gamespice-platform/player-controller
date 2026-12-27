extends "res://examples/fps_controller_selftest_base.gd"

## Holds [GSFpsTickEvents] (a tick's motor edges for every player as one table, derived once) to the signals
## [GSFpsController] emitted one at a time: gs-sim's [code]GSSimTickEvents[/code] against the script derive, to the bit,
## over seeded random rows that reach every kind and both edges of each comparison; then one controller's course
## (walking, jumping, crouching, stepping on and off a metal kerb, a modifier coming and going) run four ways: signals at
## once, rows derived in script, rows derived natively and the batched call, with the same signals in the same order and
## the same states (the held surface, modifier and simulated signals in their own order). With no library the native half
## says so and passes; [code]GS_SIM_REQUIRE_NATIVE=1[/code] (CI) fails instead.
## Run: [code]godot --headless --path . res://examples/tick_events_parity.tscn[/code]

const ROWS := 6000
const COURSE_TICKS := 720
const ControllerBatch := preload("res://addons/gs_player_controller/fp/nodes/gs_fps_controller_batch.gd")
const RosterWalk := preload("res://addons/gs_player_controller/fp/nodes/gs_fps_roster_walk.gd")
const EDGES: Array[StringName] = [&"mode_changed", &"landed", &"jumped", &"stepped_up", &"crouch_changed",
	&"slide_changed", &"launched", &"dashed", &"wall_jumped", &"wall_run_changed", &"view_turned"]
## The signals [method GSFpsController.end_tick] holds with a table (API 54) and [method GSFpsController.dispatch_row]
## emits after the row's motor edges: compared in their own order, since one by one the late edges come after them.
const SIDE: Array[StringName] = [&"surface_changed", &"modifier_added", &"modifier_removed", &"simulated"]

## [method _course] rounds the state to its wire record after every tick, as a predicting client does.
var _rounded := false


func _ready() -> void:
	print("gs-player-controller tick events parity")
	# The reference course is the tick in script; course 11 turns the shared walk on.
	GSFpsController.own_walk = false
	_check(GSFpsState.Mode.GROUND == GSFpsTickEvents.MODE_GROUND and GSFpsState.Mode.AIR == GSFpsTickEvents.MODE_AIR,
		"the table's mode numbers are GSFpsState.Mode's")
	var native := GSFpsTickEvents.available()
	if not native:
		print("  gs-sim's GSSimTickEvents is not loaded (no library, or one before the events module): the native half is skipped")
		if OS.get_environment("GS_SIM_REQUIRE_NATIVE") == "1" and not GSFpsPhysicsBody.native_available():
			_check(false, "the library is loaded (GS_SIM_REQUIRE_NATIVE=1)")
	_section("random rows")
	_random_rows(native)
	_done()
	_section("a controller's course")
	var legacy := await _course(0)
	var script := await _course(1)
	_check(legacy["edges"].size() > 20, "the course makes edges (%d)" % legacy["edges"].size())
	for k in [&"mode_changed", &"landed", &"jumped", &"stepped_up", &"crouch_changed", &"surface_changed",
			&"modifier_added", &"modifier_removed", &"simulated"]:
		_check(legacy["seen"].has(k), "the course reaches %s" % k)
	_same(legacy, script, "rows derived in script")
	if native:
		var nat := await _course(2)
		_same(legacy, nat, "rows derived natively")
	# The whole controller tick in one call (API 53) over a motor batch: the same signals and states as one by one.
	if GSFpsMotorBatch.available():
		var batched := await _course(3)
		_same(legacy, batched, "one batched call (GSFpsControllerBatch.tick)")
		_check(batched["motored"] == COURSE_TICKS, "the batched call ran a motor row every tick (%d)" % batched["motored"])
		# The rows prepared by the game beforehand (API 60): no pre hook, the deltas written before the call.
		var filled := await _course(5)
		_same(legacy, filled, "one batched call with the rows filled first (GSFpsControllerBatch.tick_filled)")
		_check(filled["motored"] == COURSE_TICKS, "the filled call ran a motor row every tick (%d)" % filled["motored"])
		_check(filled["absent"] == COURSE_TICKS, "a row with a delta below zero is left out every tick (%d)" % filled["absent"])
		# On a native server tick (gs-sim GSSimServerTick API 4, gs-player-controller 55) the rows the batch ran are marker
		# rows filled from the motor's resident rows: the same signals and states, with the switch on and off.
		if ClassDB.class_exists(&"GSSimServerTick") and ClassDB.class_has_method(&"GSSimServerTick", &"derive_slots"):
			# With surfaces the motor stays in script (no marker row); without them every row runs natively.
			var deferred := await _course(4)
			_same(legacy, deferred, "the server tick with surfaces (rows run in script)")
			legacy = await _course(0, false)
			var slots := await _course(4, false)
			_same(legacy, slots, "marker rows from the resident rows (GSSimServerTick.derive_slots)")
			_check(slots["slot_rows"] > COURSE_TICKS / 2,
				"most ticks recorded a marker row (%d of %d)" % [slots["slot_rows"], COURSE_TICKS])
			_check(slots["slot_misses"] == 0, "no marker row missed its resident row (%d)" % slots["slot_misses"])
			# The controller as a later row, marked for the span hooks (API 71): taken by them, or refused and gone the ordinary way.
			var taken := await _course(6, false)
			_same(legacy, taken, "rows taken by the span hooks (GSFpsControllerBatch.span)")
			_check(taken["spanned"] > COURSE_TICKS / 2 and taken["spanned"] + taken["posted"] == COURSE_TICKS,
				"most ticks ran in a span, the others in post (%d, %d)" % [taken["spanned"], taken["posted"]])
			var refused := await _course(7, false)
			_same(legacy, refused, "rows whose span is refused")
			_check(refused["spanned"] == 0 and refused["posted"] == COURSE_TICKS, "a refused row reaches post every tick (%d)" % refused["posted"])
			await _roster_courses(legacy)
			GSFpsTickEvents.native_slots = false
			var off := await _course(4, false)
			GSFpsTickEvents.native_slots = true
			_same(legacy, off, "the server tick with native_slots off")
			_check(off["slot_rows"] == 0, "native_slots off records no marker row (%d)" % off["slot_rows"])
		else:
			print("  gs-sim's GSSimServerTick has no derive_slots (API 4): the marker rows' course is skipped")
	else:
		print("  gs-sim's motor batch is not loaded: the batched call's course is skipped")
	_check(ControllerBatch.new().tick(GSFpsMotorBatch.new(), 0, null, Callable(), Callable(), Callable()) == 0,
		"the batched call refuses a missing event table")
	_check(ControllerBatch.new().tick_filled(GSFpsMotorBatch.new(), 0, null, Callable(), Callable()) == 0,
		"the filled call refuses a missing event table")
	_done()
	print("%d passed, %d failed" % [_passed, _failed])
	print("%d of %d sections ran to their last line" % [_completed, _entered])
	get_tree().quit(1 if _failed > 0 or _completed != _entered else 0)


## The batch's own loops (API 74) against the controllers' begin_tick and end_tick, and the nodes placed natively or in script.
func _roster_courses(legacy: Dictionary) -> void:
	var begins := ControllerBatch.roster_begins
	var ends := ControllerBatch.roster_ends
	_same(legacy, await _course(5, false), "filled rows in the roster loops")
	_check(ControllerBatch.roster_begins - begins == COURSE_TICKS and ControllerBatch.roster_ends - ends == COURSE_TICKS,
		"every tick start and end ran in the roster loops (%d, %d)" % [ControllerBatch.roster_begins - begins, ControllerBatch.roster_ends - ends])
	if ClassDB.class_exists(ControllerBatch.PLACE_CLASS):
		var rows := ControllerBatch.place_rows
		var moved := ControllerBatch.place_moved
		_same(legacy, await _course(6, false), "nodes placed by GSSimBodyPlace")
		rows = ControllerBatch.place_rows - rows
		moved = ControllerBatch.place_moved - moved
		_check(rows > COURSE_TICKS / 2 and moved > 0 and moved <= rows, "most ticks placed the node natively (%d rows, %d moved)" % [rows, moved])
	else:
		print("  gs-sim has no GSSimBodyPlace: the native places are skipped")
	var calls := ControllerBatch.place_calls
	ControllerBatch.native_place = false
	_same(legacy, await _course(6, false), "nodes placed in script")
	ControllerBatch.native_place = true
	_check(ControllerBatch.place_calls == calls, "native_place off makes no native call")
	await _native_courses(legacy)
	await _walk_courses(legacy)
	begins = ControllerBatch.roster_begins
	ends = ControllerBatch.roster_ends
	ControllerBatch.roster = false
	_same(legacy, await _course(5, false), "filled rows with roster off")
	_same(legacy, await _course(6, false), "span rows with roster off")
	ControllerBatch.roster = true
	_check(ControllerBatch.roster_begins == begins and ControllerBatch.roster_ends == ends, "roster off runs no roster loop")
	_check(ControllerBatch.is_plain(GSFpsController), "a GSFpsController is plain")
	for m in ControllerBatch.INLINED:
		_check((GSFpsController as GDScript).get_script_method_list().any(func(d: Dictionary) -> bool: return d["name"] == m), "%s is a controller method" % m)
	_check(ControllerBatch.is_plain(OtherController), "a subclass with other methods is plain")
	_check(not ControllerBatch.is_plain(HookController), "a subclass with _on_post_simulate keeps its own tick")
	_check(not ControllerBatch.is_plain(HookGrandchild), "and so does what extends it")


## The roster walk (API 79): one player's tick a call, its signals out before the call returns.
func _walk_courses(legacy: Dictionary) -> void:
	var walked := RosterWalk.walked
	_same(legacy, await _course(11, false), "simulate_tick through the shared walk")
	_check(RosterWalk.walked - walked == COURSE_TICKS, "every simulate_tick was walked (%d)" % (RosterWalk.walked - walked))
	_check(not GSFpsController.own_walk, "the shared walk is off again")
	var replayed := await _course(12, false)
	walked = RosterWalk.walked
	_same(replayed, await _course(13, false), "a client's replays through the shared walk")
	_check(RosterWalk.walked - walked > COURSE_TICKS, "the replayed ticks were walked too (%d)" % (RosterWalk.walked - walked))
	walked = RosterWalk.walked
	var own := RosterWalk.own_ticks
	_same(legacy, await _course(10, false), "the roster walk")
	_check(RosterWalk.walked - walked == COURSE_TICKS and RosterWalk.own_ticks == own, "every tick was walked (%d)" % (RosterWalk.walked - walked))
	if ClassDB.class_has_method(ControllerBatch.ROSTER_CLASS, &"walk_row"):
		var lanes := ControllerBatch.native_lanes
		ControllerBatch.native_lane = false
		_same(legacy, await _course(10, false), "the roster walk in separate native calls")
		_check(ControllerBatch.native_lanes == lanes, "native_lane off runs no whole tick")
		ControllerBatch.native_lane = true
		_same(legacy, await _course(10, false), "the roster walk in one native call")
		lanes = ControllerBatch.native_lanes - lanes
		_check(lanes > COURSE_TICKS / 2 and lanes <= COURSE_TICKS, "it ran most ticks whole (%d of %d)" % [lanes, COURSE_TICKS])
	else:
		print("  gs-sim has no GSSimRosterTick.walk_row (API 98): the whole walked tick is skipped")
	await _rounded_courses()
	await _stamina_courses()
	await _retuned_courses()
	walked = RosterWalk.walked
	RosterWalk.enabled = false
	_same(legacy, await _course(10, false), "the roster walk switched off")
	RosterWalk.enabled = true
	_check(RosterWalk.walked == walked, "switched off it walks nothing")
	_check(ControllerBatch.is_hooked(WalkHookController), "a subclass that declares WALK_HOOKS is walked with its hooks")
	_check(not ControllerBatch.is_hooked(HookController), "one that does not keeps its own tick")
	_check(not ControllerBatch.is_hooked(WalkHookPublisher), "and so does one that overrides more than the hooks")
	_check(RosterWalk.overrides_tick(OwnTickController) and RosterWalk.overrides_tick(OwnEdgesController)
		and not RosterWalk.overrides_tick(GSFpsController) and not RosterWalk.overrides_tick(WalkHookController),
		"one that overrides simulate_tick or an edge keeps its own tick")


## A client's own player: his state takes its wire record after every tick, which leaves the resident row unsynced. The whole tick writes the row
## and runs (gs-sim API 166, [code]GSSimRosterTick.PUSHES_DIRTY[/code]), and moves him as the script does.
func _rounded_courses() -> void:
	_rounded = true
	var rounded := await _course(0, false)
	var unsynced: int = ControllerBatch.refusals().get("unsynced", 0)
	var lanes := ControllerBatch.native_lanes
	_same(rounded, await _course(11, false), "simulate_tick on a state rounded to its record")
	lanes = ControllerBatch.native_lanes - lanes
	unsynced = ControllerBatch.refusals().get("unsynced", 0) - unsynced
	if ClassDB.class_has_integer_constant(ControllerBatch.ROSTER_CLASS, &"PUSHES_DIRTY"):
		_check(lanes > COURSE_TICKS / 2, "it ran most ticks whole (%d of %d, %d unsynced)" % [lanes, COURSE_TICKS, unsynced])
	else:
		print("  gs-sim leaves a rounded state's tick to the script (before API 166): its native half is skipped")
	var replayed := await _course(12, false)
	_same(replayed, await _course(13, false), "a client's replays on rounded states")
	_rounded = false


## A player who sprints on stamina (gs-sim API 99 runs it in the whole tick; an older library leaves the tick to the script).
func _stamina_courses() -> void:
	var tired := await _course(0, false, true)
	_check(tired["empties"] > 20 and tired["empties"] < COURSE_TICKS / 2, "the stamina course runs out and recovers (%d ticks empty)" % tired["empties"])
	var lanes := ControllerBatch.native_lanes
	_same(tired, await _course(10, false, true), "the roster walk on stamina")
	lanes = ControllerBatch.native_lanes - lanes
	if ClassDB.class_has_integer_constant(ControllerBatch.ROSTER_CLASS, &"API"):
		_check(lanes > COURSE_TICKS / 2, "it ran most ticks whole (%d of %d)" % [lanes, COURSE_TICKS])
	_same(tired, await _course(8, false, true), "filled rows on stamina")


## Tunables put on a running controller: the motor keeps its own until a setup, in the script and in the whole tick (API 100).
func _retuned_courses() -> void:
	var retuned := await _course(0, false, false, true)
	var lanes := ControllerBatch.native_lanes
	_same(retuned, await _course(10, false, false, true), "the roster walk on a retuned controller")
	lanes = ControllerBatch.native_lanes - lanes
	if ClassDB.class_has_integer_constant(ControllerBatch.ROSTER_CLASS, &"API"):
		_check(lanes > COURSE_TICKS / 2, "it ran most ticks whole (%d of %d)" % [lanes, COURSE_TICKS])


class WalkHookController extends GSFpsController:
	const WALK_HOOKS := true

	func _on_post_simulate(_tick: int, _delta: float) -> void:
		pass


class WalkHookPublisher extends WalkHookController:
	func _publish() -> void:
		super()


class OwnTickController extends GSFpsController:
	func simulate_tick(tick: int, delta: float) -> void:
		super(tick, delta)


class OwnEdgesController extends GSFpsController:
	func _emit_late_edges() -> void:
		super()


class OtherController extends GSFpsController:
	func _make_body() -> GSFpsBody:
		return super()


class HookController extends GSFpsController:
	func _on_post_simulate(_tick: int, _delta: float) -> void:
		pass


class HookGrandchild extends HookController:
	pass


func _random_rows(native: bool) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x5eed
	var events := GSFpsTickEvents.new()
	_check(events.derive_script() == 0, "no rows, no events")
	var steps := PackedFloat64Array([0.0, 0.001, 0.0011, 0.2, 0.35, 0.36, 0.3600001, 0.5, -0.1])
	for r in range(ROWS):
		var sh := 0.35
		var b_y := rng.randf_range(-50.0, 50.0)
		var b_mode := rng.randi_range(0, 2)
		var a_mode := b_mode if rng.randf() < 0.4 else rng.randi_range(0, 2)
		var bl := rng.randi_range(0, 3)
		var bd := rng.randi_range(0, 3)
		var bw := rng.randi_range(0, 3)
		events.record(r / 3, rng.randi_range(0, 1) if rng.randf() < 0.2 else 0, sh,
			b_mode, b_y, rng.randf_range(-30.0, 30.0), rng.randi_range(0, 7), bl, bd, bw,
			a_mode, b_y + steps[rng.randi_range(0, steps.size() - 1)], rng.randf_range(-1.0, 8.0) if rng.randf() < 0.7 else 0.0,
			rng.randi_range(0, 7), bl + int(rng.randf() < 0.1), bd + int(rng.randf() < 0.1), bw + int(rng.randf() < 0.1),
			rng.randf_range(-90.0, 90.0) if rng.randf() < 0.1 else 0.0)
	var n := events.derive_script()
	var seen := PackedInt32Array()
	seen.resize(GSFpsTickEvents.Kind.COUNT)
	var ordered := true
	for i in range(n):
		seen[events.ints[i * 4 + 1]] += 1
		if i > 0 and events.ints[i * 4] < events.ints[i * 4 - 4]:
			ordered = false
	_check(not seen.has(0), "every kind is reached (%s)" % seen)
	_check(ordered, "events come in row order")
	if not native:
		return
	var s_ints := events.ints.slice(0, n * GSFpsTickEvents.INTS)
	var s_floats := events.floats.slice(0, n * GSFpsTickEvents.FLOATS)
	var m := events.derive(true)
	_check(events.native_runs == 1, "the native derive ran")
	_check(m == n, "native and script make as many events (%d, %d)" % [m, n])
	_check(events.ints.slice(0, m * GSFpsTickEvents.INTS) == s_ints, "native and script ints are identical")
	_check(events.floats.slice(0, m * GSFpsTickEvents.FLOATS).to_byte_array() == s_floats.to_byte_array(),
		"native and script floats are identical to the bit")
	events.clear()
	_check(events.derive(true) == 0, "native: no rows, no events")
	# A game's native server tick (gs-sim GSSimServerTick API 2) derives the same table and answers it from events().
	if not ClassDB.class_exists(&"GSSimServerTick") or not ClassDB.class_has_method(&"GSSimServerTick", &"derive"):
		print("  gs-sim's GSSimServerTick has no derive (API 2): the server tick half is skipped")
		return
	var tick: Object = ClassDB.instantiate(&"GSSimServerTick")
	_check(not events.use_native(RefCounted.new()), "use_native refuses an object without the table's methods")
	_check(events.use_native(tick) and events.native_table() == tick, "use_native takes the server tick")
	events.row_count = ROWS
	var t := events.derive(true)
	var wide: PackedInt64Array = tick.call(&"events")
	_check(t == n and events.ints.slice(0, t * GSFpsTickEvents.INTS) == s_ints, "the server tick derives the script's ints (%d, %d)" % [t, n])
	_check(events.floats.slice(0, t * GSFpsTickEvents.FLOATS).to_byte_array() == s_floats.to_byte_array(), "the server tick's floats are the script's to the bit")
	_check(wide.size() == n * GSFpsTickEvents.INTS and PackedInt32Array(Array(wide)) == s_ints, "GSSimServerTick.events() is the tick's ints (%d values)" % wide.size())
	var _back := events.use_native(null)
	_check(events.native_table() == null, "use_native(null) goes back to the table's own")


## Steady ticks started and ended by GameSpice Sim over its own rows (API 76), against the loops in script.
func _native_courses(legacy: Dictionary) -> void:
	ControllerBatch.native_roster = false
	var begins := ControllerBatch.native_begins
	var ends := ControllerBatch.native_ends
	_same(legacy, await _course(8, false), "filled rows on a server batch with native_roster off")
	_same(legacy, await _course(9, false), "filled span rows with native_roster off")
	ControllerBatch.native_roster = true
	_check(ControllerBatch.native_begins == begins and ControllerBatch.native_ends == ends, "native_roster off starts and ends no tick natively")
	if not ClassDB.class_exists(ControllerBatch.ROSTER_CLASS):
		print("  gs-sim has no GSSimRosterTick: the native tick starts and ends are skipped")
		return
	var steady := await _course(8, false)
	_same(legacy, steady, "steady ticks started and ended by GSSimRosterTick")
	# Held modifiers start natively from gs-sim API 72, the level that has the killcam rows too.
	if ClassDB.class_exists(&"GSSimKillcamRows"):
		_check(int(steady["extras"]) == 0, "no held modifier sent a start to the script (%d)" % steady["extras"])
	begins = ControllerBatch.native_begins - begins
	ends = ControllerBatch.native_ends - ends
	_check(begins > 0 and ends > 0 and maxi(begins, ends) <= COURSE_TICKS, "it ran steady ticks (%d starts, %d ends of %d)" % [begins, ends, COURSE_TICKS])
	ends = ControllerBatch.native_ends
	var taken := await _course(9, false)
	_same(legacy, taken, "a span's ticks ended by GSSimRosterTick")
	ends = ControllerBatch.native_ends - ends
	_check(int(taken["spanned"]) > COURSE_TICKS / 2 and ends > COURSE_TICKS, "it ended the span's ticks and the other walker's (%d of %d, %d in spans)" % [
		ends, COURSE_TICKS * 2, taken["spanned"]])


## [param how]: 0 signals at once, 1 rows derived in script, 2 rows derived natively, 3 the batched call (rows derived
## natively when the library is there), 4 the batched call on a native server tick (GSSimServerTick's motor and derive).
## 6 is 4 with the controller as row 1 behind another walker in one GSSimHullWorld, marked for the span hooks, and 7 the same with every span refused.
## 8 is 4 on filled rows (tick_filled), a left out row behind the controller, and 9 is 6 on filled rows.
## Without [param surfaced] the kerb has no surface, so the motor may run natively. [param tired] sprints on stamina,
## [param retuned] gets other tunables once set up.
func _course(how: int, surfaced: bool = true, tired: bool = false, retuned: bool = false) -> Dictionary:
	var world := _make_world()
	var kerb := _add_kerb(world)
	var controller := _make_player(world, GSFpsController.Drive.LOCAL)
	await get_tree().physics_frame
	await get_tree().physics_frame
	_rig_course_player(controller, kerb.get_instance_id(), surfaced)
	_rig_ways(controller, tired, retuned)
	var empties := 0
	var edges: Array = []
	var side: Array = []
	var seen := {}
	_listen_course(controller, edges, side, seen)
	var events := GSFpsTickEvents.new()
	var states := PackedByteArray()
	var batch := GSFpsMotorBatch.new()
	var calls := ControllerBatch.new()
	calls.resize(1)
	calls.controllers[0] = controller
	var motored := 0
	var absent := 0
	if how == 5 or how == 8:
		# A second row left out every tick (its delta below zero): it never begins a tick nor reaches the hooks.
		calls.resize(2)
		calls.controllers[1] = controller
	var spanned := [0, 0]
	var hulls: Object = _second_walker(how, world, calls, controller, spanned) if _in_pair(how) else null
	var server: Object = null
	var walk := RosterWalk.new()
	if how == 4 or (how >= 6 and how < 10):
		server = ClassDB.instantiate(&"GSSimServerTick")
		_check(batch.use_native(server.call(&"motor")) and events.use_native(server), "the course runs on a GSSimServerTick")
	var cmd: Array[GSFpsCommand] = [null]
	var hooks := _course_hooks(how, calls, controller, cmd, spanned)
	GSFpsController.own_walk = how == 11 or how == 13
	for t in range(COURSE_TICKS):
		var buttons := _course_buttons(t) | (GSFpsCommand.BUTTON_SPRINT if tired and t % 100 < 80 else 0)
		var forward := 1.0 if (t / 240) % 2 == 0 else -1.0
		if how > 0 and how < 10:
			events.clear()
			controller.event_rows = events
			controller.event_entity = 7
		var before := edges.size()
		var side_before := side.size()
		_edit_course(controller, t, tired)
		if how >= 11:
			_step_course(controller, _command(forward, 0.0, 0.0, buttons), t)
			if how >= 12 and t % 20 == 19:
				_replay_course(controller, t, forward, buttons)
		elif how == 10:
			controller.apply_command(_command(forward, 0.0, 0.0, buttons))
			var _walked := walk.tick(controller, t, STEP)
		elif how >= 3:
			cmd[0] = _command(forward, 0.0, 0.0, buttons)
			var walked := _course_batched(how, t, batch, calls, events, hooks, cmd[0], hulls)
			motored += walked.x
			absent += walked.y
		else:
			_step_course(controller, _command(forward, 0.0, 0.0, buttons), t)
		if how > 0 and how < 10:
			if edges.size() != before or side.size() != side_before:
				_check(false, "no signal is emitted before the dispatch (tick %d)" % t)
			_course_dispatch(how, t, calls, controller, events)
		var s := controller.state
		empties += 1 if s.stamina_exhausted else 0
		states.append_array(var_to_bytes([s.position, s.velocity, s.mode, s.crouch_fraction, s.airborne_time,
			s.sprinting, s.stamina, s.stamina_exhausted, s.stamina_delay_left,
			(controller.get_parent() as Node3D).global_position]))
	GSFpsController.own_walk = false
	# What the course emitted, taken before the frame that frees the world (a LOCAL player may tick itself in it).
	var course_side := side.duplicate()
	world.queue_free()
	await get_tree().process_frame
	var counted: PackedInt64Array = server.call(&"counters") if server != null else PackedInt64Array([0, 0, 0, 0, 0, 0, 0])
	return {"edges": edges, "side": course_side, "seen": seen, "states": states, "native": events.native_runs, "motored": motored, "absent": absent,
		"spanned": spanned[0], "posted": spanned[1], "empties": empties,
		"slot_rows": counted[5], "slot_misses": counted[6], "extras": ControllerBatch.refusals().get("extras", 0)}


## One tick on its own. In the rounded courses the state then goes on from its record's 32-bit floats, as a game does to its own player.
func _step_course(controller: GSFpsController, command: GSFpsCommand, t: int) -> void:
	controller.apply_command(command)
	controller.simulate_tick(t, STEP)
	if _rounded:
		_check(GSFpsNetSync.push_exact(controller.state, GSFpsNetSync.pack_exact(controller.state)), "the state took its record")


## What the game does to the course's player before tick [param t]: tunables and modifiers.
func _edit_course(controller: GSFpsController, t: int, tired: bool) -> void:
	_edit_live(controller, t if tired else -1)
	if t % 150 == 10:
		var _added := controller.add_modifier(&"boost")
	# A round-start freeze over the end of a boost, off again without an expiry.
	if t % 200 == 15:
		var _froze := controller.add_modifier(&"hold")
	elif t % 200 == 55:
		var _freed := controller.remove_modifier(&"hold")


## Tick [param t] of the batched modes with [param command]: the motored rows and whether the left out row was absent.
func _course_batched(how: int, t: int, batch: GSFpsMotorBatch, calls: ControllerBatch, events: GSFpsTickEvents,
		hooks: Array, command: GSFpsCommand, hulls: Object) -> Vector2i:
	var filled := how == 5 or how >= 8
	if hulls != null:
		hulls.call(&"begin", PackedInt64Array([0, 1]), _hull_rows(calls.controllers), Callable(), 1.0e9)
	if how == 9:
		for row in range(2):
			calls.deltas[row] = hooks[0].call(row)
	elif filled:
		calls.controllers[0].apply_command(command)
		calls.deltas[0] = STEP
		calls.deltas[1] = -1.0
	var _started := batch.start(STEP)
	var motored := 0
	if filled:
		motored = calls.tick_filled(batch, t, events, hooks[1], hooks[2])
	else:
		motored = calls.tick(batch, t, events, hooks[0], hooks[1], hooks[2])
	if hulls != null:
		hulls.call(&"end")
	return Vector2i(motored, int(filled and how != 9 and calls.rows[1] == ControllerBatch.ABSENT))


## What a snapshot does to a predicting client: the state set from outside, then the ticks since run again.
func _replay_course(controller: GSFpsController, t: int, forward: float, buttons: int) -> void:
	controller.state.position += Vector3(0.05, 0.0, 0.0)
	controller.state.mark_dirty()
	controller.begin_replay()
	for back in range(3):
		controller.apply_command(_command(forward, 0.0, 0.0, buttons))
		controller.simulate_tick(t - 2 + back, STEP)
	controller.end_replay()


## Whether [param how] walks two controllers, the course's own as row 1.
static func _in_pair(how: int) -> bool:
	return how == 6 or how == 7 or how == 9


## The span modes' walk: another walker as row 0, [param controller] as row 1, the span hooks counting into [param spanned],
## and the hull world both gather from (returned).
func _second_walker(how: int, world: Node3D, calls: ControllerBatch, controller: GSFpsController, spanned: Array) -> Object:
	var other := _make_player(world, GSFpsController.Drive.LOCAL)
	other.teleport(Vector3(12.0, 0.0, 0.0))
	# Both are made on the same spot and no frame runs before tick 0, so the physics server still has the other there
	# (a kinematic body moves on the next step): off every layer, or the walk steps up onto it.
	(other.get_parent() as CharacterBody3D).collision_layer = 0
	calls.resize(2)
	calls.controllers[0] = other
	calls.controllers[1] = controller
	calls.span = func(from: int, limit: int) -> int:
		if from != 1 or limit != 2:
			_check(false, "a span is offered the marked row alone (%d, %d)" % [from, limit])
		return from if how == 7 else limit
	calls.span_post = func(from: int, to: int) -> void: spanned[0] += to - from
	# The hull world is told by the motor batch itself, which is what lets later rows' answers be in hand.
	var hulls: Object = ClassDB.instantiate(&"GSSimHullWorld")
	for i in range(2):
		var motor := calls.controllers[i].motor
		motor.body = GSFpsHullBody.new().wrap(motor.body, Callable())
		_check(motor.body.set_hull_world(hulls, i), "row %d gathers from the hull world" % i)
	return hulls


## The batched call's hooks (pre, live, post) for the course; [param cmd] holds the tick's command.
func _course_hooks(how: int, calls: ControllerBatch, controller: GSFpsController, cmd: Array[GSFpsCommand], spanned: Array) -> Array[Callable]:
	var pre := func(row: int) -> float:
		if _in_pair(how) and row == 0:
			calls.controllers[0].apply_command(_command(cmd[0].move.y, 0.0, 0.0, 0))
			return STEP
		controller.apply_command(cmd[0])
		return STEP
	var live := func(_row: int) -> bool: return true
	var post := func(row: int, _motor_row: int, _told: bool) -> void:
		if _in_pair(how):
			spanned[1] += row
			if row == 0:
				calls.span_rows[1] = 1
		elif row != 0:
			_check(false, "only the filled row reaches post (row %d)" % row)
	return [pre, live, post]


## One course tick's dispatch: the batch's for the batched modes, else the table derived and the controller's row.
func _course_dispatch(how: int, t: int, calls: ControllerBatch, controller: GSFpsController, events: GSFpsTickEvents) -> void:
	if how >= 3:
		var _derived := calls.dispatch(events)
		if events.row_count != 0:
			_check(false, "the batch's dispatch clears the table (tick %d)" % t)
		return
	events.derive(how >= 2)
	var end := controller.dispatch_row(events, 0, 0)
	if end != events.count:
		_check(false, "dispatch takes every event of its entity (%d of %d)" % [end, events.count])


## GSSimHullWorld.begin's rows for the controllers: position, radius, height, and present, alive, gathering natively.
static func _hull_rows(controllers: Array[GSFpsController]) -> PackedFloat64Array:
	var data := PackedFloat64Array()
	for c in controllers:
		var at := c.state.position
		data.append_array(PackedFloat64Array([at.x, at.y, at.z, c.tunables.radius, c.tunables.stand_height, 7]))
	return data


func _add_kerb(world: Node3D) -> StaticBody3D:
	var kerb := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4.0, 0.25, 4.0)
	shape.shape = box
	kerb.add_child(shape)
	kerb.position = Vector3(0.0, 0.125, -6.0)
	world.add_child(kerb)
	return kerb


## The kerb is metal and the floor has no surface: stepping on and off it changes the surface. Without
## [param surfaced] neither has one.
func _rig_course_player(controller: GSFpsController, kerb_id: int, surfaced: bool) -> void:
	if surfaced:
		var surfaces := GSFpsSurfaceSet.new()
		surfaces.add(GSFpsSurface.make(&"metal"))
		controller.surfaces = surfaces
		controller.motor.surfaces = surfaces
		controller.motor.surface_resolver = func(id: int) -> StringName: return &"metal" if id == kerb_id else &""
	var boost := GSFpsModifier.make(&"boost")
	boost.max_speed_scale = 1.5
	boost.duration_sec = 0.25
	controller.motor.register_modifier(boost)
	var hold := GSFpsModifier.make(&"hold")
	hold.max_speed_scale = 0.0
	hold.gravity_scale = 0.0
	hold.deny_move = true
	hold.deny_jump = true
	hold.deny_crouch = true
	controller.motor.register_modifier(hold)


func _rig_ways(controller: GSFpsController, tired: bool, retuned: bool) -> void:
	if tired:
		_rig_stamina(controller)
	if retuned:
		_retune(controller)


## Stamina that runs out and comes back several times in a course, heavier to carry than none.
func _rig_stamina(controller: GSFpsController) -> void:
	var t := controller.motor.tunables
	t.can_sprint = true
	t.sprint_speed_scale = 1.4
	t.stamina_enabled = true
	t.stamina_drain = 1.1
	t.sprint_load_drain = 0.5
	t.stamina_recover = 0.9
	t.stamina_resume_at = 0.3
	t.stamina_exhaust_delay = 0.2
	controller.motor.load_fraction = 0.4


## A stamina rule and the step height changed on the running tunables, as an admin command does: the next tick has to read them.
func _edit_live(controller: GSFpsController, t: int) -> void:
	if t == 300:
		controller.motor.tunables.stamina_drain = 0.7
		controller.motor.tunables.step_height *= 0.5
	elif t == 500:
		controller.motor.tunables.stamina_recover = 1.4


## Other tunables on the controller alone: slower, a lower step, another pitch range.
func _retune(controller: GSFpsController) -> void:
	var other := controller.tunables.duplicate() as GSFpsTunables
	other.max_speed *= 0.5
	other.step_height *= 0.5
	other.pitch_max = 30.0
	controller.tunables = other


func _listen_course(controller: GSFpsController, edges: Array, side: Array, seen: Dictionary) -> void:
	for name in EDGES:
		controller.connect(name, func(a: Variant = null, b: Variant = null) -> void:
			edges.append([name, a, b])
			seen[name] = true)
	for name in SIDE:
		controller.connect(name, func(a: Variant = null, b: Variant = null) -> void:
			# simulated's state is the controller's own: its position then, not the object.
			side.append([name, a, (b as GSFpsState).position if b is GSFpsState else b])
			seen[name] = true)


static func _course_buttons(t: int) -> int:
	var buttons := 0
	if t % 90 == 30:
		buttons |= GSFpsCommand.BUTTON_JUMP
	if (t / 120) % 2 == 1:
		buttons |= GSFpsCommand.BUTTON_CROUCH
	return buttons


func _same(a: Dictionary, b: Dictionary, label: String) -> void:
	var first := -1
	var ea: Array = a["edges"]
	var eb: Array = b["edges"]
	for i in range(mini(ea.size(), eb.size())):
		if var_to_bytes(ea[i]) != var_to_bytes(eb[i]):
			first = i
			break
	_check(ea.size() == eb.size() and first < 0, "%s: the same signals in the same order (%d, %d%s)" % [
		label, ea.size(), eb.size(), "" if first < 0 else "; first differs at %d: %s vs %s" % [first, ea[first], eb[first]]])
	var sa: Array = a["side"]
	var sb: Array = b["side"]
	var side_first := -1
	for i in range(mini(sa.size(), sb.size())):
		if var_to_bytes(sa[i]) != var_to_bytes(sb[i]):
			side_first = i
			break
	_check(sa.size() == sb.size() and side_first < 0, "%s: the same surface, modifier and simulated signals (%d, %d%s)" % [
		label, sa.size(), sb.size(), "" if side_first < 0 else "; first differs at %d: %s vs %s" % [side_first, sa[side_first], sb[side_first]]])
	_check(a["states"] == b["states"], "%s: the same states every tick" % label)
