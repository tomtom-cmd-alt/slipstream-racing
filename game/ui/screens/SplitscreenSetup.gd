extends MenuScreen
## Local splitscreen setup — controllers only. Each pad joins with its confirm button,
## picks a car with left/right and is ready with start. Keyboard input is never accepted
## for joining or racing here. Shows the layout that will be used (2v / 2h / 1+2 / 2×2)
## and the per-device glyphs.

var _joined: Dictionary = {}  # device -> {name, car_idx, ready}
var _track_idx := 0
var _laps := 3
var _weather_idx := 0
var _ai_count := 0
var _panel: VBoxContainer
var _weathers := ["clear", "overcast", "rain", "storm", "fog", "goldenhour", "night"]


func _on_ready() -> void:
	set_title("SPLITSCREEN — PRESS A / × / B TO JOIN")
	back_target = "res://ui/screens/MainMenu.tscn"
	var note := Label.new()
	note.theme_type_variation = "MutedLabel"
	note.text = "2–4 players, controllers only (keyboard is not accepted in splitscreen). Hot-plug works."
	content.add_child(note)
	_panel = VBoxContainer.new()
	_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(_panel)
	var settings_row := HBoxContainer.new()
	content.add_child(settings_row)
	settings_row.add_child(_make_hint(JOY_BUTTON_DPAD_LEFT, ""))
	settings_row.add_child(
		_make_hint(
			JOY_BUTTON_DPAD_RIGHT,
			"track / laps / weather / AI (use any pad: LT/RT = AI, stick = track)"
		)
	)
	add_button("START RACE (needs 2+ joined pads)", _start)
	add_button("CANCEL", func(): App.quit_to_menu())
	InputManager.device_list_changed.connect(_refresh)
	AudioDirector.play_music("music_menu_01")


func _refresh() -> void:
	for c in _panel.get_children():
		c.queue_free()
	var devs := InputManager.connected_devices()
	var layout := "—"
	match _joined.size():
		2:
			layout = (
				"side by side"
				if String(SaveSystem.settings().get("splitscreen_layout_2", "2v")) == "2v"
				else "stacked"
			)
		3:
			layout = "1 top + 2 bottom"
		4:
			layout = "2 × 2"
	var l := Label.new()
	l.theme_type_variation = "H2Label"
	l.text = (
		"Layout: %s      Track: %s      Laps: %d      Weather: %s      AI cars: %d"
		% [
			layout,
			(
				String(AssetDB.tracks[_track_idx % maxi(1, AssetDB.tracks.size())].get("name", "?"))
				if not AssetDB.tracks.is_empty()
				else "?"
			),
			_laps,
			_weathers[_weather_idx].to_upper(),
			_ai_count
		]
	)
	_panel.add_child(l)
	var i := 0
	for d in devs:
		var row := PanelContainer.new()
		_panel.add_child(row)
		var h := HBoxContainer.new()
		row.add_child(h)
		var t := Label.new()
		t.theme_type_variation = "H2Label"
		if _joined.has(d):
			var j: Dictionary = _joined[d]
			var car: Dictionary = (
				AssetDB.cars[j["car_idx"] % maxi(1, AssetDB.cars.size())]
				if not AssetDB.cars.is_empty()
				else {}
			)
			t.text = (
				"P%d  %s  •  %s  •  car: %s  •  %s"
				% [
					j["index"],
					InputManager.device_name(d),
					InputManager.device_type(d).to_upper(),
					String(car.get("display_name", "?")),
					"READY (press START)" if j["ready"] else "press START when ready"
				]
			)
		else:
			t.text = (
				"      %s  •  %s  •  press A / × / B to join"
				% [InputManager.device_name(d), InputManager.device_type(d).to_upper()]
			)
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(t)
		# glyphs for this device family
		for b in [JOY_BUTTON_A, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_START]:
			var tr := TextureRect.new()
			tr.texture = InputManager.glyph_texture(b, InputManager.device_type(d))
			tr.custom_minimum_size = Vector2(30, 30)
			tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			h.add_child(tr)
		i += 1
	if devs.is_empty():
		var e := Label.new()
		e.text = "No controllers connected."
		e.theme_type_variation = "H2Label"
		_panel.add_child(e)


func _process(_dt: float) -> void:
	var devs := InputManager.connected_devices()
	var settings_dev := devs[0] if not devs.is_empty() else -1
	for d in devs:
		if not _joined.has(d):
			if InputManager.just_pressed(d, "confirm"):
				_joined[d] = {"index": _joined.size(), "car_idx": 0, "ready": false}
				AudioDirector.play_ui("confirm")
				_refresh()
			continue
		var j: Dictionary = _joined[d]
		if InputManager.just_pressed(d, "back"):
			_joined.erase(d)
			var idx := 0
			for k in _joined.keys():
				_joined[k]["index"] = idx
				idx += 1
			AudioDirector.play_ui("back")
			_refresh()
		elif InputManager.just_pressed(d, "nav_left"):
			j["car_idx"] = int(j["car_idx"]) - 1
			AudioDirector.play_ui("hover")
			_refresh()
		elif InputManager.just_pressed(d, "nav_right"):
			j["car_idx"] = int(j["car_idx"]) + 1
			AudioDirector.play_ui("hover")
			_refresh()
		elif InputManager.just_pressed(d, "pause"):
			j["ready"] = not j["ready"]
			AudioDirector.play_ui("click")
			_refresh()
	for d in _joined.keys():
		if not devs.has(d):
			_joined.erase(d)
			_refresh()
			break
	# any pad adjusts the shared settings: left stick / dpad on the track, triggers on AI count
	if settings_dev >= 0:
		var track_axis := InputManager.nav_axis(settings_dev, true)
		if absf(track_axis) > 0.5 and _axis_cooldown <= 0.0:
			_track_idx = (
				(_track_idx + int(signf(track_axis)) + maxi(1, AssetDB.tracks.size()))
				% maxi(1, AssetDB.tracks.size())
			)
			_axis_cooldown = 0.3
			_refresh()
		if InputManager.trigger(settings_dev, "brake") > 0.7 and _axis_cooldown <= 0.0:
			_ai_count = (_ai_count + 1) % 7
			_axis_cooldown = 0.3
			_refresh()
	_axis_cooldown -= _dt


var _axis_cooldown := 0.0


func _start() -> void:
	if _joined.size() < 2:
		AudioDirector.play_ui("back")
		return
	var players: Array = []
	for d in _joined.keys():
		var j: Dictionary = _joined[d]
		var car: Dictionary = AssetDB.cars[j["car_idx"] % maxi(1, AssetDB.cars.size())]
		players.append(
			{
				"car_id": String(car.get("car_id", "")),
				"device": d,
				"name": "P%d (%s)" % [j["index"] + 1, InputManager.device_type(d)],
				"use_keyboard": false,
				"player_index": j["index"]
			}
		)
	players.sort_custom(func(a, b): return int(a["player_index"]) < int(b["player_index"]))
	var tod := float(
		AssetDB.weather.get("suggested_time_of_day", {}).get(_weathers[_weather_idx], 14.0)
	)
	AudioDirector.play_ui("confirm")
	App.start_race(
		RaceConfigBuilder.splitscreen(
			players,
			String(AssetDB.tracks[_track_idx % AssetDB.tracks.size()].get("id", "")),
			_laps,
			_weathers[_weather_idx],
			tod,
			_ai_count
		)
	)
