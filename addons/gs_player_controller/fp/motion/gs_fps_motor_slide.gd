extends "gs_fps_motor_walls.gd"

## The motor's collide-and-slide: the ground probes and their per-tick cache, the slide, stepping, creases,
## depenetration and the snap to ground. Split out of [GSFpsMotor] for file size; it is the layer between
## that and gs_fps_motor_walls.gd, and nothing outside the motor names this script.


var _gp_valid := false


## True when nothing the body queries moves between ticks (no platforms, doors or hulls), so
## the quarter probes may be reused across ticks. Off by default: a moving world makes a
## remembered answer wrong. Call [method invalidate_probe_cache] when the level changes.
var static_world := false:
	set(value):
		if value != static_world:
			_qf_valid = false
			_gp_valid = false
			_en_valid = false
			body.set_static_world(value)
		static_world = value


## Forgets the remembered quarter probe; for a level change under a [member static_world] motor.
func invalidate_probe_cache() -> void:
	_qf_valid = false
	_gp_valid = false
	_en_valid = false


var _qf_valid := false


var _en_valid := false


## Moves the player by its velocity for one tick, colliding and sliding.
## Exposed so a [GSFpsMoveMode] gets the same skin-margin and step handling without re-implementing collide-and-slide.
## [param step] enables stair stepping; a swimming or flying mode wants it off.
# hot-script: hook the native motor does this itself; the script is for a game that overrides it. Per-tick work here: WRITE IT IN RUST.
func move_and_slide(
	state: GSFpsState,
	delta: float,
	step: bool = false
) -> void:
	GSFpsBody._queries.move_and_slide(self, state, delta, step)

## A swept capsule query with the skin margin applied, in world space.
## [param from] is the player's feet, not the capsule centre, the same convention as [member GSFpsState.position].
# hot-script: hook the native motor does this itself; the script is for a game that overrides it. Per-tick work here: WRITE IT IN RUST.
func probe(
	state: GSFpsState,
	from: Vector3,
	motion: Vector3
) -> GSFpsBody.Hit:
	return GSFpsBody._queries.probe(self, GSFpsBody.Hit.new(), state, from, motion)

## Whether the player's capsule would overlap anything at [param feet].
func would_overlap(state: GSFpsState, feet: Vector3) -> bool:
	return GSFpsBody._queries.would_overlap(self, state, feet)
