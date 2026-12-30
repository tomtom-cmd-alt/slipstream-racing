class_name HUD
extends Control
## Per-viewport race HUD: speed/gear/RPM, lap and position, timing (current / last /
## best), live standings, minimap (Line2D over the real spline + markers), countdown and
## messages, format-specific panels (time trial clock, elimination timer), and controller
## glyph hints. Compact layout in splitscreen.

var entrant: RaceManager.Entrant
var race: RaceManager
var player_index := 0
var compact := false

var _speed: Label
var _gear: Label
var _unit: Label
var _rpm: ProgressBar
var _pos: Label
var _pos_total: Label
var _lap: Label
var _cur_time: Label
var _last_time: Label
var _best_time: Label
var _standings_key := ""
var _standings: VBoxContainer
var _center: Label
var _sub: Label
var _clock: Label
var _msg_timer := 0.0
var _msg_sub := ""
var _minimap: Control
var _map_line: Line2D
var _markers: Array[ColorRect] = []
var _map_bounds := AABB()
var _lap_flash := 0.0
var _wrong_way: Label
var _flag: TextureRect
var _weather_label: Label
var _hint: HBoxContainer
var _last_lap_shown := -1


func bind(e: RaceManager.Entrant, r: RaceManager) -> void:
	entrant = e
	race = r
	_build()
	race.countdown_step.connect(_on_countdown)
	race.lap_completed.connect(_on_lap)
	race.player_message.connect(_on_message)
	race.eliminated.connect(_on_eliminated)


func _build() -> void:
	theme = UITheme.build()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var scale := 0.72 if compact else 1.0
	var pad := 18 if compact else 28

	# --- speed / gear (bottom right) ------------------------------------------------
	var speed_box := VBoxContainer.new()
	speed_box.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	speed_box.offset_left = -360 * scale
	speed_box.offset_right = -pad
	speed_box.offset_top = -190 * scale
	speed_box.offset_bottom = -pad
	speed_box.alignment = BoxContainer.ALIGNMENT_END
	add_child(speed_box)
	_speed = Label.new()
	_speed.theme_type_variation = "TitleLabel"
	_speed.add_theme_font_size_override("font_size", int(92 * scale))
	_speed.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	speed_box.add_child(_speed)
	var hg := HBoxContainer.new()
	hg.alignment = BoxContainer.ALIGNMENT_END
	speed_box.add_child(hg)
	_gear = Label.new()
	_gear.theme_type_variation = "H2Label"
	_gear.add_theme_font_size_override("font_size", int(40 * scale))
	hg.add_child(_gear)
	_unit = Label.new()
	_unit.theme_type_variation = "MutedLabel"
	_unit.add_theme_font_size_override("font_size", int(18 * scale))
	_unit.size_flags_vertical = Control.SIZE_SHRINK_END
	hg.add_child(_unit)
	_gear.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_gear.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_gear.text = "1"
	_unit.text = App.units_label()
	_rpm = ProgressBar.new()
	_rpm.max_value = 1.0
	_rpm.show_percentage = false
	_rpm.custom_minimum_size = Vector2(300 * scale, 10 if compact else 14)
	speed_box.add_child(_rpm)

	# --- position / lap (top left) ---------------------------------------------------
	var tl := VBoxContainer.new()
	tl.set_anchors_preset(Control.PRESET_TOP_LEFT)
	tl.offset_left = pad
	tl.offset_top = pad
	add_child(tl)
	var ph := HBoxContainer.new()
	tl.add_child(ph)
	_pos = Label.new()
	_pos.theme_type_variation = "TitleLabel"
	_pos.add_theme_font_size_override("font_size", int(70 * scale))
	ph.add_child(_pos)
	_pos_total = Label.new()
	_pos_total.theme_type_variation = "H2Label"
	_pos_total.add_theme_font_size_override("font_size", int(30 * scale))
	_pos_total.size_flags_vertical = Control.SIZE_SHRINK_END
	ph.add_child(_pos_total)
	_lap = Label.new()
	_lap.theme_type_variation = "H2Label"
	_lap.add_theme_font_size_override("font_size", int(28 * scale))
	tl.add_child(_lap)
	_weather_label = Label.new()
	_weather_label.theme_type_variation = "MutedLabel"
	tl.add_child(_weather_label)
	_standings = VBoxContainer.new()
	tl.add_child(_standings)

	# --- timing (bottom left) --------------------------------------------------------
	var bl := VBoxContainer.new()
	bl.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	bl.offset_left = pad
	bl.offset_bottom = -pad
	bl.offset_top = -170 * scale
	add_child(bl)
	_cur_time = Label.new()
	_cur_time.theme_type_variation = "H2Label"
	_cur_time.add_theme_font_size_override("font_size", int(38 * scale))
	bl.add_child(_cur_time)
	_last_time = Label.new()
	_best_time = Label.new()
	for l in [_last_time, _best_time]:
		l.theme_type_variation = "BodyLabel"
		l.add_theme_font_size_override("font_size", int(22 * scale))
		bl.add_child(l)

	# --- clock (top centre) -------------------------------------------------------------
	_clock = Label.new()
	_clock.theme_type_variation = "H2Label"
	_clock.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_clock.offset_top = pad
	_clock.offset_left = -200
	_clock.offset_right = 200
	_clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(_clock)

	# --- minimap (top right) -------------------------------------------------------------
	_minimap = Control.new()
	_minimap.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_minimap.offset_left = -220 * scale - pad
	_minimap.offset_right = -pad
	_minimap.offset_top = pad
	_minimap.offset_bottom = pad + 200 * scale
	_minimap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_minimap)
	_map_line = Line2D.new()
	_map_line.width = 3.0 if compact else 4.0
	_map_line.default_color = Color(0.95, 0.95, 0.97, 0.9)
	_map_line.closed = true
	_map_line.antialiased = true
	_minimap.add_child(_map_line)
	if race and race.track:
		var pts := PackedVector2Array()
		var mn := Vector2(INF, INF)
		var mx := Vector2(-INF, -INF)
		for i in race.track.count:
			var p := race.track.points[i]
			pts.append(Vector2(p.x, p.z))
			mn = mn.min(Vector2(p.x, p.z))
			mx = mx.max(Vector2(p.x, p.z))
		var size := mx - mn
		var sc := minf(
			(_minimap.offset_right - _minimap.offset_left - 20) / maxf(size.x, 1.0),
			(_minimap.offset_bottom - _minimap.offset_top - 20) / maxf(size.y, 1.0)
		)
		var mapped := PackedVector2Array()
		for p in pts:
			mapped.append((p - mn) * sc + Vector2(10, 10))
		_map_line.points = mapped
		_map_bounds = AABB(Vector3(mn.x, 0, mn.y), Vector3(size.x, 0, size.y))
		_minimap.set_meta("scale", sc)
		_minimap.set_meta("min", mn)
		_flag = TextureRect.new()
		_flag.texture = _start_flag()
		_flag.position = mapped[0] - Vector2(6, 6)
		_flag.custom_minimum_size = Vector2(12, 12)
		_flag.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_flag.stretch_mode = TextureRect.STRETCH_SCALE
		_minimap.add_child(_flag)
		for i in race.entrants.size():
			var m := ColorRect.new()
			m.size = Vector2(7, 7)
			m.color = (
				Color(0.95, 0.8, 0.1) if race.entrants[i].is_player else Color(0.7, 0.75, 0.85)
			)
			m.z_index = 1
			_minimap.add_child(m)
			_markers.append(m)

	# --- centre messages ---------------------------------------------------------------------
	_center = Label.new()
	_center.theme_type_variation = "TitleLabel"
	_center.add_theme_font_size_override("font_size", int(120 * scale))
	_center.set_anchors_preset(Control.PRESET_CENTER)
	_center.offset_left = -400
	_center.offset_right = 400
	_center.offset_top = -160 * scale
	_center.offset_bottom = 40
	_center.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_center.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(_center)
	_sub = Label.new()
	_sub.theme_type_variation = "H2Label"
	_sub.set_anchors_preset(Control.PRESET_CENTER)
	_sub.offset_left = -400
	_sub.offset_right = 400
	_sub.offset_top = 40
	_sub.offset_bottom = 110
	_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(_sub)
	_wrong_way = Label.new()
	_wrong_way.text = ""
	_wrong_way.theme_type_variation = "TitleLabel"
	_wrong_way.add_theme_font_size_override("font_size", int(64 * scale))
	_wrong_way.add_theme_color_override("font_color", Color(1, 0.25, 0.2))
	_wrong_way.set_anchors_preset(Control.PRESET_CENTER)
	_wrong_way.offset_left = -400
	_wrong_way.offset_right = 400
	_wrong_way.offset_top = -40
	_wrong_way.offset_bottom = 40
	_wrong_way.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(_wrong_way)

	# --- controller hint (bottom centre) -----------------------------------------------------
	_hint = HBoxContainer.new()
	_hint.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_hint.offset_bottom = -pad
	_hint.offset_top = -pad - 36
	_hint.offset_left = -200
	_hint.offset_right = 200
	_hint.alignment = BoxContainer.ALIGNMENT_CENTER
	_hint.add_theme_constant_override("separation", 8)
	add_child(_hint)
	var dev := entrant.device if entrant else -1
	if dev >= 0:
		var glyph := InputManager.glyph_texture(JOY_BUTTON_Y, InputManager.device_type(dev))
		if glyph:
			var tr := TextureRect.new()
			tr.texture = glyph
			tr.custom_minimum_size = Vector2(28, 28)
			tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			_hint.add_child(tr)
		var lbl := Label.new()
		lbl.text = "camera"
		lbl.theme_type_variation = "MutedLabel"
		_hint.add_child(lbl)
		var lbl2 := Label.new()
		lbl2.text = "      %s  pause" % _pause_glyph_text(dev)
		lbl2.theme_type_variation = "MutedLabel"
		_hint.add_child(lbl2)


func _pause_glyph_text(dev: int) -> String:
	return "START" if InputManager.device_type(dev) == InputManager.TYPE_XBOX else "OPTIONS"


func _start_flag() -> Texture2D:
	var path := "res://assets/ui/icon_speed.png"
	return load(path) if ResourceLoader.exists(path) else null


func _on_countdown(n: int) -> void:
	if n > 0:
		_center.text = str(n)
		_sub.text = ""
	else:
		_center.text = "GO"
		_msg_timer = 1.0
		_sub.text = ""


func _on_lap(e: RaceManager.Entrant, lap_time: float, best: bool) -> void:
	if e != entrant:
		return
	_last_time.text = "LAST   %s" % App.format_time(lap_time)
	if best:
		_best_time.text = "BEST   %s" % App.format_time(lap_time)
		_flash("LAP  %s" % App.format_time(lap_time), "PERSONAL BEST" if best else "")
	else:
		_flash("LAP  %s" % App.format_time(lap_time), "")
	var fmt := String(race.config.get("format", "circuit"))
	if fmt != "endurance" and fmt != "time_trial" and e.lap == race.laps_target() - 1:
		_flash("FINAL LAP", "")


func _flash(main: String, sub: String) -> void:
	_center.text = main
	_center.add_theme_font_size_override("font_size", int(64 * (0.72 if compact else 1.0)))
	_sub.text = sub
	_msg_timer = 2.5


func _on_message(text: String) -> void:
	if text == "WRONG WAY":
		return
	_flash(text, "")
	_msg_sub = ""


func _on_eliminated(e: RaceManager.Entrant) -> void:
	if e != entrant:
		_flash("%s ELIMINATED" % e.driver.to_upper(), "")
	else:
		_flash("ELIMINATED", "P%d" % e.position)


func update_hud(delta: float) -> void:
	if entrant == null or entrant.car == null:
		return
	var car := entrant.car
	_speed.text = "%d" % int(round(App.speed_display(absf(car.speed_ms))))
	var gear_text := (
		"R"
		if car.gear == 0
		else (
			"N"
			if (
				car.speed_ms < 0.3
				and absf(car.linear_velocity.length()) < 0.3
				and car.throttle == 0.0
			)
			else str(car.gear)
		)
	)
	_gear.text = gear_text
	_rpm.value = clampf(car.rpm / float(car.cls.get("redline_rpm", 8000.0)), 0.0, 1.0)
	_rpm.modulate = Color(1, 1, 1) if _rpm.value < 0.95 else Color(1, 0.4, 0.4)
	_pos.text = str(entrant.position)
	_pos_total.text = "/ %d" % race.entrants.size()
	var fmt := String(race.config.get("format", "circuit"))
	if fmt == "time_trial":
		_lap.text = "LAP %d" % (entrant.lap + 1)
	elif fmt == "endurance":
		_lap.text = "LAP %d" % (entrant.lap + 1)
	else:
		_lap.text = "LAP %d / %d" % [mini(entrant.lap + 1, race.laps_target()), race.laps_target()]
	var now := (
		race.race_clock - entrant.lap_start
		if race.state == "racing" and not entrant.finished
		else 0.0
	)
	_cur_time.text = App.format_time(now)
	_best_time.text = "BEST   %s" % App.format_time(entrant.best_lap)
	if _last_lap_shown != entrant.lap_times.size():
		_last_lap_shown = entrant.lap_times.size()
		if not entrant.lap_times.is_empty():
			_last_time.text = (
				"LAST   %s" % App.format_time(entrant.lap_times[entrant.lap_times.size() - 1])
			)
	# clock / format panels
	var clock_text := ""
	if race.state == "countdown":
		clock_text = ""
	elif fmt == "time_trial" or fmt == "endurance":
		clock_text = "TIME  %s" % App.format_time(maxf(race.time_limit() - race.race_clock, 0.0))
	elif fmt == "elimination":
		var left := float(race.config.get("elimination_interval_s", 30.0)) - race._elim_timer
		clock_text = "ELIMINATION IN %ds" % int(ceil(left))
	else:
		clock_text = App.format_time(race.race_clock)
	_clock.text = clock_text
	_weather_label.text = "%s  •  %s" % [race.track.display_name, _weather_name()]
	# standings (compact: top 5 only) — rebuilt only when the order/elimination state changes
	var order := race.entrants.duplicate()
	order.sort_custom(func(a, b): return a.position < b.position)
	var n := 5 if compact else 8
	var key := ""
	for i in mini(n, order.size()):
		key += "%d:%s:%d;" % [order[i].position, order[i].driver, 1 if order[i].eliminated else 0]
	if key != _standings_key:
		_standings_key = key
		for c in _standings.get_children():
			c.queue_free()
		for i in mini(n, order.size()):
			var e: RaceManager.Entrant = order[i]
			var l := Label.new()
			l.text = "%2d  %s" % [e.position, e.driver]
			l.theme_type_variation = "BoldLabel" if e.is_player else "MutedLabel"
			l.add_theme_font_size_override("font_size", 16 if compact else 18)
			l.modulate = Color(1, 0.85, 0.3) if e.is_player else Color.WHITE
			if e.eliminated:
				l.modulate = Color(0.6, 0.3, 0.3)
			_standings.add_child(l)
	# minimap markers
	var sc: float = _minimap.get_meta("scale", 1.0)
	var mn: Vector2 = _minimap.get_meta("min", Vector2.ZERO)
	for i in mini(_markers.size(), race.entrants.size()):
		var p := race.entrants[i].car.global_position
		_markers[i].position = (Vector2(p.x, p.z) - mn) * sc + Vector2(6, 6)
	# messages
	if _msg_timer > 0.0:
		_msg_timer -= delta
		_center.modulate.a = clampf(_msg_timer, 0.0, 1.0)
		if _msg_timer <= 0.0:
			_center.text = ""
			_sub.text = ""
	else:
		_center.text = ""
	_center.visible = not _center.text.is_empty()
	_sub.visible = not _sub.text.is_empty()
	_wrong_way.text = "WRONG WAY" if race._wrong_way_timer > 1.0 else ""
	if entrant.finished:
		_center.text = "FINISHED  P%d" % entrant.position
		_center.add_theme_font_size_override("font_size", int(80 * (0.72 if compact else 1.0)))
		_center.modulate.a = 1.0
		_center.visible = true
		_sub.text = "%s   best %s" % [entrant.driver, App.format_time(entrant.best_lap)]
		_sub.visible = true


func _weather_name() -> String:
	var w := get_tree().get_first_node_in_group("weather")
	if w and w is WeatherController:
		return (w as WeatherController).current_id.to_upper()
	return ""
