extends MenuScreen
## Event briefing: track, format, weather, objectives, car selection (owned cars of the
## class; locked cars can be bought with credits), then START RACE.

var event_id := ""
var event: Dictionary = {}
var _car_options: Array = []
var _car_idx := 0
var _car_label: Label
var _stats: RichTextLabel
var _showroom: Showroom
var _selected_car := ""


func _on_ready() -> void:
	event_id = String(App.get_meta("current_event", ""))
	event = Campaign.event(event_id)
	back_target = "res://ui/screens/EventList.tscn"
	set_title("EVENT BRIEFING")
	_showroom = Showroom.new()
	add_child(_showroom)
	move_child(_showroom, 1)
	var track := AssetDB.track(String(event.get("track", "")))
	var top := HBoxContainer.new()
	content.add_child(top)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_vertical = Control.SIZE_EXPAND_FILL
	top.add_child(left)
	var info := Label.new()
	var fmt := String(event.get("format", "circuit")).replace("_", " ").to_upper()
	if bool(event.get("reverse_grid", false)):
		fmt = "REVERSE GRID"
	info.text = (
		"%s\n%s, %s\n%s  •  %s  •  %s"
		% [
			String(event.get("name", "")),
			String(track.get("city", "")),
			String(track.get("country", "")),
			fmt,
			(
				"%d laps" % int(event.get("laps", 3))
				if int(event.get("laps", 3)) > 0
				else "%d min" % int(float(event.get("time_limit_s", 0.0)) / 60.0)
			),
			String(event.get("weather", "")).to_upper()
		]
	)
	info.theme_type_variation = "H2Label"
	info.add_theme_font_size_override("font_size", 26)
	left.add_child(info)
	var obj := Label.new()
	var lines := "OBJECTIVES\n"
	for o in event.get("objectives", []):
		lines += "★  %s\n" % String(o.get("text", ""))
	lines += (
		"Reward: %d cr per star" % int(event.get("reward_credits", 1000))
		if int(event.get("reward_credits", 1000)) > 0
		else ""
	)
	obj.text = lines
	obj.theme_type_variation = "BodyLabel"
	left.add_child(obj)
	var res := SaveSystem.event_result(event_id)
	if not res.is_empty():
		var prev := Label.new()
		prev.text = (
			"Previous best: %d ★, P%d, lap %s"
			% [
				int(res.get("stars", 0)),
				int(res.get("best_position", 99)),
				App.format_time(float(res.get("best_lap", 0.0)))
			]
		)
		prev.theme_type_variation = "MutedLabel"
		left.add_child(prev)
	_car_label = Label.new()
	_car_label.theme_type_variation = "H2Label"
	left.add_child(_car_label)
	_stats = RichTextLabel.new()
	_stats.bbcode_enabled = true
	_stats.fit_content = true
	_stats.custom_minimum_size = Vector2(0, 160)
	_stats.scroll_active = false
	left.add_child(_stats)
	var row := HBoxContainer.new()
	left.add_child(row)
	row.add_child(_make_hint(JOY_BUTTON_DPAD_LEFT, "prev car"))
	row.add_child(_make_hint(JOY_BUTTON_DPAD_RIGHT, "next car"))
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(spacer)
	content.move_child(spacer, content.get_child_count() - 1)
	add_button("START RACE", _start)
	add_button("CHANGE CAR", func(): _cycle_car(1))
	add_button("BUY CAR (%d cr)" % 0, _buy).name = "BuyButton"
	_car_options = event.get("car_options", [])
	if _car_options.is_empty():
		_car_options = AssetDB.cars.map(func(c): return String(c.get("car_id", "")))
	if not _car_options.is_empty():
		_car_idx = 0
		_refresh_car()
	AudioDirector.play_music("music_menu_02")


func _refresh_car() -> void:
	if _car_options.is_empty():
		return
	_selected_car = String(_car_options[_car_idx % _car_options.size()])
	var spec := AssetDB.car(_selected_car)
	var owned := SaveSystem.is_car_owned(_selected_car)
	_car_label.text = (
		"%s  (%s)%s"
		% [
			String(spec.get("display_name", _selected_car)).to_upper(),
			String(spec.get("class", "")).to_upper(),
			"" if owned else "   [LOCKED]"
		]
	)
	var unlock: Dictionary = spec.get("unlock", {"type": "default"})
	_stats.text = (
		"%d kg   •   %d hp   •   %d Nm   •   %d km/h top speed   •   %s\n%s"
		% [
			int(spec.get("mass_kg", 0)),
			int(spec.get("power_hp", 0)),
			int(spec.get("torque_nm", 0)),
			int(spec.get("top_speed_kmh", 0)),
			String(spec.get("drivetrain", "rwd")).to_upper(),
			(
				("Unlock: %d ★ total" % int(unlock.get("value", 0)))
				if String(unlock.get("type", "")) == "stars"
				else (
					("Unlock: buy for %d cr" % int(unlock.get("value", 0)))
					if String(unlock.get("type", "")) == "credits"
					else "Unlocked"
				)
			)
		]
	)
	var buy := content.get_node_or_null("BuyButton")
	if buy:
		if String(unlock.get("type", "")) == "credits" and not owned:
			buy.text = (
				"BUY CAR (%d cr) — you have %d"
				% [int(unlock.get("value", 0)), int(SaveSystem.profile["credits"])]
			)
			buy.visible = true
		else:
			buy.visible = false
	if _showroom:
		_showroom.show_car(_selected_car)


func _cycle_car(dir: int) -> void:
	if _car_options.size() < 2:
		return
	_car_idx = (_car_idx + dir + _car_options.size()) % _car_options.size()
	AudioDirector.play_ui("hover")
	_refresh_car()


func _buy() -> void:
	var spec := AssetDB.car(_selected_car)
	var cost := int(spec.get("unlock", {}).get("value", 0))
	if int(SaveSystem.profile["credits"]) >= cost:
		SaveSystem.add_credits(-cost)
		SaveSystem.own_car(_selected_car)
		AudioDirector.play_ui("confirm")
		_refresh_car()
	else:
		AudioDirector.play_ui("back")


func _start() -> void:
	if not SaveSystem.is_car_owned(_selected_car):
		AudioDirector.play_ui("back")
		return
	AudioDirector.play_ui("confirm")
	App.start_race(RaceConfigBuilder.from_event(event, _selected_car))


func _unhandled_input(event: InputEvent) -> void:
	super(event)
	if event is InputEventJoypadButton and event.pressed:
		if event.button_index == JOY_BUTTON_DPAD_LEFT:
			_cycle_car(-1)
		elif event.button_index == JOY_BUTTON_DPAD_RIGHT:
			_cycle_car(1)
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_LEFT:
			_cycle_car(-1)
		elif event.physical_keycode == KEY_RIGHT:
			_cycle_car(1)
