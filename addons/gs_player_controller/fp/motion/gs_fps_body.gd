class_name GSFpsBody
extends RefCounted

## The collision queries [GSFpsMotor] needs, and nothing else.
## Not [method PhysicsBody3D.move_and_collide] or [method CharacterBody3D.move_and_slide]: tests need arithmetic without a physics world, a server may run a heightfield, and move_and_slide keeps state a rewind does not restore.
## Implementations must be pure: the same query on the same world gives the same answer, or prediction never converges.

## GameSpice Sim's [code]GSSimFpsSettle[/code], which fills [method _hit_of]'s answer.
static var _hits: Object = GSNativeHooks.make(&"GSSimFpsSettle", "nothing is hit")

## What a swept collider hit.
class Hit extends RefCounted:
	## Whether anything was hit at all.
	var hit: bool = false

	## Fraction of the requested motion travelled before contact, 0..1.
	var fraction: float = 1.0

	## Contact normal, pointing away from the surface.
	var normal: Vector3 = Vector3.UP

	## Contact point in world space.
	var point: Vector3 = Vector3.ZERO

	## Instance id of what was hit, or 0.
	var collider_id: int = 0

	## Metres the collider is ALREADY past this surface at the start of the sweep.
	## Zero for swept contacts; non-zero only from [method GSFpsBody.rest_contact], where it is the push-back distance along [member normal] ([method GSFpsMotor._depenetrate]).
	var depth: float = 0.0

	static func miss() -> Hit:
		return Hit.new()

	func _to_string() -> String:
		if not hit:
			return "Hit(miss)"
		return "Hit(%.3f, n=%.2f,%.2f,%.2f)" % [
			fraction, normal.x, normal.y, normal.z
		]



## Sweeps the collider from [param from] along [param motion] and reports first contact.
## [param height] and [param radius] are per query because the motor tests a size the body does not currently have.
## [param from] is the capsule's [b]centre[/b], not its feet.
func sweep(
	_from: Vector3,
	_motion: Vector3,
	_height: float,
	_radius: float
) -> Hit:
	push_error("GSFpsBody.sweep() was not overridden.")
	return Hit.miss()


## The motor's whole collide-and-slide in one native call, when this body can run one (see [GSFpsPhysicsBody]):
## [code]GSSimFpsBody.move_slide[/code]'s answer, or empty when the body cannot. [param hulls] are extra solid boxes when [param has_hulls].
func native_slide(
	_from: Vector3, _velocity: Vector3, _motion: Vector3, _height: float,
	_mode: int, _flag: bool, _tun: PackedFloat64Array, _has_hulls: bool = false, _hulls: Array = []
) -> PackedFloat64Array:
	return PackedFloat64Array()


## [method native_slide] with the boxes GameSpice Sim's hull world has for this body's own turn ([method set_hull_world]), for a
## slide a game runs after the motor (a push volume); empty when the world has no answer, and the caller gathers.
func native_slide_world(
	_from: Vector3, _velocity: Vector3, _motion: Vector3, _height: float,
	_mode: int, _flag: bool, _tun: PackedFloat64Array
) -> PackedFloat64Array:
	return PackedFloat64Array()


## Half of a motor tick in one native call: [param phase] 0 is [code]GSSimFpsBody.motor_pre[/code], 1 [code]motor_post[/code], 2 the whole tick [code]motor_tick[/code]; their answer, or empty to run it in script. [param hulls_mode] 0 none, 1 [param hulls] as boxes, 2 the boxes the last call this tick sent, 3 the ones GameSpice Sim's hull world gathers ([method set_hull_world]; empty when it has no answer).
func native_tick(
	_phase: int, _state: PackedFloat64Array, _tun: PackedFloat64Array, _hulls_mode: int = 0, _hulls: Array = []
) -> PackedFloat64Array:
	return PackedFloat64Array()


## This body's native body for a tick in GameSpice Sim's batch ([GSFpsMotorBatch]), with its hulls mode and masks written at [param at]
## in [param meta]; null when the tick must run through [method native_tick]. [param hulls_mode] is a wrapper's ask.
func native_batch(_meta: PackedInt64Array, _at: int, _hulls_mode: int = 0) -> Object:
	return null


## [method native_batch] for a row whose tick GameSpice Sim's batch also opens and closes ([method begin_tick] and
## [method end_tick] do not run in script; API 75), or null when this body's tick must be opened here.
func native_batch_open(_meta: PackedInt64Array, _at: int) -> Object:
	return null


## What a tick the batch opens does not call, or calls differently ([method native_batch_open]).
const TICK_METHODS: Array[StringName] = [&"begin_tick", &"end_tick", &"native_batch", &"native_batch_open", &"_sync"]


## How many definitions of a tick's methods [param script] and what it extends have: one more for each override.
static func _own_ticks(script: Script) -> int:
	return _own_count(script, TICK_METHODS)


## What [method _own_count] answered, by script and method list. Every wrapped body asks, and a script's list is long.
static var _own_counts: Dictionary[int, int] = {}


# hot-script: a script is counted once, the answer is kept
static func _own_count(script: Script, methods: Array[StringName]) -> int:
	var id := hash([script.get_instance_id(), methods])  # perf-lint: allow alloc once per wrapped body
	if _own_counts.has(id):
		return _own_counts[id]
	var count := 0
	for m in script.get_script_method_list():
		count += int(methods.has(StringName(m["name"])))  # perf-lint: allow alloc once a script, the answer is kept
	_own_counts[id] = count
	return count


## A batched tick of this body ran: what [method native_tick] would have counted.
func native_batch_done(_world_touches: int, _hull_blocks: int, _hull_stops: int) -> void:
	pass


## Whether the native tick never takes collider [param id] as ground: the motor says so of a surface nobody can stand on.
func refuse_ground(_id: int, _on: bool) -> void:
	pass


## Declares that nothing this body queries moves between ticks ([member GSFpsMotor.static_world]), so a native body may remember
## its first rest query across ticks. Off by default; a body without a native one ignores it.
func set_static_world(_on: bool) -> void:
	pass


## Lets [method native_tick]'s hulls mode 3 gather from GameSpice Sim's [code]GSSimHullWorld[/code] [param world] as roster slot [param slot] (null: none).
## False when this body cannot (no native body, or a library without the hull world).
func set_hull_world(_world: Object, _slot: int) -> bool:
	return false


## The node a [member Hit.collider_id] names, or null when this body's ids are not engine instance ids.
func collider_node(_id: int) -> Node3D:
	return null


## Whether a capsule of this size at this position overlaps anything (the stand-up test).
## Separate from a zero-length [method sweep], which is worst at starting inside geometry.
func overlaps(_at: Vector3, _height: float, _radius: float) -> bool:
	push_error("GSFpsBody.overlaps() was not overridden.")
	return false


## The surface a capsule at [param at] is ALREADY inside, with how far inside it is.
## A sweep cannot answer this: [method PhysicsDirectSpaceState3D.cast_motion] ignores colliders the shape already overlaps (checked on 4.7.2 at 0 to 50 cm depth), so a surf ramp touched once stops existing and the player falls through it.
## [method overlaps] says inside but not what or which way out. The default is a miss: no recovery.
func rest_contact(_at: Vector3, _height: float, _radius: float) -> Hit:
	return Hit.miss()


## The distance from a Y-aligned capsule's centre to its surface along [param normal].
## Not the bounding box's: that overestimates by about 10 cm on a 60 degree face, misplacing a de-penetration push.
static func capsule_support(normal: Vector3, height: float, radius: float) -> float:
	return maxf(height * 0.5 - radius, 0.0) * absf(normal.y) + radius


## False runs the original query paths (no broad-phase rejection, no per-tick candidate lists). The motor sets it from [member GSFpsMotor.perf_caches] so the equivalence test can replay both and compare.
var perf_caches: bool = true:
	set(value):
		perf_caches = value
		_perf_caches_changed()


func _perf_caches_changed() -> void:
	pass


## Which collision layers to test against. Set by the controller from the tunables.
var collision_mask: int = 1

## Bodies excluded from every query — the player's own collider, above all.
var exclude: Array[RID] = []

## Layers a player may walk out of when it starts inside them (other players' hulls, [GSPlayerBodyRules]): a sweep stops at them, questions about what is touched ignore them.
## Two players spawned together walk apart instead of being held still.
var pass_out_mask: int = 0

## Sweeps another player's hull stopped, and sweeps the world touched at all. A wrapper that adds hulls counts them so the
## motor can tell a slide stopped only by a player (stepping over a standing player never succeeds) from a wall or kerb.
var hull_blocks: int = 0
var world_touches: int = 0


## Called by the motor around each tick: a wrapper that gathers other bodies' hulls may reuse one gather for the whole tick.
func begin_tick() -> void:
	pass


## Ends the span [method begin_tick] opened.
func end_tick() -> void:
	pass


## A body that answers every question this one does, for a [GSFpsSimulator]: same world, masks and exclusions, none of this one's counters. Null when it cannot copy itself.
## A copy, so a simulation run between live ticks does not show in this body's counters or per-sweep caches. Override in a game's own body.
func copy_for_simulation() -> GSFpsBody:
	return null


## The masks and exclusions [param into] needs to ask what this body asks. For overrides.
func copy_filters_to(into: GSFpsBody) -> GSFpsBody:
	into.collision_mask = collision_mask
	into.exclude = exclude.duplicate()
	into.pass_out_mask = pass_out_mask
	return into


func describe() -> Dictionary:
	return {
		"implementation": get_script().get_global_name() if get_script() != null else "?",
		"mask": collision_mask,
		"excluded": exclude.size(),
	}


## A native answer as a [GSFpsBody.Hit]: empty for a miss, else fraction, normal, point, depth and the collider id in halves.
# native-twin: GSSimFpsSettle.fill_hit
static func _hit_of(a: PackedFloat64Array) -> Hit:
	return _hits.fill_hit(Hit.new(), a) if _hits != null else Hit.new()
	h.hit = true
	h.fraction = a[0]
	h.normal = Vector3(a[1], a[2], a[3])
	h.point = Vector3(a[4], a[5], a[6])
	h.depth = a[7]
	h.collider_id = int(a[8]) | (int(a[9]) << 32)
	return h
