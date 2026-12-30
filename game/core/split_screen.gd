class_name SplitScreen
extends Control
## Local splitscreen: one SubViewport per player sharing a single World3D, laid out as
## 2v / 2h / 3 (1+2) / 4 (2×2). Each viewport owns a CameraRig, HUD, post pass and its
## player's controller. The root camera is never used, so the physics world is simulated
## once and rendered N times with per-viewport LOD and reduced settings for 3–4 players.

var viewports: Array[SubViewport] = []
var rigs: Array[CameraRig] = []
var huds: Array = []
var layout := "1"
var players: Array = []


func build(p_players: Array) -> Array[CameraRig]:
	players = p_players
	var n := players.size()
	layout = String(SaveSystem.settings().get("splitscreen_layout_2", "2v")) if n == 2 else str(n)
	if n == 1:
		layout = "1"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var root_container: Container = null
	match layout:
		"2v":
			root_container = HBoxContainer.new()
		"2h":
			root_container = VBoxContainer.new()
		"3":
			root_container = VBoxContainer.new()
		"4":
			root_container = GridContainer.new()
			(root_container as GridContainer).columns = 2
		_:
			root_container = VBoxContainer.new()
	root_container.name = "Layout_" + layout
	root_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root_container.add_theme_constant_override("separation", 2)
	add_child(root_container)

	var per_player: Array = []
	for i in n:
		per_player.append(i)
	if layout == "3":
		var top := SubViewportContainer.new()
		_container_setup(top)
		root_container.add_child(top)
		_attach(top, players[0])
		var bottom := HBoxContainer.new()
		bottom.size_flags_vertical = Control.SIZE_EXPAND_FILL
		bottom.add_theme_constant_override("separation", 2)
		root_container.add_child(bottom)
		_attach(_c(bottom), players[1])
		_attach(_c(bottom), players[2])
	else:
		for i in n:
			_attach(_c(root_container), players[i])

	var settings: Dictionary = SaveSystem.settings()
	for i in n:
		var vp := viewports[i]
		vp.msaa_3d = Viewport.MSAA_4X if n <= 2 else Viewport.MSAA_2X
		if "use_taa_3d" in vp:
			vp.set("use_taa_3d", bool(settings.get("taa", true)))
		vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
		if n >= 3:
			vp.scaling_3d_scale = 0.8
		vp.audio_listener_enable_3d = i == 0
		var hud := HUD.new()
		hud.compact = n > 1
		hud.player_index = i
		var cl := CanvasLayer.new()
		cl.name = "HUD"
		vp.add_child(cl)
		cl.add_child(hud)
		huds.append(hud)
	return rigs


func _c(parent: Container) -> SubViewportContainer:
	var c := SubViewportContainer.new()
	_container_setup(c)
	parent.add_child(c)
	return c


func _container_setup(c: SubViewportContainer) -> void:
	c.stretch = true
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE


func _attach(container: SubViewportContainer, player: Dictionary) -> void:
	var vp := SubViewport.new()
	vp.name = "Viewport_" + str(player.get("player_index", 0))
	vp.own_world_3d = false
	vp.handle_input_locally = false
	vp.canvas_item_default_texture_filter = (
		Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	container.add_child(vp)
	viewports.append(vp)
	var rig := CameraRig.new()
	rig.name = "CameraRig_" + str(player.get("player_index", 0))
	rig.camera.current = true
	vp.add_child(rig)
	rigs.append(rig)


func cameras() -> Array:
	var out: Array = []
	for r in rigs:
		out.append(r.camera)
	return out
