extends Node3D
## RaceWorld — hosts a single race session. Builds the track, cars, environment, weather,
## splitscreen viewports + HUDs, race manager and pause menu from App.race_config.
##
## race_config = {
##   track_id, format, laps, time_limit_s, elimination_interval_s, grid_size, reverse_grid,
##   weather, time_of_day, weather_schedule, event (campaign event dict, optional),
##   players: [{car_id, device, name, use_keyboard}], ai: [{car_id, name, skill}],
##   return_to }

var track: Track
var race: RaceManager
var weather: WeatherController
var split: SplitScreen
var post_fx: PostFX
var sun: DirectionalLight3D
var world_env: WorldEnvironment
var pause_menu: CanvasLayer
var player_entrants: Array = []
var all_cars: Array = []
var _cfg: Dictionary = {}
var _paused := false
var _elapsed := 0.0
var _lod_tick := 0
var _split_idx_hint := {}
var _floodlights: Array = []


func _ready() -> void:
	_cfg = App.race_config
	if _cfg.is_empty():
		push_error("RaceWorld: no race config")
		App.quit_to_menu()
		return
	get_tree().paused = false

	track = Track.new()
	track.name = "Track"
	add_child(track)
	if not track.load_track(String(_cfg.get("track_id", ""))):
		push_error("RaceWorld: track load failed")
		App.quit_to_menu()
		return

	var settings: Dictionary = SaveSystem.settings()
	post_fx = PostFX.new()
	add_child(post_fx)
	world_env = post_fx.build(settings)
	add_child(world_env)
	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_split_1 = 0.06
	sun.directional_shadow_split_2 = 0.18
	sun.directional_shadow_split_3 = 0.45
	sun.directional_shadow_max_distance = 260.0
	sun.directional_shadow_fade_start = 0.85
	sun.directional_shadow_blend_splits = true
	sun.shadow_bias = 0.03
	sun.shadow_normal_bias = 1.2
	sun.light_angular_distance = 0.5
	sun.light_volumetric_fog_energy = 1.4
	add_child(sun)

	_spawn_cars()

	weather = WeatherController.new()
	weather.name = "Weather"
	add_child(weather)
	weather.setup(
		world_env.environment,
		sun,
		world_env.environment.sky.sky_material as ShaderMaterial,
		track,
		all_cars
	)
	weather.set_time_of_day(float(_cfg.get("time_of_day", 14.0)))
	weather.set_schedule(_cfg.get("weather_schedule", []))
	weather.set_preset(String(_cfg.get("weather", "clear")), 0.1)
	weather.set_time_of_day(float(_cfg.get("time_of_day", 14.0)))
	for l in _floodlights:
		weather.register_floodlight(l)
	weather.update(0.0, 0.0, Vector3.ZERO)

	split = SplitScreen.new()
	split.name = "SplitScreen"
	add_child(split)
	split.build(player_entrants.map(func(e): return {"player_index": e.player_index, "car": e.car}))
	for i in player_entrants.size():
		var e: RaceManager.Entrant = player_entrants[i]
		e.car.set_meta("camera_rig", split.rigs[i])
		split.rigs[i].follow(e.car, 1.0)
		split.rigs[i].snap()
		var hud: HUD = split.huds[i]
		hud.bind(e, race)
		post_fx.attach_post(split.viewports[i], settings)
	var root_vp := get_viewport()
	post_fx.apply_aa(root_vp, settings)
	for vp in split.viewports:
		post_fx.apply_aa(vp, settings)

	_build_pause_menu()
	AudioDirector.play_music(String(_cfg.get("music", "music_race_01")), 2.0)


func _spawn_cars() -> void:
	var players_cfg: Array = _cfg.get("players", [])
	var ai_cfg: Array = _cfg.get("ai", [])
	var entrants: Array[RaceManager.Entrant] = []
	var slot := 0
	var grid_total := players_cfg.size() + ai_cfg.size()
	for p in players_cfg:
		var car := CarFactory.create(String(p.get("car_id", "")))
		if car == null:
			push_error("RaceWorld: could not build player car %s" % p.get("car_id", ""))
			continue
		car.is_player = true
		car.player_index = int(p.get("player_index", 0))
		car.add_to_group("cars")
		add_child(car)
		var e := RaceManager.Entrant.new()
		e.car = car
		e.car_id = String(p.get("car_id", ""))
		e.driver = String(p.get("name", "Player %d" % (e.player_index + 1)))
		e.is_player = true
		e.player_index = car.player_index
		e.device = int(p.get("device", -1))
		e.grid_slot = slot
		car.input = PlayerInput.new(
			e.device, bool(p.get("use_keyboard", false)) and players_cfg.size() == 1
		)
		_add_headlights(car)
		entrants.append(e)
		player_entrants.append(e)
		all_cars.append(car)
		slot += 1
	for a in ai_cfg:
		var car := CarFactory.create(String(a.get("car_id", "")))
		if car == null:
			continue
		car.add_to_group("cars")
		add_child(car)
		var e := RaceManager.Entrant.new()
		e.car = car
		e.car_id = String(a.get("car_id", ""))
		e.driver = String(a.get("name", "Rival"))
		e.skill = float(a.get("skill", 0.75))
		e.grid_slot = slot
		e.ai = AIInput.new(track, car, e.skill, hash(e.driver))
		car.input = e.ai
		_add_headlights(car)
		entrants.append(e)
		all_cars.append(car)
		slot += 1
	if bool(_cfg.get("reverse_grid", false)):
		for e in entrants:
			e.grid_slot = grid_total - 1 - e.grid_slot
	# paint rivals so the player's car is distinguishable
	for i in entrants.size():
		var e := entrants[i]
		if not e.is_player:
			_tint_body(e.car, _rival_color(i))
	race = RaceManager.new()
	race.name = "RaceManager"
	add_child(race)
	race.setup(track, _cfg, entrants)
	race.race_finished.connect(_on_race_finished)
	for e in entrants:
		track.place_car(e.car, e.grid_slot)
		e.spline_idx = track.nearest_index(e.car.global_position)
	# floodlights from prop instances
	if track.prop_fields.has("flood_light"):
		var field: PropField = track.prop_fields["flood_light"]
		var mm: MultiMesh = field.get_child(0).multimesh
		var n := mini(mm.instance_count, 40)
		for i in n:
			var t := mm.get_instance_transform(i)
			var l := SpotLight3D.new()
			l.position = (
				t.origin + Vector3.UP * float(AssetDB.prop("flood_light").get("height_m", 9.0))
			)
			l.spot_range = 55.0
			l.spot_angle = 55.0
			l.light_energy = 0.0
			l.light_color = Color(1.0, 0.97, 0.9)
			l.shadow_enabled = false
			l.light_volumetric_fog_energy = 1.2
			l.look_at_from_position(
				l.position, t.origin + Vector3(0, 0, 1) * 0.0 + (t.basis.z * 12.0), Vector3.UP
			)
			add_child(l)
			_floodlights.append(l)


func _rival_color(i: int) -> Color:
	var palette := [
		Color(0.75, 0.1, 0.12),
		Color(0.1, 0.25, 0.7),
		Color(0.95, 0.75, 0.1),
		Color(0.15, 0.5, 0.25),
		Color(0.6, 0.6, 0.65),
		Color(0.85, 0.4, 0.05),
		Color(0.5, 0.1, 0.6),
		Color(0.9, 0.9, 0.92),
		Color(0.1, 0.6, 0.65),
		Color(0.4, 0.4, 0.1)
	]
	return palette[i % palette.size()]


func _tint_body(car: Car, color: Color) -> void:
	if car.body_root == null:
		return
	for mi: MeshInstance3D in car.body_root.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s)
			if mat is BaseMaterial3D:
				var m: BaseMaterial3D = (mat as BaseMaterial3D).duplicate()
				var name := m.resource_name.to_lower()
				if (
					name.contains("paint")
					or name.contains("body")
					or name.contains("carpaint")
					or name.contains("colour")
					or name.contains("color")
				):
					m.albedo_color = m.albedo_color.lerp(color, 0.75)
				mi.set_surface_override_material(s, m)


func _add_headlights(car: Car) -> void:
	var lights: Array = []
	var size: Array = car.spec.get("body_size", [1.9, 1.2, 4.4])
	for side in [-1.0, 1.0]:
		var l := SpotLight3D.new()
		l.position = Vector3(side * float(size[0]) * 0.32, 0.65, -float(size[2]) * 0.45)
		l.spot_range = 45.0
		l.spot_angle = 32.0
		l.light_energy = 0.0
		l.light_color = Color(1.0, 0.95, 0.85)
		l.light_volumetric_fog_energy = 2.5
		l.shadow_enabled = false
		l.spot_attenuation = 1.2
		l.rotation_degrees.x = -8.0
		car.add_child(l)
		lights.append(l)
	car.set_meta("headlights", lights)


func _build_pause_menu() -> void:
	pause_menu = PauseMenu.new()
	pause_menu.name = "PauseMenu"
	add_child(pause_menu)


func _process(delta: float) -> void:
	if race == null:
		return
	_elapsed += delta
	# player camera + inputs
	for i in player_entrants.size():
		var e: RaceManager.Entrant = player_entrants[i]
		var rig := split.rigs[i]
		var pin: PlayerInput = e.car.input if e.car.input is PlayerInput else null
		if pin != null and race.state == "racing" and not e.finished:
			if pin.just_pressed("camera"):
				rig.cycle_mode()
			rig.look_back = pin.holding("look_back")
		rig.follow(e.car, delta)
		split.huds[i].update_hud(delta)
	# weather + LOD
	var cam_pos: Vector3 = (
		split.rigs[0].camera.global_position if not split.rigs.is_empty() else Vector3.ZERO
	)
	weather.update(delta, race.race_clock, cam_pos)
	_lod_tick += 1
	if _lod_tick % 10 == 0:
		var cams := split.cameras()
		for f in track.prop_fields.values():
			f.update_lod(cams)
	# speed blur on each viewport's post pass, proportional to the player's speed
	var n := split.viewports.size()
	for i in n:
		if i < player_entrants.size():
			var sp: float = (
				clampf((absf(player_entrants[i].car.speed_ms) - 40.0) / 80.0, 0.0, 1.0) * 0.6
			)
			if bool(SaveSystem.settings().get("motion_blur", true)):
				(post_fx.post_layers[i]["material"] as ShaderMaterial).set_shader_parameter(
					"speed_blur", sp
				)
	# pause / restart
	for e in player_entrants:
		if e.car.input is PlayerInput:
			var pin: PlayerInput = e.car.input
			var want_pause := pin.just_pressed("pause") if pin.device >= 0 else false
			if pin.use_keyboard:
				want_pause = want_pause or Input.is_action_just_pressed("pause")
			if want_pause and not _paused:
				_set_paused(true)


func _unhandled_input(event: InputEvent) -> void:
	if (
		event.is_action_pressed("pause")
		and not _paused
		and race != null
		and race.state != "finished"
	):
		_set_paused(true)


func _set_paused(p: bool) -> void:
	_paused = p
	get_tree().paused = p
	pause_menu.visible = p
	if p:
		pause_menu.open()


func _on_race_finished(results: Array) -> void:
	var cfg := _cfg
	# persist campaign progress
	var event: Dictionary = cfg.get("event", {})
	if not event.is_empty():
		var pr: Dictionary = {}
		for r in results:
			if r.get("is_player", false):
				pr = r
		if not pr.is_empty():
			var stars := int(pr.get("stars", 0))
			var ch := Campaign.championship_of_event(String(event.get("id", "")))
			SaveSystem.record_result(
				String(event.get("id", "")),
				stars,
				float(pr.get("best_lap", 0.0)),
				int(pr.get("position", 99)),
				float(pr.get("total_time", 0.0)),
				int(pr.get("points", 0)),
				String(ch.get("id", ""))
			)
			SaveSystem.add_credits(Campaign.reward_credits(event, stars))
	App.race_finished(results)
