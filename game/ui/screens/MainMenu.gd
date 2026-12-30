extends MenuScreen
## Main menu: 3D showroom behind the UI (real car on a real track section under the real
## HDRI sky, with depth of field), and the navigation: Campaign, Quick Race, Splitscreen,
## Garage, Settings, Controller Test, Credits, Quit.

var _showroom: Showroom
var _time := 0.0


func _on_ready() -> void:
	set_title("SLIPSTREAM")
	_back_button.visible = false
	_showroom = Showroom.new()
	_showroom.name = "Showroom"
	add_child(_showroom)
	move_child(_showroom, 1)
	if not AssetDB.tracks.is_empty() and not AssetDB.cars.is_empty():
		_showroom.load_ground(String(AssetDB.tracks[0].get("id", "")))
		_showroom.show_car(String(AssetDB.cars[0].get("car_id", AssetDB.cars[0].get("id", ""))))
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(spacer)
	content.move_child(spacer, 1)
	add_button("CAMPAIGN", func(): App.go_to("res://ui/screens/ChampionshipSelect.tscn"))
	add_button("QUICK RACE", func(): App.go_to("res://ui/screens/QuickRace.tscn"))
	add_button("SPLITSCREEN", func(): App.go_to("res://ui/screens/SplitscreenSetup.tscn"))
	add_button("GARAGE", func(): App.go_to("res://ui/screens/Garage.tscn"))
	add_button("SETTINGS", func(): App.go_to("res://ui/screens/Settings.tscn"))
	add_button("CONTROLLER TEST", func(): App.go_to("res://ui/screens/ControllerTest.tscn"))
	add_button("CREDITS", func(): App.go_to("res://ui/screens/CreditsScreen.tscn"))
	add_button("QUIT", func(): get_tree().quit())
	var v := Label.new()
	v.text = (
		"v%s  •  circuits © OpenStreetMap contributors (ODbL)"
		% ProjectSettings.get_setting("application/config/version", "1.0")
	)
	v.theme_type_variation = "MutedLabel"
	content.add_child(v)
	AudioDirector.play_music("music_menu_01")
	var stars := SaveSystem.stars_total()
	if stars > 0:
		title_label.text = "SLIPSTREAM      %d ★   %d cr" % [stars, SaveSystem.profile["credits"]]


func _process(delta: float) -> void:
	_time += delta
	if _showroom:
		_showroom.rotate_car(delta * 0.25)
