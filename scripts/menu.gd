extends CanvasLayer

## Front-end menu: boot screen, pause screen, settings and controls panels.
## Built procedurally like the HUD (no theme resource) so it matches the
## brass-on-dark range readout. The settings live here and are persisted to
## user:// so the range keeps the chosen wind after a reload.

const SETTINGS_PATH := "user://longshot.cfg"
const LoadoutScript := preload("res://scripts/loadout.gd")
# Persistent look/FOV/quality/keybind model (issue #9), saved to user://settings.cfg.
const SettingsScript := preload("res://scripts/settings.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const WIND_LABELS := ["CALM", "LIGHT", "STANDARD", "GUSTY"]
const WIND_SCALES := [0.0, 0.55, 1.0, 1.65]
# Master-bus volume steps (index 0 = bus 0) with the 0 % step mapped to a
# -80 dB floor instead of linear_to_db(0) = -inf.
const VOL_LABELS := ["100 %", "60 %", "30 %", "0 %"]
const VOL_PERCENT := [100, 60, 30, 0]
const VOLUME_MUTE_DB := -80.0
# Mouse look multipliers kept for the legacy sens_scale() accessor / selftest;
# the live sensitivity is the slider in scripts/settings.gd (default 1.0).
const SENS_SCALES := [0.5, 0.75, 1.0, 1.5]
const SENS_DEFAULT := 2

signal start_pressed
signal course_pressed
signal mission_pressed
signal retry_pressed
signal resume_pressed
signal restart_pressed
signal main_menu_pressed
signal setting_changed(key: String, value)

var values := {"wind": 2, "bullet_cam": true, "hit_cam": true, "fullscreen": false, "volume": 0, "sens": SENS_DEFAULT, "gun": 0, "ammo": 0, "supp": false, "scope": 1, "sidearm": 0}
# Persistent user settings (scripts/settings.gd). main.gd takes this instance
# over so the menu and the game always read the same values.
var settings = SettingsScript.new()
var _sens_slider: HSlider
var _sens_val: Label
var _fov_slider: HSlider
var _fov_val: Label
var _quality_btns: Array = []
var _key_btns := {}
var _binding_action := ""
var _screen := "main"
var _return_to := "main"
var _root: Control
var _main_root: Control
var _pause_root: Control
var _settings_root: Control
var _controls_root: Control
var _result_root: Control
var _result_title: Label
var _result_score: Label
var _result_body: Label
var _result_head: Label
var _retry_btn: Button
var _retry_mode := "course"
var _wind_btn: Button
var _cam_btn: Button
var _hit_btn: Button
var _fs_btn: Button
var _vol_btn: Button
var _pause_title: Label
var _loadout_info: Label
var _loadout_root: Control
var _lo_return := "main"
var _lo_gun_btns: Array = []
var _lo_ammo_btns: Array = []
var _lo_supp_btn: Button
var _lo_scope_btns: Array = []
var _lo_scope_desc: Label
var _lo_side_btns: Array = []
var _lo_side_desc: Label
var _lo_name: Label
var _lo_note: Label
var _lo_ammo_desc: Label
var _lo_bars := {}
var _main_lo_name: Label
var _preview_vp: SubViewport
var _preview_pivot: Node3D
var _preview_key := ""
# Second turntable beside the rifle: the selected sidearm's imported GLB, so
# the 1911 and the revolver are shown as models rather than name-only buttons.
var _preview_vp2: SubViewport
var _preview_pivot2: Node3D
var _preview_key2 := ""
var _lo_side_name: Label
var _preview_t := 0.0
const AMMO_DESC := {
	"match": "Full velocity, lowest drag. The accurate long-range default.",
	"subsonic": "Fixed 320 m/s, no sonic crack. Big drop; pair with the suppressor.",
	"hp": "8 % slower with more drag, but body hits drop targets outright.",
}


func _ready() -> void:
	layer = 20
	# Must keep running while get_tree().paused is true: pausing the range is
	# exactly when the pause panel has to accept clicks.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load()
	# Persisted look/FOV/quality/keybinds (issue #9) load before the UI is
	# built; main.gd re-applies them to the live range on boot.
	settings.load_settings()
	settings.apply_keys()
	# Re-apply persisted system settings before the menu is ever shown.
	apply_audio()
	apply_fullscreen()
	_build()
	visible = false


# Keybind capture (issue #9): while a binding button is armed, the next key or
# mouse button rebinds that InputMap action via scripts/settings.gd. Esc cancels.
func _input(event: InputEvent) -> void:
	if _binding_action == "" or not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		get_viewport().set_input_as_handled()
		var action := _binding_action
		_binding_action = ""
		if event.physical_keycode != KEY_ESCAPE:
			settings.rebind(action, SettingsScript.token_from_event(event))
			setting_changed.emit("keybind", action)
		_refresh_settings_panel()
	elif event is InputEventMouseButton and event.pressed:
		get_viewport().set_input_as_handled()
		var action := _binding_action
		_binding_action = ""
		settings.rebind(action, SettingsScript.token_from_event(event))
		_refresh_settings_panel()
		setting_changed.emit("keybind", action)


func _load() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	values["wind"] = clampi(int(cfg.get_value("game", "wind", 2)), 0, WIND_LABELS.size() - 1)
	values["bullet_cam"] = bool(cfg.get_value("game", "bullet_cam", true))
	values["hit_cam"] = bool(cfg.get_value("game", "hit_cam", true))
	values["fullscreen"] = bool(cfg.get_value("game", "fullscreen", false))
	values["volume"] = clampi(int(cfg.get_value("game", "volume", 0)), 0, VOL_LABELS.size() - 1)
	values["sens"] = clampi(int(cfg.get_value("game", "sens", SENS_DEFAULT)), 0, SENS_SCALES.size() - 1)
	values["gun"] = posmod(int(cfg.get_value("game", "gun", 0)), LoadoutScript.GUNS.size())
	values["ammo"] = posmod(int(cfg.get_value("game", "ammo", 0)), LoadoutScript.AMMOS.size())
	values["supp"] = bool(cfg.get_value("game", "supp", false))
	values["scope"] = posmod(int(cfg.get_value("game", "scope", 1)), LoadoutScript.SCOPES.size())
	values["sidearm"] = posmod(int(cfg.get_value("game", "sidearm", 0)), LoadoutScript.SIDEARMS.size())


func _save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("game", "wind", int(values["wind"]))
	cfg.set_value("game", "bullet_cam", bool(values["bullet_cam"]))
	cfg.set_value("game", "hit_cam", bool(values["hit_cam"]))
	cfg.set_value("game", "fullscreen", bool(values["fullscreen"]))
	cfg.set_value("game", "volume", int(values["volume"]))
	cfg.set_value("game", "sens", int(values["sens"]))
	cfg.set_value("game", "gun", int(values["gun"]))
	cfg.set_value("game", "ammo", int(values["ammo"]))
	cfg.set_value("game", "supp", bool(values["supp"]))
	cfg.set_value("game", "scope", int(values["scope"]))
	cfg.set_value("game", "sidearm", int(values["sidearm"]))
	cfg.save(SETTINGS_PATH)


## Called by main.gd when 1-5 / C / X change the loadout in-game so the menu
## reflects it on the next pause and it survives a reload.
func set_loadout(g: int, a: int, sup: bool, sc: int = 1, sd: int = 0) -> void:
	values["gun"] = g
	values["ammo"] = a
	values["supp"] = sup
	values["scope"] = posmod(sc, LoadoutScript.SCOPES.size())
	values["sidearm"] = posmod(sd, LoadoutScript.SIDEARMS.size())
	_save()
	_refresh_loadout_labels()


func wind_scale() -> float:
	return float(WIND_SCALES[clampi(int(values["wind"]), 0, WIND_SCALES.size() - 1)])


func sens_scale() -> float:
	return float(SENS_SCALES[clampi(int(values["sens"]), 0, SENS_SCALES.size() - 1)])


func is_fullscreen() -> bool:
	return bool(values["fullscreen"])


func volume_db_at(idx: int) -> float:
	var pct := float(VOL_PERCENT[clampi(idx, 0, VOL_PERCENT.size() - 1)])
	if pct <= 0.0:
		return VOLUME_MUTE_DB
	return linear_to_db(pct / 100.0)


func volume_db() -> float:
	return volume_db_at(int(values["volume"]))


func fullscreen_allowed() -> bool:
	# Browsers own their window, so the WASM build must never call the window
	# mode API; the headless server has no window to configure either.
	return not OS.has_feature("web") and DisplayServer.get_name() != "headless"


func apply_audio() -> void:
	AudioServer.set_bus_volume_db(0, volume_db())


func apply_fullscreen() -> void:
	if not fullscreen_allowed():
		return
	var mode := DisplayServer.WINDOW_MODE_FULLSCREEN if is_fullscreen() else DisplayServer.WINDOW_MODE_WINDOWED
	DisplayServer.window_set_mode(mode)


func retry_mode() -> String:
	return _retry_mode


func is_open() -> bool:
	return visible


func open_main() -> void:
	_screen = "main"
	visible = true
	_show_screen("main")


func open_pause() -> void:
	_screen = "pause"
	visible = true
	_show_screen("pause")


func close() -> void:
	visible = false


# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------

func _build() -> void:
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.theme = UiTheme.build()
	add_child(_root)

	# Dim the 3D range behind the panels; a darker column on the left keeps the
	# title and buttons readable against a bright sky.
	var dim := ColorRect.new()
	dim.color = Color(0.015, 0.022, 0.028, 0.62)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(dim)
	var col := ColorRect.new()
	col.color = Color(0.018, 0.026, 0.032, 0.92)
	col.position = Vector2.ZERO
	col.size = Vector2(560, 720)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(col)
	var rule := ColorRect.new()
	rule.color = Color(0.92, 0.72, 0.38, 0.50)
	rule.position = Vector2(560, 0)
	rule.size = Vector2(2, 720)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(rule)
	# Scrim over the right half so the bright sky and rifle viewmodel stay a
	# faint backdrop behind the brief and loadout cards.
	var rcol := ColorRect.new()
	rcol.color = Color(0.016, 0.024, 0.030, 0.84)
	rcol.position = Vector2(562, 0)
	rcol.size = Vector2(718, 720)
	rcol.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(rcol)

	_main_root = _screen_root()
	_build_main(_main_root)
	_pause_root = _screen_root()
	_build_pause(_pause_root)
	_settings_root = _screen_root()
	_build_settings(_settings_root)
	_controls_root = _screen_root()
	_build_controls(_controls_root)
	_loadout_root = _screen_root()
	_build_loadout(_loadout_root)
	_result_root = _screen_root()
	_build_result(_result_root)

	# Footer belongs to the boot screen only; over the pause card it read as
	# background bleed-through.
	_label(_main_root, Vector2(600, 646), "LONGSHOT RANGE  ·  EARLY TEST BUILD", 13, Color(0.62, 0.68, 0.68, 0.75))
	_label(_main_root, Vector2(600, 668), "Real projectile  ·  gravity  ·  quadratic drag  ·  crosswind  ·  zeroing solver", 13, Color(0.62, 0.68, 0.68, 0.62))
	_label(_main_root, Vector2(600, 690), "Audio (CC0, Freesound): Zott820 — bolt cycle  ·  AugustSandberg — reload", 12, Color(0.62, 0.68, 0.68, 0.62))


func _screen_root() -> Control:
	var c := Control.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.visible = false
	_root.add_child(c)
	return c


func _build_main(p: Control) -> void:
	_label(p, Vector2(58, 74), "LONGSHOT", 80, Color(0.97, 0.94, 0.84), UiTheme.tracked(UiTheme.display(), 2))
	var rule := ColorRect.new()
	rule.color = Color(0.92, 0.72, 0.38, 0.85)
	rule.position = Vector2(62, 182)
	rule.size = Vector2(320, 2)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(rule)
	_label(p, Vector2(62, 194), "BOLT-ACTION SNIPER SIMULATION  //  100–2200 m", 15, Color(0.88, 0.80, 0.60), UiTheme.tracked(UiTheme.display(), 2))
	# Body and button box moved up to make room for the fifth boot button
	# (SNIPER MISSION): 356 + 5*46 + 4*8 = 618, clear of the footer at y=640.
	var body := _label(p, Vector2(66, 232), "A 2,200 m rifle range with a real projectile in flight.\nRead the wind, dial elevation for range, then send one\nround and follow it all the way to the plate.", 16, Color(0.80, 0.85, 0.84))
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.size = Vector2(430, 110)

	# Six buttons now (LOADOUT added): 330 + 6*46 + 5*8 = 646, clear of the
	# control hint moved to y=662.
	var box := VBoxContainer.new()
	box.position = Vector2(64, 330)
	box.size = Vector2(380, 0)
	box.add_theme_constant_override("separation", 8)
	p.add_child(box)
	var start := _button("ENTER THE RANGE", true)
	start.pressed.connect(func(): start_pressed.emit())
	box.add_child(start)
	var course := _button("QUALIFICATION COURSE", false)
	course.pressed.connect(func(): course_pressed.emit())
	box.add_child(course)
	var mission := _button("KESTREL VALLEY", false)
	mission.pressed.connect(func(): mission_pressed.emit())
	box.add_child(mission)
	var lo_btn := _button("LOADOUT", false)
	lo_btn.pressed.connect(func(): _open_loadout("main"))
	box.add_child(lo_btn)
	var settings := _button("SETTINGS", false)
	settings.pressed.connect(func(): _open_sub("settings", "main"))
	box.add_child(settings)
	var controls := _button("CONTROLS", false)
	controls.pressed.connect(func(): _open_sub("controls", "main"))
	box.add_child(controls)

	# Quiet control hint in the empty lower-left, aligned with the cards.
	_label(p, Vector2(66, 662), "SPACE fire  ·  RMB scope  ·  Wheel zero  ·  R reload  ·  Esc pause", 13, Color(0.62, 0.68, 0.68, 0.75))

	# Right-hand column: one brief card over one loadout card, on a scrim so
	# the 3D range behind no longer competes with the text. The old version
	# stacked three panels over the raw scene and the 46 px button minimum
	# overflowed the 34 px loadout rows, collapsing the strip (01:12 shot).
	var notes := Panel.new()
	notes.position = Vector2(600, 56)
	notes.size = Vector2(640, 342)
	notes.mouse_filter = Control.MOUSE_FILTER_IGNORE
	notes.add_theme_stylebox_override("panel", _flat_style(Color(0.025, 0.04, 0.05, 0.78), Color(0.72, 0.65, 0.46, 0.45)))
	p.add_child(notes)
	_header(p, Vector2(628, 74), "RANGE BRIEF")
	var n1 := _label(p, Vector2(628, 116), "ELEVATION\nWheel up raises the zero in 100 m steps. A 200 m zero drops\n8 cm at 100 m and needs 9.8 mil of holdover at 800 m.", 15, Color(0.80, 0.85, 0.84))
	n1.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	n1.size = Vector2(584, 86)
	var n2 := _label(p, Vector2(628, 214), "WIND\nFlags and the readout show the same wind the round feels.\nIt veers slowly from side to side and strengthens with distance.", 15, Color(0.80, 0.85, 0.84))
	n2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	n2.size = Vector2(584, 86)
	var n3 := _label(p, Vector2(628, 312), "BULLET FOLLOW\n[B] cuts to a chase camera in 0.3× time. The vapor cone and\nMach readout show the round crossing the sound barrier.", 15, Color(0.80, 0.85, 0.84))
	n3.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	n3.size = Vector2(584, 80)

	# Loadout summary card. The old inline strip had a sizing bug (size set
	# before custom_minimum_size, so the 288 px half buttons stayed 380 px and
	# SUPPRESSOR spilled past the card edge, v118 capture); picking gear now
	# lives on its own LOADOUT screen and this card just shows the current kit.
	var lo := Panel.new()
	lo.position = Vector2(600, 416)
	lo.size = Vector2(640, 212)
	lo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lo.add_theme_stylebox_override("panel", _flat_style(Color(0.025, 0.04, 0.05, 0.78), Color(0.72, 0.65, 0.46, 0.45)))
	p.add_child(lo)
	_header(p, Vector2(628, 428), "LOADOUT")
	_main_lo_name = _label(p, Vector2(628, 464), "", 26, Color(0.97, 0.94, 0.84))
	_loadout_info = _label(p, Vector2(628, 504), "", 15, Color(0.78, 0.84, 0.82))
	_loadout_info.size = Vector2(584, 44)
	_loadout_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var change := _button("CHANGE LOADOUT", true, 584.0, 44.0)
	change.position = Vector2(628, 566)
	change.pressed.connect(func(): _open_loadout("main"))
	p.add_child(change)
	_refresh_loadout_labels()


func _build_pause(p: Control) -> void:
	var shade := ColorRect.new()
	shade.color = Color(0.012, 0.018, 0.024, 0.70)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(shade)
	var card := Panel.new()
	card.position = Vector2(410, 118)
	card.size = Vector2(460, 486)
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_theme_stylebox_override("panel", _flat_style(Color(0.028, 0.042, 0.052, 0.96), Color(0.72, 0.65, 0.46, 0.55)))
	p.add_child(card)
	_pause_title = _label(card, Vector2(46, 34), "PAUSED", 40, Color(0.97, 0.94, 0.84))
	var rule := ColorRect.new()
	rule.color = Color(0.92, 0.72, 0.38, 0.85)
	rule.position = Vector2(48, 100)
	rule.size = Vector2(180, 2)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(rule)
	var box := VBoxContainer.new()
	box.position = Vector2(48, 132)
	box.size = Vector2(364, 0)
	box.add_theme_constant_override("separation", 10)
	card.add_child(box)
	var resume := _button("RESUME", true)
	resume.pressed.connect(func(): resume_pressed.emit())
	box.add_child(resume)
	var restart := _button("RESTART RANGE", false)
	restart.pressed.connect(func(): restart_pressed.emit())
	box.add_child(restart)
	# 132 + 6*46 + 5*10 = 458, inside the 486 px card.
	var lo_btn := _button("LOADOUT", false)
	lo_btn.pressed.connect(func(): _open_loadout("pause"))
	box.add_child(lo_btn)
	var settings := _button("SETTINGS", false)
	settings.pressed.connect(func(): _open_sub("settings", "pause"))
	box.add_child(settings)
	var controls := _button("CONTROLS", false)
	controls.pressed.connect(func(): _open_sub("controls", "pause"))
	box.add_child(controls)
	var to_main := _button("MAIN MENU", false)
	to_main.pressed.connect(func(): main_menu_pressed.emit())
	box.add_child(to_main)


func _build_settings(p: Control) -> void:
	# Two-card layout (issue #9): GAME keeps the original wind / camera /
	# volume toggles; VIEW & CONTROLS adds sliders, quality preset and the
	# keybind editor from scripts/settings.gd.
	var shade := ColorRect.new()
	shade.color = Color(0.012, 0.018, 0.024, 0.88)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(shade)
	_label(p, Vector2(60, 26), "SETTINGS", 44, Color(0.97, 0.94, 0.84))
	var rule := ColorRect.new()
	rule.color = Color(0.92, 0.72, 0.38, 0.85)
	rule.position = Vector2(62, 94)
	rule.size = Vector2(220, 2)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(rule)
	_label(p, Vector2(300, 48), "Look, quality and keybinds save to settings.cfg  ·  changes apply at once", 14, Color(0.70, 0.76, 0.76))

	var card := _card(p, Vector2(60, 112), Vector2(520, 568))
	_header(card, Vector2(24, 16), "GAME", 472.0)
	var box := VBoxContainer.new()
	box.position = Vector2(24, 54)
	box.size = Vector2(472, 0)
	box.add_theme_constant_override("separation", 8)
	card.add_child(box)
	# Five 46 px rows with 8 px gaps: 54 + 5*46 + 4*8 = 316, hint below at 334.
	_wind_btn = _button("", false, 472.0)
	_wind_btn.pressed.connect(_cycle_wind)
	box.add_child(_wind_btn)
	_cam_btn = _button("", false, 472.0)
	_cam_btn.pressed.connect(_toggle_cam)
	box.add_child(_cam_btn)
	_hit_btn = _button("", false, 472.0)
	_hit_btn.pressed.connect(_toggle_hit_cam)
	box.add_child(_hit_btn)
	_fs_btn = _button("", false, 472.0)
	_fs_btn.pressed.connect(_toggle_fullscreen)
	box.add_child(_fs_btn)
	_vol_btn = _button("", false, 472.0)
	_vol_btn.pressed.connect(_cycle_volume)
	box.add_child(_vol_btn)
	var hint := _label(card, Vector2(24, 334), "Wind scales the same model the flags, the HUD and the\nround use. Game options save to longshot.cfg; look,\nquality and keys save to settings.cfg. Fullscreen is\ndesktop-only (the browser owns its window).", 13, Color(0.70, 0.76, 0.76))
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.size = Vector2(472, 90)
	var back := _button("BACK", true, 472.0, 44.0)
	back.pressed.connect(func(): _show_screen(_return_to))
	back.position = Vector2(24, 506)
	card.add_child(back)

	var card2 := _card(p, Vector2(600, 112), Vector2(620, 568))
	_header(card2, Vector2(24, 16), "VIEW & CONTROLS", 472.0)
	_label(card2, Vector2(24, 58), "MOUSE SENSITIVITY", 15, Color(0.82, 0.86, 0.85))
	_sens_slider = _slider(card2, Vector2(250, 56), SettingsScript.SENS_MIN, SettingsScript.SENS_MAX, SettingsScript.SENS_STEP)
	_sens_slider.value_changed.connect(_on_sens_slider)
	_sens_val = _label(card2, Vector2(500, 58), "", 15, Color(0.96, 0.86, 0.58), UiTheme.mono())
	_sens_val.size = Vector2(96, 22)
	_sens_val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT

	_label(card2, Vector2(24, 96), "FIELD OF VIEW", 15, Color(0.82, 0.86, 0.85))
	_fov_slider = _slider(card2, Vector2(250, 94), SettingsScript.FOV_MIN, SettingsScript.FOV_MAX, SettingsScript.FOV_STEP)
	_fov_slider.value_changed.connect(_on_fov_slider)
	_fov_val = _label(card2, Vector2(500, 96), "", 15, Color(0.96, 0.86, 0.58), UiTheme.mono())
	_fov_val.size = Vector2(96, 22)
	_fov_val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT

	_label(card2, Vector2(24, 132), "QUALITY PRESET", 15, Color(0.82, 0.86, 0.85))
	_quality_btns.clear()
	for i in SettingsScript.QUALITY_LABELS.size():
		var qb := _button(SettingsScript.QUALITY_LABELS[i], false, 88.0, 36.0)
		qb.position = Vector2(250 + i * 94, 126)
		qb.alignment = HORIZONTAL_ALIGNMENT_CENTER
		qb.add_theme_font_size_override("font_size", 13)
		qb.pressed.connect(_pick_quality.bind(i))
		card2.add_child(qb)
		_quality_btns.append(qb)

	_header(card2, Vector2(24, 172), "KEYBINDS", 472.0)
	_label(card2, Vector2(24, 206), "Click a binding, then press a key or mouse button  ·  Esc cancels", 13, Color(0.70, 0.76, 0.76))
	_key_btns.clear()
	# Seven 34 px rows from 244: last button ends at 478, clear of RESET at 506.
	for i in SettingsScript.ACTIONS.size():
		var action: String = SettingsScript.ACTIONS[i]
		var y := 244.0 + i * 34.0
		_label(card2, Vector2(24, y + 4), SettingsScript.ACTION_LABELS[action], 14, Color(0.82, 0.86, 0.85))
		var kb := _button("", false, 330.0, 30.0)
		kb.position = Vector2(250, y)
		kb.alignment = HORIZONTAL_ALIGNMENT_CENTER
		kb.add_theme_font_size_override("font_size", 13)
		kb.pressed.connect(_begin_rebind.bind(action))
		card2.add_child(kb)
		_key_btns[action] = kb

	var reset := _button("RESET DEFAULTS", false, 472.0, 44.0)
	reset.position = Vector2(24, 506)
	reset.pressed.connect(_reset_user_settings)
	card2.add_child(reset)
	_refresh_setting_labels()


func _slider(parent: Node, pos: Vector2, min_v: float, max_v: float, step_v: float) -> HSlider:
	var s := HSlider.new()
	s.position = pos
	s.size = Vector2(240, 24)
	s.min_value = min_v
	s.max_value = max_v
	s.step = step_v
	s.focus_mode = Control.FOCUS_NONE
	s.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	UiTheme.style_slider(s)
	parent.add_child(s)
	return s


func _on_sens_slider(v: float) -> void:
	if settings == null:
		return
	settings.sens = clampf(v, SettingsScript.SENS_MIN, SettingsScript.SENS_MAX)
	settings.save_settings()
	_refresh_settings_panel()
	setting_changed.emit("sens", settings.sens)


func _on_fov_slider(v: float) -> void:
	if settings == null:
		return
	settings.fov = clampf(v, SettingsScript.FOV_MIN, SettingsScript.FOV_MAX)
	settings.save_settings()
	_refresh_settings_panel()
	setting_changed.emit("fov", settings.fov)


func _pick_quality(i: int) -> void:
	if settings == null:
		return
	settings.quality = clampi(i, 0, SettingsScript.QUALITY_LABELS.size() - 1)
	settings.save_settings()
	_refresh_settings_panel()
	setting_changed.emit("quality", settings.quality)


func _begin_rebind(action: String) -> void:
	# Arm the binding button; _input() picks up the next key or mouse button.
	_binding_action = action
	_refresh_settings_panel()


func _reset_user_settings() -> void:
	if settings == null:
		return
	_binding_action = ""
	settings.reset_defaults()
	settings.save_settings()
	settings.apply_keys()
	_refresh_settings_panel()
	setting_changed.emit("reset", null)


func _refresh_settings_panel() -> void:
	if settings == null:
		return
	if _sens_slider != null:
		_sens_slider.set_value_no_signal(settings.sens)
		_sens_val.text = "%.2fx" % settings.sens
	if _fov_slider != null:
		_fov_slider.set_value_no_signal(settings.fov)
		_fov_val.text = "%d°" % int(round(settings.fov))
	for i in _quality_btns.size():
		_set_selected(_quality_btns[i], i == settings.quality)
	for action in _key_btns:
		var b: Button = _key_btns[action]
		if action == _binding_action:
			b.text = "PRESS A KEY..."
			_set_selected(b, true)
		else:
			b.text = settings.binding_label(action)
			_set_selected(b, false)


func _build_controls(p: Control) -> void:
	var card := Panel.new()
	card.position = Vector2(410, 56)
	card.size = Vector2(460, 640)
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_theme_stylebox_override("panel", _flat_style(Color(0.028, 0.042, 0.052, 0.96), Color(0.72, 0.65, 0.46, 0.55)))
	p.add_child(card)
	_label(card, Vector2(46, 30), "CONTROLS", 40, Color(0.97, 0.94, 0.84))
	var rule := ColorRect.new()
	rule.color = Color(0.92, 0.72, 0.38, 0.85)
	rule.position = Vector2(48, 96)
	rule.size = Vector2(180, 2)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(rule)
	var lines := [
		["W A S D", "Walk around the firing deck"],
		["Mouse / Arrows", "Look (arrows work without pointer lock)"],
		["Right mouse", "Raise the scope (hold)"],
		["Left mouse / Space", "Fire (bolt cycles itself)"],
		["Q / E", "Step the scope 8x / 12x / 16x"],
		["Mouse wheel", "Zero elevation 100–2400 m in 100 m steps"],
		["F", "Draw / holster the sidearm"],
		["R", "Full reload (2 s)"],
		["1 – 5", "Pick rifle"],
		["C / X", "Cycle ammo / suppressor"],
		["T", "Reset targets, magazine and tally"],
		["B", "Bullet-follow chase camera on / off"],
		["Shift", "Steady hold — cuts breathing sway to a quarter"],
		["Esc", "Pause / release the mouse"],
	]
	var y := 108.0
	for row in lines:
		var k := _label(card, Vector2(48, y), row[0], 15, Color(0.96, 0.86, 0.58))
		k.size = Vector2(160, 24)
		var v := _label(card, Vector2(212, y), row[1], 15, Color(0.82, 0.86, 0.85))
		v.size = Vector2(220, 44)
		v.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		y += 33.0
	var back := _button("BACK", true)
	back.pressed.connect(func(): _show_screen(_return_to))
	back.position = Vector2(48, 584)
	back.size = Vector2(364, 44)
	card.add_child(back)


# ---------------------------------------------------------------------------
# Behaviour
# ---------------------------------------------------------------------------

func open_result(rating: String, score: int, max_score: int, body: String, header: String = "", retry_label: String = "RETRY COURSE", mode: String = "course") -> void:
	visible = true
	_result_title.text = rating
	# A 16-character "MISSION COMPLETE" at 52 pt ran past the card's inner
	# width; long titles drop to 40 pt.
	_result_title.add_theme_font_size_override("font_size", 40 if rating.length() > 12 else 52)
	_result_score.text = "SCORE  %d  /  %d" % [score, max_score]
	_result_body.text = body
	if header != "":
		_result_head.text = header
	_retry_btn.text = retry_label
	_retry_mode = mode
	_show_screen("result")


func _build_result(p: Control) -> void:
	var shade := ColorRect.new()
	shade.color = Color(0.01, 0.015, 0.02, 0.72)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(shade)
	var card := Panel.new()
	card.position = Vector2(390, 40)
	card.size = Vector2(500, 640)
	card.add_theme_stylebox_override("panel", _flat_style(Color(0.045, 0.058, 0.062, 0.98), Color(0.80, 0.62, 0.32, 0.9)))
	p.add_child(card)
	_result_head = _label(card, Vector2(36, 24), "QUALIFICATION  //  5 ROUNDS  //  200-600 m", 14, Color(0.88, 0.80, 0.60))
	var rule := ColorRect.new()
	rule.color = Color(0.92, 0.72, 0.38, 0.60)
	rule.position = Vector2(36, 54)
	rule.size = Vector2(428, 2)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(rule)
	_result_title = _label(card, Vector2(36, 64), "", 52, Color(0.97, 0.94, 0.84))
	_result_score = _label(card, Vector2(36, 136), "", 22, Color(0.96, 0.86, 0.58))
	_result_body = _label(card, Vector2(36, 188), "", 17, Color(0.82, 0.86, 0.85))
	_result_body.size = Vector2(430, 230)
	var box := VBoxContainer.new()
	box.position = Vector2(36, 448)
	box.size = Vector2(428, 0)
	box.add_theme_constant_override("separation", 10)
	card.add_child(box)
	_retry_btn = _button("RETRY COURSE", true)
	_retry_btn.pressed.connect(func(): retry_pressed.emit())
	box.add_child(_retry_btn)
	var free := _button("FREE PRACTICE", false)
	free.pressed.connect(func(): start_pressed.emit())
	box.add_child(free)
	var to_main := _button("MAIN MENU", false)
	to_main.pressed.connect(func(): main_menu_pressed.emit())
	box.add_child(to_main)


func _open_sub(which: String, from: String) -> void:
	_return_to = from
	_show_screen(which)


func _show_screen(which: String) -> void:
	# Leaving SETTINGS (or switching screens) abandons any armed keybind capture
	# so a later click cannot silently rebind an action.
	if which != "settings" and _binding_action != "":
		_binding_action = ""
		_refresh_settings_panel()
	_screen = which
	_main_root.visible = which == "main"
	_pause_root.visible = which == "pause"
	_settings_root.visible = which == "settings"
	_controls_root.visible = which == "controls"
	_result_root.visible = which == "result"
	_loadout_root.visible = which == "loadout"
	if _preview_vp != null:
		_preview_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if which == "loadout" else SubViewport.UPDATE_DISABLED
	if _preview_vp2 != null:
		_preview_vp2.render_target_update_mode = SubViewport.UPDATE_ALWAYS if which == "loadout" else SubViewport.UPDATE_DISABLED
	if which == "settings":
		_refresh_setting_labels()
	elif which == "main":
		_refresh_loadout_labels()


func _cycle_gun() -> void:
	values["gun"] = (int(values["gun"]) + 1) % LoadoutScript.GUNS.size()
	_save()
	_refresh_loadout_labels()
	setting_changed.emit("gun", values["gun"])


func _cycle_ammo() -> void:
	values["ammo"] = (int(values["ammo"]) + 1) % LoadoutScript.AMMOS.size()
	_save()
	_refresh_loadout_labels()
	setting_changed.emit("ammo", values["ammo"])


func _toggle_supp() -> void:
	values["supp"] = not bool(values["supp"])
	_save()
	_refresh_loadout_labels()
	setting_changed.emit("supp", values["supp"])


func _refresh_loadout_labels() -> void:
	var g: Dictionary = LoadoutScript.gun(int(values["gun"]))
	var a: Dictionary = LoadoutScript.ammo(int(values["ammo"]))
	var sd: Dictionary = LoadoutScript.sidearm(int(values.get("sidearm", 0)))
	var spd := LoadoutScript.speed(g, a)
	var supp := bool(values["supp"])
	if _main_lo_name != null:
		_main_lo_name.text = str(g["name"])
		# Compact: the sidearm name pushed this line to wrap over the button.
		_loadout_info.text = "%s  ·  %s  ·  %s  ·  %s  ·  %d m/s  ·  %d rounds\n%s" % [
			str(a["name"]).capitalize(), str(LoadoutScript.scope(int(values["scope"]))["name"]),
			str(sd["name"]), "suppressor" if supp else "no suppressor", int(round(spd)), int(g["mag"]), str(g["note"]),
		]
	if _lo_name == null:
		return
	var gi := posmod(int(values["gun"]), LoadoutScript.GUNS.size())
	for i in _lo_gun_btns.size():
		_set_selected(_lo_gun_btns[i], i == gi)
	var ai := posmod(int(values["ammo"]), LoadoutScript.AMMOS.size())
	for i in _lo_ammo_btns.size():
		_set_selected(_lo_ammo_btns[i], i == ai)
	_set_selected(_lo_supp_btn, supp)
	_lo_supp_btn.text = "SUPPRESSOR · %s" % ("FITTED" if supp else "NONE")
	var zi := posmod(int(values["scope"]), LoadoutScript.SCOPES.size())
	for i in _lo_scope_btns.size():
		_set_selected(_lo_scope_btns[i], i == zi)
	_lo_scope_desc.text = str(LoadoutScript.scope(zi).get("note", ""))
	var si := posmod(int(values.get("sidearm", 0)), LoadoutScript.SIDEARMS.size())
	for i in _lo_side_btns.size():
		_set_selected(_lo_side_btns[i], i == si)
	if _lo_side_desc != null:
		_lo_side_desc.text = str(LoadoutScript.SIDEARMS[si].get("note", ""))
	if _lo_side_name != null:
		_lo_side_name.text = str(LoadoutScript.SIDEARMS[si]["name"])
	_update_side_preview(LoadoutScript.SIDEARMS[si])
	_lo_name.text = str(g["name"])
	_lo_note.text = str(g["note"])
	_lo_ammo_desc.text = str(AMMO_DESC.get(str(a["id"]), ""))
	# Bars: 0..1 against the spread of the five rifles. Power is muzzle energy
	# (sqrt so the .50 doesn't flatten the rest), x1.3 for hollow points.
	var energy := sqrt(float(g["mass_g"]) * spd * spd / (42.0 * 850.0 * 850.0))
	if int(a["power"]) > 1:
		energy *= 1.3
	_set_bar("VELOCITY", spd / 1000.0, "%d m/s" % int(round(spd)))
	_set_bar("POWER", energy, "%d%%" % int(round(clampf(energy, 0.0, 1.0) * 100.0)))
	_set_bar("CAPACITY", float(g["mag"]) / 10.0, "%d rds" % int(g["mag"]))
	_set_bar("ACTION", (1.8 - float(g["bolt"])) / 1.45, "SEMI-AUTO" if bool(g["auto"]) else "%.2f s bolt" % float(g["bolt"]))
	_set_bar("RELOAD", (3.4 - float(g["reload"])) / 2.0, "%.1f s" % float(g["reload"]))
	_update_preview(g)


func _set_selected(b: Button, on: bool) -> void:
	if on:
		b.add_theme_stylebox_override("normal", _flat_style(Color(0.22, 0.17, 0.07, 0.92), Color(0.96, 0.78, 0.42, 0.95)))
		b.add_theme_stylebox_override("hover", _flat_style(Color(0.30, 0.23, 0.09, 0.96), Color(1.0, 0.86, 0.52, 1.0)))
	else:
		b.add_theme_stylebox_override("normal", _flat_style(Color(0.05, 0.075, 0.085, 0.82), Color(0.55, 0.52, 0.42, 0.60)))
		b.add_theme_stylebox_override("hover", _flat_style(Color(0.09, 0.12, 0.13, 0.92), Color(0.95, 0.86, 0.62, 0.9)))


func _set_bar(key: String, frac: float, txt: String) -> void:
	var b: Array = _lo_bars.get(key, [])
	if b.is_empty():
		return
	(b[0] as ColorRect).size.x = 236.0 * clampf(frac, 0.04, 1.0)
	(b[1] as Label).text = txt


# ---------------------------------------------------------------------------
# Loadout screen: rifle list, rotating 3D preview, stat bars, ammo/suppressor
# ---------------------------------------------------------------------------

func _open_loadout(from: String) -> void:
	_lo_return = from
	_show_screen("loadout")
	_refresh_loadout_labels()


func _pick_gun(i: int) -> void:
	values["gun"] = i
	_save()
	_refresh_loadout_labels()
	setting_changed.emit("gun", values["gun"])


func _pick_ammo(i: int) -> void:
	values["ammo"] = i
	_save()
	_refresh_loadout_labels()
	setting_changed.emit("ammo", values["ammo"])


func _pick_sidearm(i: int) -> void:
	values["sidearm"] = posmod(i, LoadoutScript.SIDEARMS.size())
	_save()
	_refresh_loadout_labels()
	setting_changed.emit("sidearm", values["sidearm"])


func _pick_scope(i: int) -> void:
	values["scope"] = posmod(i, LoadoutScript.SCOPES.size())
	_save()
	_refresh_loadout_labels()
	setting_changed.emit("scope", values["scope"])


func _card(p: Control, pos: Vector2, sz: Vector2) -> Panel:
	var c := Panel.new()
	c.position = pos
	c.size = sz
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.add_theme_stylebox_override("panel", UiTheme.card())
	p.add_child(c)
	return c


func _build_loadout(p: Control) -> void:
	var shade := ColorRect.new()
	shade.color = Color(0.012, 0.018, 0.024, 0.94)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(shade)
	_label(p, Vector2(60, 30), "LOADOUT", 44, Color(0.97, 0.94, 0.84))
	var rule := ColorRect.new()
	rule.color = Color(0.92, 0.72, 0.38, 0.85)
	rule.position = Vector2(62, 96)
	rule.size = Vector2(220, 2)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(rule)
	_label(p, Vector2(300, 52), "Pick a rifle, ammunition, scope, suppressor and sidearm  ·  1–5 / C / X / Q–E / F also work in the field", 14, Color(0.70, 0.76, 0.76))

	# Rifle list.
	_label(p, Vector2(62, 112), "RIFLE", 16, Color(0.88, 0.80, 0.60), UiTheme.tracked(UiTheme.display(), 2))
	for i in LoadoutScript.GUNS.size():
		var g: Dictionary = LoadoutScript.GUNS[i]
		var kind := "Semi-auto" if bool(g["auto"]) else "Bolt-action"
		var b := _button("%d   %s\n      %s  ·  %d rounds" % [i + 1, str(g["name"]), kind, int(g["mag"])], false, 300.0, 66.0)
		b.position = Vector2(60, 138 + i * 74)
		b.add_theme_font_size_override("font_size", 16)
		b.pressed.connect(_pick_gun.bind(i))
		p.add_child(b)
		_lo_gun_btns.append(b)
	# Sidearm picker under the rifle list: drawn in the field with F.
	_label(p, Vector2(62, 510), "SIDEARM", 16, Color(0.88, 0.80, 0.60), UiTheme.tracked(UiTheme.display(), 2))
	for i in LoadoutScript.SIDEARMS.size():
		var sdir: Dictionary = LoadoutScript.SIDEARMS[i]
		var sb2 := _button("%s  ·  %d" % [str(sdir["name"]), int(sdir["mag"])], false, 146.0, 40.0)
		sb2.position = Vector2(60 + i * 152, 534)
		sb2.alignment = HORIZONTAL_ALIGNMENT_CENTER
		sb2.add_theme_font_size_override("font_size", 13)
		sb2.pressed.connect(_pick_sidearm.bind(i))
		p.add_child(sb2)
		_lo_side_btns.append(sb2)
	_lo_side_desc = _label(p, Vector2(62, 582), "", 13, Color(0.70, 0.76, 0.76))
	_lo_side_desc.size = Vector2(298, 46)
	_lo_side_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var done := _button("CONFIRM", true, 300.0, 50.0)
	done.position = Vector2(60, 648)
	done.pressed.connect(func(): _show_screen(_lo_return))
	p.add_child(done)

	# Preview card: rifle on the left, sidearm on the right, each on its own
	# turntable in its own SubViewport.
	var pv := _card(p, Vector2(390, 112), Vector2(830, 300))
	var p1: Array = _new_preview_turntable(pv, Vector2(2, 2), Vector2(566, 296))
	_preview_vp = p1[0]
	_preview_pivot = p1[1]
	var p2: Array = _new_preview_turntable(pv, Vector2(570, 2), Vector2(258, 296))
	_preview_vp2 = p2[0]
	_preview_pivot2 = p2[1]
	_lo_name = _label(pv, Vector2(24, 14), "", 30, Color(0.97, 0.94, 0.84))
	_lo_note = _label(pv, Vector2(24, 260), "", 15, Color(0.80, 0.85, 0.84))
	# Kept to the rifle pane's width so it never runs under the sidearm view.
	_lo_note.size = Vector2(520, 24)
	_lo_note.clip_text = true
	_lo_side_name = _label(pv, Vector2(590, 14), "", 18, Color(0.88, 0.80, 0.60))

	# Stats card.
	var st := _card(p, Vector2(390, 428), Vector2(400, 270))
	_label(st, Vector2(24, 14), "STATS", 15, Color(0.88, 0.80, 0.60))
	var y := 50.0
	for key2 in ["VELOCITY", "POWER", "CAPACITY", "ACTION", "RELOAD"]:
		_label(st, Vector2(24, y), key2, 14, Color(0.82, 0.86, 0.85))
		var bg := ColorRect.new()
		bg.color = Color(0.10, 0.13, 0.14, 0.95)
		bg.position = Vector2(130, y + 6)
		bg.size = Vector2(236, 10)
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		st.add_child(bg)
		var fill := ColorRect.new()
		fill.color = Color(0.92, 0.72, 0.38, 0.95)
		fill.position = Vector2(130, y + 6)
		fill.size = Vector2(100, 10)
		fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		st.add_child(fill)
		var val := _label(st, Vector2(130, y + 18), "", 12, Color(0.70, 0.76, 0.76))
		_lo_bars[key2] = [fill, val]
		y += 42.0

	# Ammo + suppressor card.
	var am := _card(p, Vector2(806, 428), Vector2(414, 270))
	_label(am, Vector2(24, 14), "AMMUNITION", 15, Color(0.88, 0.80, 0.60))
	for i in LoadoutScript.AMMOS.size():
		var b := _button(str(LoadoutScript.AMMOS[i]["name"]), false, 118.0, 42.0)
		b.position = Vector2(24 + i * 124, 42)
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.add_theme_font_size_override("font_size", 13)
		b.pressed.connect(_pick_ammo.bind(i))
		am.add_child(b)
		_lo_ammo_btns.append(b)
	_lo_ammo_desc = _label(am, Vector2(24, 94), "", 14, Color(0.80, 0.85, 0.84))
	_lo_ammo_desc.size = Vector2(366, 44)
	_lo_ammo_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# Scope (left) and muzzle (right) share the row under the ammo picker.
	_label(am, Vector2(24, 146), "SCOPE", 15, Color(0.88, 0.80, 0.60))
	_label(am, Vector2(214, 146), "MUZZLE", 15, Color(0.88, 0.80, 0.60))
	for i in LoadoutScript.SCOPES.size():
		var sb := _button(str(LoadoutScript.SCOPES[i]["name"]), false, 56.0, 38.0)
		sb.position = Vector2(24 + i * 60, 172)
		sb.alignment = HORIZONTAL_ALIGNMENT_CENTER
		sb.add_theme_font_size_override("font_size", 14)
		sb.pressed.connect(_pick_scope.bind(i))
		am.add_child(sb)
		_lo_scope_btns.append(sb)
	_lo_scope_desc = _label(am, Vector2(24, 216), "", 12, Color(0.70, 0.76, 0.76))
	_lo_scope_desc.size = Vector2(176, 44)
	_lo_scope_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lo_supp_btn = _button("", false, 176.0, 38.0)
	_lo_supp_btn.position = Vector2(214, 172)
	_lo_supp_btn.add_theme_font_size_override("font_size", 13)
	_lo_supp_btn.pressed.connect(_toggle_supp)
	am.add_child(_lo_supp_btn)
	var supp_note := _label(am, Vector2(214, 216), "A can muffles the report so targets react less.", 12, Color(0.70, 0.76, 0.76))
	supp_note.size = Vector2(176, 44)
	supp_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART


func _new_preview_turntable(parent: Control, pos: Vector2, sz: Vector2) -> Array:
	# Shared rig for both preview panes: own world, transparent background, a
	# warm key and cool rim light, a 30 degree camera 1 m back and a pivot the
	# model is fitted into. Returns [SubViewport, pivot].
	var svc := SubViewportContainer.new()
	svc.position = pos
	svc.size = sz
	svc.stretch = true
	svc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(svc)
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	svc.add_child(vp)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.64, 0.68)
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	we.environment = env
	vp.add_child(we)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-38.0, 30.0, 0.0)
	key.light_color = Color(1.0, 0.94, 0.84)
	key.light_energy = 1.7
	vp.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-15.0, 200.0, 0.0)
	rim.light_color = Color(0.70, 0.80, 1.0)
	rim.light_energy = 0.9
	vp.add_child(rim)
	var cam := Camera3D.new()
	cam.fov = 30.0
	cam.position = Vector3(0.0, 0.06, 1.0)
	cam.rotation_degrees = Vector3(-3.0, 0.0, 0.0)
	vp.add_child(cam)
	var pivot := Node3D.new()
	vp.add_child(pivot)
	return [vp, pivot]


func _update_side_preview(sd: Dictionary) -> void:
	# Sidearm GLB, fitted by GunSkin to 0.40 m: a 1 m fit would push the muzzle
	# out of the narrower pane.
	if _preview_pivot2 == null or _preview_key2 == str(sd["id"]):
		return
	_preview_key2 = str(sd["id"])
	for c in _preview_pivot2.get_children():
		c.queue_free()
	_preview_pivot2.rotation = Vector3.ZERO
	if str(sd.get("model", "")) == "":
		return
	var content := Node3D.new()
	_preview_pivot2.add_child(content)
	var gs = load("res://scripts/gun_skin.gd").new()
	content.add_child(gs)
	gs.build(str(sd["model"]), 0.40, Vector3.ZERO)


func _update_preview(g: Dictionary) -> void:
	# Rebuild the preview rifle only when the gun changes. GLB rifles reuse
	# GunSkin's fit; the procedural Kestrel is copied from the live viewmodel's
	# proc_only parts. Either way the result is recentred and scaled to 1 m.
	if _preview_pivot == null or _preview_key == str(g["id"]):
		return
	_preview_key = str(g["id"])
	for c in _preview_pivot.get_children():
		c.queue_free()
	var content := Node3D.new()
	_preview_pivot.add_child(content)
	_preview_pivot.rotation = Vector3.ZERO
	if str(g["model"]) != "":
		var gs = load("res://scripts/gun_skin.gd").new()
		content.add_child(gs)
		gs.build(str(g["model"]), 1.0, Vector3.ZERO)
	else:
		var host = get_parent()
		var vm = host.get("viewmodel") if host != null else null
		if vm != null:
			for c in vm.get_children():
				if c.has_meta("proc_only") and not c.has_meta("arm"):
					var d: Node = c.duplicate()
					if d is Node3D:
						(d as Node3D).visible = true
					content.add_child(d)
	var box := AABB()
	var first := true
	for n in content.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var bb: AABB = mi.global_transform * mi.get_aabb()
		box = bb if first else box.merge(bb)
		first = false
	if first:
		return
	var ln := maxf(box.size.z, maxf(box.size.x, 0.01))
	var k := 1.0 / ln
	content.scale = Vector3.ONE * k
	content.position = -box.get_center() * k


func _process(delta: float) -> void:
	if _preview_pivot == null or not visible or not _loadout_root.visible:
		return
	# Slow turntable around a side-on view (muzzle to the right).
	_preview_t += delta
	_preview_pivot.rotation = Vector3(0.10 * sin(_preview_t * 0.45), -PI * 0.5 + 0.55 * sin(_preview_t * 0.35), 0.0)
	if _preview_pivot2 != null:
		# Half a cycle out of phase with the rifle so the two never look bolted
		# to the same turntable.
		_preview_pivot2.rotation = Vector3(0.10 * sin((_preview_t + 1.6) * 0.45), -PI * 0.5 + 0.55 * sin((_preview_t + 1.6) * 0.35), 0.0)


func _cycle_wind() -> void:
	values["wind"] = (int(values["wind"]) + 1) % WIND_LABELS.size()
	_save()
	_refresh_setting_labels()
	setting_changed.emit("wind", values["wind"])


func _toggle_cam() -> void:
	values["bullet_cam"] = not bool(values["bullet_cam"])
	_save()
	_refresh_setting_labels()
	setting_changed.emit("bullet_cam", values["bullet_cam"])


func _toggle_hit_cam() -> void:
	values["hit_cam"] = not bool(values["hit_cam"])
	_save()
	_refresh_setting_labels()
	setting_changed.emit("hit_cam", values["hit_cam"])


func _toggle_fullscreen() -> void:
	if not fullscreen_allowed():
		return
	values["fullscreen"] = not bool(values["fullscreen"])
	_save()
	apply_fullscreen()
	_refresh_setting_labels()
	setting_changed.emit("fullscreen", values["fullscreen"])


func _cycle_volume() -> void:
	values["volume"] = (int(values["volume"]) + 1) % VOL_LABELS.size()
	_save()
	apply_audio()
	_refresh_setting_labels()
	setting_changed.emit("volume", values["volume"])


func _refresh_setting_labels() -> void:
	if _wind_btn != null:
		_wind_btn.text = "WIND    ·    %s" % _wind_arrow()
	if _cam_btn != null:
		_cam_btn.text = "BULLET FOLLOW    ·    %s" % ("ON" if bool(values["bullet_cam"]) else "OFF")
	if _hit_btn != null:
		_hit_btn.text = "SLOW-MO ONLY ON HITS    ·    %s" % ("ON" if bool(values["hit_cam"]) else "OFF")
	if _fs_btn != null:
		if fullscreen_allowed():
			_fs_btn.text = "FULLSCREEN    ·    %s" % ("ON" if bool(values["fullscreen"]) else "OFF")
		else:
			_fs_btn.text = "FULLSCREEN    ·    BROWSER DEFAULT"
	if _vol_btn != null:
		_vol_btn.text = "MASTER VOLUME    ·    %s" % VOL_LABELS[clampi(int(values["volume"]), 0, VOL_LABELS.size() - 1)]
	# Sensitivity moved to the slider on the right-hand card (scripts/settings.gd).
	_refresh_settings_panel()


func _wind_arrow() -> String:
	return WIND_LABELS[clampi(int(values["wind"]), 0, WIND_LABELS.size() - 1)]


# ---------------------------------------------------------------------------
# Widgets — same flat brass-border look as the HUD buttons
# ---------------------------------------------------------------------------

func _flat_style(bg: Color, border: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 16.0
	sb.content_margin_right = 16.0
	return sb


func _button(text: String, primary: bool, w: float = 380.0, h: float = 46.0) -> Button:
	# Width is a parameter: shrinking custom_minimum_size after the fact left
	# the earlier 380 px size in place (v119 loadout capture showed 300 px
	# rifle buttons drawn 380 wide under the preview card).
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(w, h)
	b.size = Vector2(w, h)
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	# Condensed technical face for every button; a primary button is the
	# brass one, secondaries sit as slate plates with a hairline that lifts
	# to brass on hover.
	b.add_theme_font_override("font", UiTheme.ui())
	b.add_theme_font_size_override("font_size", 18)
	b.add_theme_color_override("font_color", UiTheme.INK)
	b.add_theme_color_override("font_hover_color", Color(1.0, 0.98, 0.90))
	b.add_theme_color_override("font_pressed_color", Color(1.0, 0.88, 0.55))
	b.add_theme_color_override("font_disabled_color", UiTheme.INK_FAINT)
	if primary:
		b.add_theme_stylebox_override("normal", UiTheme.flat(Color(0.22, 0.17, 0.07, 0.92), Color(0.96, 0.78, 0.42, 0.95)))
		b.add_theme_stylebox_override("hover", UiTheme.flat(Color(0.30, 0.23, 0.09, 0.96), Color(1.0, 0.86, 0.52, 1.0)))
		b.add_theme_stylebox_override("pressed", UiTheme.flat(Color(0.38, 0.28, 0.10, 0.98), Color(1.0, 0.90, 0.60, 1.0)))
	else:
		b.add_theme_stylebox_override("normal", UiTheme.flat(Color(0.05, 0.075, 0.085, 0.82), Color(0.55, 0.52, 0.42, 0.60)))
		b.add_theme_stylebox_override("hover", UiTheme.flat(Color(0.09, 0.12, 0.13, 0.92), Color(0.95, 0.86, 0.62, 0.9)))
		b.add_theme_stylebox_override("pressed", UiTheme.flat(Color(0.20, 0.16, 0.08, 0.95), Color(1.0, 0.82, 0.42, 0.95)))
	b.add_theme_stylebox_override("focus", UiTheme.flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0)))
	return b


func _label(parent: Node, pos: Vector2, text: String, font_size: int, color: Color, f: Font = null) -> Label:
	var l := Label.new()
	l.position = pos
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Titles and section headers (>= 30 px or an explicit face) use the
	# condensed display type; prose stays on Barlow.
	UiTheme.style_label(l, f if f != null else (UiTheme.display() if font_size >= 30 else UiTheme.body()), font_size, color)
	parent.add_child(l)
	return l


# Section header used on every card: condensed caps + a short brass rule so
# the cards read as one system from the boot screen to the loadout.
func _header(parent: Node, pos: Vector2, text: String, rule_w: float = 0.0) -> Label:
	var l := _label(parent, pos, text, 19, Color(0.95, 0.88, 0.68), UiTheme.tracked(UiTheme.display(), 2))
	if rule_w > 0.0:
		var rule := ColorRect.new()
		rule.color = Color(0.93, 0.73, 0.38, 0.45)
		rule.position = Vector2(pos.x, pos.y + 25.0)
		rule.size = Vector2(rule_w, 1.0)
		rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
		parent.add_child(rule)
	return l
