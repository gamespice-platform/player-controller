extends RefCounted

## One player's controller tick at a time through the controller batch (API 79), for a game whose player loop runs each
## player's own work between the ticks. [method tick] stands in for [method GSFpsController.simulate_tick]: the motor and,
## on a steady tick, the tick's start, end and edges run in GameSpice Sim. Every signal, [signal GSFpsController.simulated]
## with them, is out before the call returns, so nothing the game does for a player moves in the order.
##
## One walk serves all players of a game: they share its motor batch and event table, and each keeps a lane of its own.
##
## The ordinary [method GSFpsController.simulate_tick] runs instead, for that player or that tick, when
## [member enabled] is off, the library has no motor batch, the phase timers run, the game holds the controller's signals
## itself ([member GSFpsController.event_rows]), a signal handler ticks a player from inside a tick, the motor is of a script
## that extends [GSFpsMotor], or the controller's script overrides one of [constant Batch.INLINED] or [constant STOOD_IN]. A script that overrides only [code]_on_pre_simulate[/code] and
## [code]_on_post_simulate[/code] may still be walked: see [constant Batch.WALK_HOOKS].
##
## The statistics and [member GSFpsState.airborne_time] are up to date before the edge signals here, after them in
## [method GSFpsController.simulate_tick].
##
## [method GSFpsController.simulate_tick] itself goes through a walk all controllers share (API 86), so a predicting client's
## ticks and its replays run here too: a replayed tick keeps the statistics and the late edges out, as there.
## No class_name: preload by path
## ([code]fp/nodes/gs_fps_roster_walk.gd[/code]).

const Batch := preload("gs_fps_controller_batch.gd")
const SERVER_CLASS := &"GSSimServerTick"
## What [method tick] never calls, beyond [constant Batch.INLINED]: a script that overrides one of them keeps its own tick.
const STOOD_IN: Array[StringName] = [&"simulate_tick", &"_emit_early_edges", &"_emit_late_edges"]

## Off: every tick is the controller's own [method GSFpsController.simulate_tick].
static var enabled: bool = true
## Since the program started: ticks that went through the batch, and ticks left to the controller.
static var walked: int = 0
static var own_ticks: int = 0

var _motors := GSFpsMotorBatch.new()
var _events := GSFpsTickEvents.new()
## Controller instance id -> its lane; null for one whose script keeps its own tick.
var _lanes: Dictionary[int, Batch] = {}
var _busy: bool = false
var _available: bool = GSFpsMotorBatch.available()


func _init() -> void:
	if not (ClassDB.class_exists(SERVER_CLASS) and ClassDB.class_has_method(SERVER_CLASS, &"motor")
			and ClassDB.class_has_method(SERVER_CLASS, &"derive_slots")):
		return
	var server: Object = ClassDB.instantiate(SERVER_CLASS)
	var motor: Object = server.call(&"motor")
	if _motors.use_native(motor) and not _events.use_native(server):
		var _back := _events.use_native(null)


## [method GSFpsController.simulate_tick] of [param controller], its command applied. Answers whether it was walked.
func tick(controller: GSFpsController, tick_number: int, delta: float) -> bool:
	return walk(controller, tick_number, delta) or _own_tick(controller, tick_number, delta)


## [method tick] without the fallback (API 86): false, and nothing happened, when this tick is the controller's own to run.
# hot-script: picks the lane and runs the game's hooks and signals; GSSimRosterTick.walk_row runs the tick
func walk(controller: GSFpsController, tick_number: int, delta: float) -> bool:
	if (_busy or not enabled or not _available or delta <= 0.0 or not Batch.roster or GSFpsMotor.profile
			or controller.event_rows != null or not controller._started
			or controller.drive == GSFpsController.Drive.REMOTE or controller.motor.get_script() != GSFpsMotor):
		return false
	var lane := lane_for(controller)
	if lane == null:
		return false
	_busy = true
	if lane.hooked:
		controller._on_pre_simulate(tick_number, delta)
	# After the hook: it may have moved what the motor stands on.
	var _started := _motors.start(delta)
	_tell(controller, lane, lane.tick_one(_motors, tick_number, _events, delta), tick_number, delta)
	_busy = false
	return true


## The lane of [param controller], opened on its first tick; null when its script keeps its own tick (API 88).
# hot-script: the per-player walk looks its lane up here each tick, as it did inline; the native rows ask once per join
func lane_for(controller: GSFpsController) -> Batch:
	var id := controller.get_instance_id()
	if not _lanes.has(id):
		_open(controller, id)
	return _lanes[id]


## A walked tick's edges, hooks and [signal GSFpsController.simulated], in [method GSFpsController.simulate_tick]'s order.
# hot-script: signals and hooks that scripts listen to; moved out of tick unchanged
func _tell(controller: GSFpsController, lane: Batch, ticked: bool, tick_number: int, delta: float) -> void:
	walked += 1
	if _events.row_count > 0:
		if lane.hooked:
			_events.side[0] &= ~GSFpsTickEvents.SIDE_SIMULATED
		var _count := lane.dispatch(_events)
	elif ticked and not lane.hooked:
		controller.simulated.emit(tick_number, controller.state)
	if lane.hooked:
		controller._on_post_simulate(tick_number, delta)
		controller.simulated.emit(tick_number, controller.state)


## The script's part of a row [code]GSSimRosterLanes.run[/code] does not end (API 88): [param took] is
## [code]walk_row[/code]'s answer, -1 for a controller that keeps its own tick. The batch is left started and empty.
func rest(controller: GSFpsController, took: int, tick_number: int, delta: float) -> void:
	if took < 0:
		_busy = false
		var _walked := tick(controller, tick_number, delta)
		_busy = true
	else:
		var lane := lane_for(controller)
		var ticked := took & Batch.LANE_ENDED != 0 or lane.tick_rest(_motors, tick_number, _events, delta, took, false)
		_tell(controller, lane, ticked, tick_number, delta)
	var _started := _motors.start(delta)


func _own_tick(controller: GSFpsController, tick_number: int, delta: float) -> bool:
	own_ticks += 1
	controller.simulate_tick(tick_number, delta)
	return false


## A lane for [param controller], and an end to those of players since freed.
func _open(controller: GSFpsController, id: int) -> void:
	for old: int in _lanes.keys():
		if not is_instance_id_valid(old):
			var _gone := _lanes.erase(old)
	var lane := Batch.new()
	_lanes[id] = lane if not overrides_tick(controller.get_script()) and lane.open_lane(controller) else null


## Whether [param script], or one it extends below [GSFpsController], overrides one of [constant STOOD_IN].
static func overrides_tick(script: Script) -> bool:
	return _definitions(script) != _definitions(GSFpsController)


static func _definitions(script: Script) -> int:
	var count := 0
	for m in script.get_script_method_list():
		count += int(STOOD_IN.has(StringName(m["name"])))
	return count
