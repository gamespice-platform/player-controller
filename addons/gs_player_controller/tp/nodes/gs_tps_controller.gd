class_name GSTpsController
extends GSPlayerController

## Third-person movement, as a [GSPlayerController] the switch can hand a player to.
## Movement is [GSTpsMotor]'s and the camera [GSTpsCameraRig]'s; this binds the body, the state and the
## handover from first person without stopping dead in mid-air.

const TPS_CHANNEL := "player.tps"

## The character left the ground, or landed. For an animation driver that wants an edge.
signal grounded_changed(on_floor: bool)

@export var tunables: GSTpsTunables = null

## Whether to build and drive a camera rig. Off on a server, and for a remote player.
@export var owns_camera: bool = true

## Whether the body's rotation follows the state's facing.
## Off when the visual model is a separate node that rotates itself.
@export var rotate_body: bool = true

var state: GSTpsState = null

var rig: GSTpsCameraRig = null

var _body: CharacterBody3D = null
var _was_on_floor: bool = true


func _ready() -> void:
	if tunables == null:
		tunables = GSTpsTunables.new()

	if state == null:
		state = GSTpsState.new()

	if controller_id == &"":
		controller_id = &"tp"

	super()
	add_child(GSSimTpsControllerClock.new(), false, Node.INTERNAL_MODE_FRONT)


func _on_activated() -> void:
	_ensure_rig()

	if rig != null:
		rig.set_active(true)


func _on_deactivated() -> void:
	if rig != null:
		rig.set_active(false)


# The simulation

# native-twin: GSSimTps.apply
func _apply_intent(intent: GSPlayerIntent, delta: float) -> void:
	if GSTpsMotor.native_tps != null:
		GSTpsMotor.native_tps.apply(self, character_body(), intent, delta)


# The GSPlayerController contract

# hot-script: hook a game may override it: handover between controllers. Per-tick work here: WRITE IT IN RUST.
func _read_transform() -> Transform3D:
	var body := character_body()
	return body.global_transform if body != null else Transform3D.IDENTITY


# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func _write_transform(to: Transform3D) -> void:
	var body := character_body()

	if body == null:
		return

	body.global_transform = to
	state.facing = to.basis.get_euler().y
	state.target_facing = state.facing


# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func _read_velocity() -> Vector3:
	return state.velocity


# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func _write_velocity(v: Vector3) -> void:
	state.velocity = v

	var body := character_body()

	if body != null:
		body.velocity = v


func _read_yaw() -> float:
	return state.yaw


func _read_pitch() -> float:
	return state.pitch


func _write_angles(yaw: float, pitch: float) -> void:
	state.yaw = wrapf(yaw, -PI, PI)
	state.pitch = clampf(
		pitch, tunables.pitch_min_radians(), tunables.pitch_max_radians()
	)


func eye_transform() -> Transform3D:
	# The camera, when there is one: in third person the player's viewpoint is not
	# anywhere near their head, and a weapon or a trace that used the head would point
	# somewhere the player is not looking.
	if rig != null:
		return rig.camera_transform()

	return _read_transform()


# Reading

# hot-script: rules runs once at load or setup: cached lookup. Per-tick work here: WRITE IT IN RUST.
func character_body() -> CharacterBody3D:
	if _body != null and is_instance_valid(_body):
		return _body

	if not is_bound():
		return null

	_body = player().body() as CharacterBody3D

	if _body == null:
		GSLog.warn(TPS_CHANNEL, "no CharacterBody3D for this player", {  # perf-lint: allow alloc warning when the player has no body
			"player": player().player_key,
		})

	return _body


func is_on_floor() -> bool:
	return state.on_floor


func speed() -> float:
	return state.speed()


## The motion description an animation driver wants, without it needing to know this
## controller exists.
func motion() -> Dictionary:
	return {
		"speed": state.speed(),
		"vertical": state.velocity.y,
		"on_floor": state.on_floor,
		"crouched": state.crouched,
		"facing": state.facing,
		"alive": player().is_alive() if is_bound() else true,
	}


func describe_lines() -> PackedStringArray:
	var out := super()
	out.append("  " + state.describe())

	if rig != null:
		out.append_array(rig.describe_lines())

	return out


func _ensure_rig() -> void:
	if not owns_camera or rig != null:
		return

	if is_bound() and not player().is_local:
		# A server holding thirty players does not want thirty cameras, and neither
		# does a client watching twenty-nine other people.
		return

	rig = GSTpsCameraRig.new()
	rig.name = "CameraRig"
	rig.tunables = tunables
	add_child(rig)
