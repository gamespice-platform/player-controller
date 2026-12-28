extends "gs_fps_motor_base.gd"

## The motor's geometry helpers and its wall running and wall jumping, split out of
## [GSFpsMotor] to keep that file under the size gate; it is the layer between them.


## How finely a wall's heading is counted for [member GSFpsTunables.wall_jump_max_per_wall]: eighths of a turn, the replicated field's width.
## Two walls at a right angle are always two headings apart, and one wall is never two.
const WALL_HEADINGS := 8

## The wall counters' ceiling, the width of their replicated field.
const WALL_JUMP_COUNT_MAX := 3


## Below this horizontal speed, in m/s, the velocity has no direction worth probing along,
## and only the view's directions are asked.
const WALL_PROBE_MIN_SPEED := 0.5

## How far above the capsule's cylinder a wall probe's contact may sit before it is a head contact, not a wall (`[ceiling-slide-1]`).
## A sideways probe touching a ceiling's edge or seam with the top cap came back with a near-level normal, so the ceiling counted as a wall:
## the wall slide held the fall and the player hung and slid along the ceiling. Such a hit is asked again with the cap lowered below it ([method _below_cap_sweep]).
const WALL_CAP_SLACK := 0.01


## A flat normal's heading in eighths of a turn, 0..7.
static func wall_heading_of(normal: Vector3) -> int:
	var turns := atan2(normal.x, normal.z) / TAU
	return posmod(roundi(turns * WALL_HEADINGS), WALL_HEADINGS)


## Slack, in seconds, on the run's time cap. A cap that is a whole number of ticks (1 s at 66 Hz) is reached by a sum of tick lengths on the server, which lands a hair under it, and by the exactly decoded value ([constant GSFpsNetSync.timer_scale]) on a client that has just rewound, which lands on it; the run then ended a tick apart. With the slack both end on the cap's tick. Far under a tick at any rate; a cap that is not a whole number of ticks moves by nothing.
const WALL_RUN_TIME_SLACK := 1e-4


## Seconds off the ground before a run may start: a step, kerb or slope bump that flickers the
## mode to AIR for a tick while walking beside a wall must not attach. A jump sets it to 1000, the
## clock's cap: [member GSFpsTunables.wall_run_requires_sprint] tells a jumped air by it.
const WALL_ENTRY_MIN_AIR := 0.08

const WALL_PROBE_STEP := 0.25
const WALL_PROBE_STANDOFF := 0.12
const WALL_PROBE_RADIUS := 0.05
const WALL_PROBE_HEIGHT := 0.12


func _end_wall_run(state: GSFpsState) -> void:
	state.wall_run_time = -1.0
	state.wall_run_spent = true
	state.wall_run_cooldown_left = tunables.wall_run_cooldown


## Whether this tick must run in script rather than in GameSpice Sim's whole tick because of [method _may_run_after_wall_jump]: never with a library that slows such a run itself.
func _wall_jump_run_in_script(state: GSFpsState) -> bool:
	if _Statics.runs_after_wall_jump < 0:
		_Statics.runs_after_wall_jump = 1 if (
			ClassDB.class_exists(&"GSSimFpsBody") and ClassDB.class_has_method(&"GSSimFpsBody", &"runs_after_wall_jump")
		) else 0
		if _Statics.runs_after_wall_jump == 0 and ClassDB.class_exists(&"GSSimFpsBody"):
			# Said once, loudly: every air tick after a wall jump then leaves GameSpice Sim's batch for the script tail, about a third of a 32-bot server's motor time on GameSpice Sim v0.2.7.
			GSLog.warn(CHANNEL, "gs-sim has no GSSimFpsBody.runs_after_wall_jump (older than v0.2.8): ticks after a wall jump run in script; update gs-sim")
	return _Statics.runs_after_wall_jump == 0 and _may_run_after_wall_jump(state)


## Whether a run may start this tick from a wall jump earlier in this air, which an older GameSpice Sim's whole tick does not know to slow: such a tick runs in script (see [method _wall_jump_run_in_script]).
func _may_run_after_wall_jump(state: GSFpsState) -> bool:
	return (
		tunables.wall_run_enabled and (tunables.wall_run_auto or tunables.wall_run_on_jump)
		and state.mode == GSFpsState.Mode.AIR and state.wall_jumps_in_air > 0
		and not state.is_wall_running() and not state.wall_run_spent
	)


## A sweep that always leaves [member GSFpsTunables.skin_width] between the player and whatever it hit.
## [method PhysicsDirectSpaceState3D.cast_motion] reports no collision when a move ends exactly touching, so a player resting at precisely the floor height is never grounded again and sinks at a constant rate (within seconds at 60 Hz).
## Every query therefore sweeps skin_width further and gives it back; the returned fraction is rescaled to the asked motion, so call sites read as if none of this happened.
func _sweep(
	centre: Vector3,
	motion: Vector3,
	height: float,
	radius: float = -1.0
) -> GSFpsBody.Hit:
	var length := motion.length()

	if length <= 0.0:
		return GSFpsBody.Hit.miss()

	var direction := motion / length

	# Proportional to the sweep, never less than the configured skin. See
	# SWEEP_TOLERANCE: a fixed margin is correct for a short slide step and far too
	# small for a long probe.
	var margin := maxf(tunables.skin_width, length * SWEEP_TOLERANCE)

	var hit := body.sweep(
		centre, motion + direction * margin, height,
		tunables.radius if radius < 0.0 else radius
	)

	if not hit.hit:
		return hit

	var travelled := clampf(
		hit.fraction * (length + margin) - margin, 0.0, length
	)
	hit.fraction = travelled / length

	return hit


## View directions for a yaw and pitch, in degrees.
class ViewBasis extends RefCounted:
	var forward: Vector3
	var right: Vector3
	var up: Vector3


## [param state].position is the player's feet, not the capsule's centre: that is where a scene places a character's origin, so the node transform and simulated position are the same number. Everything talking to [GSFpsBody] converts here.
func _capsule_centre(feet: Vector3, height: float) -> Vector3:
	return feet + Vector3.UP * (height * 0.5)


func _height(state: GSFpsState) -> float:
	return tunables.height_at(state.crouch_fraction)


static func _view_basis(yaw_degrees: float, pitch_degrees: float) -> ViewBasis:
	var yaw := deg_to_rad(yaw_degrees)
	var pitch := deg_to_rad(pitch_degrees)

	var basis := ViewBasis.new()

	# Godot is Y-up and right-handed with -Z forward.
	basis.forward = Vector3(
		-sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch)
	)
	basis.right = Vector3(cos(yaw), 0.0, -sin(yaw))
	basis.up = basis.right.cross(basis.forward)

	return basis


## The flat forward direction for a yaw, for aiming and for a game's own traces.
static func forward_for(yaw_degrees: float) -> Vector3:
	var yaw := deg_to_rad(yaw_degrees)
	return Vector3(-sin(yaw), 0.0, -cos(yaw))


# --- Crouch geometry, for [method GSFpsMotor.batch_crouch_now] and the script tick; gs-sim's crouch.rs is its twin.
## Moves the crouch fraction toward what the player is holding, if it fits.
## Standing up is attempted, tested and abandoned for this tick if it does not fit, so a player under a low ceiling stays crouched and stands once clear.
func _update_crouch(
	state: GSFpsState,
	command: GSFpsCommand,
	delta: float
) -> void:
	state.crouch_held = (
		tunables.can_crouch
		and not _effects.deny_crouch
		and command.is_pressed(GSFpsCommand.BUTTON_CROUCH)
	)

	var target := 1.0 if state.crouch_held else 0.0

	if is_equal_approx(state.crouch_fraction, target):
		state.crouch_fraction = target
		return

	var airborne := state.mode != GSFpsState.Mode.GROUND
	var instant := tunables.crouch_transition_time <= 0.0 or (
		airborne and tunables.instant_air_crouch and state.crouch_held
	)

	var next := target
	if not instant:
		var rate := 1.0 / tunables.crouch_transition_time
		next = move_toward(state.crouch_fraction, target, rate * delta)

	if next >= state.crouch_fraction:
		# Getting smaller. Always fits.
		_set_crouch(state, next, airborne)
		return

	# Getting larger: the capsule has to have somewhere to grow into.
	var height := tunables.height_at(next)
	var probe := _capsule_centre(_position_for_crouch(state, next, airborne), height)

	if body.overlaps(probe, height, tunables.radius) or (body is GSFpsHullBody and GSFpsHullBody.stand != null and GSFpsHullBody.stand.hull_above(body._hull_list(), probe, height, tunables.radius)):
		# Blocked. Hold at the current fraction and try again next tick; the player
		# is under something and standing would put them inside it.
		return

	_set_crouch(state, next, airborne)


## Applies a new crouch fraction, moving the body to keep the right end fixed.
## On the ground the feet stay put and the head moves; airborne the head stays put and the feet come up (the crouch-jump, which clears a ledge a standing jump cannot).
func _set_crouch(state: GSFpsState, fraction: float, airborne: bool) -> void:
	state.position = _position_for_crouch(state, fraction, airborne)
	state.crouch_fraction = fraction


func _position_for_crouch(
	state: GSFpsState,
	fraction: float,
	airborne: bool
) -> Vector3:
	if not airborne:
		return state.position

	var current := tunables.height_at(state.crouch_fraction)
	var wanted := tunables.height_at(fraction)

	var moved := state.position
	moved.y += current - wanted
	return moved
