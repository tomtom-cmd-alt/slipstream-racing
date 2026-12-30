class_name Track
extends Node3D
## Loads a generated track (game/data/tracks/<id>/track.json + track.glb): builds the
## physical surfaces (per-mesh collision layers + surface metadata), swaps the road
## onto the wet-asphalt shader, instantiates prop fields, and exposes spline queries
## used by the AI, race manager and HUD minimap.

const ROAD_SHADER := "res://shaders/road_wet.gdshader"

var data: Dictionary = {}
var id := ""
var display_name := ""
var points := PackedVector3Array()
var tangents := PackedVector3Array()
var lefts := PackedVector3Array()
var curvature := PackedFloat32Array()
var banking_deg := PackedFloat32Array()
var count := 0
var spacing := 2.0
var length_m := 0.0
var laps_default := 5
var prop_fields: Dictionary = {}
var road_material: ShaderMaterial = null
var model_root: Node3D = null
var _grid: Array = []


func load_track(track_id: String, with_model: bool = true) -> bool:
	id = track_id
	var json_path := "res://data/tracks/%s/track.json" % track_id
	if not FileAccess.file_exists(json_path):
		push_error("Track: missing %s" % json_path)
		return false
	if not load_data(JSON.parse_string(FileAccess.get_file_as_string(json_path)), track_id):
		return false
	if with_model:
		_load_model()
		_build_props()
	return true


## Fills the spline arrays from a track.json dictionary. Shared by the game and the
## headless tests (which run without the GLB).
func load_data(json: Dictionary, track_id: String) -> bool:
	data = json
	id = track_id
	display_name = String(data.get("name", track_id))
	length_m = float(data.get("length_m", 0.0))
	laps_default = int(data.get("laps_default", 5))
	_grid = data.get("grid", [])
	var spline: Array = data.get("spline", [])
	count = spline.size()
	if count < 10:
		push_error("Track %s: spline too short" % track_id)
		return false
	points.resize(count)
	tangents.resize(count)
	lefts.resize(count)
	curvature.resize(count)
	banking_deg.resize(count)
	for i in count:
		var row: Array = spline[i]
		points[i] = Vector3(float(row[0]), float(row[1]), float(row[2]))
		banking_deg[i] = float(row[6]) if row.size() > 6 else 0.0
	spacing = length_m / float(count)
	for i in count:
		var prev := points[(i - 1 + count) % count]
		var next := points[(i + 1) % count]
		var t := next - prev
		t.y = 0.0
		t = t.normalized()
		tangents[i] = t
		lefts[i] = Vector3(t.z, 0.0, -t.x)
	for i in count:
		var t0 := tangents[(i - 2 + count) % count]
		var t1 := tangents[(i + 2) % count]
		var dtheta := t0.signed_angle_to(t1, Vector3.UP)  # + = turning right
		curvature[i] = dtheta / (4.0 * spacing)
	return true


func _load_model() -> void:
	var glb_path := "res://data/tracks/%s/track.glb" % id
	if not ResourceLoader.exists(glb_path):
		push_error("Track: missing %s" % glb_path)
		return
	model_root = (load(glb_path) as PackedScene).instantiate()
	model_root.name = "TrackModel"
	add_child(model_root)
	var sets: Dictionary = data.get("materials", {})
	var wet_shader: Shader = load(ROAD_SHADER)
	for mi: MeshInstance3D in model_root.find_children("*", "MeshInstance3D", true, false):
		var surface := _surface_for(String(mi.name))
		var body := StaticBody3D.new()
		body.name = "Col_" + String(mi.name)
		body.set_meta("surface", surface)
		body.collision_layer = _layer_for(surface)
		body.collision_mask = 0
		add_child(body)
		if mi.mesh != null:
			var cs := CollisionShape3D.new()
			var shape := mi.mesh.create_trimesh_shape()
			cs.shape = shape
			cs.transform = _relative_to(mi, model_root)
			body.add_child(cs)
		var mat_name := String(mi.name)
		if surface == "road" or surface == "pit":
			var set_id := String(sets.get(mat_name, "asphalt_02"))
			if set_id == "asphalt_02" and surface == "pit":
				set_id = "asphalt_pit_lane"
			road_material = _make_road_material(wet_shader, set_id)
			mi.material_override = road_material


func _surface_for(mesh_name: String) -> String:
	var n := mesh_name.to_lower()
	if n.begins_with("pit"):
		return "pit"
	if n.begins_with("kerb"):
		return "kerb"
	if n.begins_with("wall"):
		return "concrete"
	if n.begins_with("sand"):
		return "sand"
	if n.begins_with("road"):
		return "road"
	return "grass"


func _layer_for(surface: String) -> int:
	match surface:
		"road", "pit", "kerb":
			return 1
		"concrete":
			return 4
		_:
			return 2


func _relative_to(node: Node3D, root: Node3D) -> Transform3D:
	var t := Transform3D()
	var cur: Node = node
	while cur != null and cur != root and cur is Node3D:
		t = (cur as Node3D).transform * t
		cur = cur.get_parent()
	return t


func _make_road_material(shader: Shader, set_id: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	var base := "res://assets/textures/%s/" % set_id
	if ResourceLoader.exists(base + "albedo.jpg"):
		m.set_shader_parameter("albedo_tex", load(base + "albedo.jpg"))
	if ResourceLoader.exists(base + "normal.jpg"):
		m.set_shader_parameter("normal_tex", load(base + "normal.jpg"))
	if ResourceLoader.exists(base + "orm.jpg"):
		m.set_shader_parameter("orm_tex", load(base + "orm.jpg"))
	if ResourceLoader.exists("res://assets/textures/puddle_mask/puddle.jpg"):
		m.set_shader_parameter("puddle_tex", load("res://assets/textures/puddle_mask/puddle.jpg"))
	return m


func _build_props() -> void:
	var props: Dictionary = data.get("props", {})
	for prop_id in props.keys():
		var spec: Dictionary = AssetDB.prop(String(prop_id))
		if spec.is_empty():
			push_warning(
				"Track %s: prop %s not in asset database, skipping instances" % [id, prop_id]
			)
			continue
		var field := PropField.new()
		field.name = "Props_" + String(prop_id)
		add_child(field)
		if field.build(String(prop_id), spec, props[prop_id]):
			prop_fields[prop_id] = field
		else:
			field.queue_free()


func set_wetness(w: float) -> void:
	if road_material:
		road_material.set_shader_parameter("wetness", w)
		road_material.set_shader_parameter("rain_ripples", clampf(w - 0.3, 0.0, 1.0))


# --- spline queries -----------------------------------------------------------------


func position_at(i: int) -> Vector3:
	return points[((i % count) + count) % count]


func tangent_at(i: int) -> Vector3:
	return tangents[((i % count) + count) % count]


func lateral_at(i: int) -> Vector3:
	return lefts[((i % count) + count) % count]


func _wrap(i: int) -> int:
	return ((i % count) + count) % count


func index_at_distance(idx: int, dist: float) -> int:
	return _wrap(idx + int(round(dist / spacing)))


func distance_between(a: int, b: int) -> float:
	## Forward distance along the loop from index a to index b.
	var d := b - a
	d = ((d % count) + count) % count
	return float(d) * spacing


func nearest_index(pos: Vector3, hint: int = -1) -> int:
	if count == 0:
		return 0
	if hint < 0 or hint >= count:
		# coarse global search every 8 samples then refine
		var best := 0
		var best_d := INF
		for i in range(0, count, 8):
			var d := points[i].distance_squared_to(pos)
			if d < best_d:
				best_d = d
				best = i
		hint = best
	var window := 60
	var bi := hint
	var bd := INF
	for k in range(-window, window + 1):
		var i := _wrap(hint + k)
		var d2 := points[i].distance_squared_to(pos)
		if d2 < bd:
			bd = d2
			bi = i
	return bi


func progress_of(pos: Vector3, hint: int) -> float:
	var i := nearest_index(pos, hint)
	var p := points[i]
	var n := points[_wrap(i + 1)]
	var seg := n - p
	var seg_len2 := seg.length_squared()
	var frac := 0.0
	if seg_len2 > 0.0001:
		frac = clampf((pos - p).dot(seg) / seg_len2, 0.0, 1.0)
	return (float(i) + frac) * spacing


func heading_at(i: int) -> Vector3:
	return tangent_at(i)


func radius_ahead(idx: int, dist: float, window_m: float) -> float:
	## Minimum radius (m) of the track around the point `dist` metres ahead of idx.
	var c := index_at_distance(idx, dist)
	var w := maxi(1, int(window_m / spacing))
	var max_k := 0.0
	for k in range(-w, w + 1):
		max_k = maxf(max_k, absf(curvature[_wrap(c + k)]))
	return 1.0 / max_k if max_k > 1e-6 else 1e9


func curvature_ahead(idx: int, dist: float, window_m: float) -> float:
	var c := index_at_distance(idx, dist)
	var w := maxi(1, int(window_m / spacing))
	var acc := 0.0
	for k in range(-w, w + 1):
		acc += curvature[_wrap(c + k)]
	return acc / float(2 * w + 1)


func max_curvature_ahead(idx: int, from_m: float, to_m: float) -> float:
	var m := 0.0
	var d := from_m
	while d < to_m:
		m = maxf(m, absf(curvature[index_at_distance(idx, d)]))
		d += spacing * 3.0
	return m


func grid_slot(slot: int) -> Array:
	if _grid.is_empty():
		var i0 := 0
		return [position_at(i0) + lefts[i0] * (float(slot % 2) * 2.0 - 1.0) * 2.5, heading_at(i0)]
	var g: Array = _grid[slot % _grid.size()]
	return [
		Vector3(float(g[0]), float(g[1]), float(g[2])),
		Vector3(sin(float(g[3])), 0.0, -cos(float(g[3])))
	]


func place_car(car: Car, slot: int) -> void:
	var g := grid_slot(slot)
	car.place_on_track(g[0], g[1])


func reset_car(car: Car, hint: int) -> void:
	var i := nearest_index(car.global_position, hint)
	car.place_on_track(points[i] + Vector3.UP * 0.1, heading_at(i))
