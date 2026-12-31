class_name GSFpsMotor
extends "gs_fps_motor_native.gd"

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
	_glue.simulate(self, state, command, delta)


## [method batch_prepare]'s answers: the tick is over, the caller runs [method batch_resume], or the row is filled for GameSpice Sim's batch.
const BATCH_DONE := 0
const BATCH_DEFER := 1
const BATCH_READY := 2


## The start of [method simulate] for a tick that may run in GameSpice Sim's batch with other players' ([GSFpsMotorBatch]): everything before the first world query that depends on another player. On [constant BATCH_READY] row [param row] of [param input] ([constant GSFpsMotorBatch.COLS_EXTRA] values, those that are not the state's columns) and [param meta] ([param meta_len] values, 3 or 4) is filled and [method batch_apply_cols] ends the tick; on [constant BATCH_DEFER] [method batch_resume] does, the same way [method simulate] would have. With 4 the row may leave the clocks to GameSpice Sim ([member batch_clocks], API 31).
func batch_prepare(
	state: GSFpsState, command: GSFpsCommand, delta: float, input: PackedFloat64Array, meta: PackedInt64Array, row: int,
	meta_len: int = 3
) -> int:
	return _glue.prepare(self, state, command, delta, input, meta, row, meta_len)


## Row [param row] again from the state as it is now (something moved the player after [method batch_prepare]). The
## clocks run here then ([member batch_clocks] is 0 after), on the values the row was filled with: a value the game
## wrote since stays, as it would have over clocks run at prepare.
func batch_refill(state: GSFpsState, command: GSFpsCommand, delta: float, input: PackedFloat64Array, row: int) -> void:
	if batch_clocks != 0:
		_clocks.settle_row(state, command, tunables, delta, batch_clocks == 3, input, row * 55)
		batch_clocks = 0
	_fill_full_in(state, command, delta, input, row * 55)


## Ends a [constant BATCH_DEFER] tick, or a [constant BATCH_READY] one the batch had no answer for, in this motor.
func batch_resume(state: GSFpsState, command: GSFpsCommand, delta: float) -> void:
	_glue.resume(self, state, command, delta)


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


## Whether the batch can defer the clocks for a plain walker whose effects, noclip and stamina are all no-ops.
func _clocks_may_wait(state: GSFpsState, command: GSFpsCommand) -> bool:
	return _glue.may_wait(self, state, command)


func _batch_settle(state: GSFpsState, command: GSFpsCommand, delta: float) -> void:
	_glue.clocks(self, state, command, delta)


## What the game's [member surfaces] says of the floor a native tick ended on: its scales for the next tick. A floor the
## surface says cannot be stood on is left at once and the body is told never to take it as ground again.
# native-twin: GSSimFpsSettle.settle_surface
func _settle_surface(state: GSFpsState) -> void:
	if _glue != null:
		_glue.settle_surface(self, state)


## Asks the game which surface a collider is. Empty when it has no resolver.
func _surface_id_for(collider_id: int) -> StringName:
	if surfaces == null or collider_id == 0 or not surface_resolver.is_valid():
		return &""

	var resolved: Variant = surface_resolver.call(collider_id)  # perf-lint: allow dynamic_call the game's injected resolver
	return resolved if resolved is StringName else StringName(str(resolved))  # perf-lint: allow all fallback for a resolver answering a String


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


## Re-runs the ground check. For a mode deciding whether it should hand back.
# native-twin: GSSimFpsSettle.categorise
func categorise_ground(state: GSFpsState) -> void:
	if _glue != null:
		_glue.categorise(self, state)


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
