extends MenuScreen
## Settings: video / post-processing toggles, audio, gameplay, controls (bindings,
## deadzone, trigger curve). Every change is persisted immediately and applied live.

var _tabs := ["VIDEO", "AUDIO", "GAMEPLAY", "CONTROLS"]
var _tab := 0
var _page: VBoxContainer
var _controls_note: Label


func _on_ready() -> void:
	set_title("SETTINGS")
	back_target = (
		String(App.return_to)
		if (
			App.return_to != ""
			and App.return_to.ends_with(".tscn")
			and not App.return_to.contains("RaceWorld")
		)
		else "res://ui/screens/MainMenu.tscn"
	)
	if App.return_to.contains("RaceWorld"):
		back_target = "res://ui/screens/MainMenu.tscn"
	var tabs := HBoxContainer.new()
	content.add_child(tabs)
	for i in _tabs.size():
		var b := Button.new()
		b.text = _tabs[i]
		b.pressed.connect(_set_tab.bind(i))
		tabs.add_child(b)
	_page = VBoxContainer.new()
	_page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_page.add_theme_constant_override("separation", 8)
	content.add_child(_page)
	_controls_note = Label.new()
	_controls_note.theme_type_variation = "MutedLabel"
	_controls_note.text = "Keyboard: Esc back  •  Controllers: dpad/stick navigate, A confirm, B back"
	content.add_child(_controls_note)
	_set_tab(0)
	var devs := InputManager.connected_devices()
	if not devs.is_empty():
		var names: Array[String] = []
		for d in devs:
			names.append("%s (%s)" % [InputManager.device_name(d), InputManager.device_type(d)])
		_controls_note.text = "Connected: " + ", ".join(names)


func _set_tab(i: int) -> void:
	_tab = i
	for c in _page.get_children():
		c.queue_free()
	match i:
		0:
			_video()
		1:
			_audio()
		2:
			_gameplay()
		3:
			_controls()


func _toggle(label: String, key: String) -> void:
	var row := HBoxContainer.new()
	_page.add_child(row)
	var l := Label.new()
	l.text = label
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	var cb := CheckButton.new()
	cb.button_pressed = bool(SaveSystem.settings().get(key, true))
	cb.toggled.connect(
		func(on: bool):
			SaveSystem.set_setting(key, on)
			AudioDirector.play_ui("click")
	)
	row.add_child(cb)


func _choice(label: String, key: String, options: Array, values: Array) -> void:
	var row := HBoxContainer.new()
	_page.add_child(row)
	var l := Label.new()
	l.text = label
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	var ob := OptionButton.new()
	for o in options:
		ob.add_item(String(o))
	var cur: Variant = SaveSystem.settings().get(key, values[0])
	ob.select(maxi(0, values.find(cur)))
	ob.item_selected.connect(
		func(idx: int):
			SaveSystem.set_setting(key, values[idx])
			AudioDirector.play_ui("click")
			App.apply_display_settings()
	)
	row.add_child(ob)


func _slider(
	label: String, key: String, minv: float, maxv: float, step: float, on_change := Callable()
) -> void:
	var row := HBoxContainer.new()
	_page.add_child(row)
	var l := Label.new()
	l.text = label
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size = Vector2(380, 0)
	row.add_child(l)
	var s := HSlider.new()
	s.min_value = minv
	s.max_value = maxv
	s.step = step
	s.value = float(SaveSystem.settings().get(key, (minv + maxv) * 0.5))
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.value_changed.connect(
		func(v: float):
			SaveSystem.set_setting(key, v)
			l.text = "%s  (%.2f)" % [label.split("  (")[0], v]
			if on_change.is_valid():
				on_change.call(v)
	)
	row.add_child(s)


func _video() -> void:
	_choice("Quality preset", "quality", ["High", "Medium"], ["high", "medium"])
	_toggle("Fullscreen", "fullscreen")
	_toggle("VSync", "vsync")
	_toggle("Temporal anti-aliasing (TAA)", "taa")
	_toggle("FXAA", "fxaa")
	_choice("MSAA", "msaa", ["Off", "2x", "4x", "8x"], [0, 1, 2, 3])
	_toggle("SSAO (ambient occlusion)", "ssao")
	_toggle("SSIL (local illumination)", "ssil")
	_toggle("Screen-space reflections", "ssr")
	_toggle("SDFGI global illumination", "sdfgi")
	_toggle("Volumetric fog / light shafts", "volumetric_fog")
	_toggle("Bloom", "bloom")
	_toggle("Motion blur", "motion_blur")
	_toggle("Depth of field (menus)", "dof")
	_toggle("Chromatic aberration", "chromatic")
	_toggle("Film grain", "film_grain")
	_toggle("Vignette", "vignette")
	_toggle("Shadows", "shadows")
	var note := Label.new()
	note.theme_type_variation = "MutedLabel"
	note.text = (
		"Web build uses the Compatibility renderer: SDFGI, volumetric fog, SSAO/SSIL and SSR "
		+ "are desktop-only (see docs/RENDERING.md)."
	)
	_page.add_child(note)


func _audio() -> void:
	_slider(
		"Master volume", "master_volume", 0.0, 1.0, 0.05, func(_v): AudioDirector.apply_volumes()
	)
	_slider("Music volume", "music_volume", 0.0, 1.0, 0.05, func(_v): AudioDirector.apply_volumes())
	_slider("SFX volume", "sfx_volume", 0.0, 1.0, 0.05, func(_v): AudioDirector.apply_volumes())
	_slider(
		"Engine volume", "engine_volume", 0.0, 1.0, 0.05, func(_v): AudioDirector.apply_volumes()
	)


func _gameplay() -> void:
	_choice("Speed units", "units", ["km/h", "mph"], ["kmh", "mph"])
	_toggle("Camera shake", "camera_shake")
	_choice("2-player layout", "splitscreen_layout_2", ["Side by side", "Stacked"], ["2v", "2h"])
	_slider("HUD scale", "hud_scale", 0.7, 1.3, 0.05)
	var reset := Button.new()
	reset.text = "RESET CAMPAIGN PROFILE"
	reset.pressed.connect(
		func():
			SaveSystem.reset_profile()
			AudioDirector.play_ui("back")
	)
	_page.add_child(reset)


func _controls() -> void:
	_slider("Trigger curve (1 = linear, 2 = progressive)", "trigger_curve", 1.0, 2.5, 0.1)
	var devs := InputManager.connected_devices()
	if devs.is_empty():
		var l := Label.new()
		l.text = "No controllers connected. Connect a controller and it will appear here (hot-plug)."
		_page.add_child(l)
	else:
		for d in devs:
			_device_block(d)
	var test := Button.new()
	test.text = "OPEN CONTROLLER TEST"
	test.pressed.connect(
		func():
			AudioDirector.play_ui("click")
			App.go_to("res://ui/screens/ControllerTest.tscn")
	)
	_page.add_child(test)
	var reset := Button.new()
	reset.text = "RESET BINDINGS (all device types)"
	reset.pressed.connect(
		func():
			for t in [
				InputManager.TYPE_XBOX,
				InputManager.TYPE_PLAYSTATION,
				InputManager.TYPE_NINTENDO,
				InputManager.TYPE_GENERIC
			]:
				InputManager.reset_bindings(t)
			AudioDirector.play_ui("back")
			_set_tab(3)
	)
	_page.add_child(reset)


func _device_block(d: int) -> void:
	var title := Label.new()
	title.theme_type_variation = "H2Label"
	title.text = (
		"%s  —  %s  (device %d)"
		% [InputManager.device_name(d), InputManager.device_type(d).to_upper(), d]
	)
	_page.add_child(title)
	_slider("Deadzone", "deadzone_%d" % d, 0.0, 0.5, 0.01, func(v): InputManager.set_deadzone(d, v))
	# reflect the stored deadzone in the slider label
	for c in _page.get_children():
		if c is HBoxContainer and c.get_child_count() == 2 and c.get_child(1) is HSlider:
			var s := c.get_child(1) as HSlider
			if String(c.get_child(0).text).begins_with("Deadzone"):
				s.value = InputManager.deadzone_for(d)
	var grid := GridContainer.new()
	grid.columns = 3
	_page.add_child(grid)
	for action in InputManager.ACTIONS:
		var b: Dictionary = InputManager.bindings_for(d).get(action, {})
		var l := Label.new()
		l.text = action.replace("_", " ").to_upper()
		grid.add_child(l)
		var v := Label.new()
		v.text = _binding_text(b)
		grid.add_child(v)
		var btn := Button.new()
		btn.text = "REBIND"
		btn.pressed.connect(_rebind.bind(d, action, v))
		grid.add_child(btn)


func _binding_text(b: Dictionary) -> String:
	if b.get("kind", "") == "axis":
		return "axis %d" % int(b.get("index", 0))
	return "button %d" % int(b.get("index", 0))


func _rebind(d: int, action: String, label: Label) -> void:
	label.text = "PRESS A BUTTON OR MOVE AN AXIS…"
	_listening = {"device": d, "action": action, "label": label}


var _listening: Dictionary = {}


func _input(event: InputEvent) -> void:
	if _listening.is_empty():
		return
	if (
		event is InputEventJoypadButton
		and event.pressed
		and event.device == int(_listening["device"])
	):
		InputManager.set_binding(
			InputManager.device_type(event.device),
			String(_listening["action"]),
			{"kind": "button", "index": event.button_index}
		)
		_finish_rebind()
	elif (
		event is InputEventJoypadMotion
		and event.device == int(_listening["device"])
		and absf(event.axis_value) > 0.6
	):
		InputManager.set_binding(
			InputManager.device_type(event.device),
			String(_listening["action"]),
			{"kind": "axis", "index": event.axis, "sign": signf(event.axis_value)}
		)
		_finish_rebind()


func _finish_rebind() -> void:
	AudioDirector.play_ui("confirm")
	(_listening["label"] as Label).text = "bound ✓"
	_listening = {}
