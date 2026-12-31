extends "gs_fps_motor_slide.gd"

## The motor's native side: the tunables and input rows it hands GameSpice Sim, the answers it writes back, and the rest
## stamp that lets a settled walker skip its ground probe. Split out of [GSFpsMotor] for file size; it is the layer
## between that and gs_fps_motor_slide.gd, and nothing outside the motor names this script.


## The tick's tunables and the whole array, kept until [member tunables] or one of its values
## changes ([member GSFpsTunables.revision]): rebuilding them was a per-tick copy of about 75 values per player.
var _tun_cache := PackedFloat64Array()
var _tun_full_cache := PackedFloat64Array()
var _tun_for: GSFpsTunables = null
var _tun_rev := -1
## The [member max_speed_scale] the cached arrays hold (their max speed is the product).
var _tun_scale := 1.0


## Custom-mode ticks GameSpice Sim ran whole ([method GSFpsMoveMode._native_tail]), alone or in the batch.
var custom_native_ticks: int = 0
## The batch settings used by the native motor.
var _batch_type: Script = GSFpsMotorBatch
var batch_tun_custom := false


## The effects and tunables cached while the motor has no modifiers.
var _fill_clean := PackedFloat64Array()
## Buffer for a tick with modifiers.
var _fill_dirty := PackedFloat64Array()
var _fill_for: GSFpsTunables = null
var _fill_rev := -1
var _fill_buttons := -1
var _fill_load := NAN
var _fill_speed := 0.0
var _fill_scale := NAN
## Whether this motor's native state keeps a [code]run_states[/code] row's values 23..38 ([code]set_consts[/code], API 40):
## the row then says so with bit 4 of value 13 and the script writes them only when what decides them changed.
var _consts_native := false
## What the kept values were made from: the effect and tunable values, the speed and the surface's values.
var _consts_c := PackedFloat64Array()
var _consts_speed := NAN
var _consts_surface: GSFpsSurface = null
var _consts_scales := PackedFloat64Array([NAN, NAN, NAN, NAN])
var _consts_push := Vector3(NAN, NAN, NAN)


var _rest_ground_node: Node3D = null
var _rest_ground_xform := Transform3D.IDENTITY


## After a [constant BATCH_READY] answer: the native body and tunables of the row.
var batch_body: Object = null
var batch_tun := PackedFloat64Array()
## The clocks and cooldowns of the prepared tick left to GameSpice Sim's row (bit 0), the tick having begun on the ground
## (bit 1): a fourth meta value for [code]GSSimMotorBatch.run_rows[/code]. Every end but the batch's answer runs them before the tick resumes.
var batch_clocks: int = 0
## The row GameSpice Sim's batch keeps for this motor across ticks (API 49): its slot in [member batch_slot_owner]
## ([code]GSSimMotorBatch[/code]), -1 when none; [GSFpsMotorBatch] makes it and the motor gives it back when freed. The
## rest is what the slot was made or last sent with, and where the batch's answer left the player.
var batch_slot: int = -1
var batch_slot_owner: Object = null
var batch_slot_body: Object = null
var batch_slot_state: GSFpsState = null
var batch_slot_tun_for: GSFpsTunables = null
var batch_slot_tun_rev: int = -1
## The [member max_speed_scale] the slot's tunables were last sent with.
var batch_slot_tun_scale: float = 1.0
## Whether the slot's tunables were last sent with a custom mode's tail ([member batch_tun_custom]).
var batch_slot_tun_custom := false
## The batch's loop that last had this player moved after its tick ([method GSFpsMotorBatch.moved_after]).
var batch_moved_loop: int = -1000
var batch_slot_position := Vector3.ZERO
var batch_slot_velocity := Vector3.ZERO
## API 69. The player's row in GameSpice Sim's resident state table (a [code]GSSimPlayerState[/code] slot), -1 for none.
## Set it once: every resident row this motor gets is named by it ([method batch_slot_name]), so native code finds the
## player's motion from its state row with nothing sent per tick.
var batch_key: int = -1:
	set(value):
		if value != batch_key:
			batch_key = value
			batch_slot_name()


## Names the batch's row ([member batch_slot]) by [member batch_key]; nothing without a row or on a library without
## [code]GSSimMotorBatch.slot_key[/code].
func batch_slot_name() -> void:
	if batch_slot >= 0 and batch_slot_owner != null and batch_slot_owner.has_method(&"slot_key"):  # perf-lint: allow dynamic_call rare path: once per row made or renamed
		var _named: bool = batch_slot_owner.slot_key(batch_slot, batch_key)


func _notification(what: int) -> void:
	# A RefCounted cannot call its own methods while being deleted, so the slot goes back inline.
	if what == NOTIFICATION_PREDELETE and batch_slot >= 0 and batch_slot_owner != null:
		batch_slot_owner.slot_remove(batch_slot)
		if batch_slot_state != null:
			batch_slot_state.batch_sink = null


## The rest stamp [code]GSSimMotorBatch.run_states[/code] keeps natively (GameSpice Sim's [code]GSSimMotorState[/code], API 38),
## made at the first such row.
var _mstate: Object = null
## Whether the native stamp is current and whether its fields have been copied to the motor.
var _rest_native := false
var _rest_in_script := true
## Set by [GSFpsMotorBatch] before [method batch_prepare]: this row goes to [code]run_states[/code].
var batch_states := false
## Set by [GSFpsMotorBatch] before [method batch_prepare] (API 48): a [member batch_states] row may leave its crouch to
## GameSpice Sim (row bit [constant ROW_CROUCH]); the crouch is then run natively at the row's turn, or
## before the tick resumes on every other end.
var batch_crouch := false
## The row bit [method GSFpsHullBody.stand_bit] names, read by GameSpice Sim's roster walk for the rows it fills itself.
var batch_stand_hulls: int = GSFpsHullBody.stand_bit
## Set by [GSFpsMotorBatch] before [method batch_prepare] (API 62): a [member batch_states] row leaves its height to
## GameSpice Sim (row bit [constant ROW_FILL]), which takes it from the resident row's crouch fraction and answers the
## command's yaw, so the answer keeps the state's columns as they come.
var batch_fill := false
var _crouch_pending := false
## The row left opening and closing [member GSFpsMotor.body]'s tick to GameSpice Sim (row bit [constant ROW_BODY], API 75).
var _body_waits := false
## Set by the controller at its tick start (API 47): nothing but the motor
## has written the state since its end-of-tick snapshot, so a [code]run_states[/code] row may ask GameSpice Sim what the
## tick changed (row bit [constant ROW_EVENTS]). [method batch_prepare] adds what it knows: the clocks left to the row,
## the height unchanged by the crouch.
var batch_events_allowed := false
## What the batch said the tick changed, [constant EVENTS_KNOWN] and a bit per change ([constant EVENT_MODE],
## [constant EVENT_Y], [constant EVENT_SLIDE], [constant EVENT_WALL_RUN]); 0 when it was not asked. The controller reads
## it at its tick end and clears it.
var batch_events: int = 0
## Set by [GSFpsMotorBatch.add] (API 55): the resident row ([member batch_slot]) holds the state as the controller's
## tick started, for GameSpice Sim's event rows ([method GSFpsTickEvents.record_slot]). Cleared at each tick start.
var batch_before := false
const ROW_EVENTS := 8
const ROW_CROUCH := 16
const ROW_FILL := 32
## Row bit: GameSpice Sim opens and closes the row's body tick (its [code]row_body[/code], API 75).
const ROW_BODY := 64
const EVENTS_KNOWN := 64
const EVENT_MODE := 128
const EVENT_Y := 256
const EVENT_SLIDE := 512
const EVENT_WALL_RUN := 1024
## [member batch_events] as the controller's tick end took it for [method may_change].
var tick_events: int = 0
