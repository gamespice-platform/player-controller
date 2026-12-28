class_name GSFpsSampler
extends RefCounted

## Turns devices into a [GSFpsCommand]. The only part of the controller that reads the keyboard.
## Separate from the motor so a server, replay, bot or demo can produce commands without a device, and so [code]Input.is_action_pressed[/code] is never called during a prediction replay.
## Action names are configurable because input action names are global; [method register_default_actions] adds this addon's set for a project that has none.

## Action names, keyed by role. Assign to remap without subclassing.
## A role changed in place ([code]actions["jump"] = &"x"[/code]) applies on the next [method sample].
var actions: Dictionary = {
	"left": &"gs_fps_left",
	"right": &"gs_fps_right",
	"forward": &"gs_fps_forward",
	"back": &"gs_fps_back",
	"jump": &"gs_fps_jump",
	"crouch": &"gs_fps_crouch",
	"sprint": &"gs_fps_sprint",
	"walk": &"gs_fps_walk",
	"noclip": &"gs_fps_noclip",
	# Optional. Bound to a stick, these turn the view at a rate; unbound, they cost
	# a dictionary lookup and nothing else.
	"look_left": &"gs_fps_look_left",
	"look_right": &"gs_fps_look_right",
	"look_up": &"gs_fps_look_up",
	"look_down": &"gs_fps_look_down",
}

## Whether this platform can leave Shift held after it is up; see [method release_stuck_shift]. A test sets it elsewhere.
static var shift_can_stick: bool = OS.get_name() == "Windows"

## The process frame [method handle_event] last looked for a stuck Shift on.
var _shift_checked_frame: int = -1

## Degrees per second at full deflection for the analogue look actions.
## A rate, not a delta: treating a held stick like mouse motion would make the turn rate depend on frame rate.
var look_rate: float = 180.0

var tunables: GSFpsTunables

## Current view angles in degrees. Accumulated from mouse motion.
var yaw: float = 0.0
var pitch: float = 0.0

## Ignore devices and emit neutral commands, for a chat box or menu.
var suspended: bool = false

## Multiplies mouse look: a game sets it to the lens's field-of-view scale while zoomed, so a scope turns the view as far per mouse count as the hip does per pixel. 1 at the hip.
var look_scale: float = 1.0

## Mouse motion accumulated since the last [method sample], in pixels.
## Accumulated because events arrive at the device's rate, which would make the view depend on events per frame.
var _mouse_delta: Vector2 = Vector2.ZERO

## Buttons from the previous sample, for edge detection outside the motor.
var _previous_buttons: int = 0

## Button presses seen since the last [method sample], as [constant GSFpsCommand] bits.
## A latch because a wheel tick is a press and release in one event pair, so `is_action_pressed` is never true for it at a tick; each press reaches exactly one command.
var _latched: int = 0

## The frame [method sample] last polled `is_action_just_pressed` on, so a frame that runs
## several ticks gives a press to the first of them only.
var _polled_frame: int = -1

## Sprint toggle state: the latch, and whether the key was down at the last sample.
var _sprint_on: bool = false
var _sprint_raw: bool = false

## Roles whose presses are latched, and their command bits.
const _BUTTON_ROLES := {
	"jump": GSFpsCommand.BUTTON_JUMP,
	"crouch": GSFpsCommand.BUTTON_CROUCH,
	"sprint": GSFpsCommand.BUTTON_SPRINT,
	"walk": GSFpsCommand.BUTTON_WALK,
	"noclip": GSFpsCommand.BUTTON_NOCLIP,
}

## GameSpice Sim's [code]GSSimSampler[/code], one for every sampler. See [method simulation].
static var _native: RefCounted = null


func _init(p_tunables: GSFpsTunables) -> void:
	tunables = p_tunables


## Feeds an input event. Call from [method Node._input] with every event, not only mouse motion: a button press is latched until the next [method sample], which is how a wheel tick bound to jump reaches a command.
func handle_event(event: InputEvent) -> void:
	# Before the suspended check: the key-up is just as lost behind a menu or a chat box.
	# A fast mouse sends many events a frame; one look is enough.
	if shift_can_stick and _shift_checked_frame != Engine.get_process_frames() and _says_shift_up(event):
		_shift_checked_frame = Engine.get_process_frames()
		for role: String in actions:
			if release_stuck_shift(event, actions[role]):
				break

	if suspended:
		return

	if event is InputEventMouseMotion:
		_mouse_delta += (event as InputEventMouseMotion).relative
		return

	if not event.is_pressed() or event.is_echo():
		return
	for role in _BUTTON_ROLES:
		var action: StringName = actions.get(role, &"")
		if action != &"" and InputMap.has_action(action) and event.is_action_pressed(action):
			_latched |= int(_BUTTON_ROLES[role])


## Releases Shift when [param event] shows the key is up while [param action], bound to it, is still pressed. Returns whether it did.
## [method handle_event] does this for [member actions]; call it for each of a game's own Shift-bound actions.
## Windows drops the legacy Shift key-up, so Godot takes the release from raw input, which it reads before the queued key presses. A press or key repeat still queued when the key goes up is applied after its release, and Shift stays held until tapped again.
static func release_stuck_shift(event: InputEvent, action: StringName) -> bool:
	if not shift_can_stick or not _says_shift_up(event) or not _is_held_on_shift(action):
		return false
	_release_shift_key()
	return true


## A release of the key itself, not of the actions: another key still holding the same action keeps it.
static func _release_shift_key() -> void:
	var release := InputEventKey.new()
	release.keycode = KEY_SHIFT
	release.physical_keycode = KEY_SHIFT
	Input.parse_input_event(release)


## Whether [param event] carries the modifier state and says Shift is up. Shift's own events do not count.
static func _says_shift_up(event: InputEvent) -> bool:
	var mods := event as InputEventWithModifiers
	if mods == null or mods.shift_pressed:
		return false
	var key := event as InputEventKey
	return key == null or (key.keycode != KEY_SHIFT and key.physical_keycode != KEY_SHIFT)


static func _is_held_on_shift(action: StringName) -> bool:
	if action == &"" or not InputMap.has_action(action) or not Input.is_action_pressed(action):
		return false
	for bound: InputEvent in InputMap.action_get_events(action):
		var key := bound as InputEventKey
		if key != null and (key.keycode == KEY_SHIFT or key.physical_keycode == KEY_SHIFT):
			return true
	return false


## Builds the command for this tick and clears the accumulated mouse motion.
## Call once per simulated tick, not per frame, or the view lags the mouse by a frame-rate-dependent fraction.
func sample(delta: float = 0.0) -> GSFpsCommand:
	var command := GSFpsCommand.new()
	var native := simulation()
	if native != null:
		native.sample(self, command, delta)
	return command


## GameSpice Sim's [code]GSSimSampler[/code], which reads the devices. [code]null[/code] without the library, and then
## every command is neutral.
static func simulation() -> RefCounted:
	if _native == null:
		_native = GSNativeHooks.make(&"GSSimSampler", "the player's keys, stick and mouse are not read")
	return _native


## The sprint toggle alone, on a command built by hand. [method sample] applies it already.
func _apply_sprint_toggle(command: GSFpsCommand, move: Vector2) -> void:
	var native := simulation()
	if native != null:
		native.toggle_sprint(self, command, move)


## Folds the mouse motion that has arrived since the last [method sample] into [member yaw] and [member pitch] now, and returns them as (yaw, pitch) in degrees.
## For drawing the view once per frame: with the display faster than the tick rate some frames run no tick, so the camera froze and then doubled (96 of 864 frames each at 144 Hz).
## The commands do not change: the angles are cumulative, so the next [method sample] carries this motion exactly as before. Suspended, it folds nothing.
func look_now() -> Vector2:
	var native := simulation()
	return native.look_now(self) if native != null else Vector2(yaw, pitch)


## Points the view somewhere without a mouse event. For spawning and teleports.
func look_at_angles(p_yaw: float, p_pitch: float) -> void:
	yaw = wrapf(p_yaw, -180.0, 180.0)
	pitch = clampf(p_pitch, tunables.pitch_min, tunables.pitch_max)
	_mouse_delta = Vector2.ZERO


## Which of this addon's actions the project is missing.
## Call at startup: a missing action is silence in Godot, and the symptom is a controller that does not move.
func missing_actions() -> PackedStringArray:
	var out := PackedStringArray()
	for role in actions:
		var action: StringName = actions[role]
		if action != &"" and not InputMap.has_action(action):
			out.append(String(action))
	return out


## Registers this addon's default bindings for any action the project lacks: WASD, space, ctrl, shift, alt, V for noclip.
## Added at runtime because an addon cannot merge input maps into a host project; existing actions are never touched.
static func register_default_actions(sampler: GSFpsSampler = null) -> PackedStringArray:
	var defaults := {
		"left": KEY_A,
		"right": KEY_D,
		"forward": KEY_W,
		"back": KEY_S,
		"jump": KEY_SPACE,
		"crouch": KEY_CTRL,
		"sprint": KEY_SHIFT,
		"walk": KEY_ALT,
		"noclip": KEY_V,
	}

	var names := {
		"left": &"gs_fps_left",
		"right": &"gs_fps_right",
		"forward": &"gs_fps_forward",
		"back": &"gs_fps_back",
		"jump": &"gs_fps_jump",
		"crouch": &"gs_fps_crouch",
		"sprint": &"gs_fps_sprint",
		"walk": &"gs_fps_walk",
		"noclip": &"gs_fps_noclip",
	}

	if sampler != null:
		names = sampler.actions

	var added := PackedStringArray()

	for role in defaults:
		var action: StringName = names.get(role, &"")
		if action == &"" or InputMap.has_action(action):
			continue

		InputMap.add_action(action)

		var event := InputEventKey.new()
		event.physical_keycode = defaults[role]
		InputMap.action_add_event(action, event)

		added.append(String(action))

	if not added.is_empty():
		GSLog.debug(
			"fps.input",
			"registered default input actions",
			{"actions": ", ".join(added)}
		)

	return added


func describe() -> Dictionary:
	return {
		"yaw": "%.1f" % yaw,
		"pitch": "%.1f" % pitch,
		"suspended": suspended,
		"missing_actions": Array(missing_actions()),
	}
