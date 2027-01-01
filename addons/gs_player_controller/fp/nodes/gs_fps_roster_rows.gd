extends RefCounted

## A game's whole player loop in one native call (API 88, [code]GSSimRosterLanes[/code]): for each row, in order, the other
## hulls stand where that player saw them, its speed scale is set, its controller ticks as
## [code]gs_fps_roster_walk.gd[/code] ticks it, both are put back and its node stands on its feet. [method tick] then
## answers the rows due the game's after-move, for the game to do in one go.
##
## The game applies the commands first, fills the per-row columns, calls [method tick], then does its own work. A column left
## empty stands for its default. There is no script version: while [method ready] is false the game keeps its loop over
## [code]gs_fps_roster_walk.gd[/code]. A controller whose script a developer overrode, or a tick GameSpice Sim refuses, runs
## that walk's own script from inside the call ([member script_rows]).
## No class_name: preload by path ([code]fp/nodes/gs_fps_roster_rows.gd[/code]).

const Walk := preload("gs_fps_roster_walk.gd")
const Batch := preload("gs_fps_controller_batch.gd")
const LANES_CLASS := &"GSSimRosterLanes"
## [member after_rows]: never due, due every tick, due unless on the ground [member grounds] names.
enum After { NEVER, ALWAYS, NEW_GROUND }
## Where the native answer keeps what; the rows due follow.
enum _At { BEGUN, WALKED, OPENED, RAN, PLACED, MOVED, HULLS, RING, MISSED, TELEPORTED, UNSENT, SCRIPT, DUE }

## Off: [method ready] is false.
static var native: bool = true
## Since the program started: rows ended in the native loop, and rows the walk's script ran or finished.
static var native_rows: int = 0
static var script_rows: int = 0

## Per row: 0 leaves it out this tick.
var on := PackedByteArray()
## Per row: multiplies [member GSFpsMotor.max_speed_scale] for the tick (aiming, a carried load). Default 1.
var scales := PackedFloat64Array()
## Per row: an [enum After]. Default [constant After.NEVER].
var after_rows := PackedByteArray()
## Per row, for [constant After.NEW_GROUND]: the [member GSFpsState.ground_id] whose after-move has nothing to do; the game
## writes it when it finds so. [method forget] clears it.
var grounds := PackedInt64Array()
## The server's hull view; null: no hull moves. The other two are [method GSPlayerHullView.around]'s.
var view: GSPlayerHullView = null
var rules: GSPlayerBodyRules = null
var bodies: Dictionary = {}  # perf-lint: allow untyped_array the game's own dictionary, keyed as it likes
## Per row, four integers in place of the view's [member GSPlayerHullView.view_fn], which is not asked: lag in quarter ticks
## (below 0: none), the command's tick, back, span.
var views := PackedInt64Array()

var _walk := Walk.new()
var _loop: Object = null
var _probe: Batch = null


func _init() -> void:
	if ClassDB.class_exists(LANES_CLASS):
		_loop = ClassDB.instantiate(LANES_CLASS)


## Whether [method tick] may run now; false, and the game runs its own loop.
func ready() -> bool:
	if (not native or _loop == null or _probe == null or not Walk.enabled or not _walk._available or _walk._busy
			or GSFpsMotor.profile or (_hulls() and view.native_view() == null)):
		return false
	# The batch's flags follow its switches from one start to the next.
	return _walk._motors.start(1.0) and _probe._walk_flags(_walk._motors, _walk._events) >= 0


## The players in tick order. [param nodes] holds the node each stands on its feet, null for none; a node in the tree that
## cannot process leaves its row out. [param movers] holds each one's key in [member bodies]. Call it when a player joins or
## leaves, not every tick. It empties the per-row columns.
# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func set_rows(controllers: Array[GSFpsController], nodes: Array[Node3D] = [], movers: Array = []) -> void:  # perf-lint: allow untyped_array the game's own keys
	on = PackedByteArray()
	scales = PackedFloat64Array()
	after_rows = PackedByteArray()
	views = PackedInt64Array()
	var _g := grounds.resize(controllers.size())
	forget()
	var lanes: Array[Object] = []
	var ticks: Array[Object] = []
	var hooked := PackedByteArray()
	_probe = null
	for controller in controllers:
		var lane := _walk.lane_for(controller)
		lanes.append(lane)
		ticks.append(lane._roster_tick if lane != null else null)
		var _h := hooked.append(int(lane != null and lane.hooked))
		if _probe == null:
			_probe = lane
	if _loop != null:
		_loop.call(&"set_rows", GSFpsMotor, controllers, lanes, ticks, hooked, nodes, movers)  # perf-lint: allow dynamic_call gs-sim class, reached by name; once per join


## Makes every [constant After.NEW_GROUND] row due again.
# hot-script: rules runs once at load or setup: per join, leave or roster change. Per-tick work here: WRITE IT IN RUST.
func forget() -> void:
	grounds.fill(-1)


## Ticks every row at [param tick_number] ([method ready] first, [param delta] above 0). Answers the rows due their after-move.
# hot-script: one native call a tick for the whole loop
func tick(tick_number: int, delta: float) -> PackedInt64Array:
	if _hulls():
		_loop.call(&"set_view", view.native_view(), bodies, view.snap_fn, view.teleport_cut, view.reach)  # perf-lint: allow dynamic_call gs-sim class, reached by name; once a tick
	else:
		_loop.call(&"clear_view")  # perf-lint: allow dynamic_call gs-sim class, reached by name; once a tick
	var motors := _walk._motors
	var events := _walk._events
	var _started := motors.start(delta)
	var flags := _probe._walk_flags(motors, events)
	_walk._busy = true
	var told: PackedInt64Array = _loop.call(&"run", _walk, motors, events, events.native_table(), tick_number, delta, flags,  # perf-lint: allow dynamic_call one native call for the whole loop
			on, scales, views, after_rows, grounds)
	_walk._busy = false
	Batch.count_lanes(told[_At.BEGUN], told[_At.WALKED], told[_At.PLACED], told[_At.MOVED])
	motors.count_lanes(told[_At.BEGUN], told[_At.OPENED], told[_At.RAN])
	var script := told[_At.SCRIPT]
	script_rows += script
	native_rows += told[_At.WALKED]
	if view != null:
		view.count_native(told[_At.HULLS], told[_At.RING], told[_At.MISSED], told[_At.TELEPORTED], told[_At.UNSENT])
	return told.slice(_At.DUE)


# hot-script: rules asked only by an overridden tick or one the native lanes refuse. Per-tick work here: WRITE IT IN RUST.
func _hulls() -> bool:
	return view != null and rules != null and rules.solid and rules.unlag
