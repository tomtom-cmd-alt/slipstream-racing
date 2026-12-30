extends MenuScreen
## Controller test screen: every connected pad with its detected family and glyph set,
## live analog axes (bars), live button highlight on the correct glyph, deadzone
## calibration and a rumble test. Updates every frame; hot-plugged pads appear live.

var _rows: Dictionary = {}


func _on_ready() -> void:
	set_title("CONTROLLER TEST")
	back_target = "res://ui/screens/MainMenu.tscn"
	var note := Label.new()
	note.theme_type_variation = "MutedLabel"
	note.text = "Connect or disconnect controllers at any time — this list updates live."
	content.add_child(note)
	var footer := HBoxContainer.new()
	content.add_child(footer)
	var rumble := Button.new()
	rumble.text = "RUMBLE TEST (all pads)"
	rumble.pressed.connect(
		func():
			for d in InputManager.connected_devices():
				InputManager.rumble(d, 0.8, 0.6, 0.6)
			AudioDirector.play_ui("confirm")
	)
	footer.add_child(rumble)
	InputManager.device_list_changed.connect(_rebuild)
	InputManager.device_type_changed.connect(func(_d, _t): _rebuild())
	_rebuild()
	AudioDirector.play_music("music_menu_02")


func _rebuild() -> void:
	for k in _rows.keys():
		_rows[k]["root"].queue_free()
	_rows.clear()
	var devs := InputManager.connected_devices()
	if devs.is_empty():
		var l := Label.new()
		l.text = (
			"No controller detected. Keyboard is accepted for the single-player campaign only; "
			+ "splitscreen requires controllers."
		)
		l.theme_type_variation = "H2Label"
		content.add_child(l)
		l.name = "EmptyNote"
		_rows[-1] = {"root": l}
		return
	for d in devs:
		var root := PanelContainer.new()
		content.add_child(root)
		var v := VBoxContainer.new()
		root.add_child(v)
		var t := Label.new()
		t.theme_type_variation = "H2Label"
		v.add_child(t)
		var axes := HBoxContainer.new()
		v.add_child(axes)
		var bars: Dictionary = {}
		for a in [
			["steer", JOY_AXIS_LEFT_X],
			["throttle", JOY_AXIS_TRIGGER_RIGHT],
			["brake", JOY_AXIS_TRIGGER_LEFT],
			["look", JOY_AXIS_RIGHT_X]
		]:
			var col := VBoxContainer.new()
			axes.add_child(col)
			var al := Label.new()
			al.text = String(a[0]).to_upper()
			al.theme_type_variation = "MutedLabel"
			col.add_child(al)
			var bar := ProgressBar.new()
			bar.min_value = -1.0
			bar.max_value = 1.0
			bar.value = 0.0
			bar.show_percentage = false
			bar.custom_minimum_size = Vector2(160, 14)
			col.add_child(bar)
			bars[a[0]] = bar
		var dz := HBoxContainer.new()
		v.add_child(dz)
		var dzl := Label.new()
		dzl.text = "Deadzone"
		dz.add_child(dzl)
		var dzs := HSlider.new()
		dzs.min_value = 0.0
		dzs.max_value = 0.5
		dzs.step = 0.01
		dzs.value = InputManager.deadzone_for(d)
		dzs.custom_minimum_size = Vector2(200, 0)
		dzs.value_changed.connect(
			func(val: float):
				InputManager.set_deadzone(d, val)
				dzl.text = "Deadzone  %.2f" % val
		)
		dz.add_child(dzs)
		var glyphs := HBoxContainer.new()
		v.add_child(glyphs)
		var slots: Dictionary = {}
		for b in [
			JOY_BUTTON_A,
			JOY_BUTTON_B,
			JOY_BUTTON_X,
			JOY_BUTTON_Y,
			JOY_BUTTON_LEFT_SHOULDER,
			JOY_BUTTON_RIGHT_SHOULDER,
			JOY_BUTTON_BACK,
			JOY_BUTTON_START,
			JOY_BUTTON_LEFT_STICK,
			JOY_BUTTON_RIGHT_STICK
		]:
			var tr := TextureRect.new()
			tr.texture = InputManager.glyph_texture(b, InputManager.device_type(d))
			tr.custom_minimum_size = Vector2(40, 40)
			tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			tr.modulate = Color(1, 1, 1, 0.35)
			if tr.texture == null:
				var lbl := Label.new()
				lbl.text = InputManager.glyph_name(InputManager.device_type(d), b)
				tr.add_child(lbl)
			glyphs.add_child(tr)
			slots[b] = tr
		_rows[d] = {"root": root, "title": t, "bars": bars, "slots": slots}


func _process(_dt: float) -> void:
	for d in _rows.keys():
		if d < 0:
			continue
		var row: Dictionary = _rows[d]
		var b: Dictionary = row["bars"]
		(b["steer"] as ProgressBar).value = InputManager.apply_deadzone(
			Input.get_joy_axis(d, JOY_AXIS_LEFT_X), InputManager.deadzone_for(d)
		)
		(b["throttle"] as ProgressBar).value = InputManager.trigger(d, "throttle") * 2.0 - 1.0
		(b["brake"] as ProgressBar).value = InputManager.trigger(d, "brake") * 2.0 - 1.0
		(b["look"] as ProgressBar).value = Input.get_joy_axis(d, JOY_AXIS_RIGHT_X)
		var slots: Dictionary = row["slots"]
		for button in slots.keys():
			var on := Input.is_joy_button_pressed(d, button)
			(slots[button] as TextureRect).modulate = (
				Color(1.0, 0.9, 0.3, 1.0) if on else Color(1, 1, 1, 0.35)
			)
		var s: String = (
			"%s   •   %s family → %s glyphs   •   steer %.2f   throttle %.2f   brake %.2f"
			% [
				InputManager.device_name(d),
				InputManager.device_type(d).to_upper(),
				InputManager.device_type(d),
				InputManager.axis(d, "steer"),
				InputManager.trigger(d, "throttle"),
				InputManager.trigger(d, "brake")
			]
		)
		(row["title"] as Label).text = s
