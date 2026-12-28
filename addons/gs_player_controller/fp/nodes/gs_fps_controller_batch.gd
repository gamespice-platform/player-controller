extends RefCounted

## Every player's controller tick in one call (API 53; its signals through the table since API 54): [method GSFpsController.begin_tick] and
## [method GSFpsMotorBatch.add] for each row in order, then for each row in order [method GSFpsMotorBatch.finish] and
## [method GSFpsController.end_tick], with the game's own work before and after each row as three hooks. The order is
## exactly the loop a game wrote by hand around the motor batch, so the states and signals are the same to the bit; what
## goes is that loop's glue per player.
##
## Every signal of the tick goes through the event table ([member GSFpsController.event_rows] is set for every row): the
## motor's edges, the surface and modifier changes and [signal GSFpsController.simulated] (API 54). The game derives and
## dispatches them once after the call ([method dispatch], or its own walk of [method GSFpsControllerBatch.dispatch]). The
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
## The loops run in GameSpice Sim ([code]GSSimControllerBatch[/code]); without it nothing ticks. They start and end a
## controller whose script overrides none of [constant INLINED] themselves. Any other controller, and every one while the
## phase timers run, has its own [method GSFpsController.begin_tick] and [method GSFpsController.end_tick] called.
##
## No class_name: preload by path ([code]fp/nodes/gs_fps_controller_batch.gd[/code]); [code]examples/roster_rows_parity[/code]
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
const ROSTER_CLASS := &"GSSimRosterTick"
const LOOP_CLASS := &"GSSimControllerBatch"
## The answer bits of [code]GSSimRosterTick.walk_row[/code].
const LANE_ENDED := 4

## Since the program started: tick starts and tick ends run in the loops, place calls, the rows they took, the nodes moved.
static var roster_begins: int = 0
static var roster_ends: int = 0
## Of [member roster_begins] and [member roster_ends], the ones run many at a time on a steady tick.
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
var _roster_tick: Object = null
## The loops; null without GameSpice Sim.
var _loop: Object = null
## Set by [method open_lane]: the caller runs the controller's [constant HOOKS], so they do not count as overrides here.
var hooked: bool = false


func _init() -> void:
	if not ClassDB.class_exists(LOOP_CLASS):
		return
	_roster_tick = ClassDB.instantiate(ROSTER_CLASS)
	_roster_tick.call(&"setup", is_plain, GSFpsMotor, GSFpsState, GSFpsMotor.BATCH_READY)
	_roster_ticks.append(weakref(_roster_tick))
	_loop = ClassDB.instantiate(LOOP_CLASS)
	_loop.call(&"setup", GSFpsController, GSFpsMotor)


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
# native-twin: GSSimControllerBatch.tick
func tick(batch: GSFpsMotorBatch, tick_number: int, events: GSFpsTickEvents, pre: Callable, live: Callable, post: Callable) -> int:
	if events == null:
		push_error("GSFpsControllerBatch.tick: an event table is required; nothing ticked")
		return 0
	if _loop == null:
		return 0
	return _loop.call(&"tick", self, batch, tick_number, events, pre, live, post)  # perf-lint: allow dynamic_call gs-sim class, reached by name; once a tick


## [method tick] with every row prepared by the game beforehand (API 60): [member deltas] holds each row's delta (below
## zero leaves it out, zero keeps it without a motor tick) and its controller's command is applied. [param live] and
## [param post] are [method tick]'s. Answers the rows that ran a motor tick.
# native-twin: GSSimControllerBatch.filled
func tick_filled(batch: GSFpsMotorBatch, tick_number: int, events: GSFpsTickEvents, live: Callable, post: Callable) -> int:
	if events == null:
		push_error("GSFpsControllerBatch.tick_filled: an event table is required; nothing ticked")
		return 0
	if _loop == null:
		return 0
	return _loop.call(&"filled", self, batch, tick_number, events, live, post)  # perf-lint: allow dynamic_call gs-sim class, reached by name; once a tick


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
# native-twin: GSSimControllerBatch.one
func tick_one(batch: GSFpsMotorBatch, tick_number: int, events: GSFpsTickEvents, delta: float) -> bool:
	deltas[0] = delta
	return _loop != null and _loop.call(&"one", self, batch, tick_number, events, delta)  # perf-lint: allow dynamic_call gs-sim class, reached by name; once a tick


## What is left of [method tick_one] after a native call answered [param took] without [constant LANE_ENDED] (API 88).
## [param offer] off: GameSpice Sim refused the row already.
# native-twin: GSSimControllerBatch.rest
func tick_rest(batch: GSFpsMotorBatch, tick_number: int, events: GSFpsTickEvents, delta: float, took: int, offer: bool) -> bool:
	deltas[0] = delta
	return _loop != null and _loop.call(&"rest", self, batch, tick_number, events, took, offer)  # perf-lint: allow dynamic_call gs-sim class, reached by name; once a tick


## [method GSFpsMotorBatch.roster_flags] when [method tick_one] may offer its tick to GameSpice Sim whole, else -1 (API 85).
# hot-script: hook switches read once before the native call
func _walk_flags(batch: GSFpsMotorBatch, events: GSFpsTickEvents) -> int:
	const NEEDS := GSFpsMotorBatch.ROSTER_EVENTS | GSFpsMotorBatch.ROSTER_BEFORE
	if _loop == null or not events.slots_ready() or GSFpsMotor.profile:
		return -1
	var flags := batch.roster_flags()
	return flags if flags >= 0 and flags & NEEDS == NEEDS else -1


## Counts the rows of one [code]GSSimRosterLanes.run[/code] (API 88): [param begun] taken, [param ended] of them to the end.
# hot-script: hook counters beside the native call
static func count_lanes(begun: int, ended: int, placed: int, moved: int) -> void:
	roster_begins += begun
	native_begins += begun
	roster_ends += ended
	native_ends += ended
	native_lanes += ended
	place_calls += placed
	place_rows += placed
	place_moved += moved


## After [method tick]: derives [param events] once and emits every row's signals through its controller
## ([method GSFpsControllerBatch.dispatch], entities being row numbers as [method tick] records them), then clears the
## table. Answers the derived events.
# native-twin: GSSimControllerBatch.dispatch
func dispatch(events: GSFpsTickEvents) -> int:
	if _loop == null:
		return 0
	return _loop.call(&"dispatch", controllers, events)  # perf-lint: allow dynamic_call gs-sim class, reached by name; once a tick
