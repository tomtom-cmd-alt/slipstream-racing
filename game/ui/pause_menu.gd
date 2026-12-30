class_name PauseMenu
extends CanvasLayer
## In-race pause: resume, restart, settings, quit to menu. Pauses the whole tree.

signal restart_requested

var _panel: PanelContainer
var _buttons: Array[Button] = []
var _focus := 0


func _ready() -> void:
	layer = 90
	visible = false
	process_mode = Node.PROCESS_MODE_ALWAYS
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	_panel = PanelContainer.new()
	_panel.theme = UITheme.build()
	_panel.custom_minimum_size = Vector2(420, 0)
	center.add_child(_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	_panel.add_child(v)
	var title := Label.new()
	title.text = "PAUSED"
	title.theme_type_variation = "TitleLabel"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(title)
	for item in [
		["RESUME", _on_resume],
		["RESTART RACE", _on_restart],
		["SETTINGS", _on_settings],
		["QUIT TO MENU", _on_quit]
	]:
		var b := Button.new()
		b.text = item[0]
		b.pressed.connect(item[1])
		b.focus_mode = Control.FOCUS_ALL
		v.add_child(b)
		_buttons.append(b)
	_buttons[0].grab_focus()


func open() -> void:
	visible = true
	_focus = 0
	_buttons[0].grab_focus()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_cancel"):
		_on_resume()
	elif (
		event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_START
	):
		_on_resume()


func _process(_dt: float) -> void:
	if not visible or InputManager.connected_devices().is_empty():
		return
	var d := InputManager.connected_devices()[0]
	if InputManager.just_pressed(d, "nav_down"):
		_focus = (_focus + 1) % _buttons.size()
		_buttons[_focus].grab_focus()
		AudioDirector.play_ui("hover")
	elif InputManager.just_pressed(d, "nav_up"):
		_focus = (_focus + _buttons.size() - 1) % _buttons.size()
		_buttons[_focus].grab_focus()
		AudioDirector.play_ui("hover")
	elif InputManager.just_pressed(d, "confirm"):
		AudioDirector.play_ui("click")
		_buttons[_focus].pressed.emit()


func _on_resume() -> void:
	visible = false
	get_tree().paused = false
	AudioDirector.play_ui("back")


func _on_restart() -> void:
	visible = false
	get_tree().paused = false
	AudioDirector.play_ui("click")
	App.restart_race()


func _on_settings() -> void:
	visible = false
	get_tree().paused = false
	App.return_to = "res://world/RaceWorld.tscn"
	App.race_config = App.race_config.duplicate()
	App.go_to("res://ui/screens/Settings.tscn")


func _on_quit() -> void:
	visible = false
	AudioDirector.play_ui("back")
	App.quit_to_menu()
