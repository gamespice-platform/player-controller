class_name GSFpsViewMotion
extends RefCounted

## The camera's motion cues as numbers: landing dip, strafe and slide roll, wall-run lean, speed FOV. No nodes.
## Split from [GSFpsView] so a game that writes its own camera uses this arithmetic, not a drifting copy.
## View only, never read by the simulation, so it may differ per player. Cues ease in and out, frame-rate independent.


## Degrees the camera leans into a strafe at [member strafe_roll_reference]. 0 disables it.
## Small: past about four degrees it reads as a tilted horizon.
var strafe_roll: float = 1.6

## Lateral speed, against the view's own right, at which the full [member strafe_roll] is
## reached, in m/s.
var strafe_roll_reference: float = 8.0

## How quickly the strafe roll follows, per second. Two stages at twice this rate each, so the
## roll reaches about two thirds of the way in the time one stage at this rate would.
var strafe_roll_response: float = 7.0

## Degrees the camera rolls while sliding, on top of the strafe roll, eased like it. 0 for none.
var slide_roll: float = 3.0

## Degrees the camera leans while wall running: positive away from the wall, negative toward
## it, 0 for none. Scaled by how square the view is to the wall; facing away blends to none
## rather than flipping.
var wall_run_roll: float = 6.0

## How quickly the wall-run lean eases in and out, per second. One exponential stage: about
## a sixth of a second to settle at 6.
var wall_run_roll_response: float = 6.0

## Metres the eye moves away from a wall being run along, eased like the roll, so the wall
## does not fill the view. Read through [method eye_shift]; the game applies it to its camera.
var wall_run_eye_shift: float = 0.0

## Degrees a drawn body (third person, or anyone else's) rolls while wall running, feet toward
## the wall and head away, so it reads as running on the wall. Scaled like [member wall_run_roll].
## 0 for none. The body is the game's to rotate: it applies [method body_roll] and [method body_yaw].
var wall_run_body_roll: float = 25.0

## Degrees a drawn body turns toward the wall while wall running, so the shoulder leads into it.
## 0 for none.
var wall_run_body_yaw: float = 12.0

## How quickly the body's wall-run pose eases in and out, per second.
var wall_run_body_response: float = 10.0

## The most the strafe, slide and wall-run rolls may add up to, degrees either way. 0: no
## bound beyond the sum of the three.
var roll_limit: float = 0.0


## How far the eye dips on a landing at [member landing_reference_speed], in metres, at the deepest.
## 0 disables it. Scaled by impact.
var landing_dip: float = 0.09

## Downward speed giving the full [member landing_dip], m/s.
var landing_reference_speed: float = 16.0

## Downward speed under which a landing dips nothing, m/s; the dip grows from here to the
## reference. A game that hops all the time puts this over a plain hop's landing speed, so
## only a real fall is felt.
var landing_min_speed: float = 0.0

## Seconds from the landing until the dip has mostly recovered (about nine tenths). The
## deepest point is a fifth of this after the landing.
var landing_recovery: float = 0.28

## Degrees the view nods down at the deepest of a full dip, following the dip's own curve.
var landing_pitch: float = 1.5

## Multiplies the whole landing kick (dip and nod): 0 is none, 1 the tuned feel. A client setting (`cl_landing_kick`).
var landing_strength: float = 1.0


## Extra degrees of field of view at [member fov_speed_reference]. 0 disables the speed part.
var fov_speed_gain: float = 15.0

## Horizontal speed at which the widening starts, m/s. A game whose plain run is fast puts
## this at the run, so only going faster than running widens.
var fov_speed_floor: float = 0.0

## Horizontal speed at which the full [member fov_speed_gain] is reached, m/s.
var fov_speed_reference: float = 18.0

## How quickly the widening follows, per second (two stages, like the strafe roll).
var fov_response: float = 6.0

## Extra degrees while sliding, on top of the speed widening. 0 for none.
var slide_fov_gain: float = 8.0

## Extra degrees while wall running, on top of the speed widening. 0 for none.
var wall_run_fov_gain: float = 0.0

## The eased half, `GSSimFpsViewMotion`: it reads the fields above whenever it moves on. A game's native
## code may hold this and skip the calls below.
var native: RefCounted = ClassDB.instantiate(&"GSSimFpsViewMotion")


## Sets this motion's amounts to [param picks] times the player's four scales, each 0 (off) to 2,
## 1 the pick: [param landing] (dip and nod), [param strafe] (strafe and slide lean), [param wall]
## (wall-run lean and eye shift; the shift stops at 1) and [param widen] (the three widenings).
## Each goes to 0 on its own, since motion sickness is why they exist. [member roll_limit]
## follows the larger of strafe and wall. Speeds, references and responses stay as set. A game
## without a cue passes 0 for it (its pick is 0 too).
func apply_scales(picks: GSFpsViewMotion, landing: float, strafe: float, wall: float, widen: float) -> void:
	landing = maxf(landing, 0.0)
	strafe = maxf(strafe, 0.0)
	wall = maxf(wall, 0.0)
	widen = maxf(widen, 0.0)
	landing_dip = picks.landing_dip * landing
	landing_pitch = picks.landing_pitch * landing
	strafe_roll = picks.strafe_roll * strafe
	slide_roll = picks.slide_roll * strafe
	wall_run_roll = picks.wall_run_roll * wall
	wall_run_eye_shift = picks.wall_run_eye_shift * minf(wall, 1.0)
	roll_limit = picks.roll_limit * maxf(strafe, wall)
	fov_speed_gain = picks.fov_speed_gain * widen
	slide_fov_gain = picks.slide_fov_gain * widen
	wall_run_fov_gain = picks.wall_run_fov_gain * widen


## Moves every cue on by [param delta] seconds toward what [param state] asks for. Once a
## rendered frame, with the state as drawn (interpolated), never once a tick.
# native-twin: GSSimFpsViewMotion.advance
func advance(state: GSFpsState, delta: float) -> void:
	native.advance(self, state, delta)


## A landing at [param impact] m/s downward. Connect to [signal GSFpsController.landed].
## Kicks the eye's velocity so the dip peaks at [member landing_dip] times the impact's weight.
# native-twin: GSSimFpsViewMotion.note_landing
func note_landing(impact: float) -> void:
	native.note_landing(self, impact)


## Drops everything. After a teleport or a respawn.
# native-twin: GSSimFpsViewMotion.snap
func snap() -> void:
	native.snap()


## The camera's roll this frame, degrees (positive leans left): strafe, slide and wall run,
## bounded by [member roll_limit].
# native-twin: GSSimFpsViewMotion.roll
func roll() -> float:
	return native.roll(roll_limit)


## The roll to give a drawn body, degrees about its forward axis (positive tips the head left,
## so a wall on the right gives a positive roll). Zero off a wall.
# native-twin: GSSimFpsViewMotion.body_roll
func body_roll() -> float:
	return native.body_roll()


## The extra turn to give a drawn body, degrees about up (positive turns left), toward the wall.
# native-twin: GSSimFpsViewMotion.body_yaw
func body_yaw() -> float:
	return native.body_yaw()


## The strafe and slide part of [method roll], degrees.
# native-twin: GSSimFpsViewMotion.strafe_roll
func strafe_roll_now() -> float:
	return native.strafe_roll()


## World-space offset for the eye this frame, metres, away from the wall being run along.
# native-twin: GSSimFpsViewMotion.eye_shift
func eye_shift() -> Vector3:
	return native.eye_shift()


## The wall-run lean as drawn this frame, degrees.
# native-twin: GSSimFpsViewMotion.wall_roll
func wall_roll() -> float:
	return native.wall_roll()


## Metres to add to the eye's height this frame: 0 or below, the landing dip.
# native-twin: GSSimFpsViewMotion.eye_drop
func eye_drop() -> float:
	return native.eye_drop()


## Degrees to add to the view's pitch this frame (up positive): the landing nod.
# native-twin: GSSimFpsViewMotion.pitch
func pitch() -> float:
	return native.pitch()


## Degrees to add to the camera's field of view this frame: the speed, slide and wall-run
## widening.
# native-twin: GSSimFpsViewMotion.fov_added
func fov_added() -> float:
	return native.fov_added()


func describe() -> Dictionary:
	return {
		"roll": "%.2f" % roll(),
		"strafe_roll": "%.2f" % strafe_roll_now(),
		"wall_roll": "%.2f" % wall_roll(),
		"landing_dip": "%.3f" % eye_drop(),
		"fov_added": "%.2f" % fov_added(),
	}
