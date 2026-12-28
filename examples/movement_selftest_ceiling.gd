extends "res://examples/movement_selftest_physics.gd"

## The movement self-test's ceiling-edge section, split out so the physics file stays under the size gate.


## `[ceiling-slide-1]`: a ceiling's edge touched by the top of the capsule is not a wall.
## A sideways wall probe met the lip of a slab overhead with the capsule's top cap: the normal came back near level, so the ceiling
## counted as a wall, the wall slide held the fall and the player hung and slid along the ceiling. A wall reaching down beside the
## cylinder is still one. Both answers are the same in script and, with gs-sim's library, in the native full tick.
func _test_physics_ceiling_lip() -> void:
	_section("a ceiling's edge at head height is not a wall, physics body")
	var t := _wall_tunables()
	t.wall_slide_speed = 2.5
	var height := t.height_at(0.0)
	var feet := 3.0
	var cylinder_top := feet + height - t.radius
	# The lip 5 cm above the cylinder, the cap 5 cm off it sideways: inside wall_reach, outside the cylinder's band.
	var cap_gap := sqrt(t.radius * t.radius - 0.05 * 0.05)
	var cases := {
		"lip": [cylinder_top + 0.05, cylinder_top + 1.05],
		"wall": [feet - 1.0, cylinder_top + 1.05],
	}
	var results := {}
	for name: String in cases:
		var span: Array = cases[name]
		var world := Node3D.new()
		var slab := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(4.0, float(span[1]) - float(span[0]), 20.0)
		cs.shape = box
		slab.add_child(cs)
		slab.position = Vector3(2.0, (float(span[0]) + float(span[1])) * 0.5, 0.0)   # the face is x = 0
		world.add_child(slab)
		add_child(world)
		await get_tree().physics_frame
		await get_tree().physics_frame
		var body := GSFpsPhysicsBody.new()
		body.bind(world)
		var motor := GSFpsMotor.new(t, body)
		var s := GSFpsState.new()
		s.mode = GSFpsState.Mode.AIR
		s.position = Vector3(-cap_gap - 0.05, feet, 0.0)
		s.velocity = Vector3(0.0, -1.0, -3.0)
		s.time_since_grounded = 1.0
		# Forward down -Z and strafing right into the slab: a wall slide's input.
		motor.simulate(s, _command(1.0, 1.0, 0.0), STEP)
		results[name] = s
		world.queue_free()

	var lip: GSFpsState = results["lip"]
	var wall: GSFpsState = results["wall"]
	_check(lip.wall_normal == Vector3.ZERO,
		"a slab's lip beside the top cap is not taken for a wall", "wall_normal %s" % lip.wall_normal)
	_check(wall.wall_normal.x < -0.9,
		"a wall beside the cylinder still is", "wall_normal %s" % wall.wall_normal)
	_done()
