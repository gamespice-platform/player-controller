extends RefCounted

## [GSFpsSimulator]'s ticks run in one GameSpice Sim call ([code]GSSimAhead[/code]): policy, motor, map volumes and course
## together. The script loop over [method GSFpsSimulator.step] stays the specification; whatever this leaves, it takes on.

# No log channel: the motor's own warns.

const NATIVE_CLASS := &"GSSimAhead"
## What a subclass of [GSFpsSimulator] may define for itself: its ticks then stay in script.
const HOOKS: PackedStringArray = ["step", "command"]
## The values of a motor row that are not the state's columns, and the first of them in a whole row.
const EXTRA := 27
const EXTRA_AT := 12
## Where [method run]'s answer keeps its flags, sums and columns, and how many columns there are.
const FLAGS := 3
const SUMS := 4
const COLUMNS := 23
const COLUMN_COUNT := 32
const PATH := COLUMNS + COLUMN_COUNT
## The columns a crouch is held in: a crouching player's tick is the script's.
const CROUCH := 30
## A bot's whole pilot, its look-ahead included, in one call a tick; the first of [method turn]'s values that is not
## the pilot's own answer (the ticks run natively, their flags, then the sums).
const PILOT_CLASS := &"GSSimSurfPilot"
const RAN := 7

var _native: RefCounted = null
var _extra := PackedFloat64Array()
var _meta := PackedInt64Array([0, 0, 0])
# Whose tick [method turn] is answering; set only while it runs, so a pilot kept past its simulator holds nothing.
var _sim: GSFpsSimulator = null
var _ridden: GSFpsState = null
var _act: Callable = Callable()
var _worth: Callable = Callable()


## Whether the library has the class and took both lists of rows.
# hot-script: runs once per simulator, when its course is told
func open(sim: GSFpsSimulator, places: Array[PackedFloat64Array],
		course: Array[PackedFloat64Array]) -> bool:
	if places.size() != 4 or course.size() != 3 or not ClassDB.class_exists(NATIVE_CLASS):
		return false
	if GSNativeHooks.overridden(sim, GSFpsSimulator, HOOKS, "simulator"):
		return false
	_native = ClassDB.instantiate(NATIVE_CLASS) as RefCounted
	return (
		_native != null and bool(_native.call(&"set_places", places[0], places[1], places[2], places[3]))  # perf-lint: allow dynamic_call once per simulator
		and bool(_native.call(&"set_course", course[0], course[1], course[2]))  # perf-lint: allow dynamic_call once per simulator
	)


## Up to [param steps] ticks of [param state]; see [method GSFpsSimulator.advance].
# hot-script: glue of one GSSimAhead.run call per forecast, not per tick
func run(sim: GSFpsSimulator, state: GSFpsState, policy: Object, steps: int, first: int, held: int,
		reference: float, want_path: bool) -> PackedFloat64Array:
	var m := sim.motor
	var idle := sim.command(state.yaw, Vector2.ZERO, false)
	var tun := _tunables(m, state, idle)
	if tun.is_empty():
		return PackedFloat64Array()
	var nat := sim.body.native_batch_open(_meta, 0)
	if nat == null:
		return PackedFloat64Array()
	state.sprinting = false
	_extra.resize(EXTRA)
	m._fill_full_extra(state, idle, sim.delta, _extra, -EXTRA_AT)
	var plan := PackedInt64Array([steps, first, held, _meta[0], _meta[1], _meta[2], int(m.reuse_settled_ground),  # perf-lint: allow alloc one per forecast
		state.ground_ticks, int(want_path), GSFpsCommand.BUTTON_JUMP])
	var r: PackedFloat64Array = _native.call(&"run", nat, policy, tun, state._f, _extra, plan, reference)  # perf-lint: allow dynamic_call one per forecast
	if r.size() < PATH or r[1] < 1.0:
		return PackedFloat64Array()
	_apply(m, state, r)
	sim.body.native_batch_done(int(r[SUMS + 7]), int(r[SUMS + 8]), int(r[SUMS + 9]))
	return r


## The whole tick's tunables where every tick of a ride may be the native one, else empty: what
## [method GSFpsMotor.batch_prepare] asks of a row, for a player who neither crouches nor holds a key but jump.
# hot-script: asked once per forecast, before the native call
static func _tunables(m: GSFpsMotor, state: GSFpsState, idle: GSFpsCommand) -> PackedFloat64Array:
	var f := state._f
	if (
		m.get_script() != GSFpsMotor or not GSFpsMotor.native_full or f.size() != COLUMN_COUNT
		or f[CROUCH] != 0.0 or f[CROUCH + 1] != 0.0
		or m.tunables.aim_button & GSFpsCommand.BUTTON_JUMP != 0
	):
		return PackedFloat64Array()
	m._rebuild_effects(state)
	if not m._clocks_may_wait(state, idle) or m._wall_jump_run_in_script(state):
		return PackedFloat64Array()
	var tick := m._native_tick_tun(state)
	return tick if tick.is_empty() else m._native_full_tun(tick)


## Leaves the state and the motor's counters as that many [method GSFpsMotor.simulate] calls would have.
# hot-script: writes one native answer back per forecast
static func _apply(m: GSFpsMotor, state: GSFpsState, r: PackedFloat64Array) -> void:
	_leave(m, state, r.slice(COLUMNS, PATH), int(r[1]), int(r[2]), int(r[FLAGS]))
	_forget(m)
	_count(m, int(r[1]), int(r[FLAGS]), r, SUMS)


# hot-script: writes one native answer back per forecast
static func _leave(m: GSFpsMotor, state: GSFpsState, columns: PackedFloat64Array, ticks: int, ground: int,
		flags: int) -> void:
	state._f = columns
	if flags & 4 != 0:
		state.surface = &""
	state.tick += ticks
	state.pitch = clampf(0.0, m.tunables.pitch_min, m.tunables.pitch_max)
	state.ground_ticks = ground
	state.sprinting = false
	state.stamina = 1.0
	state.stamina_exhausted = false
	state.stamina_delay_left = 0.0


## What the motor kept of its last tick in script is not of the state it ticks next.
# hot-script: before a native call
static func _forget(m: GSFpsMotor) -> void:
	m._rest_valid = false
	m.batch_clocks = 0
	m._crouch_pending = false


# hot-script: writes one native answer back per forecast or pilot turn
static func _count(m: GSFpsMotor, ticks: int, flags: int, r: PackedFloat64Array, at: int) -> void:
	m.ticks_simulated += ticks
	m.depenetrated_ticks += int(r[at])
	m.embedded_ticks += int(r[at + 1])
	m.lifted_ticks += int(r[at + 2])
	m.stuck_ticks += int(r[at + 3]) + int(r[at + 18])
	m.duplicate_plane_ticks += int(r[at + 4])
	m.crease_leg_ticks += int(r[at + 5])
	m.split_leg_ticks += int(r[at + 6])
	m.slides += int(r[at + 10])
	m.launches += int(r[at + 11])
	m.dashes += int(r[at + 12])
	m.wall_runs += int(r[at + 13])
	m.wall_jumps += int(r[at + 14])
	m.view_turn = r[at + 15]
	m.reused_ground_ticks += int(r[at + 16])
	m.settled_ground_ticks += int(r[at + 17])
	if flags & 16 != 0:
		GSLog.warn(GSFpsMotor.CHANNEL, "velocity became non-finite; reset to zero")


# A whole pilot in one call: GSSimSurfPilot decides and simulates, and asks for the four things below.

## A pilot for one ride with [param policy]'s actions, or null; [param rules] is `GSSimSurfPilot.setup`'s.
# hot-script: once a ride
func pilot(policy: Object, rules: PackedInt64Array, reference: float) -> RefCounted:
	if not ClassDB.class_exists(PILOT_CLASS):
		return null
	var p := ClassDB.instantiate(PILOT_CLASS) as RefCounted
	var asked: Array[Callable] = [_origin, _open, _step, _score]  # perf-lint: allow alloc once a ride
	if p == null or not p.call(&"setup", _native, policy, rules, reference, asked):  # perf-lint: allow dynamic_call once a ride
		return null
	return p


## One tick of [param p] for [param state], which it does not change; see [method GSFpsSimulator.pilot_turn].
# native-twin: GSSimSurfPilot.turn
func turn(p: RefCounted, sim: GSFpsSimulator, state: GSFpsState, act: Callable, worth: Callable) -> PackedFloat64Array:
	_sim = sim
	_ridden = state
	_act = act
	_worth = worth
	var r: PackedFloat64Array = p.call(&"turn", state._f)  # perf-lint: allow dynamic_call one per bot riding
	_sim = null
	_ridden = null
	_act = Callable()  # perf-lint: allow dynamic_call drops the pilot's reference, one per bot riding
	_worth = Callable()  # perf-lint: allow dynamic_call drops the pilot's reference, one per bot riding
	if not r.is_empty() and r[RAN] > 0.0:
		_count(sim.motor, int(r[RAN]), int(r[RAN + 1]), r, RAN + 2)
		sim.body.native_batch_done(int(r[RAN + 9]), int(r[RAN + 10]), int(r[RAN + 11]))
	return r


## A copy of the ridden state to simulate from.
# hot-script: once a forecast or veto, asked by the native pilot
func _origin() -> Array:  # perf-lint: allow untyped_array the native call's answer, once a forecast
	return _parts(_ridden.duplicate_state())


# hot-script: once a forecast or veto, asked by the native pilot
func _parts(state: GSFpsState) -> Array:  # perf-lint: allow untyped_array the native call's answer, once a forecast
	var m := _sim.motor
	var idle := _sim.command(state.yaw, Vector2.ZERO, false)
	var tun := _tunables(m, state, idle)
	var extra := PackedFloat64Array()  # perf-lint: allow alloc once a forecast
	if not tun.is_empty():
		var sprinting := state.sprinting
		state.sprinting = false
		extra.resize(EXTRA)
		m._fill_full_extra(state, idle, _sim.delta, extra, -EXTRA_AT)
		state.sprinting = sprinting
	return [state, state._f, tun, extra,  # perf-lint: allow alloc once a forecast
		PackedInt64Array([int(m.reuse_settled_ground), state.ground_ticks, GSFpsCommand.BUTTON_JUMP])]  # perf-lint: allow alloc once a forecast


## The body to tick with its masks; null where its ticks are the script's.
# hot-script: once a pilot turn, asked by the native pilot
func _open() -> Array:  # perf-lint: allow untyped_array the native call's answer
	_forget(_sim.motor)
	return [_sim.body.native_batch_open(_meta, 0), _meta]  # perf-lint: allow alloc the native call's answer


## The state [param ticks] native ticks after [param from], which stays as it is.
# hot-script: a state the pilot hands to script
func _state(from: GSFpsState, columns: PackedFloat64Array, ground: int, ticks: int, flags: int) -> GSFpsState:
	var state := from.duplicate_state()
	if ticks > 0:
		_leave(_sim.motor, state, columns, ticks, ground, flags)
	return state


# hot-script: a tick the motor has no native answer for
func _step(from: GSFpsState, columns: PackedFloat64Array, ground: int, ticks: int, flags: int, action: int) -> Array:  # perf-lint: allow untyped_array the native call's answer
	var state := _state(from, columns, ground, ticks, flags)
	var event := _sim.step(state, _act.call(state, action))  # perf-lint: allow dynamic_call the pilot's own command
	var out := _parts(state)
	out.push_front(event)
	return out


# hot-script: the course's own score, once a simulated future
func _score(from: GSFpsState, columns: PackedFloat64Array, ground: int, ticks: int, flags: int) -> float:
	return float(_worth.call(_state(from, columns, ground, ticks, flags)))  # perf-lint: allow dynamic_call the course's own score
