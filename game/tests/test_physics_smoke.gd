extends RefCounted
## Real-physics smoke test: a VehicleBody3D car (no meshes, four VehicleWheel3D) driven by
## the AI controller along the real spline (flattened) on a flat collision floor. Asserts
## the drivetrain accelerates, the car follows the road for hundreds of metres, stays on
## its wheels and keeps the engine inside its RPM range. Runs in real time (~15 s).


func run(t) -> void:
	if not t.assets_staged():
		t.skip("assets not staged — physics smoke skipped")
		return
	var track := Track.new()
	t.add_child(track)
	var first: Dictionary = AssetDB.tracks[0]
	var path := "res://data/tracks/%s/track.json" % String(first.get("id", ""))
	track.load_data(
		JSON.parse_string(FileAccess.get_file_as_string(path)), String(first.get("id", ""))
	)
	for i in track.count:
		track.points[i].y = 0.0
	var floor_body := StaticBody3D.new()
	floor_body.set_meta("surface", "road")
	floor_body.collision_layer = 1
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()  # collision-only test floor (never rendered)
	box.size = Vector3(4000, 1, 4000)
	cs.shape = box
	cs.position = Vector3(0, -0.5, 0)
	floor_body.add_child(cs)
	t.add_child(floor_body)

	var spec := {
		"car_id": "physics_test",
		"mass_kg": 1250.0,
		"wheel_radius_m": 0.34,
		"top_speed_kmh": 300.0,
		"drivetrain": "rwd",
		"wheelbase_m": 2.6,
		"track_width_m": 1.6,
		"grip": 1.0,
		"downforce": 1.0
	}
	var car := Car.new()
	car.setup(spec, AssetDB.classes.get("gt", {}))
	t.add_child(car)
	for key in ["fl", "fr", "rl", "rr"]:
		var w := VehicleWheel3D.new()
		w.wheel_radius = 0.34
		w.wheel_mass = 20.0
		w.wheel_rest_length = 0.26
		w.suspension_travel = 0.16
		w.suspension_stiffness = 42.0
		w.suspension_max_force = 1250.0 * 9.81 * 8.0
		w.damping_compression = 2.6
		w.damping_relaxation = 3.4
		w.wheel_roll_influence = 0.25
		w.wheel_friction_slip = 2.5
		w.use_as_steering = key.begins_with("f")
		w.use_as_traction = not key.begins_with("f")
		w.position = Vector3(
			(
				-0.8
				if key.begins_with("f") and key.ends_with("l")
				else (0.8 if key.ends_with("r") else -0.8)
			),
			0.34 + 0.26 * 0.72,
			-1.3 if key.begins_with("f") else 1.3
		)
		car.add_wheel(w)
		var ray := RayCast3D.new()
		ray.position = w.position
		ray.collision_mask = 1 | 2 | 4
		car.add_surface_ray(ray)
	var shape := CollisionShape3D.new()
	var hull := BoxShape3D.new()  # collision-only chassis proxy for the test
	hull.size = Vector3(1.8, 1.0, 4.3)
	shape.shape = hull
	shape.position = Vector3(0, 0.7, 0)
	car.add_child(shape)
	car.place_on_track(track.points[0] + Vector3.UP * 0.05, track.tangent_at(0))
	var ai := AIInput.new(track, car, 0.8)
	car.input = ai
	car.controls_enabled = true
	var start := car.global_position
	var max_speed := 0.0
	var max_rpm := 0.0
	var flipped := false
	var ticks := 1800  # 15 s at 120 Hz
	var last_idx := 0
	var travelled := 0.0
	for i in ticks:
		await t.get_tree().physics_frame
		max_speed = maxf(max_speed, absf(car.speed_ms))
		max_rpm = maxf(max_rpm, car.rpm)
		flipped = flipped or car.is_flipped()
		var idx := track.nearest_index(car.global_position, last_idx)
		var d := track.distance_between(last_idx, idx)
		travelled += d if d < 50.0 else 0.0
		last_idx = idx
		if i % 120 == 0:
			print(
				(
					"  physics t=%.0fs speed=%.1f m/s rpm=%.0f gear=%d travelled=%.0f m surface=%s"
					% [i / 120.0, absf(car.speed_ms), car.rpm, car.gear, travelled, car.surface]
				)
			)
	t.ok(max_speed > 15.0, "car accelerates past 15 m/s (max %.1f)" % max_speed)
	t.ok(travelled > 150.0, "car followed the spline for > 150 m (%.0f)" % travelled)
	t.ok(not flipped, "car stayed on its wheels")
	t.ok(
		max_rpm < float(AssetDB.classes.get("gt", {}).get("redline_rpm", 8600.0)) * 1.08,
		"rpm stayed below redline (max %.0f)" % max_rpm
	)
	t.ok(car.global_position.distance_to(start) > 100.0, "car ended > 100 m from the start")
	car.queue_free()
	floor_body.queue_free()
	track.queue_free()
