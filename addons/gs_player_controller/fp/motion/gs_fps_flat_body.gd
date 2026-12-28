class_name GSFpsFlatBody
extends GSFpsBody

## A [GSFpsBody] made of analytic planes and boxes, with no physics server. gs-sim answers every query; without the library nothing is ever hit.
## Exists so determinism (replay reproduces the simulation) can be tested headless in milliseconds, with a failure that has one cause; also an example for a heightfield or BSP body.
## Not a collision engine: axis-aligned boxes, an infinite ground plane and half-space planes, the capsule swept as a box. See [method add_ramp].

## Ground plane height. Set to -INF for no floor.
var floor_y: float = 0.0

## Axis-aligned solid boxes, in world space.
var boxes: Array[AABB] = []

## Solid half-spaces: everything BEHIND each plane is solid.
## [Plane] normals point out of the solid, as in [member GSFpsBody.Hit.normal]. Infinite so surf tests need no convex-hull sweep; speed kept down a face is a property of the face.
var planes: Array[Plane] = []

## Synthetic collider id reported for the ground plane; the motor resolves surfaces from the reported hit, so surfaces would be untestable without one. Boxes get [code]BOX_ID_BASE + index[/code].
const FLOOR_ID := 1
const BOX_ID_BASE := 2

## Planes are numbered downward from a high base so they never collide with box ids.
const PLANE_ID_BASE := 100000


## The collider id this body reports for the box at [param index].
static func box_id(index: int) -> int:
	return BOX_ID_BASE + index


static func with_floor(y: float = 0.0) -> GSFpsFlatBody:
	# Not this class's own name. A script that names itself in an expression, loaded after
	# its base, cuts Godot 4.7.2's exit teardown short and leaks every script loaded before
	# it. See docs/gdscript-hazards.md, "A script that names itself".
	var b := new()
	b.floor_y = y
	return b


func add_box(box: AABB) -> GSFpsFlatBody:
	boxes.append(box.abs())
	_revision += 1
	return self


## Adds a step of [param height] at [param at], for testing stair climbing.
func add_step(at: Vector3, size: Vector3) -> GSFpsFlatBody:
	return add_box(AABB(at, size))


## The collider id this body reports for the plane at [param index].
static func plane_id(index: int) -> int:
	return PLANE_ID_BASE + index


func add_plane(plane: Plane) -> GSFpsFlatBody:
	planes.append(plane)
	_revision += 1
	return self


## Adds a surf ramp: a face through [param through], tilted [param angle_degrees] from horizontal, falling away toward [param fall].
## [param fall] is the horizontal direction a player on it slides. Above [member GSFpsTunables.max_slope_angle] it is a ramp, below a walkable hill.
## Height along the fall is [code]through.y - tan(angle) * distance[/code]; see [method ramp_height].
func add_ramp(
	through: Vector3,
	fall: Vector3,
	angle_degrees: float
) -> GSFpsFlatBody:
	var horizontal := Vector3(fall.x, 0.0, fall.z)

	if horizontal.length_squared() < 1e-9:
		horizontal = Vector3.FORWARD

	horizontal = horizontal.normalized()

	# Tilt the up vector TOWARD the fall direction (0 deg is a floor, 90 a wall). A surface descending along `fall` has a
	# backward gradient and a forward-leaning normal; the other sign builds a ramp that rises where it should fall.
	var radians := deg_to_rad(angle_degrees)
	var normal := (
		Vector3.UP * cos(radians) + horizontal * sin(radians)
	).normalized()

	return add_plane(Plane(normal, normal.dot(through)))


## Height of the plane at [param index] directly above [param at], so callers do not re-derive the tilt sign.
func ramp_height(index: int, at: Vector3) -> float:
	var plane := planes[index]

	if absf(plane.normal.y) < 1e-6:
		return INF

	return (
		plane.d - plane.normal.x * at.x - plane.normal.z * at.z
	) / plane.normal.y


var _in_tick: bool = false


func begin_tick() -> void:
	_in_tick = true
	if _native != null:
		_native.begin_tick()


func end_tick() -> void:
	_in_tick = false
	if _native != null:
		_native.end_tick()


# native-twin: GSSimFpsBody.sweep
func sweep(from: Vector3, motion: Vector3, height: float, radius: float) -> Hit:
	var nat := _nat()
	return _hit_of(nat.sweep(from, motion, height, radius, collision_mask, pass_out_mask)) if nat != null else Hit.miss()


# native-twin: GSSimFpsBody.rest_contact
func rest_contact(at: Vector3, height: float, radius: float) -> Hit:
	var nat := _nat()
	return _hit_of(nat.rest_contact(at, height, radius, collision_mask, pass_out_mask)) if nat != null else Hit.miss()


# native-twin: GSSimFpsBody.overlaps
func overlaps(at: Vector3, height: float, radius: float) -> bool:
	var nat := _nat()
	return nat != null and nat.overlaps(at, height, radius, collision_mask, pass_out_mask)


## The same boxes, planes and floor (shared: a sweep only reads them), with this body's masks.
func copy_for_simulation() -> GSFpsBody:
	var copy: GSFpsFlatBody = (get_script() as GDScript).new()
	copy.floor_y = floor_y
	copy.boxes = boxes
	copy.planes = planes
	return copy_filters_to(copy)


func describe() -> Dictionary:
	var out := super.describe()
	out["floor_y"] = floor_y
	out["boxes"] = boxes.size()
	out["planes"] = planes.size()
	return out


# --- GameSpice Sim's native motor (S1: the world as data) ---

const NATIVE_CLASS := &"GSSimFpsBody"

## Native ticks and batches this class ran, for a suite's check.
static var native_ticks: int = 0

static var _flat_known: int = -1

var _native: Object = null
## Bumped by [method add_box] and [method add_plane]; with the counts and [member floor_y] it says the native copy is stale.
var _revision: int = 0
var _sent_revision: int = -1
var _sent_boxes: int = -1
var _sent_planes: int = -1
var _sent_floor: float = 0.0
var _hull_world: Object = null
var _hull_slot: int = -1
var _hull_world_sent: bool = false


## Whether the loaded library can answer this body: it has the motor tick, the hull world and [code]set_flat_world[/code].
static func native_world_available() -> bool:
	if _flat_known < 0:
		_flat_known = 1 if ClassDB.class_exists(NATIVE_CLASS) and ClassDB.class_has_method(NATIVE_CLASS, &"set_flat_world") else 0
	return _flat_known == 1 and GSFpsPhysicsBody.native_hull_world_available()


## The native body holding this body's world, built and refreshed on demand; null without the library.
## A box or plane changed in place (not through [method add_box] or [method add_plane]) is not seen: call [method invalidate_native].
func _nat() -> Object:
	if not native_world_available():
		return null
	if _native == null:
		_native = ClassDB.instantiate(NATIVE_CLASS)
		_sent_revision = -1
		_hull_world_sent = false
		_native.set_perf_caches(perf_caches)
		if _in_tick:
			_native.begin_tick()
	if _sent_revision != _revision or _sent_boxes != boxes.size() or _sent_planes != planes.size() or _sent_floor != floor_y:
		_send_world()
	return _native


## Sends the world as two packed arrays, 6 floats a box and 4 a plane.
# hot-script: runs once each time a box, plane or the floor changes
func _send_world() -> void:
	var pb := PackedFloat32Array()
	pb.resize(boxes.size() * 6)
	var at := 0
	for box: AABB in boxes:
		pb[at] = box.position.x
		pb[at + 1] = box.position.y
		pb[at + 2] = box.position.z
		pb[at + 3] = box.size.x
		pb[at + 4] = box.size.y
		pb[at + 5] = box.size.z
		at += 6
	var pp := PackedFloat32Array()
	pp.resize(planes.size() * 4)
	at = 0
	for plane: Plane in planes:
		pp[at] = plane.normal.x
		pp[at + 1] = plane.normal.y
		pp[at + 2] = plane.normal.z
		pp[at + 3] = plane.d
		at += 4
	_native.set_flat_world(floor_y, pb, pp)
	_sent_revision = _revision
	_sent_boxes = boxes.size()
	_sent_planes = planes.size()
	_sent_floor = floor_y


func _perf_caches_changed() -> void:
	if _native != null:
		_native.set_perf_caches(perf_caches)


## Makes the next native call send the world again, after a box or plane was changed in place.
func invalidate_native() -> void:
	_revision += 1


func set_hull_world(world: Object, slot: int) -> bool:
	if world != null and not native_world_available():
		world = null
	if world != _hull_world or slot != _hull_slot:
		_hull_world = world
		_hull_slot = slot
		_hull_world_sent = false
	return world != null


func native_slide(
	from: Vector3, velocity: Vector3, motion: Vector3, height: float,
	mode: int, flag: bool, tun: PackedFloat64Array, has_hulls: bool = false, hulls: Array = []
) -> PackedFloat64Array:
	var nat := _nat()
	if nat == null:
		return PackedFloat64Array()
	native_ticks += 1
	return nat.move_slide(from, velocity, motion, height, mode, flag, tun, has_hulls, hulls, collision_mask, pass_out_mask)


func native_slide_world(
	from: Vector3, velocity: Vector3, motion: Vector3, height: float,
	mode: int, flag: bool, tun: PackedFloat64Array
) -> PackedFloat64Array:
	if _slide_known < 0:
		_slide_known = int(ClassDB.class_has_method(NATIVE_CLASS, &"move_slide_world"))
	var nat := _nat() if _slide_known == 1 else null
	if nat == null or not _send_hull_world(nat, 3):
		return PackedFloat64Array()
	var r: PackedFloat64Array = nat.move_slide_world(from, velocity, motion, height, mode, flag, tun, collision_mask, pass_out_mask)
	native_ticks += int(not r.is_empty())
	return r


## 1 when the loaded library slides with the hull world's boxes, 0 when not, -1 unknown.
static var _slide_known: int = -1


func native_tick(
	phase: int, state: PackedFloat64Array, tun: PackedFloat64Array, hulls_mode: int = 0, hulls: Array = []
) -> PackedFloat64Array:
	var nat := _nat()
	if nat == null or not _send_hull_world(nat, hulls_mode):
		return PackedFloat64Array()
	native_ticks += 1
	if phase == 0:
		return nat.motor_pre(state, tun, hulls_mode, hulls, collision_mask, pass_out_mask)
	if phase == 2:
		return nat.motor_tick(state, tun, hulls_mode, hulls, collision_mask, pass_out_mask)
	return nat.motor_post(state, tun, hulls_mode, hulls, collision_mask, pass_out_mask)


func native_batch(meta: PackedInt64Array, at: int, hulls_mode: int = 0) -> Object:
	var nat := _nat()
	if nat == null or not _send_hull_world(nat, hulls_mode):
		return null
	meta[at] = hulls_mode
	meta[at + 1] = collision_mask
	meta[at + 2] = pass_out_mask
	return nat


func native_batch_done(_world_touches: int, _hull_blocks: int, _hull_stops: int) -> void:
	native_ticks += 1


## Hands the native body the hull world a mode 3 call gathers from; false when mode 3 has none.
func _send_hull_world(nat: Object, hulls_mode: int) -> bool:
	if hulls_mode != 3:
		return true
	if _hull_world == null:
		return false
	if not _hull_world_sent:
		nat.set_hull_world(_hull_world, _hull_slot)
		_hull_world_sent = true
	return true
