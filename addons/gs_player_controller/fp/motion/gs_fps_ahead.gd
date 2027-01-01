extends RefCounted

## [GSFpsSimulator]'s ticks run in one GameSpice Sim call ([code]GSSimAhead[/code]): policy, motor, map volumes and course
## together. A game may provide its own rules through the simulator.

# No log channel: the motor's own warns.

const NATIVE_CLASS := &"GSSimAhead"
## What a subclass of [GSFpsSimulator] may define for itself: its ticks then stay in script.
const HOOKS: PackedStringArray = ["step", "command"]
## The pilot's own answer precedes the number of simulated ticks.
const RAN := 7
var _native: RefCounted


## Whether the library has the class and took both lists of rows.
# hot-script: runs once per simulator, when its course is told
func open(sim: GSFpsSimulator, places: Array[PackedFloat64Array],
		course: Array[PackedFloat64Array]) -> bool:
	if places.size() != 4 or course.size() != 3 or not ClassDB.class_exists(NATIVE_CLASS):
		return false
	if GSNativeHooks.overridden(sim, GSFpsSimulator, HOOKS, "simulator"):
		return false
	_native = ClassDB.instantiate(NATIVE_CLASS) as RefCounted
	return (
		_native != null and bool(_native.call(&"set_places", places[0], places[1], places[2], places[3]))  # perf-lint: allow dynamic_call once per simulator
		and bool(_native.call(&"set_course", course[0], course[1], course[2]))  # perf-lint: allow dynamic_call once per simulator
	)


## Up to [param steps] ticks of [param state].
# hot-script: hook the native motor does this itself; the script is for a game that overrides it. Per-tick work here: WRITE IT IN RUST.
func run(sim: GSFpsSimulator, state: GSFpsState, policy: Object, steps: int, first: int, held: int,
		reference: float, want_path: bool) -> PackedFloat64Array:
	return _native.forecast(sim, state, policy, steps, first, held, reference, want_path)


## A pilot for one ride with [param policy]'s actions.
# hot-script: hook the native motor does this itself; the script is for a game that overrides it. Per-tick work here: WRITE IT IN RUST.
func pilot(policy: Object, rules: PackedInt64Array, reference: float) -> RefCounted:
	return _native.pilot(policy, rules, reference)


## One turn, including the look-ahead and veto.
# hot-script: hook the native motor does this itself; the script is for a game that overrides it. Per-tick work here: WRITE IT IN RUST.
func turn(p: RefCounted, sim: GSFpsSimulator, state: GSFpsState, act: Callable, worth: Callable) -> PackedFloat64Array:
	return _native.pilot_turn(p, sim, state, act, worth)
