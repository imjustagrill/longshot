extends RefCounted
# Longshot Range sidearm helper (issue #13 split from main.gd).
# Sidearm state, toggle/reload/fire actions and sidearm viewmodels.
# Same host pattern as scripts/fx.gd / scripts/props.gd: this module
# borrows main.gd's state via `host` and never changes behavior.

var host

const BulletScript := preload("res://scripts/bullet.gd")
const Fx := preload("res://scripts/fx.gd")
const Loadout := preload("res://scripts/loadout.gd")
const GunSkin := preload("res://scripts/gun_skin.gd")

func _init(main_ref) -> void:
	host = main_ref

func _side_reset() -> void:
	host.side_ammo = host.side_mag
	host.side_reserve = int(host.side_def.get("spare", 0))
	host.side_timer = 0.0
	_side_reanim_reset()
	host.side_reloading = false
	host.side_reload_n = 0
	host.side_out = false
	host.side_aim = 0.0
	if host.side_vm != null:
		host.side_vm.visible = false
	if host.side_flash != null:
		host.side_flash.visible = false
	if host.viewmodel != null:
		host.viewmodel.visible = true


func _side_reanim_reset() -> void:
	host.side_anim_t = 0.0
	if host.side_slide != null:
		host.side_slide.position = host.side_slide_rest
	if host.side_cyl != null:
		host.side_cyl.rotation = host.side_cyl_rest


func _toggle_sidearm() -> void:
	if host.test_mode:
		return
	if host.bolt_timer > 0.0 or host.reload_timer > 0.0 or host.side_timer > 0.0:
		return
	host.side_out = not host.side_out
	host.aiming = false
	host.side_aim = 0.0
	if host.side_out:
		host.last_report = "SIDEARM  |  %s  |  %d / %d" % [str(host.side_def["name"]), host.side_ammo, host.side_mag]
	else:
		host.last_report = "RIFLE  |  %s  |  %d / %d" % [str(host.gun_def["name"]), host.ammo, host.gun_mag]
	if host.side_flash != null:
		host.side_flash.visible = false
	if host.viewmodel != null:
		host.viewmodel.visible = not host.side_out
	if host.side_vm != null:
		host.side_vm.visible = host.side_out
	host._update_hud()


func _side_reload() -> void:
	if host.side_timer > 0.0 or host.side_ammo >= host.side_mag:
		return
	var want: int = host.side_mag - host.side_ammo
	if host.mission_active and not host.test_mode:
		want = mini(want, host.side_reserve)
	if want <= 0:
		host.last_report = "SIDEARM EMPTY  |  NO SPARE ROUNDS"
		host._update_hud()
		return
	host.side_reload_n = want
	host.side_reloading = true
	host.side_timer = float(host.side_def["reload"])
	if not host.test_mode:
		var rp: AudioStreamPlayer = host.sfx_reload_1911 if str(host.side_def["id"]) == "1911" else host.sfx_reload_rev
		if rp != null:
			rp.pitch_scale = 0.98 + randf() * 0.04
			rp.play()
	host.last_report = "RELOADING  |  %s" % str(host.side_def["name"])
	host._update_hud()


func _fire_sidearm() -> void:
	if host.side_timer > 0.0 or host.side_reloading:
		return
	if host.side_ammo <= 0:
		host.last_report = "SIDEARM EMPTY  |  press R to reload"
		host._update_hud()
		return
	host.side_ammo -= 1
	host.side_timer = host.side_kick_time
	host.side_anim_t = host.side_kick_time
	host.shot_power = host.side_power
	host.shot_mass = float(host.side_def.get("mass_g", 9.7)) * 0.001
	host.shot_frag = float(Loadout.SIDE_AMMO["frag"])
	host._recoil_age = 0.0
	host._flash_t = 0.06
	host.shots_fired += 1
	if host.mission_active:
		host._mission_shot_pending = true
		host.mission_shots += 1
		# No suppressor path on a sidearm: every shot is a full loud report.
		host._mission_alert("shot_loud", host.player.position, null)
	if not host.test_mode:
		# Own recording per sidearm: the 1911 crack and the .357 boom are
		# different files, not the rifle shot pitched.
		var sp: AudioStreamPlayer = host.sfx_side_1911 if str(host.side_def["id"]) == "1911" else host.sfx_side_rev
		if sp != null:
			sp.pitch_scale = 0.97 + randf() * 0.06
			sp.play()
		if host.side_flash != null:
			host.side_flash.rotation.z = randf_range(0.0, TAU)
			host.side_flash.scale = Vector3.ONE * randf_range(0.78, 1.0)
			host.side_flash.visible = true
	var fwd = -host.cam.global_transform.basis.z
	var origin = host.cam.global_position + fwd * 0.05
	if not host.test_mode and host.side_vm != null:
		var mz: Vector3 = host.side_vm.global_transform * host.side_muzzle
		Fx.muzzle_smoke(host, mz, fwd, host.cam.global_transform.basis.y, host.cam.global_transform.basis.x)
	var b := BulletScript.new()
	host.add_child(b)
	b.setup(origin, fwd, host.side_speed, host.wind, -1.0 if host.test_mode else host._wind_time, host.side_drag)
	b.max_life = float(Loadout.SIDE_AMMO["life"])
	b.struck.connect(host._on_bullet_struck.bind(b))
	b.expired.connect(host._on_bullet_expired.bind(b))
	b.near_miss.connect(host._on_bullet_near_miss)
	host._shot_close_call = false
	host._shot_close_set.clear()
	if host.mission_active:
		for en in host.mission_enemies:
			if is_instance_valid(en) and not en.down:
				b.watchers.append({"enemy": en, "r": host.NEAR_PASS_R, "hit": false})
	host.projectiles.append(b)
	host.active_bullet = b
	host.last_report = "SIDEARM  |  %s  |  %d left" % [str(host.side_def["name"]), host.side_ammo]
	host._update_hud()


func _side_hand(parent: Node, glove: Material, sleeve: Material, gy: float, gz: float = 0.0) -> void:
	# Right hand wrapped round the grip: palm behind, fingers across the front
	# strap, thumb along the frame, sleeve running back to the lower right.
	# gz shifts the hand to the GLB grip (the credited models sit ~3.5 cm
	# further forward than the old procedural grips).
	host._ball(parent, 0.044, Vector3(0.012, gy - 0.040, 0.052 + gz), glove, Vector3(0.82, 1.25, 0.98))
	for i in 4:
		host._ball(parent, 0.0125, Vector3(-0.004, gy - 0.005 - float(i) * 0.019, -0.002 + gz), glove, Vector3(1.0, 1.0, 1.45))
	host._ball(parent, 0.013, Vector3(0.020, gy - 0.004, 0.020 + gz), glove, Vector3(0.8, 0.9, 1.8))
	host._ball(parent, 0.011, Vector3(-0.023, gy + 0.024, 0.022 + gz), glove, Vector3(0.85, 0.9, 2.0))
	host._limb(parent, Vector3(0.020, gy - 0.060, 0.085 + gz), Vector3(0.075, gy - 0.155, 0.240 + gz), 0.038, 0.050, sleeve)


func _side_model_path(id: String) -> String:
	for sd in Loadout.SIDEARMS:
		if str(sd.get("id", "")) == id:
			return str(sd.get("model", ""))
	return ""


func _build_sidearms() -> void:
	if host.cam == null or host.side_vm != null:
		return
	var glove = host._mat(Color(0.078, 0.064, 0.050), 0.88, 0.0)
	var sleeve = host._mat(Color(0.105, 0.118, 0.098), 0.92, 0.0)
	var flash_mat := StandardMaterial3D.new()
	flash_mat.albedo_color = Color(1.0, 0.72, 0.30, 0.95)
	flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	flash_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	flash_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	host.side_vm = Node3D.new()
	host.side_vm.name = "SideViewmodel"
	host.side_vm.position = host.SIDE_BASE
	host.side_vm.visible = false
	host.cam.add_child(host.side_vm)

	# Held sidearms use the same credited GLBs as the loadout preview, fitted
	# through GunSkin (measured AABB fit, yaw 180 puts the +Z muzzle down -Z,
	# textures/shadow-off applied). Native lengths are 0.265 m (1911) and
	# 0.247 m (revolver); 0.26 / 0.29 m fits put the muzzle on the existing
	# side_muzzle and the grip inside the same hand, so no asset edit needed.
	# --- 1911 .45: GLB with named "slide" node, hand -------------------------
	host.side_model_1911 = Node3D.new()
	host.side_model_1911.name = "Pistol1911"
	host.side_vm.add_child(host.side_model_1911)
	var gs1911 := GunSkin.new()
	gs1911.name = "GunSkin1911"
	host.side_model_1911.add_child(gs1911)
	gs1911.build(_side_model_path("1911"), 0.26, Vector3(0.0, -0.0245, -0.050))
	_side_hand(host.side_model_1911, glove, sleeve, -0.010, -0.035)
	var sl := gs1911.find_child("slide", true, false) as Node3D
	if sl != null:
		host.side_slide = sl
		host.side_slide_rest = sl.position
		# The GLB's slide is unrotated under the yaw-180 root: its local -Z is
		# the rearward blowback direction; 0.030 m viewmodel travel / scale.
		var sx: Node3D = gs1911.get_child(0) as Node3D
		var sscale: float = sx.scale.z if sx != null else 1.0
		host.side_slide_dir = Vector3(0.0, 0.0, -0.030 / maxf(sscale, 0.001))

	# --- .357 revolver: GLB with named "cylinder" node, hand -----------------
	host.side_model_rev = Node3D.new()
	host.side_model_rev.name = "Revolver"
	host.side_vm.add_child(host.side_model_rev)
	var gsrev := GunSkin.new()
	gsrev.name = "GunSkinRevolver"
	host.side_model_rev.add_child(gsrev)
	gsrev.build(_side_model_path("revolver"), 0.29, Vector3(0.0, -0.026, -0.079))
	_side_hand(host.side_model_rev, glove, sleeve, -0.012, -0.038)
	var cy := gsrev.find_child("cylinder", true, false) as Node3D
	if cy != null:
		host.side_cyl = cy
		host.side_cyl_rest = cy.rotation

	# One shared flash burst + light, moved to each weapon's muzzle.
	host.side_flash = Node3D.new()
	host.side_flash.name = "SideFlash"
	host.side_flash.position = host.side_muzzle
	host.side_flash.visible = false
	host.side_vm.add_child(host.side_flash)
	host._ball(host.side_flash, 0.036, Vector3(0.0, 0.0, -0.006), flash_mat, Vector3(1.0, 1.0, 1.6))
	host._ball(host.side_flash, 0.022, Vector3(0.0, 0.0, -0.050), flash_mat, Vector3(0.55, 0.55, 3.0))
	host._ball(host.side_flash, 0.019, Vector3(0.0, 0.0, -0.015), flash_mat, Vector3(2.6, 0.55, 0.75))
	host._ball(host.side_flash, 0.018, Vector3(0.0, 0.010, -0.015), flash_mat, Vector3(0.55, 2.1, 0.75))
	host.side_flash_light = OmniLight3D.new()
	host.side_flash_light.name = "SideFlashLight"
	host.side_flash_light.light_color = Color(1.0, 0.72, 0.36)
	host.side_flash_light.light_energy = 0.0
	host.side_flash_light.omni_range = 2.0
	host.side_flash_light.omni_attenuation = 1.6
	host.side_flash_light.shadow_enabled = false
	host.side_flash_light.position = host.side_muzzle + Vector3(0.0, 0.0, -0.05)
	host.side_vm.add_child(host.side_flash_light)
	for nd in host.side_vm.find_children("*", "MeshInstance3D", true, false):
		(nd as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	host.side_model_rev.visible = false
	host.side_model_1911.visible = str(host.side_def.get("id", "1911")) == "1911"
