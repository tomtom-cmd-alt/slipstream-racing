class_name Showroom
extends SubViewportContainer
## A 3D showroom used by the main menu and the garage: the selected car on a section of a
## real generated track, lit by the sky shader + HDRI and a key light, with depth of
## field on the camera. Renders into its own SubViewport so UI stays crisp on top.

var viewport: SubViewport
var camera: Camera3D
var car: Car = null
var world: Node3D
var env: WorldEnvironment
var sun: DirectionalLight3D
var post_fx: PostFX
var _track: Track
var _spin := 0.0
var _target_angle := 0.0


func _ready() -> void:
	stretch = true
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.transparent_bg = false
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	add_child(viewport)
	world = Node3D.new()
	viewport.add_child(world)
	post_fx = PostFX.new()
	world.add_child(post_fx)
	var we := post_fx.build(SaveSystem.settings())
	env = we
	world.add_child(we)
	post_fx.camera_attributes.dof_blur_far_enabled = true
	post_fx.camera_attributes.dof_blur_far_distance = 14.0
	post_fx.camera_attributes.dof_blur_far_transition = 8.0
	post_fx.camera_attributes.dof_blur_amount = 0.12
	sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, 35, 0)
	sun.light_energy = 1.6
	sun.shadow_enabled = true
	world.add_child(sun)
	camera = Camera3D.new()
	camera.position = Vector3(4.2, 1.5, 5.2)
	camera.fov = 42
	world.add_child(camera)
	camera.look_at_from_position(camera.position, Vector3(0, 0.5, 0))
	camera.current = true
	post_fx.attach_post(viewport, SaveSystem.settings())
	set_time(15.0)


func set_time(hours: float) -> void:
	var wc := WeatherController.new()
	world.add_child(wc)
	wc.setup(env.environment, sun, env.environment.sky.sky_material as ShaderMaterial, null, [])
	wc.set_time_of_day(hours)
	wc.set_preset("goldenhour" if hours > 17.0 or hours < 8.0 else "clear", 0.1)
	wc.update(0.0, 0.0, Vector3.ZERO)
	wc.queue_free()


func load_ground(track_id: String) -> void:
	if _track != null:
		_track.queue_free()
	_track = Track.new()
	world.add_child(_track)
	if not _track.load_track(track_id):
		var idx := AssetDB.tracks
		if not idx.is_empty():
			_track.load_track(String(idx[0].get("id", "")))
	# place the car at the start line and the camera relative to it
	if _track.count > 0:
		var p := _track.position_at(2)
		var h := _track.tangent_at(2)
		var right := Vector3(h.z, 0, -h.x)
		var pos := p + right * 2.0
		camera.position = pos + right * 4.0 + h * 5.5 + Vector3.UP * 1.6
		camera.look_at_from_position(camera.position, pos + Vector3.UP * 0.5)


func show_car(car_id: String) -> void:
	if car != null:
		car.queue_free()
		await get_tree().process_frame
	car = CarFactory.create(car_id)
	if car == null:
		return
	world.add_child(car)
	if _track == null:
		# every showroom view stands on a real circuit (never on an empty sky)
		load_ground(
			String(AssetDB.tracks[0].get("id", "")) if not AssetDB.tracks.is_empty() else ""
		)
	if _track != null and _track.count > 0:
		var p := _track.position_at(2)
		var h := _track.tangent_at(2)
		var right := Vector3(h.z, 0, -h.x)
		car.place_on_track(p + right * 2.0, h)
	else:
		car.position = Vector3(0, 0.3, 0)
	car.controls_enabled = false
	_spin = 0.0


func rotate_car(dt: float) -> void:
	## Orbit the camera around the parked car (the car itself is a physics body and stays put).
	if car == null:
		return
	_spin += dt * 0.18
	var centre := car.global_position + Vector3.UP * 0.55
	var radius := 7.0
	var pos := centre + Vector3(sin(_spin) * radius, 1.4, cos(_spin) * radius)
	camera.position = pos
	camera.look_at(centre, Vector3.UP)
