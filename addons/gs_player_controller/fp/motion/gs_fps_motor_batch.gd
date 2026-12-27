class_name GSFpsMotorBatch
extends RefCounted

## The columns layout by path, not by its global name, so a run whose class cache predates it still parses.
const _Cols := preload("../core/gs_fps_state_columns.gd")
const _Statics := preload("gs_fps_motor_statics.gd")
## Several players' motor ticks in runs of one native call (GameSpice Sim's [code]GSSimMotorBatch[/code]), for a server's players' loop.
## The game first [method add]s every player in roster order (each motor runs the part of its tick no other player can change), then in the same order [method finish]es one, does its own work for that player and goes on. A run is the consecutive rows GameSpice Sim can tick; it is ticked when its first row is finished, each row seeing the earlier ones where they came to rest, as the players' ticks one after another do. A player that ends its tick elsewhere (a teleport, a death) takes the rows after it back ([method moved_after]); they run again. The answers are [method GSFpsMotor.simulate]'s to the bit.

const NATIVE_CLASS := &"GSSimMotorBatch"
const _IN := 55
const _OUT := 45
## Values per row of [code]GSSimMotorBatch.run_slots[/code]'s answer: the 45, then the row's new state columns (API 49).
const _SLOT := _OUT + _Cols.STRIDE
## Values [method post_row] writes per row (API 34).
const POST := 7
## Bits of [method roster_flags], [code]GSSimRosterTick.begin_rows[/code]'s (API 76).
const ROSTER_OPENS_BODIES := 1
const ROSTER_EVENTS := 2
const ROSTER_BEFORE := 4
## Values per row beside the state's columns where the batch hands GameSpice Sim the columns themselves (API 37).
const COLS_EXTRA := 27

## Whether the rows go to GameSpice Sim as each state's columns ([code]GSSimMotorBatch.run_cols[/code]: no per-field copy in or
## out of a 55-value row) when the library has it; off fills the rows field by field as before. Same bits either way
## (examples/motor_batch_parity.gd). On by default; a game's operator switch may turn it off. Read at [method start].
static var native_cols: bool = true
## Whether, on [member native_cols], GameSpice Sim also keeps each motor's rest stamp and decides its reuse, and keeps
## each player's state columns in a row of its own across ticks ([code]GSSimMotorBatch.run_slots[/code], API 49): a
## state's columns are sent again only when a script write marked them ([member GSFpsState.batch_dirty]), and no
## columns are copied in or out per tick but the answer. Same bits either way (examples/motor_batch_parity.gd). On by
## default. Read at [method start].
static var native_state: bool = true
## Whether, on [member native_state], GameSpice Sim also says what each tick changed (mode, height, slide, wall run;
## [member GSFpsMotor.batch_events], API 47), so the controller's tick end compares only those. Same signals either way
## (examples/motor_batch_parity.gd). On by default; the operator switch for it.
static var native_events: bool = true
## Whether, on [member native_state], GameSpice Sim also runs each row's crouch at the row's turn
## ([member GSFpsMotor.batch_crouch], API 48) instead of the script at [method add]. Same bits either way
## (examples/motor_batch_parity.gd). On by default; the operator switch for it.
static var native_crouch: bool = true
## Whether, on [member native_state], GameSpice Sim also fills each row's height from its resident columns and answers
## the command's yaw ([member GSFpsMotor.batch_fill], API 62), so [method add] leaves both to it. Same bits either way
## (examples/motor_batch_parity.gd). On by default; the operator switch for it.
static var native_fill: bool = true
## Whether, on [member native_state], GameSpice Sim also hands each row's new state columns as a packed array of their
## own ([code]GSSimMotorBatch.run_slots_into[/code], API 63) that [method finish] takes as is, not cut out of the answer.
## Same bits either way (examples/motor_batch_parity.gd). On by default; the operator switch. Read at [method start].
static var native_finish: bool = true
## Whether, with all of the above, a player whose resident row needs only this tick's command is prepared in one piece
## ([method GSFpsMotor.batch_steady]) instead of by [method GSFpsMotor.batch_prepare]'s steps. Same bits either way
## (examples/motor_batch_parity.gd). On by default; the operator switch for it. Read at [method start].
static var steady_rows: bool = true
## Whether, on [member steady_rows], GameSpice Sim also opens and closes a steady row's body tick
## ([method GSFpsBody.native_batch_open], API 75). Same bits either way (examples/motor_batch_parity.gd). On by default;
## the operator switch for it. Read at [method start].
static var native_body: bool = true
## [member native_body] as the running loop found it: the library has [code]row_body[/code] and the loop tries steady rows.
static var opens_bodies: bool = false

## Rows ticked natively, native calls, rows taken back and rows found stale, since the game last cleared them.
var rows: int = 0
var runs: int = 0
var retakes: int = 0
var stale: int = 0
## Of [member runs], the ones that handed GameSpice Sim the states' columns ([member native_cols]).
var cols_runs: int = 0
## Of [member cols_runs], the ones GameSpice Sim kept the rest stamps and the columns in ([member native_state]).
var state_runs: int = 0
## Of [member state_runs], the ones GameSpice Sim answered each row's columns in a packed array of their own ([member native_finish]).
var finish_runs: int = 0
## On [member native_state]: the states whose columns were sent to their resident row (made, marked dirty or moved).
var pushes: int = 0
## Of [member pushes], the ones a write that did not mark [member GSFpsState.batch_dirty] made (an error is printed).
var unmarked: int = 0
## Rows [method add] prepared in one piece ([member steady_rows]).
var steady: int = 0
## Of [member steady], the ones whose body tick GameSpice Sim opened and closed ([member native_body]).
var opened: int = 0

var _native: Object = null
## Loops started, and for how many of them a player moved after its tick is expected to be moved again ([method _run]).
var _loop: int = 0
const _MOVED_LOOPS: int = 8
## Meta values per row: 4 where GameSpice Sim runs the rows' clocks too ([code]run_rows[/code]), else 3.
var _meta_len: int = 3
## Whether the library has [code]run_cols[/code], and whether this loop uses it.
var _cols_ok := false
var _use_cols := false
## Whether the library has [code]run_slots[/code], and whether this loop uses it.
var _states_ok := false
var _crouch_ok := false
## Whether the library has [code]slot_push_before[/code] (API 55: [member GSFpsMotor.batch_before]).
var _before_ok := false
## Whether the library has [code]row_fill[/code] (API 62: [member GSFpsMotor.batch_fill]).
var _fill_ok := false
## Whether the library has [code]row_body[/code] (API 75: [member native_body]).
var _body_ok := false
## Whether the library has [code]run_slots_into[/code] (API 63: [member native_finish]), and whether this loop uses it.
var _finish_ok := false
var _stale_ok := false
var _use_finish := false
## Whether this loop tries [member steady_rows].
var _use_steady := false
## Resident rows [method _slot_for] made.
var _made: int = 0
var _use_states := false
var _delta: float = 0.0
var _count: int = 0
var _motors: Array[GSFpsMotor] = []
var _states: Array[GSFpsState] = []
var _commands: Array[GSFpsCommand] = []
var _bodies: Array = []  # perf-lint: allow untyped_array handed to GSSimMotorBatch as is: the native run takes plain Arrays
var _tuns: Array = []  # perf-lint: allow untyped_array handed to GSSimMotorBatch as is: the native run takes plain Arrays
var _stage := PackedByteArray()
## Each row's tick length ([method add]'s delta, else [method start]'s).
var _deltas := PackedFloat64Array()
var _meta := PackedInt64Array()
var _in := PackedFloat64Array()
## On [member _use_cols]: the [constant COLS_EXTRA] values beside each row's columns and a whole row for
## [method GSFpsMotor.batch_refill]; without [member _use_states] also each row's state columns and the ones answered.
var _extra := PackedFloat64Array()
var _cols: Array = []  # perf-lint: allow untyped_array handed to GSSimMotorBatch as is: the native run takes plain Arrays
var _cols_new: Array = []  # perf-lint: allow untyped_array handed to GSSimMotorBatch as is: the native run takes plain Arrays
## On [member _use_states]: each row's resident row in GameSpice Sim ([member GSFpsMotor.batch_slot]).
var _slots := PackedInt64Array()
## Values per row in [member _out]: [constant _SLOT] on [member _use_states] (but [member _use_finish]), else [constant _OUT].
var _stride: int = _OUT
var _row := PackedFloat64Array()
var _sent_position := PackedVector3Array()
var _sent_velocity := PackedVector3Array()
var _out := PackedFloat64Array()
## [member _out] holds rows [member _out_from] up to [member _out_to].
var _out_from: int = 0
var _out_to: int = 0
## The row [method finish] last ended with the batch's answer, at [member _applied_at] in [member _out]; -1 when none.
var _applied_row: int = -1
var _applied_at: int = 0


## Whether the loaded GameSpice Sim has the batch.
static func available() -> bool:
	return ClassDB.class_exists(NATIVE_CLASS)


## Runs the rows on [param native], a [code]GSSimMotorBatch[/code] someone else holds (a game's native server tick,
## [code]GSSimServerTick.motor[/code], reads the resident rows straight after the loop), instead of one of its own; null
## goes back to its own at the next [method start]. Every motor's resident row is made again in the new batch at its
## next tick (same bits); call it between loops, never inside one. False, and nothing changed, when [param native] is not a [code]GSSimMotorBatch[/code] (API 51).
func use_native(native: Object) -> bool:
	if native != null and not native.is_class(NATIVE_CLASS):
		push_error("GSFpsMotorBatch.use_native: %s is not a %s" % [native.get_class(), NATIVE_CLASS])
		return false
	_native = native
	if native != null:
		_take_native()
	return true


## The batch [method start] runs the rows on (made there when none was handed to [method use_native]).
func native() -> Object:
	return _native


## Starts a players' loop of ticks [param delta] long; false when GameSpice Sim has no batch (the game ticks each player itself).
# hot-script: once a loop, readies GSSimMotorBatch
func start(delta: float) -> bool:
	if _native == null:
		if delta <= 0.0 or not ClassDB.class_exists(NATIVE_CLASS):
			return false
		_native = ClassDB.instantiate(NATIVE_CLASS)
		_take_native()
	_use_cols = _cols_ok and native_cols
	_use_states = _use_cols and _states_ok and native_state
	_use_finish = _use_states and _finish_ok and native_finish
	_use_steady = steady_rows and _use_states and _crouch_ok and native_crouch and _fill_ok and native_fill
	opens_bodies = _use_steady and _body_ok and native_body
	_stride = _SLOT if _use_states and not _use_finish else _OUT
	_delta = delta
	_count = 0
	_out_from = 0
	_out_to = 0
	_applied_row = -1
	_loop += 1
	_native.begin()
	return true


## Adds [param motor]'s tick and runs its start; the row to [method finish]. [param delta] above zero is this row's tick
## length instead of [method start]'s (a body that sat out ticks makes them up in one, API 26).
func add(motor: GSFpsMotor, state: GSFpsState, command: GSFpsCommand, delta: float = -1.0) -> int:
	var row := _count
	_count += 1
	if _stage.size() < _count:
		_grow(_count)
	_motors[row] = motor
	_states[row] = state
	_commands[row] = command
	_deltas[row] = delta if delta > 0.0 else _delta
	if _use_steady and motor.batch_steady(state, command, _deltas[row], _extra, _meta, row, _meta_len, _native):
		steady += 1
		opened += int(motor._body_waits)
		_stage[row] = GSFpsMotor.BATCH_READY
		_slots[row] = motor.batch_slot
		motor.batch_before = _before_ok and motor.batch_events_allowed and GSFpsTickEvents.native_slots
		_sent_position[row] = motor.batch_slot_position
		_sent_velocity[row] = motor.batch_slot_velocity
		return row
	var stage: int
	motor.batch_states = _use_states and motor.batch_motor_state() != null
	motor.batch_crouch = motor.batch_states and _crouch_ok and native_crouch
	motor.batch_fill = motor.batch_states and _fill_ok and native_fill
	var before_slot := -1
	if motor.batch_states and _before_ok and motor.batch_events_allowed and GSFpsTickEvents.native_slots:
		before_slot = _push_before(motor, state)
	if _use_cols:
		stage = motor.batch_prepare(state, command, _deltas[row], _extra, _meta, row, _meta_len, COLS_EXTRA)
	else:
		stage = motor.batch_prepare(state, command, _deltas[row], _in, _meta, row, _meta_len)
	_stage[row] = stage
	if stage == GSFpsMotor.BATCH_READY:
		if motor.batch_states:
			var kept := unmarked + _made
			_slots[row] = _slot_for(motor, state)
			# A row made again here, or sent for a write that did not mark it, did not hold the tick's start.
			motor.batch_before = before_slot >= 0 and unmarked + _made == kept
		elif _use_states:
			_slots[row] = -1
		elif _use_cols:
			_cols[row] = state._f
		_bodies[row] = motor.batch_body
		_tuns[row] = motor.batch_tun
		var f := state._f
		_sent_position[row] = Vector3(f[0], f[1], f[2])
		_sent_velocity[row] = Vector3(f[3], f[4], f[5])
	return row


## Every per-row array at [param n] rows.
func _grow(n: int) -> void:
	_motors.resize(n)
	_states.resize(n)
	_commands.resize(n)
	_bodies.resize(n)
	_tuns.resize(n)
	_stage.resize(n)
	_deltas.resize(n)
	_meta.resize(n * _meta_len)
	_in.resize(n * _IN)
	_cols.resize(n)
	_cols_new.resize(n)
	_slots.resize(n)
	_extra.resize(n * COLS_EXTRA)
	_sent_position.resize(n)
	_sent_velocity.resize(n)


## Makes room for [param n] more rows, for a caller that fills them itself (API 76).
func reserve(n: int) -> void:
	if _stage.size() < _count + n:
		_grow(_count + n)


## Counts a row GameSpice Sim started, and ran when [param ran], outside this batch's own calls (API 85).
# hot-script: counters beside the native call
func count_lane(body_opened: bool, ran: bool) -> void:
	steady += 1
	opened += int(body_opened)
	if ran:
		runs += 1
		rows += 1
		cols_runs += 1
		state_runs += 1
		finish_runs += 1


## [method count_lane] of [param begun] rows at once, [param bodies_opened] with their body opened and [param ran] run (API 88).
# hot-script: counters beside the native call
func count_lanes(begun: int, bodies_opened: int, ran: int) -> void:
	steady += begun
	opened += bodies_opened
	runs += ran
	rows += ran
	cols_runs += ran
	state_runs += ran
	finish_runs += ran


## How GameSpice Sim may start and end this loop's steady rows itself (the ROSTER_ bits), -1 when it may not (API 76).
func roster_flags() -> int:
	if not (_use_steady and _use_finish and _meta_len == 4):
		return -1
	if _Statics.runs_after_wall_jump != 1 or not (_Statics.native_tick and _Statics.native_full):
		return -1
	return (ROSTER_OPENS_BODIES if opens_bodies else 0) | (ROSTER_EVENTS if native_events else 0) \
		| (ROSTER_BEFORE if _before_ok and GSFpsTickEvents.native_slots else 0)


## Whether row [param row]'s answer is in hand, running the native call for it when it waits unmoved; a row moved since
## [method add] is [method finish]'s (API 76).
func answered(row: int) -> bool:
	if _stage[row] != GSFpsMotor.BATCH_READY:
		return false
	if row >= _out_to or row < _out_from:
		var f := _states[row]._f
		if Vector3(f[0], f[1], f[2]) != _sent_position[row] or Vector3(f[3], f[4], f[5]) != _sent_velocity[row]:
			return false
		_run(row)
	return row < _out_to


## [method finish]'s answer for a row GameSpice Sim ended (API 76).
func told(row: int) -> bool:
	return _meta[row * _meta_len] == 3


## Ends row [param row]'s motor tick. True when GameSpice Sim's hull world already holds where the player came to rest; on false
## the game tells it ([method moved_after] is not needed then: no later row has run).
func finish(row: int) -> bool:
	var stage := _stage[row]
	_applied_row = -1
	if stage == GSFpsMotor.BATCH_DONE:
		return false
	var motor := _motors[row]
	var state := _states[row]
	if stage == GSFpsMotor.BATCH_READY:
		# The state's getters inlined: two script calls fewer a row ([member GSFpsState.position] reads the same columns).
		var f := state._f
		if Vector3(f[0], f[1], f[2]) != _sent_position[row] or Vector3(f[3], f[4], f[5]) != _sent_velocity[row]:
			# Something moved the player between add and its turn: the row and the ones after it are redone from here.
			stale += 1
			_take_back(row)
			if _use_cols:
				_refill_cols(motor, state, row)
			else:
				motor.batch_refill(state, _commands[row], _deltas[row], _in, row)
			if _meta_len > 3:
				_meta[row * _meta_len + 3] = motor.batch_clocks
		if row >= _out_to or row < _out_from:
			_run(row)
		if row < _out_to:
			_applied_row = row
			_applied_at = (row - _out_from) * _stride
			if _use_states:
				# The resident row holds the answered columns now; a write after this marks the state again.
				state.batch_dirty = false
				var at := _applied_at
				if _use_finish:
					motor.batch_apply_cols(state, _commands[row], _cols_new[row], _out, at)
				else:
					motor.batch_apply_cols(state, _commands[row], _out.slice(at + _OUT, at + _SLOT), _out, at)
				var g := state._f
				motor.batch_slot_position = Vector3(g[0], g[1], g[2])
				motor.batch_slot_velocity = Vector3(g[3], g[4], g[5])
			else:
				if _use_cols:
					motor.batch_apply_cols(state, _commands[row], _cols_new[row], _out, _applied_at)
				else:
					motor.batch_apply(state, _commands[row], _out, _applied_at)
				# Not through the setters, and no resident row took it: one kept from native_state on is stale now.
				if not state.batch_dirty: state.mark_dirty()
			return _meta[row * _meta_len] == 3
	motor.batch_resume(state, _commands[row], _deltas[row])
	return false


## Runs the native call now when no [method finish] has yet and the first row waits for it, so a game may read the rows' answers
## before a first player who has no motor tick. States change at their [method finish] as before (API 73).
func run_ahead() -> void:
	if _use_states and _out_to == 0 and _count > 0 and _stage[0] == GSFpsMotor.BATCH_READY:
		_run(0)


## How far from [param row], before [param limit], the rows' answers are in hand and the hull world was told of them: a
## [method finish] of each would only write its state and answer true. [param row] when its own is not (API 71).
func ready_to(row: int, limit: int) -> int:
	if not _use_states or row < _out_from:
		return row
	var most := mini(limit, _out_to)
	var r := row
	while r < most and _stage[r] == GSFpsMotor.BATCH_READY and _meta[r * _meta_len] == 3:
		var f := _states[r]._f
		if Vector3(f[0], f[1], f[2]) != _sent_position[r] or Vector3(f[3], f[4], f[5]) != _sent_velocity[r]:
			break
		r += 1
	return r


## Writes row [param row]'s state after its motor into [param into] at [param at], [constant POST] values: velocity x and z,
## mode, crouch fraction, slide time, wall-run time, sprinting (1 or 0); GameSpice Sim's [code]GSSimPlayerPost[/code]
## input columns. Call it after [method finish] of that row, before the next row's. True when they came from the batch's answer
## (the velocity unrounded: as a float32 it is the state's), false when read from the state (a row the script ended).
func post_row(row: int, into: PackedFloat64Array, at: int) -> bool:
	var state := _states[row]
	into[at + 3] = state.crouch_fraction
	into[at + 6] = 1.0 if state.sprinting else 0.0
	if row == _applied_row:
		var o := _applied_at
		into[at] = _out[o + 3]
		into[at + 1] = _out[o + 5]
		into[at + 2] = _out[o + 9]
		into[at + 4] = _out[o + 26]
		into[at + 5] = _out[o + 31]
		return true
	var v := state.velocity
	into[at] = v.x
	into[at + 1] = v.z
	into[at + 2] = state.mode
	into[at + 4] = state.slide_time
	into[at + 5] = state.wall_run_time
	return false


## The player of row [param row] will not tick after all (it died since [method add]). The start of its tick stays run:
## the tick is counted and the stance moved, which the loop one player after another would not have done.
func skip(row: int) -> void:
	if _stage[row] == GSFpsMotor.BATCH_DONE:
		return
	_take_back(row)
	_stage[row] = GSFpsMotor.BATCH_DONE
	_motors[row].batch_cancel(_states[row], _commands[row], _deltas[row])


## The player of row [param row] ended its tick somewhere else than its motor left it, or died: the rows after it run again.
## The game tells the hull world where the player is now.
# hot-script: notes one number and rolls the native rows back
func moved_after(row: int) -> void:
	_motors[row].batch_moved_loop = _loop
	_take_back(row + 1)


## Drops what the loop holds (the motors and states of the last tick). The players' resident rows stay: each motor gives
## its back when freed ([method GSFpsMotor.batch_slot_release]).
func clear() -> void:
	_count = 0
	_motors.clear()
	_states.clear()
	_commands.clear()
	_bodies.clear()
	_tuns.clear()
	_stage.clear()
	_deltas.clear()
	_cols.clear()
	_cols_new.clear()
	_slots.clear()


func _take_native() -> void:
	_meta_len = 4 if ClassDB.class_has_method(NATIVE_CLASS, &"run_rows") else 3
	_cols_ok = _meta_len > 3 and ClassDB.class_has_method(NATIVE_CLASS, &"run_cols")
	_states_ok = _cols_ok and ClassDB.class_has_method(NATIVE_CLASS, &"run_slots")
	_crouch_ok = _states_ok and ClassDB.class_has_method(NATIVE_CLASS, &"crouch_rows")
	_before_ok = _states_ok and ClassDB.class_has_method(NATIVE_CLASS, &"slot_push_before")
	_fill_ok = _states_ok and ClassDB.class_has_method(NATIVE_CLASS, &"row_fill")
	_body_ok = _fill_ok and ClassDB.class_has_method(NATIVE_CLASS, &"row_body")
	_stale_ok = _states_ok and ClassDB.class_has_method(NATIVE_CLASS, &"slot_stale")
	_finish_ok = _states_ok and ClassDB.class_has_method(NATIVE_CLASS, &"run_slots_into")


func _take_back(row: int) -> void:
	if row >= _out_to or _out_to <= _out_from:
		return
	retakes += 1
	_native.rollback(row)
	_out_to = maxi(row, _out_from)


## [method GSFpsMotor.batch_refill] for a row of columns: the whole row rebuilt as [method add] filled it, refilled from the
## state, and its columns taken again (on [member _use_states] sent to its resident row before the run).
func _refill_cols(motor: GSFpsMotor, state: GSFpsState, row: int) -> void:
	# The refill reads the state, so a crouch left to the batch is run first.
	motor.batch_crouch_now(state, _commands[row], _deltas[row])
	if _row.size() != _IN:
		_row.resize(_IN)
	var c: PackedFloat64Array = state._f if _use_states else _cols[row]
	var e := row * COLS_EXTRA
	for i in 12:
		_row[i] = c[i]
	for i in COLS_EXTRA:
		_row[12 + i] = _extra[e + i]
	for i in _Cols.CLOCK_COUNT:
		_row[39 + i] = c[_Cols.CLOCKS + i]
	motor.batch_refill(state, _commands[row], _deltas[row], _row, 0)
	for i in COLS_EXTRA:
		_extra[e + i] = _row[12 + i]
	if motor.batch_states:
		_extra[e + 1] = motor.batch_rest_bits(state)
	if _use_states:
		if not state.batch_dirty: state.mark_dirty()
	else:
		_cols[row] = state._f


## Before [method GSFpsMotor.batch_prepare]: [param motor]'s resident row, if it has one in this batch for this state,
## holds the state as its tick starts (sent now when marked, else as the row's first run or write of the loop finds it);
## the row, or -1 when it has none ([method _slot_for] makes it after the prepare).
func _push_before(motor: GSFpsMotor, state: GSFpsState) -> int:
	if motor.batch_slot < 0 or motor.batch_slot_owner != _native or motor.batch_slot_state != state:
		return -1
	if state.batch_dirty:
		_native.slot_push_before(motor.batch_slot, state._f)
		state.batch_dirty = false
		pushes += 1
		motor.batch_slot_position = state.position
		motor.batch_slot_velocity = state.velocity
	return motor.batch_slot


## [param motor]'s resident row in this loop's GameSpice Sim batch, made (or made again for another body or state) when
## it has none, its tunables resent when they changed. A state whose columns moved without a write that marks it is an
## error: it is printed and the columns sent anyway.
func _slot_for(motor: GSFpsMotor, state: GSFpsState) -> int:
	var tun := motor.tunables
	if (
		motor.batch_slot < 0 or motor.batch_slot_owner != _native or motor.batch_slot_body != motor.batch_body
		or motor.batch_slot_state != state
	):
		motor.batch_slot_release()
		motor.batch_slot = _native.slot_add(motor.batch_body, motor.batch_motor_state(), motor.batch_tun)
		motor.batch_slot_owner = _native
		motor.batch_slot_body = motor.batch_body
		motor.batch_slot_state = state
		if _stale_ok:
			state.batch_sink = _native
			state.batch_sink_slot = motor.batch_slot
		if motor.batch_key >= 0:
			motor.batch_slot_name()
		if not state.batch_dirty: state.mark_dirty()
		_made += 1
	elif (
		motor.batch_slot_tun_for != tun or motor.batch_slot_tun_rev != tun.revision
		or motor.batch_slot_tun_scale != motor.max_speed_scale
		# A custom mode's tail (its pitch and volumes) is sent each tick, and the walker's tunables after it.
		or motor.batch_tun_custom or motor.batch_slot_tun_custom
	):
		_native.slot_tun(motor.batch_slot, motor.batch_tun)
	elif not state.batch_dirty and (
		Vector3(state._f[0], state._f[1], state._f[2]) != motor.batch_slot_position
		or Vector3(state._f[3], state._f[4], state._f[5]) != motor.batch_slot_velocity
	):
		unmarked += 1
		push_error("GSFpsMotorBatch: a state's columns changed without GSFpsState.batch_dirty; sent again")
		if not state.batch_dirty: state.mark_dirty()
	motor.batch_slot_tun_for = tun
	motor.batch_slot_tun_rev = tun.revision
	motor.batch_slot_tun_scale = motor.max_speed_scale
	motor.batch_slot_tun_custom = motor.batch_tun_custom
	return motor.batch_slot


# hot-script: picks how far one GSSimMotorBatch call goes; the ticks run there
func _run(row: int) -> void:
	var to := row
	# The loop's first run takes every row it can (a game reads the answers ahead). After a take-back a run ends at the next
	# player whose game keeps moving it (one riding a push volume): the rows after it would only be taken back again.
	var again := _out_to > 0
	while to < _count and _stage[to] == GSFpsMotor.BATCH_READY:
		to += 1
		# A body outside the hull world does not tell it where it came to rest: the game does, before the next row.
		if _meta[(to - 1) * _meta_len] != 3:
			break
		if again and _loop - _motors[to - 1].batch_moved_loop <= _MOVED_LOOPS:
			break
	if _use_states:
		for r in range(row, to):
			var state := _states[r]
			if state.batch_dirty and _slots[r] >= 0:
				_native.slot_push(_slots[r], state._f)
				state.batch_dirty = false
				pushes += 1
		if _use_finish:
			_out = _native.run_slots_into(_slots, _meta, _extra, _cols_new, row, to)
			finish_runs += 1
		else:
			_out = _native.run_slots(_slots, _meta, _extra, row, to)
		cols_runs += 1
		state_runs += 1
	elif _use_cols:
		_out = _native.run_cols(_bodies, _tuns, _meta, _cols, _extra, _cols_new, row, to)
		cols_runs += 1
	elif _meta_len > 3:
		_out = _native.run_rows(_bodies, _tuns, _meta, _in, row, to)
	else:
		_out = _native.run(_bodies, _tuns, _meta, _in, row, to)
	_out_from = row
	_out_to = row + _out.size() / _stride
	rows += _out_to - row
	runs += 1
