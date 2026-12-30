extends Node
## App — session state and scene routing. Knows the pending race configuration, the last
## results, and whether the current session is a campaign race or local splitscreen.

const SCENE_MAIN_MENU := "res://ui/screens/MainMenu.tscn"
const SCENE_RACE := "res://world/RaceWorld.tscn"
const SCENE_RESULTS := "res://ui/screens/Results.tscn"

var race_config: Dictionary = {}
var last_results: Variant = {}
var return_to: String = SCENE_MAIN_MENU
var is_splitscreen := false
var in_race := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	apply_display_settings()


func start_race(config: Dictionary) -> void:
	race_config = config
	is_splitscreen = config.get("players", []).size() > 1
	in_race = true
	return_to = String(config.get("return_to", SCENE_MAIN_MENU))
	get_tree().change_scene_to_file(SCENE_RACE)


func race_finished(results: Array) -> void:
	last_results = results
	in_race = false
	get_tree().change_scene_to_file(SCENE_RESULTS)


func go_to(path: String) -> void:
	get_tree().change_scene_to_file(path)


func quit_to_menu() -> void:
	in_race = false
	is_splitscreen = false
	get_tree().paused = false
	get_tree().change_scene_to_file(SCENE_MAIN_MENU)


func restart_race() -> void:
	get_tree().paused = false
	start_race(race_config)


func toggle_fullscreen() -> void:
	var win := get_window()
	var fs := win.mode == Window.MODE_FULLSCREEN or win.mode == Window.MODE_EXCLUSIVE_FULLSCREEN
	SaveSystem.set_setting("fullscreen", not fs)
	apply_display_settings()


func apply_display_settings() -> void:
	var win := get_window()
	var s: Dictionary = SaveSystem.settings()
	if DisplayServer.get_name() == "web":
		return
	var fs := bool(s.get("fullscreen", false))
	win.mode = Window.MODE_FULLSCREEN if fs else Window.MODE_WINDOWED
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(
			(
				DisplayServer.VSYNC_ENABLED
				if bool(s.get("vsync", true))
				else DisplayServer.VSYNC_DISABLED
			)
		)


func units_label() -> String:
	return "mph" if String(SaveSystem.settings().get("units", "kmh")) == "mph" else "km/h"


func speed_display(ms: float) -> float:
	return ms * 2.23694 if String(SaveSystem.settings().get("units", "kmh")) == "mph" else ms * 3.6


func format_time(seconds: float, with_hours: bool = false) -> String:
	if seconds <= 0.0 or is_nan(seconds) or is_inf(seconds):
		return "--:--.---"
	var s := absf(seconds)
	var h := int(s) / 3600
	var m := (int(s) % 3600) / 60
	var sec := fmod(s, 60.0)
	if with_hours or h > 0:
		return "%d:%02d:%06.3f" % [h, m, sec]
	return "%02d:%06.3f" % [m, sec]
