extends Node
## Screenshot tour — produces every verification screenshot from the REAL game running
## under Godot Forward+ (software Vulkan on the CI/sandbox machine):
##
##   godot --path game res://tools/ScreenshotTour.tscn -- --out=../docs/verification \
##         --width=1280 --height=720 [--settle=8] [--only=race|menus|splitscreen|tracks|cars|fx|post|aa]
##
## Each capture records what was active (weather, time of day, toggles) in
## <out>/manifest.json so docs/RENDERING.md can point at the exact evidence.

const NOTE := (
	"Captured by game/tools/screenshot_tour.gd on the Forward+ renderer. This machine has no GPU: "
	+ "frames are rasterised in software (lavapipe)."
)
var out_dir := "../docs/verification"
var settle := 8
var only := ""
var only_shot := ""
var only_layout := ""
var only_track := ""
var only_car := ""
var only_aa := ""
var manifest: Array = []
var _rng := RandomNumberGenerator.new()
var _shot_index := 0


func _ready() -> void:
	# stay alive across scene changes: stop being the "current scene" so change_scene_to_file
	# never frees the tour itself
	get_tree().current_scene = null
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		var a: String = args[i]
		if a.begins_with("--out="):
			out_dir = a.trim_prefix("--out=")
		elif a.begins_with("--settle="):
			settle = int(a.trim_prefix("--settle="))
		elif a.begins_with("--only="):
			only = a.trim_prefix("--only=")
		elif a.begins_with("--aavar="):
			only_aa = a.trim_prefix("--aavar=")
		elif a.begins_with("--car="):
			only_car = a.trim_prefix("--car=")
		elif a.begins_with("--track="):
			# capture a single circuit per process (software renderer memory budget)
			only_track = a.trim_prefix("--track=")
		elif a.begins_with("--layout="):
			# capture one splitscreen layout per process (software renderer memory budget)
			only_layout = a.trim_prefix("--layout=")
		elif a.begins_with("--shot="):
			# capture a single named screenshot of the group (fast iteration)
			only_shot = a.trim_prefix("--shot=")
		elif a.begins_with("--set="):
			# diagnostic/verification override of profile settings, e.g. --set=volumetric_fog=false
			for kv in a.trim_prefix("--set=").split(","):
				var parts := kv.split("=")
				if parts.size() == 2:
					SaveSystem.settings()[parts[0]] = parts[1] == "true"
		i += 1
	_rng.seed = 20261230
	DirAccess.make_dir_recursive_absolute(
		(
			ProjectSettings.globalize_path("res://" + out_dir)
			if out_dir.begins_with("res://")
			else out_dir
		)
	)
	print(
		"[tour] renderer=",
		RenderingServer.get_current_rendering_method(),
		" adapter=",
		RenderingServer.get_video_adapter_name()
	)
	call_deferred("_run")


func _want(group: String) -> bool:
	return only == "" or only == group


func _frames(n: int) -> void:
	for _i in n:
		var t0 := Time.get_ticks_msec()
		await get_tree().process_frame
		if OS.get_environment("TOUR_TIMING") != "":
			print("[tour] frame %d ms" % (Time.get_ticks_msec() - t0))


func _shot(name: String, meta: Dictionary = {}) -> void:
	if only_shot != "" and name != only_shot:
		return
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/%s.png" % [out_dir, name]
	var err := img.save_png(path)
	meta["file"] = name + ".png"
	meta["size"] = [img.get_width(), img.get_height()]
	meta["renderer"] = RenderingServer.get_current_rendering_method()
	meta["adapter"] = RenderingServer.get_video_adapter_name()
	manifest.append(meta)
	print(
		(
			"[tour] %s %s (%d×%d) %s"
			% [
				"saved" if err == OK else "FAILED",
				name,
				img.get_width(),
				img.get_height(),
				JSON.stringify(meta).left(160)
			]
		)
	)
	_shot_index += 1


func _write_manifest() -> void:
	# groups may be captured by separate processes (--only=...): merge with the existing
	# manifest by file name so a partial run never drops the other groups' entries
	var path := "%s/manifest.json" % out_dir
	var merged := {}
	if FileAccess.file_exists(path):
		var old := JSON.new()
		if old.parse(FileAccess.get_file_as_string(path)) == OK and old.data is Dictionary:
			for e in (old.data as Dictionary).get("screenshots", []):
				if e is Dictionary and e.has("file"):
					merged[String(e["file"])] = e
	for e in manifest:
		merged[String(e.get("file", ""))] = e
	var shots: Array = merged.values()
	shots.sort_custom(func(a, b): return String(a.get("file", "")) < String(b.get("file", "")))
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(
		JSON.stringify(
			{
				"generated_at": Time.get_datetime_string_from_system(true),
				"godot": Engine.get_version_info().string,
				"renderer": RenderingServer.get_current_rendering_method(),
				"adapter": RenderingServer.get_video_adapter_name(),
				"note": NOTE,
				"screenshots": shots
			},
			"  "
		)
	)
	f.close()


func _run() -> void:
	await _frames(3)
	if _want("menus"):
		await _menus()
	if _want("race"):
		await _race()
	if _want("post"):
		await _post_toggles()
	if _want("aa") and not _want("post"):
		await _antialiasing_only()
	if _want("fx"):
		await _effects()
	if _want("splitscreen"):
		await _splitscreen()
	if _want("tracks"):
		await _tracks()
	if _want("cars"):
		await _cars()
	_write_manifest()
	print("[tour] done: %d screenshots" % manifest.size())
	get_tree().quit(0)


# --- menus ------------------------------------------------------------------------


func _open_scene(path: String, name: String, meta: Dictionary = {}) -> void:
	get_tree().change_scene_to_file(path)
	await _frames(settle + 4)
	await _shot(name, meta)


func _menus() -> void:
	SaveSystem.profile = SaveSystem.default_profile()
	SaveSystem.profile["credits"] = 12000
	await _open_scene(
		"res://ui/screens/MainMenu.tscn",
		"ui_main_menu",
		{"scene": "MainMenu", "dof": "enabled (menu camera attributes)"}
	)
	App.set_meta("current_championship", String(Campaign.championships()[0].get("id", "")))
	await _open_scene(
		"res://ui/screens/ChampionshipSelect.tscn",
		"ui_championship_select",
		{"scene": "ChampionshipSelect"}
	)
	await _open_scene("res://ui/screens/EventList.tscn", "ui_event_list", {"scene": "EventList"})
	App.set_meta("current_event", String(Campaign.championships()[0]["events"][0].get("id", "")))
	await _open_scene(
		"res://ui/screens/EventBriefing.tscn", "ui_event_briefing", {"scene": "EventBriefing"}
	)
	# fake a finished race for the results + standings screens
	var ev: Dictionary = Campaign.championships()[0]["events"][0]
	SaveSystem.record_result(
		String(ev.get("id", "")),
		2,
		88.5,
		2,
		400.0,
		18,
		String(Campaign.championships()[0].get("id", ""))
	)
	App.race_config = RaceConfigBuilder.from_event(
		ev, String(ev.get("car_options", ["car_concept"])[0])
	)
	App.last_results = [
		{
			"position": 1,
			"driver": "Lena Voss",
			"car_id": "car_concept",
			"is_player": false,
			"best_lap": 87.9,
			"total_time": 398.0
		},
		{
			"position": 2,
			"driver": "Player",
			"car_id": "car_concept",
			"is_player": true,
			"best_lap": 88.5,
			"total_time": 400.0,
			"fastest_lap": false,
			"stars": 2,
			"objectives_met": [true, true, false]
		},
		{
			"position": 3,
			"driver": "Marco Reinholt",
			"car_id": "car_concept",
			"is_player": false,
			"best_lap": 89.2,
			"total_time": 402.0,
			"fastest_lap": true
		},
	]
	await _open_scene("res://ui/screens/Results.tscn", "ui_results", {"scene": "Results"})
	await _open_scene("res://ui/screens/Standings.tscn", "ui_standings", {"scene": "Standings"})
	await _open_scene("res://ui/screens/Garage.tscn", "ui_garage", {"scene": "Garage"})
	await _open_scene("res://ui/screens/Settings.tscn", "ui_settings", {"scene": "Settings"})
	await _open_scene(
		"res://ui/screens/Settings.tscn",
		"ui_settings_video",
		{"scene": "Settings", "note": "video tab (default)"}
	)
	await _open_scene(
		"res://ui/screens/ControllerTest.tscn",
		"ui_controller_test",
		{
			"scene": "ControllerTest",
			"note": "no controllers attached on this machine — shows the empty state"
		}
	)
	await _open_scene(
		"res://ui/screens/CreditsScreen.tscn", "ui_credits", {"scene": "CreditsScreen"}
	)
	await _open_scene(
		"res://ui/screens/SplitscreenSetup.tscn",
		"ui_splitscreen_setup",
		{"scene": "SplitscreenSetup"}
	)
	await _open_scene("res://ui/screens/QuickRace.tscn", "ui_quick_race", {"scene": "QuickRace"})


# --- race ---------------------------------------------------------------------------


func _start_race(cfg: Dictionary) -> Node:
	App.race_config = cfg
	get_tree().change_scene_to_file("res://world/RaceWorld.tscn")
	await _frames(2)
	var world := get_tree().current_scene
	# let the track, cars, SDFGI and sky settle
	await _frames(settle + 2)
	return world


func _base_cfg(players: int = 1, weather := "clear", tod := 14.0, track := "monza") -> Dictionary:
	var cars := AssetDB.cars
	var car_id := String(cars[0].get("car_id", "")) if not cars.is_empty() else ""
	var players_list: Array = []
	for i in players:
		players_list.append(
			{
				"car_id": car_id,
				"device": -1,
				"name": "Player %d" % (i + 1),
				"use_keyboard": i == 0 and players == 1,
				"player_index": i
			}
		)
	var ai: Array = []
	# 4-car grid: the software rasteriser needs minutes per frame with a full grid
	for i in 3:
		ai.append(
			{
				"car_id": String(cars[(i + 1) % maxi(1, cars.size())].get("car_id", car_id)),
				"name": "Rival %d" % (i + 1),
				"skill": 0.8
			}
		)
	return {
		"track_id": track,
		"format": "circuit",
		"laps": 3,
		"grid_size": players + ai.size(),
		"weather": weather,
		"time_of_day": tod,
		"weather_schedule": [],
		"event": {},
		"players": players_list,
		"ai": ai,
		"return_to": "res://ui/screens/MainMenu.tscn",
		"music": "music_race_01"
	}


func _race() -> void:
	var world := await _start_race(_base_cfg(1, "clear", 14.0))
	if world == null or world.get("weather") == null:
		push_error("[tour] race world failed to load")
		return
	var weather: WeatherController = world.weather
	var split: SplitScreen = world.split
	var env: Environment = world.world_env.environment
	# countdown state at the grid
	await _shot(
		"race_grid_clear_day",
		{
			"weather": "clear",
			"time_of_day": 14.0,
			"camera": "chase",
			"state": "countdown",
			"track": "monza"
		}
	)
	# start racing so the AI moves and the HUD shows live data
	world.race.state = "racing"
	world.race.countdown_t = 0.0
	for e in world.race.entrants:
		e.car.controls_enabled = true
	await _frames(settle + 10)
	await _shot(
		"render_pbr_cars_props",
		{
			"weather": "clear",
			"camera": "chase",
			"shows": "glTF cars, PBR materials, instanced props, cascaded shadows"
		}
	)
	# camera modes
	split.rigs[0].mode = 3
	await _frames(settle)
	await _shot("render_camera_bumper", {"camera": "bumper"})
	split.rigs[0].mode = 4
	await _frames(settle)
	await _shot("render_camera_cockpit", {"camera": "cockpit (inside the modelled interior)"})
	split.rigs[0].mode = 0
	# shadows close-up
	split.rigs[0].mode = 1
	await _frames(settle)
	await _shot(
		"render_shadows_cascaded",
		{
			"shows": "directional shadow with 4 cascade splits, bias 0.03 / normal bias 1.2",
			"camera": "chase near"
		}
	)
	split.rigs[0].mode = 0
	# sky / clouds
	split.rigs[0].free_cam = true
	split.rigs[0].camera.global_position = (
		world.race.entrants[0].car.global_position + Vector3(0, 2.0, 0)
	)
	split.rigs[0].camera.look_at(split.rigs[0].camera.global_position + Vector3(20, 35, -40))
	await _frames(settle)
	await _shot(
		"render_sky_clouds_clear",
		{"sky": "ray-marched cloud layer over HDRI", "cloud_coverage": 0.38}
	)
	weather.set_preset("overcast", 0.1)
	await _frames(settle)
	await _shot("render_sky_clouds_overcast", {"sky": "overcast", "cloud_coverage": 0.92})
	split.rigs[0].free_cam = false
	split.rigs[0].snap()
	await _frames(settle)
	# day-night cycle
	for preset in ["goldenhour", "night", "fog", "rain", "storm", "overcast", "clear"]:
		weather.set_preset(preset, 0.1)
		weather.set_time_of_day(
			float(AssetDB.weather.get("suggested_time_of_day", {}).get(preset, 14.0))
		)
		await _frames(settle + 4)
		await _shot(
			"weather_%s" % preset,
			{"weather": preset, "wetness": weather.wetness(), "time_of_day": weather.time_of_day}
		)
	# SSR on wet asphalt + car paint
	weather.set_preset("rain", 0.1)
	env.ssr_enabled = true
	split.rigs[0].mode = 3
	await _frames(settle + 4)
	await _shot(
		"render_ssr_wet_asphalt",
		{
			"weather": "rain",
			"wetness": weather.wetness(),
			"ssr": true,
			"camera": "bumper — sky and car reflected in the wet road"
		}
	)
	split.rigs[0].mode = 1
	await _frames(settle)
	await _shot(
		"render_ssr_car_paint",
		{"weather": "rain", "ssr": true, "camera": "chase near — reflections on clear-coated paint"}
	)
	split.rigs[0].mode = 0
	# volumetric light shafts at night (headlights + floodlights)
	weather.set_preset("night", 0.1)
	weather.set_time_of_day(22.0)
	await _frames(settle + 4)
	split.rigs[0].free_cam = true
	split.rigs[0].camera.global_position = (
		world.race.entrants[0].car.global_position + Vector3(-5, 1.2, 7)
	)
	split.rigs[0].camera.look_at(world.race.entrants[0].car.global_position + Vector3(0, 0.6, -6))
	await _frames(settle)
	await _shot(
		"render_volumetric_headlight_shafts",
		{"weather": "night", "shows": "volumetric fog + headlight/floodlight shafts"}
	)
	split.rigs[0].free_cam = false
	split.rigs[0].snap()
	# golden-hour sun shafts through the trees
	weather.set_preset("goldenhour", 0.1)
	weather.set_time_of_day(18.4)
	await _frames(settle + 4)
	await _shot("render_volumetric_sun_shafts", {"weather": "goldenhour", "time_of_day": 18.4})
	# GI under the grandstand
	var gs: Node3D = (
		world.track.prop_fields.get("grandstand_seat", null)
		if world.track.prop_fields.has("grandstand_seat")
		else world.track.prop_fields.get("grandstand_bleachers", null)
	)
	if gs != null and gs is PropField and (gs as PropField).instance_count() > 0:
		var mm: MultiMesh = gs.get_child(gs.get_child_count() - 1).multimesh
		if mm.instance_count > 0:
			var p := mm.get_instance_transform(0).origin
			split.rigs[0].free_cam = true
			split.rigs[0].camera.global_position = p + Vector3(6, 3, 8)
			split.rigs[0].camera.look_at(p + Vector3(0, 1, 0))
			await _frames(settle + 4)
			await _shot(
				"render_gi_sdfgi_grandstand",
				{"shows": "SDFGI indirect light under seating", "sdfgi": env.sdfgi_enabled}
			)
			split.rigs[0].free_cam = false
	split.rigs[0].snap()
	weather.set_preset("clear", 0.1)
	weather.set_time_of_day(14.0)
	await _frames(settle)


# --- post-processing toggles -------------------------------------------------------------


func _set_tonemap(env: Environment, on: bool) -> void:
	env.tonemap_mode = Environment.TONE_MAPPER_AGX if on else Environment.TONE_MAPPER_LINEAR


func _post_toggles() -> void:
	var world := await _start_race(_base_cfg(1, "clear", 14.0))
	if world == null or world.get("weather") == null:
		return
	world.race.state = "racing"
	world.race.countdown_t = 0.0
	for e in world.race.entrants:
		e.car.controls_enabled = true
	await _frames(settle + 2)
	var env: Environment = world.world_env.environment
	var cam_attr: CameraAttributesPractical = world.world_env.camera_attributes
	var post_mat: ShaderMaterial = world.post_fx.post_layers[0]["material"]
	var split: SplitScreen = world.split
	split.rigs[0].mode = 1
	var toggles := [
		["ssao", func(on): env.ssao_enabled = on],
		["ssil", func(on): env.ssil_enabled = on],
		["ssr", func(on): env.ssr_enabled = on],
		["sdfgi", func(on): env.sdfgi_enabled = on],
		["volumetric_fog", func(on): env.volumetric_fog_enabled = on],
		["bloom", func(on): env.glow_enabled = on],
		[
			"chromatic_aberration",
			func(on): post_mat.set_shader_parameter("chromatic_amount", 0.0025 if on else 0.0)
		],
		[
			"film_grain",
			func(on): post_mat.set_shader_parameter("grain_amount", 0.045 if on else 0.0)
		],
		[
			"vignette",
			func(on): post_mat.set_shader_parameter("vignette_amount", 0.45 if on else 0.0)
		],
		["motion_blur", func(on): post_mat.set_shader_parameter("speed_blur", 0.6 if on else 0.0)],
		["dof", func(on): cam_attr.dof_blur_far_enabled = on],
		["tonemap_agx", func(on): _set_tonemap(env, on)],
	]
	for t in toggles:
		var feature: String = t[0]
		var setter: Callable = t[1]
		setter.call(false)
		await _frames(settle)
		await _shot("post_%s_off" % feature, {"post_feature": feature, "state": "off"})
		setter.call(true)
		await _frames(settle)
		await _shot("post_%s_on" % feature, {"post_feature": feature, "state": "on"})
	# anti-aliasing: TAA vs MSAA4x+FXAA vs none
	var vp := split.viewports[0]
	for aa in ["taa", "msaa_fxaa", "none"] if (_want("post") or _want("aa")) else []:
		match aa:
			"taa":
				if "use_taa_3d" in vp:
					vp.set("use_taa_3d", true)
				vp.msaa_3d = Viewport.MSAA_DISABLED
				vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
			"msaa_fxaa":
				if "use_taa_3d" in vp:
					vp.set("use_taa_3d", false)
				vp.msaa_3d = Viewport.MSAA_4X
				vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
			_:
				if "use_taa_3d" in vp:
					vp.set("use_taa_3d", false)
				vp.msaa_3d = Viewport.MSAA_DISABLED
				vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		await _frames(settle)
		await _shot("antialiasing_%s" % aa, {"anti_aliasing": aa})


## Standalone anti-aliasing captures (fresh process: MSAA 4x needs the memory headroom)
func _antialiasing_only() -> void:
	var world := await _start_race(_base_cfg(1, "clear", 14.0))
	if world == null or world.get("weather") == null:
		return
	var vp: Viewport = world.split.viewports[0]
	# MSAA 4x multiplies every render target in software and exceeds the sandbox memory; the
	# variants can be selected (--aavar=none) so the affordable ones are still captured
	for aa in only_aa.split(",") if only_aa != "" else ["msaa_fxaa", "none"]:
		if "use_taa_3d" in vp:
			vp.set("use_taa_3d", false)
		vp.msaa_3d = Viewport.MSAA_4X if aa == "msaa_fxaa" else Viewport.MSAA_DISABLED
		vp.screen_space_aa = (
			Viewport.SCREEN_SPACE_AA_FXAA
			if aa == "msaa_fxaa"
			else Viewport.SCREEN_SPACE_AA_DISABLED
		)
		await _frames(settle)
		await _shot("antialiasing_%s" % aa, {"anti_aliasing": aa})


# --- particles ----------------------------------------------------------------------------


func _effects() -> void:
	var world := await _start_race(_base_cfg(1, "clear", 14.0))
	if world == null or world.get("weather") == null:
		return
	var weather: WeatherController = world.weather
	var car: Car = world.race.entrants[0].car
	world.race.state = "racing"
	world.race.countdown_t = 0.0
	car.controls_enabled = true
	await _frames(settle + 2)
	var split: SplitScreen = world.split
	split.rigs[0].mode = 1
	# scripted input: full throttle + steering + handbrake = sustained slide → tyre smoke + squeal
	var scripted := ScriptedInput.new()
	scripted.values = {"throttle": 1.0, "brake": 0.0, "steer": 0.7, "handbrake": true}
	car.input = scripted
	car.linear_velocity = car.forward() * 28.0
	await _frames(settle + 2)
	await _shot(
		"particles_tire_smoke",
		{
			"effect": "tire smoke (GPUParticles3D, textured)",
			"skid": car.skid,
			"surface": car.surface
		}
	)
	# dust: off the road
	car.global_position = (
		world.track.position_at(world.track.nearest_index(car.global_position))
		+ world.track.lateral_at(0) * 14.0
		+ Vector3.UP * 0.3
	)
	scripted.values = {"throttle": 1.0, "brake": 0.0, "steer": 0.0, "handbrake": false}
	car.linear_velocity = car.forward() * 18.0
	await _frames(settle + 4)
	await _shot("particles_dust", {"effect": "dust (off-road)", "surface": car.surface})
	# spray: wet road at speed
	weather.set_preset("rain", 0.1)
	track_place(world, car)
	scripted.values = {"throttle": 1.0, "brake": 0.0, "steer": 0.0, "handbrake": false}
	car.linear_velocity = car.forward() * 40.0
	await _frames(settle + 4)
	await _shot(
		"particles_spray_rain",
		{"effect": "water spray + rain (GPUParticles3D)", "wetness": weather.wetness()}
	)
	# sparks + confetti bursts
	weather.set_preset("clear", 0.1)
	if car.effects:
		car.effects.sparks.restart()
	await _frames(3)
	await _shot("particles_sparks", {"effect": "impact sparks (additive sprites)"})
	if car.effects:
		car.effects.confetti.restart()
	await _frames(4)
	await _shot("particles_confetti", {"effect": "finish confetti"})
	await _frames(settle)
	await _shot(
		"particles_exhaust_brake_dust",
		{"effect": "exhaust puffs under throttle; brake dust emitter present"}
	)


func track_place(world: Node, car: Car) -> void:
	var t: Track = world.track
	var i := t.nearest_index(car.global_position)
	car.place_on_track(t.position_at(i) + Vector3.UP * 0.05, t.tangent_at(i))


class ScriptedInput:
	extends RefCounted
	var values := {"throttle": 0.0, "brake": 0.0, "steer": 0.0, "handbrake": false}

	func read() -> Dictionary:
		return values


# --- splitscreen -------------------------------------------------------------------------


func _splitscreen() -> void:
	var settings: Dictionary = SaveSystem.settings()
	for layout in [["2v", 2], ["2h", 2], ["3", 3], ["4", 4]]:
		if only_layout != "" and layout[0] != only_layout:
			continue
		settings["splitscreen_layout_2"] = layout[0]
		var world := await _start_race(_base_cfg(layout[1], "clear", 14.0))
		if world == null or world.get("weather") == null:
			continue
		world.race.state = "racing"
		world.race.countdown_t = 0.0
		for e in world.race.entrants:
			e.car.controls_enabled = true
		await _frames(settle + 2)
		var non_kb := true
		for e in world.race.entrants:
			if e.is_player and e.car.input is PlayerInput:
				non_kb = non_kb and not (e.car.input as PlayerInput).use_keyboard
		await _shot(
			"splitscreen_%s_%dplayers" % [layout[0], layout[1]],
			{
				"layout": layout[0],
				"players": layout[1],
				"controllers_only": non_kb,
				"shared_physics_world": true
			}
		)
		get_tree().change_scene_to_file("res://ui/screens/MainMenu.tscn")
		await _frames(2)


# --- tracks + cars ------------------------------------------------------------------------


func _tracks() -> void:
	for t in AssetDB.tracks:
		var id := String(t.get("id", ""))
		if only_track != "" and id != only_track:
			continue
		var world := await _start_race(_base_cfg(1, "clear", 14.0, id))
		if world == null or world.get("weather") == null:
			continue
		var cam: Camera3D = world.split.rigs[0].camera
		world.split.rigs[0].free_cam = true
		var p: Vector3 = world.track.position_at(40)
		cam.global_position = p + Vector3(0, 90, 120)
		cam.look_at(p + Vector3(0, 0, -60))
		await _frames(settle + 2)
		await _shot(
			"track_%s_ingame" % id,
			{
				"track": id,
				"name": t.get("name"),
				"length_m": t.get("length_m"),
				"view": "aerial over the start straight"
			}
		)
		get_tree().change_scene_to_file("res://ui/screens/MainMenu.tscn")
		await _frames(2)


func _cars() -> void:
	var track_id := String(AssetDB.tracks[0].get("id", "")) if not AssetDB.tracks.is_empty() else ""
	for c in AssetDB.cars:
		var id := String(c.get("car_id", ""))
		if only_car != "" and id != only_car:
			continue
		App.race_config = _base_cfg(1, "goldenhour", 18.4, track_id)
		App.race_config["players"][0]["car_id"] = id
		App.race_config["ai"] = []
		get_tree().change_scene_to_file("res://world/RaceWorld.tscn")
		await _frames(2)
		var world := get_tree().current_scene
		await _frames(settle + 4)
		var car: Car = world.race.entrants[0].car
		var cam: Camera3D = world.split.rigs[0].camera
		world.split.rigs[0].free_cam = true
		cam.global_position = car.global_position + Vector3(4.5, 1.4, 5.5)
		cam.look_at(car.global_position + Vector3(0, 0.5, 0))
		await _frames(settle)
		await _shot("car_%s" % id, {"car": id, "class": c.get("class"), "weather": "goldenhour"})
		await _frames(2)
		cam.global_position = car.global_position + Vector3(-2.5, 1.1, -5.5)
		cam.look_at(car.global_position + Vector3(0, 0.5, 0))
		await _frames(settle)
		await _shot("car_%s_front" % id, {"car": id})
		get_tree().change_scene_to_file("res://ui/screens/MainMenu.tscn")
		await _frames(2)
