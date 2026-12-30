class_name PlayerInput
extends RefCounted
## Human input for one car. In splitscreen only joypad APIs for `device` are read —
## keyboard actions are never consulted (use_keyboard is false for every splitscreen
## player). In the single-player campaign the keyboard is allowed as a convenience.

var device := -1
var use_keyboard := false


func _init(p_device: int = -1, p_keyboard: bool = false) -> void:
	device = p_device
	use_keyboard = p_keyboard


func read() -> Dictionary:
	var throttle := 0.0
	var brake := 0.0
	var steer := 0.0
	var handbrake := false
	if device >= 0:
		throttle = InputManager.trigger(device, "throttle")
		brake = InputManager.trigger(device, "brake")
		steer = InputManager.axis(device, "steer")
		handbrake = InputManager.button(device, "handbrake")
		# dpad digital steering as a fallback for pads with a worn stick
		steer = clampf(steer + InputManager.nav_axis(device, true) * 0.6, -1.0, 1.0)
	if use_keyboard:
		throttle = maxf(throttle, Input.get_action_strength("p1_throttle"))
		brake = maxf(brake, Input.get_action_strength("p1_brake"))
		var ks := (
			Input.get_action_strength("p1_steer_right") - Input.get_action_strength("p1_steer_left")
		)
		steer = ks if absf(ks) > 0.01 else steer
		handbrake = handbrake or Input.is_action_pressed("p1_handbrake")
	return {"throttle": throttle, "brake": brake, "steer": steer, "handbrake": handbrake}


func just_pressed(action: String) -> bool:
	if device >= 0:
		return InputManager.just_pressed(device, action)
	if use_keyboard:
		match action:
			"camera":
				return Input.is_action_just_pressed("p1_camera")
			"look_back":
				return Input.is_action_just_pressed("p1_look_back")
			"pause":
				return Input.is_action_just_pressed("pause")
	return false


func holding(action: String) -> bool:
	if device >= 0:
		return InputManager.button(device, action)
	if use_keyboard:
		match action:
			"look_back":
				return Input.is_action_pressed("p1_look_back")
	return false
