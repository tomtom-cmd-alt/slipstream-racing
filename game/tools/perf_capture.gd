extends Node
## Performance capture — runs the real game for N seconds and records Godot's Performance
## monitors every frame into docs/verification/perf/<name>.json (+ summary.md):
##
##   godot --path game res://tools/PerfCapture.tscn -- --out=../docs/verification/perf \
##         --seconds=20 --players=1 --track=monza --name=race_1p
##
## On this GPU-less machine the renderer is lavapipe (software Vulkan), so the frame
## times are NOT representative of a real GPU; the capture still documents draw calls,
## primitives, objects, physics time and memory, which are hardware-independent.

const MONITORS := {
	"time_process_ms": Performance.TIME_PROCESS,
	"time_physics_ms": Performance.TIME_PHYSICS_PROCESS,
	"draw_calls": Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME,
	"primitives": Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME,
	"objects": Performance.RENDER_TOTAL_OBJECTS_IN_FRAME,
	"video_mem_bytes": Performance.RENDER_VIDEO_MEM_USED,
	"static_mem_bytes": Performance.MEMORY_STATIC,
	"nodes": Performance.OBJECT_NODE_COUNT,
}

const CAVEAT := (
	"Software rasteriser (no GPU). Frame times are not representative of hardware; "
	+ "draw calls, primitives, objects and physics time are."
)
var out_dir := "../docs/verification/perf"
var seconds := 20.0
var players := 1
var track_id := "monza"
var capture_name := "race"


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with("--out="):
			out_dir = a.trim_prefix("--out=")
		elif a.begins_with("--seconds="):
			seconds = float(a.trim_prefix("--seconds="))
		elif a.begins_with("--players="):
			players = int(a.trim_prefix("--players="))
		elif a.begins_with("--track="):
			track_id = a.trim_prefix("--track=")
		elif a.begins_with("--name="):
			capture_name = a.trim_prefix("--name=")
	call_deferred("_run")


func _run() -> void:
	# survive the scene change below: stop being the current scene
	get_tree().current_scene = null
	var cars := AssetDB.cars
	var car_id := String(cars[0].get("car_id", "")) if not cars.is_empty() else ""
	var players_list: Array = []
	for i in players:
		players_list.append(
			{
				"car_id": car_id,
				"device": -1,
				"name": "P%d" % (i + 1),
				"use_keyboard": false,
				"player_index": i
			}
		)
	var ai: Array = []
	for i in 7:
		ai.append(
			{
				"car_id": String(cars[(i + 1) % maxi(1, cars.size())].get("car_id", car_id)),
				"name": "Rival %d" % (i + 1),
				"skill": 0.8
			}
		)
	App.race_config = {
		"track_id": track_id,
		"format": "circuit",
		"laps": 99,
		"grid_size": players_list.size() + ai.size(),
		"weather": "clear",
		"time_of_day": 14.0,
		"players": players_list,
		"ai": ai,
		"return_to": "res://ui/screens/MainMenu.tscn"
	}
	get_tree().change_scene_to_file("res://world/RaceWorld.tscn")
	for _i in 10:
		await get_tree().process_frame
	var world := get_tree().current_scene
	if world == null or world.get("race") == null:
		push_error("[perf] race did not load")
		get_tree().quit(1)
		return
	world.race.state = "racing"
	world.race.countdown_t = 0.0
	for e in world.race.entrants:
		e.car.controls_enabled = true
	var samples: Array = []
	var t0 := Time.get_ticks_msec()
	while (Time.get_ticks_msec() - t0) / 1000.0 < seconds:
		await get_tree().process_frame
		var s := {}
		for k in MONITORS:
			s[k] = Performance.get_monitor(MONITORS[k])
		s["fps"] = Performance.get_monitor(Performance.TIME_FPS)
		samples.append(s)
	var stats := {}
	for k in samples[0]:
		var vals: Array = samples.map(func(x): return float(x[k]))
		vals.sort()
		var sum := 0.0
		for v in vals:
			sum += v
		stats[k] = {
			"mean": sum / vals.size(),
			"p50": vals[int(vals.size() * 0.5)],
			"p95": vals[mini(vals.size() - 1, int(vals.size() * 0.95))],
			"max": vals[vals.size() - 1],
			"min": vals[0]
		}
	# instancing bookkeeping
	var instancing := {
		"fields": 0, "instances": 0, "near_instances": 0, "far_instances": 0, "by_prop": {}
	}
	for id in world.track.prop_fields:
		var f: PropField = world.track.prop_fields[id]
		instancing["fields"] += 1
		instancing["instances"] += f.instance_count()
		instancing["by_prop"][id] = {
			"instances": f.instance_count(),
			"near": f._near.multimesh.instance_count,
			"far": f._far.multimesh.instance_count
		}
	var report := {
		"name": capture_name,
		"godot": Engine.get_version_info().string,
		"renderer": RenderingServer.get_current_rendering_method(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"api": RenderingServer.get_video_adapter_api_version(),
		"cpu": OS.get_processor_name(),
		"cpu_cores": OS.get_processor_count(),
		"resolution":
		[get_viewport().get_visible_rect().size.x, get_viewport().get_visible_rect().size.y],
		"players": players,
		"track": track_id,
		"cars": players_list.size() + ai.size(),
		"frames": samples.size(),
		"caveat": CAVEAT,
		"stats": stats,
		"instancing": instancing,
		"samples_every_10th": samples.filter(func(_x, i): return i % 10 == 0),
	}
	DirAccess.make_dir_recursive_absolute(out_dir)
	var f := FileAccess.open("%s/%s.json" % [out_dir, capture_name], FileAccess.WRITE)
	f.store_string(JSON.stringify(report, "  "))
	f.close()
	var md := (
		"## %s — %d players, %d cars, %s\n\n"
		% [capture_name, players, players_list.size() + ai.size(), track_id]
	)
	md += "| metric | mean | p95 | max |\n|---|---|---|---|\n"
	for k in [
		"time_process_ms",
		"time_physics_ms",
		"draw_calls",
		"primitives",
		"objects",
		"video_mem_bytes",
		"static_mem_bytes",
		"nodes"
	]:
		md += (
			"| %s | %.2f | %.2f | %.2f |\n"
			% [k, stats[k]["mean"], stats[k]["p95"], stats[k]["max"]]
		)
	md += (
		"\nGPU instancing: %d prop instances in %d MultiMesh fields (2 draw batches per field: LOD0 near / LOD1 far).\n\n"
		% [instancing["instances"], instancing["fields"]]
	)
	md += (
		"_Captured on `%s` via `%s` (%s). %s_\n"
		% [report["adapter"], report["renderer"], report["api"], report["caveat"]]
	)
	var m := FileAccess.open("%s/%s.md" % [out_dir, capture_name], FileAccess.WRITE)
	m.store_string(md)
	m.close()
	print(md)
	get_tree().quit(0)
