@tool
extends "gs_fps_controller_signals.gd"

## How [GSFpsController] is drawn between ticks, kept apart so the controller file stays small.

## Whether [method render_state] refills one state per controller instead of building a new one per call (API 67; static,
## on by default; operator switch). Off, every call returns a fresh copy, as through level 66.
static var render_reuse := true

# The drawing in GameSpice Sim; it keeps the state [method render_state] refills while [member render_reuse] is on.
var _native_draw: RefCounted = GSNativeHooks.make(&"GSSimFpsDraw", "no drawing between ticks")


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
	return _native_draw.state(self, alpha, render_reuse)


## [code]render_state(alpha).position[/code] without copying the state (API 32): for a reader that needs only where the
## body is drawn, such as a killcam recording every body. Same alpha rules and the same answer as [method render_state].
func render_position(alpha: float = -1.0) -> Vector3:
	return _native_draw.position(self, alpha)
