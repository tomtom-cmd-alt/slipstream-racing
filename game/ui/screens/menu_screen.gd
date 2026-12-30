class_name MenuScreen
extends Control
## Base for every menu screen: theme, background, title bar, back action (Esc / B) and a
## controller-friendly focus chain (InputMap ui_* actions already carry joypad events).

var content: VBoxContainer
var title_label: Label
var back_target := ""
var _back_button: Button
var _first_focus: Control = null


func _ready() -> void:
	theme = UITheme.build()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_background()
	_build_layout()
	_on_ready()


func _build_background() -> void:
	var bg := ColorRect.new()
	bg.name = "Background"
	bg.color = Color(0.04, 0.045, 0.06)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)


func _build_layout() -> void:
	var v := VBoxContainer.new()
	v.name = "Content"
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 80
	v.offset_right = -80
	v.offset_top = 40
	v.offset_bottom = -40
	v.add_theme_constant_override("separation", 14)
	add_child(v)
	content = v
	var top := HBoxContainer.new()
	content.add_child(top)
	title_label = Label.new()
	title_label.theme_type_variation = "TitleLabel"
	title_label.add_theme_font_size_override("font_size", 52)
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title_label)
	var right := HBoxContainer.new()
	top.add_child(right)
	right.add_child(_make_hint(JOY_BUTTON_B, "back"))
	_back_button = Button.new()
	_back_button.text = "BACK"
	_back_button.pressed.connect(go_back)
	_back_button.visible = false
	top.add_child(_back_button)


func _make_hint(button_index: int, text: String) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	var dev := _any_device()
	var tex: Texture2D = (
		InputManager.glyph_texture(button_index, InputManager.device_type(dev))
		if dev >= 0
		else null
	)
	if tex:
		var tr := TextureRect.new()
		tr.texture = tex
		tr.custom_minimum_size = Vector2(26, 26)
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		h.add_child(tr)
	var l := Label.new()
	l.text = text
	l.theme_type_variation = "MutedLabel"
	h.add_child(l)
	return h


func _any_device() -> int:
	var d := InputManager.connected_devices()
	return d[0] if not d.is_empty() else -1


func set_title(t: String) -> void:
	title_label.text = t


func _on_ready() -> void:
	pass


func add_button(text: String, callback: Callable, variation := "") -> Button:
	var b := Button.new()
	b.text = text
	if variation != "":
		b.theme_type_variation = variation
	b.pressed.connect(callback)
	b.focus_mode = Control.FOCUS_ALL
	content.add_child(b)
	if _first_focus == null:
		_first_focus = b
		b.grab_focus.call_deferred()
	return b


func go_back() -> void:
	AudioDirector.play_ui("back")
	if back_target != "":
		App.go_to(back_target)
	else:
		App.quit_to_menu()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		go_back()
