extends "gs_fps_motor_slide.gd"

## The columns layout by path, not by its global name, so a run whose class cache predates it still parses.
const _Cols := preload("../core/gs_fps_state_columns.gd")

## The motor's native side: the tunables and input rows it hands GameSpice Sim, the answers it writes back, and the rest
## stamp that lets a settled walker skip its ground probe. Split out of [GSFpsMotor] for file size; it is the layer
## between that and gs_fps_motor_slide.gd, and nothing outside the motor names this script.


## The native tick's tunables for this tick, or empty when this tick may not run natively. Edge friction runs
## natively with a library that has it ([code]GSSimFpsBody.has_edge_friction[/code]), in the whole tick and in the
## halves, whose end reads it from the full array's tail ([method _native_tick_post]); without it such a motor ticks in
## script.
func _native_tick_tun(state: GSFpsState) -> PackedFloat64Array:
	var mode := int(state._f[_Cols.MODE])
	if mode != GSFpsState.Mode.GROUND and mode != GSFpsState.Mode.AIR:
		return PackedFloat64Array()
	return _native_tun_now()


## [method _native_tick_tun] whatever the mode: empty where the motor may not tick natively at all.
func _native_tun_now() -> PackedFloat64Array:
	return _glue.tunables(self)


## [method _native_tick_tun]'s array and [method _native_full_tun]'s, kept until [member tunables] or one of its values
## changes ([member GSFpsTunables.revision]): rebuilding them was a per-tick copy of about 75 values per player.
var _tun_cache := PackedFloat64Array()
var _tun_full_cache := PackedFloat64Array()
var _tun_for: GSFpsTunables = null
var _tun_rev := -1
## The [member max_speed_scale] the cached arrays hold (their max speed is the product).
var _tun_scale := 1.0


## Custom-mode ticks GameSpice Sim ran whole ([method GSFpsMoveMode._native_tail]), alone or in the batch.
var custom_native_ticks: int = 0
## Set by [method batch_prepare] around the head: a custom mode that may run natively leaves its tick to the batch, and
## [member batch_tun_custom] then holds that [member batch_tun] is [member _custom_tun].
var _custom_to_batch := false
var batch_tun_custom := false
## The full tunables (copied again when [method _native_tun_now] rebuilds them) then the mode's tail, reused per tick.
var _custom_tun := PackedFloat64Array()


## [member _custom_tun] with [param custom]'s tail written in, or empty to run its [code]_simulate[/code].
func _native_custom_tun(state: GSFpsState, command: GSFpsCommand, custom: RefCounted) -> PackedFloat64Array:
	if _native_tun_now().is_empty():
		return PackedFloat64Array()
	# gs-sim reads the tail at SWIM_TUN_AT (84), just after the edge friction's three values.
	if _custom_tun.size() < 84:
		_custom_tun.append_array(_native_full_tun(_tun_cache))
		if _custom_tun.size() != 84:
			_custom_tun.clear()
			return PackedFloat64Array()
	# Untyped like GSFpsMotor.mode_for: register_mode admits only GSFpsMoveMode, and naming it here would tie the parsers.
	return _custom_tun if custom._native_tail(state, command, self, _custom_tun, 84) else PackedFloat64Array()


## The move tunables [method _native_tick_full] sends after the tick ones.
func _native_full_tun(tun: PackedFloat64Array) -> PackedFloat64Array:
	return _glue.full_tunables(self, tun)


## The whole tick from the start ground check to the end one in one native call: the halves and every move between;
## false (nothing written) when the body cannot. [param tun] is [method _native_full_tun]'s, or a custom mode's
## [method _native_custom_tun].
func _native_tick_full(state: GSFpsState, command: GSFpsCommand, delta: float, tun: PackedFloat64Array) -> bool:
	return _glue.full_tick(self, state, command, delta, tun)


## The whole tick's input, 55 values from [param o] in [param a] (set by index: a literal built a Variant Array of every value, each tick).
func _fill_full_in(state: GSFpsState, command: GSFpsCommand, delta: float, a: PackedFloat64Array, o: int) -> void:
	_glue.fill(self, state, command, delta, a, o, false, true)


## The values of [method _fill_full_in]'s row that are not the state's columns, 12..38 of the row starting at [param o]:
## all a row of [code]GSSimMotorBatch.run_cols[/code] needs beside the columns (there [param o] is 12 before the row's).
## With [param bits] the row is one of [code]GSSimMotorBatch.run_states[/code]: 13 holds [method batch_rest_bits], and the
## rest position is the native stamp's.
func _fill_full_extra(
	state: GSFpsState, command: GSFpsCommand, delta: float, a: PackedFloat64Array, o: int, bits: bool = false
) -> void:
	_glue.fill(self, state, command, delta, a, o, bits, false)


## The effects and tunables cached while the motor has no modifiers.
var _fill_clean := PackedFloat64Array()
## Buffer for a tick with modifiers.
var _fill_dirty := PackedFloat64Array()
var _fill_for: GSFpsTunables = null
var _fill_rev := -1
var _fill_buttons := -1
var _fill_load := NAN
var _fill_speed := 0.0
var _fill_scale := NAN
## Whether this motor's native state keeps a [code]run_states[/code] row's values 23..38 ([code]set_consts[/code], API 40):
## the row then says so with bit 4 of value 13 and the script writes them only when what decides them changed.
var _consts_native := false
## What the kept values were made from: the effect and tunable values, the speed and the surface's values.
var _consts_c := PackedFloat64Array()
var _consts_speed := NAN
var _consts_surface: GSFpsSurface = null
var _consts_scales := PackedFloat64Array([NAN, NAN, NAN, NAN])
var _consts_push := Vector3(NAN, NAN, NAN)


var _rest_ground_node: Node3D = null
var _rest_ground_xform := Transform3D.IDENTITY


## The ground collider as a node, or null when it is not one (a stamp then never compares transforms).
func _ground_node(id: int) -> Node3D:
	return body.collider_node(id) if id != 0 else null


## False when the ground collider was moved since the stamp (a teleported platform leaves
## from under a rider whose own state does not change), or has been freed or left the tree.
func _rest_ground_unmoved() -> bool:
	if _rest_ground_node == null:
		return true
	if not is_instance_valid(_rest_ground_node) or not _rest_ground_node.is_inside_tree():
		return false
	return _rest_ground_node.global_transform == _rest_ground_xform


## After a [constant BATCH_READY] answer: the native body and tunables of the row.
var batch_body: Object = null
var batch_tun := PackedFloat64Array()
## The clocks and cooldowns of the prepared tick left to GameSpice Sim's row (bit 0), the tick having begun on the ground
## (bit 1): a fourth meta value for [code]GSSimMotorBatch.run_rows[/code]. Every end but [method batch_apply_cols] runs them here.
var batch_clocks: int = 0
## The row GameSpice Sim's batch keeps for this motor across ticks (API 49): its slot in [member batch_slot_owner]
## ([code]GSSimMotorBatch[/code]), -1 when none; [GSFpsMotorBatch] makes it and the motor gives it back when freed. The
## rest is what the slot was made or last sent with, and where the batch's answer left the player.
var batch_slot: int = -1
var batch_slot_owner: Object = null
var batch_slot_body: Object = null
var batch_slot_state: GSFpsState = null
var batch_slot_tun_for: GSFpsTunables = null
var batch_slot_tun_rev: int = -1
## The [member max_speed_scale] the slot's tunables were last sent with.
var batch_slot_tun_scale: float = 1.0
## Whether the slot's tunables were last sent with a custom mode's tail ([member batch_tun_custom]).
var batch_slot_tun_custom := false
## The batch's loop that last had this player moved after its tick ([method GSFpsMotorBatch.moved_after]).
var batch_moved_loop: int = -1000
var batch_slot_position := Vector3.ZERO
var batch_slot_velocity := Vector3.ZERO
## API 69. The player's row in GameSpice Sim's resident state table (a [code]GSSimPlayerState[/code] slot), -1 for none.
## Set it once: every resident row this motor gets is named by it ([method batch_slot_name]), so native code finds the
## player's motion from its state row with nothing sent per tick.
var batch_key: int = -1:
	set(value):
		if value != batch_key:
			batch_key = value
			batch_slot_name()


## Names the batch's row ([member batch_slot]) by [member batch_key]; nothing without a row or on a library without
## [code]GSSimMotorBatch.slot_key[/code].
func batch_slot_name() -> void:
	if batch_slot >= 0 and batch_slot_owner != null and batch_slot_owner.has_method(&"slot_key"):  # perf-lint: allow dynamic_call rare path: once per row made or renamed
		var _named: bool = batch_slot_owner.slot_key(batch_slot, batch_key)


## Gives back the batch's row ([member batch_slot]), if any.
func batch_slot_release() -> void:
	if batch_slot >= 0 and batch_slot_owner != null:
		batch_slot_owner.slot_remove(batch_slot)
	if batch_slot_state != null:
		batch_slot_state.batch_sink = null
	batch_slot = -1
	batch_slot_owner = null
	batch_slot_body = null
	batch_slot_state = null
	batch_slot_tun_for = null


func _notification(what: int) -> void:
	# A RefCounted cannot call its own methods while being deleted, so the slot goes back inline.
	if what == NOTIFICATION_PREDELETE and batch_slot >= 0 and batch_slot_owner != null:
		batch_slot_owner.slot_remove(batch_slot)
		if batch_slot_state != null:
			batch_slot_state.batch_sink = null


## Ends a [constant BATCH_READY] tick with the batch's answer: [param cols] is the state's columns the batch
## wrote, the answer's position to wall normal and the previous buttons in them; the
## rest of the answer (flags, counters, the view turn) is read from the 45 values at [param at] in [param out].
func batch_apply_cols(
	state: GSFpsState, command: GSFpsCommand, cols: PackedFloat64Array, out: PackedFloat64Array, at: int
) -> void:
	batch_clocks = 0
	_crouch_pending = false
	body.native_batch_done(int(out[at + 20]), int(out[at + 21]), int(out[at + 22]))
	# The batch took the columns at add; the yaw is the one column the answer does not write, so the state's stays.
	var yaw := state._f[_Cols.YAW]
	state._f = cols
	if cols[_Cols.YAW] != yaw:
		state._f[_Cols.YAW] = yaw
	_rest_valid = false
	if batch_states:
		var flags := int(out[at + 12])
		if flags & EVENTS_KNOWN != 0:
			batch_events = flags
		# A row with none of the settle bits (4, 32, 2, 16, 8: the common one) only takes its view turn.
		if flags & 62 == 0:
			view_turn = out[at + 39]
		else:
			_states_settle(state, cols, out, at)
	else:
		_glue.apply_counts(self, state, out, at, false)
	if surfaces != null:
		_settle_surface(state)
	if _body_waits:
		_body_waits = false
	else:
		body.end_tick()


## The rest stamp [code]GSSimMotorBatch.run_states[/code] keeps natively (GameSpice Sim's [code]GSSimMotorState[/code], API 38),
## made at the first such row.
var _mstate: Object = null
## Whether the native stamp is the current one, and whether the script's fields are ([method _rest_pull] copies them over).
var _rest_native := false
var _rest_in_script := true
## Set by [GSFpsMotorBatch] before [method batch_prepare]: this row goes to [code]run_states[/code].
var batch_states := false
## Set by [GSFpsMotorBatch] before [method batch_prepare] (API 48): a [member batch_states] row may leave its crouch to
## GameSpice Sim (row bit [constant ROW_CROUCH]); the crouch is then run natively at the row's turn, or by
## [method batch_crouch_now] on every other end.
var batch_crouch := false
## The row bit [method GSFpsHullBody.stand_bit] names, read by GameSpice Sim's roster walk for the rows it fills itself.
var batch_stand_hulls: int = GSFpsHullBody.stand_bit
## Set by [GSFpsMotorBatch] before [method batch_prepare] (API 62): a [member batch_states] row leaves its height to
## GameSpice Sim (row bit [constant ROW_FILL]), which takes it from the resident row's crouch fraction and answers the
## command's yaw, so [method batch_apply_cols] keeps the state's columns as they come.
var batch_fill := false
var _crouch_pending := false
## The row left opening and closing [member GSFpsMotor.body]'s tick to GameSpice Sim (row bit [constant ROW_BODY], API 75).
var _body_waits := false
## Set by the controller at its tick start ([method batch_events_begin], API 47): nothing but the motor
## has written the state since its end-of-tick snapshot, so a [code]run_states[/code] row may ask GameSpice Sim what the
## tick changed (row bit [constant ROW_EVENTS]). [method batch_prepare] adds what it knows: the clocks left to the row,
## the height unchanged by the crouch.
var batch_events_allowed := false
## What the batch said the tick changed, [constant EVENTS_KNOWN] and a bit per change ([constant EVENT_MODE],
## [constant EVENT_Y], [constant EVENT_SLIDE], [constant EVENT_WALL_RUN]); 0 when it was not asked. The controller reads
## it at its tick end and clears it.
var batch_events: int = 0
## Set by [GSFpsMotorBatch.add] (API 55): the resident row ([member batch_slot]) holds the state as the controller's
## tick started, for GameSpice Sim's event rows ([method GSFpsTickEvents.record_slot]). Cleared at each tick start.
var batch_before := false
const ROW_EVENTS := 8
const ROW_CROUCH := 16
const ROW_FILL := 32
## Row bit: GameSpice Sim opens and closes the row's body tick (its [code]row_body[/code], API 75).
const ROW_BODY := 64
const EVENTS_KNOWN := 64
const EVENT_MODE := 128
const EVENT_Y := 256
const EVENT_SLIDE := 512
const EVENT_WALL_RUN := 1024
## [member batch_events] as the controller's tick end took it ([method batch_events_take]) for [method may_change].
var tick_events: int = 0


## The controller's tick start: clears the events and allows them unless its [param script] overrides
## [code]_on_pre_simulate[/code] or [param external] velocity is pending.
func batch_events_begin(script: Script, external: Vector3) -> void:
	batch_events = 0
	tick_events = 0
	batch_before = false
	var id := script.get_instance_id()
	if not _Statics.pre_own.has(id):
		var own := script.get_script_method_list().filter(func(m): return m["name"] == "_on_pre_simulate")
		_Statics.pre_own[id] = own.size() > 1
	batch_events_allowed = not _Statics.pre_own[id] and external == Vector3.ZERO


## The controller's tick end: moves [member batch_events] to [member tick_events].
func batch_events_take() -> void:
	tick_events = batch_events
	batch_events = 0


## Whether the tick may have changed what [param bit] stands for ([constant EVENT_MODE] and the others): true unless the
## batch said what the tick changed and it was not that.
func may_change(bit: int) -> bool:
	return tick_events == 0 or tick_events & bit != 0


## This motor's native state for a [code]run_states[/code] row, or null when its rows cannot be ones.
func batch_motor_state() -> Object:
	if _mstate == null:
		if not ClassDB.class_exists(&"GSSimMotorState"):
			return null
		_mstate = ClassDB.instantiate(&"GSSimMotorState")
		_consts_native = _mstate.has_method(&"set_consts")  # perf-lint: allow dynamic_call once, when the native state is made
	return _mstate


## A [code]run_states[/code] row's value 13: the script's part of rest ok (1: the stamp is valid, the surface the stamped
## one, the ground node unmoved; a script stamp is handed to the native state first) and [member reuse_settled_ground] (2).
func batch_rest_bits(state: GSFpsState) -> int:
	return _glue.rest_bits(self, state)


func _rest_pull() -> void:
	_glue.pull_rest(self)


## [method batch_apply_cols]'s flags for a [code]run_states[/code] row: the counters only when flag 32 says one counted,
## the stamp made natively (flag 8), only its surface kept here.
func _states_settle(state: GSFpsState, cols: PackedFloat64Array, out: PackedFloat64Array, at: int) -> void:
	var flags := int(out[at + 12])
	if flags & 4 != 0:
		state.surface = &""
	if flags & 32 != 0:
		_glue.apply_counts(self, state, out, at, true)
	else:
		view_turn = out[at + 39]
	if flags & 2 != 0:
		reused_ground_ticks += 1
	if flags & 16 != 0:
		GSLog.warn(CHANNEL, "velocity became non-finite; reset to zero")
	if flags & 8 != 0:
		settled_ground_ticks += 1
		_rest_valid = reuse_settled_ground and int(cols[_Cols.MODE]) == GSFpsState.Mode.GROUND
		_rest_native = true
		_rest_in_script = false
		_rest_surface = state.surface
		_rest_ground_node = _ground_node(state.ground_id)
		if _rest_ground_node != null:
			_rest_ground_xform = _rest_ground_node.global_transform


# --- Crouch: gs-sim's gs-sim-motor crouch.rs is its twin for the batch ([member batch_crouch]); change both.

## Runs the crouch a prepared row left to GameSpice Sim ([member batch_crouch]) here instead: the row will not go to the
## batch after all, or is refilled from the state.
func batch_crouch_now(state: GSFpsState, command: GSFpsCommand, delta: float) -> void:
	if _body_waits:
		_body_waits = false
		body.begin_tick()
	if _crouch_pending:
		_crouch_pending = false
		_update_crouch(state, command, delta)
