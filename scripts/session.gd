extends RefCounted
# Longshot Range session helper (issue #13 split from main.gd).
# Menu wiring, settings/loadout application and pause/start menu flow.
# Same host pattern as scripts/fx.gd / scripts/props.gd: this module
# borrows main.gd's state via `host` and never changes behavior.

var host

const HudScript := preload("res://scripts/hud.gd")
const Wind := preload("res://scripts/wind.gd")
const MenuScript := preload("res://scripts/menu.gd")
const Loadout := preload("res://scripts/loadout.gd")
const GunSkin := preload("res://scripts/gun_skin.gd")

func _init(main_ref) -> void:
	host = main_ref

func _setup_hud() -> void:
	host.hud = HudScript.new()
	host.add_child(host.hud)
	host.hud.bullet_button.pressed.connect(host.toggle_bullet_cam)
	host.hud.reset_button.pressed.connect(func(): host.reset_range(true))


func _setup_menu() -> void:
	host.menu = MenuScript.new()
	host.add_child(host.menu)
	host.menu.start_pressed.connect(host._on_menu_start)
	host.menu.course_pressed.connect(host._on_menu_course)
	host.menu.mission_pressed.connect(host._on_menu_mission)
	host.menu.retry_pressed.connect(host._on_menu_retry)
	host.menu.resume_pressed.connect(host._on_menu_resume)
	host.menu.restart_pressed.connect(host._on_menu_restart)
	host.menu.main_menu_pressed.connect(host._on_menu_to_main)
	host.menu.setting_changed.connect(host._on_menu_setting_changed)
	host.hud.menu_button.pressed.connect(host.open_pause)
	# The menu owns the live settings object; take it over so both sides read
	# and write the same instance.
	host.settings = host.menu.settings
	_apply_menu_settings()
	_open_main_menu()


func _apply_menu_settings() -> void:
	# WIND sets Wind.scale, which the flags, the HUD and the projectile all read
	# from wind.gd; the frozen physics constants are untouched (scale 1 = the
	# validated default). Bullet follow here only sets the starting state.
	if host.menu == null:
		return
	Wind.scale = host.menu.wind_scale()
	host.bullet_cam = bool(host.menu.values["bullet_cam"])
	host.hit_cam = bool(host.menu.values.get("hit_cam", true))
	# Sensitivity, FOV, quality and keybinds now come from scripts/settings.gd.
	_apply_settings()


func _apply_settings() -> void:
	# scripts/settings.gd (issue #9) owns the persisted look/quality/keybind
	# values. Apply them to the live camera, environment, sun, viewport and
	# InputMap so a Settings-screen change takes effect at once and the boot
	# values are live before the first mission.
	if host.settings == null:
		return
	host.sens_scale = float(host.settings.sens)
	host.hip_fov = float(host.settings.fov)
	if host.cam != null:
		host.cam.fov = host.hip_fov
	if host._env != null:
		host.settings.apply_quality(host._env, host._sun, host.get_viewport())
	host.settings.apply_keys()


func _on_menu_setting_changed(key: String, _value) -> void:
	_apply_menu_settings()
	if key == "gun" or key == "ammo" or key == "supp":
		_loadout_changed()
		return
	if key == "sidearm":
		# Swap the holstered sidearm only; the rifle and its magazine stay put.
		_loadout_apply(true)
		host.last_report = "SIDEARM  |  %s  |  %s" % [str(host.side_def["name"]), str(host.side_def.get("note", ""))]
		host._update_hud()
		return
	if key == "scope":
		# Picked from the pause menu: change the optic without refilling.
		_select_scope(int(_value))
		return
	host._update_hud()


func _loadout_changed() -> void:
	host.bolt_timer = 0.0
	host.reload_timer = 0.0
	host.reload_pending = false
	_loadout_apply(true)
	if host.mission_active:
		host.ammo = mini(host.ammo, host.gun_mag)
	else:
		host.ammo = host.gun_mag
	host.last_report = "LOADOUT  |  %s  |  %s%s  |  %d m/s" % [
		str(host.gun_def["name"]), str(host.ammo_def["name"]),
		"  |  SUPPRESSOR" if host.supp_on else "", int(round(host.gun_speed)),
	]
	host._update_hud()


func _select_gun(idx: int) -> void:
	if idx == host.gun_index or idx >= Loadout.GUNS.size():
		return
	if host.mission_active:
		# The mission's spare-round pool is set from the entry rifle's magazine,
		# so swapping rifles mid-mission would silently change the round budget.
		host.last_report = "RIFLE LOCKED  |  %s selected for this mission" % str(host.gun_def["name"])
		host._update_hud()
		return
	host.gun_index = idx
	_swap_loadout()


func _select_ammo(idx: int) -> void:
	host.ammo_index = posmod(idx, Loadout.AMMOS.size())
	_swap_loadout()


func _select_supp(on: bool) -> void:
	host.supp_on = on
	_swap_loadout()


func _select_scope(idx: int) -> void:
	host.scope_index = posmod(idx, Loadout.SCOPES.size())
	if host.menu != null:
		host.menu.set_loadout(host.gun_index, host.ammo_index, host.supp_on, host.scope_index)
	host.last_report = "SCOPE  |  %s  (%.1f deg field)" % [str(Loadout.scope(host.scope_index)["name"]), _scope_fov()]
	host._update_hud()


func _scope_fov() -> float:
	return Loadout.scope_fov(float(Loadout.scope(host.scope_index)["mag"]))


func _swap_loadout() -> void:
	if host.menu != null:
		host.menu.set_loadout(host.gun_index, host.ammo_index, host.supp_on, host.scope_index)
	_loadout_changed()


func _loadout_apply(sync_from_menu: bool) -> void:
	if sync_from_menu and host.menu != null:
		host.gun_index = posmod(int(host.menu.values.get("gun", 0)), Loadout.GUNS.size())
		host.ammo_index = posmod(int(host.menu.values.get("ammo", 0)), Loadout.AMMOS.size())
		host.supp_on = bool(host.menu.values.get("supp", false))
		host.scope_index = posmod(int(host.menu.values.get("scope", 1)), Loadout.SCOPES.size())
		host.side_index = posmod(int(host.menu.values.get("sidearm", 0)), Loadout.SIDEARMS.size())
	host.side_def = Loadout.sidearm(host.side_index)
	host.side_mag = int(host.side_def["mag"])
	host.side_speed = float(host.side_def["muzzle"])
	host.side_drag = float(host.side_def["drag_k"])
	host.side_power = int(host.side_def["power"])
	host.side_kick_time = float(host.side_def["bolt"])
	host.side_muzzle = Vector3(0.0, 0.030, -0.180) if str(host.side_def["id"]) == "1911" else Vector3(0.0, 0.028, -0.224)
	if not host.side_reloading:
		host.side_ammo = host.side_mag
	host.side_reserve = int(host.side_def.get("spare", 0))
	if host.side_model_1911 != null:
		host.side_model_1911.visible = str(host.side_def["id"]) == "1911"
		host.side_model_rev.visible = str(host.side_def["id"]) != "1911"
		if host.side_slide != null:
			host.side_slide.position = host.side_slide_rest
		if host.side_cyl != null:
			host.side_cyl.rotation = host.side_cyl_rest
	host.gun_def = Loadout.gun(host.gun_index)
	host.ammo_def = Loadout.ammo(host.ammo_index)
	host.gun_mag = int(host.gun_def["mag"])
	host.gun_bolt_time = float(host.gun_def["bolt"])
	host.gun_reload_time = float(host.gun_def["reload"])
	host.gun_anim = str(host.gun_def.get("anim", "mag"))
	host.gun_power = Loadout.power(host.gun_def, host.ammo_def)
	host.gun_speed = Loadout.speed(host.gun_def, host.ammo_def)
	host.gun_drag = Loadout.drag_k(host.gun_def, host.ammo_def)
	host.gun_muzzle = Vector3(0.0, float(host.gun_def["my"]), float(host.gun_def["mz"]))
	host.zero_cache.clear()
	if host.viewmodel != null:
		var proc: bool = str(host.gun_def["model"]) == ""
		for c in host.viewmodel.get_children():
			if c.has_meta("proc_only"):
				c.visible = proc
		if host.gun_skin == null:
			host.gun_skin = GunSkin.new()
			host.gun_skin.name = "GunSkin"
			host.viewmodel.add_child(host.gun_skin)
		host.gun_skin.visible = not proc
		if not proc:
			host.gun_skin.build(str(host.gun_def["model"]), float(host.gun_def["len"]), Vector3(0.0, float(host.gun_def["cy"]), float(host.gun_def["cz"])))
		if host.suppressor == null:
			host.suppressor = Node3D.new()
			host.suppressor.name = "Suppressor"
			host.viewmodel.add_child(host.suppressor)
			# Matte near-black, low metallic: metal 0.35 read as a white
			# highlight on the bright sky env (01:05 screenshot).
			host.mat_supp = host._mat(Color(0.03, 0.032, 0.036), 0.9, 0.08)
			# Cylinder axis is Y; X 90 deg lays it along the barrel (-Z).
			var can = host._cyl(host.suppressor, 0.034, 0.30, Vector3.ZERO, Vector3(90.0, 0.0, 0.0), host.mat_supp)
			can.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		host.suppressor.visible = host.supp_on
		host.suppressor.position = host.gun_muzzle + Vector3(0.0, 0.0, -0.13)
		if host.flash_root != null:
			host.flash_root.position = host.gun_muzzle
		if host.flash_light != null:
			host.flash_light.position = host.gun_muzzle + Vector3(0.0, 0.0, -0.06)


func _open_main_menu() -> void:
	if host.test_mode:
		return
	host.get_tree().paused = true
	Engine.time_scale = 1.0
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	host.aiming = false
	host._was_captured = false
	if host.hud != null:
		host.hud.visible = false
	host.menu.open_main()


func open_pause() -> void:
	if host.test_mode or host.menu == null or host.menu.is_open():
		return
	host.get_tree().paused = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	host.aiming = false
	host._was_captured = false
	host.menu.open_pause()


func _close_menu() -> void:
	host.get_tree().paused = false
	host.menu.close()
	if host.hud != null:
		host.hud.visible = true


func _on_menu_start() -> void:
	_close_menu()
	host.reset_range()
	host.last_report = "RANGE HOT  |  100 to 2200 m"
	host._update_hud()
	host._grab_mouse()


func _on_menu_resume() -> void:
	_close_menu()
	host._grab_mouse()


func _on_menu_restart() -> void:
	var was_mission = host.mission_active
	_close_menu()
	if was_mission:
		host.reset_range(false)
		host._mission_begin()
	else:
		host.reset_range(true)
	host._grab_mouse()


func _on_menu_course() -> void:
	# Also the RETRY handler on the result card.
	_close_menu()
	host.reset_range(false)
	host._course_begin()
	host._grab_mouse()


func _on_menu_mission() -> void:
	_close_menu()
	host.reset_range(false)
	host._mission_begin()
	host._grab_mouse()


func _on_menu_retry() -> void:
	# The result card is shared by the qualification course and the mission;
	# the menu remembers which mode opened it.
	if host.menu != null and host.menu.retry_mode() == "mission":
		_on_menu_mission()
	else:
		_on_menu_course()


func _on_menu_to_main() -> void:
	Engine.time_scale = 1.0
	host.reset_range(false)
	_open_main_menu()
