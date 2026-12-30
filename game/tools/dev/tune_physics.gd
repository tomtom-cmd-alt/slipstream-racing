extends RefCounted
# Tuning harness (development only). Not part of the acceptance suite; the runner executes
# it because it lives in tests/ — it only prints measurements.


func run(t) -> void:
	await _direct(t)
	await _accel(
		t,
		{"stiff": 80.0, "rest": 0.16, "travel": 0.12, "fric": 1.3},
		{"traction_control": false, "cd_a": 0.0, "downforce_coeff": 0.0}
	)
	await _accel(
		t,
		{"stiff": 80.0, "rest": 0.16, "travel": 0.12, "fric": 1.3},
		{"traction_control": false, "cd_a": 0.0, "downforce_coeff": 0.0, "steering_assist": 0.0}
	)


func _build(t, v: Dictionary, cls_extra: Dictionary = {}) -> Car:
	var floor_body := StaticBody3D.new()
	floor_body.set_meta("surface", "road")
	floor_body.collision_layer = 1
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4000, 1, 4000)
	cs.shape = box
	cs.position = Vector3(0, -0.5, 0)
	floor_body.add_child(cs)
	t.add_child(floor_body)
	var cls := {
		"redline_rpm": 8600.0,
		"idle_rpm": 950.0,
		"gear_ratios": [3.36, 2.29, 1.74, 1.41, 1.16, 0.98, 0.84],
		"final_drive": 3.58,
		"drivetrain_efficiency": 0.86,
		"traction_control": false,
		"abs": false,
		"cd_a": 0.78,
		"rolling_resistance": 16.0,
		"downforce_coeff": 1.9,
		"steer_max_deg_low": 34.0,
		"steer_max_deg_high": 7.5,
		"steer_high_speed_kmh": 270.0,
		"steering_assist": 1.0,
		"brake_force_total": 42000.0,
		"brake_bias_front": 0.63,
		"friction_slip_road": float(v.fric),
		"suspension_travel": float(v.travel),
		"wheel_rest_length": float(v.rest),
	}
	for k in cls_extra:
		cls[k] = cls_extra[k]
	var car := Car.new()
	(
		car
		. setup(
			{
				"car_id": "tune",
				"mass_kg": 1280.0,
				"wheel_radius_m": 0.34,
				"top_speed_kmh": 310.0,
				"drivetrain": "rwd",
				"grip": 1.0,
				"downforce": 1.0,
				"wheelbase_m": 2.65,
				"track_width_m": 1.62,
				"com_height_m": 0.42,
			},
			cls
		)
	)
	t.add_child(car)
	for i in 4:
		var w := VehicleWheel3D.new()
		w.wheel_radius = 0.34
		w.wheel_rest_length = float(v.rest)
		w.suspension_travel = float(v.travel)
		w.suspension_stiffness = float(v.stiff)
		w.suspension_max_force = 1280.0 * 9.81 * 4.0
		w.wheel_friction_slip = float(v.fric)
		w.wheel_roll_influence = 0.25
		w.use_as_steering = i < 2
		w.use_as_traction = i >= 2
		var settle := 9.81 / (4.0 * float(v.stiff))
		w.position = Vector3(
			-0.81 if i % 2 == 0 else 0.81, 0.34 + float(v.rest) - settle, -1.325 if i < 2 else 1.325
		)
		car.add_wheel(w)
		var ray := RayCast3D.new()
		ray.position = w.position
		ray.collision_mask = 7
		car.add_surface_ray(ray)
	var shape := CollisionShape3D.new()
	var hull := BoxShape3D.new()
	hull.size = Vector3(1.9, 1.0, 4.4)
	shape.shape = hull
	shape.position = Vector3(0, 0.75, 0)
	car.add_child(shape)
	car.place_on_track(Vector3(0, 0.3, 0), Vector3.FORWARD)
	return car


func _accel(t, v: Dictionary, cls_extra: Dictionary = {}) -> void:
	var car := _build(t, v, cls_extra)
	var scripted := Scripted.new()
	car.input = scripted
	car.controls_enabled = true
	var t100 := -1.0
	var max_speed := 0.0
	for frame in 1800:
		if frame == 1500:
			scripted.values = {"throttle": 1.0, "brake": 0.0, "steer": 0.3, "handbrake": false}
		await t.get_tree().physics_frame
		if frame > 120:
			max_speed = maxf(max_speed, absf(car.speed_ms))
			if absf(car.speed_ms) * 3.6 >= 100.0 and t100 < 0.0:
				t100 = frame / 120.0
		if frame % 120 == 0 and frame > 0 and frame <= 900:
			print(
				(
					"  t=%.0fs v=%.1f rpm=%.0f gear=%d engF=%.0f |v|=%.1f"
					% [
						frame / 120.0,
						absf(car.speed_ms),
						car.rpm,
						car.gear,
						car.engine_force_total,
						car.linear_velocity.length()
					]
				)
			)
	print(
		(
			"ACCEL %s %s → 0-100=%.1fs vmax=%.0f km/h dist=%.0f m flipped=%s"
			% [
				JSON.stringify(v),
				JSON.stringify(cls_extra),
				t100,
				max_speed * 3.6,
				car.global_position.length(),
				car.is_flipped()
			]
		)
	)
	car.queue_free()


class Scripted:
	extends RefCounted
	var values := {"throttle": 1.0, "brake": 0.0, "steer": 0.0, "handbrake": false}

	func read() -> Dictionary:
		return values


func _direct(t) -> void:
	# Bypasses Car's drivetrain: constant engine force straight from Godot's wheel API.
	var car := _build(t, {"stiff": 80.0, "rest": 0.16, "travel": 0.12, "fric": 1.3})
	car.set_physics_process(false)
	for i in 4:
		car.wheels[i].use_as_traction = i >= 2
	for frame in 900:
		car.wheels[2].engine_force = 6000.0
		car.wheels[3].engine_force = 6000.0
		await t.get_tree().physics_frame
		if frame % 120 == 0 and frame > 0:
			print(
				(
					"  DIRECT t=%.0fs v=%.1f a_avg=%.2f m/s2 skid=%.2f"
					% [
						frame / 120.0,
						absf(car.speed_ms),
						car.linear_velocity.length() / (frame / 120.0),
						1.0 - car.wheels[3].get_skidinfo()
					]
				)
			)
	print("DIRECT done")
	car.queue_free()
