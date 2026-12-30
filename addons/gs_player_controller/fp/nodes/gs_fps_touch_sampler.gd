class_name GSFpsTouchSampler
extends GSFpsSampler

## Produces commands from touch, for phones and tablets.
## A sampler, not a control scheme: no textures or layout. A game draws its own buttons and calls [method hold] for them.
##
## [codeblock]
## var sampler := GSFpsTouchSampler.new(tunables)
## controller.sampler = sampler
##
## # A jump button the game drew itself.
## $JumpButton.button_down.connect(
##     func(): sampler.hold(GSFpsCommand.BUTTON_JUMP, true))
## $JumpButton.button_up.connect(
##     func(): sampler.hold(GSFpsCommand.BUTTON_JUMP, false))
## [/codeblock]
##
## The screen is split: a finger on the movement side plants a stick where it landed, one on the look side drags the view.
## Nothing here reaches the simulation, so a touch replay and a keyboard replay are the same replay.

## Fraction of the screen width used for movement, from the left edge.
var move_zone: float = 0.5

## Radius in pixels at which the virtual stick reads as fully deflected.
## In pixels because it follows how far a thumb travels, not the display.
var stick_radius: float = 90.0

## Deflection below this fraction reads as no input.
## Larger than a physical dead zone: a thumb resting on glass drifts.
var dead_zone: float = 0.14

## Degrees of view rotation per pixel dragged.
var look_sensitivity: float = 0.16

## Tap the look side for shorter than this, moving less than
## [member tap_slop], to fire [member tap_button].
var tap_time: float = 0.25

## Pixels a tap may travel and still count as a tap.
var tap_slop: float = 18.0

## Button a tap on the look side presses for one command. 0 disables taps.
## Defaults to nothing: which action a tap takes is the game's decision.
var tap_button: int = 0

## Asked with a screen position when a finger lands; true leaves that touch to the game's own on-screen button.
## Assign [code]GSTouchButtons.contains_point[/code] so pressing Fire does not also drag the view.
var ignore_fn: Callable = Callable()

## Buttons held by the game's own on-screen controls. See [method hold].
var _held: int = 0

## Fired by a tap, consumed by the next [method sample].
var _tapped: int = 0

## Finger index driving movement, or -1.
var _move_finger: int = -1
var _move_origin: Vector2 = Vector2.ZERO
var _move_current: Vector2 = Vector2.ZERO

## Finger index driving the view, or -1.
var _look_finger: int = -1
var _look_last: Vector2 = Vector2.ZERO
var _look_start: Vector2 = Vector2.ZERO
var _look_travel: float = 0.0
var _look_elapsed: float = 0.0

var _screen_width: float = 1152.0


func _init(p_tunables: GSFpsTunables) -> void:
	super(p_tunables)


## Tells the sampler how wide the screen is, so the split lands in the right place. Call on resize.
func set_screen_width(width: float) -> void:
	_screen_width = maxf(1.0, width)


## Holds or releases a button on the game's behalf. For on-screen controls.
func hold(button: int, pressed: bool) -> void:
	if pressed:
		_held |= button
	else:
		_held &= ~button


# native-twin: GSSimSampler.handle_touch_event
func handle_event(event: InputEvent) -> void:
	if native_sampler != null:
		native_sampler.handle_touch_event(self, event, shift_can_stick)


func sample(delta: float = 0.0) -> GSFpsCommand:
	var command := GSFpsCommand.new()
	var native := native_sampler
	if native != null:
		native.sample_touch(self, command, delta)
	return command


func describe() -> Dictionary:
	var out := super.describe()
	out["move_finger"] = _move_finger
	out["look_finger"] = _look_finger
	var native := native_sampler
	if native != null:
		var stick: Vector2 = native.stick(self)
		out["stick"] = "(%.2f, %.2f)" % [stick.x, stick.y]
	out["held"] = ", ".join(GSFpsCommand.button_names(_held))
	return out
