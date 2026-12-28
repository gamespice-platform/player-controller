class_name GSFpsSwimMode
extends GSFpsMoveMode

## Swimming: move where you look, jump rises, crouch dives, let go to float with the head out, jump at an edge to climb out.
## Water is data, not an area: [member volumes] is a box list the game supplies, so a replay can ask where a player WAS.
## The game calls [method update] once a tick to enter; leaving is this mode's own. Usage: docs/rationale.md.

## GameSpice Sim's switch into this mode (`GSSimModeSwitch`); null without the library.
var _switch: Variant = ClassDB.instantiate(&"GSSimModeSwitch") if ClassDB.class_exists(&"GSSimModeSwitch") else null

## The liquid boxes, world space.
var volumes: Array[AABB] = []

## Top swimming speed, m/s. Slower than running, as water is.
var swim_speed: float = 3.81

## How fast the velocity eases toward what the player asks for, per second.
var accelerate: float = 10.0

## Height above the feet that counts as "in the water": the waist. A player wading in water
## shallower than this is walking, with the ground's own movement.
var waist: float = 1.0

## Height above the feet the head floats at, relative to the surface, when nobody presses
## anything: a little out, so a player who lets go breathes rather than sinks.
var float_depth: float = 1.35

## Upward speed a jump at the surface gives, to climb out over an edge.
var exit_speed: float = 5.0

## How close to the surface the waist must be for that jump to count, metres.
var exit_reach: float = 0.5

## Downward m/s for a player who presses nothing. 0 drifts them to [member float_depth], head out;
## above 0 they sink at this speed instead (a pit of water is climbed out of by holding jump).
var idle_sink_speed: float = 0.0

## Drag on the swimmer's speed, per second (0 off, 1 the classic profile and the default): the
## velocity loses speed * friction * delta before it eases to the wish.
var friction: float = 1.0

## cvar name -> [member, description]; the values are the classic profile's own units.
const CVARS := {
	"sv_wateraccelerate": ["accelerate", "Water acceleration, per second toward the wish"],
	"sv_waterfriction": ["friction", "Water friction; 0 off, 1 classic"],
}


## Applies one water cvar by name. False for an unknown name or a value that is not a number.
func set_cvar(cvar_name: String, value: String) -> bool:
	if not CVARS.has(cvar_name) or not value.strip_edges().is_valid_float():
		return false
	set(CVARS[cvar_name][0], maxf(0.0, value.strip_edges().to_float()))
	return true


## One entry per water cvar: name, value, description, member.
func cvar_specs() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for cvar_name in CVARS:
		var entry: Array = CVARS[cvar_name]
		out.append({"name": cvar_name, "value": get(entry[0]), "description": entry[1], "member": entry[0]})
	return out


func _name() -> StringName:
	return &"swim"


func _uses_crouch() -> bool:
	return false


## The surface height of the volume containing [param point], or NAN if it is in none.
func surface_at(point: Vector3) -> float:
	for box in volumes:
		if box.has_point(point):
			return box.end.y
	return NAN


## Whether a player whose feet are at [param feet] is in the water.
func is_in(feet: Vector3) -> bool:
	return not is_nan(surface_at(feet + Vector3.UP * waist))


## The game's once-a-tick call: puts a player whose waist is in the water into this mode.
## Leaving is part of the native swim. Noclip is left alone. The rule is GameSpice Sim's `GSSimModeSwitch.swim`;
## without the library nobody swims.
func update(motor: GSFpsMotor, state: GSFpsState) -> void:
	if _switch != null:
		_switch.swim(self, motor, state, get_script() != GSFpsSwimMode)


## Whether the water under [param state] is deep enough to float in: false when the bed
## is above where a floating swimmer's feet would hang ([member float_depth] under the
## surface). Water that shallow is waded; a swimmer held there is pressed into the bed.
## For a subclass to override or a game to ask: the stock switch computes this itself.
func has_room_to_float(motor: GSFpsMotor, state: GSFpsState) -> bool:
	var surface := surface_at(state.position + Vector3.UP * waist)
	if is_nan(surface):
		return false
	var drop := state.position.y - (surface - float_depth)
	if drop <= 0.0:
		return true
	return not motor.probe(state, state.position, Vector3.DOWN * drop).hit


## The swim itself runs in GameSpice Sim, from the tail [method _native_tail] sends; without the library nobody swims.
func _simulate(_state: GSFpsState, _command: GSFpsCommand, _delta: float, _motor: GSFpsMotor) -> void:
	pass


## GameSpice Sim's swim tail (API 56): kind 1, the mode id, the tunables, the clamped pitch (the tick row does not
## hold it), then each volume's position and size. None for a subclass, whose tick may differ.
func _native_tail(
	state: GSFpsState, _command: GSFpsCommand, _motor: GSFpsMotor, out: PackedFloat64Array, at: int
) -> bool:
	if get_script() != GSFpsSwimMode:
		return false
	out.resize(at + 12 + volumes.size() * 6)
	out[at] = 1.0
	out[at + 1] = mode_id
	out[at + 2] = swim_speed
	out[at + 3] = accelerate
	out[at + 4] = waist
	out[at + 5] = float_depth
	out[at + 6] = exit_speed
	out[at + 7] = exit_reach
	out[at + 8] = idle_sink_speed
	out[at + 9] = friction
	out[at + 10] = state.pitch
	out[at + 11] = volumes.size()
	var o := at + 12
	for box in volumes:
		out[o] = box.position.x
		out[o + 1] = box.position.y
		out[o + 2] = box.position.z
		out[o + 3] = box.size.x
		out[o + 4] = box.size.y
		out[o + 5] = box.size.z
		o += 6
	return true


func describe() -> Dictionary:
	var out := super.describe()
	out["volumes"] = volumes.size()
	out["swim_speed"] = swim_speed
	out["idle_sink_speed"] = idle_sink_speed
	return out
