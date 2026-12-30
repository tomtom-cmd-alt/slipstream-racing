extends Node
## SaveSystem — persistent profile: campaign progress, unlocks, stars, settings and
## controller bindings. Stored as JSON at user://profile.json; every write is atomic
## (write temp, then rename) so a crash never leaves a half-written profile.

const PATH := "user://profile.json"
const SAVE_VERSION := 1
const POINTS := [25, 18, 15, 12, 10, 8, 6, 4, 2, 1]

var profile: Dictionary = {}


func _ready() -> void:
	load_profile()


func default_profile() -> Dictionary:
	return {
		"version": SAVE_VERSION,
		"profile_name": "Player",
		"credits": 0,
		"events": {},
		"owned_cars": [],
		"championship_points": {},
		"settings": default_settings(),
	}


func default_settings() -> Dictionary:
	return {
		"fullscreen": false,
		"vsync": true,
		"quality": "high",
		"taa": true,
		"msaa": 2,
		"fxaa": true,
		"ssao": true,
		"ssil": true,
		"ssr": true,
		"sdfgi": true,
		"volumetric_fog": true,
		"bloom": true,
		"motion_blur": true,
		"dof": true,
		"chromatic": true,
		"film_grain": true,
		"vignette": true,
		"shadows": true,
		"master_volume": 1.0,
		"music_volume": 0.8,
		"sfx_volume": 1.0,
		"engine_volume": 1.0,
		"camera_shake": true,
		"hud_scale": 1.0,
		"units": "kmh",
		"splitscreen_layout_2": "2v",
		"trigger_curve": 1.5,
		"deadzones": {},
		"bindings": {},
	}


func load_profile() -> void:
	profile = default_profile()
	if FileAccess.file_exists(PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
		if parsed is Dictionary:
			_merge_profile(parsed)
	else:
		# Migrate from an older location if present.
		if FileAccess.file_exists("user://save.json"):
			var old: Variant = JSON.parse_string(FileAccess.get_file_as_string("user://save.json"))
			if old is Dictionary:
				_merge_profile(old)


func _merge_profile(data: Dictionary) -> void:
	var defaults := default_profile()
	for key in defaults.keys():
		if key == "settings":
			var s: Dictionary = defaults["settings"].duplicate(true)
			for k in data.get("settings", {}).keys():
				s[k] = data["settings"][k]
			profile["settings"] = s
		elif data.has(key):
			profile[key] = data[key]
		else:
			profile[key] = defaults[key]
	profile["version"] = SAVE_VERSION


func save() -> bool:
	var tmp := PATH + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_error("SaveSystem: cannot write %s (%s)" % [tmp, FileAccess.get_open_error()])
		return false
	f.store_string(JSON.stringify(profile, "  "))
	f.close()
	return (
		DirAccess.rename_absolute(
			ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(PATH)
		)
		== OK
	)


func settings() -> Dictionary:
	return profile["settings"]


func set_setting(key: String, value: Variant) -> void:
	profile["settings"][key] = value
	save()


# --- campaign -------------------------------------------------------------------


func event_result(event_id: String) -> Dictionary:
	return profile["events"].get(event_id, {})


func record_result(
	event_id: String,
	stars: int,
	best_lap: float,
	position: int,
	total_time: float,
	points: int,
	championship_id: String
) -> void:
	var prev: Dictionary = profile["events"].get(event_id, {})
	var rec := {
		"stars": maxi(stars, int(prev.get("stars", 0))),
		"best_lap":
		(
			best_lap
			if best_lap <= 0.0 or not prev.has("best_lap")
			else minf(best_lap, float(prev.get("best_lap", INF)))
		),
		"best_position": mini(position, int(prev.get("best_position", 99))),
		"best_total_time":
		(
			total_time
			if not prev.has("best_total_time")
			else minf(total_time, float(prev.get("best_total_time", INF)))
		),
		"plays": int(prev.get("plays", 0)) + 1,
	}
	if prev.is_empty():
		rec["best_lap"] = best_lap
		rec["best_position"] = position
		rec["best_total_time"] = total_time
	profile["events"][event_id] = rec
	var pts: Dictionary = profile["championship_points"]
	pts[championship_id] = int(pts.get(championship_id, 0)) + points
	save()


func stars_total() -> int:
	var n := 0
	for r in profile["events"].values():
		n += int(r.get("stars", 0))
	return n


func stars_for_championship(championship_id: String) -> int:
	var n := 0
	for event in Campaign.events_of(championship_id):
		n += int(event_result(String(event.get("id", ""))).get("stars", 0))
	return n


func add_credits(amount: int) -> void:
	profile["credits"] = int(profile["credits"]) + amount
	save()


func own_car(car_id: String) -> void:
	if not profile["owned_cars"].has(car_id):
		profile["owned_cars"].append(car_id)
		save()


func is_car_owned(car_id: String) -> bool:
	var spec: Dictionary = AssetDB.car(car_id)
	var unlock: Dictionary = spec.get("unlock", {"type": "default"})
	match String(unlock.get("type", "default")):
		"default":
			return true
		"stars":
			return stars_total() >= int(unlock.get("value", 0)) or profile["owned_cars"].has(car_id)
		"credits":
			return profile["owned_cars"].has(car_id)
	return false


func reset_profile() -> void:
	profile = default_profile()
	save()
