@tool
extends "gs_fps_controller_signals.gd"

## How [GSFpsController] is drawn between ticks, kept apart so the controller file stays small.

## Whether [method render_state] refills one state per controller instead of building a new one per call (API 67; static,
## on by default; operator switch). Off, every call returns a fresh copy, as through level 66.
static var render_reuse := true

# The state [method render_state] fills and returns while [member render_reuse] is on.
var _render_buf: GSFpsState = null


## The position of the tick before this one: [code]render_state(0.0).position[/code] without the copied state, for a
## server that keeps a trail of positions every tick (API 25). [constant Drive.REMOTE], or no [member tick_rate], is [member state]'s.
func previous_position() -> Vector3:
	if drive == Drive.REMOTE or tick_rate <= 0:
		return state.position
	return _previous_state.position


## The state to render this frame, interpolated between the last two ticks. Rendering the tick state directly quantises motion to the tick rate. Purely cosmetic: the returned state is a copy and nothing writes it back. [param alpha] is how far this frame sits between the last two ticks; left at -1 it is derived from who drives:
## - [constant Drive.LOCAL] ticks from its own accumulator, so that is the fraction. - [constant Drive.EXTERNAL] is stepped once per physics frame by its host, so the engine's interpolation fraction is it, but only while the physics rate equals the tick rate: at 60 against a 128-tick server the drawn position moved 74 mm on six frames in seven and 112 mm on the seventh. Put the engine on the server's rate ([method AirdriftNetBridge._adopt_tick_rate]). With a [member render_clock] set, its [code]render_alpha()[/code] replaces the fraction and runs from -1 to 2 after a frame with no tick or two. - [constant Drive.REMOTE] is not simulated here; its position arrives already interpolated by [GSNetInterpolator], and blending toward a [member _previous_state] nothing updates would drag it backwards.
## The returned state is cosmetic and owned by this controller: with [member render_reuse] on (the default) the next call
## refills the same object, so a caller that keeps one across calls takes [code]duplicate_state()[/code] of it. Writing to it
## (a renderer setting the view angles) never reaches [member state].
func render_state(alpha: float = -1.0) -> GSFpsState:
	if drive == Drive.REMOTE or tick_rate <= 0:
		return state

	var beyond := 0.0
	if alpha < 0.0:
		if drive == Drive.LOCAL:
			alpha = clampf(_accumulator / (1.0 / float(tick_rate)), 0.0, 1.0)
		elif _clock_alpha_ok():
			# By name: the clock is GameSpice Net's, which this addon does not depend on, and
			# one older than `render_alpha` leaves the engine's fraction in charge.
			var from_clock := _clock_alpha()
			alpha = clampf(from_clock, 0.0, 1.0)
			beyond = clampf(from_clock, -1.0, 2.0) - alpha
		else:
			alpha = Engine.get_physics_interpolation_fraction()

	alpha = clampf(alpha, 0.0, 1.0)

	var blended: GSFpsState
	if render_reuse:
		# One state per controller, refilled: a new one per call per player per frame was the top
		# script cost of the small games' frames (19 a frame in deathrun, 4.9 us each with its copy).
		if _render_buf == null:
			_render_buf = GSFpsState.new()
		blended = _render_buf
		blended.copy_from(state)
	else:
		blended = state.duplicate_state()
	var prev := _previous_state.position
	var now := state.position
	var at: Vector3
	if beyond < 0.0 and _position_two_back.is_finite():
		# Earlier than the previous tick (a physics frame that ran two): between the two
		# before. Clamped to the previous tick when there is no third, as before.
		at = _position_two_back.lerp(prev, 1.0 + beyond)
	else:
		at = prev.lerp(now, alpha)
		if beyond > 0.0:
			# Later than the newest tick (a slip that ran a physics frame with no tick): on
			# along the last tick's step, as the drawing would have been had the tick run.
			at += (now - prev) * beyond
	blended.position = at
	blended.crouch_fraction = lerpf(
		_previous_state.crouch_fraction, state.crouch_fraction, alpha
	)

	# View angles are not interpolated: blending toward the previous tick adds a frame of latency to aiming.
	# They are the last tick's, a frame behind the mouse on a frame with no tick; a renderer draws `GSFpsSampler.look_now()` over them for its own player.
	return blended


## [code]render_state(alpha).position[/code] without copying the state (API 32): for a reader that needs only where the
## body is drawn, such as a killcam recording every body. Same alpha rules and the same answer as [method render_state].
func render_position(alpha: float = -1.0) -> Vector3:
	if drive == Drive.REMOTE or tick_rate <= 0:
		return state.position
	var beyond := 0.0
	if alpha < 0.0:
		if drive == Drive.LOCAL:
			alpha = _accumulator / (1.0 / float(tick_rate))
		elif _clock_alpha_ok():
			var from_clock := _clock_alpha()
			alpha = clampf(from_clock, 0.0, 1.0)
			beyond = clampf(from_clock, -1.0, 2.0) - alpha
		else:
			alpha = Engine.get_physics_interpolation_fraction()
	alpha = clampf(alpha, 0.0, 1.0)
	if beyond > 0.0:
		return _previous_state.position.lerp(state.position, alpha) + (state.position - _previous_state.position) * beyond
	if beyond < 0.0 and _position_two_back.is_finite():
		return _position_two_back.lerp(_previous_state.position, 1.0 + beyond)
	return _previous_state.position.lerp(state.position, alpha)


# The clock's `render_alpha`, looked up once per clock rather than by name every frame.
var _alpha_clock_id := 0
var _alpha_fn := Callable()


## Whether [member render_clock] is live and has `render_alpha`. Rechecked only when the clock changes.
func _clock_alpha_ok() -> bool:
	if render_clock == null or not is_instance_valid(render_clock):
		return false
	var id := render_clock.get_instance_id()
	if id != _alpha_clock_id:
		_alpha_clock_id = id
		_alpha_fn = Callable()  # perf-lint: allow dynamic_call once per clock: forgets the last clock's method
		if render_clock.has_method(&"render_alpha"):  # perf-lint: allow dynamic_call once per clock, cached below
			_alpha_fn = Callable(render_clock, &"render_alpha")  # perf-lint: allow dynamic_call once per clock; the clock is GameSpice Net's, no static type across addons
	return _alpha_fn.is_valid()


## [member render_clock]'s `render_alpha()`; call after [method _clock_alpha_ok].
func _clock_alpha() -> float:
	return float(_alpha_fn.call())  # perf-lint: allow dynamic_call clock is GameSpice Net's, no static type across addons; Callable cached per clock

