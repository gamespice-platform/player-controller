class_name GSFpsNetSync
extends RefCounted

## What a networked player has to replicate, and how to get it in and out of a [GSFpsState].
## GameSpice Net is not a dependency and is not imported here: a script that mentions a missing `class_name` fails to parse, so the thin `GSNetBehaviour` that joins the two lives in the host game.
##
## [codeblock]
## class_name PlayerNet extends GSNetBehaviour
##
## @export var controller: GSFpsController
##
## var net_position: Vector3
## var net_velocity: Vector3
## var net_yaw: float
## var net_pitch: float
## var net_crouch: float
## var net_flags: int
## var net_modifiers: int
##
## func _register_net_vars() -> void:
##     for spec in GSFpsNetSync.state_specs():
##         var declaration := replicate(spec.property, GSNetVar.Type[spec.type])
##         if spec.bits > 0:
##             declaration.bits(spec.bits)
##         if spec.interpolated:
##             declaration.interpolated()
##
## func _net_apply_input(input: GSNetInput, _tick: int) -> void:
##     controller.apply_command((input as PlayerInput).command)
##
## func _net_simulate(tick: int, delta: float) -> void:
##     controller.simulate_tick(tick, delta)
##     GSFpsNetSync.pull(controller.state, self)
##
## func _net_state_applied(_tick: int) -> void:
##     GSFpsNetSync.push(self, controller.state)
## [/codeblock]
##
## The full worked example is in docs/networking.md.

## Bits the movement mode occupies in the packed flags. See [method pack_flags].
## Wide enough for [constant GSFpsState.MAX_MODES]: the id travels, so a mode that did not fit would arrive as a different one.
const MODE_BITS := 4
const MODE_MASK := (1 << MODE_BITS) - 1

## Crouch is held, in the bit above the mode.
const FLAG_CROUCH_HELD := 1 << MODE_BITS

## The slide and launch timers, packed above the crouch bit, in sixty-fourths of a second.
## Replicated, unlike the jump timers: a rewind keeps the client's current cooldown, so a snapshot from before a predicted launch replayed the press with the cooldown running and refused it (3.2 m of drift measured).
## In the flags word, not a new property, so no game's net behaviour needs a new var.
const TIMER_SCALE := 64.0

## The highest tick rate whose ticks are the wire's unit: 125 codes of the wall-run field are 1.89 s at 66 Hz.
const EXACT_RATE_LIMIT := 66

## The scale in use: the tick rate up to [constant EXACT_RATE_LIMIT], so a timer counted a tick at a time round-trips exactly (the client rewinds to a decoded value and must land where the server is), and [constant TIMER_SCALE] above it, where the 7-bit fields could not hold their documented range. Set by [method set_tick_rate] (the simulator and the controller do), one value per process.
static var timer_scale: float = TIMER_SCALE
const LAUNCH_BITS := 12
const SLIDE_BITS := 7
const SLIDE_COOLDOWN_BITS := 7

## A slide_time of this many sixty-fourths means "not sliding".
const NOT_SLIDING := (1 << SLIDE_BITS) - 1

const LAUNCH_SHIFT := MODE_BITS + 1
const SLIDE_SHIFT := LAUNCH_SHIFT + LAUNCH_BITS
const SLIDE_COOLDOWN_SHIFT := SLIDE_SHIFT + SLIDE_BITS

## The buttons of the command the snapshot's tick applied, which every press is detected against ([member GSFpsState.previous_buttons]).
## Without it a rewind kept the current held buttons and the replayed press saw no edge.
const BUTTONS_SHIFT := SLIDE_COOLDOWN_SHIFT + SLIDE_COOLDOWN_BITS

## The dash's cooldown, the launch's reason and width.
const DASH_BITS := 12
const DASH_SHIFT := BUTTONS_SHIFT + GSFpsCommand.BUTTON_BITS

## The wall run and wall jump, the last fields in the word, so an older encoding reads as "not running, no wall jumps".
## The run field is one number: 0 ready, 1 spent this airborne stretch ([member GSFpsState.wall_run_spent]), 2 and up a run in progress (sixty-fourths plus two); 125 is the longest it holds ([constant GSFpsTunables.WALL_RUN_TIME_LIMIT]).
## The heading names the wall the per-wall counter counts, in eighths of a turn. The two jump counters share three bits: only seven pairs can occur, (0,0) (1,1) (2,1) (2,2) (3,1) (3,2) (3,3).
const WALL_RUN_BITS := 7
const WALL_RUN_READY := 0
const WALL_RUN_SPENT := 1
const WALL_RUN_FIRST_TIME := 2
const WALL_JUMP_COUNT_BITS := 3
const WALL_HEADING_BITS := 3

const WALL_RUN_SHIFT := DASH_SHIFT + DASH_BITS
const WALL_JUMP_COUNT_SHIFT := WALL_RUN_SHIFT + WALL_RUN_BITS
const WALL_HEADING_SHIFT := WALL_JUMP_COUNT_SHIFT + WALL_JUMP_COUNT_BITS

## 64: the word is full. GameSpice Net's UINT takes up to 64 bits, and the top field's high
## bit makes the int negative in GDScript, which every read here masks off. A field
## after this one needs a second property, not a wider word.
const FLAG_BITS := WALL_HEADING_SHIFT + WALL_HEADING_BITS

## Most modifiers a motor can register, and the width of the replicated mask (GameSpice Net's UINT takes up to 64).
const MODIFIER_BITS := 48


## What a networked player replicates.
## Types are named, not referenced, so this file never mentions [code]GSNetVar[/code]; a bridge resolves them with [code]GSNetVar.Type[spec.type][/code].
## Velocity is not redundant: it lets a receiver curve the path, extrapolate a late packet and place a late joiner without a stutter.
static func state_specs() -> Array[Dictionary]:
	return [
		{
			"property": &"net_position",
			"type": "VECTOR3_POSITION",
			"bits": 0,
			"interpolated": true,
			"source": "position",
		},
		{
			"property": &"net_velocity",
			"type": "VECTOR3_VELOCITY",
			"bits": 0,
			"interpolated": false,
			"source": "velocity",
		},
		{
			# 12 bits over 360° is about 0.09°, the same precision the command
			# carries. Replicating the view more precisely than it was sent is
			# paying for accuracy that was never there.
			"property": &"net_yaw",
			"type": "ANGLE",
			"bits": 12,
			"interpolated": true,
			"source": "yaw",
		},
		{
			"property": &"net_pitch",
			"type": "ANGLE",
			"bits": 9,
			"interpolated": true,
			"source": "pitch",
		},
		{
			# 6 bits over 0..1 is ~1.5% of the stand-to-crouch travel, well below
			# what is visible on a transition that takes a tenth of a second.
			"property": &"net_crouch",
			"type": "FLOAT_RANGE",
			"bits": 6,
			"interpolated": true,
			"source": "crouch_fraction",
		},
		{
			"property": &"net_flags",
			"type": "UINT",
			"bits": FLAG_BITS,
			"interpolated": false,
			"source": "flags",
		},
		{
			# A mask of active modifier indices: the definitions are configuration both machines hold, so only membership travels.
			# The expiry tick does not travel, so the client may hold a modifier up to one snapshot interval (50 ms at the default rate) past its end; the effect while active is predicted exactly.
			"property": &"net_modifiers",
			"type": "UINT",
			"bits": MODIFIER_BITS,
			"interpolated": false,
			"source": "modifiers",
		},
	]


## Bits one full state update costs, before GameSpice Net's own framing.
static func estimated_state_bits() -> int:
	# position 3x16 + velocity 3x12 + yaw 12 + pitch 9 + crouch 6 + flags (mode, crouch,
	# the slide, launch and dash timers, buttons, the wall run and wall jumps) + modifiers
	return 48 + 36 + 12 + 9 + 6 + FLAG_BITS + MODIFIER_BITS


# native-twin: GSSimFpsNetPack.flags
static func pack_flags(state: GSFpsState) -> int:
	var pack := packer()
	return pack.flags(state, timer_scale) if pack else 0


## Derives [member timer_scale] from the simulation's tick rate. Both ends must run the same rate.
static func set_tick_rate(rate: int) -> void:
	timer_scale = float(maxi(rate, 1)) if rate <= EXACT_RATE_LIMIT else TIMER_SCALE


# native-twin: GSSimFpsNetPack.set_flags
static func unpack_flags(state: GSFpsState, flags: int) -> void:
	var pack := packer()
	if pack: pack.set_flags(state, flags, timer_scale)


## The active modifier set as a bit per registered index.
# native-twin: GSSimFpsNetPack.modifiers
static func pack_modifiers(state: GSFpsState) -> int:
	var pack := packer()
	return pack.modifiers(state) if pack else 0


## Rebuilds the active set from a mask, preserving order.
## Expiries come back as "until removed" because they were not sent; see [code]net_modifiers[/code] in [method state_specs].
# native-twin: GSSimFpsNetPack.set_modifiers
static func unpack_modifiers(state: GSFpsState, mask: int) -> void:
	var pack := packer()
	if pack: pack.set_modifiers(state, mask)


## Copies a state onto a replicating object, ready to be sent.
## [param target] is a [Variant] because it is a [code]GSNetBehaviour[/code] in practice and this file cannot name it.
# native-twin: GSSimFpsNetPack.pull_state
static func pull(state: GSFpsState, target: Variant) -> void:
	var pack := packer()
	if pack: pack.pull_state(state, target, timer_scale)


## gs-sim's packer, made on first use; null without the library, and then nothing is packed or restored.
static var _packer: Object = null
static var _packer_tried := false


# perf-lint: allow singleton_lookup one class lookup in the process, on the first call
static func packer() -> Object:
	if not _packer_tried:
		_packer_tried = true
		if ClassDB.class_exists(&"GSSimFpsNetPack"):
			_packer = ClassDB.instantiate(&"GSSimFpsNetPack")
	return _packer


## The jump timers (coyote, jump buffer, cooldown) in 1/7680 s, which is a whole number of
## codes per tick at 20 to 128 Hz. Code 0 is "longer than the field holds" (restored as 1000 s).
const JUMP_TIMER_SCALE := 7680.0
const JUMP_TIMER_BITS := 14
const TIMERS_BITS := 4 * JUMP_TIMER_BITS


## The owner-only property a predicting client rewinds the jump timers from. Opt in by
## declaring [code]var net_timers: int[/code] and replicating these; [method pull] and
## [method push] then carry it. See docs/networking.md, "The jump timers".
static func rewind_specs() -> Array[Dictionary]:
	return [{"property": &"net_timers", "type": "UINT", "bits": TIMERS_BITS,
		"interpolated": false, "owner_only": true, "source": "jump timers"}]


## Owner-only stamina for a predicting client's rewind: opt in with [code]var net_stamina: int[/code]
## and replicate [method stamina_specs]. 14 bits of stamina, 1 exhausted, 13 of the refill delay (1/2048 s).
## Coarser steps made a rewound client decide a sprint or an exhaustion a tick away from the server.
const STAMINA_BITS := 28


static func stamina_specs() -> Array[Dictionary]:
	return [{"property": &"net_stamina", "type": "UINT", "bits": STAMINA_BITS,
		"interpolated": false, "owner_only": true, "source": "stamina"}]


## Puts the state's stamina on the wire grid, so a state rewound from net_stamina is identical to the
## server's rather than close, which flips a sprint or exhaustion at the boundary.
# native-twin: GSSimFpsNetPack.snap_stamina
static func snap_stamina(state: GSFpsState) -> void:
	var pack := packer()
	if pack: pack.snap_stamina(state)


# native-twin: GSSimFpsNetPack.timers
static func pack_timers(state: GSFpsState) -> int:
	var pack := packer()
	return pack.timers(state) if pack else 0


# native-twin: GSSimFpsNetPack.set_timers
static func unpack_timers(state: GSFpsState, code: int) -> void:
	var pack := packer()
	if pack: pack.set_timers(state, code)


## The slide time, the slide cooldown and the wall-run time in 1/7680 s, 14 bits each (up to 2.13 s), for a game that runs above [constant EXACT_RATE_LIMIT], where the coarse fields of net_flags are in sixty-fourths and a rewind lands up to half a code off. Opt in with [code]var net_timers2: int[/code] and replicate [method rewind_specs2]; [method pull] writes it and [method push] prefers it over the flags fields. Slide time: 0 not sliding, n+1 else. Wall run: 0 ready, 1 spent, n+2 running.
const TIMERS2_BITS := 3 * JUMP_TIMER_BITS


static func rewind_specs2() -> Array[Dictionary]:
	return [{"property": &"net_timers2", "type": "UINT", "bits": TIMERS2_BITS,
		"interpolated": false, "owner_only": true, "source": "slide and wall-run timers"}]


# native-twin: GSSimFpsNetPack.timers2
static func pack_timers2(state: GSFpsState) -> int:
	var pack := packer()
	return pack.timers2(state) if pack else 0


# native-twin: GSSimFpsNetPack.set_timers2
static func unpack_timers2(state: GSFpsState, code: int) -> void:
	var pack := packer()
	if pack: pack.set_timers2(state, code)


## Copies received values back into a state; on a predicting client this is the rewind half of reconciliation.
## Everything the simulation reads must be restored here, or the replay starts from a state the server never computed.
# native-twin: GSSimFpsNetPack.push_state
static func push(source: Variant, state: GSFpsState) -> void:
	var pack := packer()
	if pack: pack.push_state(source, state, timer_scale)


## The column half of [method push]: [param position], [param velocity] and [param yaw] written, [param flags]
## unpacked ([method unpack_flags]), then [param timers2] when it is not negative ([method unpack_timers2], which
## overrides the coarse slide and wall-run fields), then [param exact] when it is an [constant EXACT_FLOATS] long
## record ([method push_exact], which overrides the quantised position, velocity and timers). One native call
## writes the columns. A carrier with its own push (Fatal Contact's) calls this for the same writes.
# native-twin: GSSimFpsNetPack.push_columns
static func push_core(state: GSFpsState, position: Vector3, velocity: Vector3, yaw: float, flags: int,
		timers2: int = -1, exact: PackedFloat32Array = PackedFloat32Array()) -> void:
	var pack := packer()
	if pack: pack.push_columns(state, position, velocity, yaw, flags, timers2, timer_scale, exact)


## Floats in an exact movement record: position (3), velocity (3), crouch fraction, time since grounded, time
## since jump, time since jump pressed, wall-run cooldown, stamina, stamina exhausted (above 0.5), stamina delay.
## A carrier that sends its owner an unquantised copy to rewind from (Fatal Contact's [code]net_exact[/code])
## lays it out this way.
const EXACT_FLOATS := 14

## The record with two more floats (API 58): slide time (-1 not sliding) and wall-run time (-1 not running), after the first fourteen. Both are counted a tick at a time, and at a tick rate that does not divide 7680 (66 Hz is 116.36 codes a tick) the 1/7680 s codes of net_timers2 round them: a client that rewound to the code replayed a wall run half a code off the server, and every run raised a one-code net_timers2 mismatch and a correction. A [constant EXACT_FLOATS] record is still accepted and leaves both timers to net_timers2.
const EXACT_FLOATS_TIMED := 16


## A [constant EXACT_FLOATS_TIMED] record of [param state]: what [method push_exact] writes back. The server and the predicting client both go on from [code]push_exact(state, pack_exact(state))[/code], as a rewind does, so a replay and the server count the same float32 timers.
# native-twin: GSSimFpsNetPack.exact
static func pack_exact(state: GSFpsState) -> PackedFloat32Array:
	var pack := packer()
	return pack.exact(state) if pack else PackedFloat32Array()


## Writes an exact movement record ([constant EXACT_FLOATS] or [constant EXACT_FLOATS_TIMED] long) over [param state]; false, writing nothing,
## for a record of another length.
# native-twin: GSSimFpsNetPack.set_exact
static func push_exact(state: GSFpsState, exact: PackedFloat32Array) -> bool:
	var pack := packer()
	return pack != null and pack.set_exact(state, exact)


## Whether two peers will simulate the same way.
## Call it at connect time: differing tunables show up as small constant corrections, indistinguishable from packet loss.
static func agrees(mine: GSFpsTunables, theirs_fingerprint: String) -> bool:
	return mine != null and mine.fingerprint() == theirs_fingerprint


## Explains a fingerprint mismatch by naming the properties that differ.
static func differences(
	mine: GSFpsTunables,
	theirs: GSFpsTunables
) -> PackedStringArray:
	var out := PackedStringArray()

	if mine == null or theirs == null:
		out.append("one side has no tunables at all")
		return out

	for key in mine.config_keys():
		if key.begins_with("mouse_") or key == "invert_look_y":
			continue

		var a: Variant = mine.get(key)
		var b: Variant = theirs.get(key)

		if a != b:
			out.append("%s: mine %s, theirs %s" % [key, str(a), str(b)])

	return out
