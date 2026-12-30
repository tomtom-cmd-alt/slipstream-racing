class_name CameraRig
extends Node3D
## Per-viewport chase camera: spring-smoothed position, velocity-biased look-ahead,
## speed-scaled FOV, camera modes (chase far/near, hood, bumper, cockpit), look-back
## and optional impact shake.

var camera: Camera3D
var car: Car
var mode := 0  # 0 chase far, 1 chase near, 2 hood, 3 bumper, 4 cockpit
var look_back := false
var _pos := Vector3.ZERO
var _look := Vector3.ZERO
var _shake := 0.0
var _fov := 68.0
var cockpit_offset := Vector3(0, 1.05, -0.2)


func _ready() -> void:
	camera = Camera3D.new()
	camera.name = "Camera"
	camera.near = 0.1
	camera.far = 1800.0
	add_child(camera)
	top_level = true


var free_cam := false  ## when true, follow() does nothing (screenshot tour / cutscene cameras)


func follow(car_ref: Car, dt: float) -> void:
	car = car_ref
	if car == null or free_cam:
		return
	var basis := car.global_transform.basis
	var fwd := -basis.z
	fwd.y *= 0.35
	fwd = fwd.normalized()
	var right := basis.x
	right.y = 0.0
	right = right.normalized()
	var vel := car.linear_velocity
	var speed := absf(car.speed_ms)
	var back := fwd * -1.0 if look_back else fwd
	var target_pos: Vector3
	var look_target: Vector3
	match mode:
		2:
			target_pos = car.global_position + basis.y * 1.15 + fwd * 0.9
			look_target = target_pos + back * 20.0 + basis.y * -0.02
		3:
			target_pos = (
				car.global_position
				+ basis.y * 0.55
				+ fwd * float(car.spec.get("body_size", [2, 1, 4.5])[2]) * 0.5
			)
			look_target = target_pos + back * 20.0
		4:
			target_pos = car.global_position + basis * cockpit_offset
			look_target = target_pos + back * 20.0
		_:
			var dist := 6.4 if mode == 0 else 4.6
			var height := 2.1 if mode == 0 else 1.5
			target_pos = (
				car.global_position
				- fwd * dist
				+ Vector3.UP * height
				+ right * vel.dot(right) * 0.02
			)
			look_target = car.global_position + fwd * 5.0 + Vector3.UP * 0.9
	var stiffness := 9.0 if mode < 2 else 30.0
	_pos = _pos.lerp(target_pos, clampf(dt * stiffness, 0.0, 1.0))
	_look = _look.lerp(look_target, clampf(dt * 14.0, 0.0, 1.0))
	if _pos.distance_to(car.global_position) > 30.0:
		_pos = target_pos
	camera.global_position = _pos
	camera.look_at(_look, Vector3.UP)
	var target_fov := 66.0 + clampf(speed / 75.0, 0.0, 1.0) * 16.0
	if mode >= 2:
		target_fov = 72.0 + clampf(speed / 75.0, 0.0, 1.0) * 12.0
	_fov = lerpf(_fov, target_fov, clampf(dt * 3.0, 0.0, 1.0))
	camera.fov = _fov
	if _shake > 0.001:
		var s := _shake
		camera.global_position += (
			Vector3(randf_range(-s, s), randf_range(-s, s), randf_range(-s, s)) * 0.25
		)
		camera.rotate_z(randf_range(-s, s) * 0.03)
		_shake = maxf(0.0, _shake - dt * 2.5)
	if bool(SaveSystem.settings().get("camera_shake", true)) and speed > 55.0 and mode < 2:
		_shake = maxf(_shake, (speed - 55.0) / 120.0 * 0.25)


func snap() -> void:
	if car == null:
		return
	_pos = car.global_position - car.forward() * 6.4 + Vector3.UP * 2.1
	_look = car.global_position + car.forward() * 5.0


func add_shake(amount: float) -> void:
	if bool(SaveSystem.settings().get("camera_shake", true)):
		_shake = minf(_shake + amount, 1.2)


func cycle_mode() -> void:
	mode = (mode + 1) % 5
	_pos = car.global_position if car else _pos
