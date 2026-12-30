extends Node
## Headless test runner: `godot --headless --path game res://tests/TestRunner.tscn`
## 1. loads every script and shader in the project (parse errors fail the run),
## 2. runs every tests/test_*.gd `run(t)` function,
## 3. exits with code 1 on any failure. Asset-dependent tests skip (reported) when the
##    asset tree has not been staged.

var failures := 0
var passes := 0
var skips := 0
var current := ""
var _loaded := 0


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	print("=== Slipstream tests (Godot %s) ===" % Engine.get_version_info().string)
	_check_scripts()
	var dir := DirAccess.open("res://tests")
	var files: Array[String] = []
	if dir:
		for f in dir.get_files():
			if f.begins_with("test_") and f.ends_with(".gd"):
				files.append(f)
	files.sort()
	for f in files:
		var script: GDScript = load("res://tests/" + f)
		if script == null:
			fail("could not load " + f)
			continue
		if not script.can_instantiate():
			fail("script did not compile: " + f)
			continue
		var inst = script.new()
		current = f
		await inst.run(self)
	print("---")
	print("passed %d, failed %d, skipped %d" % [passes, failures, skips])
	print("TESTS %s" % ("PASSED" if failures == 0 else "FAILED"))
	get_tree().quit(1 if failures > 0 else 0)


func _check_scripts() -> void:
	for base in [
		"res://autoload",
		"res://core",
		"res://ui",
		"res://world",
		"res://shaders",
		"res://tests",
		"res://tools"
	]:
		_scan(base)
	print("loaded %d scripts/shaders" % _loaded)


func _scan(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for f in dir.get_files():
		if f.ends_with(".gd"):
			var s = load(path + "/" + f)
			_loaded += 1
			if s == null:
				fail("script failed to parse: %s/%s" % [path, f])
		elif f.ends_with(".gdshader"):
			var sh = load(path + "/" + f)
			_loaded += 1
			if sh == null:
				fail("shader failed to compile: %s/%s" % [path, f])
	for d in dir.get_directories():
		_scan(path + "/" + d)


func ok(cond: bool, msg: String) -> void:
	if cond:
		passes += 1
	else:
		fail(msg)


func fail(msg: String) -> void:
	failures += 1
	printerr("FAIL [%s] %s" % [current, msg])


func skip(msg: String) -> void:
	skips += 1
	print("skip [%s] %s" % [current, msg])


func assets_staged() -> bool:
	return AssetDB.cars.size() > 0 and AssetDB.tracks.size() > 0


func approxf(a: float, b: float, tol: float) -> bool:
	return absf(a - b) <= tol
