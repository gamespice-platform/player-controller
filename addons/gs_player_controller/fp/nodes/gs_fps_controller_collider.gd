@tool
extends "gs_fps_controller_render.gd"

## How [GSFpsController] sizes and places its collider to the crouch, kept apart so the controller file stays small.


func _apply_collider(from: GSFpsState) -> void:
	_native_tick.collider(self, from)


## [method _apply_collider]'s last writes and what the shape and node held after them (NAN: none yet).
var _sent_height := NAN
var _held_height := NAN
var _sent_radius := NAN
var _held_radius := NAN
var _sent_centre := NAN
var _held_centre := NAN
## The inputs of [method _apply_collider]'s last full pass (NAN: none yet); see [method _forget_collider_key].
var _key_crouch := NAN
var _key_stand := NAN
var _key_crouched := NAN
var _key_radius := NAN
var _key_capsule: CapsuleShape3D = null


## Makes the next [method _apply_collider] check the shape and node again, for code that moved or resized them itself.
func _forget_collider_key() -> void:
	_key_crouch = NAN
