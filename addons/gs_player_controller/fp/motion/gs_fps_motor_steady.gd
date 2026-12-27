extends "gs_fps_motor_native.gd"

## The one-piece batch row of a steady walker, split out of [GSFpsMotor] to keep that file under the size gate; it is the
## layer between the native tick and the motor.


func _wants_sprint(command: GSFpsCommand) -> bool:
	var t := tunables
	return (
		t.can_sprint and (command.buttons & GSFpsCommand.BUTTON_SPRINT) != 0
		and command.move.length_squared() > 0.0001 and not _effects.deny_move
		and not (t.can_crouch and (command.buttons & GSFpsCommand.BUTTON_CROUCH))
		and not (t.can_walk and (command.buttons & GSFpsCommand.BUTTON_WALK))
	)


## Values 23..38 of a row, as [method _fill_full_extra] writes them.
# native-twin: GSSimRosterTick.begin_rows
func _consts_values(c: PackedFloat64Array) -> PackedFloat64Array:
	var s := _surface
	var push := s.push
	return PackedFloat64Array([  # perf-lint: allow alloc only when the kept values change
		c[0], c[1], c[2] * s.jump_scale * c[1], _fill_speed, c[3], s.max_speed_scale, s.friction_scale, c[4],
		s.accelerate_scale, c[5], c[6], push.x, push.y, push.z, c[7], c[8],
	])


## Whether a modifier [param state] holds forces or grants noclip, whose tick start is [method batch_prepare]'s.
# native-twin: GSSimRosterTick.begin_rows
func _touches_noclip(state: GSFpsState) -> bool:
	for entry: Vector2i in state.modifiers:
		var definition := modifier_at(entry.x)
		if definition != null and (definition.forces_noclip or definition.grants_noclip):
			return true
	return false


## [method batch_prepare] in one piece for a player whose resident row (API 49) already holds all but this tick's command:
## a plain walker with the body and tunables the row was last sent with; a changed button, load, surface or held modifier only
## makes the speed and the kept values again. The row is then
## [constant BATCH_READY]; false, with nothing changed that [method batch_prepare] does not do again, for every other
## tick. [method batch_prepare] is the specification: a change there belongs here too.
func batch_steady(
	state: GSFpsState, command: GSFpsCommand, delta: float, extra: PackedFloat64Array, meta: PackedInt64Array, row: int,
	meta_len: int, owner: Object
) -> bool:
	var t := tunables
	if (
		batch_slot < 0 or state.batch_dirty or batch_slot_owner != owner or batch_slot_state != state
		or batch_slot_tun_for != t or _fill_for != t or batch_slot_tun_custom or surfaces != null or not perf_caches
		or profile or t.stamina_enabled or not _consts_native
	):
		return false
	var rev := t.revision
	var scale := max_speed_scale
	if (
		rev != batch_slot_tun_rev or rev != _fill_rev or scale != batch_slot_tun_scale
		or _fill_clean.is_empty()
		or _Statics.runs_after_wall_jump != 1 or not _Statics.native_tick or not _Statics.native_full
	):
		return false
	var held := not _effects_clean or not state.modifiers.is_empty()
	if held and _touches_noclip(state):
		return false
	var f := state._f
	var mode := int(f[_Cols.MODE])
	var grounded := mode == GSFpsState.Mode.GROUND
	if (not grounded and mode != GSFpsState.Mode.AIR) or _modes.has(mode):
		return false
	var buttons := command.buttons
	var previous := int(f[_Cols.PREVIOUS_BUTTONS])
	var move := command.move
	var sprint := (buttons & GSFpsCommand.BUTTON_SPRINT) != 0 and _wants_sprint(command)
	if (
		((buttons & ~previous) & GSFpsCommand.BUTTON_NOCLIP) != 0 and t.can_noclip
		or Vector3(f[0], f[1], f[2]) != batch_slot_position or Vector3(f[3], f[4], f[5]) != batch_slot_velocity
	):
		return false
	var rest := _rest_valid and grounded
	if rest and (not _rest_native or idle_fast_path and buttons == 0 and move == Vector2.ZERO):
		return false
	var at := row * meta_len
	var bits := 4 | ROW_CROUCH | ROW_FILL | GSFpsHullBody.stand_bit
	batch_body = body.native_batch_open(meta, at) if GSFpsMotorBatch.opens_bodies else null
	if batch_body != null:
		bits |= ROW_BODY
	else:
		body.begin_tick()
		batch_body = body.native_batch(meta, at)
	if batch_body == null or batch_body != batch_slot_body:
		return false
	_body_waits = bits & ROW_BODY != 0
	if reuse_settled_ground:
		bits |= 2
	if rest and state.surface == _rest_surface and (_rest_ground_node == null or _rest_ground_unmoved()):
		bits |= 1
	if batch_events_allowed and GSFpsMotorBatch.native_events:
		bits |= ROW_EVENTS
	var filled := buttons if sprint else buttons & ~GSFpsCommand.BUTTON_SPRINT
	if filled != _fill_buttons or load_fraction != _fill_load or scale != _fill_scale:
		_fill_speed = t.speed_for(filled, load_fraction, scale)
		_fill_buttons = filled
		_fill_load = load_fraction
		_fill_scale = scale
	batch_states = true
	batch_crouch = true
	batch_fill = true
	batch_tun_custom = false
	_crouch_pending = true
	view_turn = 0.0
	ticks_simulated += 1
	_rest_valid = rest
	batch_clocks = 3 if grounded else 1
	var yaw := command.yaw
	state.begin_plain_tick(yaw, clampf(command.pitch, t.pitch_min, t.pitch_max), grounded, sprint)
	# After the sprint and the tick number, as _simulate_head has them: a tick's sprint goes by the last tick's effects.
	var c := _fill_clean
	if held:
		_expire_modifiers(state)
		_rebuild_effects(state)
		if not _effects_clean:
			_fill_values_into(_fill_dirty)
			c = _fill_dirty
	if not _consts_kept(c):
		_consts_keep(c, _consts_values(c))
	meta[at + 3] = batch_clocks
	var o := row * GSFpsMotorBatch.COLS_EXTRA
	extra[o] = 0.0
	extra[o + 1] = bits
	extra[o + 5] = delta
	extra[o + 6] = buttons
	extra[o + 7] = previous
	extra[o + 8] = move.x
	extra[o + 9] = move.y
	extra[o + 10] = yaw
	return true
