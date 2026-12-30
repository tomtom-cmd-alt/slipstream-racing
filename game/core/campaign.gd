class_name Campaign
## Static helpers over game/data/campaign.json + SaveSystem: unlocks, objectives,
## points and standings. No state lives here; the profile is the single source of truth.


static func championships() -> Array:
	return AssetDB.campaign.get("championships", [])


static func championship(id: String) -> Dictionary:
	for c in championships():
		if String(c.get("id", "")) == id:
			return c
	return {}


static func events_of(championship_id: String) -> Array:
	return championship(championship_id).get("events", [])


static func event(event_id: String) -> Dictionary:
	for c in championships():
		for e in c.get("events", []):
			if String(e.get("id", "")) == event_id:
				return e
	return {}


static func championship_of_event(event_id: String) -> Dictionary:
	for c in championships():
		for e in c.get("events", []):
			if String(e.get("id", "")) == event_id:
				return c
	return {}


static func event_index(event_id: String) -> int:
	var ch := championship_of_event(event_id)
	var i := 0
	for e in ch.get("events", []):
		if String(e.get("id", "")) == event_id:
			return i
		i += 1
	return -1


static func is_championship_unlocked(ch: Dictionary) -> bool:
	var idx := -1
	var i := 0
	for c in championships():
		if String(c.get("id", "")) == String(ch.get("id", "")):
			idx = i
			break
		i += 1
	if idx <= 0:
		return true
	var prev: Dictionary = championships()[idx - 1]
	return (
		SaveSystem.stars_for_championship(String(prev.get("id", "")))
		>= int(prev.get("unlock_next_stars", 8))
	)


static func is_event_unlocked(event_id: String) -> bool:
	var ch := championship_of_event(event_id)
	if ch.is_empty() or not is_championship_unlocked(ch):
		return false
	var idx := event_index(event_id)
	if idx <= 0:
		return true
	var prev: Dictionary = ch["events"][idx - 1]
	return int(SaveSystem.event_result(String(prev.get("id", ""))).get("stars", 0)) >= 1


static func objective_met(obj: Dictionary, result: Dictionary) -> bool:
	var type := String(obj.get("type", ""))
	var value := float(obj.get("value", 0))
	match type:
		"finish":
			return bool(result.get("finished", false))
		"win":
			return int(result.get("position", 99)) <= int(value)
		"podium":
			return int(result.get("position", 99)) <= int(value)
		"top":
			return int(result.get("position", 99)) <= int(value)
		"fastest_lap":
			return bool(result.get("fastest_lap", false))
		"beat_time":
			return (
				float(result.get("best_lap", INF)) > 0.0
				and float(result.get("best_lap", INF)) <= value
			)
		"beat_race_time":
			return float(result.get("total_time", INF)) <= value
		"clean":
			return int(result.get("collisions", 0)) <= int(value)
		"no_offtrack":
			return int(result.get("offtrack_count", 0)) <= int(value)
		"speed_trap":
			return float(result.get("top_speed_ms", 0.0)) * 3.6 >= value
		"lead_laps":
			return int(result.get("laps_led", 0)) >= int(value)
		"stars":
			return int(result.get("stars", 0)) >= int(value)
	return false


static func stars_for(event: Dictionary, result: Dictionary) -> int:
	var n := 0
	for obj in event.get("objectives", []):
		if objective_met(obj, result):
			n += 1
	return n


static func reward_credits(event: Dictionary, stars: int) -> int:
	var base := int(event.get("reward_credits", 1000))
	return base * stars / 3 + (base / 3 if stars >= 3 else 0)


static func points_for(position: int) -> int:
	if position < 1 or position > SaveSystem.POINTS.size():
		return 0
	return SaveSystem.POINTS[position - 1]


## Full championship standings (AI rivals get synthetic per-round points seeded by their
## skill, the player gets real recorded points).
static func standings(championship_id: String) -> Array:
	var ch := championship(championship_id)
	var rows: Array = []
	var player_points := int(SaveSystem.profile["championship_points"].get(championship_id, 0))
	rows.append(
		{
			"name": SaveSystem.profile.get("profile_name", "Player"),
			"points": player_points,
			"is_player": true
		}
	)
	var events: Array = ch.get("events", [])
	var played := 0
	for e in events:
		if not SaveSystem.event_result(String(e.get("id", ""))).is_empty():
			played += 1
	var seed_val := hash(championship_id)
	for i in ch.get("rivals", []).size():
		var r: Dictionary = ch["rivals"][i]
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_val + i * 7919
		var pts := 0
		for _round in played:
			# skill ∈ [0.5, 1]: maps to an expected finishing position with noise
			var skill := clampf(float(r.get("skill", 0.7)), 0.3, 1.0)
			var expected := (1.0 - skill) * (float(ch.get("rivals", []).size()) + 1.0)
			var pos := clampi(
				int(round(expected + rng.randf_range(-3.0, 3.0))), 1, ch["rivals"].size() + 1
			)
			pts += points_for(pos)
		rows.append({"name": String(r.get("name", "Rival")), "points": pts, "is_player": false})
	rows.sort_custom(func(a, b): return int(a["points"]) > int(b["points"]))
	return rows
