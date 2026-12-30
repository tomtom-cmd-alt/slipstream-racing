class_name WeatherController
extends Node
## Weather + time of day. Presets (game/data/weather_presets.json) are lerped toward over
## `transition_s` seconds and applied to the sky shader, sun, fog, rain particles, road
## wetness and car materials. Handles mid-race weather changes from the event schedule,
## storm lightning and night floodlights/headlights.

signal preset_changed(id: String)

var environment: Environment
var sun: DirectionalLight3D
var sky_mat: ShaderMaterial
var track: Track
var cars: Array = []
var rain_emitters: Array[GPUParticles3D] = []
var floodlights: Array[Light3D] = []
var post_fx: PostFX = null

var current: Dictionary = {}
var target: Dictionary = {}
var from: Dictionary = {}
var blend := 1.0
var transition_s := 20.0
var current_id := "clear"
var time_of_day := 14.0
var schedule: Array = []
var _schedule_idx := 0
var _flash := 0.0
var _flash_timer := 0.0
var _rng := RandomNumberGenerator.new()
var _last_wetness := -1.0
var hdri_cache: Dictionary = {}

const PARAMS := [
	"sun_energy",
	"sun_color",
	"ambient_energy",
	"cloud_coverage",
	"cloud_density",
	"hdri_strength",
	"cloud_tint",
	"shadow_tint",
	"fog_density",
	"volumetric_density",
	"rain",
	"wetness",
	"wind",
	"horizon_fog",
	"fog_color",
	"exposure",
	"anisotropy",
	"sun_azimuth_offset",
	"sun_elevation_scale"
]
const DEFAULTS := {
	"sun_energy": 1.5,
	"sun_color": [1.0, 0.96, 0.9],
	"ambient_energy": 1.0,
	"cloud_coverage": 0.45,
	"cloud_density": 0.7,
	"hdri_strength": 1.0,
	"cloud_tint": [1, 1, 1],
	"shadow_tint": [0.45, 0.47, 0.52],
	"fog_density": 0.0008,
	"volumetric_density": 0.006,
	"rain": 0.0,
	"wetness": 0.0,
	"wind": 0.3,
	"horizon_fog": 0.1,
	"fog_color": [0.7, 0.73, 0.78],
	"exposure": 1.0,
	"anisotropy": 0.55,
	"sun_azimuth_offset": 0.0,
	"sun_elevation_scale": 1.0,
	"sky": "sky_clear",
}


func setup(
	p_env: Environment,
	p_sun: DirectionalLight3D,
	p_sky: ShaderMaterial,
	p_track: Track,
	p_cars: Array
) -> void:
	environment = p_env
	sun = p_sun
	sky_mat = p_sky
	track = p_track
	cars = p_cars
	_rng.randomize()
	_build_rain()
	current = _preset_params(current_id)
	target = current.duplicate(true)
	from = current.duplicate(true)
	_apply(current)


func _preset_params(id: String) -> Dictionary:
	var p: Dictionary = AssetDB.weather_preset(id)
	var out := DEFAULTS.duplicate(true)
	for k in p.keys():
		out[k] = p[k]
	return out


func set_preset(id: String, p_transition := 20.0) -> void:
	if id == current_id and blend >= 1.0:
		return
	current_id = id
	from = current.duplicate(true)
	target = _preset_params(id)
	blend = 0.0
	transition_s = maxf(0.1, p_transition)
	preset_changed.emit(id)


func set_schedule(list: Array) -> void:
	schedule = list
	_schedule_idx = 0
	for item in schedule:
		if float(item.get("at_s", 0.0)) <= 0.0:
			set_preset(String(item.get("preset", "clear")), 0.1)
			_schedule_idx = 1


func set_time_of_day(hours: float) -> void:
	time_of_day = clampf(hours, 0.0, 24.0)


func update(delta: float, race_time: float, camera_pos: Vector3) -> void:
	while _schedule_idx < schedule.size():
		if race_time >= float(schedule[_schedule_idx].get("at_s", 0.0)):
			set_preset(
				String(schedule[_schedule_idx].get("preset", "clear")),
				float(schedule[_schedule_idx].get("transition_s", 20.0))
			)
			_schedule_idx += 1
		else:
			break
	if blend < 1.0:
		blend = minf(1.0, blend + delta / transition_s)
		var t := smoothstep(0.0, 1.0, blend)
		for k in PARAMS:
			var a = from.get(k, DEFAULTS[k])
			var b = target.get(k, DEFAULTS[k])
			if a is Array:
				var arr: Array = []
				for i in a.size():
					arr.append(lerpf(float(a[i]), float(b[i]), t))
				current[k] = arr
			else:
				current[k] = lerpf(float(a), float(b), t)
		if target.get("sky", "") != from.get("sky", "") and blend >= 0.5:
			from["sky"] = target["sky"]
			current["sky"] = target["sky"]
		_apply(current)
	_apply_time_of_day()
	# lightning in storms
	if float(current.get("rain", 0.0)) > 0.85:
		_flash_timer -= delta
		if _flash_timer <= 0.0:
			_flash = 1.0
			_flash_timer = _rng.randf_range(6.0, 18.0)
	if _flash > 0.0:
		_flash = maxf(0.0, _flash - delta * 3.5)
		sky_mat.set_shader_parameter("flash", _flash)
		sun.light_energy = (
			float(current.get("sun_energy", 1.5)) * _sun_daylight_factor() + _flash * 2.0
		)
	# rain follows the active camera
	for e in rain_emitters:
		e.global_position = camera_pos + Vector3(0, 14, 0)


func _apply(p: Dictionary) -> void:
	var col: Array = p.get("sun_color", [1, 1, 1])
	var daylight := _sun_daylight_factor()
	sun.light_color = Color(col[0], col[1], col[2])
	sun.light_energy = float(p.get("sun_energy", 1.5)) * daylight
	environment.ambient_light_energy = float(p.get("ambient_energy", 1.0))
	environment.fog_density = float(p.get("fog_density", 0.0008))
	environment.volumetric_fog_density = float(p.get("volumetric_density", 0.006))
	environment.volumetric_fog_anisotropy = float(p.get("anisotropy", 0.55))
	environment.tonemap_exposure = float(p.get("exposure", 1.0))
	var fc: Array = p.get("fog_color", [0.7, 0.73, 0.78])
	environment.fog_light_color = Color(fc[0], fc[1], fc[2])
	environment.volumetric_fog_albedo = Color(fc[0], fc[1], fc[2])
	sky_mat.set_shader_parameter("cloud_coverage", float(p.get("cloud_coverage", 0.45)))
	sky_mat.set_shader_parameter("cloud_density", float(p.get("cloud_density", 0.7)))
	sky_mat.set_shader_parameter("hdri_strength", float(p.get("hdri_strength", 1.0)))
	var ct: Array = p.get("cloud_tint", [1, 1, 1])
	var st: Array = p.get("shadow_tint", [0.45, 0.47, 0.52])
	sky_mat.set_shader_parameter("cloud_tint", Color(ct[0], ct[1], ct[2]))
	sky_mat.set_shader_parameter("shadow_tint", Color(st[0], st[1], st[2]))
	sky_mat.set_shader_parameter("horizon_fog", float(p.get("horizon_fog", 0.1)))
	sky_mat.set_shader_parameter("fog_color", Color(fc[0], fc[1], fc[2]))
	_sky_texture(String(p.get("sky", "sky_clear")))
	var rain := float(p.get("rain", 0.0))
	for e in rain_emitters:
		e.emitting = rain > 0.02
		e.amount_ratio = clampf(rain, 0.05, 1.0)
	var wet := float(p.get("wetness", 0.0))
	if wet != _last_wetness:
		_last_wetness = wet
		if track:
			track.set_wetness(wet)
		for c in cars:
			c.wetness = wet
	# sun shadows off at night
	var night := 1.0 - daylight
	sky_mat.set_shader_parameter("night", night)
	sky_mat.set_shader_parameter("sun_disk", 1.0 if daylight > 0.05 else 0.0)
	sun.shadow_enabled = daylight > 0.05 and bool(SaveSystem.settings().get("shadows", true))
	# lights with zero energy are hidden as well: an invisible light leaves the light cluster
	# and the volumetric-fog light lists, which saves real per-frame work in daylight races
	for l in floodlights:
		l.light_energy = 0.0 if daylight > 0.35 else 6.0 * (1.0 - daylight * 2.0)
		l.visible = l.light_energy > 0.0
	for c in cars:
		if c.has_meta("headlights"):
			for h in c.get_meta("headlights"):
				h.light_energy = (0.0 if daylight > 0.5 else 4.0) + (2.5 if night > 0.5 else 0.0)
				h.visible = h.light_energy > 0.0


func _sky_texture(id: String) -> void:
	if not hdri_cache.has(id):
		var path := "res://assets/hdri/%s.hdr" % id
		hdri_cache[id] = load(path) if ResourceLoader.exists(path) else null
	var tex: Texture2D = hdri_cache[id]
	if tex != null:
		sky_mat.set_shader_parameter("hdri", tex)
		# keep the sky radiance/ambient in sync with the visible panorama
		environment.sky.sky_material = sky_mat


func _sun_daylight_factor() -> float:
	var elev := _sun_elevation_deg()
	return clampf(elev / 12.0, 0.0, 1.0)


func _sun_elevation_deg() -> float:
	# 06:00 → 0°, 12:00 → 68°, 18:00 → 0°, night negative
	var x := (time_of_day - 6.0) / 12.0
	return sin(x * PI) * 68.0 * float(current.get("sun_elevation_scale", 1.0))


func _sun_azimuth_deg() -> float:
	var x := (time_of_day - 6.0) / 12.0
	return lerpf(-110.0, 110.0, x) + float(current.get("sun_azimuth_offset", 0.0))


func _apply_time_of_day() -> void:
	var elev := deg_to_rad(_sun_elevation_deg())
	var az := deg_to_rad(_sun_azimuth_deg())
	var dir := Vector3(sin(az) * cos(elev), sin(elev), -cos(az) * cos(elev))
	dir = dir.normalized()
	# DirectionalLight3D shines along -Z of its basis
	var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	var basis := Basis()
	basis.z = dir
	basis.x = up.cross(dir).normalized()
	basis.y = basis.z.cross(basis.x).normalized()
	sun.global_transform.basis = basis
	sun.light_energy = float(current.get("sun_energy", 1.5)) * _sun_daylight_factor()


func _build_rain() -> void:
	# a box emitter that follows the camera; streak sprites are real images (assets/fx/rain.png)
	var tex_path := "res://assets/fx/rain.png"
	var shader: Shader = load("res://shaders/particle_sprite.gdshader")
	if not ResourceLoader.exists(tex_path) or shader == null:
		push_warning("WeatherController: rain texture missing, rain particles disabled")
		return
	for i in 2:
		var p := GPUParticles3D.new()
		p.name = "Rain%d" % i
		p.amount = 2500
		p.lifetime = 1.2
		p.local_coords = false
		p.emitting = false
		p.visibility_aabb = AABB(Vector3(-40, -30, -40), Vector3(80, 60, 80))
		var pm := ParticleProcessMaterial.new()
		pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		pm.emission_box_extents = Vector3(30, 1, 30)
		pm.direction = Vector3(0.08, -1, 0.03)
		pm.spread = 2.0
		pm.gravity = Vector3(0, -3.0, 0)
		pm.initial_velocity_min = 18.0
		pm.initial_velocity_max = 26.0
		pm.scale_min = 0.35
		pm.scale_max = 0.6
		pm.color = Color(0.85, 0.88, 0.95, 0.45)
		p.process_material = pm
		var mesh := QuadMesh.new()  # validate-assets: allow textured billboard quad carrying the real rain-streak sprite
		mesh.size = Vector2(0.035, 0.55)
		var mat := ShaderMaterial.new()
		mat.shader = shader
		mat.set_shader_parameter("albedo_tex", load(tex_path))
		mat.set_shader_parameter("fade_in", 0.02)
		mat.set_shader_parameter("fade_out", 0.35)
		mesh.material = mat
		p.draw_pass_1 = mesh
		add_child(p)
		rain_emitters.append(p)


func register_floodlight(l: Light3D) -> void:
	floodlights.append(l)


func wetness() -> float:
	return float(current.get("wetness", 0.0))


func is_night() -> bool:
	return _sun_daylight_factor() < 0.05
