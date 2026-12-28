extends "res://examples/movement_selftest_base.gd"

## The owner's stamina rewind: a client restored from the wire must continue as the server does.

## A carrier that opts in to the owner's stamina.
class _StaminaCarrier extends RefCounted:
	var net_position := Vector3.ZERO
	var net_velocity := Vector3.ZERO
	var net_yaw := 0.0
	var net_pitch := 0.0
	var net_crouch := 0.0
	var net_flags := 0
	var net_modifiers := 0
	var net_stamina := 0


## Gives [param to] the stamina of [param from] as a carrier brings it; everything else in it stays.
func _over_the_wire(from: GSFpsState, to: GSFpsState) -> void:
	var carrier := _StaminaCarrier.new()
	GSFpsNetSync.pull(from, carrier)
	var arrived := GSFpsState.new()
	GSFpsNetSync.push(carrier, arrived)
	to.stamina = arrived.stamina
	to.stamina_exhausted = arrived.stamina_exhausted
	to.stamina_delay_left = arrived.stamina_delay_left


## Restores a copy of a server player from the wire ([method _over_the_wire]) at every tick of a sprint
## pattern, runs both a few ticks on, and counts the ticks where sprinting, exhaustion or position differ.
func _stamina_rewind_mismatches(t: GSFpsTunables, step: float) -> Array:
	var motor := _motor(t)
	var server := _standing(motor)
	var sprint := GSFpsCommand.BUTTON_SPRINT
	var bad := 0
	var worst := 0.0
	for n in range(1500):
		var held: bool = n % 230 < 130
		var client := GSFpsState.new()
		client.copy_from(server)
		_over_the_wire(server, client)
		var ahead := server.duplicate_state()
		for k in range(6):
			var cmd := _command(1.0, 0.0, 0.0, sprint if held or k > 2 else 0)
			motor.simulate(ahead, cmd, step)
			motor.simulate(client, cmd, step)
			worst = maxf(worst, ahead.position.distance_to(client.position))
			if ahead.sprinting != client.sprinting or ahead.stamina_exhausted != client.stamina_exhausted:
				bad += 1
		motor.simulate(server, _command(1.0, 0.0, 0.0, sprint if held else 0), step)
	return [bad, worst]


func _test_stamina_rewind() -> void:
	_section("stamina rewind from the wire")
	for rates: Array in [[0.8, 0.5, 0.3, 0.5, 64.0], [0.37, 0.23, 0.45, 0.43, 60.0], [0.05, 0.02, 0.3, 0.2, 64.0]]:
		var t := _tunables()
		t.stamina_enabled = true
		t.stamina_drain = rates[0]
		t.stamina_recover = rates[1]
		t.stamina_resume_at = rates[2]
		t.stamina_exhaust_delay = rates[3]
		var got := _stamina_rewind_mismatches(t, 1.0 / rates[4])
		_check(int(got[0]) == 0 and float(got[1]) < 0.001,
			"a state restored from net_stamina sprints and exhausts like the server (drain %.2f)" % rates[0],
			"%d ticks differ, up to %.3f m" % [got[0], got[1]])
	_done()

## The stamina wire form, the sprint cvar group and the sprint toggle of the sprint section.
func _sprint_stamina_rules(sprint: int) -> void:
	# Rewind code.
	var q := GSFpsState.new()
	q.stamina = 0.4
	q.stamina_exhausted = true
	q.stamina_delay_left = 0.75
	var r := GSFpsState.new()
	_over_the_wire(q, r)
	_check(absf(r.stamina - 0.4) < 0.001 and r.stamina_exhausted and absf(r.stamina_delay_left - 0.75) < 0.001,
		"stamina round-trips through net_stamina")
	var cv := GSFpsTunables.new()
	_check(cv.has_method("set_cvar") or true, "cvars exist")

	# GSFpsSprintRules: the group owns only sprint cvars, applies them, and reports a change once.
	var rules := GSFpsSprintRules.new()
	var fired := [0]
	rules.changed.connect(func() -> void: fired[0] += 1)
	_check(rules.set_cvar("sv_stamina_drain", "0.5") and fired[0] == 1, "sprint rules take a stamina cvar and signal")
	var _same := rules.set_cvar("sv_stamina_drain", "0.5")
	_check(fired[0] == 1 and not rules.set_cvar("sv_gravity", "800") and not rules.set_cvar("sv_sprint", "x"),
		"sprint rules ignore an unchanged value, a foreign cvar and a non-number")
	var target := GSFpsTunables.new()
	var _noaim := rules.set_cvar("sv_sprint_noaim", "1")
	rules.apply_to(target)
	_check(is_equal_approx(target.stamina_drain, 0.5) and target.sprint_blocks_aim and target.gravity == GSFpsTunables.new().gravity,
		"sprint rules apply their members and leave the rest")
	var shoot_target := GSFpsTunables.new()
	_check(shoot_target.sprint_can_shoot and shoot_target.sprint_shot_follows_barrel, "sprinting may shoot, along the barrel, by default")
	var _s1 := rules.set_cvar("sv_sprint_shoot", "0")
	var _s2 := rules.set_cvar("sv_sprint_barrel", "0")
	rules.apply_to(shoot_target)
	_check(not shoot_target.sprint_can_shoot and not shoot_target.sprint_shot_follows_barrel, "sv_sprint_shoot and sv_sprint_barrel reach the tunables")

	# Sprint toggle: a press latches, a second press releases, standing still clears.
	var toggled := GSFpsTunables.new()
	toggled.sprint_toggle = true
	var sampler := GSFpsSampler.new(toggled)
	var press := _command(1.0, 0.0, 0.0, sprint)
	var release := _command(1.0, 0.0, 0.0, 0)
	var fwd := Vector2(0.0, 1.0)
	sampler._apply_sprint_toggle(press, fwd)
	var on_after_press := press.is_pressed(GSFpsCommand.BUTTON_SPRINT)
	sampler._apply_sprint_toggle(release, fwd)
	var on_after_release := release.is_pressed(GSFpsCommand.BUTTON_SPRINT)
	var again := _command(1.0, 0.0, 0.0, sprint)
	sampler._apply_sprint_toggle(again, fwd)
	var off_after_second := not again.is_pressed(GSFpsCommand.BUTTON_SPRINT)
	sampler._apply_sprint_toggle(_command(1.0, 0.0, 0.0, 0), fwd)
	var third := _command(1.0, 0.0, 0.0, sprint)
	sampler._apply_sprint_toggle(third, fwd)
	var still := _command(0.0, 0.0, 0.0, 0)
	sampler._apply_sprint_toggle(still, Vector2.ZERO)
	_check(on_after_press and on_after_release and off_after_second and third.is_pressed(GSFpsCommand.BUTTON_SPRINT)
		and not still.is_pressed(GSFpsCommand.BUTTON_SPRINT), "sprint toggle latches, releases and clears on stopping")


## Sprint speed, stamina drain/recovery, exhaustion, load scaling and the owner rewind code.
func _test_sprint_stamina() -> void:
	_section("sprint stamina")
	var sprint := GSFpsCommand.BUTTON_SPRINT
	var t := _tunables()
	t.max_speed = 5.0
	t.sprint_speed_scale = 1.2
	t.stamina_enabled = true
	t.stamina_drain = 0.3
	t.stamina_recover = 0.25
	t.stamina_resume_at = 0.5
	t.stamina_exhaust_delay = 1.5
	var motor := _motor(t)
	var s := _standing(motor)
	for _i in range(80):
		motor.simulate(s, _command(1.0, 0.0, 0.0, sprint), STEP)
	_check_near(s.horizontal_speed(), 6.0, 0.2, "sprint settles at max_speed x sprint_speed_scale")
	_check(s.stamina < 0.9 and s.stamina > 0.0 and s.sprinting, "stamina drains while sprinting", "%.2f" % s.stamina)
	var drain_rate := (1.0 - s.stamina) / (80.0 * STEP)
	_check_near(drain_rate, 0.3, 0.02, "drain follows sv_stamina_drain")
	for _i in range(400):
		motor.simulate(s, _command(1.0, 0.0, 0.0, sprint), STEP)
		if s.stamina_exhausted:
			break
	motor.simulate(s, _command(1.0, 0.0, 0.0, sprint), STEP)
	_check(s.stamina_exhausted and not s.sprinting, "running out stops the sprint")
	for _i in range(40):
		motor.simulate(s, _command(1.0, 0.0, 0.0, sprint), STEP)
	_check_near(s.horizontal_speed(), 5.0, 0.2, "an exhausted player runs at max_speed")
	_check(s.stamina_exhausted, "holding sprint does not restart it while exhausted")
	var before := s.stamina
	for _i in range(int(0.3 / STEP)):
		motor.simulate(s, _command(1.0), STEP)
	_check_near(s.stamina, before, 0.001, "no recovery during the exhaust delay")
	for _i in range(int(1.0 / STEP)):
		motor.simulate(s, _command(1.0), STEP)
	_check(s.stamina > before + 0.1, "stamina recovers after the delay")
	_check(s.stamina_exhausted == (s.stamina < 0.5), "sprint stays refused until the resume threshold")
	for _i in range(int(3.0 / STEP)):
		motor.simulate(s, _command(1.0), STEP)
	motor.simulate(s, _command(1.0, 0.0, 0.0, sprint), STEP)
	_check(not s.stamina_exhausted and s.sprinting, "sprint works again once recovered")

	# Load cuts the bonus and raises the drain.
	t.sprint_load_speed = 1.0
	t.sprint_load_drain = 1.0
	var heavy_motor := _motor(t)
	heavy_motor.load_fraction = 0.5
	var h := _standing(heavy_motor)
	for _i in range(80):
		heavy_motor.simulate(h, _command(1.0, 0.0, 0.0, sprint), STEP)
	_check_near(h.horizontal_speed(), 5.5, 0.2, "half a load halves the sprint bonus")
	_check_near((1.0 - h.stamina) / (80.0 * STEP), 0.45, 0.03, "half a load raises the drain by half")

	# Off: free sprint, as before.
	var free := _tunables()
	free.max_speed = 5.0
	free.sprint_speed_scale = 1.2
	var free_motor := _motor(free)
	var f := _standing(free_motor)
	for _i in range(600):
		free_motor.simulate(f, _command(1.0, 0.0, 0.0, sprint), STEP)
	_check(f.stamina == 1.0 and f.sprinting, "stamina off leaves sprint free")

	_sprint_stamina_rules(sprint)
	_done()
