class_name GSFpsMotor
extends "gs_fps_motor_steady.gd"

## The movement simulation. Deterministic, engine-independent, and the only place movement rules live.
##
## [codeblock]
## var motor := GSFpsMotor.new(tunables, body)
## motor.simulate(state, command, 1.0 / 60.0)
## [/codeblock]
##
## The contract: the same [GSFpsState], [GSFpsCommand], delta and world give the same result on every machine, which is what lets a client predict and a server agree. Break it and reconciliation corrects every tick like packet loss.
## So nothing here may read the keyboard, wall clock, unseeded random, frame rate or any node's transform: time is [param delta], intent is the command, the world is [GSFpsBody].
## The model is the classic one: ground acceleration with friction, and air acceleration capped at a small absolute speed, which is what air-strafing and bunny-hopping are. See [method accelerate].


func _init(p_tunables: GSFpsTunables, p_body: GSFpsBody) -> void:
	tunables = p_tunables
	body = p_body
	_surface = GSFpsSurface.make(&"default")


## Switches mode, running the exit and enter hooks.
## The only supported way to change [member GSFpsState.mode]: assigning it skips the hooks, so a mode that allocated something in [method GSFpsMoveMode._enter] is never told to release it.
func set_mode(state: GSFpsState, id: int) -> void:
	if state.mode == id:
		return

	var leaving := mode_for(state.mode)
	if leaving != null:
		leaving._exit(state, self)

	state.mode = id

	var entering := mode_for(id)
	if entering != null:
		entering._enter(state, self)


## Advances [param state] by one tick under [param command].
## The order is load-bearing: the ground is categorised before acceleration so friction fits the surface stood on, and again after the move for the next tick. Swapped, the first airborne tick uses ground friction and a jump gains no speed.
func simulate(
	state: GSFpsState,
	command: GSFpsCommand,
	delta: float
) -> void:
	if delta <= 0.0:
		return
	body.begin_tick()
	if not _simulate_head(state, command, delta):
		_simulate_tail(state, command, delta, false)
	body.end_tick()


## [method batch_prepare]'s answers: the tick is over, the caller runs [method batch_resume], or the row is filled for GameSpice Sim's batch.
const BATCH_DONE := 0
const BATCH_DEFER := 1
const BATCH_READY := 2


## The start of [method simulate] for a tick that may run in GameSpice Sim's batch with other players' ([GSFpsMotorBatch]): everything before the first world query that depends on another player. On [constant BATCH_READY] row [param row] of [param input] (55 values) and [param meta] ([param meta_len] values, 3 or 4) is filled and [method batch_apply] ends the tick; on [constant BATCH_DEFER] [method batch_resume] does, the same way [method simulate] would have. With 4 the row may leave the clocks to GameSpice Sim ([member batch_clocks], API 31). With [param row_len] 27 the row holds only the values that are not the state's columns, for [code]GSSimMotorBatch.run_cols[/code], which takes the columns themselves, and [method batch_apply_cols] ends the tick (API 37).
func batch_prepare(
	state: GSFpsState, command: GSFpsCommand, delta: float, input: PackedFloat64Array, meta: PackedInt64Array, row: int,
	meta_len: int = 3, row_len: int = 55
) -> int:
	body.begin_tick()
	batch_clocks = 0
	batch_tun_custom = false
	if meta_len > 3 and _clocks_may_wait(state, command):
		_batch_head(state, command)
	else:
		_custom_to_batch = true
		var done := _simulate_head(state, command, delta)
		_custom_to_batch = false
		if done:
			body.end_tick()
			return BATCH_DONE
		if batch_tun_custom:
			return _batch_custom(state, command, delta, input, meta, row, meta_len, row_len)
	if profile:
		_lap(0)
	var y_before_crouch := state._f[1]
	# A row of run_states may leave the crouch to GameSpice Sim (row bit ROW_CROUCH, API 48). A stand-up under hulls waits for the player's turn.
	_crouch_pending = (batch_crouch and batch_states and row_len != 55 or GSFpsHullBody.stand_bit != 0 and state.crouch_fraction > 0.0) and not profile
	if not _crouch_pending:
		_update_crouch(state, command, delta)
	if profile:
		_lap(1)
	if profile or _crouch_pending and not (batch_crouch and batch_states and row_len != 55):
		return _batch_defer(state, command, delta)
	var tick_tun := _native_tick_tun(state)
	if tick_tun.is_empty():
		return _batch_defer(state, command, delta)
	var at := row * meta_len
	batch_body = body.native_batch(meta, at)
	if batch_body == null:
		return _batch_defer(state, command, delta)
	if meta_len > 3:
		meta[at + 3] = batch_clocks
	batch_tun = _native_full_tun(tick_tun)
	if row_len == 55:
		_fill_full_in(state, command, delta, input, row * 55)
	else:
		_fill_full_extra(state, command, delta, input, row * row_len - 12, batch_states)
		# The row's columns are then the ones the controller's tick-end compares with, so the batch may say what changed.
		var at13 := row * row_len + 1
		if _crouch_pending:
			input[at13] = int(input[at13]) | ROW_CROUCH | GSFpsHullBody.stand_bit
		# The native crouch's events compare with the columns before it; a script crouch must not have moved the player.
		if (
			batch_states and batch_events_allowed and batch_clocks != 0
			and (_crouch_pending or state._f[1] == y_before_crouch) and GSFpsMotorBatch.native_events
		):
			input[at13] = int(input[at13]) | ROW_EVENTS
	return BATCH_READY


## [method batch_prepare] for a custom mode GameSpice Sim runs whole ([member batch_tun] holds its tail); head and crouch
## have run. Without a batch body (a [GSFpsHullBody] with no [code]hull_world[/code]) the mode ticks here: natively alone,
## as [method simulate] would, else in script.
func _batch_custom(
	state: GSFpsState, command: GSFpsCommand, delta: float, input: PackedFloat64Array, meta: PackedInt64Array, row: int,
	meta_len: int, row_len: int
) -> int:
	var at := row * meta_len
	batch_body = body.native_batch(meta, at)
	if batch_body == null:
		batch_tun_custom = false
		if _native_tick_full(state, command, delta, batch_tun):
			custom_native_ticks += 1
		else:
			mode_for(state.mode)._simulate(state, command, delta, self)
		state.previous_buttons = command.buttons
		body.end_tick()
		return BATCH_DONE
	custom_native_ticks += 1
	if meta_len > 3:
		meta[at + 3] = 0
	if row_len == 55:
		_fill_full_in(state, command, delta, input, row * 55)
	else:
		_fill_full_extra(state, command, delta, input, row * row_len - 12, batch_states)
	return BATCH_READY


## Row [param row] again from the state as it is now (something moved the player after [method batch_prepare]). The
## clocks run here then ([member batch_clocks] is 0 after), on the values the row was filled with: a value the game
## wrote since stays, as it would have over clocks run at prepare.
func batch_refill(state: GSFpsState, command: GSFpsCommand, delta: float, input: PackedFloat64Array, row: int) -> void:
	if batch_clocks != 0:
		var o := row * 55
		var now := []  # perf-lint: allow alloc rare path: only when the game moved a player between prepare and run
		for f: Array in _CLOCK_FIELDS:
			now.append(state.get(f[0]))
		for i in _CLOCK_FIELDS.size():
			state.set(_CLOCK_FIELDS[i][0], type_convert(input[o + _CLOCK_FIELDS[i][1]], typeof(now[i])))
		var sent := []  # perf-lint: allow alloc rare path: only when the game moved a player between prepare and run
		for f: Array in _CLOCK_FIELDS:
			sent.append(state.get(f[0]))
		_batch_settle(state, command, delta)
		for i in _CLOCK_FIELDS.size():
			if now[i] != sent[i]:
				state.set(_CLOCK_FIELDS[i][0], now[i])
	_fill_full_in(state, command, delta, input, row * 55)


## Ends a [constant BATCH_DEFER] tick, or a [constant BATCH_READY] one the batch had no answer for, in this motor.
func batch_resume(state: GSFpsState, command: GSFpsCommand, delta: float) -> void:
	batch_crouch_now(state, command, delta)
	_batch_settle(state, command, delta)
	_simulate_tail(state, command, delta, true)
	body.end_tick()


## Drops a prepared tick whose player will not tick after all. Its start stays run, clocks included, so a row that left
## them to GameSpice Sim needs the tick's [param state], [param command] and [param delta].
func batch_cancel(state: GSFpsState = null, command: GSFpsCommand = null, delta: float = 0.0) -> void:
	if batch_clocks != 0 or _crouch_pending:
		if state == null or command == null:
			push_error("GSFpsMotor.batch_cancel: the prepared row left its clocks or crouch to gs-sim; pass its state, command and delta")
		else:
			batch_crouch_now(state, command, delta)
			_batch_settle(state, command, delta)
	batch_clocks = 0
	_crouch_pending = false
	_body_waits = false
	body.end_tick()


## The fields [method _advance_clocks] reads or writes, with their index in [method _fill_full_in]'s row.
const _CLOCK_FIELDS := [
	[&"previous_buttons", 19], [&"time_since_jump", 39], [&"time_since_grounded", 40],
	[&"time_since_jump_pressed", 41], [&"slide_time", 42], [&"slide_cooldown_left", 43],
	[&"launch_cooldown_left", 44], [&"dash_cooldown_left", 45], [&"wall_run_cooldown_left", 46],
	[&"wall_run_time", 47], [&"wall_run_spent", 48], [&"wall_jump_count", 49], [&"wall_jumps_in_air", 50],
]


## Whether this tick's start is [method _batch_head]'s: a plain walker whose effects, noclip and stamina are all no-ops.
func _clocks_may_wait(state: GSFpsState, command: GSFpsCommand) -> bool:
	if not perf_caches or profile or not _effects_clean or tunables.stamina_enabled or not state.modifiers.is_empty():
		return false
	# The state's getters inlined (mode, previous buttons): a batch row asks this every tick.
	var f := state._f
	var mode := int(f[_Cols.MODE])
	return (
		(mode == GSFpsState.Mode.GROUND or mode == GSFpsState.Mode.AIR)
		and not _modes.has(mode)
		and not (
			tunables.can_noclip and ((command.buttons & ~int(f[_Cols.PREVIOUS_BUTTONS])) & GSFpsCommand.BUTTON_NOCLIP) != 0
		)
	)


## [method _simulate_head] where [method _clocks_may_wait]: the same writes but the clocks, which GameSpice Sim's row runs
## ([member batch_clocks]). The modifiers, effects, noclip and mode calls would all return at once.
func _batch_head(state: GSFpsState, command: GSFpsCommand) -> void:
	view_turn = 0.0
	ticks_simulated += 1
	state.tick += 1
	state.yaw = command.yaw
	state.pitch = clampf(command.pitch, tunables.pitch_min, tunables.pitch_max)
	var grounded := int(state._f[_Cols.MODE]) == GSFpsState.Mode.GROUND
	state.ground_ticks = state.ground_ticks + 1 if grounded else 0
	state.sprinting = _wants_sprint(command)
	state.stamina = 1.0
	state.stamina_exhausted = false
	state.stamina_delay_left = 0.0
	_rest_valid = _rest_valid and grounded
	batch_clocks = 3 if grounded else 1


func _batch_settle(state: GSFpsState, command: GSFpsCommand, delta: float) -> void:
	if batch_clocks != 0:
		_advance_clocks(state, command, delta, batch_clocks == 3)
		batch_clocks = 0


## A crouch left pending stays so: [method batch_resume] runs it at the player's turn, against the hulls of that moment.
func _batch_defer(state: GSFpsState, command: GSFpsCommand, delta: float) -> int:
	_batch_settle(state, command, delta)
	return BATCH_DEFER


## The tick up to where a custom mode or noclip ends it (true) or the walker's tick starts (false).
func _simulate_head(
	state: GSFpsState,
	command: GSFpsCommand,
	delta: float
) -> bool:
	if profile:
		_lap_at = Time.get_ticks_usec()
	view_turn = 0.0

	ticks_simulated += 1
	state.tick += 1

	# View is authoritative from the command and never integrated locally: a replay
	# has to reproduce the exact angles the tick was simulated with.
	state.yaw = command.yaw
	state.pitch = clampf(command.pitch, tunables.pitch_min, tunables.pitch_max)

	_advance_timers(state, command, delta)

	# Before anything reads a scale: the aggregate is what friction, acceleration,
	# gravity and jumping are all multiplied by this tick.
	_expire_modifiers(state)
	_rebuild_effects(state)

	_update_noclip(state, command)

	# Noclip or a game's own mode (water, a ladder) ends a wall run: those modes own their
	# whole tick, and a run left on would keep the view rolled while swimming.
	if state.is_wall_running() and state.mode >= GSFpsState.Mode.NOCLIP:
		_end_wall_run(state)

	# A custom mode owns its whole tick — gravity, acceleration, collision — because
	# a ladder that had gravity applied behind its back would have to cancel a force
	# it never asked for. See GSFpsMoveMode.
	_rest_valid = _rest_valid and state.mode == GSFpsState.Mode.GROUND
	var custom := mode_for(state.mode)

	if custom != null:
		if custom._uses_crouch():
			_update_crouch(state, command, delta)

		# GameSpice Sim runs the mode's whole tick where the mode sends a tail (GSFpsMoveMode._native_tail): in the
		# batch when batch_prepare asks, else alone; the script below is the specification and the fallback.
		var custom_tun := _native_custom_tun(state, command, custom)
		if not custom_tun.is_empty():
			if _custom_to_batch:
				batch_tun = custom_tun
				batch_tun_custom = true
				return false
			if _native_tick_full(state, command, delta, custom_tun):
				custom_native_ticks += 1
				state.previous_buttons = command.buttons
				return true
		custom._simulate(state, command, delta, self)
		state.previous_buttons = command.buttons
		return true

	if state.mode == GSFpsState.Mode.NOCLIP:
		_simulate_noclip(state, command, delta)
		state.previous_buttons = command.buttons
		return true
	return false


## The walker's tick; [param crouched] when [method batch_prepare] has already run the crouch.
func _simulate_tail(state: GSFpsState, command: GSFpsCommand, delta: float, crouched: bool) -> void:
	if not crouched:
		if profile:
			_lap(0)
		_update_crouch(state, command, delta)
		if profile:
			_lap(1)
	var tun := _native_tick_tun(state)
	if not tun.is_empty():
		_native_tick_full(state, command, delta, _native_full_tun(tun))
	if profile:
		_lap(7)
	state.previous_buttons = command.buttons


func _advance_timers(
	state: GSFpsState,
	command: GSFpsCommand,
	delta: float
) -> void:
	var grounded := state.mode == GSFpsState.Mode.GROUND
	_advance_clocks(state, command, delta, grounded)
	# Counted in TICKS, not seconds: "jumped on the tick the player landed" is a perfect
	# bunny-hop, and a seconds counter answers that differently at 64 Hz and 128 Hz.
	state.ground_ticks = state.ground_ticks + 1 if grounded else 0
	_tick_stamina(state, command, delta)
	# Without stamina the fields are written to their constants (1, false, 0) above, which are exactly on the wire grid: packing and unpacking them is the identity.
	if tunables.stamina_enabled or not perf_caches:
		GSFpsNetSync.snap_stamina(state)


## The clocks, cooldowns, landing crouch press and wall reset of [method _advance_timers]; GameSpice Sim's
## [code]full::advance_timers[/code] is the same for a batch row. [param grounded]: the tick began on the ground.
func _advance_clocks(state: GSFpsState, command: GSFpsCommand, delta: float, grounded: bool) -> void:
	# The state's accessors inlined over its columns (the same float64 values, read and written in the same order): this
	# runs once a player a tick, and the two dozen getter and setter calls were most of its cost.
	if grounded and tunables.slide_enabled:
		_landing_counts_as_crouch_press(state, command)
	var f := state._f
	f[_Cols.TIME_SINCE_JUMP] = minf(f[_Cols.TIME_SINCE_JUMP] + delta, TIMER_CAP)

	if grounded:
		f[_Cols.TIME_SINCE_GROUNDED] = 0.0
		if tunables.wall_run_enabled or tunables.wall_jump_enabled:
			# [method _reset_walls], inlined.
			f[_Cols.WALL_RUN_TIME] = -1.0
			f[_Cols.WALL_RUN_SPENT] = 0.0
			f[_Cols.WALL_JUMP_COUNT] = 0.0
			f[_Cols.WALL_JUMPS_IN_AIR] = 0.0
	else:
		f[_Cols.TIME_SINCE_GROUNDED] = minf(f[_Cols.TIME_SINCE_GROUNDED] + delta, TIMER_CAP)

	if ((command.buttons & ~int(f[_Cols.PREVIOUS_BUTTONS])) & GSFpsCommand.BUTTON_JUMP) != 0:
		f[_Cols.TIME_SINCE_JUMP_PRESSED] = 0.0
	else:
		f[_Cols.TIME_SINCE_JUMP_PRESSED] = minf(f[_Cols.TIME_SINCE_JUMP_PRESSED] + delta, TIMER_CAP)

	f[_Cols.SLIDE_COOLDOWN_LEFT] = maxf(f[_Cols.SLIDE_COOLDOWN_LEFT] - delta, 0.0)
	f[_Cols.LAUNCH_COOLDOWN_LEFT] = maxf(f[_Cols.LAUNCH_COOLDOWN_LEFT] - delta, 0.0)
	f[_Cols.DASH_COOLDOWN_LEFT] = maxf(f[_Cols.DASH_COOLDOWN_LEFT] - delta, 0.0)
	f[_Cols.WALL_RUN_COOLDOWN_LEFT] = maxf(f[_Cols.WALL_RUN_COOLDOWN_LEFT] - delta, 0.0)
	if not state.batch_dirty: state.mark_dirty()


## Decides whether this tick sprints and moves stamina. Crouch and walk win over sprint, as in speed_for.
func _tick_stamina(state: GSFpsState, command: GSFpsCommand, delta: float) -> void:
	var t := tunables
	var wants := _wants_sprint(command)
	if not t.stamina_enabled:
		state.sprinting = wants
		state.stamina = 1.0
		state.stamina_exhausted = false
		state.stamina_delay_left = 0.0
		return

	state.sprinting = wants and not state.stamina_exhausted and state.stamina > 0.0
	if state.sprinting:
		var load := clampf(load_fraction, 0.0, 1.0)
		state.stamina -= t.stamina_drain * (1.0 + load * t.sprint_load_drain) * delta
		if state.stamina <= 0.0:
			state.stamina = 0.0
			state.stamina_exhausted = true
			state.stamina_delay_left = t.stamina_exhaust_delay
		return

	state.stamina_delay_left = maxf(state.stamina_delay_left - delta, 0.0)
	if state.stamina_delay_left <= 0.0:
		state.stamina = minf(state.stamina + t.stamina_recover * delta, 1.0)
	if state.stamina_exhausted and state.stamina >= t.stamina_resume_at and state.stamina_delay_left <= 0.0:
		state.stamina_exhausted = false


func _update_noclip(state: GSFpsState, command: GSFpsCommand) -> void:
	# Before the ability gate, because here somebody else decided: an administrator's noclip arrives as a modifier ([code]forces_noclip[/code]) in replicated state,
	# so this runs identically on the server and in a replay, and the held button is ignored while it is in force.
	if _effects.force_noclip:
		if state.mode != GSFpsState.Mode.NOCLIP:
			state.mode = GSFpsState.Mode.NOCLIP
			state.velocity = Vector3.ZERO
		return

	if not (tunables.can_noclip or _effects.grant_noclip):
		# The bit may still be set — a client can put anything in a command. Leaving
		# noclip on a state that entered it before the ability was revoked would let
		# a player keep flying, so it is cleared here rather than only ignored.
		if state.mode == GSFpsState.Mode.NOCLIP:
			state.mode = GSFpsState.Mode.AIR
		return

	var toggled := (
		(command.buttons & ~state.previous_buttons) & GSFpsCommand.BUTTON_NOCLIP
	) != 0

	if not toggled:
		return

	if state.mode == GSFpsState.Mode.NOCLIP:
		state.mode = GSFpsState.Mode.AIR
		state.velocity = Vector3.ZERO
	else:
		state.mode = GSFpsState.Mode.NOCLIP
		state.velocity = Vector3.ZERO


## Free flight. No collision, no gravity, and the only mode where pitch moves you.
func _simulate_noclip(
	state: GSFpsState,
	command: GSFpsCommand,
	delta: float
) -> void:
	var basis := _view_basis(state.yaw, state.pitch)

	var wish := (
		basis.right * command.move.x + basis.forward * command.move.y
	).limit_length(1.0) * tunables.noclip_speed

	if command.is_pressed(GSFpsCommand.BUTTON_JUMP):
		wish.y += tunables.noclip_speed
	if command.is_pressed(GSFpsCommand.BUTTON_CROUCH):
		wish.y -= tunables.noclip_speed

	# A root holds in noclip too. Without this a frozen player who is also noclipped —
	# the ordinary order an admin does the two in — flies away from the freeze.
	if _effects.deny_move:
		wish = Vector3.ZERO

	# Eased rather than snapped so noclip is usable for lining up a screenshot, and
	# framed as an exponential decay so it is frame-rate independent.
	var t := clampf(tunables.noclip_accelerate * delta, 0.0, 1.0)
	state.velocity = state.velocity.lerp(wish, t)

	state.position += state.velocity * delta
	state.crouch_fraction = 0.0


## What the game's [member surfaces] says of the floor a native tick ended on: its scales for the next tick. A floor the
## surface says cannot be stood on is left at once and the body is told never to take it as ground again.
func _settle_surface(state: GSFpsState) -> void:
	if surfaces == null:
		return
	state.surface = _surface_id_for(state.ground_id) if state.mode == GSFpsState.Mode.GROUND else &""
	_resolve_surface(state)
	if state.surface != &"" and not _surface.standable:
		body.refuse_ground(state.ground_id, true)
		state.mode = GSFpsState.Mode.AIR
		state.ground_normal = Vector3.UP
		state.ground_id = 0
		state.surface = &""
		_resolve_surface(state)
		_rest_valid = false
	_rest_surface = state.surface


## Asks the game which surface a collider is. Empty when it has no resolver.
func _surface_id_for(collider_id: int) -> StringName:
	if surfaces == null or collider_id == 0 or not surface_resolver.is_valid():
		return &""

	var resolved: Variant = surface_resolver.call(collider_id)  # perf-lint: allow dynamic_call the game's injected resolver
	return resolved if resolved is StringName else StringName(str(resolved))  # perf-lint: allow all fallback for a resolver answering a String



## The first tick on the ground after a real stretch in the air (time_since_grounded still holds it) with crouch held sees crouch as pressed again,
## so a crouch pressed in the air (off a wall run, after a jump) starts the slide its press would have on the ground.
## Done on the replicated previous buttons before anything reads them, so script, GameSpice Sim's whole tick and the batch all see the same press; [constant WALL_ENTRY_MIN_AIR] keeps a one-tick kerb bump at a crouched run from counting as a landing; a crouch that also launches or dashes is left alone.
func _landing_counts_as_crouch_press(state: GSFpsState, command: GSFpsCommand) -> void:
	var crouch := GSFpsCommand.BUTTON_CROUCH
	if (
		tunables.slide_enabled and not state.is_sliding()
		and state.time_since_grounded >= WALL_ENTRY_MIN_AIR
		and command.is_pressed(crouch)
		and ((tunables.launch_button | tunables.dash_button) & crouch) == 0
	):
		state.previous_buttons &= ~crouch


## The classic acceleration function, and the reason air-strafing exists.
## Speed is only added along [param direction], up to [param wish_speed] measured as the projection of current velocity onto it.
## Airborne, [param cap] clamps that target to about a metre per second while the constant stays large: turn the view while strafing and the projection of a fast velocity is near zero, so the full increment is added sideways and compounds.
func accelerate(
	state: GSFpsState,
	direction: Vector3,
	wish_speed: float,
	accel: float,
	delta: float,
	cap: float = -1.0
) -> void:
	# The cap applies to the target, not the increment: [code]add[/code] uses the capped speed, [code]step[/code] the uncapped one. Capping both removes air control entirely.
	# Negative means no cap; zero is a real value (no air control). Reading zero as "unlimited" did the opposite of what was asked.
	var target := wish_speed if cap < 0.0 else minf(wish_speed, cap)

	var current := state.velocity.dot(direction)
	var add := target - current

	if add <= 0.0:
		return

	var step := accel * wish_speed * delta
	state.velocity += direction * minf(step, add)


## The "never happened" value the timers start at; they stop here, because a float32 timer past it
## rounds differently on the client and the server and reads as a misprediction every few ticks.
const TIMER_CAP := 1000.0


## Re-runs the ground check. For a mode deciding whether it should hand back.
func categorise_ground(state: GSFpsState) -> void:
	if state.mode == GSFpsState.Mode.NOCLIP:
		return
	_rest_valid = false
	var tun := _native_tun_now()
	if tun.is_empty():
		return
	var p := state.position
	var v := state.velocity
	var n := state.ground_normal
	var id := state.ground_id
	var r := body.native_tick(0, PackedFloat64Array([
		p.x, p.y, p.z, v.x, v.y, v.z, n.x, n.y, n.z, state.mode, id & 0xFFFFFFFF, id >> 32, _height(state), 0.0, 0.0, 0.0, 0.0,
	]), tun)
	if r.size() < 23:
		return
	_native_tick_apply(state, r)
	_settle_surface(state)


## Eye position for a state, for the camera and for anything tracing from the view.
## Slightly below the capsule's top so a ceiling the player touches does not intersect the near plane.
func eye_position(state: GSFpsState) -> Vector3:
	var height := _height(state)
	return state.position + Vector3.UP * (height - tunables.radius * 0.5)


## The full look direction for a yaw and a pitch.
## Public because every game needs it: Godot is Y-up, right-handed and -Z forward, and a re-derivation that gets one sign wrong aims right at the horizon and inverts looking up.
static func aim_for(yaw_degrees: float, pitch_degrees: float) -> Vector3:
	return _view_basis(yaw_degrees, pitch_degrees).forward


func describe() -> Dictionary:
	var mode_names := PackedStringArray()
	for id in _modes:
		mode_names.append(String(_modes[id]._name()))

	return {
		"ticks": ticks_simulated,
		"stuck_ticks": stuck_ticks,
		"depenetrated_ticks": depenetrated_ticks,
		"settled_ground_ticks": settled_ground_ticks,
		"reused_ground_ticks": reused_ground_ticks,
		"surface": _surface.id if _surface != null else &"",
		"effects": _effects.describe() if not _effects.is_neutral() else "neutral",
		"custom_modes": Array(mode_names),
		"modifiers_registered": _modifier_order.size(),
		"tunables": tunables.describe_summary() if tunables != null else "<none>",
		"body": body.describe() if body != null else {},
	}
