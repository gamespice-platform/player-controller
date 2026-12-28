extends "gs_fps_motor_walls.gd"

## The motor's collide-and-slide: the ground probes and their per-tick cache, the slide, stepping, creases,
## depenetration and the snap to ground. Split out of [GSFpsMotor] for file size; it is the layer between
## that and gs_fps_motor_walls.gd, and nothing outside the motor names this script.


const QUADRANTS: Array[Vector2] = [
	Vector2(-1.0, -1.0), Vector2(1.0, 1.0), Vector2(-1.0, 1.0), Vector2(1.0, -1.0),
]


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


## The result of one collide-and-slide.
class MoveResult extends RefCounted:
	var position: Vector3
	var velocity: Vector3
	var travelled: float = 0.0
	var blocked: bool = false
	## Iterations were exhausted with motion remaining: a wedge the slide gave up on.
	var ran_out: bool = false
	## The move stopped early because it met a plane it had already resolved against.
	## Not a failure, but the tick's remaining motion goes unspent. Counted apart from running out of iterations because telling the two apart is the point of counting either.
	var stopped_on_duplicate: bool = false
	## Whether the move met a face too steep to stand on that leans back toward the
	## sky. Sliding along one of those turns a push into a climb.
	var met_steep_face: bool = false


## Outcomes of [method _remember_plane]. The two failures need different answers.
const PLANE_ADDED := 0
const PLANE_DUPLICATE := 1
const PLANE_FULL := 2


var _en_valid := false


## Moves the player by its velocity for one tick, colliding and sliding.
## Exposed so a [GSFpsMoveMode] gets the same skin-margin and step handling without re-implementing collide-and-slide.
## [param step] enables stair stepping; a swimming or flying mode wants it off.
func move_and_slide(
	state: GSFpsState,
	delta: float,
	step: bool = false
) -> void:
	var motion := state.velocity * delta
	if motion.length_squared() <= 0.0:
		return
	var result := _native_move(state.position, state.velocity, motion, _height(state), 1, step)
	if result == null:
		return
	state.position = result.position
	state.velocity = result.velocity
	if result.ran_out:
		stuck_ticks += 1


## A swept capsule query with the skin margin applied, in world space.
## [param from] is the player's feet, not the capsule centre, the same convention as [member GSFpsState.position].
func probe(
	state: GSFpsState,
	from: Vector3,
	motion: Vector3
) -> GSFpsBody.Hit:
	var height := _height(state)
	return _sweep(_capsule_centre(from, height), motion, height)


## Whether the player's capsule would overlap anything at [param feet].
func would_overlap(state: GSFpsState, feet: Vector3) -> bool:
	var height := _height(state)
	return body.overlaps(_capsule_centre(feet, height), height, tunables.radius)


## [method _slide] then [method _prefer_step] (mode 0, [param flag] walking) or the slide and step of [method move_and_slide]
## (mode 1, [param flag] step) in one native call, when the body runs one ([method GSFpsBody.native_slide]); null to run them here.
## The native slide is this script's to the bit (GameSpice Sim's motor parity suite), so a web client running the script agrees.
func _native_move(
	from: Vector3, velocity: Vector3, motion: Vector3, height: float, mode: int, flag: bool
) -> MoveResult:
	var tun := PackedFloat64Array([
		tunables.max_slide_iterations, 1.0 if tunables.crease_slide else 0.0, tunables.skin_width,
		tunables.max_slide_planes, tunables.step_height, tunables.radius, tunables.max_slope_radians(),
	])
	var r := body.native_slide(from, velocity, motion, height, mode, flag, tun)
	if r.size() < 13:
		return null
	var m := MoveResult.new()
	m.position = Vector3(r[0], r[1], r[2])
	m.velocity = Vector3(r[3], r[4], r[5])
	m.travelled = r[6]
	var flags := int(r[7])
	m.blocked = flags & 1 != 0
	m.ran_out = flags & 2 != 0
	m.stopped_on_duplicate = flags & 4 != 0
	m.met_steep_face = flags & 8 != 0
	crease_leg_ticks += int(r[8])
	split_leg_ticks += int(r[9])
	return m
