class_name GSFpsStats
extends RefCounted

## What a movement run looked like: jumps, strafes, sync, perfect hops, speed.
## Sync is the fraction of strafe ticks where the mouse turned the same way as the strafe key. Fed per simulated tick via [method observe], never per frame.
## Not part of [GSFpsState]: it is no input to the simulation.

## Ticks observed.
var ticks: int = 0

## Jumps that left the ground.
var jumps: int = 0

## Jumps taken on the tick the player landed, the definition of a perfect hop. Needs [member GSFpsState.ground_ticks].
var perfect_jumps: int = 0

## Jumps close enough to a landing to have been aiming for a perfect one; the denominator, so a standing jump does not halve the score.
var measured_jumps: int = 0

## How many ticks of the run were counted as a perfect-hop opportunity.
const PERFECT_WINDOW_TICKS := 10

## Direction changes on the strafe keys. The "strafes" a HUD shows.
var strafes: int = 0

## Ticks where a strafe key was held while airborne. The sync denominator.
var sync_measures: int = 0

## Of those, the ones where the view was turning the same way as the strafe.
var sync_hits: int = 0

## Highest horizontal speed reached, in m/s.
var max_speed: float = 0.0

## Highest speed at the moment of a jump, in m/s. What a bhop run is really about.
var max_jump_speed: float = 0.0

## Sum of horizontal speed per tick, for the average.
var _speed_sum: float = 0.0

## Which strafe key was held last, -1 left, 1 right, 0 neither.
var _last_strafe: int = 0

## Yaw on the previous tick, for the turn direction.
var _last_yaw: float = 0.0

var _had_yaw: bool = false

## Whether the player was on the ground on the previous tick.
var _was_grounded: bool = false

static var _native: RefCounted = GSNativeHooks.make(&"GSSimFpsControllerTick", "no movement statistics")


## Folds one simulated tick in. Call after [method GSFpsMotor.simulate]; a game's own class may use the previous command (null on the first tick).
func observe(
	state: GSFpsState,
	command: GSFpsCommand,
	_previous: GSFpsCommand,
	_delta: float
) -> void:
	_native.observe(self, state, command)


## Fraction of strafe ticks that were in sync, 0..1; 1 when nothing was measured, since not strafing is not strafing badly.
func sync() -> float:
	if sync_measures <= 0:
		return 1.0
	return float(sync_hits) / float(sync_measures)


## Fraction of hop-shaped jumps that were perfect, 0..1.
func perfect_ratio() -> float:
	if measured_jumps <= 0:
		return 0.0
	return float(perfect_jumps) / float(measured_jumps)


## Mean horizontal speed over every observed tick, in m/s.
func average_speed() -> float:
	if ticks <= 0:
		return 0.0
	return _speed_sum / float(ticks)


func reset() -> void:
	ticks = 0
	jumps = 0
	perfect_jumps = 0
	measured_jumps = 0
	strafes = 0
	sync_measures = 0
	sync_hits = 0
	max_speed = 0.0
	max_jump_speed = 0.0
	_speed_sum = 0.0
	_last_strafe = 0
	_last_yaw = 0.0
	_had_yaw = false
	_was_grounded = false


func copy_from(other: GSFpsStats) -> void:
	ticks = other.ticks
	jumps = other.jumps
	perfect_jumps = other.perfect_jumps
	measured_jumps = other.measured_jumps
	strafes = other.strafes
	sync_measures = other.sync_measures
	sync_hits = other.sync_hits
	max_speed = other.max_speed
	max_jump_speed = other.max_jump_speed
	_speed_sum = other._speed_sum
	_last_strafe = other._last_strafe
	_last_yaw = other._last_yaw
	_had_yaw = other._had_yaw
	_was_grounded = other._was_grounded


func duplicate_stats() -> GSFpsStats:
	var out := GSFpsStats.new()
	out.copy_from(self)
	return out


## The summary a record carries. Plain types only, so it survives JSON.
func to_dictionary() -> Dictionary:
	return {
		"jumps": jumps,
		"strafes": strafes,
		"sync": sync(),
		"perfect_jumps": perfect_jumps,
		"measured_jumps": measured_jumps,
		"avg_speed": average_speed(),
		"max_speed": max_speed,
		"max_jump_speed": max_jump_speed,
	}


func describe() -> Dictionary:
	return {
		"jumps": "%d (%d/%d perfect)" % [jumps, perfect_jumps, measured_jumps],
		"strafes": strafes,
		"sync": "%.1f%%" % (sync() * 100.0),
		"speed": "avg %.1f, max %.1f m/s" % [average_speed(), max_speed],
	}


func describe_lines() -> PackedStringArray:
	var out := PackedStringArray()
	var fields := describe()
	for key in fields:
		out.append("%-10s %s" % [key, str(fields[key])])
	return out


func _to_string() -> String:
	return "GSFpsStats(%d jumps, %.0f%% sync)" % [jumps, sync() * 100.0]
