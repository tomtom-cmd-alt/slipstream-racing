class_name PropField
extends MultiMeshInstance3D
## GPU-instanced prop field: every instance of one prop type is drawn through two
## MultiMeshes — LOD0 near the active cameras, LOD1 beyond `near_distance` — so a
## four-player splitscreen only pays for the detail each viewport can see.

var prop_id := ""
var near_distance := 110.0
var _near: MultiMeshInstance3D = null
var _far: MultiMeshInstance3D = null
var _transforms: Array[Transform3D] = []
var _near_set := PackedInt32Array()
var _far_set := PackedInt32Array()
var _lod_near: Mesh = null
var _lod_far: Mesh = null
var _ticker := 0
var _mesh_aabb := AABB()


func build(p_prop_id: String, spec: Dictionary, instances: Array) -> bool:
	prop_id = p_prop_id
	var lod0_path := String(
		spec.get("glb", "res://assets/models/props/%s/%s.glb" % [prop_id, prop_id])
	)
	if not ResourceLoader.exists(lod0_path):
		push_warning("PropField: missing %s" % lod0_path)
		return false
	_lod_near = _merged_mesh(lod0_path)
	# far field: LOD2 when the pipeline produced one, otherwise LOD1
	var far_path := String(spec.get("lod2_file", ""))
	if far_path.is_empty():
		far_path = String(spec.get("lod1_file", ""))
	_lod_far = null
	if not far_path.is_empty():
		# staged tree mirrors assets/ under res://assets/ — do not strip the prefix
		var res_path := "res://" + far_path if not far_path.begins_with("res://") else far_path
		if ResourceLoader.exists(res_path):
			_lod_far = _merged_mesh(res_path)
	if _lod_far == null:
		_lod_far = _lod_near
	for raw in instances:
		var a: Array = raw
		var pos := Vector3(float(a[0]), float(a[1]), float(a[2]))
		var quat := Quaternion(float(a[3]), float(a[4]), float(a[5]), float(a[6]))
		var s := float(a[7]) if a.size() > 7 else 1.0
		_transforms.append(Transform3D(Basis(quat).scaled(Vector3(s, s, s)), pos))
	_near = _make_mm(_lod_near)
	_far = _make_mm(_lod_far)
	# visible from the first frame: everything in the far field until the first LOD pass splits it
	var all := PackedInt32Array()
	all.resize(_transforms.size())
	for i in all.size():
		all[i] = i
	_apply(_near, PackedInt32Array())
	_apply(_far, all)
	custom_aabb = _bounds()
	return true


func _merged_mesh(path: String) -> Mesh:
	## Bakes every MeshInstance3D in the GLB (with its transform) into one ArrayMesh
	## so the whole prop is a single draw batch per surface.
	var inst: Node3D = (load(path) as PackedScene).instantiate()
	var out := ArrayMesh.new()
	var surfaces := 0
	for mi: MeshInstance3D in inst.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		var rel := _rel(mi, inst)
		for s in mi.mesh.get_surface_count():
			var st := SurfaceTool.new()
			st.create_from(mi.mesh, s)
			st.append_from(mi.mesh, s, Transform3D())  # keeps the surface's own arrays
			var xf := Transform3D()
			# apply the node transform to every vertex by rebuilding via append_from
			var tmp := st.commit(null)
			var st2 := SurfaceTool.new()
			st2.append_from(tmp, 0, rel)
			st2.commit(out)
			surfaces += 1
	inst.queue_free()
	return out if surfaces > 0 else null


func _rel(node: Node3D, root: Node3D) -> Transform3D:
	var t := Transform3D()
	var cur: Node = node
	while cur != null and cur != root and cur is Node3D:
		t = (cur as Node3D).transform * t
		cur = cur.get_parent()
	return t


func _make_mm(mesh: Mesh) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = _transforms.size()
	for i in _transforms.size():
		mm.set_instance_transform(i, _transforms[i])
	var node := MultiMeshInstance3D.new()
	node.name = "Near" if mesh == _lod_near else "Far"
	node.multimesh = mm
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(node)
	return node


func _bounds() -> AABB:
	var b := AABB()
	var first := true
	for t in _transforms:
		var ab := AABB(t.origin - Vector3(4, 4, 4), Vector3(8, 8, 8))
		if first:
			b = ab
			first = false
		else:
			b = b.merge(ab)
	return b


func update_lod(cameras: Array, force: bool = false) -> void:
	## Reassign instances between the near and far multimeshes based on camera distances.
	_ticker += 1
	if _ticker % 6 != 0 and not force and _ticker > 1:
		return
	if cameras.is_empty():
		return
	var pos_list := PackedVector3Array()
	for i in _transforms.size():
		pos_list.append(_transforms[i].origin)
	var near_sq := near_distance * near_distance
	var new_near := PackedInt32Array()
	var new_far := PackedInt32Array()
	var temp := PackedInt32Array()
	temp.resize(pos_list.size())
	for cam in cameras:
		var cp: Vector3 = cam.global_position
		for i in pos_list.size():
			if pos_list[i].distance_squared_to(cp) < near_sq:
				temp[i] = 1
	for i in pos_list.size():
		if temp[i] == 1:
			new_near.append(i)
		else:
			new_far.append(i)
	if new_near == _near_set and new_far == _far_set:
		return
	_near_set = new_near
	_far_set = new_far
	_apply(_near, _near_set)
	_apply(_far, _far_set)


func _apply(node: MultiMeshInstance3D, indices: PackedInt32Array) -> void:
	var mm := node.multimesh
	mm.instance_count = indices.size()
	for k in indices.size():
		mm.set_instance_transform(k, _transforms[indices[k]])
	mm.visible_instance_count = indices.size()


func instance_count() -> int:
	return _transforms.size()
