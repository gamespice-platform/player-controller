@tool
extends "gs_fps_controller_collider.gd"

const _Cols := preload("../core/gs_fps_state_columns.gd")

## The motor edges [GSFpsController] reports after a tick (mode, landing, jump, step, crouch, slide, launch, dash, wall
## jump, wall run, view turn), emitted at once or, with [member event_rows], recorded as a row of a [GSFpsTickEvents]
## table the game derives once for every player and walks with [method GSFpsControllerBatch.dispatch]. Kept apart so the controller
## file stays small.

## A game's tick table: while set, [method GSFpsController.end_tick] emits no signal: it records its edges here and
## holds its surface and modifier changes and [signal simulated], and the game emits them all after the tick with
## [method GSFpsControllerBatch.dispatch] (API 54; [method dispatch_events] alone emits only the motor's edges). The statistics stay in
## [method GSFpsController.end_tick]. Null (the default) emits everything at once.
var event_rows: GSFpsTickEvents = null
## This controller's entity in [member event_rows].
var event_entity: int = 0

## The state's columns as [method begin_tick] found them (API 59): one engine-side copy a tick in place of six getter
## reads.
var _before_f := PackedFloat64Array(_Cols.DEFAULTS)
var _before_surface: StringName = &""
var _before_launches: int = 0
var _before_dashes: int = 0
var _before_wall_jumps: int = 0
## What [method end_tick] held for [method GSFpsControllerBatch.dispatch] with [member event_rows] set: the table's side bits, the surface
## change and the modifier ids (reused, never reallocated a tick).
var _ev_side: int = 0
var _ev_surface_from: StringName = &""
var _ev_surface_to: StringName = &""
var _ev_added: Array[StringName] = []
var _ev_removed: Array[StringName] = []


## Mode, landing, jump and step edges, emitted now (before the crouch and surface ones).
func _emit_early_edges() -> void:
	_native_tick.early_edges(self)


## Slide, launch, dash, wall jump, wall run and view turn edges, emitted now; never during a replay.
func _emit_late_edges() -> void:
	_native_tick.late_edges(self)


## This tick's before and after into [member event_rows].
func _record_event_row(rows: GSFpsTickEvents) -> void:
	_native_tick.record(self, rows)


## Emits the events of [param events] from [param cursor] on that belong to the entity at [param cursor] (this
## controller's [member event_entity]), in table order, with the side effects the at-once path has (the view's step,
## the sampler's turn); answers the cursor after them.
func dispatch_events(events: GSFpsTickEvents, cursor: int) -> int:  # hot-script: hook asked only for a subclass that overrides it. Per-tick work here: WRITE IT IN RUST.
	return _event_loop.emit_events(self, events, cursor)


static var _event_loop := GSSimControllerBatch.new()


# hot-script: hook asked only for a subclass that overrides it. Per-tick work here: WRITE IT IN RUST.
func _step_up(gained: float) -> void:
	if view != null:
		view.note_step_up(gained)
	stepped_up.emit(gained)


# hot-script: hook asked only for a subclass that overrides it. Per-tick work here: WRITE IT IN RUST.
func _view_turn(degrees: float) -> void:
	view_turned.emit(degrees)
	if sampler != null:
		sampler.look_at_angles(sampler.yaw + degrees, sampler.pitch)
