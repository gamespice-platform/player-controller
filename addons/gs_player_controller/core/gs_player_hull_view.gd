class_name GSPlayerHullView
extends RefCounted

## Where every other player stood on a mover's screen, so its bumps meet the hulls it saw ([member GSPlayerBodyRules.unlag]): the game-independent half of lag-compensated hulls.
## [b]One rule on both ends.[/b] A command names how far behind its tick the sender drew the others (`view_lag_q`, quarter ticks) and the snapshot pair it drew between (`view_back`, `view_span`). The server answers from its own per-tick ring of feet, the client from [member client_fn] (the interpolator's samples of the same two ticks), so the hull a bump meets is the same one on both and a bump is not a correction.
## The game supplies only [member snap_fn], [member view_fn] and (client) [member client_fn], and where its command keeps the four fields. Wiring: docs/collision.md, "Sharing the view".
## A null answer leaves that hull where it stands: no view sent (a bot), a tick the ring no longer holds, a teleport inside the pair. Misses are counted and warned about, not silent.

const CHANNEL := "gs.hullview"

## A jump over this many metres between two samples is a teleport (a pit, a respawn), not movement: the hull stays where it is rather than sliding across the map.
const DEFAULT_TELEPORT_CUT := 10.0

## Misses between two warnings.
const WARN_EVERY := 256

## gs-sim's class for the server's ring and the hull writes, one call a mover. Without it no hull is moved back.
const NATIVE_CLASS := &"GSSimHullView"

## Hulls further than this many metres from the mover's feet, then and now, are left alone when those feet are given; 0 moves every hull.
var reach: float = 0.0

## Hulls moved back since this view was made, for a test and a profile.
var moved_total: int = 0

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

var _native: RefCounted = null
var _native_asked := false
var _grid_snap_fn: Callable = Callable()


## Tells gs-sim that the [member snap_fn] set now is the wire grid [param minimum]..[param maximum] in [param bits] bits per axis (gs-net's position range), so it snaps without calling it. Optional; replacing [member snap_fn] drops it.
func set_wire_grid(minimum: float, maximum: float, bits: int) -> void:
	_take_native()
	if _native != null and _native.call(&"set_grid", minimum, maximum, bits):  # perf-lint: allow dynamic_call gs-sim class, reached by name
		_grid_snap_fn = snap_fn


## Runs [param work] for [param mover]'s step at [param tick] with the other hulls where the mover's last command said they were drawn, and returns its result.
## With [member GSPlayerBodyRules.solid] or [member GSPlayerBodyRules.unlag] off in [param rules] (or null rules), runs it against the present.
func around(rules: GSPlayerBodyRules, mover: Variant, bodies: Dictionary, tick: int, work: Callable, mover_feet: Variant = null) -> Variant:
	begin_view(rules, mover, bodies, tick, mover_feet)
	var result: Variant = work.call()  # perf-lint: allow dynamic_call the caller's work, run inside the rewind
	end_view()
	return result


## [method around] without a Callable a mover (API 79): stands the hulls back, the caller runs its work and calls
## [method end_view]. Always true; it was false for a subclass before every view was gs-sim's.
func begin_view(rules: GSPlayerBodyRules, mover: Variant, bodies: Dictionary, tick: int, mover_feet: Variant = null) -> bool:  # perf-lint: allow untyped_array the game's own dictionary, keyed as it likes
	_take_native()
	if _native != null and rules != null and rules.solid and rules.unlag:
		_rewind(mover, bodies, tick, mover_feet)
	return true


## Puts back what [method begin_view] moved.
func end_view() -> void:
	if _native != null:
		var _back: int = _native.call(&"restore")  # perf-lint: allow dynamic_call gs-sim class, reached by name


## The gs-sim object that rewinds for this view, ready for a player loop that calls it itself
## ([code]fp/nodes/gs_fps_roster_rows.gd[/code], API 88); null on a client, whose feet are the game's ([member client_fn]).
# hot-script: hook once a tick for all players, not per player
func native_view() -> RefCounted:
	_take_native()
	if _native == null or not is_server:
		return null
	_check_grid()
	return _native


## Counts what [method native_view]'s object did for a player loop, as [method around] would have (API 88).
# hot-script: hook once a tick, totals only
func count_native(moved: int, ring: int, missed: int, teleported: int, unsent: int) -> void:
	moved_total += moved
	counts["ring"] += ring
	counts["teleport"] += teleported
	counts["none"] += unsent
	_miss(missed)


## Stands the hulls where [param mover]'s last command said, one call for all of them.
func _rewind(mover: Variant, bodies: Dictionary, tick: int, mover_feet: Variant) -> void:  # perf-lint: allow untyped_array the game's own dictionary, keyed as it likes
	end_view()
	var sent: Variant = view_fn.call(mover) if view_fn.is_valid() else null  # perf-lint: allow dynamic_call injected view source
	if not (sent is Array) or (sent as Array).size() < 4 or int(sent[0]) < 0:
		counts["none"] += int(_native.call(&"others", mover, bodies))  # perf-lint: allow dynamic_call gs-sim class, reached by name
		return
	_check_grid()
	var view := resolve(int(sent[0]), int(sent[1]), int(sent[2]), int(sent[3]), tick)
	var tally: PackedInt64Array
	if is_server:
		tally = _native.call(&"rewind", mover, bodies, view[0], view[1], view[2], teleport_cut, snap_fn, reach, mover_feet)  # perf-lint: allow dynamic_call gs-sim class, reached by name
	else:
		tally = _native.call(&"rewind_drawn", mover, bodies, view[0], view[1], view[2], client_fn, snap_fn, reach, mover_feet)  # perf-lint: allow dynamic_call gs-sim class, reached by name
	if tally.is_empty():
		return
	moved_total += tally[0]
	counts["ring" if is_server else "interp"] += tally[1]
	counts["teleport"] += tally[3]
	_miss(tally[2])


func _take_native() -> void:
	if _native_asked:
		return
	_native_asked = true
	if ClassDB.class_exists(NATIVE_CLASS):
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
	if _native == null:
		return
	_check_grid()
	_native.call(&"record", tick, positions, capacity, snap_fn)  # perf-lint: allow dynamic_call gs-sim class, reached by name


## Feet of [param id] at exactly [param tick], or null.
func ring_at(id: Variant, tick: int) -> Variant:
	return _native.call(&"ring_at", id, tick) if _native != null else null  # perf-lint: allow dynamic_call gs-sim class, reached by name


## For a test or a report: [param id]'s feet blended between the samples at [param older] and [param newer] at [param render]; null when either is not held or they are a teleport apart.
func ring_between(id: Variant, older: int, newer: int, render: float) -> Variant:
	var a: Variant = ring_at(id, older)
	var b: Variant = ring_at(id, newer)
	if a == null or b == null:
		_miss(1)
		return null
	if (a as Vector3).distance_to(b) > teleport_cut:
		counts["teleport"] += 1
		return null
	var alpha := 0.0 if newer <= older else clampf((render - float(older)) / float(newer - older), 0.0, 1.0)
	counts["ring"] += 1
	return (a as Vector3).lerp(b, alpha)


## [param id]'s feet at [param render] with no bracket named: the two ticks around it.
func ring_near(id: Variant, render: float) -> Variant:
	var low := floori(render)
	return ring_between(id, low, low + 1 if float(low) < render else low, render)


func _miss(count: int) -> void:
	var was: int = counts["miss"]
	if count <= 0:
		return
	counts["miss"] = was + count
	if (was + WARN_EVERY - 1) / WARN_EVERY != (was + count + WARN_EVERY - 1) / WARN_EVERY:
		GSLog.warn(CHANNEL, "a hull rewind asked for a tick the ring does not hold; the hull stays where it is", {"misses": counts["miss"], "capacity": capacity})  # perf-lint: allow alloc rate-limited warning on a ring miss


# --- The answer, both ends ---------------------------------------------------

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
