class_name GSFpsPhysicsBody
extends "gs_fps_physics_body_native.gd"

## [GSFpsBody] backed by Godot's 3D physics server. The implementation a game uses.
## Every query is answered by gs-sim's [code]GSSimFpsBody[/code]; without the library nothing is ever hit.
## Queries use a capsule shape the motor sizes per call instead of the player's own [CollisionShape3D], so asking "would I fit standing" never mutates the thing measured.

static func for_node(node: Node3D) -> GSFpsPhysicsBody:
	# Not this class's own name. A script that names itself in an expression, loaded after
	# its base, cuts Godot 4.7.2's exit teardown short and leaks every script loaded before
	# it. See docs/gdscript-hazards.md, "A script that names itself".
	var body := new()
	body.bind(node)  # perf-lint: allow dynamic_call GSFpsPhysicsBody.bind, a method of that name, not Callable.bind
	return body


# native-twin: GSSimFpsBody.sweep
func sweep(from: Vector3, motion: Vector3, height: float, radius: float) -> Hit:
	if _space == null and not revalidate():
		return Hit.miss()
	var nat := _nat()
	if nat == null:
		return Hit.miss()
	var t := GSFrameCost.now()
	var before: int = nat.query_count() if t > 0 else 0
	var h := _hit_of(nat.sweep(from, motion, height, radius, collision_mask, pass_out_mask))
	_charge_native(&"native_sweep", t, before)
	return h


# native-twin: GSSimFpsBody.rest_contact
func rest_contact(at: Vector3, height: float, radius: float) -> Hit:
	if _space == null and not revalidate():
		return Hit.miss()
	var nat := _nat()
	if nat == null:
		return Hit.miss()
	var t := GSFrameCost.now()
	var before: int = nat.query_count() if t > 0 else 0
	var h := _hit_of(nat.rest_contact(at, height, radius, collision_mask, pass_out_mask))
	_charge_native(&"native_rest", t, before)
	return h


# native-twin: GSSimFpsBody.overlaps
func overlaps(at: Vector3, height: float, radius: float) -> bool:
	if _space == null and not revalidate():
		return false
	var nat := _nat()
	return nat != null and nat.overlaps(at, height, radius, collision_mask, pass_out_mask)


## Rest contacts whose normal came back pointing into the surface and was turned round.
## See [method rest_contact]. Non-zero on any imported map with sloped brushes; a count
## that is zero where riders are depenetrating every tick is this check not running. The native body's count.
var flipped_normals: int:
	get:
		return _native.flipped_normals() if _native != null else 0


## Rest queries the native body answered from its memo. Diagnostic.
var rest_memo_hits: int:
	get:
		return _native.rest_memo_hits() if _native != null else 0


func begin_tick() -> void:
	_in_tick = true
	if _native != null:
		_native.begin_tick()


func end_tick() -> void:
	_in_tick = false
	if _native != null:
		_native.end_tick()


## Whether the batch may open this body's tick: 1 yes, 0 no (a subclass overrides one of [constant TICK_METHODS]), -1 not looked up.
var _opens: int = -1


func native_batch_open(meta: PackedInt64Array, at: int) -> Object:
	if _in_tick:
		return null
	if _opens < 0:
		_opens = int(_own_ticks(get_script()) == _own_ticks(GSFpsPhysicsBody))
	return native_batch(meta, at) if _opens == 1 else null


## A body over the same physics space (bound to the node this one is), with its masks and
## exclusions: the player's own collider stays excluded. Null while this one is unbound.
func copy_for_simulation() -> GSFpsBody:
	if _owner == null or not _owner.is_inside_tree():
		return null
	var copy: GSFpsPhysicsBody = (get_script() as GDScript).new()
	if not copy.bind(_owner).ok:  # perf-lint: allow dynamic_call GSFpsPhysicsBody.bind, a method of that name, not Callable.bind
		return null
	return copy_filters_to(copy)


func describe() -> Dictionary:
	var out := super.describe()
	out["bound"] = is_bound()
	out["queries"] = query_count
	return out


func collider_node(id: int) -> Node3D:
	return instance_from_id(id) as Node3D
