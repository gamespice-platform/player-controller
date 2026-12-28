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
## The motor's collide-and-slide runs there too ([method native_slide]).
const NATIVE_CLASS := &"GSSimFpsBody"

static var _native_known: int = -1
var _native: Object = null
var _native_space: PhysicsDirectSpaceState3D = null
var _native_exclude: Array[RID] = []


## Whether gs-sim's native body is loaded.
static func native_available() -> bool:
	if _native_known < 0:
		_native_known = 1 if ClassDB.class_exists(NATIVE_CLASS) else 0
	return _native_known == 1


## The native body to ask, synced to this one's space and exclusions; null without the library.
func _nat() -> Object:
	if _native_known != 1 and not native_available():
		return null
	if _native == null:
		_native = ClassDB.instantiate(NATIVE_CLASS)
		_hull_world_sent = false
		_static_world_sent = false
		_refused_sent = false
		_trace_world_sent = _trace_world == null
		_native.set_perf_caches(perf_caches)
		if _in_tick:
			_native.begin_tick()
	if not _static_world_sent:
		_static_world_sent = true
		if _native.has_method(&"set_static_world"):  # perf-lint: allow dynamic_call once, when the world is sent
			_native.set_static_world(_static_world)
	if not _refused_sent:
		_refused_sent = true
		for id in _refused:
			_native.refuse_ground(id, true)
	if not _trace_world_sent:
		_trace_world_sent = true
		if _trace_world != null:
			_native.set_trace_mirror(_trace_world)
		elif _native.has_method(&"clear_flat_world"):  # perf-lint: allow dynamic_call once, when the world is sent
			_native.clear_flat_world()
	if _native_space != _space:
		_native_space = _space
		_native.set_space(_space)
	if exclude != _native_exclude:
		_native.set_exclude(exclude)
		_native_exclude = exclude.duplicate()  # perf-lint: allow alloc only when the exclude list changed
	return _native


## Slides run natively in one call ([method native_slide]), for a suite's check.
static var native_slides: int = 0


func native_slide(
	from: Vector3, velocity: Vector3, motion: Vector3, height: float,
	mode: int, flag: bool, tun: PackedFloat64Array, has_hulls: bool = false, hulls: Array = []
) -> PackedFloat64Array:
	if _space == null and not revalidate():
		return PackedFloat64Array()
	var nat := _nat()
	if nat == null:
		return PackedFloat64Array()
	native_slides += 1
	var t := GSFrameCost.now()
	var before: int = nat.query_count() if t > 0 else 0
	var r: PackedFloat64Array = nat.move_slide(
		from, velocity, motion, height, mode, flag, tun, has_hulls, hulls, collision_mask, pass_out_mask
	)
	_charge_native(&"native_slide", t, before)
	return r


func native_slide_world(
	from: Vector3, velocity: Vector3, motion: Vector3, height: float,
	mode: int, flag: bool, tun: PackedFloat64Array
) -> PackedFloat64Array:
	if _hull_world == null or (_space == null and not revalidate()):
		return PackedFloat64Array()
	var nat := _nat()
	if nat == null or not _slides_world(nat):
		return PackedFloat64Array()
	var t := GSFrameCost.now()
	var before: int = nat.query_count() if t > 0 else 0
	var r: PackedFloat64Array = nat.move_slide_world(from, velocity, motion, height, mode, flag, tun, collision_mask, pass_out_mask)
	native_slides += int(not r.is_empty())
	_charge_native(&"native_slide", t, before)
	return r


## 1 when the loaded library slides with the hull world's boxes ([code]move_slide_world[/code]), 0 when not, -1 unknown.
static var _slide_known: int = -1


## Hands [param nat] the hull world for a slide; false with a library that cannot slide with it.
# hot-script: sends the hull world once per body; the slide is GSSimFpsBody.move_slide_world
func _slides_world(nat: Object) -> bool:
	if _slide_known < 0:
		_slide_known = int(ClassDB.class_has_method(NATIVE_CLASS, &"move_slide_world"))
	if _slide_known == 0:
		return false
	if not _hull_world_sent:
		nat.set_hull_world(_hull_world, _hull_slot)
		_hull_world_sent = true
	return true


## Tick halves run natively ([method native_tick]), for a suite's check.
static var native_ticks: int = 0

## 1 when the loaded library has the motor tick ([code]motor_pre[/code]; GameSpice Sim releases before it do not), 0 when not, -1 unknown.
static var _tick_known: int = -1

## 1 when the loaded library has the whole motor tick ([code]motor_tick[/code]), 0 when not, -1 unknown.
static var _full_known: int = -1


## Whether [method native_tick] can run: the native body is available and its library has the motor tick.
static func native_tick_available() -> bool:
	if _tick_known < 0:
		_tick_known = 1 if ClassDB.class_exists(NATIVE_CLASS) and ClassDB.class_has_method(NATIVE_CLASS, &"motor_pre") else 0
	return _tick_known == 1 and native_available()


## Whether [method native_tick] phase 2, the whole tick, can run.
static func native_full_available() -> bool:
	if _full_known < 0:
		_full_known = 1 if ClassDB.class_exists(NATIVE_CLASS) and ClassDB.class_has_method(NATIVE_CLASS, &"motor_tick") else 0
	return _full_known == 1 and native_tick_available()


## Whether [method set_hull_world] can work: the loaded library has GameSpice Sim's hull world.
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
func set_trace_world(world: Object) -> bool:
	if world != null and not native_trace_world_available():
		world = null
	if world != _trace_world:
		_trace_world = world
		_trace_world_sent = false
	return world != null


## The mirror [method set_trace_world] put in use, or null.
func trace_world() -> Object:
	return _trace_world


func native_tick(
	phase: int, state: PackedFloat64Array, tun: PackedFloat64Array, hulls_mode: int = 0, hulls: Array = []
) -> PackedFloat64Array:
	# The answers once known, read here: the two checks are five script calls a player a tick.
	if _full_known != 1 or _tick_known != 1 or _native_known != 1:
		if not native_tick_available() or (phase == 2 and not native_full_available()):
			return PackedFloat64Array()
	if _space == null and not revalidate():
		return PackedFloat64Array()
	var nat := _nat()
	if nat == null:
		return PackedFloat64Array()
	if hulls_mode == 3:
		if _hull_world == null:
			return PackedFloat64Array()
		if not _hull_world_sent:
			nat.set_hull_world(_hull_world, _hull_slot)
			_hull_world_sent = true
	native_ticks += 1
	if phase == 0:
		return nat.motor_pre(state, tun, hulls_mode, hulls, collision_mask, pass_out_mask)
	if phase == 2:
		return nat.motor_tick(state, tun, hulls_mode, hulls, collision_mask, pass_out_mask)
	return nat.motor_post(state, tun, hulls_mode, hulls, collision_mask, pass_out_mask)


func native_batch(meta: PackedInt64Array, at: int, hulls_mode: int = 0) -> Object:
	if _full_known != 1 or _tick_known != 1 or _native_known != 1:
		if not native_full_available():
			return null
	if _space == null and not revalidate():
		return null
	var nat := _nat()
	if nat == null:
		return null
	if hulls_mode == 3:
		if _hull_world == null:
			return null
		if not _hull_world_sent:
			nat.set_hull_world(_hull_world, _hull_slot)
			_hull_world_sent = true
	meta[at] = hulls_mode
	meta[at + 1] = collision_mask
	meta[at + 2] = pass_out_mask
	return nat


func native_batch_done(_world_touches: int, _hull_blocks: int, _hull_stops: int) -> void:
	native_ticks += 1


## Whether this body's queries have gone to the native body (a suite's check).
func uses_native() -> bool:
	return _native != null


func _perf_caches_changed() -> void:
	if _native != null:
		_native.set_perf_caches(perf_caches)

## The system queries are charged to in GSFrameCost (gs-profiler's query table) while it is enabled.
static var cost_system: StringName = &"p_controller"


## Charges a native call to GSFrameCost as [param kind], counting the engine queries it ran; a no-op while off.
func _charge_native(kind: StringName, t: int, before: int) -> void:
	if t > 0:
		GSFrameCost.add_query(cost_system, kind, t, maxi(_native.query_count() - before, 1))


## Whether physics runs on its own thread (`physics/3d/run_on_separate_thread`, GameSpice Server Deploy's `sv_physics_thread`):
## the space is then reachable only inside the physics step. Read at startup; a suite sets it to drive that path.
static var threaded_physics: bool = bool(ProjectSettings.get_setting("physics/3d/run_on_separate_thread", false))


## Binds to the physics space [param node] lives in. A scene change invalidates the handle, so [method is_bound] is checked before use.
## A body made between ticks on a threaded server (a join, a module load) binds without the handle, which would be an engine
## error there; every query entry point fetches it through [method revalidate], inside the step.
func bind(node: Node3D) -> GSResult:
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


## Re-binds to the node's current space. Returns whether a space is available.
## The handle is cached but does not survive a scene change, and a dead one answers every query "nothing there", which looks like falling through a loaded level.
func revalidate() -> bool:
	if _owner == null or not _owner.is_inside_tree():
		return false

	if threaded_physics and not Engine.is_in_physics_frame():
		return false

	var space := _owner.get_world_3d().direct_space_state  # perf-lint: allow singleton_lookup only while the space is unknown

	if space == null:
		return false

	if space != _space:
		_space = space
		GSLog.debug(CHANNEL, "re-bound to a new physics space")

	return true


var _in_tick: bool = false
