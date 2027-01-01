@tool
class_name GSFpsView
extends Node

## Everything the player sees, and nothing the simulation depends on.
## Cosmetic state is driven from the sim state and never written back: anything cosmetic in [GSFpsMotor] would become netcode contract.
## It runs in [method Node._process], not the physics tick, because interpolating the eye between ticks is its point.

const CHANNEL := "fps.view"

@export_group("Wiring")

## The node yaw rotates. Usually the player body, so the avatar turns with the view.
## The body rotates rather than the camera, so a third-person view, a visible avatar and server-side facing are right.
@export var body_ref: GSNodeRef = null

## The node that carries the eye. Moved vertically for crouching.
@export var head_ref: GSNodeRef = null

## The camera. Pitch is applied here.
@export var camera_ref: GSNodeRef = null

@export_group("Camera")

## Field of view when standing still, in degrees.
@export_range(30.0, 140.0, 0.5) var base_fov: float = 90.0

## Extra degrees of field of view at [member fov_speed_reference].
## A cheap speed cue. Zero disables it.
@export_range(0.0, 60.0, 0.5) var fov_speed_gain: float = 15.0

## Horizontal speed at which the full [member fov_speed_gain] is applied, in m/s.
@export_range(1.0, 100.0, 0.5) var fov_speed_reference: float = 18.0

## How quickly the field of view follows speed, per second.
@export_range(0.5, 40.0, 0.5) var fov_response: float = 6.0

## Horizontal speed at which the widening starts, in m/s. A game whose plain run is fast
## puts this at the run, so only going faster than running widens.
@export_range(0.0, 100.0, 0.5) var fov_speed_floor: float = 0.0

@export_group("Feel")

## How far the camera leans into a turn or a strafe, in degrees. 0 disables it.
## Keep it small: past about four degrees it reads as a tilted horizon.
@export_range(0.0, 12.0, 0.1) var strafe_roll: float = 1.6

## Lateral speed at which the full [member strafe_roll] is reached, in m/s.
@export_range(1.0, 40.0, 0.5) var strafe_roll_reference: float = 8.0

## How quickly the roll follows, per second.
@export_range(0.5, 40.0, 0.5) var strafe_roll_response: float = 7.0

## How far the view dips on landing, in metres, at [member landing_reference_speed].
## Scaled by impact, so stepping off a kerb is a twitch and a long fall a lurch.
@export_range(0.0, 0.5, 0.005) var landing_dip: float = 0.09

## Downward speed producing the full [member landing_dip], in m/s.
@export_range(1.0, 60.0, 0.5) var landing_reference_speed: float = 16.0

## Seconds the landing dip takes to recover.
@export_range(0.0, 1.0, 0.01) var landing_recovery: float = 0.28

## Downward speed under which a landing dips nothing, in m/s; the dip grows from here to
## [member landing_reference_speed]. A game that hops all the time puts this over a plain
## hop's landing speed, so only a real fall is felt.
@export_range(0.0, 60.0, 0.5) var landing_min_speed: float = 0.0

## Degrees the view nods down at the deepest of a full landing dip. 0 for none.
@export_range(0.0, 10.0, 0.1) var landing_pitch: float = 1.5

## Multiplies the whole landing kick: 0 for none, 1 the tuned feel (`cl_landing_kick`).
@export_range(0.0, 2.0, 0.05) var landing_strength: float = 1.0

## Vertical camera travel of the walk cycle, in metres. 0 disables the bob.
## Off by default: head bob is divisive and a competitive game usually wants none.
@export_range(0.0, 0.15, 0.001) var bob_amount: float = 0.0

## Extra degrees of field of view while sliding, on top of the speed widening. 0 for none.
## Read only while [method GSFpsState.is_sliding], so a game without sliding sees nothing.
@export_range(0.0, 40.0, 0.5) var slide_fov_gain: float = 8.0

## Degrees the camera rolls while sliding, eased in and out like the strafe roll. 0 for none.
@export_range(-20.0, 20.0, 0.5) var slide_roll: float = 3.0

## Degrees the camera rolls while wall running: positive away from the wall (toward the open side),
## negative tilts toward it. 0 for none. Read only while [method GSFpsState.is_wall_running].
## View only: the simulation never sees it.
@export_range(-30.0, 30.0, 0.5) var wall_run_roll: float = 6.0

## How quickly the wall-run roll eases in and out, per second. Exponential, so it starts
## and ends without a snap; about a sixth of a second to settle at the default.
@export_range(0.5, 40.0, 0.5) var wall_run_roll_response: float = 6.0

## Metres a game's camera moves away from the wall while wall running (see
## [method GSFpsViewMotion.eye_shift]); this node does not apply it itself.
@export_range(0.0, 0.5, 0.01) var wall_run_eye_shift: float = 0.0

## Degrees a drawn body rolls while wall running (feet toward the wall). A game that draws a
## body applies [method GSFpsViewMotion.body_roll]; the view itself does not move a body.
@export_range(0.0, 60.0, 0.5) var wall_run_body_roll: float = 25.0

## Degrees a drawn body turns toward the wall while wall running.
@export_range(0.0, 45.0, 0.5) var wall_run_body_yaw: float = 12.0

## How quickly the body's wall-run pose eases, per second.
@export_range(0.5, 40.0, 0.5) var wall_run_body_response: float = 10.0

## Extra degrees of field of view while wall running, on top of the speed widening. 0 for
## none.
@export_range(0.0, 40.0, 0.5) var wall_run_fov_gain: float = 0.0

## The most the strafe, slide and wall-run rolls may add up to, degrees either way. 0: no
## bound beyond their sum.
@export_range(0.0, 45.0, 0.5) var roll_limit: float = 0.0

## Horizontal sway, as a fraction of [member bob_amount].
@export_range(0.0, 2.0, 0.05) var bob_sway: float = 0.5

## Bob cycles per metre travelled.
## Distance-based, not time-based, so it stops when the player stands still.
@export_range(0.1, 5.0, 0.05) var bob_cycles_per_metre: float = 0.55

@export_group("Smoothing")

## How quickly the eye follows the simulated eye height, per second.
## Cosmetic: the collider resizes per the tunables; this is the camera catching up.
@export_range(1.0, 60.0, 0.5) var eye_response: float = 18.0

## Smooth the eye's vertical position when the simulation steps the player up stairs.
## Without it every tread moves the camera in one frame; the sim still steps instantly.
@export var smooth_step_up: bool = true

## Seconds over which a step-up is absorbed.
@export_range(0.0, 0.5, 0.005) var step_smooth_time: float = 0.1

## Extra offset added to the eye, in metres.
## Where a prediction correction goes: the view eases to the corrected position while the sim already uses it.
var external_offset: Vector3 = Vector3.ZERO

## Extra rotation added to the camera, in degrees: x pitch (up positive), y yaw, z roll. Where a weapon's view punch goes.
## Presentation only. [method apply] rewrites the camera angles every frame, so anything added to the camera itself was overwritten.
var external_angles: Vector3 = Vector3.ZERO

## A multiplier on the field of view, applied after everything else; where a weapon's aim zoom goes (0.3 is a strong scope).
## Applied after the speed widening's smoothing, not inside it: the aim eases itself and smoothing twice makes a scope arrive late.
var external_fov_scale: float = 1.0

var _body: Node3D = null
var _head: Node3D = null
var _camera: Camera3D = null

var _ready_ok: bool = false

## The arithmetic and the camera writes, in gs-sim; it reads the exports above each frame, so a game may change them any time.
var _native: RefCounted = ClassDB.instantiate(&"GSSimFpsView")


func _ready() -> void:
	if Engine.is_editor_hint():
		return

	_resolve()
	_native.bind_nodes(_body, _head, _camera)
	_ready_ok = _camera != null


func _resolve() -> void:
	if body_ref == null:
		body_ref = GSNodeRef.new()
		body_ref.mode = GSNodeRef.Mode.PARENT

	_body = body_ref.resolve_or_null(self, CHANNEL) as Node3D

	if camera_ref != null:
		_camera = camera_ref.resolve_or_null(self, CHANNEL) as Camera3D
	elif _body != null:
		# Unwired: find the one camera under the body. A first-person player has
		# exactly one, and making the conventional layout work with no configuration
		# costs nothing — an explicit ref still overrides it.
		var found := GSNodeRef.new()
		found.mode = GSNodeRef.Mode.DESCENDANT_OF_TYPE
		found.type_name = &"Camera3D"
		found.on_missing = GSNodeRef.OnMissing.NULL
		_camera = found.resolve_or_null(_body, CHANNEL) as Camera3D

	if head_ref != null:
		_head = head_ref.resolve_or_null(self, CHANNEL) as Node3D
	elif _camera != null:
		# The camera's parent, when that is a node between the camera and the body —
		# the "Head" of the conventional layout. A camera parented straight to the
		# body has no head, and the camera then carries the eye height itself.
		var parent := _camera.get_parent()
		if parent is Node3D and parent != _body:
			_head = parent as Node3D

	# The head is optional — a game may pitch the camera directly — but without a
	# camera there is nothing here to do, and saying so at boot beats a first-person
	# game that renders from the origin.
	if _camera == null:
		GSLog.warn(CHANNEL, "no camera resolved; the view will do nothing")


## Applies a simulated state to the visible nodes.
## [param state] is the interpolated render state, not the raw tick state.
# native-twin: GSSimFpsView.apply
func apply(state: GSFpsState, motor: GSFpsMotor, delta: float) -> void:
	if _ready_ok and state != null and motor != null:
		_native.apply(self, motor, state, delta)


## The wall-run roll as drawn this frame, in degrees. For a test or a HUD.
func wall_roll() -> float:
	return _native.cues().wall_roll()


## Kicks the view down. Connect to [signal GSFpsController.landed].
## A kick to the eye's velocity ([GSFpsViewMotion.note_landing]), so the eye dips and returns with no frame where it jumps.
# native-twin: GSSimFpsView.note_landing
func note_landing(impact: float) -> void:
	_native.note_landing(self, impact)


## Tells the view the simulation stepped up by [param height] metres.
## Called when a tick's vertical gain looks like a stair step; the view pays it back over [member step_smooth_time].
# native-twin: GSSimFpsView.note_step_up
# hot-script: hook asked by gs-sim only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
func note_step_up(height: float) -> void:
	if smooth_step_up and height > 0.0:
		_native.note_step_up(height)


## Drops all smoothing. Call after a teleport or respawn, or the camera eases across the whole distance.
# native-twin: GSSimFpsView.snap
func snap() -> void:
	external_offset = Vector3.ZERO
	_native.snap()


func camera() -> Camera3D:
	return _camera


func describe() -> Dictionary:
	var cues: RefCounted = _native.cues()
	var heights: Vector3 = _native.heights()
	return {
		"camera": _camera.name if _camera != null else "<none>",
		"head": _head.name if _head != null else "<none>",
		"body": _body.name if _body != null else "<none>",
		"eye_height": "%.3f" % heights.x,
		"step_offset": "%.3f" % heights.y,
		"fov": "%.1f" % (base_fov + float(cues.call(&"fov_added"))),
		"roll": "%.2f" % cues.call(&"roll", roll_limit),
		"wall_roll": "%.2f" % cues.call(&"wall_roll"),
		"landing_dip": "%.3f" % cues.call(&"eye_drop"),
		"bob": "%.3f" % heights.z,
	}
