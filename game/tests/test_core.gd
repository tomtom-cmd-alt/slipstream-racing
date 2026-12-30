extends RefCounted
## Unit tests for campaign logic, save system, input math and data contracts that do not
## depend on staged assets. A synthetic track spline exercises RaceManager lap logic.


func run(t) -> void:
	t.ok(
		Campaign.objective_met({"type": "win", "value": 1}, {"position": 1}),
		"win objective met at P1"
	)
	t.ok(
		not Campaign.objective_met({"type": "win", "value": 1}, {"position": 2}),
		"win objective not met at P2"
	)
	t.ok(Campaign.objective_met({"type": "podium", "value": 3}, {"position": 3}), "podium at P3")
	t.ok(
		Campaign.objective_met({"type": "beat_time", "value": 90.0}, {"best_lap": 85.0}),
		"beat_time met"
	)
	t.ok(
		not Campaign.objective_met({"type": "beat_time", "value": 90.0}, {"best_lap": 0.0}),
		"beat_time needs a lap"
	)
	t.ok(
		Campaign.objective_met({"type": "clean", "value": 4}, {"collisions": 4}),
		"clean ≤ 4 collisions"
	)
	t.ok(
		not Campaign.objective_met({"type": "clean", "value": 4}, {"collisions": 5}),
		"clean fails at 5"
	)
	t.ok(Campaign.objective_met({"type": "finish"}, {"finished": true}), "finish objective")
	t.ok(
		(
			Campaign.points_for(1) == 25
			and Campaign.points_for(10) == 1
			and Campaign.points_for(11) == 0
		),
		"points table"
	)

	# save system round trip (isolated profile in memory)
	SaveSystem.profile = SaveSystem.default_profile()
	SaveSystem.record_result("ev1", 2, 90.0, 1, 300.0, 25, "ch")
	SaveSystem.record_result("ev1", 1, 88.0, 2, 310.0, 18, "ch")
	var r: Dictionary = SaveSystem.event_result("ev1")
	t.ok(int(r["stars"]) == 2, "stars keep the maximum")
	t.ok(t.approxf(float(r["best_lap"]), 88.0, 0.001), "best lap keeps the minimum")
	t.ok(int(r["best_position"]) == 1, "best position keeps the minimum")
	t.ok(int(SaveSystem.profile["championship_points"]["ch"]) == 43, "points accumulate")
	t.ok(SaveSystem.stars_total() == 2, "stars total")
	SaveSystem.profile = SaveSystem.default_profile()

	# input math
	t.ok(InputManager.apply_deadzone(0.1, 0.15) == 0.0, "inside deadzone → 0")
	t.ok(
		t.approxf(InputManager.apply_deadzone(1.0, 0.15), 1.0, 0.0001), "full deflection stays 1.0"
	)
	t.ok(
		t.approxf(InputManager.apply_deadzone(-0.575, 0.15), -0.5, 0.001),
		"rescaled beyond deadzone"
	)
	t.ok(
		InputManager.glyph_name(InputManager.TYPE_PLAYSTATION, 0) == "cross",
		"PS south button is cross"
	)
	t.ok(
		InputManager.glyph_name(InputManager.TYPE_NINTENDO, 0) == "b", "Nintendo south button is B"
	)
	t.ok(InputManager.glyph_name(InputManager.TYPE_XBOX, 2) == "x", "Xbox west button is X")

	# race manager lap logic on a synthetic 400 m loop
	var track := Track.new()
	t.add_child(track)
	track.points = PackedVector3Array()
	var n := 200
	for i in n:
		var a := TAU * float(i) / float(n)
		track.points.append(Vector3(sin(a) * 63.66, 0, cos(a) * 63.66))
	track.count = n
	track.spacing = 2.0
	track.length_m = 400.0
	track.tangents.resize(n)
	track.lefts.resize(n)
	track.curvature.resize(n)
	track.banking_deg.resize(n)
	for i in n:
		var p := track.points[(i - 1 + n) % n]
		var q := track.points[(i + 1) % n]
		var tg := (q - p).normalized()
		track.tangents[i] = tg
		track.lefts[i] = Vector3(tg.z, 0, -tg.x)
		track.curvature[i] = 1.0 / 63.66
	t.ok(track.nearest_index(Vector3(0, 0, 70), 0) == 0, "nearest index on synthetic loop")
	t.ok(t.approxf(track.radius_ahead(0, 0.0, 2.0), 63.66, 0.5), "radius from curvature")
	t.ok(track.distance_between(195, 5) == 20.0, "wrapped distance between indices")

	var rm := RaceManager.new()
	t.add_child(rm)
	var car := Car.new()
	car.setup({"car_id": "t", "mass_kg": 1000, "wheel_radius_m": 0.3}, {})
	t.add_child(car)
	var e := RaceManager.Entrant.new()
	e.car = car
	e.driver = "T"
	e.is_player = true
	e.track = track
	car.global_position = track.points[0]
	var entrants: Array[RaceManager.Entrant] = [e]
	rm.setup(
		track,
		{
			"format": "circuit",
			"laps": 2,
			"event":
			{
				"id": "evx",
				"objectives":
				[{"type": "finish"}, {"type": "win", "value": 1}, {"type": "clean", "value": 0}]
			}
		},
		entrants
	)
	rm.state = "racing"
	var finished := {"res": []}  # lambdas capture by value, so capture a container
	rm.race_finished.connect(func(res): finished["res"] = res)
	# move the car around the loop twice, 4 m per tick, through the public manager tick
	var ticks := 0
	while finished["res"].is_empty() and ticks < 1000:
		var idx := (ticks * 2) % n
		car.global_position = track.points[idx]
		rm._physics_process(0.1)  # 4 m per 0.1 s = 40 m/s, driven synchronously
		ticks += 1
	t.ok(not finished["res"].is_empty(), "race finished after 2 laps")
	if not finished["res"].is_empty():
		var res: Dictionary = finished["res"][0]
		t.ok(int(res["laps"]) >= 2, "two laps counted")
		t.ok(int(res["stars"]) == 3, "finish + win + clean = 3 stars")
		t.ok(int(res["position"]) == 1, "single entrant is P1")
	t.ok(e.lap_times.size() == 2, "two lap times recorded (got %d)" % e.lap_times.size())
	rm.queue_free()
	car.queue_free()
	track.queue_free()
	SaveSystem.profile = SaveSystem.default_profile()

	# data contracts (skip when assets are not staged)
	if not t.assets_staged():
		t.skip("assets not staged — data contract checks skipped")
		return
	_check_data(t)


func _check_data(t) -> void:
	var classes: Dictionary = AssetDB.classes
	t.ok(classes.size() >= 3, "at least 3 car classes")
	for cls in classes.values():
		for key in [
			"gear_ratios", "final_drive", "redline_rpm", "friction_slip_road", "brake_force_total"
		]:
			t.ok(cls.has(key), "class has %s" % key)
	var presets: Dictionary = AssetDB.weather.get("presets", {})
	for id in ["clear", "overcast", "rain", "storm", "fog", "night"]:
		t.ok(presets.has(id), "weather preset %s" % id)
	var chs := Campaign.championships()
	t.ok(chs.size() >= 3, "3+ championships")
	var total := 0
	var formats := {}
	for ch in chs:
		t.ok(
			Campaign.is_championship_unlocked(ch) if int(ch.get("index", 0)) == 0 else true,
			"first championship unlocked"
		)
		for ev in ch.get("events", []):
			total += 1
			formats[String(ev.get("format", ""))] = true
			t.ok(
				AssetDB.track(String(ev.get("track", ""))).size() > 0,
				"event track exists: %s" % ev.get("track", "")
			)
			for o in ev.get("objectives", []):
				t.ok(
					(
						Campaign.objective_met(
							o,
							{
								"position": 1,
								"finished": true,
								"best_lap": 30.0,
								"collisions": 0,
								"laps_led": 5
							}
						)
						or o.get("type", "") in ["beat_time"]
					),
					"objective type known: %s" % o.get("type", "")
				)
	t.ok(total >= 24, "24+ events (got %d)" % total)
	for f in ["circuit", "sprint", "time_trial", "elimination", "endurance"]:
		t.ok(formats.has(f), "format present: %s" % f)
	var reverse := false
	for ch in chs:
		for ev in ch.get("events", []):
			if bool(ev.get("reverse_grid", false)):
				reverse = true
	t.ok(reverse, "reverse grid event present")
	var weather_set := {}
	for ch in chs:
		for ev in ch.get("events", []):
			weather_set[String(ev.get("weather", ""))] = true
	t.ok(
		weather_set.size() >= 4, "4+ weather presets used in campaign (got %d)" % weather_set.size()
	)
	t.ok(AssetDB.tracks.size() >= 8, "8+ tracks (got %d)" % AssetDB.tracks.size())
	for tr in AssetDB.tracks:
		var spline: Array = tr.get("spline", [])
		t.ok(spline.size() > 400, "%s spline ≥ 400 rows" % tr.get("id", ""))
		if spline.size() > 2:
			var a: Array = spline[0]
			var b: Array = spline[spline.size() - 1]
			t.ok(
				Vector3(a[0], a[1], a[2]).distance_to(Vector3(b[0], b[1], b[2])) < 2.5,
				"%s spline closed" % tr.get("id", "")
			)
			t.ok(a.size() == 7, "%s spline rows have 7 numbers" % tr.get("id", ""))
		t.ok(
			String(tr.get("attribution", "")).contains("OpenStreetMap"),
			"%s has OSM attribution" % tr.get("id", "")
		)
	t.ok(AssetDB.cars.size() >= 1, "at least one car spec")
	for c in AssetDB.cars:
		for key in [
			"car_id",
			"display_name",
			"class",
			"mass_kg",
			"power_hp",
			"torque_nm",
			"top_speed_kmh",
			"drivetrain",
			"wheelbase_m",
			"track_width_m",
			"wheel_radius_m",
			"body_size"
		]:
			t.ok(c.has(key), "car %s has %s" % [c.get("car_id", "?"), key])
