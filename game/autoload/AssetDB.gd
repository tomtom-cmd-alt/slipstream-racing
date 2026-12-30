extends Node
## AssetDB — read-only access to the game-facing data generated from the asset manifest
## (game/data/cars.json, props.json, audio.json) and the generated tracks.

var cars: Array = []
var props: Dictionary = {}
var audio: Dictionary = {}
var tracks: Array = []
var weather: Dictionary = {}
var campaign: Dictionary = {}
var classes: Dictionary = {}
var credits: Dictionary = {}

var _cars_by_id: Dictionary = {}


func _ready() -> void:
	cars = _load_json("res://data/cars.json", [])
	for c in cars:
		_cars_by_id[c.get("car_id", c.get("id", ""))] = c
	props = _load_json("res://data/props.json", {})
	audio = _load_json("res://data/audio.json", {})
	weather = _load_json("res://data/weather_presets.json", {})
	campaign = _load_json("res://data/campaign.json", {})
	classes = _load_json("res://data/car_classes.json", {})
	for k in classes.keys():
		if String(k).begins_with("_"):
			classes.erase(k)
	credits = _load_json("res://data/credits.json", {})
	_load_tracks()


func _load_json(path: String, fallback: Variant) -> Variant:
	if not FileAccess.file_exists(path):
		push_warning("AssetDB: missing %s" % path)
		return fallback
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed == null:
		push_warning("AssetDB: could not parse %s" % path)
		return fallback
	return parsed


func _load_tracks() -> void:
	tracks = []
	var index: Variant = _load_json("res://data/tracks_index.json", [])
	if index is Array and not index.is_empty():
		for id in index:
			var t: Variant = _load_json("res://data/tracks/%s/track.json" % id, null)
			if t is Dictionary:
				tracks.append(t)
		return
	var dir := DirAccess.open("res://data/tracks")
	if dir == null:
		return
	for d in dir.get_directories():
		var t: Variant = _load_json("res://data/tracks/%s/track.json" % d, null)
		if t is Dictionary:
			tracks.append(t)
	tracks.sort_custom(func(a, b): return String(a.get("id", "")) < String(b.get("id", "")))


func car(id: String) -> Dictionary:
	return _cars_by_id.get(id, {})


func cars_in(cls: String) -> Array:
	var out: Array = []
	for c in cars:
		if String(c.get("class", "")) == cls:
			out.append(c)
	return out


func track(id: String) -> Dictionary:
	for t in tracks:
		if String(t.get("id", "")) == id:
			return t
	return {}


func prop(id: String) -> Dictionary:
	return props.get(id, {})


func weather_preset(id: String) -> Dictionary:
	return weather.get("presets", {}).get(id, {})
