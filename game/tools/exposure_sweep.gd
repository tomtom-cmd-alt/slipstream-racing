extends Node
## Exposure sweep for the art-direction pass on the GPU-less sandbox:
##
##   godot --path game res://tools/ExposureSweep.tscn -- --out=/tmp/render [--w=640 --h=360]
##
## Renders the same race frame under several ambient / HDRI / bloom-threshold / exposure
## settings so the global brightness can be chosen from real renders. Verification tooling
## only; it does not change the game.

var out_dir := ProjectSettings.globalize_path("res://../build/render")
var combos := [
	{"label": "base"},
]


func _ready() -> void:
	get_tree().current_scene = null
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out_dir = a.trim_prefix("--out=")
	print("[sweep] mkdir ", out_dir, " -> ", DirAccess.make_dir_recursive_absolute(out_dir))
	call_deferred("_run")


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame


func _run() -> void:
	var cars := AssetDB.cars
	var car_id := String(cars[0].get("car_id", ""))
	var players: Array = [
		{"car_id": car_id, "device": -1, "name": "Player 1", "use_keyboard": true}
	]
	var ai: Array = []
	for i in 7:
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
		"grid_size": 8,
		"weather": "clear",
		"time_of_day": 14.0,
		"players": players,
		"ai": ai,
	}
	var world: Node = (load("res://world/RaceWorld.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(world)
	get_tree().current_scene = world
	await _frames(3)
	var env: Environment = world.world_env.environment
	var sky: ShaderMaterial = env.sky.sky_material
	for i in combos.size():
		var c: Dictionary = combos[i]
		world.sun.shadow_enabled = c["label"] != "no-shadow"
		env.sdfgi_enabled = c["label"] != "no-sdfgi"
		env.volumetric_fog_enabled = c["label"] != "no-volfog"
		sky.set_shader_parameter("cloud_coverage", 0.0 if c["label"] == "no-clouds" else 0.38)
		for f in world.track.prop_fields.values():
			f.visible = c["label"] != "no-props"
		var t0 := Time.get_ticks_msec()
		await RenderingServer.frame_post_draw
		await _frames(1)
		await RenderingServer.frame_post_draw
		print("[sweep] %s frame_ms=%d" % [c["label"], (Time.get_ticks_msec() - t0) / 2])
		var img := get_viewport().get_texture().get_image()
		var err := img.save_png("%s/expo_%d.png" % [out_dir, i])
		print("[sweep] save -> ", err, " size=", img.get_size())
		print(
			(
				"[sweep] %d %s sky=%s road=%s"
				% [i, c["label"], img.get_pixel(320, 20), img.get_pixel(300, 330)]
			)
		)
	get_tree().quit(0)
