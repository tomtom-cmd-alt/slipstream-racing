extends Node
## Memory/feature diagnostic for the software-rendered verification runs:
##
##   godot --path game res://tools/DiagMem.tscn -- [--ai=7] [--steps=sdfgi,fog,ssr,ssil,glow,shadow] [--frames=3]
##
## Loads a race, prints Godot's render memory monitors and the process RSS after every
## step so an out-of-memory kill on the GPU-less sandbox can be attributed to a feature.
## Not part of the game; only used by the verification workflow.

var ai_count := 7
var steps := "sdfgi,fog,ssr,ssil,glow,shadow,cars"
var frames_per_step := 3
var pre := ""
var menu := false
var far := 0.0
var build := false


func _ready() -> void:
	get_tree().current_scene = null
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--ai="):
			ai_count = int(a.trim_prefix("--ai="))
		elif a.begins_with("--steps="):
			steps = a.trim_prefix("--steps=")
		elif a.begins_with("--frames="):
			frames_per_step = int(a.trim_prefix("--frames="))
		elif a.begins_with("--pre="):
			pre = a.trim_prefix("--pre=")
		elif a == "--menu":
			menu = true
		elif a == "--build":
			build = true
		elif a.begins_with("--far="):
			far = float(a.trim_prefix("--far="))
	call_deferred("_run")


func _rss_mb() -> float:
	var f := FileAccess.open("/proc/self/statm", FileAccess.READ)
	if f == null:
		return 0.0
	var pages := float(f.get_line().split(" ")[1])
	return pages * 4096.0 / (1024.0 * 1024.0)


func _report(tag: String) -> void:
	var static_mb := Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
	var vram_mb := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0
	var tex_mb := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0
	var buf_mb := Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0
	var draws := Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	var prims := int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1000.0)
	var objs := Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)
	print(
		(
			"[diag] %s rss=%.0fMB static=%.0fMB vram=%.0fMB tex=%.0fMB buf=%.0fMB draw=%d prim=%dk obj=%d"
			% [tag, _rss_mb(), static_mb, vram_mb, tex_mb, buf_mb, draws, prims, objs]
		)
	)


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame


func _run() -> void:
	_report("start")
	if build:
		await _build_steps()
		get_tree().quit(0)
		return
	if menu:
		get_tree().change_scene_to_file("res://ui/screens/MainMenu.tscn")
		for k in 12:
			await _frames(1)
			_report("menu-frame%d" % k)
		get_tree().quit(0)
		return
	var cars := AssetDB.cars
	var car_id := String(cars[0].get("car_id", ""))
	var players: Array = []
	players.append({"car_id": car_id, "device": -1, "name": "Player 1", "use_keyboard": true})
	var ai: Array = []
	for i in ai_count:
		ai.append(
			{
				"car_id": String(cars[(i + 1) % cars.size()].get("car_id", car_id)),
				"name": "R",
				"skill": 0.8
			}
		)
	App.race_config = {
		"track_id": "monza",
		"format": "circuit",
		"laps": 3,
		"grid_size": players.size() + ai.size(),
		"weather": "clear",
		"time_of_day": 14.0,
		"players": players,
		"ai": ai,
	}
	# instantiate manually so the diagnostic can strip parts of the world BEFORE the first
	# frame is rendered (change_scene_to_file would render one frame first)
	var world: Node = (load("res://world/RaceWorld.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(world)
	get_tree().current_scene = world
	var env: Environment = world.world_env.environment
	if pre != "":
		_apply(world, env, pre)
		_report("pre-applied")
	await _frames(1)
	_report("scene-ready")
	if far > 0.0:
		for r in world.split.rigs:
			r.camera.far = far
		_report("far-applied")
	await _frames(1)
	_report("frame1")
	await _frames(frames_per_step)
	_report("frames")
	for step in steps.split(","):
		_apply(world, env, step)
		await _frames(frames_per_step)
		_report("after-" + step)
	get_tree().quit(0)


## Re-creates RaceWorld's setup one block at a time (track → environment+sun → car → splitscreen
## viewports → weather → race manager), rendering two frames after each block.
func _build_steps() -> void:
	var world := Node3D.new()
	get_tree().root.add_child(world)
	var cam := Camera3D.new()
	cam.far = 1800.0
	world.add_child(cam)
	cam.current = true
	var track := Track.new()
	world.add_child(track)
	track.load_track("monza")
	cam.position = track.position_at(30) + Vector3(0, 6, 0)
	cam.look_at(track.position_at(40))
	await _frames(2)
	_report("build-track")
	var post_fx := PostFX.new()
	world.add_child(post_fx)
	var we: WorldEnvironment = post_fx.build(SaveSystem.settings())
	world.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 260.0
	sun.directional_shadow_blend_splits = true
	sun.light_angular_distance = 0.5
	sun.rotation_degrees = Vector3(-45, 40, 0)
	world.add_child(sun)
	await _frames(2)
	_report("build-env")
	var car := CarFactory.create(String(AssetDB.cars[0].get("car_id", "")))
	world.add_child(car)
	track.place_car(car, 0)
	car.controls_enabled = false
	await _frames(2)
	_report("build-car")
	var split := SplitScreen.new()
	world.add_child(split)
	split.build([{"player_index": 0, "car": car}])
	split.rigs[0].follow(car, 1.0)
	split.rigs[0].snap()
	cam.current = false
	await _frames(2)
	_report("build-split")
	var weather := WeatherController.new()
	world.add_child(weather)
	weather.setup(
		we.environment, sun, we.environment.sky.sky_material as ShaderMaterial, track, [car]
	)
	weather.set_preset("clear", 0.1)
	weather.set_time_of_day(14.0)
	await _frames(2)
	_report("build-weather")
	var race := RaceManager.new()
	world.add_child(race)
	var e := RaceManager.Entrant.new()
	e.car = car
	e.driver = "P"
	e.is_player = true
	race.setup(track, {"track_id": "monza", "format": "circuit", "laps": 3, "grid_size": 1}, [e])
	await _frames(2)
	_report("build-race")
	await _frames(6)
	_report("build-race+6")
	post_fx.apply_aa(split.viewports[0], SaveSystem.settings())
	await _frames(2)
	_report("build-aa")
	await _frames(6)
	_report("build-aa+6")


func _apply(world: Node, env: Environment, list: String) -> void:
	for step in list.split(","):
		match step:
			"sdfgi", "offsdfgi":
				env.sdfgi_enabled = step == "sdfgi"
			"fog", "offfog":
				env.volumetric_fog_enabled = step == "fog"
			"ssr", "offssr":
				env.ssr_enabled = step == "ssr"
			"ssil", "offssil":
				env.ssil_enabled = step == "ssil"
			"ssao", "offssao":
				env.ssao_enabled = step == "ssao"
			"glow", "offglow":
				env.glow_enabled = step == "glow"
			"shadow", "offshadow":
				world.sun.shadow_enabled = step == "shadow"
			"offrain", "norain":
				for e in world.weather.rain_emitters:
					if step == "norain":
						e.queue_free()
					else:
						e.visible = false
			"nofx", "offfx":
				for c in world.all_cars:
					for n in c.find_children("*", "GPUParticles3D", true, false):
						if step == "nofx":
							n.queue_free()
						else:
							n.visible = false
			"nolights", "offlights":
				for n in world.find_children("*", "Light3D", true, false):
					if n == world.sun:
						continue
					if step == "nolights":
						n.queue_free()
					else:
						n.visible = false
			"offweather":
				world.weather.set_process(false)
				world.weather.visible = false
			"offvp":
				for vp in world.split.viewports:
					vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
			"offrootaa":
				world.post_fx.apply_aa(
					world.get_viewport(), {"taa": false, "msaa": 0, "fxaa": false}
				)
			"offprops":
				for f in world.track.prop_fields.values():
					f.visible = false
			"offtrack":
				for c in world.track.get_children():
					if c is MeshInstance3D or c is MultiMeshInstance3D:
						c.visible = false
			"offcar":
				for c in world.all_cars:
					c.visible = false
			"nohud", "offhud":
				for vp in world.split.viewports:
					for cl in vp.find_children("*", "CanvasLayer", true, false):
						if step == "nohud":
							cl.queue_free()
						else:
							cl.visible = false
			"offflood":
				for l in world._floodlights:
					l.visible = false
			"cars":
				var n := 0
				for c in world.all_cars:
					if not c.is_player and n < 5:
						c.queue_free()
						n += 1
