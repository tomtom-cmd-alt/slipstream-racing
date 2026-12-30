extends MenuScreen
## Garage: 3D showroom of every car with class, stats, unlock state and purchase.

var _showroom: Showroom
var _idx := 0
var _info: RichTextLabel
var _title: Label


func _on_ready() -> void:
	set_title("GARAGE")
	back_target = "res://ui/screens/MainMenu.tscn"
	_showroom = Showroom.new()
	add_child(_showroom)
	move_child(_showroom, 1)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(spacer)
	_title = Label.new()
	_title.theme_type_variation = "H2Label"
	content.add_child(_title)
	_info = RichTextLabel.new()
	_info.bbcode_enabled = true
	_info.fit_content = true
	_info.scroll_active = false
	_info.custom_minimum_size = Vector2(0, 120)
	content.add_child(_info)
	var row := HBoxContainer.new()
	content.add_child(row)
	row.add_child(_make_hint(JOY_BUTTON_DPAD_LEFT, "prev"))
	row.add_child(_make_hint(JOY_BUTTON_DPAD_RIGHT, "next"))
	row.add_child(_make_hint(JOY_BUTTON_A, "select / buy"))
	add_button("PREVIOUS CAR", func(): _cycle(-1))
	add_button("NEXT CAR", func(): _cycle(1))
	add_button("SELECT", _select).name = "SelectButton"
	add_button("BACK TO MENU", func(): App.quit_to_menu())
	_show()
	AudioDirector.play_music("music_menu_01")


func _show() -> void:
	if AssetDB.cars.is_empty():
		return
	_idx = clampi(_idx, 0, AssetDB.cars.size() - 1)
	var spec: Dictionary = AssetDB.cars[_idx]
	var cid := String(spec.get("car_id", ""))
	var owned := SaveSystem.is_car_owned(cid)
	var unlock: Dictionary = spec.get("unlock", {"type": "default"})
	_title.text = (
		"%s   (%d / %d)%s"
		% [
			String(spec.get("display_name", cid)).to_upper(),
			_idx + 1,
			AssetDB.cars.size(),
			"" if owned else "   [LOCKED]"
		]
	)
	var cls: Dictionary = AssetDB.classes.get(String(spec.get("class", "gt")), {})
	var fmt := (
		"Class: %s   •   %d kg   •   %d hp   •   %d Nm   •   %d km/h   •   %s   •   %d gears\n"
		+ "Suspension %.0f N/mm-equivalent, downforce %.1fx, %s"
	)
	_info.text = (
		fmt
		% [
			String(spec.get("class", "")).to_upper(),
			int(spec.get("mass_kg", 0)),
			int(spec.get("power_hp", 0)),
			int(spec.get("torque_nm", 0)),
			int(spec.get("top_speed_kmh", 0)),
			String(spec.get("drivetrain", "rwd")).to_upper(),
			int(spec.get("gears", 6)),
			float(cls.get("suspension_stiffness", 0)),
			float(spec.get("downforce", 1.0)),
			"ABS + TC" if bool(cls.get("abs", true)) else "no aids"
		]
	)
	var sel: Button = content.get_node_or_null("SelectButton")
	if sel:
		match String(unlock.get("type", "default")):
			"credits":
				sel.text = (
					"BUY FOR %d CR (%d cr)"
					% [int(unlock.get("value", 0)), int(SaveSystem.profile["credits"])]
				)
				sel.disabled = (
					owned or int(SaveSystem.profile["credits"]) < int(unlock.get("value", 0))
				)
			"stars":
				sel.text = (
					"REQUIRES %d ★ (you have %d)"
					% [int(unlock.get("value", 0)), SaveSystem.stars_total()]
				)
				sel.disabled = owned or SaveSystem.stars_total() < int(unlock.get("value", 0))
			_:
				sel.text = "OWNED"
				sel.disabled = true
	_showroom.show_car(cid)


func _cycle(dir: int) -> void:
	if AssetDB.cars.is_empty():
		return
	_idx = (_idx + dir + AssetDB.cars.size()) % AssetDB.cars.size()
	AudioDirector.play_ui("hover")
	_show()


func _select() -> void:
	var spec: Dictionary = AssetDB.cars[_idx]
	var cid := String(spec.get("car_id", ""))
	var unlock: Dictionary = spec.get("unlock", {})
	if String(unlock.get("type", "")) == "credits":
		var cost := int(unlock.get("value", 0))
		SaveSystem.add_credits(-cost)
		SaveSystem.own_car(cid)
		AudioDirector.play_ui("confirm")
		_show()


func _unhandled_input(event: InputEvent) -> void:
	super(event)
	if event is InputEventJoypadButton and event.pressed:
		if event.button_index == JOY_BUTTON_DPAD_LEFT:
			_cycle(-1)
		elif event.button_index == JOY_BUTTON_DPAD_RIGHT:
			_cycle(1)
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_LEFT:
			_cycle(-1)
		elif event.physical_keycode == KEY_RIGHT:
			_cycle(1)
