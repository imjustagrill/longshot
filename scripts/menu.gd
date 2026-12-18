extends CanvasLayer

## Front-end menu: boot screen, pause screen, settings and controls panels.
## Built procedurally like the HUD (no theme resource) so it matches the
## brass-on-dark range readout. The settings live here and are persisted to
## user:// so the range keeps the chosen wind after a reload.

const SETTINGS_PATH := "user://longshot.cfg"
const LoadoutScript := preload("res://scripts/loadout.gd")
const WIND_LABELS := ["CALM", "LIGHT", "STANDARD", "GUSTY"]
const WIND_SCALES := [0.0, 0.55, 1.0, 1.65]
# Master-bus volume steps (index 0 = bus 0) with the 0 % step mapped to a
# -80 dB floor instead of linear_to_db(0) = -inf.
const VOL_LABELS := ["100 %", "60 %", "30 %", "0 %"]
const VOL_PERCENT := [100, 60, 30, 0]
const VOLUME_MUTE_DB := -80.0
# Mouse look multipliers; main.gd multiplies BASE_SENS by the chosen scale.
const SENS_LABELS := ["0.5x", "0.75x", "1x", "1.5x"]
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

var values := {"wind": 2, "bullet_cam": true, "hit_cam": true, "fullscreen": false, "volume": 0, "sens": SENS_DEFAULT, "gun": 0, "ammo": 0, "supp": false}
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
var _sens_btn: Button
var _pause_title: Label
var _gun_btn: Button
var _ammo_btn: Button
var _supp_btn: Button
var _loadout_info: Label


func _ready() -> void:
	layer = 20
	# Must keep running while get_tree().paused is true: pausing the range is
	# exactly when the pause panel has to accept clicks.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load()
	# Re-apply persisted system settings before the menu is ever shown.
	apply_audio()
	apply_fullscreen()
	_build()
	visible = false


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
	cfg.save(SETTINGS_PATH)


## Called by main.gd when 1-5 / C / X change the loadout in-game so the menu
## reflects it on the next pause and it survives a reload.
func set_loadout(g: int, a: int, sup: bool) -> void:
	values["gun"] = g
	values["ammo"] = a
	values["supp"] = sup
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
	_result_root = _screen_root()
	_build_result(_result_root)

	# Footer belongs to the boot screen only; over the pause card it read as
	# background bleed-through.
	_label(_main_root, Vector2(600, 646), "LONGSHOT RANGE  ·  GODOT 4.8 WEB BUILD", 13, Color(0.62, 0.68, 0.68, 0.75))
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
	_label(p, Vector2(62, 88), "LONGSHOT", 64, Color(0.97, 0.94, 0.84))
	var rule := ColorRect.new()
	rule.color = Color(0.92, 0.72, 0.38, 0.85)
	rule.position = Vector2(66, 178)
	rule.size = Vector2(300, 2)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(rule)
	_label(p, Vector2(66, 190), "BOLT-ACTION SNIPER SIMULATION  //  100–800 m", 15, Color(0.88, 0.80, 0.60))
	# Body and button box moved up to make room for the fifth boot button
	# (SNIPER MISSION): 356 + 5*46 + 4*8 = 618, clear of the footer at y=640.
	var body := _label(p, Vector2(66, 232), "An 800 m rifle range with a real projectile in flight.\nRead the wind, dial elevation for range, then send one\nround and follow it all the way to the plate.", 16, Color(0.80, 0.85, 0.84))
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.size = Vector2(430, 110)

	var box := VBoxContainer.new()
	box.position = Vector2(64, 356)
	box.size = Vector2(380, 0)
	box.add_theme_constant_override("separation", 8)
	p.add_child(box)
	var start := _button("ENTER THE RANGE", true)
	start.pressed.connect(func(): start_pressed.emit())
	box.add_child(start)
	var course := _button("QUALIFICATION COURSE", false)
	course.pressed.connect(func(): course_pressed.emit())
	box.add_child(course)
	var mission := _button("SNIPER MISSION", false)
	mission.pressed.connect(func(): mission_pressed.emit())
	box.add_child(mission)
	var settings := _button("SETTINGS", false)
	settings.pressed.connect(func(): _open_sub("settings", "main"))
	box.add_child(settings)
	var controls := _button("CONTROLS", false)
	controls.pressed.connect(func(): _open_sub("controls", "main"))
	box.add_child(controls)

	# Quiet control hint in the empty lower-left, aligned with the cards.
	_label(p, Vector2(66, 648), "SPACE fire  ·  RMB scope  ·  Wheel zero  ·  R reload  ·  Esc pause", 13, Color(0.62, 0.68, 0.68, 0.75))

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
	_label(p, Vector2(628, 76), "RANGE BRIEF", 18, Color(0.95, 0.88, 0.68))
	var n1 := _label(p, Vector2(628, 116), "ELEVATION\nWheel up raises the zero in 100 m steps. A 200 m zero drops\n8 cm at 100 m and needs 9.8 mil of holdover at 800 m.", 15, Color(0.80, 0.85, 0.84))
	n1.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	n1.size = Vector2(584, 86)
	var n2 := _label(p, Vector2(628, 214), "WIND\nFlags and the readout show the same wind the round feels.\nIt veers slowly from side to side and strengthens with distance.", 15, Color(0.80, 0.85, 0.84))
	n2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	n2.size = Vector2(584, 86)
	var n3 := _label(p, Vector2(628, 312), "BULLET FOLLOW\n[B] cuts to a chase camera in 0.3× time. The vapor cone and\nMach readout show the round crossing the sound barrier.", 15, Color(0.80, 0.85, 0.84))
	n3.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	n3.size = Vector2(584, 80)

	# Loadout strip under the brief: pick rifle, ammunition and the
	# suppressor before entering. 1-5 / C / X do the same in the field.
	var lo := Panel.new()
	lo.position = Vector2(600, 416)
	lo.size = Vector2(640, 212)
	lo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lo.add_theme_stylebox_override("panel", _flat_style(Color(0.025, 0.04, 0.05, 0.78), Color(0.72, 0.65, 0.46, 0.45)))
	p.add_child(lo)
	_label(p, Vector2(628, 430), "LOADOUT", 18, Color(0.95, 0.88, 0.68))
	_label(p, Vector2(940, 434), "Keys 1–5 · C · X in the field", 13, Color(0.62, 0.68, 0.68, 0.85))
	_gun_btn = _button("", false)
	_gun_btn.position = Vector2(628, 486)
	_gun_btn.size = Vector2(584, 44)
	_gun_btn.custom_minimum_size = Vector2(584, 44)
	_gun_btn.pressed.connect(_cycle_gun)
	p.add_child(_gun_btn)
	_ammo_btn = _button("", false)
	_ammo_btn.position = Vector2(628, 540)
	_ammo_btn.size = Vector2(288, 44)
	_ammo_btn.custom_minimum_size = Vector2(288, 44)
	# 15 pt + clip_text so the two half-width buttons always stay inside the
	# card's 640 px width whatever the label length.
	_ammo_btn.add_theme_font_size_override("font_size", 15)
	_ammo_btn.pressed.connect(_cycle_ammo)
	p.add_child(_ammo_btn)
	_supp_btn = _button("", false)
	_supp_btn.position = Vector2(924, 540)
	_supp_btn.size = Vector2(288, 44)
	_supp_btn.custom_minimum_size = Vector2(288, 44)
	_supp_btn.add_theme_font_size_override("font_size", 15)
	_ammo_btn.clip_text = true
	_supp_btn.clip_text = true
	_supp_btn.pressed.connect(_toggle_supp)
	p.add_child(_supp_btn)
	_loadout_info = _label(p, Vector2(628, 592), "", 14, Color(0.78, 0.84, 0.82))
	_loadout_info.size = Vector2(584, 22)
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
	# Card grew to 612 tall (top moved up to 84) for six setting rows plus the
	# hint and BACK button; at 552 the sixth row overlapped the hint text.
	var card := Panel.new()
	card.position = Vector2(410, 84)
	card.size = Vector2(460, 612)
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_theme_stylebox_override("panel", _flat_style(Color(0.028, 0.042, 0.052, 0.96), Color(0.72, 0.65, 0.46, 0.55)))
	p.add_child(card)
	_label(card, Vector2(46, 34), "SETTINGS", 40, Color(0.97, 0.94, 0.84))
	var rule := ColorRect.new()
	rule.color = Color(0.92, 0.72, 0.38, 0.85)
	rule.position = Vector2(48, 100)
	rule.size = Vector2(180, 2)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(rule)
	var box := VBoxContainer.new()
	box.position = Vector2(48, 132)
	box.size = Vector2(364, 0)
	box.add_theme_constant_override("separation", 8)
	card.add_child(box)
	# Six 46 px rows with 8 px gaps: 132 + 6*46 + 5*8 = 448.
	_wind_btn = _button("", false)
	_wind_btn.pressed.connect(_cycle_wind)
	box.add_child(_wind_btn)
	_cam_btn = _button("", false)
	_cam_btn.pressed.connect(_toggle_cam)
	box.add_child(_cam_btn)
	_hit_btn = _button("", false)
	_hit_btn.pressed.connect(_toggle_hit_cam)
	box.add_child(_hit_btn)
	_fs_btn = _button("", false)
	_fs_btn.pressed.connect(_toggle_fullscreen)
	box.add_child(_fs_btn)
	_vol_btn = _button("", false)
	_vol_btn.pressed.connect(_cycle_volume)
	box.add_child(_vol_btn)
	_sens_btn = _button("", false)
	_sens_btn.pressed.connect(_cycle_sens)
	box.add_child(_sens_btn)
	var hint := _label(card, Vector2(48, 458), "Wind scales the same model the flags, the HUD and the\nround use. Every option saves to longshot.cfg and\napplies at once; fullscreen is desktop-only (the\nbrowser owns its window).", 13, Color(0.70, 0.76, 0.76))
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.size = Vector2(364, 76)
	var back := _button("BACK", true)
	back.pressed.connect(func(): _show_screen(_return_to))
	back.position = Vector2(48, 544)
	back.size = Vector2(364, 44)
	card.add_child(back)
	_refresh_setting_labels()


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
		["Q / E", "Scope zoom  wide 6.2° / tight 4.2°"],
		["Mouse wheel", "Zero elevation 100–800 m in 100 m steps"],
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
	_screen = which
	_main_root.visible = which == "main"
	_pause_root.visible = which == "pause"
	_settings_root.visible = which == "settings"
	_controls_root.visible = which == "controls"
	_result_root.visible = which == "result"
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
	if _gun_btn == null:
		return
	var g: Dictionary = LoadoutScript.gun(int(values["gun"]))
	var a: Dictionary = LoadoutScript.ammo(int(values["ammo"]))
	_gun_btn.text = "RIFLE   %s   ·   %d m/s   ·   %d rounds" % [
		str(g["name"]), int(round(LoadoutScript.speed(g, a))), int(g["mag"]),
	]
	_ammo_btn.text = "AMMO   %s" % str(a["name"])
	_supp_btn.text = "SUPPRESSOR  %s" % ("ON" if bool(values["supp"]) else "OFF")
	if _loadout_info != null:
		_loadout_info.text = "%s  |  %s" % [
			str(g["note"]), "subsonic 320 m/s, no sonic crack" if bool(a["dry"]) else str(a["name"]).to_lower(),
		]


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


func _cycle_sens() -> void:
	values["sens"] = (int(values["sens"]) + 1) % SENS_SCALES.size()
	_save()
	_refresh_setting_labels()
	setting_changed.emit("sens", values["sens"])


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
	if _sens_btn != null:
		_sens_btn.text = "MOUSE SENSITIVITY    ·    %s" % SENS_LABELS[clampi(int(values["sens"]), 0, SENS_SCALES.size() - 1)]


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


func _button(text: String, primary: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(380, 46)
	b.size = Vector2(380, 46)
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.add_theme_font_size_override("font_size", 17)
	b.add_theme_color_override("font_color", Color(0.97, 0.93, 0.82))
	b.add_theme_color_override("font_hover_color", Color(1.0, 0.98, 0.90))
	b.add_theme_color_override("font_pressed_color", Color(1.0, 0.88, 0.55))
	if primary:
		b.add_theme_stylebox_override("normal", _flat_style(Color(0.22, 0.17, 0.07, 0.92), Color(0.96, 0.78, 0.42, 0.95)))
		b.add_theme_stylebox_override("hover", _flat_style(Color(0.30, 0.23, 0.09, 0.96), Color(1.0, 0.86, 0.52, 1.0)))
		b.add_theme_stylebox_override("pressed", _flat_style(Color(0.38, 0.28, 0.10, 0.98), Color(1.0, 0.90, 0.60, 1.0)))
	else:
		b.add_theme_stylebox_override("normal", _flat_style(Color(0.05, 0.075, 0.085, 0.82), Color(0.55, 0.52, 0.42, 0.60)))
		b.add_theme_stylebox_override("hover", _flat_style(Color(0.09, 0.12, 0.13, 0.92), Color(0.95, 0.86, 0.62, 0.9)))
		b.add_theme_stylebox_override("pressed", _flat_style(Color(0.20, 0.16, 0.08, 0.95), Color(1.0, 0.82, 0.42, 0.95)))
	b.add_theme_stylebox_override("focus", _flat_style(Color(0, 0, 0, 0), Color(0, 0, 0, 0)))
	return b


func _label(parent: Node, pos: Vector2, text: String, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.position = pos
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("outline_size", 5)
	parent.add_child(l)
	return l
