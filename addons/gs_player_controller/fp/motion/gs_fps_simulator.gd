class_name GSFpsSimulator
extends RefCounted

## A player's own movement, run ahead of time on a copy of their state: what a bot plans a surf ride with.
## A second [GSFpsMotor] over a copy of the body, tunables, modifiers and modes, not a model of the first;
## query-only, never touches the live player. Reasoning and usage: docs/motor.md, "Simulating ahead".

# No log channel: a pure function with counters.

const _Ahead := preload("gs_fps_ahead.gd")

## What a simulated tick ended in, as [member oracle] and [member mechanics] report it.
const EVENT_NONE := 0
## Arrived: inside what the caller's course counts as the goal.
const EVENT_GOAL := 1
## Fell: a pit, a teleport that leads back, a lethal volume.
const EVENT_PIT := 2
## Below the lowest point the course allows.
const EVENT_BELOW := 3

var motor: GSFpsMotor = null
var body: GSFpsBody = null
var delta: float = 1.0 / 60.0

## `func(state: GSFpsState) -> int` (an EVENT_*): what the course says the state is in, after
## each tick. Unset, every state is [constant EVENT_NONE].
var oracle: Callable = Callable()

## `func(state, motor, delta, start: Vector3) -> int` (an EVENT_*), run after each motor tick and before
## [member oracle]: whatever a game runs on a player beside the motor. [param start] is where the tick
## began. It may change the state; a non-zero answer ends the step.
var mechanics: Callable = Callable()

## Whether [method advance] may run ticks natively once [method set_ahead] was told the course. The operator switch.
static var native_enabled: bool = true

var _ahead: _Ahead = null
## [member oracle] and [member mechanics] as [method set_ahead] was told them: a callable set later is a rule it does not know.
var _told_oracle: Callable = Callable()
var _told_mechanics: Callable = Callable()

## Motor ticks this simulator has run, and the microseconds they took: the compute cost.
var steps: int = 0
var usec: int = 0


## Builds the motor. [param live_motor] and [param live_body] are read, never written; [param p_body]
## replaces the body copy for a body type that cannot copy itself. Returns null when there is no body.
func setup(tunables: GSFpsTunables, live_motor: GSFpsMotor, live_body: GSFpsBody,
		tick_rate: int, p_body: GSFpsBody = null) -> GSFpsSimulator:
	body = p_body if p_body != null else (live_body.copy_for_simulation() if live_body != null else null)
	if body == null:
		return null
	motor = GSFpsMotor.new(tunables.duplicate() as GSFpsTunables, body)
	motor.set_tick_rate(tick_rate)
	GSFpsNetSync.set_tick_rate(tick_rate)
	delta = 1.0 / float(maxi(tick_rate, 1))
	if live_motor != null:
		motor.surfaces = live_motor.surfaces
		motor.surface_resolver = live_motor.surface_resolver
		var i := 0
		while live_motor.modifier_at(i) != null:
			var _id := motor.register_modifier(live_motor.modifier_at(i))
			i += 1
		# Modes hold nothing between ticks (the rule in docs/motor.md), so the same instance
		# serves both motors; registering in id order gives every mode the same id here.
		var mode_id := GSFpsState.FIRST_CUSTOM_MODE
		while live_motor.mode_for(mode_id) != null:
			var _m := motor.register_mode(live_motor.mode_for(mode_id))
			mode_id += 1
	return self


## One tick of [param state] (changed in place) under [param command]; what it ended in.
func step(state: GSFpsState, command: GSFpsCommand) -> int:
	var began := Time.get_ticks_usec()
	var start := state.position
	motor.simulate(state, command, delta)
	var event := EVENT_NONE
	if mechanics.is_valid():
		event = int(mechanics.call(state, motor, delta, start))  # perf-lint: allow dynamic_call the bot's injected mechanics
	steps += 1
	usec += Time.get_ticks_usec() - began
	if event == EVENT_NONE and oracle.is_valid():
		event = int(oracle.call(state))  # perf-lint: allow dynamic_call the bot's injected oracle
	return event


## Says as data what [member oracle] and [member mechanics] answer as they are set now, so [method advance] can run them
## in GameSpice Sim; the layouts are in docs/motor.md, "Simulating ahead". False keeps every tick in script.
# hot-script: runs once per simulator
func set_ahead(places: Array[PackedFloat64Array], course: Array[PackedFloat64Array]) -> bool:
	_told_oracle = oracle
	_told_mechanics = mechanics
	_ahead = _Ahead.new()
	if not _ahead.open(self, places, course):
		_ahead = null
	return _ahead != null


## Up to [param ticks] ticks of [param state] in one native call, action [param first] (-1: none) for the first
## [param held], then [param policy]'s; the same bits as [method step]. Empty: the next tick must be [method step]'s.
# native-twin: GSSimAhead.run
func advance(state: GSFpsState, policy: Object, ticks: int, first: int, held: int, reference: float,
		want_path: bool = false) -> PackedFloat64Array:
	if ticks < 1 or not _told():
		return PackedFloat64Array()
	var began := Time.get_ticks_usec()
	var r := _ahead.run(self, state, policy, ticks, first, held, reference, want_path)
	if not r.is_empty():
		steps += int(r[1])
		usec += Time.get_ticks_usec() - began
	return r


## Whether the course and the volumes are still those [method set_ahead] was told.
# hot-script: one comparison
func _told() -> bool:
	return _ahead != null and native_enabled and oracle == _told_oracle and mechanics == _told_mechanics


## A surf pilot that decides and looks ahead in GameSpice Sim ([code]GSSimSurfPilot[/code]) for one ride on this
## simulator, or null: [param rules] is the horizon, the ticks between checks, and the forecast and veto budgets.
# hot-script: once a ride
func native_pilot(policy: Object, rules: PackedInt64Array, reference: float) -> RefCounted:
	return _ahead.pilot(policy, rules, reference) if _told() else null


## This tick of [param pilot] for [param state], unchanged: the action and the ride's counters ([code]GSSimSurfPilot.turn[/code]), or empty when
## the script pilots the rest. [param act] `(state, action) -> GSFpsCommand` and [param worth] `(state) -> float` serve what stays script.
# native-twin: GSSimSurfPilot.turn
func pilot_turn(pilot: RefCounted, state: GSFpsState, act: Callable, worth: Callable) -> PackedFloat64Array:
	if not _told():
		return PackedFloat64Array()
	var began := Time.get_ticks_usec()
	var was := usec
	var r := _ahead.turn(pilot, self, state, act, worth)
	if not r.is_empty():
		steps += int(r[_Ahead.RAN])
		usec = was + Time.get_ticks_usec() - began
	return r


## A command: the view at [param yaw] degrees, the stick at [param move] (x strafes right, y
## forward), jump held or not. What a caller that may not name [GSFpsCommand] builds one with.
func command(yaw: float, move: Vector2, jump: bool) -> GSFpsCommand:
	var c := GSFpsCommand.new()
	c.yaw = yaw
	c.move = move
	c.set_button(GSFpsCommand.BUTTON_JUMP, jump)
	return c


## Microseconds a motor tick has cost on average, 0 before the first.
func tick_usec() -> float:
	return float(usec) / float(steps) if steps > 0 else 0.0


func describe() -> Dictionary:
	return {"steps": steps, "tick_usec": snappedf(tick_usec(), 0.1), "delta": delta,
		"body": body.get_script().get_global_name() if body != null and body.get_script() != null else "?"}


func describe_lines() -> PackedStringArray:
	var d := describe()
	return PackedStringArray(["simulator  %d motor ticks, %.1f us each, %s" % [d["steps"], d["tick_usec"], d["body"]]])
