extends RefCounted

## Every player's controller tick in one call (API 53; its signals through the table since API 54): [method GSFpsController.begin_tick] and
## [method GSFpsMotorBatch.add] for each row in order, then for each row in order [method GSFpsMotorBatch.finish] and
## [method GSFpsController.end_tick], with the game's own work before and after each row as three hooks. The order is
## exactly the loop a game wrote by hand around the motor batch, so the states and signals are the same to the bit; what
## goes is that loop's glue per player.
##
## Every signal of the tick goes through the event table ([member GSFpsController.event_rows] is set for every row): the
## motor's edges, the surface and modifier changes and [signal GSFpsController.simulated] (API 54). The game derives and
## dispatches them once after the call ([method dispatch], or its own walk of [method GSFpsController.dispatch_row]). The
## statistics stay in [method GSFpsController.end_tick]. A player ticked one by one ([method GSFpsController.simulate_tick])
## is the fallback and is unchanged.
##
## [method tick_filled] (API 60) is the same call without the [code]pre[/code] hook: the game prepares every row first
## (its input, the command, a native pass over all rows) and writes [member deltas] itself, so no script hook runs per row
## before the controller. Only the order changes: every row's preparation comes before the first row's
## [method GSFpsController.begin_tick], which is the same state when a row's preparation reads nothing another row's
## tick start writes.
##
## A game whose own work after many rows is one native call takes neighbouring rows together (API 71): it marks them in
## [member span_rows] during the first row's [code]post[/code], and [member span] and [member span_post] run once for the
## run of them instead of [code]live[/code] and [code]post[/code] per row. Without [member span] nothing changes. With
## [member span_rests] (API 73) a run also goes on through marked rows that have no motor tick.
##
## A game with a native part of its own for the players that move hands the rows between those runs over too (API 81):
## [member active] ends the controllers and does the game's work after them, player by player, in one native call.
##
## A controller whose script overrides none of [constant INLINED] has its tick start ([method tick_filled]) and tick end run
## in this file's own loops, one script call for the whole run instead of a dozen per player, and the nodes of a run of rows
## are put in place by one native call (API 74, [member roster]). Any other controller, and every one while the phase timers
## run, has its own [method GSFpsController.begin_tick] and [method GSFpsController.end_tick] called as before.
##
## No class_name: preload by path ([code]fp/nodes/gs_fps_controller_batch.gd[/code]); [code]examples/tick_events_parity[/code]
## holds it to the one-by-one course.

## What [member rows] holds for a row the game left out this tick (its [code]pre[/code] hook answered below zero).
const ABSENT := -1
## What [member rows] holds for a row present without a motor tick (its delta was zero, or the controller does not tick).
const NO_MOTOR := -2
## Rows one [member span] call is offered at most: what a refused run costs is looked at again for the rows after it.
const SPAN_ROWS := 16
## The [GSFpsController] methods the loops here stand in for: a script that overrides one of them gets every call it always did.
const INLINED: Array[StringName] = [&"begin_tick", &"end_tick", &"_on_pre_simulate", &"_on_post_simulate", &"_accept_command",
	&"_gate_abilities", &"_consume_external_velocity", &"_repeat_command", &"_publish", &"_apply_collider", &"_report_changes",
	&"_record_event_row", &"has_external_velocity"]
## The two of [constant INLINED] a roster walk can call itself.
const HOOKS: Array[StringName] = [&"_on_pre_simulate", &"_on_post_simulate"]
## A controller script that overrides only [constant HOOKS] and declares [code]const WALK_HOOKS := true[/code] may be
## walked with them ([code]fp/nodes/gs_fps_roster_walk.gd[/code], API 79). It promises, for what extends it too, that its
## [code]_on_pre_simulate[/code] changes the world only (it poses a platform), never the state, the motor or the command.
const WALK_HOOKS := &"WALK_HOOKS"
const PLACE_CLASS := &"GSSimBodyPlace"
const ROSTER_CLASS := &"GSSimRosterTick"
## The answer bits of [code]GSSimRosterTick.walk_row[/code].
const LANE_RAN := 2
const LANE_ENDED := 4
const LANE_OPENED := 16
const LANE_PLACED := 32
const LANE_MOVED := 64
const _Cols := preload("../core/gs_fps_state_columns.gd")

## Off: every controller's own begin_tick and end_tick, as before API 74. An operator's switch, and what the parity course compares.
static var roster: bool = true
## Off: the nodes are written one by one in script.
static var native_place: bool = true
## Off: the loops here start and end every plain controller's tick in script. On, GameSpice Sim does it in one call per run of
## players on a steady tick (API 76); a player it leaves, and every one with an override or an event to report, runs here.
static var native_roster: bool = true
## Off: a walked tick is started, moved and ended in separate native calls (API 85).
static var native_lane: bool = true
## Since the program started: tick starts and tick ends run in the loops here, native place calls, the rows they took, the nodes moved.
static var roster_begins: int = 0
static var roster_ends: int = 0
## Of [member roster_begins] and [member roster_ends], the ones GameSpice Sim ran ([member native_roster]).
static var native_begins: int = 0
static var native_ends: int = 0
## Ticks of [method tick_one] GameSpice Sim ran whole, since the program started (API 85).
static var native_lanes: int = 0
## Microseconds inside GameSpice Sim's begin and end calls, kept while [member native_timers] is on (a recording): a clock
## around each call, which changes nothing about what runs where.
static var native_begin_us: int = 0
static var native_end_us: int = 0
static var native_timers := false
## Every batch's GameSpice Sim roster tick, for [method refusals].
static var _roster_ticks: Array[WeakRef] = []
static var place_calls: int = 0
static var place_rows: int = 0
static var place_moved: int = 0
## Script instance id -> whether it overrides none of [constant INLINED].
static var _plain_scripts: Dictionary[int, bool] = {}
## Script instance id -> whether a walk may call its hooks ([method is_hooked]).
static var _hooked_scripts: Dictionary[int, bool] = {}

## The game fills these, one per row in roster order, before [method tick] (a null entry is a row left out). Resized by
## [method resize], never per tick.
var controllers: Array[GSFpsController] = []
## The last [method tick]'s motor row per row, [constant ABSENT] or [constant NO_MOTOR] (the game's hooks may read it).
var rows := PackedInt32Array()
## Each row's delta from its [code]pre[/code] hook (what [method GSFpsController.end_tick] was given); for
## [method tick_filled] the game writes it before the call (below zero leaves the row out, zero keeps it without a motor tick).
var deltas := PackedFloat64Array()
## Rows a [code]live[/code] hook refused after they were prepared, and rows finished with external velocity pending, since
## the game last zeroed it (the hand-written loop's batch faults).
var faults: int = 0
## One byte per row, zeroed at the start of every tick: 1 marks a row that may be taken with its neighbours. The game writes it
## (in place) from its [code]post[/code] hook, for later rows only.
var span_rows := PackedByteArray()
## [code](from: int, limit: int) -> int[/code]: the game's part before the controller's end of rows [code]from[/code] up to
## [code]limit[/code] (exclusive), all marked, their motor answers ready and the hull world told of them. It answers the
## row its run ends before; [code]from[/code] takes none, and that row goes the ordinary way. It must not move or kill anybody.
var span := Callable()
## Whether [member span] may be offered rows without a motor tick ([constant NO_MOTOR]) between the others. False keeps a run
## to motor rows. One whose state a script changed since ([member GSFpsState.batch_dirty]) always ends the run.
var span_rests := false
## [code](from: int, to: int) -> void[/code]: the game's part after the motor's answers and the controllers' tick ends of
## the rows [member span] took. It must not move or kill anybody either.
var span_post := Callable()
## [code](ticks: Object, events: GSFpsTickEvents, from: int) -> PackedInt64Array[/code] (API 81): the game's native call that
## ends the controllers of rows [code]from[/code] and on and does its own work after each, in row order. The answer's words and
## which rows are offered: docs/api-levels.md. Empty took none, and that row goes the ordinary way.
var active := Callable()
## 1 for a row whose tick end the loops here may run, settled at its tick start.
var _plain := PackedByteArray()
var _place: Object = null
var _place_nodes: Array = []  # perf-lint: allow untyped_array passed to a Rust #[func] VarArray param (typed fails, error 1337)
var _place_slots := PackedInt64Array()
var _placing: int = 0
var _roster_tick: Object = null
## [member _roster_tick] takes a lane's whole tick (gs-sim API 98).
var _lane_ok: bool = false
## Set by [method open_lane]: the caller runs the controller's [constant HOOKS], so they do not count as overrides here.
var hooked: bool = false


func _init() -> void:
	if ClassDB.class_exists(PLACE_CLASS) and ClassDB.class_has_method(PLACE_CLASS, &"place_slots"):
		_place = ClassDB.instantiate(PLACE_CLASS)
	if ClassDB.class_exists(ROSTER_CLASS) and ClassDB.class_has_method(ROSTER_CLASS, &"finish_rows"):
		_roster_tick = ClassDB.instantiate(ROSTER_CLASS)
		_roster_tick.call(&"setup", is_plain, GSFpsMotor, GSFpsState, GSFpsMotor.BATCH_READY)
		_roster_ticks.append(weakref(_roster_tick))
		_lane_ok = ClassDB.class_has_method(ROSTER_CLASS, &"walk_row")
	_place_nodes.resize(SPAN_ROWS)
	var _s := _place_slots.resize(SPAN_ROWS)


## Reason -> how many tick starts GameSpice Sim left to the script for it, over the batches alive now (API 82). Empty with a
## library that does not count them. For a report: it walks every batch.
# hot-script: a report's read, never in a tick
static func refusals() -> Dictionary[String, int]:
	var out: Dictionary[String, int] = {}  # perf-lint: allow alloc a report's read
	for held: WeakRef in _roster_ticks:
		var ticks: Object = held.get_ref()
		if ticks == null or not ticks.has_method(&"refusals"):  # perf-lint: allow dynamic_call a report's read
			continue
		var answer: Variant = ticks.call(&"refusals")  # perf-lint: allow dynamic_call a report's read
		var said: Dictionary = answer  # perf-lint: allow untyped_array the library's dictionary, read once a report
		for why: String in said:
			if int(said[why]) > 0:
				out[why] = int(out.get(why, 0)) + int(said[why])
	return out


## Makes room for [param n] rows; entries past the old size are null.
func resize(n: int) -> void:
	if controllers.size() != n:
		var _c := controllers.resize(n)
		var _r := rows.resize(n)
		var _d := deltas.resize(n)
		var _s := span_rows.resize(n)
		var _p := _plain.resize(n)


## One tick of every row. [param pre] [code](row: int) -> float[/code] runs the game's part before the controller (input,
## the command) and answers the row's delta: below zero leaves the row out, zero keeps it without a motor tick.
## [param live] [code](row: int) -> bool[/code] is asked before a prepared row finishes: false skips its motor row (an earlier
## row's turn killed it). [param post] [code](row: int, motor_row: int, told: bool) -> void[/code] runs the game's part after
## the controller's tick; [param told] is [method GSFpsMotorBatch.finish]'s answer, and a post that moves the player calls
## [method GSFpsMotorBatch.moved_after]. [param events] takes every row's motor edges (required: null is refused loudly).
## Answers the rows that ran a motor tick.
func tick(batch: GSFpsMotorBatch, tick_number: int, events: GSFpsTickEvents, pre: Callable, live: Callable, post: Callable) -> int:
	if events == null:
		push_error("GSFpsControllerBatch.tick: an event table is required; nothing ticked")
		return 0
	var n := controllers.size()
	var flat := roster and not GSFpsMotor.profile
	for i in range(n):
		rows[i] = ABSENT
		var controller := controllers[i]
		if controller == null:
			continue
		var d: float = pre.call(i)  # perf-lint: allow dynamic_call the game hook per row is the batch API (level 53)
		if d < 0.0:
			continue
		deltas[i] = d
		_plain[i] = int(flat and is_plain(controller.get_script()))
		if d > 0.0 and controller.begin_tick(tick_number, d):
			rows[i] = batch.add(controller.motor, controller.state, controller.current_command, d)
		else:
			rows[i] = NO_MOTOR
	return _finish_rows(batch, tick_number, events, live, post)


## [method tick] with every row prepared by the game beforehand (API 60): [member deltas] holds each row's delta (below
## zero leaves it out, zero keeps it without a motor tick) and its controller's command is applied. [param live] and
## [param post] are [method tick]'s. Answers the rows that ran a motor tick.
func tick_filled(batch: GSFpsMotorBatch, tick_number: int, events: GSFpsTickEvents, live: Callable, post: Callable) -> int:
	if events == null:
		push_error("GSFpsControllerBatch.tick_filled: an event table is required; nothing ticked")
		return 0
	_begin_filled(batch, tick_number)
	return _finish_rows(batch, tick_number, events, live, post)


## Whether [param script] leaves every one of [constant INLINED] as [GSFpsController] has it.
static func is_plain(script: Script) -> bool:
	var id := script.get_instance_id()
	if not _plain_scripts.has(id):
		_plain_scripts[id] = _own_count(script) == _own_count(GSFpsController)
	return _plain_scripts[id]


## Whether [param script] overrides none of [constant INLINED] but [constant HOOKS], and declares [constant WALK_HOOKS].
static func is_hooked(script: Script) -> bool:
	var id := script.get_instance_id()
	if not _hooked_scripts.has(id):
		var told := false
		var at := script
		while at != null and not told:
			told = at.get_script_constant_map().get(WALK_HOOKS, false) == true  # perf-lint: allow alloc once per script, the answer is kept
			at = at.get_base_script()
		_hooked_scripts[id] = told and _own_count(script, HOOKS) == _own_count(GSFpsController, HOOKS)
	return _hooked_scripts[id]


static func _is_plain_or_hooked(script: Script) -> bool:
	return is_plain(script) or is_hooked(script)


## How many definitions of [constant INLINED] without [param but] are in [param script] and what it extends: one more for each override.
static func _own_count(script: Script, but: Array[StringName] = []) -> int:
	var count := 0
	for m in script.get_script_method_list():
		var name := StringName(m["name"])  # perf-lint: allow alloc once per script, the answer is kept
		count += int(INLINED.has(name) and not but.has(name))
	return count


## Makes this batch the lane of [param controller] alone, for [method tick_one] (API 79). False, and nothing is set, when its
## script overrides a method the loops here stand in for.
func open_lane(controller: GSFpsController) -> bool:
	var script: Script = controller.get_script()
	var plain := is_plain(script)
	if not plain and not is_hooked(script):
		return false
	hooked = not plain
	resize(1)
	controllers[0] = controller
	if hooked and _roster_tick != null:
		_roster_tick.call(&"setup", _is_plain_or_hooked, GSFpsMotor, GSFpsState, GSFpsMotor.BATCH_READY)  # perf-lint: allow dynamic_call gs-sim class, reached by name; once per lane
	return true


## One tick of the lane's controller ([method open_lane]); false when it does not tick. Its signals wait in [param events]
## for the caller, who runs a [member hooked] lane's hooks too. No row there: a native tick without an edge.
# native-twin: GSSimRosterTick.walk_row
func tick_one(batch: GSFpsMotorBatch, tick_number: int, events: GSFpsTickEvents, delta: float) -> bool:
	deltas[0] = delta
	var controller := controllers[0]
	var took := 0
	var flags := _walk_flags(batch, events)
	var offered := flags >= 0
	if offered:
		controller.event_rows = events
		controller.event_entity = 0
		took = _walk_native(batch, tick_number, events, delta, flags)
		if took & LANE_ENDED != 0:
			controller.event_rows = null
			return true
		controller.event_rows = null
	return tick_rest(batch, tick_number, events, delta, took, not offered)


## What is left of [method tick_one] after a native call answered [param took] without [constant LANE_ENDED] (API 88).
## [param offer] off: GameSpice Sim refused the row already.
# native-twin: GSSimRosterTick.walk_row
func tick_rest(batch: GSFpsMotorBatch, tick_number: int, events: GSFpsTickEvents, delta: float, took: int, offer: bool) -> bool:
	deltas[0] = delta
	var controller := controllers[0]
	if took == 0:
		_begin_filled(batch, tick_number, offer)
	var row := rows[0]
	if row < 0:
		return false
	controller.event_rows = events
	controller.event_entity = 0
	var slots := events.slots_ready()
	if not (slots and _plain[0] != 0 and _ends_native(batch) and batch.answered(row)
			and _end_native(batch, tick_number, events, 0, 1) > 0):
		var _told := batch.finish(row)
		if _plain[0] != 0:
			_end_plain(controller, tick_number, delta, events, slots, false)
		else:
			controller.end_tick(tick_number, delta)
	controller.event_rows = null
	return true


## [method GSFpsMotorBatch.roster_flags] when [method tick_one] may offer its tick to GameSpice Sim whole, else -1 (API 85).
# hot-script: switches read once before the native call
func _walk_flags(batch: GSFpsMotorBatch, events: GSFpsTickEvents) -> int:
	const NEEDS := GSFpsMotorBatch.ROSTER_EVENTS | GSFpsMotorBatch.ROSTER_BEFORE
	if not (native_lane and _lane_ok and native_roster and native_place and events.slots_ready()) or GSFpsMotor.profile:
		return -1
	var flags := batch.roster_flags()
	return flags if flags >= 0 and flags & NEEDS == NEEDS else -1


## The lane's whole tick in one native call; its LANE_ bits. 0: nothing happened and the script ticks the player. Without
## [constant LANE_ENDED] [param batch] holds the begun row and the script ends it.
# native-twin: GSSimRosterTick.walk_row
func _walk_native(batch: GSFpsMotorBatch, tick_number: int, events: GSFpsTickEvents, delta: float, flags: int) -> int:
	var at := Time.get_ticks_usec() if native_timers else 0
	var took: int = _roster_tick.call(&"walk_row", self, batch, events, events.native_table(), tick_number, delta, flags)  # perf-lint: allow dynamic_call one native call for a player's whole tick (level 98)
	if at != 0:
		native_begin_us += Time.get_ticks_usec() - at
	if took == 0:
		return 0
	roster_begins += 1
	native_begins += 1
	batch.count_lane(took & LANE_OPENED != 0, took & LANE_RAN != 0)
	if took & LANE_ENDED != 0:
		roster_ends += 1
		native_ends += 1
		native_lanes += 1
		var placed := int(took & LANE_PLACED != 0)
		place_calls += placed
		place_rows += placed
		place_moved += int(took & LANE_MOVED != 0)
	return took


## Counts the rows of one [code]GSSimRosterLanes.run[/code] (API 88): [param begun] taken, [param ended] of them to the end.
# hot-script: counters beside the native call
static func count_lanes(begun: int, ended: int, placed: int, moved: int) -> void:
	roster_begins += begun
	native_begins += begun
	roster_ends += ended
	native_ends += ended
	native_lanes += ended
	place_calls += placed
	place_rows += placed
	place_moved += moved


## [method tick_filled]'s first loop: [method GSFpsController.begin_tick] and [method GSFpsMotorBatch.add] of every row in order,
## the former written out for a plain controller. [param offer] off: GameSpice Sim refused these rows already.
func _begin_filled(batch: GSFpsMotorBatch, tick_number: int, offer: bool = true) -> void:
	var flat := roster and not GSFpsMotor.profile
	var flags := batch.roster_flags() if offer and flat and native_roster and _roster_tick != null else -1
	if flags >= 0:
		batch.reserve(controllers.size())
	var taken := 0
	for i in range(controllers.size()):
		if i < taken:
			continue
		if flags >= 0:
			var at_begin := Time.get_ticks_usec() if native_timers else 0
			var begun: Vector2i = _roster_tick.call(&"begin_rows", self, batch, batch.native(), i, flags)  # perf-lint: allow dynamic_call one native call per run of steady players (level 76)
			taken = begun.x
			roster_begins += begun.y
			native_begins += begun.y
			if at_begin != 0:
				native_begin_us += Time.get_ticks_usec() - at_begin
			if taken > i:
				continue
		rows[i] = ABSENT
		var c := controllers[i]
		var d := deltas[i]
		if c == null or d < 0.0:
			continue
		rows[i] = NO_MOTOR
		var script: Script = c.get_script()
		var plain := flat and (is_plain(script) or (hooked and is_hooked(script)))
		_plain[i] = int(plain)
		if d == 0.0:
			continue
		if not plain:
			if c.begin_tick(tick_number, d):
				rows[i] = batch.add(c.motor, c.state, c.current_command, d)
			continue
		if not c._started or c.drive == GSFpsController.Drive.REMOTE:
			continue
		roster_begins += 1
		var tunables := c.tunables
		if tunables != null and tunables.can_noclip:
			c._gate_abilities()
		if c.current_command == null:
			c.current_command = c._repeat_command()
		var state := c.state
		var motor := c.motor
		var f := state._f
		var previous := c._previous_state
		c._position_two_back = previous.position
		previous.position = Vector3(f[0], f[1], f[2])
		previous.crouch_fraction = f[_Cols.CROUCH_FRACTION]
		var before := c._before_f
		before[_Cols.MODE] = f[_Cols.MODE]
		before[_Cols.POSITION + 1] = f[_Cols.POSITION + 1]
		before[_Cols.VELOCITY + 1] = f[_Cols.VELOCITY + 1]
		before[_Cols.CROUCH_FRACTION] = f[_Cols.CROUCH_FRACTION]
		before[_Cols.SLIDE_TIME] = f[_Cols.SLIDE_TIME]
		before[_Cols.WALL_RUN_TIME] = f[_Cols.WALL_RUN_TIME]
		c._before_surface = state.surface
		c._before_launches = motor.launches
		c._before_dashes = motor.dashes
		c._before_wall_jumps = motor.wall_jumps
		motor.batch_events_begin(GSFpsController if hooked else script, c._external_velocity)
		if c._external_velocity != Vector3.ZERO:
			c._consume_external_velocity(state, c._replaying)
		var body := c.body
		if body != null and body.collision_mask != tunables.collision_mask:
			body.collision_mask = tunables.collision_mask
		rows[i] = batch.add(motor, state, c.current_command, d)


## A plain controller's [method GSFpsController.end_tick] with [member GSFpsController.event_rows] set. Its node waits for
## [method _place_waiting] when [param together] and the motor's resident row holds the tick's result.
func _end_plain(c: GSFpsController, tick_number: int, delta: float, events: GSFpsTickEvents, slots: bool, together: bool) -> void:
	roster_ends += 1
	var motor := c.motor
	var state := c.state
	c._tick = tick_number
	motor.batch_events_take()
	var resident := motor.batch_before and motor.tick_events & GSFpsMotor.EVENTS_KNOWN != 0 and not state.batch_dirty
	var node := c._body_node
	if node != null:
		if together and resident:
			_place_nodes[_placing] = node
			_place_slots[_placing] = motor.batch_slot
			_placing += 1
		else:
			var f := state._f
			var at := Vector3(f[0], f[1], f[2])
			if node.global_position != at:
				node.global_position = at
	if c._capsule != null:
		c._apply_collider(state)
	c._ev_side = 0
	if state.surface != c._before_surface or state.modifiers != c._last_modifiers:
		c._report_changes(state.is_crouched(), c._before_surface)
	if resident and slots:
		events.record_slot(c.event_entity, GSFpsTickEvents.FLAG_REPLAYING if c._replaying else 0, c.tunables.step_height, motor.batch_slot)
	else:
		c._record_event_row(events)
	events.mark_side(c._ev_side | GSFpsTickEvents.SIDE_SIMULATED)
	if c._replaying:
		return
	state.airborne_time = (state.airborne_time + delta) if state.mode == GSFpsState.Mode.AIR else 0.0
	if c.observe_stats:
		c.stats.observe(state, c.current_command, c._stats_previous, delta)
		if not motor.perf_caches or c._stats_previous == null:
			c._stats_previous = c.current_command.duplicate_command()


## Whether [method _end_native] may be offered this loop's rows.
func _ends_native(batch: GSFpsMotorBatch) -> bool:
	return native_roster and native_place and _roster_tick != null and batch.roster_flags() >= 0


## Puts the nodes [method _end_plain] left waiting where their resident rows say, in one native call.
func _place_waiting(batch: GSFpsMotorBatch) -> void:
	if _placing == 0:
		return
	place_calls += 1
	place_rows += _placing
	var moved: int = _place.call(&"place_slots", batch.native(), _place_nodes, _place_slots, _placing)  # perf-lint: allow dynamic_call one native call per run of rows (level 74)
	place_moved += moved
	_placing = 0


## The motor and controller tick ends of the plain rows [param from] up to [param to], all answered, as far as GameSpice Sim
## takes them ([member native_roster]). Answers the row after them; [param from] when it took none, and nothing happened.
func _end_native(batch: GSFpsMotorBatch, tick_number: int, events: GSFpsTickEvents, from: int, to: int) -> int:
	_place_waiting(batch)
	var at_end := Time.get_ticks_usec() if native_timers else 0
	var ended: Vector4i = _roster_tick.call(&"finish_rows", self, batch, events, tick_number, from, to)  # perf-lint: allow dynamic_call one native call per run of rows (level 76)
	roster_ends += ended.y
	native_ends += ended.y
	if at_end != 0:
		native_end_us += Time.get_ticks_usec() - at_end
	place_calls += int(ended.z > 0)
	place_rows += ended.z
	place_moved += ended.w
	return ended.x


## Offers the rows from [param from] on to [member active]. Answers its words; empty when it took nothing.
func _run_active(batch: GSFpsMotorBatch, events: GSFpsTickEvents, from: int) -> PackedInt64Array:
	_place_waiting(batch)
	var at_end := Time.get_ticks_usec() if native_timers else 0
	var said: PackedInt64Array = active.call(_roster_tick, events, from)  # perf-lint: allow dynamic_call one game hook per run of rows (level 81)
	if said.size() < 5 or said[2] == 0:
		return PackedInt64Array()
	roster_ends += said[2]
	native_ends += said[2]
	if at_end != 0:
		native_end_us += Time.get_ticks_usec() - at_end
	place_calls += int(said[3] > 0)
	place_rows += said[3]
	place_moved += said[4]
	return said


## Both calls' second loop: each prepared row's motor answer, its controller's tick end and the game's hooks, in order.
func _finish_rows(batch: GSFpsMotorBatch, tick_number: int, events: GSFpsTickEvents, live: Callable, post: Callable) -> int:
	var n := controllers.size()
	var motored := 0
	var spans := span.is_valid() and span_post.is_valid()
	if spans:
		span_rows.fill(0)
	var spanned := 0
	var slots := events.slots_ready()
	var ends := slots and _ends_native(batch)
	var actives := ends and active.is_valid()
	for i in range(n):
		if i < spanned:
			continue
		var row := rows[i]
		if row == ABSENT:
			continue
		if spans and span_rows[i] != 0 and (row >= 0 or span_rests):
			spanned = _run_span(batch, tick_number, events, i)
			if spanned > i:
				for k in range(i, spanned):
					motored += int(rows[k] >= 0)
				continue
		if actives and row >= 0 and _plain[i] != 0 and batch.answered(row):
			var said := _run_active(batch, events, i)
			if not said.is_empty():
				motored += said[2]
				spanned = said[0]
				if said[1] != 0:
					# Its controller has ended; the game's part is the script's.
					var waits := controllers[spanned]
					waits.event_rows = events
					waits.event_entity = spanned
					post.call(spanned, rows[spanned], said[1] == 2)  # perf-lint: allow dynamic_call the game hook per row is the batch API (level 53)
					waits.event_rows = null
					spanned += 1
				continue
		if not bool(live.call(i)):  # perf-lint: allow dynamic_call the game hook per row is the batch API (level 53)
			faults += 1
			if row >= 0:
				batch.skip(row)
			continue
		var controller := controllers[i]
		controller.event_rows = events
		controller.event_entity = i
		var told := false
		if row >= 0:
			motored += 1
			if controller.has_external_velocity():
				faults += 1
			if ends and _plain[i] != 0 and batch.answered(row) and _end_native(batch, tick_number, events, i, i + 1) > i:
				told = batch.told(row)
			else:
				told = batch.finish(row)
				if _plain[i] != 0:
					_end_plain(controller, tick_number, deltas[i], events, slots, false)
				else:
					controller.end_tick(tick_number, deltas[i])
		post.call(i, row, told)  # perf-lint: allow dynamic_call the game hook per row is the batch API (level 53)
		controller.event_rows = null
	return motored


## The run of marked rows from [param from] on, taken together as far as the game goes ([member span]). Answers the row after
## it; [param from] when none was taken, and nothing happened.
func _run_span(batch: GSFpsMotorBatch, tick_number: int, events: GSFpsTickEvents, from: int) -> int:
	var most := mini(controllers.size(), from + SPAN_ROWS)
	var limit := from
	var first := -1
	var next := -1
	while limit < most and span_rows[limit] != 0:
		var row := rows[limit]
		if row >= 0:
			if (next >= 0 and row != next) or controllers[limit].has_external_velocity():
				break
			if first < 0:
				first = row
			next = row + 1
		elif row != NO_MOTOR or not span_rests or controllers[limit].state.batch_dirty:
			break
		limit += 1
	if first >= 0:
		var ready := batch.ready_to(first, next)
		if ready < next:
			limit = from
			while rows[limit] < ready:
				limit += 1
	if limit == from:
		return from
	var to: int = span.call(from, limit)  # perf-lint: allow dynamic_call one game hook per run of rows (level 71)
	var slots := events.slots_ready()
	var together := native_place and _place != null and batch.native() != null
	var ends := slots and _ends_native(batch)
	var taken := from
	for i in range(from, to):
		if i < taken or rows[i] < 0:
			continue
		if ends and _plain[i] != 0:
			taken = _end_native(batch, tick_number, events, i, to)
			if taken > i:
				continue
		var controller := controllers[i]
		controller.event_rows = events
		controller.event_entity = i
		var _told := batch.finish(rows[i])
		if _plain[i] != 0:
			_end_plain(controller, tick_number, deltas[i], events, slots, together)
		else:
			# Its own hooks may look at the players before it.
			_place_waiting(batch)
			controller.end_tick(tick_number, deltas[i])
		controller.event_rows = null
	_place_waiting(batch)
	if to > from:
		span_post.call(from, to)  # perf-lint: allow dynamic_call one game hook per run of rows (level 71)
	return to


## After [method tick]: derives [param events] once and emits every row's signals through its controller
## ([method GSFpsController.dispatch_row], entities being row numbers as [method tick] records them), then clears the
## table. Answers the derived events.
func dispatch(events: GSFpsTickEvents) -> int:
	var count := events.derive()
	var n := controllers.size()
	var cursor := 0
	for r in range(events.row_count):
		var e := events.entity_at(r)
		var controller: GSFpsController = controllers[e] if e >= 0 and e < n else null
		if controller == null:
			cursor = events.skip(cursor, e)
			continue
		cursor = controller.dispatch_row(events, r, cursor)
	events.clear()
	return count
