class_name UITheme
## Builds the game Theme from the real font files and UI panel/button textures in
## assets/ (manifest-driven). Falls back to the engine's default font only if a font
## file is genuinely absent, and warns when it does.

const DISPLAY_CANDIDATES := [
	"font_display.ttf", "BarlowCondensed-SemiBold.ttf", "Barlow-SemiBold.ttf"
]
const BODY_CANDIDATES := ["font_body.ttf", "Barlow-Regular.ttf", "Inter-Regular.ttf"]
const BOLD_CANDIDATES := ["font_body_bold.ttf", "Barlow-Bold.ttf", "Inter-Bold.ttf"]

static var _cached: Theme = null


static func font_path(candidates: Array) -> String:
	for c in candidates:
		var p := "res://assets/fonts/%s" % c
		if ResourceLoader.exists(p):
			return p
	return ""


static func build() -> Theme:
	if _cached != null:
		return _cached
	var t := Theme.new()
	var display_path := font_path(DISPLAY_CANDIDATES)
	var body_path := font_path(BODY_CANDIDATES)
	var bold_path := font_path(BOLD_CANDIDATES)
	if display_path.is_empty() or body_path.is_empty():
		push_warning("UITheme: display/body font missing, using engine default font")
	var display: Font = load(display_path) if not display_path.is_empty() else null
	var body: Font = load(body_path) if not body_path.is_empty() else null
	var bold: Font = load(bold_path) if not bold_path.is_empty() else display
	if body:
		t.default_font = body
		t.default_font_size = 22
	t.set_font_size("font_size", "Label", 22)
	t.set_color("font_color", "Label", Color(0.92, 0.93, 0.95))
	t.set_type_variation("TitleLabel", "Label")
	t.set_type_variation("H2Label", "Label")
	t.set_type_variation("BodyLabel", "Label")
	t.set_type_variation("MutedLabel", "Label")
	if display:
		t.set_font("font", "TitleLabel", display)
		t.set_font("font", "H2Label", display)
		t.set_font("font", "HeaderButton", display)
	if bold:
		t.set_font("font", "BoldLabel", bold)
	t.set_type_variation("BoldLabel", "Label")
	t.set_font_size("font_size", "TitleLabel", 64)
	t.set_font_size("font_size", "H2Label", 36)
	t.set_font_size("font_size", "BoldLabel", 22)
	t.set_color("font_color", "MutedLabel", Color(0.62, 0.65, 0.7))
	t.set_font_size("font_size", "MutedLabel", 18)

	# panels: real nine-patch textures from the UI kit when present
	var panel_dark := _tex("res://assets/ui/panel_dark.png")
	var btn_n := _tex("res://assets/ui/button_normal.png")
	var btn_h := _tex("res://assets/ui/button_hover.png")
	var btn_p := _tex("res://assets/ui/button_pressed.png")
	var sb := StyleBoxFlat.new()
	if panel_dark:
		var sbt := StyleBoxTexture.new()
		sbt.texture = panel_dark
		sbt.set_texture_margin_all(16)
		sbt.set_content_margin_all(18)
		t.set_stylebox("panel", "PanelContainer", sbt)
		t.set_stylebox("panel", "Panel", sbt)
	else:
		sb.bg_color = Color(0.05, 0.06, 0.08, 0.86)
		sb.set_corner_radius_all(6)
		sb.set_content_margin_all(18)
		t.set_stylebox("panel", "PanelContainer", sb)
		t.set_stylebox("panel", "Panel", sb)
	var normal := StyleBoxTexture.new()
	var hover := StyleBoxTexture.new()
	var pressed := StyleBoxTexture.new()
	for pair in [[normal, btn_n], [hover, btn_h], [pressed, btn_p]]:
		if pair[1]:
			pair[0].texture = pair[1]
			pair[0].set_texture_margin_all(12)
		else:
			var f := StyleBoxFlat.new()
			f.bg_color = (
				Color(0.1, 0.12, 0.16, 0.9)
				if pair[0] == normal
				else (
					Color(0.16, 0.2, 0.26, 0.95)
					if pair[0] == hover
					else Color(0.05, 0.06, 0.08, 0.95)
				)
			)
			f.set_corner_radius_all(4)
			f.set_border_width_all(1)
			f.border_color = Color(0.3, 0.35, 0.42)
			t.set_stylebox(
				"normal" if pair[0] == normal else ("hover" if pair[0] == hover else "pressed"),
				"Button",
				f
			)
			continue
		pair[0].set_content_margin_all(12)
		t.set_stylebox(
			"normal" if pair[0] == normal else ("hover" if pair[0] == hover else "pressed"),
			"Button",
			pair[0]
		)
	# ensure hover/pressed exist if textures were partial
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		if not t.has_stylebox(state, "Button"):
			t.set_stylebox(state, "Button", t.get_stylebox("normal", "Button"))
	if btn_h:
		# keyboard/gamepad focus: the hover sprite tinted amber so the selected entry is obvious
		var focus := StyleBoxTexture.new()
		focus.texture = btn_h
		focus.set_texture_margin_all(12)
		focus.set_content_margin_all(12)
		focus.modulate_color = Color(1.0, 0.78, 0.45)
		t.set_stylebox("focus", "Button", focus)
	# the button sprites are light silver, so the label has to be dark to stay readable
	if btn_n:
		t.set_color("font_color", "Button", Color(0.07, 0.08, 0.1))
		t.set_color("font_hover_color", "Button", Color(0.02, 0.03, 0.05))
		t.set_color("font_pressed_color", "Button", Color(0.15, 0.17, 0.22))
		t.set_color("font_focus_color", "Button", Color(0.02, 0.03, 0.05))
	else:
		t.set_color("font_color", "Button", Color(0.92, 0.93, 0.95))
		t.set_color("font_hover_color", "Button", Color(1, 1, 1))
		t.set_color("font_pressed_color", "Button", Color(0.8, 0.85, 0.95))
	t.set_font_size("font_size", "Button", 24)
	if display:
		t.set_font("font", "Button", display)
	t.set_type_variation("HeaderButton", "Button")
	# ProgressBar (rpm bar)
	var pb_bg := StyleBoxFlat.new()
	pb_bg.bg_color = Color(0.08, 0.09, 0.11, 0.8)
	var pb_fill := StyleBoxFlat.new()
	pb_fill.bg_color = Color(0.95, 0.25, 0.2)
	t.set_stylebox("background", "ProgressBar", pb_bg)
	t.set_stylebox("fill", "ProgressBar", pb_fill)
	# sliders
	var sl := StyleBoxFlat.new()
	sl.bg_color = Color(0.2, 0.22, 0.26)
	sl.set_corner_radius_all(3)
	sl.content_margin_top = 4
	sl.content_margin_bottom = 4
	t.set_stylebox("slider", "HSlider", sl)
	var grabber := StyleBoxFlat.new()
	grabber.bg_color = Color(0.9, 0.92, 0.95)
	grabber.set_corner_radius_all(6)
	grabber.set_content_margin_all(6)
	t.set_stylebox("grabberarea", "HSlider", sl)
	t.set_stylebox("grabberarea_highlight", "HSlider", sl)
	_cached = t
	return t


static func _tex(path: String) -> Texture2D:
	return load(path) if ResourceLoader.exists(path) else null


static func glyph(button_index: int, device_type: String) -> Texture2D:
	return InputManager.glyph_texture(button_index, device_type)
