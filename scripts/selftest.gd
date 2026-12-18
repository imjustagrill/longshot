extends RefCounted
## Headless self-test extracted from main.gd (issue #9). Run via main.gd
## `-- --selftest`: it drives the main node passed as `host`, reading and
## writing host state and calling host methods, so main keeps its public
## surface and the printed selftest lines are unchanged.

const Ballistics := preload("res://scripts/ballistics.gd")
const Wind := preload("res://scripts/wind.gd")

var host


func _init(host_ref) -> void:
	host = host_ref


func run() -> void:
	print("SELFTEST start  build=Longshot  engine=%s" % Engine.get_version_info()["string"])
	var fails := 0
	for zr in [100.0, 300.0, 600.0]:
		var ang := Ballistics.zero_angle(Ballistics.MUZZLE_SPEED, zr)
		var r := Ballistics.simulate(Ballistics.MUZZLE_SPEED, ang, Vector3.ZERO, zr, 0.0005)
		print("zero %.0f m: pitch %.6f rad  y@range %.4f m  tof %.3f s" % [zr, ang, r["y"], r["t"]])
		if abs(float(r["y"])) > 0.02:
			fails += 1
	# Extreme-range zero: solver + flight model must put a .308 on the line of
	# sight at 2000 m (the old 12 s flight cap and 0.30 rad ceiling could not).
	var ang2000 := Ballistics.zero_angle(Ballistics.MUZZLE_SPEED, 2000.0)
	var r2000 := Ballistics.simulate(Ballistics.MUZZLE_SPEED, ang2000, Vector3.ZERO, 2000.0, 0.0005)
	print("zero 2000 m: pitch %.6f rad  y@range %.4f m  tof %.2f s  vel %.0f m/s" % [ang2000, r2000["y"], r2000["t"], r2000["vel"]])
	if absf(float(r2000["y"])) > 0.05 or float(r2000["t"]) < 7.0:
		fails += 1

	var ang300 := Ballistics.zero_angle(Ballistics.MUZZLE_SPEED, 300.0)
	var r600 := Ballistics.simulate(Ballistics.MUZZLE_SPEED, ang300, Vector3.ZERO, 600.0, 0.0005)
	print("zero 300 m at 600 m: y %.3f m (must be below line of sight)" % r600["y"])
	if float(r600["y"]) > -0.5:
		fails += 1

	var ang200 := Ballistics.zero_angle(Ballistics.MUZZLE_SPEED, 200.0)
	var r200w := Ballistics.simulate(Ballistics.MUZZLE_SPEED, ang200, Vector3(4.0, 0.0, 0.0), 200.0, 0.0005)
	print("wind +4 m/s at 200 m: drift x %+.4f m, tof %.3f s" % [r200w["x"], r200w["t"]])
	if float(r200w["x"]) <= 0.0:
		fails += 1

	# Live-round integrator must agree with the zero solver: step a 600 m zero
	# shot in bullet.gd's 1/240 s segments and check it crosses the line of
	# sight within 5 mm at the zero range (the old single Euler step per
	# segment landed ~3 cm low here).
	var ang600 := Ballistics.zero_angle(Ballistics.MUZZLE_SPEED, 600.0)
	var li_p := Vector3.ZERO
	var li_v := Vector3(0.0, sin(ang600), -cos(ang600)) * Ballistics.MUZZLE_SPEED
	var li_y := 0.0
	while true:
		var li_st: Array = Ballistics.advance(li_p, li_v, Vector3.ZERO, 1.0 / 240.0)
		var li_np: Vector3 = li_st[0]
		if -li_np.z >= 600.0:
			li_y = lerpf(li_p.y, li_np.y, (600.0 + li_p.z) / (li_p.z - li_np.z))
			break
		li_p = li_np
		li_v = li_st[1]
	print("live integrator at 600 m zero: y %+.4f m" % li_y)
	if absf(li_y) > 0.005:
		print("SELFTEST FAIL: live-round integrator disagrees with the zero solver")
		fails += 1

	await host.get_tree().physics_frame
	await host.get_tree().process_frame
	var tgt: Node3D = null
	for t in host.targets:
		if int(t.get_meta("distance")) == 200:
			tgt = t
	if tgt == null:
		print("SELFTEST FAIL: 200 m target missing")
		fails += 1
	else:
		host.zero_range = 200.0
		host.aiming = false
		var center: Vector3 = tgt.global_position + Vector3(0.0, host.TARGET_Y, 0.0)
		var aim_dir: Vector3 = (center - host.cam.global_position).normalized()
		host.yaw = atan2(-aim_dir.x, -aim_dir.z)
		host.pitch = asin(clampf(aim_dir.y, -1.0, 1.0))
		host.player.rotation.y = host.yaw
		host.cam.rotation.x = host.pitch
		await host.get_tree().process_frame
		host.last_hit = {}
		host.fire()
		await host.get_tree().create_timer(0.9).timeout
		print("live shot: ", host.last_report)
		print("live hit dict: ", host.last_hit)
		if str(host.last_hit.get("zone", "")) != "CHEST":
			fails += 1
		if abs(float(host.last_hit.get("distance", 0.0)) - 200.0) > 1.0:
			fails += 1

	# Mission map ("Kestrel Valley"): the perch is MISSION_PERCH_H above a flat
	# valley floor, every hostile stands on that floor, and the sightline from
	# the eye down to each hostile clears the cliff lip and the spur nose by at
	# least a metre (measured at 38 samples; the pinch is the lip at z = -3.2).
	var eye_h: float = host._mission_height(0.0, 0.6) + 1.66
	print("mission map: perch pad h %.2f, eye %.2f, floor at z -40 %.3f, -155 %.3f, -455 %.3f" % [
		host._mission_height(0.0, 0.6), eye_h, host._mission_height(0.0, -40.0), host._mission_height(0.0, -155.0), host._mission_height(0.0, -455.0),
	])
	if host._mission_h(0.0, -155.0) > 0.001 or host._mission_h(20.0, -170.0) > 0.001:
		print("SELFTEST FAIL: spur does not reach the valley floor by z = -155")
		fails += 1
	if host._mission_height(0.0, -455.0) != 0.0 or host._mission_height(-26.0, -540.0) != 0.0:
		print("SELFTEST FAIL: valley floor under the base is not flat at y = 0")
		fails += 1
	if host._mission_h(0.0, 900.0) < 40.0 or absf(host._mission_h(600.0, -455.0)) < 20.0:
		print("SELFTEST FAIL: mountain mass / valley walls missing")
		fails += 1
	for cfg in host.MISSION_ENEMIES:
		var ed := float(cfg["dist"])
		var ex := float(cfg["x"])
		if absf(host._mission_height(ex, -ed)) > 0.001:
			print("SELFTEST FAIL: hostile at %.0f m is not on the valley floor" % ed)
			fails += 1
		var clear_min := 1e9
		for k in range(1, 39):
			var zz := -ed * float(k) / 38.0
			var ly: float = eye_h + (1.17 - eye_h) * (zz / -ed)
			var lx := ex * (zz / -ed)
			clear_min = minf(clear_min, ly - host._mission_height(lx, zz))
		print("mission map: sightline to %.0f m at x %.0f clears terrain by %.2f m" % [ed, ex, clear_min])
		if clear_min < 1.0:
			print("SELFTEST FAIL: sightline to %.0f m is blocked or grazes the ground" % ed)
			fails += 1
	# The map swap must be reversible: range collider off and base colliders on
	# while the mission is up, and the shooter back at eye level on the range.
	host._set_mission_map(true)
	var rl_on: int = host._range_ground_body.collision_layer
	var bl_on := -1
	var py_on: float = host.player.position.y
	if host._base_solids.size() > 0:
		bl_on = host._base_solids[0].collision_layer
	host._set_mission_map(false)
	var rl_off: int = host._range_ground_body.collision_layer
	var bl_off := -1
	if host._base_solids.size() > 0:
		bl_off = host._base_solids[0].collision_layer
	print("mission map: swap range layer %d->%d, base layer %d->%d, player y %.2f->%.2f, range visible %s, base visible %s" % [
		rl_on, rl_off, bl_on, bl_off, py_on, host.player.position.y, str(host.range_root.visible), str(host.base_root.visible),
	])
	if rl_on != 0 or rl_off != 1 or bl_on != 1 or bl_off != 0:
		print("SELFTEST FAIL: mission map collision layers not swapped")
		fails += 1
	if py_on < host.MISSION_PERCH_H or absf(host.player.position.y - 0.05) > 0.01:
		print("SELFTEST FAIL: mission map did not place and then restore the player")
		fails += 1
	if not host.range_root.visible or host.base_root.visible:
		print("SELFTEST FAIL: mission map visibility not restored")
		fails += 1

	# Sidearms: two entries, and the 1911 fires a round at its own muzzle
	# speed without touching the rifle magazine or its timer.
	var sa_rifle: int = host.ammo
	var sa_bolt: float = host.bolt_timer
	var sb_speed: float = host.side_speed
	host.side_out = true
	host.side_ammo = host.side_mag
	host.side_timer = 0.0
	host.side_reloading = false
	host.fire()
	var sb_v: float = 0.0
	if host.active_bullet != null and is_instance_valid(host.active_bullet):
		sb_v = host.active_bullet.velocity.length()
	print("sidearm: %s, mag %d -> %d, rifle %d, round %.0f m/s (spec %.0f)" % [
		str(host.side_def.get("name", "")), host.side_mag, host.side_ammo, host.ammo, sb_v, sb_speed,
	])
	if host.Loadout.SIDEARMS.size() != 2 or host.side_ammo != host.side_mag - 1 or host.ammo != sa_rifle or sb_v < 240.0 or host.bolt_timer > sa_bolt + 0.001:
		print("SELFTEST FAIL: sidearm did not fire independently of the rifle")
		fails += 1
	host.side_out = false
	host._side_reset()
	for b in host.projectiles:
		if is_instance_valid(b):
			b.queue_free()
	host.projectiles.clear()
	host.active_bullet = null
	host._mission_shot_pending = false

	# Live shot from the perch: _mission_begin() bails under test_mode, so it is
	# called with the flag briefly off. Wind is zeroed (test_mode freezes it) so
	# the 380 m hostile's chest is the only variable; zero 400 is the nearest
	# step and lands ~7 cm high at 380 m, still inside the chest box.
	var ws_save: float = Wind.scale
	var wind_save: Vector3 = host.wind
	Wind.scale = 0.0
	host.test_mode = false
	host.reset_range(false)
	host._mission_begin()
	host.test_mode = true
	await host.get_tree().physics_frame
	await host.get_tree().process_frame
	await host.get_tree().process_frame
	# --- Open world: the valley opens as a free-roam drop on the perch --------
	var pad_h: float = host._mission_height(0.0, 0.6)
	var perch_d: float = Vector2(host.player.position.x, host.player.position.z).distance_to(Vector2(0.0, 0.6))
	print("mission free roam: start (%.2f, %.2f, %.2f) phase %s, %.1f m off the pad centre, yaw %.2f pitch %.2f" % [
		host.player.position.x, host.player.position.y, host.player.position.z, host.mission_phase, perch_d, host.yaw, host.pitch,
	])
	if host.mission_phase != "overwatch" or perch_d > 4.0 or absf(host.player.position.y - (pad_h + 0.25)) > 0.5 or absf(host.yaw) > 0.001 or absf(host.pitch + 0.10) > 0.001:
		print("SELFTEST FAIL: mission did not open as a free-roam drop on the perch")
		fails += 1
	if not str(host.last_report).begins_with("KESTREL VALLEY") or not str(host.last_report).contains("FREE ROAM"):
		print("SELFTEST FAIL: free-roam HUD report missing (%s)" % host.last_report)
		fails += 1
	var en0 = null
	for e in host.mission_enemies:
		if is_instance_valid(e) and absf(float(e.distance) - 380.0) < 1.0:
			en0 = e
	# Stage 1 outposts: 4 compound hostiles + 2 ridge post + 2 farm + 2 roadblock.
	if en0 == null or host.mission_enemies.size() != 10:
		print("SELFTEST FAIL: mission did not spawn 10 hostiles (found %d)" % host.mission_enemies.size())
		fails += 1
	else:
		host.wind = Vector3.ZERO
		host.zero_range = 400.0
		host.aiming = false
		var chest: Vector3 = en0.global_position + Vector3(0.0, 1.17, 0.0)
		var ad: Vector3 = (chest - host.cam.global_position).normalized()
		host.yaw = atan2(-ad.x, -ad.z)
		host.pitch = asin(clampf(ad.y, -1.0, 1.0))
		host.player.rotation.y = host.yaw
		host.cam.rotation.x = host.pitch
		await host.get_tree().process_frame
		host.last_hit = {}
		host.fire()
		# Poll frame by frame so the blood burst is counted while it is still
		# alive (the mist lasts 0.42 s, so a single 1.4 s wait would miss it).
		var t_shot := Time.get_ticks_msec()
		var blood_peak := 0
		while Time.get_ticks_msec() - t_shot < 1400:
			await host.get_tree().process_frame
			var red_now := 0
			for fx in host.impact_fx:
				var fmat = fx.get("mat", null)
				if fmat != null and fmat.albedo_color.r > 0.30 and fmat.albedo_color.g < 0.10:
					red_now += 1
			blood_peak = maxi(blood_peak, red_now)
		print("mission shot: ", host.last_report)
		print("mission hit: ", host.last_hit)
		if str(host.last_hit.get("zone", "")) != "CHEST" or absf(float(host.last_hit.get("distance", 0.0)) - 380.0) > 1.0:
			print("SELFTEST FAIL: live shot from the perch did not register on the 380 m hostile")
			fails += 1
		if host.mission_score <= 0 or host.mission_shots != 1:
			print("SELFTEST FAIL: mission score/shot counter did not move")
			fails += 1
		# One body hit wounds, so the figure must still be standing (hp 2).
		if bool(en0.down):
			print("SELFTEST FAIL: a single body hit killed a two-hit hostile")
			fails += 1
		print("mission blood: red fx peak %d in one frame" % blood_peak)
		if blood_peak < 10:
			print("SELFTEST FAIL: no blood burst seen for the 380 m body hit")
			fails += 1
		if host.mission_close != 0:
			print("SELFTEST FAIL: a direct hit was counted as a near miss (%d)" % host.mission_close)
			fails += 1
		# AI rewrite: one hit must not send the whole base into combat. The
		# 455-625 m hostiles are 80-250 m from en0 and may only turn suspicious.
		var combat_others := 0
		for e in host.mission_enemies:
			if e != en0 and str(e.state) == "combat":
				combat_others += 1
		print("mission alert spread: %d other hostiles in combat after one hit" % combat_others)
		if combat_others > 0:
			print("SELFTEST FAIL: one hit put distant hostiles into combat")
			fails += 1
		# The wound sent en0 sprinting for cover (_mission_hit -> go_cover).
		# Put it back on its mark so the near-miss shots below stay deterministic.
		en0.reset_to_mark()
		# Near miss 1 — close pass: aim 1.5 m above the chest; the round flies
		# over the head inside NEAR_PASS_R (2.5 m) and never touches the body.
		var close_before: int = host.mission_close
		host.last_hit = {}
		var over: Vector3 = en0.global_position + Vector3(0.0, 1.17 + 1.5, 0.0)
		var ao: Vector3 = (over - host.cam.global_position).normalized()
		host.yaw = atan2(-ao.x, -ao.z)
		host.pitch = asin(clampf(ao.y, -1.0, 1.0))
		host.player.rotation.y = host.yaw
		host.cam.rotation.x = host.pitch
		await host.get_tree().process_frame
		host.fire()
		await host.get_tree().create_timer(1.4).timeout
		print("mission near pass: ", host.last_report, "  |  close %d->%d flinch %.2f aware %.2f" % [close_before, host.mission_close, float(en0.flinch_t), float(en0.awareness)])
		if host.mission_close <= close_before or float(en0.flinch_t) <= 0.0 or float(en0.awareness) < 0.7:
			print("SELFTEST FAIL: close pass over the 380 m hostile was not detected")
			fails += 1
		if bool(host.last_hit.get("hit", false)):
			print("SELFTEST FAIL: close-pass shot struck the hostile (should be a miss)")
			fails += 1
		# Near miss 2 — round lands beside them: aim at the dirt 3 m to the side
		# and 3 m short of the feet; wherever it strikes it is within 8 m.
		var close_before2: int = host.mission_close
		en0.reset_to_mark()
		host.last_hit = {}
		var dirt: Vector3 = en0.global_position + Vector3(3.0, 0.0, 2.6)
		var ag: Vector3 = (dirt - host.cam.global_position).normalized()
		host.yaw = atan2(-ag.x, -ag.z)
		host.pitch = asin(clampf(ag.y, -1.0, 1.0))
		host.player.rotation.y = host.yaw
		host.cam.rotation.x = host.pitch
		await host.get_tree().process_frame
		host.fire()
		await host.get_tree().create_timer(1.4).timeout
		print("mission near land: ", host.last_report, "  |  close %d->%d flinch %.2f" % [close_before2, host.mission_close, float(en0.flinch_t)])
		if host.mission_close <= close_before2 or float(en0.flinch_t) <= 0.0:
			print("SELFTEST FAIL: round landing beside the 380 m hostile was not detected")
			fails += 1
		if bool(host.last_hit.get("hit", false)):
			print("SELFTEST FAIL: near-land shot struck a hostile (should be a ground strike)")
			fails += 1
		# Take cover + return fire: sprint 3.6 m behind the blast wall, hide,
		# then peek (shoot_now -> muzzle flash) and drop back down. Reset to
		# the mark first: the near-miss shots above already sent en0 to cover.
		en0.reset_to_mark()
		en0.go_cover()
		var t_cover := 0.0
		var ticks := 0
		while not bool(en0.in_cover) and ticks < 200:
			en0.tick(0.05, 0.0)
			t_cover += 0.05
			ticks += 1
		var cov_gap: float = Vector2(en0.position.x - (-12.5), en0.position.z - (-379.15)).length()
		print("mission cover: in_cover=%s after %.2f s, gap %.2f m, pos (%.2f, %.2f)" % [str(bool(en0.in_cover)), t_cover, cov_gap, float(en0.position.x), float(en0.position.z)])
		if not bool(en0.in_cover) or cov_gap > 0.15 or t_cover > 2.2:
			print("SELFTEST FAIL: hostile did not reach cover in a 3.6 m sprint")
			fails += 1
		var t_peek := 0.0
		ticks = 0
		while not bool(en0.shoot_now) and ticks < 200:
			en0.tick(0.05, 0.0)
			t_peek += 0.05
			ticks += 1
		var peeked: bool = bool(en0.peeking)
		en0.shoot_now = false
		var flash_before: int = host.impact_fx.size()
		if peeked:
			host._enemy_shot(en0)
		var yellow := 0
		for i in range(flash_before, host.impact_fx.size()):
			var fm = host.impact_fx[i].get("mat", null)
			if fm != null and fm.albedo_color.r > 0.9 and fm.albedo_color.g > 0.7 and fm.albedo_color.b < 0.6:
				yellow += 1
		print("mission fire: peeked=%s after %.2f s, muzzle flash fx %d" % [str(peeked), t_peek, yellow])
		if not peeked or yellow < 1:
			print("SELFTEST FAIL: hostile in cover never peeked to fire")
			fails += 1
		# The head must stay up long enough to take the shot (user: "their
		# heads aren't out long enough"; old peek was 1.25 s in total).
		var up_t := t_peek * 0.0
		ticks = 0
		while bool(en0.peeking) and ticks < 200:
			en0.tick(0.05, 0.0)
			up_t += 0.05
			ticks += 1
		for k in 10:
			en0.tick(0.05, 0.0)
		print("mission peek done: up %.2f s after the shot, peeking=%s crouch %.2f" % [up_t, str(bool(en0.peeking)), float(en0._crouch)])
		if bool(en0.peeking) or float(en0._crouch) < 1.4 or up_t < 0.8:
			print("SELFTEST FAIL: hostile did not drop back into cover after the peek")
			fails += 1
	host.wind = wind_save
	Wind.scale = ws_save
	host.reset_range(false)

	# Dynamic wind model: smooth, positive, stronger downrange, and exactly the
	# base wind at t = 0 so the fixed-wind self-test baseline stays unchanged.
	var w_min := 1e9
	var w_max := -1e9
	var w_step := 0.0
	var wx_min := 1e9
	var wx_max := -1e9
	var wz_min := 1e9
	var wz_max := -1e9
	for i in 160:
		var wt := i * 0.5
		var wv := Wind.vector_at(wt, 0.0)
		var ws := wv.length()
		w_min = minf(w_min, ws)
		w_max = maxf(w_max, ws)
		w_step = maxf(w_step, absf(Wind.vector_at(wt + 0.1, 0.0).length() - ws))
		wx_min = minf(wx_min, wv.x)
		wx_max = maxf(wx_max, wv.x)
		wz_min = minf(wz_min, wv.z)
		wz_max = maxf(wz_max, wv.z)
	var w0 := Wind.deck_vector(0.0)
	var w_deck5 := Wind.speed_at(5.0, 0.0)
	var w_800 := Wind.speed_at(5.0, 800.0)
	print("wind model: t=0 deck %.3f m/s, deck range %.2f..%.2f m/s, max step/0.1s %.3f, 800 m gain x%.2f, cross %+.2f..%+.2f, head %+.2f..%+.2f" % [
		w0.x, w_min, w_max, w_step, w_800 / w_deck5, wx_min, wx_max, wz_min, wz_max,
	])
	if absf(w0.x - Wind.BASE_SPEED) > 0.0001 or w0.y != 0.0 or w0.z != 0.0:
		fails += 1
	# Gust range eased 2.0 -> 1.9 m/s with the calmer swell; the crosswind must
	# reach both signs and the downrange component must swing head and tail,
	# i.e. the wind no longer only pushes right.
	if w_min < 1.5 or w_max - w_min < 1.9 or w_step > 0.15:
		fails += 1
	if wx_min > -1.0 or wx_max < 1.0 or wz_min > -1.0 or wz_max < 1.0:
		fails += 1
	if w_800 <= w_deck5 * 1.3:
		fails += 1
	print("selftest wind: %.2f m/s along +X  (trend %s)" % [host.wind.x, Wind.trend_at(host._wind_time)])
	if host.wind != Vector3(Wind.BASE_SPEED, 0.0, 0.0):
		fails += 1


	# Settings helpers from menu.gd (issue #11): the sensitivity multiplier must
	# be neutral in test mode, BASE_SENS must stay the frozen 0.0022, and the
	# master-bus volume mapping must give 0 dB at 100 % and the mute floor at 0 %.
	# Ported here from main.gd because issue #9 moved _run_selftest out of main.
	var mp = host.MenuScript.new()
	var db100: float = mp.volume_db_at(0)
	var db60: float = mp.volume_db_at(1)
	var db30: float = mp.volume_db_at(2)
	var db0: float = mp.volume_db_at(3)
	# Walk the four sensitivity steps through the real accessor and restore the
	# default so the orphan probe leaves no state behind.
	var sens_seen := []
	for si in 4:
		mp.values["sens"] = si
		sens_seen.append(mp.sens_scale())
	mp.values["sens"] = 2
	var sens_ok: bool = sens_seen.size() == 4 and absf(float(sens_seen[0]) - 0.5) < 0.0001 and absf(float(sens_seen[1]) - 0.75) < 0.0001 and absf(float(sens_seen[2]) - 1.0) < 0.0001 and absf(float(sens_seen[3]) - 1.5) < 0.0001
	print("selftest settings: sens_scale %.2f steps %s, volume 100%% %.2f dB, 60%% %.2f dB, 30%% %.2f dB, 0%% %.2f dB, fullscreen_allowed %s" % [
		host.sens_scale, str(sens_seen), db100, db60, db30, db0, str(mp.fullscreen_allowed()),
	])
	if absf(host.sens_scale - 1.0) > 0.0001 or absf(host.BASE_SENS - 0.0022) > 0.0000001:
		fails += 1
		print("SELFTEST FAIL: sensitivity default changed (sens_scale %.3f, BASE_SENS %.5f)" % [host.sens_scale, host.BASE_SENS])
	if not sens_ok:
		fails += 1
		print("SELFTEST FAIL: sensitivity steps wrong %s" % str(sens_seen))
	if absf(db100) > 0.001 or absf(db60 + 4.43697) > 0.01 or absf(db30 + 10.45757) > 0.01 or db0 > -60.0:
		fails += 1
		print("SELFTEST FAIL: volume dB mapping wrong")
	if mp.fullscreen_allowed():
		fails += 1
		print("SELFTEST FAIL: fullscreen must be disabled in headless/web")
	mp.free()

	# Persistent settings (issue #9): defaults equal the pre-settings behaviour
	# (1.0x sens, 62 deg hip FOV, HIGH quality, stock keys); a round-trip
	# through user://settings.cfg restores every value; and the keybind +
	# quality appliers hit the real InputMap / Environment.
	var Sgc = host.SettingsScript
	var st = Sgc.new()
	var defaults_ok: bool = absf(st.sens - 1.0) < 0.0001 and absf(st.fov - host.HIP_FOV) < 0.001 and st.quality == 2 \
		and st.bindings.has("fire") and st.bindings["fire"].size() == 2 \
		and st.binding_label("fire") == "MOUSE LEFT / SPACE" and st.binding_label("scope") == "MOUSE RIGHT" \
		and st.binding_label("pause") == "ESCAPE" and st.binding_label("reload") == "R"
	var st_path := "user://settings_selftest.cfg"
	st.sens = 1.35
	st.fov = 76.0
	st.quality = 0
	st.rebind("reload", Sgc.tok_key(KEY_K), st_path)
	st.save_settings(st_path)
	var st2 = Sgc.new()
	var loaded_ok: bool = st2.load_settings(st_path) \
		and absf(st2.sens - 1.35) < 0.001 and absf(st2.fov - 76.0) < 0.01 and st2.quality == 0 \
		and st2.binding_label("reload") == "K"
	var missing_ok: bool = not Sgc.new().load_settings("user://settings_selftest_missing.cfg")
	# Keybind applier: InputMap now carries K for reload; reset restores R.
	# Quality LOW switches SSAO / SSIL / glow off; HIGH keeps today's set.
	st2.apply_keys()
	var rl_ev: Array = InputMap.action_get_events("reload")
	var bind_ok: bool = rl_ev.size() == 1 and rl_ev[0] is InputEventKey and rl_ev[0].physical_keycode == KEY_K
	st2.reset_defaults()
	st2.apply_keys()
	rl_ev = InputMap.action_get_events("reload")
	bind_ok = bind_ok and rl_ev.size() == 1 and rl_ev[0].physical_keycode == KEY_R
	var t_env := Environment.new()
	st2.quality = 0
	st2.apply_quality(t_env, null, null)
	var low_ok: bool = not t_env.ssao_enabled and not t_env.glow_enabled and not t_env.ssil_enabled
	st2.quality = 2
	st2.apply_quality(t_env, null, null)
	var high_ok: bool = t_env.ssao_enabled and t_env.glow_enabled and t_env.ssil_enabled
	print("selftest user settings: defaults %s, round-trip %s, bind/quality %s (low %s high %s)" % [
		str(defaults_ok), str(loaded_ok and missing_ok), str(bind_ok and low_ok and high_ok), str(low_ok), str(high_ok),
	])
	if not defaults_ok:
		fails += 1
		print("SELFTEST FAIL: user settings defaults drifted from today's behaviour")
	if not (loaded_ok and missing_ok):
		fails += 1
		print("SELFTEST FAIL: settings.cfg round-trip failed")
	if not (bind_ok and low_ok and high_ok):
		fails += 1
		print("SELFTEST FAIL: keybind / quality preset did not apply")
	if FileAccess.file_exists(st_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(st_path))
	# settings.gd extends RefCounted: no free(), it releases at scope exit.

	# Loadout table: Kestrel + MATCH must reproduce the frozen 820 m/s and
	# drag 0.0011, subsonic overrides to 320 m/s with more drag so a 400 m
	# flat shot is much slower and drops further, and BRUIN .50 / HOLLOW
	# POINT is the only one-shot body loadout.
	# Variant: Loadout is a preload const on the main script, so GDScript
	# cannot infer a static type through the instance reference.
	var Ld = host.Loadout
	var gk: Dictionary = Ld.gun(0)
	var am: Dictionary = Ld.ammo(0)
	var sub: Dictionary = Ld.ammo(1)
	var r_full := Ballistics.simulate(Ballistics.MUZZLE_SPEED, 0.0, Vector3.ZERO, 400.0, 0.0005)
	var r_sub := Ballistics.simulate(Ld.speed(gk, sub), 0.0, Vector3.ZERO, 400.0, 0.0005, Ld.drag_k(gk, sub))
	print("selftest loadout: %d guns, %d ammo | kestrel %.0f m/s drag %.4f | subsonic %.0f m/s drag %.4f | 400 m tof full %.2f s, sub %.2f s | power bruin+hp %d" % [
		Ld.GUNS.size(), Ld.AMMOS.size(), Ld.speed(gk, am), Ld.drag_k(gk, am), Ld.speed(gk, sub), Ld.drag_k(gk, sub), r_full["t"], r_sub["t"], Ld.power(Ld.gun(2), Ld.ammo(2)),
	])
	if Ld.GUNS.size() < 4 or Ld.AMMOS.size() < 3:
		fails += 1
		print("SELFTEST FAIL: loadout tables too small")
	if absf(Ld.speed(gk, am) - Ballistics.MUZZLE_SPEED) > 0.001 or absf(Ld.drag_k(gk, am) - Ballistics.DRAG_K) > 0.0000001:
		fails += 1
		print("SELFTEST FAIL: baseline Kestrel + MATCH drifted from the frozen constants")
	if float(r_sub["t"]) <= float(r_full["t"]) * 1.5 or float(r_sub["y"]) >= float(r_full["y"]):
		fails += 1
		print("SELFTEST FAIL: subsonic round is not slower / does not drop more at 400 m")
	# HOLLOW POINT adds +1 power on top of the rifle's own, so BRUIN .50 with it
	# is 3 (the printed case above) while the baseline Kestrel + MATCH is 1.
	if Ld.power(Ld.gun(2), Ld.ammo(2)) != int(Ld.gun(2)["power"]) + 1 or Ld.power(gk, am) != 1:
		fails += 1
		print("SELFTEST FAIL: power calculation wrong")
	# Each rifle must own its magazine count and its reload motion.
	var mags := {}
	var anims := {}
	for gi in Ld.GUNS.size():
		mags[int(Ld.gun(gi)["mag"])] = true
		anims[str(Ld.gun(gi).get("anim", ""))] = true
	print("selftest loadout: mag counts %s | reload anims %s" % [str(mags.keys()), str(anims.keys())])
	# Anim names may repeat: every rifle model is a box-magazine gun, so the
	# old unique top/break/tube moves (which matched no model) were removed.
	if mags.size() != Ld.GUNS.size() or not mags.has(5):
		fails += 1
		print("SELFTEST FAIL: rifles share a magazine count")
	# Each GLB rifle must expose the magazine + action nodes the reload drives.
	var GS = load("res://scripts/gun_skin.gd")
	for gi in Ld.GUNS.size():
		var gd: Dictionary = Ld.gun(gi)
		if str(gd["model"]) == "":
			continue
		var sk = GS.new()
		sk.build(str(gd["model"]), float(gd["len"]), Vector3(0.0, float(gd["cy"]), float(gd["cz"])))
		var before: Vector3 = sk._center(sk.mag_node) if sk.mag_node != null else Vector3.ZERO
		sk.pose(Vector3(0.0, -0.1, 0.0), Vector3.ZERO, 0.0)
		var moved: float = before.y - (sk._center(sk.mag_node).y if sk.mag_node != null else before.y)
		if sk.mag_node == null or sk.act_node == null or absf(moved - 0.1) > 0.01:
			fails += 1
			print("SELFTEST FAIL: %s reload can't drive its magazine/bolt (moved %.3f)" % [gd["id"], moved])
		sk.free()
	# The zero solver must still converge for the slow subsonic round at 800 m
	# (it needs ~0.154 rad and 7.7 s; the old 0.08 rad / 6 s caps left it ~52 m low).
	var za_sub: float = Ballistics.zero_angle(Ld.speed(gk, sub), 800.0, Vector3.ZERO, Ld.drag_k(gk, sub))
	var rt_sub := Ballistics.simulate(Ld.speed(gk, sub), za_sub, Vector3.ZERO, 800.0, 0.0005, Ld.drag_k(gk, sub))
	print("selftest loadout: subsonic 800 m zero %.3f mil, round-trip miss %.1f cm" % [za_sub * 1000.0, float(rt_sub["y"]) * 100.0])
	if absf(float(rt_sub["y"])) > 0.10:
		fails += 1
		print("SELFTEST FAIL: subsonic zero solver does not hit 800 m")
	# Physics-based fragmentation: shard masses must add up to the fraction of
	# bullet mass the surface gives up, directions stay in the outward
	# hemisphere, and a faster/heavier round makes more shards.
	var F = host.Fragments
	var frng := RandomNumberGenerator.new()
	frng.seed = 7
	var fb: Array = F.burst(Vector3(0, 0, -1), Vector3(0, 0, -700), 0.0097, "steel", 1.0, frng)
	var fsum := 0.0
	var outward := true
	for fp in fb:
		fsum += float(fp["mass"])
		if Vector3(fp["dir"]).dot(Vector3(0, 0, -1)) <= 0.0:
			outward = false
	frng.seed = 7
	var fb50: Array = F.burst(Vector3(0, 0, -1), Vector3(0, 0, -850), 0.042, "steel", 1.0, frng)
	print("selftest fragments: steel 9.7 g %d shards, mass %.4f g (of %.4f g) | .50 %d shards" % [fb.size(), fsum * 1000.0, 0.0097 * 0.55 * 1000.0, fb50.size()])
	if fb.size() < 5 or absf(fsum - 0.0097 * 0.55) > 0.00001 or not outward or fb50.size() <= fb.size():
		fails += 1
		print("SELFTEST FAIL: fragmentation model wrong")
	# Target kinds: distinct masses, thin targets carry a round through with
	# the exp(-path * k) energy loss bullet.gd applies, heavy armour never is
	# penetrable. Expected: plywood keeps ~90% speed, mild-steel popper ~76%.
	var kinds: Dictionary = host.TARGET_KIND_DEFS
	var tm := {}
	for k in kinds:
		tm[float(kinds[k]["mass"])] = true
	var v_ply: float = 760.0 * exp(-(float(kinds["ply"]["pen_mm"]) * 0.001) * float(kinds["ply"]["pen_k"]))
	var v_pop: float = 760.0 * exp(-(float(kinds["popper"]["pen_mm"]) * 0.001) * float(kinds["popper"]["pen_k"]))
	print("selftest targets: %d kinds, masses %s | ply exits %.0f m/s, popper exits %.0f m/s" % [kinds.size(), str(tm.keys()), v_ply, v_pop])
	if tm.size() != kinds.size() or not bool(kinds["ply"]["penetrable"]) or bool(kinds["armor"]["penetrable"]) or v_ply <= v_pop or v_pop < 70.0:
		fails += 1
		print("SELFTEST FAIL: target kinds / penetration wrong")
	# Target damage: a hit deletes real cells from the plate, leaves a torn
	# thickness wall (Core) and a jagged boundary — not a decal.
	var dpiv := Node3D.new()
	host.add_child(dpiv)
	var dplate := MeshInstance3D.new()
	dplate.material_override = host._mat(Color(0.3, 0.2, 0.1), 0.9)
	dplate.set_meta("pk", "plate")
	dplate.set_meta("size", Vector3(0.4, 0.4, 0.05))
	dplate.set_meta("holes", [])
	dplate.set_meta("spall", 1.0)
	dplate.set_meta("core_mat", host._mat(Color(0.8, 0.7, 0.5), 0.9))
	dpiv.add_child(dplate)
	host.Pierce.rebuild(dplate)
	var tri0: int = (dplate.mesh as Mesh).get_faces().size()
	var ncut: int = host.Pierce.add_hit(dpiv, Vector3(0.0, 0.0, 0.1), 0.06, false, 0.0, 1.3)
	var tri1: int = (dplate.mesh as Mesh).get_faces().size()
	var gapped: bool = tri1 < tri0 and dplate.has_node("Core")
	print("selftest damage: through-hole cut %d part(s) | plate tris %d -> %d, core %s" % [ncut, tri0, tri1, str(dplate.has_node("Core"))])
	if ncut != 1 or not gapped:
		fails += 1
		print("SELFTEST FAIL: impact did not remove real plate geometry")
	dpiv.queue_free()
	# Material impacts (impact.gd): a 1.5 deg skim off dirt (6 deg digs in) and a 10 deg hit on
	# steel ricochet, a square hit never does; the skip leaves above the
	# surface slower than it came in; 19 mm plywood passes, 30 cm rock stops.
	var IM = preload("res://scripts/impact.gd")
	var up := Vector3.UP
	var v3 := Vector3(0.0, -sin(deg_to_rad(3.0)), -cos(deg_to_rad(3.0))) * 780.0
	var v10 := Vector3(0.0, -sin(deg_to_rad(10.0)), -cos(deg_to_rad(10.0))) * 780.0
	var rv: Vector3 = IM.ricochet_velocity(v3, up, "rock", 0.5, 0.5)
	var ply_out: float = IM.exit_speed(780.0, "wood", 0.019)
	var rock_out: float = IM.exit_speed(780.0, "rock", 0.30)
	print("selftest impact: rock skip %.0f m/s climb %.1f deg | ply exits %.0f m/s | rock exits %.0f" % [rv.length(), rad_to_deg(asin(rv.normalized().y)), ply_out, rock_out])
	if not IM.ricochets(v3 * 0.0 + Vector3(0.0, -sin(deg_to_rad(1.5)), -cos(deg_to_rad(1.5))) * 780.0, up, "dirt", 0.0) or IM.ricochets(v10 * 0.0 + Vector3(0.0, -sin(deg_to_rad(6.0)), -cos(deg_to_rad(6.0))) * 780.0, up, "dirt", 1.0) or not IM.ricochets(v10, up, "steel", 0.0) or IM.ricochets(Vector3(0, -780, 0), up, "steel", 1.0) \
			or rv.y <= 0.0 or rv.length() >= 780.0 or ply_out < 600.0 or rock_out > 0.0:
		fails += 1
		print("SELFTEST FAIL: material impact model wrong")
	if host.props.size() < 20:
		fails += 1
		print("SELFTEST FAIL: props missing (%d)" % host.props.size())
	print("SELFTEST %s (fails=%d)" % ["PASS" if fails == 0 else "FAIL", fails])
	host.get_tree().quit(0 if fails == 0 else 1)
