class_name GSFpsLiftCycle
extends RefCounted

## A lift car's timetable: rest at the bottom, rise, rest at the top, descend, and again. GameSpice Sim poses the car, carries its riders and opens its landings from these three numbers and the tick's time, so the server and a predicting client that agree on the tick agree on the car to the bit.

## Seconds the car waits at each stop.
var rest := 3.0
## Seconds a trip between the stops takes.
var travel := 3.0
## Offset in seconds, so two cars need not move together.
var phase := 0.0


func _init(p_rest: float = 3.0, p_travel: float = 3.0, p_phase: float = 0.0) -> void:
	rest = maxf(p_rest, 0.0)
	travel = maxf(p_travel, 0.01)
	phase = p_phase
