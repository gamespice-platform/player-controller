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

var _native: RefCounted = null
var _extra := PackedFloat64Array()
var _meta := PackedInt64Array([0, 0, 0])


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
	var ticks := int(r[1])
	state._f = r.slice(COLUMNS, PATH)
	if int(r[FLAGS]) & 4 != 0:
		state.surface = &""
	state.tick += ticks
	state.pitch = clampf(0.0, m.tunables.pitch_min, m.tunables.pitch_max)
	state.ground_ticks = int(r[2])
	state.stamina = 1.0
	state.stamina_exhausted = false
	state.stamina_delay_left = 0.0
	m.ticks_simulated += ticks
	m._rest_valid = false
	m.batch_clocks = 0
	m._crouch_pending = false
	m.depenetrated_ticks += int(r[SUMS])
	m.embedded_ticks += int(r[SUMS + 1])
	m.lifted_ticks += int(r[SUMS + 2])
	m.stuck_ticks += int(r[SUMS + 3]) + int(r[SUMS + 18])
	m.duplicate_plane_ticks += int(r[SUMS + 4])
	m.crease_leg_ticks += int(r[SUMS + 5])
	m.split_leg_ticks += int(r[SUMS + 6])
	m.slides += int(r[SUMS + 10])
	m.launches += int(r[SUMS + 11])
	m.dashes += int(r[SUMS + 12])
	m.wall_runs += int(r[SUMS + 13])
	m.wall_jumps += int(r[SUMS + 14])
	m.view_turn = r[SUMS + 15]
	m.reused_ground_ticks += int(r[SUMS + 16])
	m.settled_ground_ticks += int(r[SUMS + 17])
	if int(r[FLAGS]) & 16 != 0:
		GSLog.warn(GSFpsMotor.CHANNEL, "velocity became non-finite; reset to zero")
