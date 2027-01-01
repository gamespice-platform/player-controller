class_name GSFpsMoveMode
extends RefCounted

## A movement mode the game adds: a ladder, water, a grappling hook, a vehicle seat. Ground, air and noclip
## are built into [GSFpsMotor]. Modes obey the motor's determinism contract (no input, clock or node reads;
## per-player memory lives in [GSFpsState]). Example and rules: docs/extending.md and docs/rationale.md.

## Id assigned by [method GSFpsMotor.register_mode]. Do not set this yourself.
var mode_id: int = -1


## The name this mode reports in logs and diagnostics. Must be unique.
func _name() -> StringName:
	return &"custom"


## Called once when the player enters this mode.
## [param state] is the only place to record anything: one mode object serves every player.
func _enter(_state: GSFpsState, _motor: GSFpsMotor) -> void:
	pass


func _exit(_state: GSFpsState, _motor: GSFpsMotor) -> void:
	pass


## One tick, replacing the built-in ground/air simulation entirely.
## The mode owns the whole tick, gravity included; nothing is applied behind its back.
# hot-script: hook a game may override it: empty base method. Per-tick work here: WRITE IT IN RUST.
func _simulate(
	_state: GSFpsState,
	_command: GSFpsCommand,
	_delta: float,
	_motor: GSFpsMotor
) -> void:
	push_error("GSFpsMoveMode._simulate() was not overridden.")


## Whether the crouch fraction is updated for this mode.
##
## Off for modes where the collider should not resize — swimming, a vehicle seat.
func _uses_crouch() -> bool:
	return true


## Writes into [param out] from [param at] (resized) the tail that lets GameSpice Sim run this mode's whole tick, bit for
## bit (API 56; command and motor since 57); false (the default) runs the game's [method _simulate]. Called
## where [method _simulate] would be: state it keeps on the instance (a ladder's jump-off tick) is written here too.
func _native_tail(  # hot-script: hook asked only for a subclass that overrides it. Per-tick work here: WRITE IT IN RUST.
	_state: GSFpsState, _command: GSFpsCommand, _motor: GSFpsMotor, _out: PackedFloat64Array, _at: int
) -> bool:
	return false


func describe() -> Dictionary:
	return {"id": mode_id, "name": String(_name())}


func _to_string() -> String:
	return "GSFpsMoveMode(%s #%d)" % [_name(), mode_id]
