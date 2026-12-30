extends RefCounted
## Automated campaign playthrough. Completes every event of every championship in
## sequence through the real RaceManager (lap logic, formats, elimination, time limits,
## objective evaluation, SaveSystem persistence) with cars moved kinematically along the
## real track splines, then asserts that the progression unlocked everything and that the
## profile holds a result for all 24+ events. Runs headless in a few seconds.


func run(t) -> void:
	if not t.assets_staged():
		t.skip("assets not staged — playthrough skipped")
		return
	SaveSystem.profile = SaveSystem.default_profile()
	var chs := Campaign.championships()
	var played := 0
	var formats_seen := {}
	for ch in chs:
		t.ok(
			Campaign.is_championship_unlocked(ch),
			"championship unlocked before its first event: %s" % ch.get("id")
		)
		for ev in ch.get("events", []):
			var eid := String(ev.get("id", ""))
			t.ok(Campaign.is_event_unlocked(eid), "event unlocked in sequence: %s" % eid)
			var res := _play_event(t, ev)
			t.ok(not res.is_empty(), "event produced results: %s" % eid)
			if res.is_empty():
				return
			var pr: Dictionary = res["player"]
			t.ok(
				(
					int(pr.get("position", 0)) >= 1
					and int(pr.get("position", 0)) <= int(ev.get("grid_size", 8))
				),
				"player classified: %s" % eid
			)
			t.ok(int(pr.get("stars", 0)) >= 1, "finish objective always yields a star: %s" % eid)
			t.ok(SaveSystem.event_result(eid).get("stars", 0) >= 1, "result persisted: %s" % eid)
			formats_seen[String(ev.get("format", ""))] = true
			played += 1
		t.ok(
			(
				Campaign.standings(String(ch.get("id", ""))).size()
				== int(ch.get("rivals", []).size()) + 1
			),
			"standings rows: %s" % ch.get("id")
		)
	t.ok(played >= 24, "played 24+ events (got %d)" % played)
	for f in ["circuit", "sprint", "time_trial", "elimination", "endurance"]:
		t.ok(formats_seen.has(f), "format exercised: %s" % f)
	t.ok(SaveSystem.stars_total() >= played, "every event earned at least one star")
	t.ok(int(SaveSystem.profile["credits"]) > 0, "credits awarded")
	for ch in chs:
		t.ok(
			Campaign.is_championship_unlocked(ch),
			"all championships unlocked after the playthrough: %s" % ch.get("id")
		)
	SaveSystem.profile = SaveSystem.default_profile()


func _make_car(t, cid: String) -> Car:
	var car := Car.new()
	car.setup(
		{
			"car_id": cid,
			"mass_kg": 1200.0,
			"wheel_radius_m": 0.33,
			"top_speed_kmh": 300.0,
			"drivetrain": "rwd",
			"grip": 1.0
		},
		AssetDB.classes.get("gt", {})
	)
	car.set_physics_process(false)  # kinematic in this test
	t.add_child(car)
	return car


func _play_event(t, ev: Dictionary) -> Dictionary:
	var track := Track.new()
	t.add_child(track)
	var path := "res://data/tracks/%s/track.json" % String(ev.get("track", ""))
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	track.load_data(data, String(ev.get("track", "")))
	var cfg := RaceConfigBuilder.from_event(
		ev,
		String(ev.get("car_options", ["x"])[0]) if not ev.get("car_options", []).is_empty() else "x"
	)
	var rm := RaceManager.new()
	t.add_child(rm)
	var entrants: Array[RaceManager.Entrant] = []
	var grid := int(ev.get("grid_size", 8))
	var player_car := _make_car(t, "player")
	player_car.global_position = track.points[0]
	var pe := RaceManager.Entrant.new()
	pe.car = player_car
	pe.driver = "Player"
	pe.car_id = "player"
	pe.is_player = true
	pe.track = track
	pe.grid_slot = 0
	entrants.append(pe)
	for i in grid - 1:
		var c := _make_car(t, "ai")
		c.global_position = track.points[(i + 1) * 3 % track.count]
		var e := RaceManager.Entrant.new()
		e.car = c
		e.driver = "AI%d" % i
		e.car_id = "ai"
		e.track = track
		e.grid_slot = i + 1
		entrants.append(e)
	rm.setup(track, cfg, entrants)
	rm.state = "racing"
	for e in entrants:
		e.lap_start = 0.0
		e.car.controls_enabled = true
	var got := {"res": []}
	rm.race_finished.connect(func(res): got["res"] = res)
	# kinematic motion along the real spline: player 40 m/s, rivals 30–37 m/s
	var dists: Array[float] = []
	for i in entrants.size():
		dists.append(0.0)
	var dt := 0.1
	var ticks := 0
	var max_ticks := (
		int(float(ev.get("time_limit_s", 0.0)) / dt) + 6000
		if float(ev.get("time_limit_s", 0.0)) > 0.0
		else 24000
	)
	var step_samples := 4  # 4 samples (≈8 m) per 0.1 s tick → 80 m/s kinematic
	while got["res"].is_empty() and ticks < max_ticks:
		for i in entrants.size():
			var speed := 1.0 if entrants[i].is_player else 0.78 + 0.03 * float(i % 5)
			dists[i] += step_samples * speed
			var idx := int(dists[i]) % track.count
			entrants[i].car.global_position = track.points[idx]
		rm._physics_process(dt)
		ticks += 1
		if entrants[0].finished and not got["res"].is_empty():
			break
	rm.queue_free()
	track.queue_free()
	for e in entrants:
		e.car.queue_free()
	if got["res"].is_empty():
		return {}
	var out := {"player": {}, "all": got["res"]}
	for r in got["res"]:
		if r.get("is_player", false):
			out["player"] = r
	# campaign persistence happens in RaceWorld._on_race_finished; replicate it here
	var pr: Dictionary = out["player"]
	SaveSystem.record_result(
		String(ev.get("id", "")),
		int(pr.get("stars", 0)),
		float(pr.get("best_lap", 0.0)),
		int(pr.get("position", 99)),
		float(pr.get("total_time", 0.0)),
		int(pr.get("points", 0)),
		String(Campaign.championship_of_event(String(ev.get("id", ""))).get("id", ""))
	)
	SaveSystem.add_credits(Campaign.reward_credits(ev, int(pr.get("stars", 0))))
	return out
