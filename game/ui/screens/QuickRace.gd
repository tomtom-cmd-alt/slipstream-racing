extends MenuScreen
## Quick race: track, car, format, laps, weather and time of day pickers → start.

var _track := 0
var _car := 0
var _format := 0
var _laps := 3
var _weather := 0
var _tod := 14.0
var _ai := 7
var _labels: Dictionary = {}
var _formats := ["circuit", "sprint", "time_trial", "elimination", "endurance"]
var _weathers := ["clear", "overcast", "rain", "storm", "fog", "goldenhour", "night"]


func _on_ready() -> void:
	set_title("QUICK RACE")
	back_target = "res://ui/screens/MainMenu.tscn"
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 24)
	grid.add_theme_constant_override("v_separation", 10)
	content.add_child(grid)
	for key in ["TRACK", "CAR", "FORMAT", "LAPS", "WEATHER", "TIME OF DAY", "AI CARS"]:
		var l := Label.new()
		l.text = key
		grid.add_child(l)
		var v := Label.new()
		v.theme_type_variation = "BoldLabel"
		v.custom_minimum_size = Vector2(420, 0)
		grid.add_child(v)
		_labels[key] = v
		grid.add_child(_make_hint(JOY_BUTTON_DPAD_LEFT, "◀ ▶ change"))
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(spacer)
	add_button("START RACE", _start)
	_refresh()
	AudioDirector.play_music("music_menu_01")


func _refresh() -> void:
	if AssetDB.tracks.is_empty() or AssetDB.cars.is_empty():
		return
	_track = _track % AssetDB.tracks.size()
	_car = _car % AssetDB.cars.size()
	_labels["TRACK"].text = (
		"%s (%s)"
		% [AssetDB.tracks[_track].get("name", "?"), AssetDB.tracks[_track].get("country", "")]
	)
	_labels["CAR"].text = (
		"%s — %s"
		% [AssetDB.cars[_car].get("display_name", "?"), AssetDB.cars[_car].get("class", "")]
	)
	_labels["FORMAT"].text = _formats[_format].replace("_", " ").to_upper()
	_labels["LAPS"].text = (
		str(_laps)
		if _formats[_format] != "time_trial" and _formats[_format] != "endurance"
		else "timed"
	)
	_labels["WEATHER"].text = _weathers[_weather].to_upper()
	_labels["TIME OF DAY"].text = "%02d:%02d" % [int(_tod), int(fmod(_tod, 1.0) * 60.0)]
	_labels["AI CARS"].text = str(_ai)


func _adjust(delta: int) -> void:
	match _row:
		0:
			_track += delta
		1:
			_car += delta
		2:
			_format = (_format + delta + _formats.size()) % _formats.size()
		3:
			_laps = clampi(_laps + delta, 1, 12)
		4:
			_weather = (_weather + delta + _weathers.size()) % _weathers.size()
		5:
			_tod = fposmod(_tod + delta * 0.5, 24.0)
		6:
			_ai = clampi(_ai + delta, 0, 9)
	_tod = (
		float(AssetDB.weather.get("suggested_time_of_day", {}).get(_weathers[_weather], _tod))
		if _row == 4
		else _tod
	)
	AudioDirector.play_ui("hover")
	_refresh()


var _row := 0


func _unhandled_input(event: InputEvent) -> void:
	super(event)
	var dir := 0
	var vertical := 0
	if event is InputEventJoypadButton and event.pressed:
		match event.button_index:
			JOY_BUTTON_DPAD_LEFT:
				dir = -1
			JOY_BUTTON_DPAD_RIGHT:
				dir = 1
			JOY_BUTTON_DPAD_UP:
				vertical = -1
			JOY_BUTTON_DPAD_DOWN:
				vertical = 1
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_LEFT:
				dir = -1
			KEY_RIGHT:
				dir = 1
			KEY_UP:
				vertical = -1
			KEY_DOWN:
				vertical = 1
	if vertical != 0:
		_row = (_row + vertical + 7) % 7
	elif dir != 0:
		_adjust(dir)


func _start() -> void:
	if AssetDB.tracks.is_empty() or AssetDB.cars.is_empty():
		return
	AudioDirector.play_ui("confirm")
	App.start_race(
		RaceConfigBuilder.quick(
			String(AssetDB.tracks[_track].get("id", "")),
			String(AssetDB.cars[_car].get("car_id", "")),
			_formats[_format],
			_laps,
			_weathers[_weather],
			_tod,
			_ai
		)
	)
