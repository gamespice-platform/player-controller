extends GSFpsBody

## [GSFpsPhysicsBody]'s space binding, cost accounting and the native (GameSpice Sim) body that answers it.
## Split out of gs_fps_physics_body.gd for file size; nothing outside the body names this script.

const CHANNEL := "fps.body"

var _space: PhysicsDirectSpaceState3D = null

## Queries run this tick. Reset by the controller; watched by the server operator. The native body's count.
var query_count: int:
	get:
		return _native.query_count() if _native != null else 0
	set(value):
		if _native != null:
			_native.set_query_count(value)

## GameSpice Sim's native body ([code]GSSimFpsBody[/code], the [code]motor[/code] module): every sweep, rest contact, overlap and motor tick of this body.
## The motor's collide-and-slide runs there too.
const NATIVE_CLASS := &"GSSimFpsBody"

static var _native_known: int = -1
var _native: Object = null
var _native_space: PhysicsDirectSpaceState3D = null
var _native_exclude: Array[RID] = []


## Whether gs-sim's native body is loaded.
# hot-script: rules runs once at load or setup: capability check, cached. Per-tick work here: WRITE IT IN RUST.
static func native_available() -> bool:
	if _native_known < 0:
		_native_known = 1 if ClassDB.class_exists(NATIVE_CLASS) else 0
	return _native_known == 1


## Slides run natively in one call, for a suite's check.
static var native_slides: int = 0


## Tick halves run natively ([method native_tick]), for a suite's check.
static var native_ticks: int = 0

## 1 when the loaded library has the motor tick ([code]motor_pre[/code]; GameSpice Sim releases before it do not), 0 when not, -1 unknown.
static var _tick_known: int = -1

## 1 when the loaded library has the whole motor tick ([code]motor_tick[/code]), 0 when not, -1 unknown.
static var _full_known: int = -1


## Whether [method native_tick] can run: the native body is available and its library has the motor tick.
# hot-script: rules runs once at load or setup: capability check, cached. Per-tick work here: WRITE IT IN RUST.
static func native_tick_available() -> bool:
	if _tick_known < 0:
		_tick_known = 1 if ClassDB.class_exists(NATIVE_CLASS) and ClassDB.class_has_method(NATIVE_CLASS, &"motor_pre") else 0
	return _tick_known == 1 and native_available()


## Whether [method native_tick] phase 2, the whole tick, can run.
# hot-script: rules runs once at load or setup: capability check, cached. Per-tick work here: WRITE IT IN RUST.
static func native_full_available() -> bool:
	if _full_known < 0:
		_full_known = 1 if ClassDB.class_exists(NATIVE_CLASS) and ClassDB.class_has_method(NATIVE_CLASS, &"motor_tick") else 0
	return _full_known == 1 and native_tick_available()


## Whether [method set_hull_world] can work: the loaded library has GameSpice Sim's hull world.
# hot-script: rules runs once at load or setup: capability check, cached. Per-tick work here: WRITE IT IN RUST.
static func native_hull_world_available() -> bool:
	if _world_known < 0:
		_world_known = 1 if ClassDB.class_exists(&"GSSimHullWorld") and ClassDB.class_has_method(NATIVE_CLASS, &"set_hull_world") else 0
	return _world_known == 1 and native_full_available()


static var _world_known: int = -1
var _hull_world: Object = null
var _hull_slot: int = -1
## [member _hull_world] has reached the current native body.
var _hull_world_sent: bool = false


## What [method set_static_world] was told; sent to the native body when it has the method.
var _static_world := false
var _static_world_sent := false


## The colliders [method refuse_ground] named; sent to every native body this body makes.
var _refused: Dictionary[int, bool] = {}
var _refused_sent := true


# native-twin: GSSimFpsBody.refuse_ground
func refuse_ground(id: int, on: bool) -> void:
	if on:
		_refused[id] = true
	else:
		_refused.erase(id)
	if _native != null and _refused_sent:
		_native.refuse_ground(id, on)


func set_static_world(on: bool) -> void:
	if on != _static_world:
		_static_world = on
		_static_world_sent = false


func set_hull_world(world: Object, slot: int) -> bool:
	if world != null and not native_hull_world_available():
		world = null
	if world != _hull_world or slot != _hull_slot:
		_hull_world = world
		_hull_slot = slot
		_hull_world_sent = false
	return world != null


## Whether [method set_trace_world] can work: the loaded library has GameSpice Sim's collision mirror ([code]GSSimTraceMirror[/code]) and the native body takes it.
# hot-script: rules set up once. Per-tick work here: WRITE IT IN RUST.
static func native_trace_world_available() -> bool:
	if _trace_known < 0:
		_trace_known = 1 if ClassDB.class_exists(&"GSSimTraceMirror") and ClassDB.class_has_method(NATIVE_CLASS, &"set_trace_mirror") else 0
	return _trace_known == 1 and native_available()


static var _trace_known: int = -1
var _trace_world: Object = null
## [member _trace_world] (or its absence) has reached the current native body.
var _trace_world_sent: bool = true


## Answers this body's native queries from a built [code]GSSimTraceMirror[/code] (the map's collision mirror) in place of the physics space; null goes back to the space.
## Every machine that predicts this body must be given the same mirror, or prediction disagrees with the server.
## Returns whether the mirror is in use (false when the library lacks it). Resent when the native body is rebuilt.
func set_trace_world(world: Object) -> bool:  # hot-script: rules set up once. Per-tick work here: WRITE IT IN RUST.
	if world != null and not native_trace_world_available():
		world = null
	if world != _trace_world:
		_trace_world = world
		_trace_world_sent = false
	return world != null


## The mirror [method set_trace_world] put in use, or null.
func trace_world() -> Object:
	return _trace_world


# hot-script: hook the native motor does this itself; the script is for a game that overrides it. Per-tick work here: WRITE IT IN RUST.
func native_tick(
	phase: int, state: PackedFloat64Array, tun: PackedFloat64Array, hulls_mode: int = 0, hulls: Array = []
) -> PackedFloat64Array:
	return _ticks.native_tick(self, phase, state, tun, hulls_mode, hulls)

# native-twin: GSSimBodyTicks.native_batch
func native_batch(meta: PackedInt64Array, at: int, hulls_mode: int = 0) -> Object:
	return _ticks.native_batch(self, meta, at, hulls_mode)


# native-twin: GSSimBodyTicks.native_batch_done
func native_batch_done(touches: int, blocks: int, stops: int) -> void:
	_ticks.native_batch_done(self, touches, blocks, stops)


## Whether this body's queries have gone to the native body (a suite's check).
func uses_native() -> bool:
	return _native != null


func _perf_caches_changed() -> void:
	if _native != null:
		_native.set_perf_caches(perf_caches)

## The system queries are charged to in GSFrameCost (gs-profiler's query table) while it is enabled.
static var cost_system: StringName = &"p_controller"


## Whether physics runs on its own thread (`physics/3d/run_on_separate_thread`, GameSpice Server Deploy's `sv_physics_thread`):
## the space is then reachable only inside the physics step. Read at startup; a suite sets it to drive that path.
static var threaded_physics: bool = bool(ProjectSettings.get_setting("physics/3d/run_on_separate_thread", false))


## Binds to the physics space [param node] lives in. A scene change invalidates the handle, so [method is_bound] is checked before use.
## A body made between ticks on a threaded server (a join, a module load) binds without the handle, which would be an engine
## error there; GameSpice Sim fetches it at the first query inside the step.
func bind(node: Node3D) -> GSResult:  # hot-script: rules runs once at load or setup: binds the native body once. Per-tick work here: WRITE IT IN RUST.
	if node == null or not node.is_inside_tree():
		return GSResult.fail(
			GSError.CODE_STATE,
			"GSFpsPhysicsBody needs a node inside the tree."
		)

	_owner = node

	if threaded_physics and not Engine.is_in_physics_frame():
		_space = null
		return GSResult.success(null)

	_space = node.get_world_3d().direct_space_state

	if _space == null:
		return GSResult.fail(
			GSError.CODE_STATE, "No physics space is available yet."
		)

	return GSResult.success(null)


func is_bound() -> bool:
	return _space != null


## The node this body was bound to, so a stale space can be recovered.
var _owner: Node3D = null


var _in_tick: bool = false
