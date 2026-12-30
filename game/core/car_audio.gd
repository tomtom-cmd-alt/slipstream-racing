class_name CarAudio
extends Node
## Engine or tyre audio for one car. The local player's engine is a 2D player (always
## audible), everything else is positional AudioStreamPlayer3D.

var is_engine := false
var _engine: Node = null
var _squeal: Node = null
var _surface: Node = null
var _surface_name := ""
var _pitch_jitter := 0.0


func setup(car: Car, engine: bool) -> void:
	is_engine = engine
	if engine:
		var stream := AudioDirector.engine_stream(String(car.spec.get("class", "gt")))
		if stream == null:
			push_warning("CarAudio: no engine loop for class %s" % car.spec.get("class", "gt"))
			return
		if car.is_player:
			_engine = AudioStreamPlayer.new()
			(_engine as AudioStreamPlayer).bus = "Engine"
		else:
			_engine = AudioStreamPlayer3D.new()
			var p3 := _engine as AudioStreamPlayer3D
			p3.bus = "Engine"
			p3.unit_size = 6.0
			p3.max_db = -3.0
			p3.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		_engine.stream = stream
		add_child(_engine)
		# autoplay: the car is assembled before it enters the tree, play() would be rejected
		_engine.autoplay = true
	else:
		_squeal = _make_3d(car, "res://assets/audio/tires/squeal.ogg", 5.0)
		_surface = _make_3d(car, "res://assets/audio/tires/road_noise.ogg", 4.0)


func _make_3d(car: Car, path: String, unit_size: float) -> Node:
	if not ResourceLoader.exists(path):
		return null
	var p := AudioStreamPlayer3D.new()
	p.stream = load(path)
	p.unit_size = unit_size
	p.max_db = -6.0
	p.bus = "SFX"
	add_child(p)
	p.volume_db = -60.0
	p.autoplay = true  # node is not inside the tree yet, play() would be rejected
	return p


func update_engine(rpm: float, throttle: float, redline: float, speed: float) -> void:
	if _engine == null:
		return
	var n := clampf(rpm / redline, 0.0, 1.0)
	_engine.pitch_scale = lerpf(0.72, 2.05, n)
	var target := lerpf(-16.0, -1.0, clampf(throttle * 0.6 + n * 0.5, 0.0, 1.0))
	_engine.volume_db = lerpf(_engine.volume_db, target, 0.12)
	if _engine is AudioStreamPlayer3D:
		(_engine as AudioStreamPlayer3D).position = Vector3(0, 0.6, 0)


func update_tyres(
	skid: float, surface: String, speed: float, wetness: float, handbrake: bool
) -> void:
	if _squeal != null:
		var squeal := (
			clampf((skid - 0.18) / 0.5, 0.0, 1.0) if surface == "road" and speed > 4.0 else 0.0
		)
		squeal *= (1.0 - wetness * 0.5)
		if handbrake and speed > 3.0:
			squeal = maxf(squeal, 0.6)
		_squeal.volume_db = lerpf(_squeal.volume_db, lerpf(-60.0, -4.0, squeal), 0.2)
		_squeal.pitch_scale = lerpf(0.9, 1.15, squeal)
	if _surface != null:
		var stream_name := "road_noise"
		var vol := clampf(speed / 60.0, 0.0, 1.0)
		match surface:
			"kerb":
				stream_name = "kerb"
			"grass", "sand":
				stream_name = "gravel"
				vol = clampf(speed / 40.0, 0.0, 1.0)
		if stream_name != _surface_name:
			_surface_name = stream_name
			var path := "res://assets/audio/tires/%s.ogg" % stream_name
			if ResourceLoader.exists(path):
				_surface.stream = load(path)
				_surface.play()
		_surface.volume_db = lerpf(_surface.volume_db, lerpf(-60.0, -10.0, vol), 0.15)
		_surface.pitch_scale = lerpf(0.85, 1.2, vol)
