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


# hot-script: hook the native motor does this itself; the script is for a game that overrides it. Per-tick work here: WRITE IT IN RUST.
func sweep(from: Vector3, motion: Vector3, height: float, radius: float) -> Hit:
	return _queries.sweep(self, Hit.new(), from, motion, height, radius)


# hot-script: hook the native motor does this itself; the script is for a game that overrides it. Per-tick work here: WRITE IT IN RUST.
func rest_contact(at: Vector3, height: float, radius: float) -> Hit:
	return _queries.rest_contact(self, Hit.new(), at, height, radius)


# hot-script: hook the native motor does this itself; the script is for a game that overrides it. Per-tick work here: WRITE IT IN RUST.
func overlaps(at: Vector3, height: float, radius: float) -> bool:
	return _queries.overlaps(self, at, height, radius)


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


# native-twin: GSSimBodyTicks.begin_tick
func begin_tick() -> void:
	_ticks.begin_tick(self)


# native-twin: GSSimBodyTicks.end_tick
func end_tick() -> void:
	_ticks.end_tick(self)


# native-twin: GSSimBodyTicks.native_batch_open
func native_batch_open(meta: PackedInt64Array, at: int) -> Object:
	return _ticks.native_batch_open(self, meta, at)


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
