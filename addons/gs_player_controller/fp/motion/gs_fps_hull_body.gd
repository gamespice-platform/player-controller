class_name GSFpsHullBody
extends GSFpsBody
## Wraps a world body and adds other players' hulls ([member hulls_fn], an Array of AABB) as solid boxes, for [member GSPlayerBodyRules.solid].
## The list is gathered once per motor tick (nobody else moves during it) and a sweep tests only the boxes its bounds touch, so cost does not grow with the square of the player count.

## First collider id reported for a hull; a hit on box n has id [constant HULL_ID_BASE] + n.
const HULL_ID_BASE := 1 << 24


## Sweeps stopped by a hull rather than the world, for tests and tuning.
static var hull_stops: int = 0

## GameSpice Sim's stand-up test against a hull list and its batch row bit (API 89): a walker's head meets the hulls
## resting on its own. Null and 0 without a library that has them (GameSpice Sim 153).
static var stand: Object = ClassDB.instantiate(&"GSSimMotorBatch") if ClassDB.class_has_method(&"GSSimMotorBatch", &"hull_above") else null
static var stand_bit: int = stand.stand_hulls() if stand != null else 0

var inner: GSFpsBody = null
var hulls_fn: Callable = Callable()

## GameSpice Sim's hull world the native tick gathers from instead of [member hulls_fn] ([method set_hull_world]), or null.
var hull_world: Object = null

var _boxes: Array = []
var _gathered: bool = false
var _in_tick: bool = false
## This tick's box list has reached the native body (a slide or a tick half), so the next tick half sends mode 2.
var _sent: bool = false


func _perf_caches_changed() -> void:
	if inner != null:
		inner.perf_caches = perf_caches


func wrap(map_body: GSFpsBody, hulls: Callable) -> GSFpsBody:
	inner = map_body
	if map_body != null:
		map_body.set_static_world(_static_world)
		map_body.perf_caches = perf_caches
	hulls_fn = hulls
	if map_body != null:
		collision_mask = map_body.collision_mask
		exclude = map_body.exclude
		pass_out_mask = map_body.pass_out_mask
	return self


var _static_world := false


func set_static_world(on: bool) -> void:
	_static_world = on
	if inner != null:
		inner.set_static_world(on)


# native-twin: GSSimFpsBody.refuse_ground
func refuse_ground(id: int, on: bool) -> void:
	if inner != null:
		inner.refuse_ground(id, on)


func set_hull_world(world: Object, slot: int) -> bool:
	hull_world = world if inner != null and inner.set_hull_world(world, slot) else null
	return hull_world != null


# native-twin: GSSimBodyTicks.begin_tick
func begin_tick() -> void:
	_ticks.begin_tick(self)


# native-twin: GSSimBodyTicks.end_tick
func end_tick() -> void:
	_ticks.end_tick(self)


func sweep(from: Vector3, motion: Vector3, height: float, radius: float) -> Hit:
	return _queries.sweep(self, Hit.new(), from, motion, height, radius)


## The inner body's native tick half with this tick's hulls; sent once a tick, then reused natively.
# hot-script: hook the native motor does this itself; the script is for a game that overrides it. Per-tick work here: WRITE IT IN RUST.
func native_tick(
	phase: int, state: PackedFloat64Array, tun: PackedFloat64Array, hulls_mode: int = 0, _hulls: Array = []
) -> PackedFloat64Array:
	return _ticks.native_tick(self, phase, state, tun, hulls_mode, _hulls)

## Only with the hull world, which gathers natively: a script gather stays with [method native_tick].
# native-twin: GSSimBodyTicks.native_batch
func native_batch(meta: PackedInt64Array, at: int, hulls_mode: int = 0) -> Object:
	return _ticks.native_batch(self, meta, at, hulls_mode)


# native-twin: GSSimBodyTicks.native_batch_open
func native_batch_open(meta: PackedInt64Array, at: int) -> Object:
	return _ticks.native_batch_open(self, meta, at)


# native-twin: GSSimBodyTicks.native_batch_done
func native_batch_done(touches: int, blocks: int, stops: int) -> void:
	_ticks.native_batch_done(self, touches, blocks, stops)


func overlaps(at: Vector3, height: float, radius: float) -> bool:
	return _queries.overlaps(self, at, height, radius)


func rest_contact(at: Vector3, height: float, radius: float) -> Hit:
	return _queries.rest_contact(self, Hit.new(), at, height, radius)


func describe() -> Dictionary:
	var out := {"implementation": "GSFpsHullBody", "hulls": _boxes.size()}
	if inner != null:
		out["inner"] = inner.describe()
	return out
