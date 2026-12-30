class_name RaceConfigBuilder
## Builds the RaceWorld configuration dictionary for campaign events, quick races and
## splitscreen sessions (see RaceWorld.gd for the schema).

const SCREEN_RESULTS := "res://ui/screens/Results.tscn"


static func _base() -> Dictionary:
	return {
		"track_id": "",
		"format": "circuit",
		"laps": 3,
		"time_limit_s": 0.0,
		"elimination_interval_s": 0.0,
		"reverse_grid": false,
		"grid_size": 8,
		"weather": "clear",
		"time_of_day": 14.0,
		"weather_schedule": [],
		"event": {},
		"players": [],
		"ai": [],
		"return_to": SCREEN_RESULTS,
		"music": "music_race_01"
	}


static func from_event(event: Dictionary, car_id: String) -> Dictionary:
	var cfg := _base()
	var ch := Campaign.championship_of_event(String(event.get("id", "")))
	cfg["event"] = event
	cfg["track_id"] = String(event.get("track", ""))
	cfg["format"] = String(event.get("format", "circuit"))
	cfg["laps"] = int(event.get("laps", 3))
	cfg["time_limit_s"] = float(event.get("time_limit_s", 0.0))
	cfg["elimination_interval_s"] = float(event.get("elimination_interval_s", 0.0))
	cfg["reverse_grid"] = bool(event.get("reverse_grid", false))
	cfg["grid_size"] = int(event.get("grid_size", 8))
	cfg["weather"] = String(event.get("weather", "clear"))
	var tod := float(event.get("time_of_day", 14.0))
	if tod <= 0.0:
		tod = float(AssetDB.weather.get("suggested_time_of_day", {}).get(cfg["weather"], 14.0))
	cfg["time_of_day"] = tod
	cfg["weather_schedule"] = event.get("weather_schedule", [])
	cfg["players"] = [
		{
			"car_id": car_id,
			"device": -1,
			"name": String(SaveSystem.profile.get("profile_name", "Player")),
			"use_keyboard": true,
			"player_index": 0
		}
	]
	var ai: Array = []
	var n := int(event.get("grid_size", 8)) - 1
	var rivals: Array = ch.get("rivals", [])
	for i in n:
		var r: Dictionary = (
			rivals[i % rivals.size()]
			if not rivals.is_empty()
			else {"name": "Rival %d" % (i + 1), "car_id": car_id, "skill": 0.7}
		)
		ai.append(
			{
				"car_id": String(r.get("car_id", car_id)),
				"name": String(r.get("name", "Rival")),
				"skill": float(r.get("skill", 0.7))
			}
		)
	cfg["ai"] = ai
	return cfg


static func quick(
	track_id: String,
	car_id: String,
	format: String,
	laps: int,
	weather: String,
	time_of_day: float,
	ai_count: int
) -> Dictionary:
	var cfg := _base()
	cfg["track_id"] = track_id
	cfg["format"] = format
	cfg["laps"] = laps
	cfg["weather"] = weather
	cfg["time_of_day"] = (
		time_of_day
		if time_of_day >= 0.0
		else float(AssetDB.weather.get("suggested_time_of_day", {}).get(weather, 14.0))
	)
	if format == "time_trial" or format == "endurance":
		cfg["laps"] = 0
		cfg["time_limit_s"] = 240.0 if format == "time_trial" else 600.0
	if format == "elimination":
		cfg["elimination_interval_s"] = 40.0
	cfg["players"] = [
		{
			"car_id": car_id,
			"device": _first_device(),
			"name": String(SaveSystem.profile.get("profile_name", "Player")),
			"use_keyboard": true,
			"player_index": 0
		}
	]
	cfg["ai"] = _default_ai(car_id, ai_count)
	cfg["grid_size"] = ai_count + 1
	return cfg


static func splitscreen(
	players: Array, track_id: String, laps: int, weather: String, time_of_day: float, ai_count: int
) -> Dictionary:
	var cfg := _base()
	cfg["track_id"] = track_id
	cfg["laps"] = laps
	cfg["weather"] = weather
	cfg["time_of_day"] = time_of_day
	cfg["players"] = players
	var car_id := String(players[0].get("car_id", ""))
	cfg["ai"] = _default_ai(car_id, ai_count)
	cfg["grid_size"] = players.size() + ai_count
	cfg["return_to"] = "res://ui/screens/SplitscreenSetup.tscn"
	return cfg


static func _default_ai(car_id: String, n: int) -> Array:
	var ai: Array = []
	var names := [
		"Lena Voss", "Marco Reinholt", "Aiko Tanabe", "Diego Salas", "Priya Nair", "Tomas Lindqvist"
	]
	var pool := AssetDB.cars
	for i in n:
		var cid := car_id
		if pool.size() > 1:
			cid = String(pool[(i + 1) % pool.size()].get("car_id", car_id))
		ai.append({"car_id": cid, "name": names[i % names.size()], "skill": 0.7 + 0.04 * (i % 3)})
	return ai


static func _first_device() -> int:
	var d := InputManager.connected_devices()
	return d[0] if not d.is_empty() else -1
