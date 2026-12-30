class_name AIInput
extends RefCounted
## Spline-following AI driver: looks ahead along the track spline, steers toward a
## racing-line-offset target, and plans speed from the curvature of the next ~150 m.
## Skill scales grip usage, corner speed and reaction. Includes simple avoidance and
## stuck recovery.

var track: Track
var car: Car
var skill := 0.8
var index_hint := 0
var _stuck_time := 0.0
var _recover_time := 0.0
var _aggression := 0.5
var _seed := 0
var _rng := RandomNumberGenerator.new()
var _avoid_offset := 0.0
var _lookback := 0
var target_speed := 0.0


func _init(p_track: Track, p_car: Car, p_skill: float, seed_val: int = 0) -> void:
	track = p_track
	car = p_car
	skill = p_skill
	_seed = seed_val
	_rng.seed = seed_val + 17
	_aggression = _rng.randf_range(0.3, 0.8)


func read() -> Dictionary:
	var pos := car.global_position
	var idx := track.nearest_index(pos, index_hint)
	# stuck detection
	if absf(car.speed_ms) < 1.0 and _recover_time <= 0.0:
		_stuck_time += get_physics_delta()
		if _stuck_time > 1.6:
			_recover_time = 1.2
			_stuck_time = 0.0
	else:
		_stuck_time = 0.0
	if _recover_time > 0.0:
		_recover_time -= get_physics_delta()
		return {"throttle": 0.0, "brake": 1.0, "steer": 0.0, "handbrake": false, "reverse": true}
	index_hint = idx
	var speed := maxf(car.speed_ms, 0.0)
	var look_m := 10.0 + speed * 0.45
	var look_i := track.index_at_distance(idx, look_m)
	var target := track.position_at(look_i)
	# racing line: move toward the inside of the upcoming corner
	var curv := track.curvature_ahead(idx, look_m + 20.0, 2.0)  # + = right turn → inside is right
	var line_offset := -clampf(curv * 22.0, -1.0, 1.0) * 3.2 + _avoid_offset
	target += track.lateral_at(look_i) * line_offset

	# avoidance: cars ahead within 12 m and 3 m laterally → lift and move aside
	_avoid_offset = move_toward(_avoid_offset, 0.0, get_physics_delta() * 2.0)
	var throttle := 1.0
	for other in car.get_tree().get_nodes_in_group("cars"):
		if other == car:
			continue
		var rel: Vector3 = other.global_position - pos
		var dist := rel.length()
		if dist < 14.0:
			var fwd := car.forward()
			var ahead := rel.dot(fwd)
			var side := rel.dot(fwd.cross(Vector3.UP).normalized())
			if ahead > 0.0 and absf(side) < 2.6 and absf(ahead) < 12.0 + speed * 0.3:
				throttle = minf(throttle, 0.35) if absf(side) < 1.6 else 0.7
				_avoid_offset = move_toward(
					_avoid_offset, -signf(side) * 3.0, get_physics_delta() * 6.0
				)

	# steering
	var to_target := target - pos
	to_target.y = 0.0
	var fwd2 := car.forward()
	fwd2.y = 0.0
	var angle := fwd2.normalized().signed_angle_to(to_target.normalized(), Vector3.UP)
	var max_deg := lerpf(
		float(car.cls.get("steer_max_deg_low", 34.0)),
		float(car.cls.get("steer_max_deg_high", 7.0)),
		clampf(speed * 3.6 / float(car.cls.get("steer_high_speed_kmh", 260.0)), 0.0, 1.0)
	)
	var steer := clampf(angle / deg_to_rad(max_deg), -1.0, 1.0)

	# speed plan
	var mu := 0.75 + 0.35 * skill
	var v_limit := 1e9
	var step := 2.0
	var d := 6.0
	while d < 170.0:
		var r := track.radius_ahead(idx, d, 3.0)
		if r < 1e6:
			var v := sqrt(mu * 9.81 * r) * (0.88 + 0.12 * skill)
			# braking distance feasibility: can we still slow down in time?
			var brake_dec := mu * 9.81 * 0.9
			var allowed := sqrt(v * v + 2.0 * brake_dec * d)
			v_limit = minf(v_limit, allowed)
		d += step
		step = maxf(step, d * 0.06)
	v_limit = minf(v_limit, car.top_speed_ms * (0.92 + 0.1 * skill))
	target_speed = v_limit
	var brake := 0.0
	if speed > v_limit * 1.02:
		brake = clampf((speed - v_limit) / 8.0, 0.3, 1.0)
		throttle = 0.0
	elif speed < v_limit - 1.0:
		throttle = clampf((v_limit - speed) / 6.0, 0.35, 1.0) * throttle
	else:
		throttle *= 0.5
	if not car.on_all_wheels:
		throttle = 0.0
	return {
		"throttle": throttle,
		"brake": brake,
		"steer": steer,
		"handbrake": absf(angle) > 1.3 and speed > 8.0 and speed < 18.0
	}


func get_physics_delta() -> float:
	return car.get_physics_process_delta_time() if car else 1.0 / 120.0
