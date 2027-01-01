class_name GSTpsMotor
extends RefCounted

## The third-person simulation: a pure function of (state, intent, delta, tunables); [method step] reads no node, clock, device or random stream.
## Simpler than GameSpice Player Controller's motor: Godot's move_and_slide resolves collisions, so it is deterministic
## only given the same collision results (fine for replay, not bit-exact rewind against a server).



## One tick. Mutates [param state] and returns the velocity to move with.
# hot-script: hook the native motor does this itself; the script is for a game that overrides it. Per-tick work here: WRITE IT IN RUST.
static func step(
	state: GSTpsState,
	intent: GSPlayerIntent,
	tunables: GSTpsTunables,
	delta: float,
	on_floor: bool
) -> Vector3:
	var native := native_tps
	return native.step(state, intent, tunables, delta, on_floor) if native != null else Vector3.ZERO


## Applies a look delta to the state's camera angles, clamped by the tunables.
## Here, not on the rig, so a rewind restores the camera along with the body.
# hot-script: hook the native motor does this itself; the script is for a game that overrides it. Per-tick work here: WRITE IT IN RUST.
static func look(
	state: GSTpsState,
	delta_look: Vector2,
	tunables: GSTpsTunables,
	sensitivity: float = 1.0
) -> void:
	var native := native_tps
	if native != null:
		native.look(state, delta_look, tunables, sensitivity)


## GameSpice Sim's [code]GSSimTps[/code], which runs all of this; one for every player. [code]null[/code] without the
## library, and then nobody moves.
static var native_tps: RefCounted = GSNativeHooks.make(&"GSSimTps", "third-person characters do not move")
