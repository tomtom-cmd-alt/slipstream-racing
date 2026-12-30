extends Node
## InputManager — controller abstraction: device detection with hot-plug, per-device-type
## glyph sets (Xbox / PlayStation / Nintendo / generic), deadzone calibration, analog
## trigger curves, remappable bindings and rumble. Keyboard is NOT consulted here;
## single-player keyboard input is read through the InputMap in PlayerInput only.

signal device_list_changed
signal device_type_changed(device: int, type: String)

const TYPE_XBOX := "xbox"
const TYPE_PLAYSTATION := "playstation"
const TYPE_NINTENDO := "nintendo"
const TYPE_GENERIC := "generic"

## Logical actions a controller can drive. Bindings map these to raw JoyButton/JoyAxis
## indices (SDL ordering: 0 = south/bottom button, 1 = east/right, 2 = west/left, 3 = north/top).
const ACTIONS := [
	"throttle",
	"brake",
	"steer",
	"handbrake",
	"camera",
	"look_back",
	"pause",
	"confirm",
	"back",
	"nav_up",
	"nav_down",
	"nav_left",
	"nav_right",
	"restart"
]

const DEFAULT_BINDINGS := {
	"throttle": {"kind": "axis", "index": JOY_AXIS_TRIGGER_RIGHT, "sign": 1.0},
	"brake": {"kind": "axis", "index": JOY_AXIS_TRIGGER_LEFT, "sign": 1.0},
	"steer": {"kind": "axis", "index": JOY_AXIS_LEFT_X, "sign": 1.0},
	"handbrake": {"kind": "button", "index": JOY_BUTTON_X},
	"camera": {"kind": "button", "index": JOY_BUTTON_Y},
	"look_back": {"kind": "button", "index": JOY_BUTTON_B},
	"pause": {"kind": "button", "index": JOY_BUTTON_START},
	"restart": {"kind": "button", "index": JOY_BUTTON_BACK},
	"confirm": {"kind": "button", "index": JOY_BUTTON_A},
	"back": {"kind": "button", "index": JOY_BUTTON_B},
	"nav_up": {"kind": "button", "index": JOY_BUTTON_DPAD_UP},
	"nav_down": {"kind": "button", "index": JOY_BUTTON_DPAD_DOWN},
	"nav_left": {"kind": "button", "index": JOY_BUTTON_DPAD_LEFT},
	"nav_right": {"kind": "button", "index": JOY_BUTTON_DPAD_RIGHT},
}

## Physical button → glyph file name per device family (Nintendo labels its bottom
## button "B" and its right button "A"; PlayStation uses shapes).
const GLYPH_NAMES := {
	TYPE_XBOX:
	{
		0: "a",
		1: "b",
		2: "x",
		3: "y",
		4: "back",
		5: "guide",
		6: "start",
		7: "l3",
		8: "r3",
		9: "lb",
		10: "rb",
		11: "dpad_up",
		12: "dpad_down",
		13: "dpad_left",
		14: "dpad_right"
	},
	TYPE_PLAYSTATION:
	{
		0: "cross",
		1: "circle",
		2: "square",
		3: "triangle",
		4: "back",
		5: "guide",
		6: "start",
		7: "l3",
		8: "r3",
		9: "lb",
		10: "rb",
		11: "dpad_up",
		12: "dpad_down",
		13: "dpad_left",
		14: "dpad_right"
	},
	TYPE_NINTENDO:
	{
		0: "b",
		1: "a",
		2: "y",
		3: "x",
		4: "back",
		5: "guide",
		6: "start",
		7: "l3",
		8: "r3",
		9: "lb",
		10: "rb",
		11: "dpad_up",
		12: "dpad_down",
		13: "dpad_left",
		14: "dpad_right"
	},
	TYPE_GENERIC:
	{
		0: "a",
		1: "b",
		2: "x",
		3: "y",
		4: "back",
		5: "guide",
		6: "start",
		7: "l3",
		8: "r3",
		9: "lb",
		10: "rb",
		11: "dpad_up",
		12: "dpad_down",
		13: "dpad_left",
		14: "dpad_right"
	},
}
const AXIS_GLYPHS := {
	JOY_AXIS_TRIGGER_LEFT: "lt",
	JOY_AXIS_TRIGGER_RIGHT: "rt",
	JOY_AXIS_LEFT_X: "lstick",
	JOY_AXIS_LEFT_Y: "lstick",
	JOY_AXIS_RIGHT_X: "rstick",
	JOY_AXIS_RIGHT_Y: "rstick"
}

const VENDOR_MICROSOFT := 0x045E
const VENDOR_SONY := 0x054C
const VENDOR_NINTENDO := 0x057E

var device_types: Dictionary = {}


func _ready() -> void:
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	_refresh_devices()


func _refresh_devices() -> void:
	for d in Input.get_connected_joypads():
		_classify(d)


func _on_joy_connection_changed(device: int, connected: bool) -> void:
	if connected:
		_classify(device)
	else:
		device_types.erase(device)
	device_list_changed.emit()


func _classify(device: int) -> void:
	var t := detect_type(device)
	if device_types.get(device, "") != t:
		device_types[device] = t
		device_type_changed.emit(device, t)


func detect_type(device: int) -> String:
	var info: Dictionary = Input.get_joy_info(device)
	var name := String(Input.get_joy_name(device)).to_lower()
	var vendor := int(info.get("vendor_id", 0))
	if (
		vendor == VENDOR_SONY
		or name.contains("dualshock")
		or name.contains("dualsense")
		or name.contains("wireless controller")
		or name.contains("playstation")
	):
		return TYPE_PLAYSTATION
	if (
		vendor == VENDOR_NINTENDO
		or name.contains("nintendo")
		or name.contains("pro controller")
		or name.contains("switch")
		or name.contains("joy")
	):
		return TYPE_NINTENDO
	if (
		vendor == VENDOR_MICROSOFT
		or name.contains("xbox")
		or name.contains("xinput")
		or name.contains("x-Box".to_lower())
		or name.contains("series x")
		or name.contains("controller")
	):
		return TYPE_XBOX
	if info.has("vendor_id") and vendor != 0:
		return TYPE_GENERIC
	return TYPE_XBOX if name.contains("controller") else TYPE_GENERIC


func connected_devices() -> Array[int]:
	var out: Array[int] = []
	for d in Input.get_connected_joypads():
		out.append(int(d))
	return out


func device_type(device: int) -> String:
	if not device_types.has(device):
		_classify(device)
	return device_types.get(device, TYPE_GENERIC)


func device_name(device: int) -> String:
	return Input.get_joy_name(device)


# --- bindings -------------------------------------------------------------------


func bindings_for(device: int) -> Dictionary:
	var t := device_type(device)
	var overrides: Dictionary = SaveSystem.settings().get("bindings", {}).get(t, {})
	var out := DEFAULT_BINDINGS.duplicate(true)
	for k in overrides.keys():
		out[k] = overrides[k]
	return out


func set_binding(device_type_name: String, action: String, binding: Dictionary) -> void:
	var all: Dictionary = SaveSystem.settings().get("bindings", {})
	var for_type: Dictionary = all.get(device_type_name, {})
	for_type[action] = binding
	all[device_type_name] = for_type
	SaveSystem.set_setting("bindings", all)


func reset_bindings(device_type_name: String) -> void:
	var all: Dictionary = SaveSystem.settings().get("bindings", {})
	all.erase(device_type_name)
	SaveSystem.set_setting("bindings", all)


func deadzone_for(device: int) -> float:
	var dz: Dictionary = SaveSystem.settings().get("deadzones", {})
	if dz.has(str(device)):
		return clampf(float(dz[str(device)]), 0.0, 0.5)
	return 0.15


func set_deadzone(device: int, value: float) -> void:
	var dz: Dictionary = SaveSystem.settings().get("deadzones", {})
	dz[str(device)] = clampf(value, 0.0, 0.5)
	SaveSystem.set_setting("deadzones", dz)


# --- raw reads ------------------------------------------------------------------


static func apply_deadzone(value: float, deadzone: float) -> float:
	var v := absf(value)
	if v <= deadzone:
		return 0.0
	return signf(value) * ((v - deadzone) / (1.0 - deadzone))


func trigger(device: int, action: String) -> float:
	## Analog value 0..1 with the user's trigger curve applied.
	var b: Dictionary = bindings_for(device).get(action, {})
	if b.get("kind", "") == "axis":
		var raw := Input.get_joy_axis(device, int(b["index"])) * float(b.get("sign", 1.0))
		var v := clampf(raw, 0.0, 1.0)
		return pow(v, float(SaveSystem.settings().get("trigger_curve", 1.5)))
	if b.get("kind", "") == "button":
		return 1.0 if Input.is_joy_button_pressed(device, int(b["index"])) else 0.0
	return 0.0


func axis(device: int, action: String) -> float:
	var b: Dictionary = bindings_for(device).get(action, {})
	if b.get("kind", "") == "axis":
		var raw := Input.get_joy_axis(device, int(b["index"])) * float(b.get("sign", 1.0))
		return apply_deadzone(raw, deadzone_for(device))
	if b.get("kind", "") == "button":
		return 1.0 if Input.is_joy_button_pressed(device, int(b["index"])) else 0.0
	return 0.0


func button(device: int, action: String) -> bool:
	var b: Dictionary = bindings_for(device).get(action, {})
	if b.get("kind", "") == "button":
		return Input.is_joy_button_pressed(device, int(b["index"]))
	if b.get("kind", "") == "axis":
		return trigger(device, action) > 0.6
	return false


func just_pressed(device: int, action: String) -> bool:
	return button(device, action) and not _prev_frame.get(device, {}).get(action, false)


## Navigation axis: dpad buttons or left stick with deadzone, returns -1/0/1.
func nav_axis(device: int, horizontal: bool) -> float:
	var bname := "nav_right" if horizontal else "nav_down"
	var nname := "nav_left" if horizontal else "nav_up"
	var v := (1.0 if button(device, bname) else 0.0) - (1.0 if button(device, nname) else 0.0)
	if absf(v) > 0.0:
		return signf(v)
	var raw := Input.get_joy_axis(device, JOY_AXIS_LEFT_X if horizontal else JOY_AXIS_LEFT_Y)
	raw = apply_deadzone(raw, 0.35)
	return signf(raw) if absf(raw) > 0.0 else 0.0


# --- glyphs ---------------------------------------------------------------------


func glyph_name(device_type_name: String, button_index: int) -> String:
	return GLYPH_NAMES.get(device_type_name, GLYPH_NAMES[TYPE_GENERIC]).get(button_index, "a")


func glyph_texture(button_index: int, device_type_name: String) -> Texture2D:
	## Tries the device-specific glyph folder, then the generic folder.
	var names: Array[String] = [glyph_name(device_type_name, button_index)]
	var generic: String = glyph_name(TYPE_GENERIC, button_index)
	if not names.has(generic):
		names.append(generic)
	for folder in [device_type_name, TYPE_GENERIC]:
		for n in names:
			var path := "res://assets/ui/controller_glyphs/%s/%s.png" % [folder, n]
			if ResourceLoader.exists(path):
				return load(path)
	return null


func axis_glyph_texture(axis_index: int, device_type_name: String) -> Texture2D:
	var n: String = AXIS_GLYPHS.get(axis_index, "lstick")
	for folder in [device_type_name, TYPE_GENERIC]:
		var path := "res://assets/ui/controller_glyphs/%s/%s.png" % [folder, n]
		if ResourceLoader.exists(path):
			return load(path)
	return null


# --- rumble ---------------------------------------------------------------------


func rumble(device: int, weak: float, strong: float, duration: float = 0.15) -> void:
	if device < 0 or not device_types.has(device):
		return
	Input.start_joy_vibration(device, clampf(weak, 0.0, 1.0), clampf(strong, 0.0, 1.0), duration)


var _prev_frame: Dictionary = {}


func _process(_delta: float) -> void:
	var cur: Dictionary = {}
	for d in connected_devices():
		var m: Dictionary = {}
		for a in ACTIONS:
			m[a] = button(d, a)
		cur[d] = m
	_prev_frame = cur
