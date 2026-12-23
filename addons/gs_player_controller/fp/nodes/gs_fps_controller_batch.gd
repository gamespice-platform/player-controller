extends RefCounted

## Every player's controller tick in one call (API 53; its signals through the table since API 54): [method GSFpsController.begin_tick] and
## [method GSFpsMotorBatch.add] for each row in order, then for each row in order [method GSFpsMotorBatch.finish] and
## [method GSFpsController.end_tick], with the game's own work before and after each row as three hooks. The order is
## exactly the loop a game wrote by hand around the motor batch, so the states and signals are the same to the bit; what
## goes is that loop's glue per player.
##
## Every signal of the tick goes through the event table ([member GSFpsController.event_rows] is set for every row): the
## motor's edges, the surface and modifier changes and [signal GSFpsController.simulated] (API 54). The game derives and
## dispatches them once after the call ([method dispatch], or its own walk of [method GSFpsController.dispatch_row]). The
## statistics stay in [method GSFpsController.end_tick]. A player ticked one by one ([method GSFpsController.simulate_tick])
## is the fallback and is unchanged.
##
## [method tick_filled] (API 60) is the same call without the [code]pre[/code] hook: the game prepares every row first
## (its input, the command, a native pass over all rows) and writes [member deltas] itself, so no script hook runs per row
## before the controller. Only the order changes: every row's preparation comes before the first row's
## [method GSFpsController.begin_tick], which is the same state when a row's preparation reads nothing another row's
## tick start writes.
##
## A game whose own work after many rows is one native call takes neighbouring rows together (API 71): it marks them in
## [member span_rows] during the first row's [code]post[/code], and [member span] and [member span_post] run once for the
## run of them instead of [code]live[/code] and [code]post[/code] per row. Without [member span] nothing changes. With
## [member span_rests] (API 73) a run also goes on through marked rows that have no motor tick.
##
## No class_name: preload by path ([code]fp/nodes/gs_fps_controller_batch.gd[/code]); [code]examples/tick_events_parity[/code]
## holds it to the one-by-one course.

## What [member rows] holds for a row the game left out this tick (its [code]pre[/code] hook answered below zero).
const ABSENT := -1
## What [member rows] holds for a row present without a motor tick (its delta was zero, or the controller does not tick).
const NO_MOTOR := -2
## Rows one [member span] call is offered at most: what a refused run costs is looked at again for the rows after it.
const SPAN_ROWS := 16

## The game fills these, one per row in roster order, before [method tick] (a null entry is a row left out). Resized by
## [method resize], never per tick.
var controllers: Array[GSFpsController] = []
## The last [method tick]'s motor row per row, [constant ABSENT] or [constant NO_MOTOR] (the game's hooks may read it).
var rows := PackedInt32Array()
## Each row's delta from its [code]pre[/code] hook (what [method GSFpsController.end_tick] was given); for
## [method tick_filled] the game writes it before the call (below zero leaves the row out, zero keeps it without a motor tick).
var deltas := PackedFloat64Array()
## Rows a [code]live[/code] hook refused after they were prepared, and rows finished with external velocity pending, since
## the game last zeroed it (the hand-written loop's batch faults).
var faults: int = 0
## One byte per row, zeroed at the start of every tick: 1 marks a row that may be taken with its neighbours. The game writes it
## (in place) from its [code]post[/code] hook, for later rows only.
var span_rows := PackedByteArray()
## [code](from: int, limit: int) -> int[/code]: the game's part before the controller's end of rows [code]from[/code] up to
## [code]limit[/code] (exclusive), all marked, their motor answers ready and the hull world told of them. It answers the
## row its run ends before; [code]from[/code] takes none, and that row goes the ordinary way. It must not move or kill anybody.
var span := Callable()
## Whether [member span] may be offered rows without a motor tick ([constant NO_MOTOR]) between the others. False keeps a run
## to motor rows. One whose state a script changed since ([member GSFpsState.batch_dirty]) always ends the run.
var span_rests := false
## [code](from: int, to: int) -> void[/code]: the game's part after the motor's answers and the controllers' tick ends of
## the rows [member span] took. It must not move or kill anybody either.
var span_post := Callable()


## Makes room for [param n] rows; entries past the old size are null.
func resize(n: int) -> void:
	if controllers.size() != n:
		var _c := controllers.resize(n)
		var _r := rows.resize(n)
		var _d := deltas.resize(n)
		var _s := span_rows.resize(n)


## One tick of every row. [param pre] [code](row: int) -> float[/code] runs the game's part before the controller (input,
## the command) and answers the row's delta: below zero leaves the row out, zero keeps it without a motor tick.
## [param live] [code](row: int) -> bool[/code] is asked before a prepared row finishes: false skips its motor row (an earlier
## row's turn killed it). [param post] [code](row: int, motor_row: int, told: bool) -> void[/code] runs the game's part after
## the controller's tick; [param told] is [method GSFpsMotorBatch.finish]'s answer, and a post that moves the player calls
## [method GSFpsMotorBatch.moved_after]. [param events] takes every row's motor edges (required: null is refused loudly).
## Answers the rows that ran a motor tick.
func tick(batch: GSFpsMotorBatch, tick_number: int, events: GSFpsTickEvents, pre: Callable, live: Callable, post: Callable) -> int:
	if events == null:
		push_error("GSFpsControllerBatch.tick: an event table is required; nothing ticked")
		return 0
	var n := controllers.size()
	for i in range(n):
		rows[i] = ABSENT
		var controller := controllers[i]
		if controller == null:
			continue
		var d: float = pre.call(i)  # perf-lint: allow dynamic_call the game hook per row is the batch API (level 53)
		if d < 0.0:
			continue
		deltas[i] = d
		if d > 0.0 and controller.begin_tick(tick_number, d):
			rows[i] = batch.add(controller.motor, controller.state, controller.current_command, d)
		else:
			rows[i] = NO_MOTOR
	return _finish_rows(batch, tick_number, events, live, post)


## [method tick] with every row prepared by the game beforehand (API 60): [member deltas] holds each row's delta (below
## zero leaves it out, zero keeps it without a motor tick) and its controller's command is applied. [param live] and
## [param post] are [method tick]'s. Answers the rows that ran a motor tick.
func tick_filled(batch: GSFpsMotorBatch, tick_number: int, events: GSFpsTickEvents, live: Callable, post: Callable) -> int:
	if events == null:
		push_error("GSFpsControllerBatch.tick_filled: an event table is required; nothing ticked")
		return 0
	var n := controllers.size()
	for i in range(n):
		rows[i] = ABSENT
		var controller := controllers[i]
		var d := deltas[i]
		if controller == null or d < 0.0:
			continue
		if d > 0.0 and controller.begin_tick(tick_number, d):
			rows[i] = batch.add(controller.motor, controller.state, controller.current_command, d)
		else:
			rows[i] = NO_MOTOR
	return _finish_rows(batch, tick_number, events, live, post)


## Both calls' second loop: each prepared row's motor answer, its controller's tick end and the game's hooks, in order.
func _finish_rows(batch: GSFpsMotorBatch, tick_number: int, events: GSFpsTickEvents, live: Callable, post: Callable) -> int:
	var n := controllers.size()
	var motored := 0
	var spans := span.is_valid() and span_post.is_valid()
	if spans:
		span_rows.fill(0)
	var spanned := 0
	for i in range(n):
		if i < spanned:
			continue
		var row := rows[i]
		if row == ABSENT:
			continue
		if spans and span_rows[i] != 0 and (row >= 0 or span_rests):
			spanned = _run_span(batch, tick_number, events, i)
			if spanned > i:
				for k in range(i, spanned):
					motored += int(rows[k] >= 0)
				continue
		if not bool(live.call(i)):  # perf-lint: allow dynamic_call the game hook per row is the batch API (level 53)
			faults += 1
			if row >= 0:
				batch.skip(row)
			continue
		var controller := controllers[i]
		controller.event_rows = events
		controller.event_entity = i
		var told := false
		if row >= 0:
			motored += 1
			if controller.has_external_velocity():
				faults += 1
			told = batch.finish(row)
			controller.end_tick(tick_number, deltas[i])
		post.call(i, row, told)  # perf-lint: allow dynamic_call the game hook per row is the batch API (level 53)
		controller.event_rows = null
	return motored


## The run of marked rows from [param from] on, taken together as far as the game goes ([member span]). Answers the row after
## it; [param from] when none was taken, and nothing happened.
func _run_span(batch: GSFpsMotorBatch, tick_number: int, events: GSFpsTickEvents, from: int) -> int:
	var most := mini(controllers.size(), from + SPAN_ROWS)
	var limit := from
	var first := -1
	var next := -1
	while limit < most and span_rows[limit] != 0:
		var row := rows[limit]
		if row >= 0:
			if (next >= 0 and row != next) or controllers[limit].has_external_velocity():
				break
			if first < 0:
				first = row
			next = row + 1
		elif row != NO_MOTOR or not span_rests or controllers[limit].state.batch_dirty:
			break
		limit += 1
	if first >= 0:
		var ready := batch.ready_to(first, next)
		if ready < next:
			limit = from
			while rows[limit] < ready:
				limit += 1
	if limit == from:
		return from
	var to: int = span.call(from, limit)  # perf-lint: allow dynamic_call one game hook per run of rows (level 71)
	for i in range(from, to):
		if rows[i] < 0:
			continue
		var controller := controllers[i]
		controller.event_rows = events
		controller.event_entity = i
		var _told := batch.finish(rows[i])
		controller.end_tick(tick_number, deltas[i])
		controller.event_rows = null
	if to > from:
		span_post.call(from, to)  # perf-lint: allow dynamic_call one game hook per run of rows (level 71)
	return to


## After [method tick]: derives [param events] once and emits every row's signals through its controller
## ([method GSFpsController.dispatch_row], entities being row numbers as [method tick] records them), then clears the
## table. Answers the derived events.
func dispatch(events: GSFpsTickEvents) -> int:
	var count := events.derive()
	var n := controllers.size()
	var cursor := 0
	for r in range(events.row_count):
		var e := events.entity_at(r)
		var controller: GSFpsController = controllers[e] if e >= 0 and e < n else null
		if controller == null:
			cursor = events.skip(cursor, e)
			continue
		cursor = controller.dispatch_row(events, r, cursor)
	events.clear()
	return count
