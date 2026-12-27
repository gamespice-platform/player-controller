class_name GSPlayerHullView
extends RefCounted

## Where every other player stood on a mover's screen, for [GSPlayerHullRewind] ([member GSPlayerBodyRules.unlag]): the game-independent half of lag-compensated hulls.
## [b]One rule on both ends.[/b] A command names how far behind its tick the sender drew the others (`view_lag_q`, quarter ticks) and the snapshot pair it drew between (`view_back`, `view_span`). The server answers from its own per-tick ring of feet, the client from [member client_fn] (the interpolator's samples of the same two ticks), so the hull a bump meets is the same one on both and a bump is not a correction.
## The game supplies only [member snap_fn], [member view_fn] and (client) [member client_fn], and where its command keeps the four fields. Wiring: docs/collision.md, "Sharing the view".
## A null answer leaves that hull where it stands: no view sent (a bot), a tick the ring no longer holds, a teleport inside the pair. Misses are counted and warned about, not silent.

const CHANNEL := "gs.hullview"

## A jump over this many metres between two samples is a teleport (a pit, a respawn), not movement: the hull stays where it is rather than sliding across the map.
const DEFAULT_TELEPORT_CUT := 10.0

## Misses between two warnings.
const WARN_EVERY := 256
## Read-only "no samples for this id" default.
const _NO_FEET := {}

## gs-sim's class for the server's ring and its hull writes, one call a mover; the script below is its spec and runs without it.
const NATIVE_CLASS := &"GSSimHullView"
## A subclass that redefines one of these keeps the script path.
const _HOOKS: PackedStringArray = ["around", "record", "ring_at", "ring_between", "ring_near", "feet_for", "_snap", "_miss", "_teleported"]

## Off: new views stay in script.
static var native_enabled := true

## The rewind this view feeds; [method around] runs through it. Its `feet_fn` and `snap_fn` are set to this view's.
var rewind := GSPlayerHullRewind.new()

## Ticks the ring keeps per player (server). Set from `max_rewind_sec * tick_rate` plus the bracket's slack; 0 keeps nothing (every answer is a miss).
var capacity: int = 0

## Metres between two samples above which they are a teleport and the answer is null.
var teleport_cut: float = DEFAULT_TELEPORT_CUT

## True on the machine that owns the ring (answers from [method record]); false on a client (answers from [member client_fn]).
var is_server: bool = false

## `(feet: Vector3) -> Vector3`: the wire grid of the replicated position (`GSNetVar.wire_value`). Applied to every recorded foot and every rewound hull. Unset: as given.
var snap_fn: Callable = Callable()

## `(mover) -> Array or null`: the last view the mover's command named, `[lag_q, command_tick, back, span]`. Null, or a negative `lag_q`, means none was sent. The game reads these from its command's fields.
var view_fn: Callable = Callable()

## Client only: `(other, older, span, render) -> Vector3 or null`: the other's drawn feet at [param render]. [param older] >= 0 names the bracket `[older, older + span]` (the interpolator's `value_between` with [member teleport_cut]); -1 names none (`value_at`). Null when the interpolator holds no such sample.
var client_fn: Callable = Callable()

## Answers by kind, for a test and a profile: `ring` (server), `interp` (client), `miss` (a tick not held), `teleport`, `none` (no view sent).
var counts: Dictionary = {"ring": 0, "interp": 0, "miss": 0, "teleport": 0, "none": 0}

var _feet: Dictionary = {}
var _native: RefCounted = null
var _native_asked := false
var _own_feet_fn: Callable = feet_for
var _own_snap_fn: Callable = _snap
var _grid_snap_fn: Callable = Callable()
enum _Open { NOTHING, NATIVE, SCRIPT }
## What [method end_view] has to put back.
var _opened := _Open.NOTHING


func _init() -> void:
	rewind.feet_fn = _own_feet_fn
	rewind.snap_fn = _own_snap_fn


## Tells gs-sim that the [member snap_fn] set now is the wire grid [param minimum]..[param maximum] in [param bits] bits per axis (gs-net's position range), so it snaps without calling it. Optional; replacing [member snap_fn] drops it.
func set_wire_grid(minimum: float, maximum: float, bits: int) -> void:
	_take_native()
	if _native != null and _native.call(&"set_grid", minimum, maximum, bits):  # perf-lint: allow dynamic_call gs-sim class, reached by name
		_grid_snap_fn = snap_fn


## Runs [param work] for [param mover]'s step at [param tick] with the other hulls where the mover's last command said they were drawn.
func around(rules: GSPlayerBodyRules, mover: Variant, bodies: Dictionary, tick: int, work: Callable, mover_feet: Variant = null) -> Variant:
	if _native == null or not _native_rewinds() or rules == null or not rules.solid or not rules.unlag:
		return rewind.around(rules, mover, bodies, tick, work, mover_feet)
	_rewind_native(mover, bodies, tick, mover_feet)
	var result: Variant = work.call()  # perf-lint: allow dynamic_call the caller's work, run inside the rewind
	_native.call(&"restore")  # perf-lint: allow dynamic_call gs-sim class, reached by name
	return result


## [method around] without a Callable a mover (API 79): stands the hulls back, the caller runs its work and calls
## [method end_view]. False, and nothing is moved, when this view or its [member rewind] is a subclass: call [method around].
func begin_view(rules: GSPlayerBodyRules, mover: Variant, bodies: Dictionary, tick: int, mover_feet: Variant = null) -> bool:  # perf-lint: allow untyped_array the game's own dictionary, keyed as it likes
	if get_script() != GSPlayerHullView or rewind.get_script() != GSPlayerHullRewind:
		return false
	_opened = _Open.NOTHING
	if rules == null or not rules.solid or not rules.unlag:
		return true
	if _native != null and _native_rewinds():
		_rewind_native(mover, bodies, tick, mover_feet)
		_opened = _Open.NATIVE
	else:
		var _n := rewind.rewind(mover, bodies, tick, mover_feet)
		_opened = _Open.SCRIPT
	return true


## Puts back what [method begin_view] moved.
func end_view() -> void:
	if _opened == _Open.NATIVE:
		_native.call(&"restore")  # perf-lint: allow dynamic_call gs-sim class, reached by name
	elif _opened == _Open.SCRIPT:
		var _back := rewind.restore()
	_opened = _Open.NOTHING


## The gs-sim object that rewinds for this view, ready for a player loop that calls it itself
## ([code]fp/nodes/gs_fps_roster_rows.gd[/code], API 88); null when a script must rewind ([method begin_view], [method around]).
# hot-script: once a tick for all players, not per player
func native_view() -> RefCounted:
	_take_native()
	if _native == null or get_script() != GSPlayerHullView or not _native_rewinds():
		return null
	if rewind.is_rewound():
		var _undone := rewind.restore()
	_check_grid()
	return _native


## Counts what [method native_view]'s object did for a player loop, as [method around] would have (API 88).
# hot-script: once a tick, totals only
func count_native(moved: int, ring: int, missed: int, teleported: int, unsent: int) -> void:
	rewind.moved_total += moved
	counts["ring"] += ring
	counts["teleport"] += teleported
	counts["none"] += unsent
	for _i in missed:
		_miss()


## Whether the rewind is still this view's own, unreplaced, so gs-sim may answer for it.
func _native_rewinds() -> bool:
	return is_server and rewind.get_script() == GSPlayerHullRewind and rewind.feet_fn == _own_feet_fn and rewind.snap_fn == _own_snap_fn


## [method GSPlayerHullRewind.rewind] with [method feet_for]'s answers, in one call.
func _rewind_native(mover: Variant, bodies: Dictionary, tick: int, mover_feet: Variant) -> void:  # perf-lint: allow untyped_array the game's own dictionary, keyed as it likes
	if rewind.is_rewound():
		var _undone := rewind.restore()
	_native.call(&"restore")  # perf-lint: allow dynamic_call gs-sim class, reached by name
	var sent: Variant = view_fn.call(mover) if view_fn.is_valid() else null  # perf-lint: allow dynamic_call injected view source
	if not (sent is Array) or (sent as Array).size() < 4 or int(sent[0]) < 0:
		counts["none"] += int(_native.call(&"others", mover, bodies))  # perf-lint: allow dynamic_call gs-sim class, reached by name
		return
	_check_grid()
	var view := resolve(int(sent[0]), int(sent[1]), int(sent[2]), int(sent[3]), tick)
	var tally: PackedInt64Array = _native.call(&"rewind", mover, bodies, view[0], view[1], view[2], teleport_cut, snap_fn, rewind.reach, mover_feet)  # perf-lint: allow dynamic_call gs-sim class, reached by name
	rewind.moved_total += tally[0]
	counts["ring"] += tally[1]
	counts["teleport"] += tally[3]
	for _i in tally[2]:
		_miss()


func _take_native() -> void:
	if _native_asked:
		return
	_native_asked = true
	if native_enabled and ClassDB.class_exists(NATIVE_CLASS) and not GSNativeHooks.overridden(self, GSPlayerHullView, _HOOKS, "hull view"):
		_native = ClassDB.instantiate(NATIVE_CLASS) as RefCounted


func _check_grid() -> void:
	if _grid_snap_fn.is_valid() and _grid_snap_fn != snap_fn:
		_grid_snap_fn = Callable()  # perf-lint: allow dynamic_call clears the callable, on a change only
		_native.call(&"set_grid", 0.0, 0.0, 0)  # perf-lint: allow dynamic_call gs-sim class, reached by name


# --- The server's ring -------------------------------------------------------

## Records every player's feet (snapped) at [param tick], after the tick's moves. [param positions] is `{key: Vector3}`. A player absent from it is forgotten.
func record(tick: int, positions: Dictionary) -> void:
	if capacity <= 0:
		return
	_take_native()
	if _native != null:
		_check_grid()
		_native.call(&"record", tick, positions, capacity, snap_fn)  # perf-lint: allow dynamic_call gs-sim class, reached by name
		return
	for id: Variant in positions:
		if not _feet.has(id):
			_feet[id] = {}  # perf-lint: allow alloc once per player, on their first recorded tick
		var by_tick: Dictionary = _feet[id]

		by_tick[tick] = _snap(positions[id])
		by_tick.erase(tick - capacity)
	if _feet.size() > positions.size():
		for id: Variant in _feet.keys():
			if not positions.has(id):
				_feet.erase(id)


## Feet of [param id] at exactly [param tick], or null.
func ring_at(id: Variant, tick: int) -> Variant:
	if _native != null:
		return _native.call(&"ring_at", id, tick)  # perf-lint: allow dynamic_call gs-sim class, reached by name
	var by_tick: Dictionary = _feet.get(id, _NO_FEET)
	return by_tick.get(tick)


## [param id]'s feet blended between the samples at [param older] and [param newer] at [param render]; null when either is not held or they are a teleport apart.
func ring_between(id: Variant, older: int, newer: int, render: float) -> Variant:
	var a: Variant = ring_at(id, older)
	var b: Variant = ring_at(id, newer)
	if a == null or b == null:
		return _miss()
	if (a as Vector3).distance_to(b) > teleport_cut:
		return _teleported()
	var alpha := 0.0 if newer <= older else clampf((render - float(older)) / float(newer - older), 0.0, 1.0)
	counts["ring"] += 1
	return (a as Vector3).lerp(b, alpha)


## [param id]'s feet at [param render] with no bracket named: the two ticks around it.
func ring_near(id: Variant, render: float) -> Variant:
	var low := floori(render)
	return ring_between(id, low, low + 1 if float(low) < render else low, render)


func _miss() -> Variant:
	counts["miss"] += 1
	if int(counts["miss"]) % WARN_EVERY == 1:
		GSLog.warn(CHANNEL, "a hull rewind asked for a tick the ring does not hold; the hull stays where it is", {"misses": counts["miss"], "capacity": capacity})  # perf-lint: allow alloc rate-limited warning on a ring miss
	return null


func _teleported() -> Variant:
	counts["teleport"] += 1
	return null


# --- The answer, both ends ---------------------------------------------------

## `(mover, other, tick) -> Vector3 or null` for [member rewind]: [param other]'s feet on [param mover]'s screen for its step at [param tick].
func feet_for(mover: Variant, other: Variant, tick: int) -> Variant:
	var sent: Variant = view_fn.call(mover) if view_fn.is_valid() else null  # perf-lint: allow dynamic_call injected view source
	if not (sent is Array) or (sent as Array).size() < 4 or int(sent[0]) < 0:
		counts["none"] += 1
		return null
	var view := resolve(int(sent[0]), int(sent[1]), int(sent[2]), int(sent[3]), tick)
	var render: float = view[0]
	var older: int = view[1]
	var span: int = view[2]
	if is_server:
		return ring_between(other, older, older + span, render) if older >= 0 else ring_near(other, render)
	if not client_fn.is_valid():
		return null
	var answer: Variant = client_fn.call(other, older, span, render)  # perf-lint: allow dynamic_call injected client feet source
	counts["interp" if answer != null else "miss"] += 1
	return answer


## `[render, older, span]` for a step at [param tick] from the last command heard: [param command_tick] is the tick it was for. A command repeated over a lost packet keeps its lag, and the pair it named is stepped on by [param span] until it brackets the render tick, as the client's would have been. `older` is -1 for no bracket.
static func resolve(lag_q: int, command_tick: int, back: int, span: int, tick: int) -> Array:
	var render := float(tick) - float(lag_q) * 0.25
	var older := -1
	if back >= 0 and command_tick >= 0:
		older = command_tick - back
		if span > 0 and render > float(older + span):
			older += int((render - float(older)) / float(span)) * span
			if float(older) > render:
				older -= span
	return [render, older, span]  # perf-lint: allow alloc public static contract returns an Array; lag compensation unchanged


## The lag half of the client's fill: quarter ticks between [param tick] and [param drawn] (the fractional tick the client draws the others at), clamped to `0..max_lag_q` (the command field's largest value). The game then asks its interpolator for `bracket_at(tick - lag_q / 4.0)` and passes it to [method bracket_for].
static func lag_q_for(tick: int, drawn: float, max_lag_q: int) -> int:
	return clampi(roundi((float(tick) - drawn) * 4.0), 0, max_lag_q)


## The bracket half of the fill: `[back, span]` for [param bracket] (`Vector2i(older, newer)`, x < 0: none) at [param tick] if both fit the command's bit widths [param back_bits] and [param span_bits], else `[-1, 0]` (left out, never wrapped).
static func bracket_for(tick: int, bracket: Vector2i, back_bits: int, span_bits: int) -> Array:
	if bracket.x >= 0 and tick - bracket.x < (1 << back_bits) and bracket.y - bracket.x < (1 << span_bits):
		return [tick - bracket.x, bracket.y - bracket.x]  # perf-lint: allow alloc public static contract returns an Array; lag compensation unchanged
	return [-1, 0]  # perf-lint: allow alloc public static contract returns an Array; lag compensation unchanged


func _snap(feet: Vector3) -> Vector3:
	return snap_fn.call(feet) if snap_fn.is_valid() else feet  # perf-lint: allow dynamic_call injected snap rule
