extends Node
## AudioDirector — buses, music cross-fades, UI SFX pool and helpers that map the asset
## database (game/data/audio.json) to streams. Engine loops are owned by each Car.

var _music_a: AudioStreamPlayer
var _music_b: AudioStreamPlayer
var _active_is_a := true
var _current_music := ""
var _fade_tween: Tween
var _ui_pool: Array[AudioStreamPlayer] = []
var _pool_index := 0

const POOL_SIZE := 8


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_music_a = _make_player("Music")
	_music_b = _make_player("Music")
	for i in POOL_SIZE:
		_ui_pool.append(_make_player("SFX"))
	apply_volumes()


func _make_player(bus: String) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.bus = bus
	add_child(p)
	return p


func apply_volumes() -> void:
	var s: Dictionary = SaveSystem.settings()
	_set_bus("Master", float(s.get("master_volume", 1.0)))
	_set_bus("Music", float(s.get("music_volume", 0.8)))
	_set_bus("SFX", float(s.get("sfx_volume", 1.0)))
	_set_bus("Engine", float(s.get("engine_volume", 1.0)))


func _set_bus(name: String, linear: float) -> void:
	var idx := AudioServer.get_bus_index(name)
	if idx < 0:
		return
	AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(linear, 0.0001)))
	AudioServer.set_bus_mute(idx, linear <= 0.001)


func stream_for(path: String) -> AudioStream:
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	return load(path)


func music_stream(id: String) -> AudioStream:
	return stream_for("res://assets/music/%s.ogg" % id)


func ui_stream(name: String) -> AudioStream:
	return stream_for("res://assets/audio/ui/%s.ogg" % name)


func engine_stream(cls: String) -> AudioStream:
	var mapping: Dictionary = AssetDB.classes.get(cls, {})
	var sound: String = String(mapping.get("engine_sound", "engine_gt"))
	return stream_for("res://assets/audio/engine/%s.ogg" % sound)


func sfx_stream(kind: String, name: String) -> AudioStream:
	return stream_for("res://assets/audio/%s/%s.ogg" % [kind, name])


func play_music(id: String, fade: float = 1.5) -> void:
	if id == _current_music:
		return
	_current_music = id
	var stream := music_stream(id)
	var incoming := _music_b if _active_is_a else _music_a
	var outgoing := _music_a if _active_is_a else _music_b
	_active_is_a = not _active_is_a
	if _fade_tween and _fade_tween.is_valid():
		_fade_tween.kill()
	outgoing.volume_db = 0.0
	incoming.volume_db = -40.0
	if stream == null:
		outgoing.stop()
		return
	incoming.stream = stream
	incoming.play()
	_fade_tween = create_tween().set_parallel(true)
	_fade_tween.tween_property(incoming, "volume_db", 0.0, fade)
	_fade_tween.tween_property(outgoing, "volume_db", -40.0, fade)
	_fade_tween.chain().tween_callback(outgoing.stop)


func stop_music(fade: float = 1.0) -> void:
	_current_music = ""
	if _fade_tween and _fade_tween.is_valid():
		_fade_tween.kill()
	var a := _music_a if _active_is_a else _music_b
	_fade_tween = create_tween()
	_fade_tween.tween_property(a, "volume_db", -40.0, fade)
	_fade_tween.tween_callback(a.stop)


func play_ui(name: String, pitch: float = 1.0) -> void:
	var stream := ui_stream(name)
	if stream == null:
		return
	var p := _ui_pool[_pool_index]
	_pool_index = (_pool_index + 1) % POOL_SIZE
	p.stream = stream
	p.pitch_scale = pitch
	p.play()
