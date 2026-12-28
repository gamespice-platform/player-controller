class_name GSTpsSampler
extends Node

## Devices to [GSPlayerIntent]. The only node in this addon that reads input, kept apart from the
## controller so a replay cannot pick up what the player is holding now.
## Action names are exported because GameSpice UI owns rebinding.

const CHANNEL := "player.tps"

@export_group("Actions")

@export var move_forward: StringName = &"move_forward"
@export var move_back: StringName = &"move_back"
@export var move_left: StringName = &"move_left"
@export var move_right: StringName = &"move_right"
@export var jump: StringName = &"jump"
@export var crouch: StringName = &"crouch"
@export var sprint: StringName = &"sprint"
@export var aim: StringName = &"aim"
@export var attack: StringName = &"attack"
@export var use_action: StringName = &"use"
@export var swap_shoulder: StringName = &"swap_shoulder"

@export_group("Look")

## Radians per pixel of mouse movement.
@export_range(0.0001, 0.05, 0.0001) var mouse_sensitivity: float = 0.0022

## Radians per second at full stick.
@export_range(0.1, 20.0, 0.1) var stick_sensitivity: float = 3.0

@export var look_left: StringName = &"look_left"
@export var look_right: StringName = &"look_right"
@export var look_up: StringName = &"look_up"
@export var look_down: StringName = &"look_down"

@export var invert_pitch: bool = false

## Whether to read the mouse at all. Off for a controller-only build.
@export var use_mouse: bool = true

var _mouse: Vector2 = Vector2.ZERO
var _last_buttons: int = 0
var _missing: Dictionary = {}


func _ready() -> void:
	set_process_unhandled_input(use_mouse)


func _unhandled_input(event: InputEvent) -> void:
	var motion := event as InputEventMouseMotion

	if motion == null:
		return

	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		# Not captured means a menu is open or the window is not focused, and a camera
		# that kept turning because the pointer crossed it is the classic "my view spun
		# when I alt-tabbed" bug.
		return

	_mouse += motion.relative


## One tick of intent. Call once per simulated tick, on the machine with the player.
func sample(tick: int, delta: float) -> GSPlayerIntent:
	var intent := GSPlayerIntent.new()
	intent.tick = tick

	var native := GSFpsSampler.native_sampler
	if native != null:
		native.sample_tps(self, intent, delta)
	return intent


## Asking for a missing action is an engine error every tick, so it reads as released and is logged once.
func _note_missing(action: StringName) -> void:
	if _missing.has(action):
		return

	_missing[action] = true
	GSLog.debug(CHANNEL, "no such input action", {"action": String(action)})  # perf-lint: allow alloc once per missing action


## Which actions this project has not defined. For a settings screen or a bug report.
func missing_actions() -> PackedStringArray:
	var out := PackedStringArray()

	for key: Variant in _missing.keys():
		out.append(String(key))

	out.sort()
	return out


## Clears the accumulated mouse movement. Call when a menu opens, or it arrives in one lump on close.
func discard_pending() -> void:
	_mouse = Vector2.ZERO


func describe_lines() -> PackedStringArray:
	return PackedStringArray([
		"tps sampler: mouse %s, pending (%.1f, %.1f)" % [
			"on" if use_mouse else "off", _mouse.x, _mouse.y
		]
	])
