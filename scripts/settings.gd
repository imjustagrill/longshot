extends RefCounted
## Persistent player settings (issue #9): look sensitivity, hip FOV, quality
## preset and keybinds. Stored in user://settings.cfg and applied by main.gd
## before the first mission. Defaults reproduce the pre-settings behaviour
## exactly (sens 1.0, hip FOV 62, HIGH quality, the stock keys), so a player
## who never opens the Settings screen sees no change.

const PATH := "user://settings.cfg"

const DEFAULT_SENS := 1.0
const SENS_MIN := 0.25
const SENS_MAX := 2.5
const SENS_STEP := 0.05

const DEFAULT_FOV := 62.0
const FOV_MIN := 50.0
const FOV_MAX := 90.0
const FOV_STEP := 1.0

const QUALITY_LABELS := ["LOW", "MEDIUM", "HIGH"]
const QUALITY_DEFAULT := 2
# Maps each preset onto the render knobs main.gd already tuned by hand:
# shadow atlas size / cascade count / soft-filter, SSAO, SSIL, glow and
# antialiasing. HIGH is exactly today's environment, sun and viewport set.
const QUALITY_PRESETS := [
	{"shadow_size": 2048, "soft_quality": 1, "splits": 2, "ssao": false, "ssil": false, "glow": false, "msaa": 0, "fxaa": 0},
	{"shadow_size": 4096, "soft_quality": 2, "splits": 4, "ssao": true, "ssil": false, "glow": true, "msaa": 1, "fxaa": 1},
	{"shadow_size": 8192, "soft_quality": 3, "splits": 4, "ssao": true, "ssil": true, "glow": true, "msaa": 2, "fxaa": 1},
]

# Rebindable InputMap actions. Defaults match the old hardcoded handling in
# main.gd: left mouse + Space fire, right mouse scopes, wheel zeros, Esc pauses.
const ACTIONS := ["fire", "scope", "reload", "zero_up", "zero_down", "pause", "bullet_cam"]
const ACTION_LABELS := {
	"fire": "FIRE",
	"scope": "SCOPE (HOLD)",
	"reload": "RELOAD",
	"zero_up": "ZERO UP",
	"zero_down": "ZERO DOWN",
	"pause": "PAUSE",
	"bullet_cam": "BULLET FOLLOW",
}

var sens := DEFAULT_SENS
var fov := DEFAULT_FOV
var quality := QUALITY_DEFAULT
var bindings: Dictionary = {}


func _init() -> void:
	bindings = default_bindings()


static func default_bindings() -> Dictionary:
	return {
		"fire": [tok_mouse(MOUSE_BUTTON_LEFT), tok_key(KEY_SPACE)],
		"scope": [tok_mouse(MOUSE_BUTTON_RIGHT)],
		"reload": [tok_key(KEY_R)],
		"zero_up": [tok_mouse(MOUSE_BUTTON_WHEEL_UP)],
		"zero_down": [tok_mouse(MOUSE_BUTTON_WHEEL_DOWN)],
		"pause": [tok_key(KEY_ESCAPE)],
		"bullet_cam": [tok_key(KEY_B)],
	}


# Bindings are stored as "key:<physical_keycode>" / "mouse:<button_index>" so
# settings.cfg stays plain text and portable across Godot builds.
static func tok_key(code: int) -> String:
	return "key:%d" % code


static func tok_mouse(btn: int) -> String:
	return "mouse:%d" % btn


static func token_from_event(event: InputEvent) -> String:
	if event is InputEventKey and event.pressed and event.physical_keycode != 0:
		return tok_key(int(event.physical_keycode))
	if event is InputEventMouseButton and event.pressed:
		return tok_mouse(int(event.button_index))
	return ""


static func event_from_token(tok: String) -> InputEvent:
	var bits := tok.split(":")
	if bits.size() != 2 or not bits[1].is_valid_int():
		return null
	match bits[0]:
		"key":
			var ek := InputEventKey.new()
			ek.physical_keycode = int(bits[1])
			return ek
		"mouse":
			var em := InputEventMouseButton.new()
			em.button_index = int(bits[1])
			return em
	return null


static func token_label(tok: String) -> String:
	var bits := tok.split(":")
	if bits.size() != 2 or not bits[1].is_valid_int():
		return "?"
	if bits[0] == "mouse":
		match int(bits[1]):
			MOUSE_BUTTON_LEFT: return "MOUSE LEFT"
			MOUSE_BUTTON_RIGHT: return "MOUSE RIGHT"
			MOUSE_BUTTON_MIDDLE: return "MOUSE MIDDLE"
			MOUSE_BUTTON_WHEEL_UP: return "WHEEL UP"
			MOUSE_BUTTON_WHEEL_DOWN: return "WHEEL DOWN"
		return "MOUSE %d" % int(bits[1])
	if bits[0] == "key":
		return OS.get_keycode_string(int(bits[1])).to_upper()
	return "?"


func binding_label(action: String) -> String:
	var arr: Array = bindings.get(action, [])
	var names: Array = []
	for tok in arr:
		names.append(token_label(str(tok)))
	return " / ".join(names)


func reset_defaults() -> void:
	sens = DEFAULT_SENS
	fov = DEFAULT_FOV
	quality = QUALITY_DEFAULT
	bindings = default_bindings()


func save_settings(path: String = PATH) -> bool:
	var cfg := ConfigFile.new()
	cfg.set_value("look", "sens", sens)
	cfg.set_value("look", "fov", fov)
	cfg.set_value("quality", "preset", quality)
	cfg.set_value("keys", "bindings", bindings.duplicate(true))
	# Ignore write failures: when user:// is not writable (some web builds)
	# the game keeps running with the in-memory values.
	return cfg.save(path) == OK


func load_settings(path: String = PATH) -> bool:
	reset_defaults()
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return false
	sens = clampf(float(cfg.get_value("look", "sens", DEFAULT_SENS)), SENS_MIN, SENS_MAX)
	fov = clampf(float(cfg.get_value("look", "fov", DEFAULT_FOV)), FOV_MIN, FOV_MAX)
	quality = clampi(int(cfg.get_value("quality", "preset", QUALITY_DEFAULT)), 0, QUALITY_LABELS.size() - 1)
	var saved = cfg.get_value("keys", "bindings", {})
	if saved is Dictionary:
		for action in ACTIONS:
			if not saved.has(action):
				continue
			var arr = saved[action]
			if not (arr is Array) or arr.is_empty():
				continue
			var clean: Array = []
			for tok in arr:
				var t := str(tok)
				if event_from_token(t) != null and not clean.has(t):
					clean.append(t)
			if not clean.is_empty():
				bindings[action] = clean
	return true


func apply_keys() -> void:
	# Replace every editable action's events so a rebind takes effect at once,
	# and a missing action is created (main.gd calls this right after
	# _setup_input at boot and again whenever the Settings screen changes).
	for action in ACTIONS:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		InputMap.action_erase_events(action)
		for tok in bindings.get(action, []):
			var ev := event_from_token(str(tok))
			if ev != null:
				InputMap.action_add_event(action, ev)


func rebind(action: String, token: String, path: String = PATH) -> void:
	if not ACTIONS.has(action) or event_from_token(token) == null:
		return
	if not bindings.has(action):
		bindings[action] = []
	var old: Array = bindings[action].duplicate()
	# Swap with any action already using this token so nothing ends up either
	# duplicated or unbound.
	if not old.has(token):
		for other in ACTIONS:
			if other == action:
				continue
			var arr: Array = bindings.get(other, [])
			if arr.has(token):
				arr.erase(token)
				if arr.is_empty() and old.size() > 0:
					arr.append(old[0])
	bindings[action] = [token]
	apply_keys()
	save_settings(path)


func apply_quality(env: Environment, sun: DirectionalLight3D, vp: Viewport) -> void:
	var p: Dictionary = QUALITY_PRESETS[clampi(quality, 0, QUALITY_PRESETS.size() - 1)]
	if env != null:
		env.glow_enabled = bool(p["glow"])
		env.ssao_enabled = bool(p["ssao"])
		env.ssil_enabled = bool(p["ssil"])
	if sun != null:
		sun.shadow_enabled = true
		if int(p["splits"]) == 2:
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
			sun.directional_shadow_split_1 = 0.20
		else:
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
			sun.directional_shadow_split_1 = 0.08
			sun.directional_shadow_split_2 = 0.22
			sun.directional_shadow_split_3 = 0.50
		sun.directional_shadow_blend_splits = true
	if vp != null:
		vp.msaa_3d = int(p["msaa"])
		vp.screen_space_aa = int(p["fxaa"])
	# Shadow atlas size and soft-filter quality are engine-wide settings.
	RenderingServer.directional_shadow_atlas_set_size(int(p["shadow_size"]), true)
	RenderingServer.directional_soft_shadow_filter_set_quality(int(p["soft_quality"]))
