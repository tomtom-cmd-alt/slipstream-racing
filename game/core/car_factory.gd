class_name CarFactory
## Builds a playable Car from a manifest car id: body GLB, Blender collision hull,
## VehicleWheel3D nodes (from named wheel meshes or derived from the body bounds),
## surface raycasts, audio and particle effects.


static func create(car_id: String) -> Car:
	var spec: Dictionary = AssetDB.car(car_id)
	if spec.is_empty():
		push_error("CarFactory: unknown car id %s" % car_id)
		return null
	var cls: Dictionary = AssetDB.classes.get(String(spec.get("class", "gt")), {})
	var car := Car.new()
	car.setup(spec, cls)

	var body_path := "res://assets/models/cars/%s/%s.glb" % [car_id, car_id]
	if not ResourceLoader.exists(body_path):
		push_error("CarFactory: body mesh missing %s" % body_path)
		return null
	var inst: Node3D = (load(body_path) as PackedScene).instantiate()
	inst.name = "Body"

	# --- wheels -------------------------------------------------------------------
	var wheel_names: Dictionary = (
		spec.get("wheel_nodes", {}) if spec.get("wheel_nodes") != null else {}
	)
	var radius := float(spec.get("wheel_radius_m", 0.34))
	var rest := float(cls.get("wheel_rest_length", 0.3))
	var travel := float(cls.get("suspension_travel", 0.2))
	var wheel_mesh_nodes: Dictionary = {}
	for key in ["fl", "fr", "rl", "rr"]:
		var n: Node3D = (
			_find_node(inst, String(wheel_names.get(key, ""))) if wheel_names.has(key) else null
		)
		if n != null:
			wheel_mesh_nodes[key] = n
	var bbox := _combined_aabb(inst)
	var size := bbox.size
	var track_w := float(spec.get("track_width_m", size.x * 0.86))
	var wheelbase := float(spec.get("wheelbase_m", size.z * 0.6))
	if wheel_mesh_nodes.size() == 4:
		var fl: Node3D = wheel_mesh_nodes["fl"]
		var fr: Node3D = wheel_mesh_nodes["fr"]
		track_w = absf(_relative(fl, inst).origin.x - _relative(fr, inst).origin.x)
		wheelbase = absf(
			_relative(fl, inst).origin.z - _relative(wheel_mesh_nodes["rl"], inst).origin.z
		)
		var wb: Node3D = wheel_mesh_nodes["fl"]
		var mesh_aabb := _combined_aabb(wb)
		radius = (
			maxf(mesh_aabb.size.y, mesh_aabb.size.x) * 0.5 if mesh_aabb.size.y > 0.01 else radius
		)
	var positions := {
		"fl": Vector3(-track_w * 0.5, 0, -wheelbase * 0.5),
		"fr": Vector3(track_w * 0.5, 0, -wheelbase * 0.5),
		"rl": Vector3(-track_w * 0.5, 0, wheelbase * 0.5),
		"rr": Vector3(track_w * 0.5, 0, wheelbase * 0.5),
	}
	var height := float(spec.get("height_offset_m", 0.0))
	var order := ["fl", "fr", "rl", "rr"]
	for key in order:
		var wheel := VehicleWheel3D.new()
		wheel.name = "Wheel_" + key
		wheel.wheel_radius = radius
		wheel.wheel_rest_length = rest
		wheel.suspension_travel = travel
		wheel.suspension_stiffness = float(cls.get("suspension_stiffness", 40.0))
		wheel.suspension_max_force = car.mass * 9.81 * 8.0
		wheel.damping_compression = float(cls.get("damping_compression", 2.4))
		wheel.damping_relaxation = float(cls.get("damping_relaxation", 3.2))
		wheel.wheel_roll_influence = float(cls.get("wheel_roll_influence", 0.3))
		wheel.wheel_friction_slip = float(cls.get("friction_slip_road", 2.4))
		wheel.use_as_steering = key.begins_with("f")
		wheel.use_as_traction = (
			String(spec.get("drivetrain", "rwd")) == "awd" or not key.begins_with("f")
		)
		var pos: Vector3 = positions[key]
		# the spring settles g/(4k) below its rest length, so lift the hardpoint by that amount
		# to keep the model's pivot (ground level) at y≈0 when the car is at rest
		var settle := 9.81 / (4.0 * maxf(1.0, float(cls.get("suspension_stiffness", 80.0))))
		pos.y = radius + rest - settle + height
		wheel.position = pos
		car.add_wheel(wheel)
		if wheel_mesh_nodes.has(key):
			var mesh_node: Node3D = wheel_mesh_nodes[key]
			var rel := _relative(mesh_node, inst)
			# the wheel mesh spins with the physics wheel; keep only its rotation offset
			mesh_node.get_parent().remove_child(mesh_node)
			mesh_node.owner = null
			var spin_fix := float(spec.get("wheel_mesh_roll_deg", 0.0))
			mesh_node.transform = Transform3D(
				Basis(Vector3(1, 0, 0), deg_to_rad(spin_fix)), Vector3.ZERO
			)
			wheel.add_child(mesh_node)
		# surface probe: raycast straight down from the wheel origin
		var ray := RayCast3D.new()
		ray.name = "SurfaceRay_" + key
		ray.position = pos
		ray.collision_mask = 1 | 2 | 4
		ray.enabled = true
		car.add_surface_ray(ray)

	# --- collision hull -------------------------------------------------------------
	var hull_path := "res://assets/models/cars/%s/%s_hull.glb" % [car_id, car_id]
	var shape: ConvexPolygonShape3D = null
	if ResourceLoader.exists(hull_path):
		var hull_inst: Node3D = (load(hull_path) as PackedScene).instantiate()
		var hm := _first_mesh(hull_inst)
		if hm != null:
			shape = hm.mesh.create_convex_shape(true, true)
		hull_inst.queue_free()
	if shape == null:
		push_warning(
			(
				"CarFactory: %s has no Blender hull; deriving a convex shape from the body mesh"
				% car_id
			)
		)
		var bm := _first_mesh(inst)
		if bm != null:
			shape = bm.mesh.create_convex_shape(true, true)
	if shape == null:
		push_error("CarFactory: no mesh for %s" % car_id)
		return null
	var cs := CollisionShape3D.new()
	cs.shape = shape
	car.add_child(cs)

	# --- body visuals ---------------------------------------------------------------
	var meshes: Array[Node3D] = []
	for child in inst.get_children():
		if child is Node3D:
			meshes.append(child)
	car.set_body_visual(inst, meshes)
	car.suspension_origin_y = radius + rest + height

	# --- audio + effects ------------------------------------------------------------
	var engine_node := CarAudio.new()
	engine_node.setup(car, true)
	car.add_child(engine_node)
	var tyre_node := CarAudio.new()
	tyre_node.setup(car, false)
	car.add_child(tyre_node)
	car.attach_audio(engine_node, tyre_node)
	var fx := CarEffects.new()
	car.add_child(fx)
	car.effects = fx
	return car


static func _find_node(root: Node, node_name: String) -> Node3D:
	if node_name.is_empty():
		return null
	var n := root.find_child(node_name, true, false)
	if n is Node3D:
		return n
	# glTF import may suffix duplicates ("WheelFL_001"); search by prefix
	for child in root.find_children("*", "Node3D", true, false):
		if String(child.name).begins_with(node_name):
			return child
	return null


static func _relative(node: Node3D, root: Node3D) -> Transform3D:
	var t := Transform3D()
	var cur: Node = node
	while cur != null and cur != root and cur is Node3D:
		t = (cur as Node3D).transform * t
		cur = cur.get_parent()
	return t


static func _first_mesh(root: Node) -> MeshInstance3D:
	for child in root.find_children("*", "MeshInstance3D", true, false):
		return child
	return null


static func _combined_aabb(root: Node3D) -> AABB:
	var result := AABB()
	var first := true
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		var rel := _relative(mi, root)
		var ab := rel * mi.get_aabb()
		if first:
			result = ab
			first = false
		else:
			result = result.merge(ab)
	return result
