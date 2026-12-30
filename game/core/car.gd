class_name Car
extends VehicleBody3D
## Arcade-sim car built on Godot's raycast vehicle (VehicleBody3D + VehicleWheel3D).
## Drivetrain: torque curve → automatic gearbox → engine force on the driven wheels.
## Also owns: surface-aware grip, aero drag + downforce, ABS, traction control, engine
## and tyre audio, and the per-car particle emitters (smoke / dust / spray / exhaust).

signal impacted(strength: float, other: Node)

var spec: Dictionary = {}
var cls: Dictionary = {}
var driver_name := "Driver"
var is_player := false
var player_index := -1
var input: RefCounted = null  # PlayerInput or AIInput — anything with read() -> Dictionary

var wheels: Array[VehicleWheel3D] = []  # FL, FR, RL, RR
var surface_rays: Array[RayCast3D] = []
var body_root: Node3D = null
var wheel_meshes: Array[Node3D] = []

var throttle := 0.0
var brake_input := 0.0
var steer := 0.0
var handbrake := false
var speed_ms := 0.0
var rpm := 900.0
var gear := 1
var top_speed_ms := 0.0
var engine_force_total := 0.0
var skid := 0.0
var surface := "road"
var on_all_wheels := true
var abs_active := false
var tc_active := false
var wetness := 0.0
var controls_enabled := false
var auto_drive := false
var max_speed_seen := 0.0
var suspension_origin_y := 0.0

var engine_audio: Node = null
var tyre_audio: Node = null
var effects: CarEffects = null
var _steer_target := 0.0
var _flip_timer := 0.0
var _ray_tickers := 0

const SURFACE_GRIP := {
	"road": 1.0,
	"pit": 1.0,
	"grass": 0.55,
	"gravel": 0.62,
	"sand": 0.4,
	"kerb": 0.95,
	"concrete": 0.9
}


func setup(p_spec: Dictionary, p_cls: Dictionary) -> void:
	spec = p_spec
	cls = p_cls
	name = "Car_" + String(spec.get("car_id", "car"))
	mass = float(spec.get("mass_kg", 1300.0))
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(
		0.0, float(spec.get("com_height_m", 0.42)), float(spec.get("com_offset_z_m", 0.0))
	)
	can_sleep = false
	contact_monitor = true
	max_contacts_reported = 6
	collision_layer = 2
	collision_mask = 1 | 2 | 4
	linear_damp = 0.0
	angular_damp = 0.0
	top_speed_ms = float(spec.get("top_speed_kmh", 300.0)) / 3.6
	body_entered.connect(_on_body_entered)


func add_wheel(node: VehicleWheel3D) -> void:
	add_child(node)
	wheels.append(node)


func add_surface_ray(ray: RayCast3D) -> void:
	add_child(ray)
	surface_rays.append(ray)


func set_body_visual(root: Node3D, meshes: Array[Node3D]) -> void:
	body_root = root
	add_child(root)
	wheel_meshes = meshes


func attach_audio(engine_node: Node, tyre_node: Node) -> void:
	engine_audio = engine_node
	tyre_audio = tyre_node


func forward() -> Vector3:
	return -global_transform.basis.z


func _physics_process(delta: float) -> void:
	var fwd := forward()
	speed_ms = linear_velocity.dot(fwd)
	max_speed_seen = maxf(max_speed_seen, linear_velocity.length())

	var inp: Dictionary = {"throttle": 0.0, "brake": 1.0, "steer": 0.0, "handbrake": false}
	if controls_enabled and input != null:
		inp = input.read()
	else:
		inp = {"throttle": 0.0, "brake": 1.0, "steer": 0.0, "handbrake": true}

	_update_drivetrain(delta, inp)
	_update_steering(delta, inp)
	_update_brakes(inp)
	_update_aero()
	_update_surface(delta)

	if engine_audio:
		engine_audio.update_engine(rpm, throttle, float(cls.get("redline_rpm", 8000.0)), speed_ms)
	if tyre_audio:
		tyre_audio.update_tyres(skid, surface, absf(speed_ms), wetness, handbrake)
	if effects:
		effects.update_effects(self, delta)


func _update_drivetrain(delta: float, inp: Dictionary) -> void:
	throttle = clampf(float(inp.get("throttle", 0.0)), 0.0, 1.0)
	var ratios: Array = cls.get("gear_ratios", [3.0, 2.0, 1.5, 1.15, 0.95, 0.8])
	var final_drive := float(cls.get("final_drive", 3.5))
	var redline := float(cls.get("redline_rpm", 8000.0))
	var idle := float(cls.get("idle_rpm", 900.0))
	var driven: Array = _driven_wheels()

	# wheel rpm → engine rpm in the current gear
	var wheel_rpm := 0.0
	var contacts := 0
	for i in driven:
		if wheels[i].is_in_contact():
			wheel_rpm += wheels[i].get_rpm()
			contacts += 1
	if contacts > 0:
		wheel_rpm /= contacts
	else:
		wheel_rpm = absf(speed_ms) / (TAU * float(spec.get("wheel_radius_m", 0.34))) * 60.0
	var target_rpm := (
		absf(wheel_rpm) * float(ratios[clampi(gear - 1, 0, ratios.size() - 1)]) * final_drive
	)
	rpm = lerpf(rpm, maxf(idle, target_rpm), clampf(delta * 9.0, 0.0, 1.0))

	# automatic gearbox
	if rpm > redline * 0.96 and gear < ratios.size():
		gear += 1
	elif gear > 1 and rpm < redline * 0.42:
		gear -= 1

	var torque := _torque_at(rpm, redline)
	var ratio := float(ratios[clampi(gear - 1, 0, ratios.size() - 1)])
	var force := (
		throttle
		* torque
		* ratio
		* final_drive
		* float(cls.get("drivetrain_efficiency", 0.85))
		/ float(spec.get("wheel_radius_m", 0.34))
	)
	# reverse gear when stopped and braking
	if speed_ms < 0.5 and float(inp.get("brake", 0.0)) > 0.5 and absf(target_rpm) < idle * 1.5:
		force = (
			-float(inp.get("brake", 0.0))
			* torque
			* 3.2
			* final_drive
			* 0.85
			/ float(spec.get("wheel_radius_m", 0.34))
		)
		gear = 0
	elif gear == 0 and (throttle > 0.1 or speed_ms > 0.5):
		gear = 1
	engine_force_total = force

	# traction control
	# traction control, layer 1: never ask the driven tyres for more force than they can carry
	# (Godot's raycast tyre allows ~2·μ·F_z forward per wheel before it slides)
	tc_active = false
	var v_now := linear_velocity.length()
	var downforce_now := (
		0.5
		* 1.225
		* float(cls.get("downforce_coeff", 1.6))
		* float(spec.get("downforce", 1.0))
		* v_now
		* v_now
	)
	var fz := mass * 9.81 / 4.0 + downforce_now / 4.0
	var mu := (
		float(cls.get("friction_slip_road", 1.0))
		* float(spec.get("grip", 1.0))
		* (1.0 - 0.18 * wetness)
	)
	var grip_cap := mu * 2.0 * fz * 0.9 * float(driven.size())
	if bool(cls.get("traction_control", true)) and force > 0.0:
		force = minf(force, grip_cap)
	# layer 2: proportional cut-back if a driven wheel is already sliding
	var skid_min := 1.0
	for i in driven:
		if wheels[i].is_in_contact():
			skid_min = minf(skid_min, wheels[i].get_skidinfo())
	if (
		bool(cls.get("traction_control", true))
		and skid_min < 0.9
		and absf(speed_ms) > 3.0
		and force > 0.0
	):
		force *= clampf(skid_min / 0.9, 0.5, 1.0)
		tc_active = true

	# top-speed limiter
	if speed_ms > top_speed_ms:
		force = minf(force, 0.0)

	var per_wheel := force / maxf(1.0, float(driven.size()))
	for i in 4:
		wheels[i].engine_force = per_wheel if driven.has(i) else 0.0
	skid = 1.0 - skid_min


func _driven_wheels() -> Array:
	match String(spec.get("drivetrain", "rwd")):
		"awd":
			return [0, 1, 2, 3]
		"fwd":
			return [0, 1]
		_:
			return [2, 3]


func _torque_at(r: float, redline: float) -> float:
	var peak := float(spec.get("torque_nm", 450.0))
	var x := clampf(r / redline, 0.0, 1.0)
	# smooth curve peaking around 62 % of redline
	var shape := (
		sin(clampf(x / 0.62, 0.0, 1.0) * PI * 0.5)
		if x < 0.62
		else 1.0 - 0.35 * pow((x - 0.62) / 0.38, 1.5)
	)
	return peak * maxf(0.18, shape)


func _update_steering(delta: float, inp: Dictionary) -> void:
	var max_deg := lerpf(
		float(cls.get("steer_max_deg_low", 34.0)),
		float(cls.get("steer_max_deg_high", 7.0)),
		clampf(absf(speed_ms) * 3.6 / float(cls.get("steer_high_speed_kmh", 260.0)), 0.0, 1.0)
	)
	_steer_target = clampf(float(inp.get("steer", 0.0)), -1.0, 1.0)
	var rate := (
		4.5 if signf(_steer_target) != signf(steer) or absf(_steer_target) < absf(steer) else 3.0
	)
	steer = move_toward(steer, _steer_target, rate * delta)
	# mild speed-scaled counter-steer assist to keep the rear planted
	var yaw := angular_velocity.y
	var assist := (
		clampf(-yaw * 0.08 * clampf(absf(speed_ms) / 40.0, 0.0, 1.0), -0.25, 0.25)
		* float(cls.get("steering_assist", 1.0))
	)
	var angle := (steer + assist) * deg_to_rad(max_deg)
	wheels[0].steering = angle
	wheels[1].steering = angle


func _update_brakes(inp: Dictionary) -> void:
	brake_input = clampf(float(inp.get("brake", 0.0)), 0.0, 1.0)
	handbrake = bool(inp.get("handbrake", false))
	var total := float(cls.get("brake_force_total", 34000.0)) * brake_input
	var bias := float(cls.get("brake_bias_front", 0.62))
	abs_active = false
	if bool(cls.get("abs", true)) and brake_input > 0.3 and absf(speed_ms) > 4.0:
		for i in 4:
			if wheels[i].is_in_contact() and wheels[i].get_skidinfo() < 0.9:
				abs_active = true
	if abs_active:
		total *= 0.55
	wheels[0].brake = total * bias * 0.5
	wheels[1].brake = total * bias * 0.5
	wheels[2].brake = total * (1.0 - bias) * 0.5
	wheels[3].brake = total * (1.0 - bias) * 0.5
	# handbrake: lock the rear wheels (large brake torque) and let them slide by lowering their
	# friction while locked — Godot 4.7's VehicleWheel3D has no dedicated handbrake property.
	if handbrake:
		var hb := float(cls.get("handbrake_force", 16000.0))
		wheels[2].brake = maxf(wheels[2].brake, hb)
		wheels[3].brake = maxf(wheels[3].brake, hb)


func _update_aero() -> void:
	var v := linear_velocity.length()
	var drag := (
		0.5 * 1.225 * float(cls.get("cd_a", 0.75)) * v * v
		+ float(cls.get("rolling_resistance", 14.0))
	)
	if v > 0.5:
		apply_central_force(-linear_velocity.normalized() * drag)
	# downforce along the car's own up axis (keeps the tyre load realistic in banking)
	var df := (
		0.5
		* 1.225
		* float(cls.get("downforce_coeff", 1.6))
		* float(spec.get("downforce", 1.0))
		* v
		* v
	)
	apply_central_force(-global_transform.basis.y * df)


func _update_surface(delta: float) -> void:
	var grip := 0.0
	var hits := 0
	var contacts := 0
	var surfaces: Dictionary = {}
	for i in 4:
		var ray := surface_rays[i]
		ray.target_position = Vector3(
			0,
			-(
				float(spec.get("wheel_radius_m", 0.34))
				+ float(cls.get("suspension_travel", 0.2))
				+ 0.6
			),
			0
		)
		if wheels[i].is_in_contact():
			contacts += 1
		var s := "road"
		if ray.is_colliding():
			var collider := ray.get_collider()
			if collider is Node and (collider as Node).has_meta("surface"):
				s = String((collider as Node).get_meta("surface"))
		surfaces[s] = int(surfaces.get(s, 0)) + 1
		grip += float(SURFACE_GRIP.get(s, 0.6))
		hits += 1
	on_all_wheels = contacts >= 3
	var base := float(cls.get("friction_slip_road", 2.4))
	var wet_grip := 1.0 - 0.18 * wetness
	for i in 4:
		var s2 := "road"
		var ray2 := surface_rays[i]
		if ray2.is_colliding():
			var c := ray2.get_collider()
			if c is Node and (c as Node).has_meta("surface"):
				s2 = String((c as Node).get_meta("surface"))
		var g := float(SURFACE_GRIP.get(s2, 0.6))
		if s2 == "road" or s2 == "pit":
			g *= wet_grip
		if handbrake and i >= 2:
			g *= 0.6
		wheels[i].wheel_friction_slip = base * g * float(spec.get("grip", 1.0))
	var avg := grip / maxf(1.0, float(hits))
	if avg >= 0.9:
		surface = "road"
	elif avg >= 0.55:
		surface = "grass"
	else:
		surface = "sand"
	_flip_check(delta)


func _flip_check(delta: float) -> void:
	if global_transform.basis.y.dot(Vector3.UP) < 0.25:
		_flip_timer += delta
	else:
		_flip_timer = 0.0


func is_flipped() -> bool:
	return _flip_timer > 1.5


func place_on_track(pos: Vector3, heading: Vector3, up: Vector3 = Vector3.UP) -> void:
	var fwd := heading.normalized()
	var right := up.cross(fwd).normalized()
	var real_up := fwd.cross(right).normalized()
	global_transform = Transform3D(Basis(right, real_up, -fwd), pos + up * 0.05)
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_flip_timer = 0.0


func _on_body_entered(body: Node) -> void:
	var rel := (
		(linear_velocity - (body as RigidBody3D).linear_velocity).length()
		if body is RigidBody3D
		else linear_velocity.length()
	)
	if rel > 2.0:
		impacted.emit(rel, body)


func state() -> Dictionary:
	return {
		"speed_ms": speed_ms,
		"rpm": rpm,
		"gear": gear,
		"throttle": throttle,
		"brake": brake_input,
		"steer": steer,
		"skid": skid,
		"surface": surface,
		"tc": tc_active,
		"abs": abs_active,
		"top_speed_ms": max_speed_seen,
		"on_all_wheels": on_all_wheels
	}
