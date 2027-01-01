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
## The model is the classic one: ground acceleration with friction, and air acceleration capped at a small absolute speed, which is what air-strafing and bunny-hopping are.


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
# hot-script: hook the native motor does this itself; the script is for a game that overrides it. Per-tick work here: WRITE IT IN RUST.
func simulate(
	state: GSFpsState,
	command: GSFpsCommand,
	delta: float
) -> void:
	_glue.simulate(self, state, command, delta)


## [method batch_prepare]'s answers: the tick is over, GameSpice Sim resumes it, or the row is filled for GameSpice Sim's batch.
const BATCH_DONE := 0
const BATCH_DEFER := 1
const BATCH_READY := 2


## The start of [method simulate] for a tick that may run in GameSpice Sim's batch with other players' ([GSFpsMotorBatch]): everything before the first world query that depends on another player. On [constant BATCH_READY] row [param row] of [param input] ([constant GSFpsMotorBatch.COLS_EXTRA] values, those that are not the state's columns) and [param meta] ([param meta_len] values, 3 or 4) is filled and GameSpice Sim ends the tick; on [constant BATCH_DEFER] it resumes it, the same way [method simulate] would have. With 4 the row may leave the clocks to GameSpice Sim ([member batch_clocks], API 31).
# hot-script: hook the native motor does this itself; the script is for a game that overrides it. Per-tick work here: WRITE IT IN RUST.
func batch_prepare(
	state: GSFpsState, command: GSFpsCommand, delta: float, input: PackedFloat64Array, meta: PackedInt64Array, row: int,
	meta_len: int = 3
) -> int:
	return _glue.prepare(self, state, command, delta, input, meta, row, meta_len)


## What the game's [member surfaces] says of the floor a native tick ended on: its scales for the next tick. A floor the
## surface says cannot be stood on is left at once and the body is told never to take it as ground again.
# native-twin: GSSimFpsSettle.settle_surface
func _settle_surface(state: GSFpsState) -> void:
	if _glue != null:
		_glue.settle_surface(self, state)


## Re-runs the ground check. For a mode deciding whether it should hand back.
# native-twin: GSSimFpsSettle.categorise
func categorise_ground(state: GSFpsState) -> void:
	if _glue != null:
		_glue.categorise(self, state)


## Eye position for a state, for the camera and for anything tracing from the view.
## Slightly below the capsule's top so a ceiling the player touches does not intersect the near plane.
# hot-script: hook asked by gs-sim only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
func eye_position(state: GSFpsState) -> Vector3:
	return GSFpsBody._queries.eye_position(self, state)

## The full look direction for a yaw and a pitch.
## Public because every game needs it: Godot is Y-up, right-handed and -Z forward, and a re-derivation that gets one sign wrong aims right at the horizon and inverts looking up.
static func aim_for(yaw_degrees: float, pitch_degrees: float) -> Vector3:
	return GSFpsBody._queries.aim_for(yaw_degrees, pitch_degrees)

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
