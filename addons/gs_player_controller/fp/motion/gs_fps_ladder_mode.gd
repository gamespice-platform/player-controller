class_name GSFpsLadderMode
extends GSFpsMoveMode

## Climbing a ladder: a player whose hull touches a ladder box and pushes into it, or falls past it, is on it.
## Ladders are data, not areas, so a client replaying prediction gets the server's answer; the game calls [method update]
## once a tick after the move to put a player on; GameSpice Sim's climb takes them off.

## The ladder boxes, world space, metres.
var volumes: Array[AABB] = []

## Climb speed, m/s.
var climb_speed: float = 3.81

## Speed a jump pushes a climber off the ladder, away from it.
var jump_off_speed: float = 5.14

## How far past the hull a ladder still counts as touched.
var reach: float = 0.05

## Fraction of the sideways part of a climber's move removed, 0 to 1 (the classic ladder_dampen).
var dampen: float = 0.0

## Applies the ladder cvar. False for an unknown name or a value that is not a number.
func set_cvar(cvar_name: String, value: String) -> bool:
	if cvar_name != "sv_ladder_dampen" or not value.strip_edges().is_valid_float():
		return false
	dampen = clampf(value.strip_edges().to_float(), 0.0, 1.0)
	return true


## One entry per ladder cvar: name, value, description, member.
func cvar_specs() -> Array[Dictionary]:
	return [{"name": "sv_ladder_dampen", "value": dampen,
		"description": "Fraction of sideways ladder movement removed", "member": "dampen"}]

## Horizontal direction the player commands this tick, set by the caller before update; update clears it.
var wish := Vector3.ZERO

## The tick a climber last jumped off, so the ladder they are still touching does not
## take them straight back. One per player: every player has their own mode.
var _jumped_off_tick: int = -1000

var _native_volumes: RefCounted = GSNativeHooks.make(&"GSSimFpsVolumes", "no ladders")


func _name() -> StringName:
	return &"ladder"


func _uses_crouch() -> bool:
	return false


## The ladder the hull at [param feet] touches, or AABB() for none.
func touching(feet: Vector3, radius: float, height: float) -> AABB:
	return _native_volumes.touching(self, feet, radius, height)


## Once a tick, after the move: a player touching a ladder who is off the ground, or
## walking into it, is put on it. Read from the state rather than the command, so it
## needs nothing a replayed tick does not have. Noclip, and somebody already on, are left.
## The rule is GameSpice Sim's `GSSimFpsVolumes.ladder`; without the library nobody climbs.
func update(motor: GSFpsMotor, state: GSFpsState) -> void:
	_native_volumes.ladder(self, motor, state, GSFpsState.Mode.NOCLIP)


## The climb itself runs in GameSpice Sim; without the library nobody climbs.
func _simulate(_state: GSFpsState, _command: GSFpsCommand, _delta: float, _motor: GSFpsMotor) -> void:
	pass


func describe() -> Dictionary:
	var out := super.describe()
	out["volumes"] = volumes.size()
	return out
