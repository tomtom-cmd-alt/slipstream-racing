class_name CarEffects
extends Node
## Per-car particle emitters, all GPU (GPUParticles3D) and all textured with real
## photographs/vector sprites from assets/fx/. An emitter whose texture is missing is
## simply not created — nothing is ever drawn as an untextured square.

const FX := {
	"smoke": "res://assets/fx/smoke.png",
	"dust": "res://assets/fx/dust.png",
	"spray": "res://assets/fx/spray.png",
	"exhaust": "res://assets/fx/exhaust.png",
	"spark": "res://assets/fx/spark.jpg",
	"confetti": "res://assets/fx/confetti.png",
}

var smoke: GPUParticles3D
var dust: GPUParticles3D
var spray: GPUParticles3D
var exhaust: GPUParticles3D
var sparks: GPUParticles3D
var confetti: GPUParticles3D
var brake_dust: GPUParticles3D

var _shader: Shader = null
var _shader_add: Shader = null


func _ready() -> void:
	_shader = load("res://shaders/particle_sprite.gdshader")
	_shader_add = load("res://shaders/particle_sprite_add.gdshader")
	var car := get_parent() as Car
	var rear := Vector3(0, 0.15, float(car.spec.get("wheelbase_m", 2.6)) * 0.5)
	smoke = _emitter(
		"smoke",
		90,
		1.8,
		rear + Vector3(0, 0.2, 0.4),
		Vector3(0, 0.7, 0),
		1.2,
		3.2,
		Vector3(1.2, 0.1, 0.6),
		1.5,
		3.0,
		20.0,
		Color(0.82, 0.82, 0.84, 0.55)
	)
	dust = _emitter(
		"dust",
		70,
		1.6,
		rear + Vector3(0, 0.1, 0.3),
		Vector3(0, 0.5, 0),
		1.0,
		2.6,
		Vector3(1.4, 0.1, 0.6),
		1.0,
		2.5,
		25.0,
		Color(0.62, 0.52, 0.38, 0.6)
	)
	spray = _emitter(
		"spray",
		140,
		0.8,
		rear + Vector3(0, 0.15, 0.2),
		Vector3(0, 1.2, 0),
		0.5,
		1.4,
		Vector3(1.6, 0.1, 0.4),
		4.0,
		8.0,
		12.0,
		Color(0.9, 0.92, 0.95, 0.45)
	)
	brake_dust = _emitter(
		"dust",
		30,
		0.9,
		Vector3(0, 0.1, -float(car.spec.get("wheelbase_m", 2.6)) * 0.5),
		Vector3(0, 0.3, 0),
		0.3,
		0.7,
		Vector3(1.2, 0.05, 0.2),
		0.5,
		1.5,
		30.0,
		Color(0.5, 0.5, 0.5, 0.3)
	)
	exhaust = _emitter(
		"exhaust",
		40,
		0.7,
		rear + Vector3(0.45, -0.1, 0.1),
		Vector3(0, 0.4, 0),
		0.15,
		0.45,
		Vector3(0.08, 0.02, 0.02),
		0.6,
		1.4,
		8.0,
		Color(0.55, 0.55, 0.58, 0.3)
	)
	sparks = _emitter(
		"spark",
		24,
		0.5,
		rear,
		Vector3(0, -9.81, 0),
		0.05,
		0.12,
		Vector3.ZERO,
		6.0,
		14.0,
		70.0,
		Color(1.0, 0.75, 0.3, 1.0),
		0.05,
		0.9
	)
	if sparks:
		sparks.one_shot = true
		sparks.explosiveness = 1.0
	confetti = _emitter(
		"confetti",
		180,
		2.6,
		Vector3(0, 1.2, 0),
		Vector3(0, -2.5, 0),
		0.12,
		0.22,
		Vector3(1.5, 0.2, 1.5),
		3.0,
		7.0,
		180.0,
		Color(1, 1, 1, 1),
		0.02,
		0.9
	)
	if confetti:
		confetti.one_shot = true
		confetti.explosiveness = 0.6
		confetti.emitting = false


func _emitter(
	key: String,
	amount: int,
	lifetime: float,
	pos: Vector3,
	gravity: Vector3,
	scale_min: float,
	scale_max: float,
	box: Vector3,
	vel_min: float,
	vel_max: float,
	spread: float,
	color: Color,
	fade_in := 0.1,
	fade_out := 0.5
) -> GPUParticles3D:
	var path: String = FX[key]
	if not ResourceLoader.exists(path) or _shader == null:
		push_warning("CarEffects: texture %s missing, emitter disabled" % path)
		return null
	var p := GPUParticles3D.new()
	p.name = "FX_" + key
	p.amount = amount
	p.lifetime = lifetime
	p.position = pos
	p.local_coords = false
	p.emitting = false
	p.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = spread
	pm.gravity = gravity
	pm.initial_velocity_min = vel_min
	pm.initial_velocity_max = vel_max
	pm.damping_min = 0.4
	pm.damping_max = 1.2
	pm.scale_min = scale_min
	pm.scale_max = scale_max
	pm.color = color
	if box.length() > 0.001:
		pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		pm.emission_box_extents = box
	p.process_material = pm
	var mesh := QuadMesh.new()  # validate-assets: allow textured billboard quad carrying a real sprite texture
	mesh.size = Vector2(1, 1)
	mesh.material = _sprite_material(path, color, fade_in, fade_out, key == "spark")
	p.draw_pass_1 = mesh
	add_child(p)
	return p


func _sprite_material(
	tex_path: String, color: Color, fade_in: float, fade_out: float, additive: bool = false
) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _shader_add if additive and _shader_add != null else _shader
	m.set_shader_parameter("albedo_tex", load(tex_path))
	m.set_shader_parameter("tint", Color(1, 1, 1, 1))
	m.set_shader_parameter("fade_in", fade_in)
	m.set_shader_parameter("fade_out", fade_out)
	m.render_priority = 1
	return m


func update_effects(car: Car, _dt: float) -> void:
	var speed := absf(car.speed_ms)
	var wet := car.wetness
	var on_road := car.surface == "road" or car.surface == "kerb"
	if smoke:
		var s := 0.0
		if on_road and car.skid > 0.25 and speed > 4.0:
			s = clampf((car.skid - 0.25) / 0.5, 0.0, 1.0) * (1.0 - wet * 0.7)
		smoke.emitting = s > 0.01
		smoke.amount_ratio = maxf(s, 0.05)
	if dust:
		var d := 0.0
		if not on_road and speed > 3.0:
			d = clampf(speed / 40.0, 0.2, 1.0)
		dust.emitting = d > 0.01
		dust.amount_ratio = maxf(d, 0.05)
	if spray:
		var w := 0.0
		if wet > 0.25 and speed > 8.0 and on_road:
			w = clampf((wet - 0.25) * speed / 35.0, 0.0, 1.0)
		spray.emitting = w > 0.01
		spray.amount_ratio = maxf(w, 0.05)
	if exhaust:
		exhaust.emitting = true
		exhaust.amount_ratio = clampf(0.25 + car.throttle * 0.75, 0.1, 1.0)
	if brake_dust:
		var b := 0.0
		if car.brake_input > 0.6 and speed > 25.0 and not on_road:
			b = clampf((speed - 25.0) / 40.0, 0.0, 1.0)
		brake_dust.emitting = b > 0.01


func burst_sparks() -> void:
	if sparks:
		sparks.restart()


func burst_confetti() -> void:
	if confetti:
		confetti.restart()
