extends RefCounted
# Longshot Range modes helper (issue #13 split from main.gd).
# Game modes: the qualification course and the overwatch mission flow.
# Same host pattern as scripts/fx.gd / scripts/props.gd: this module
# borrows main.gd's state via `host` and never changes behavior.

var host

const EnemyScript := preload("res://scripts/enemy.gd")

func _init(main_ref) -> void:
	host = main_ref

func _course_begin() -> void:
	if host.test_mode:
		return
	host.course_active = true
	host.course_index = 0
	host.course_score = 0
	host.course_hits = 0
	host.course_rows.clear()
	host._course_wait = 0.0
	host._course_shot_pending = false
	host._course_done = false
	host.course_targets.clear()
	for d in host.COURSE_DISTS:
		for t in host.targets:
			if is_equal_approx(float(t.get_meta("distance", -1.0)), float(d)):
				host.course_targets.append(t)
	_course_show_current()


func _course_show_current() -> void:
	if host.course_targets.is_empty():
		host.course_active = false
		return
	var cur: Node3D = host.course_targets[host.course_index]
	for t in host.targets:
		var on = t == cur
		t.visible = on
		host._set_target_active(t, on)
	host.last_report = "QUALIFICATION  |  TARGET %d/%d  |  %.0f m  |  ZERO %d m" % [
		host.course_index + 1, host.course_targets.size(), float(cur.get_meta("distance")), int(host.zero_range),
	]
	host._update_hud()


func _course_resolve(hit: bool, zone: String, dist: float) -> void:
	host._course_shot_pending = false
	var pts := 0
	if hit:
		pts = int(host.COURSE_POINTS.get(zone, 30))
		host.course_hits += 1
		host.course_rows.append("%.0f m   %-6s   +%d" % [dist, zone, pts])
	else:
		host.course_rows.append("%.0f m   MISS      +0" % dist)
	host.course_score += pts
	host.course_index += 1
	host._course_done = host.course_index >= host.course_targets.size()
	host._course_wait = host.COURSE_NEXT_DELAY


func _course_finish() -> void:
	host.course_active = false
	host._course_shot_pending = false
	host.course_index = host.course_targets.size()
	var max_score = 100 * host.course_targets.size()
	var rating := "UNQUALIFIED"
	if host.course_score >= int(max_score * 0.84):
		rating = "EXPERT"
	elif host.course_score >= int(max_score * 0.60):
		rating = "QUALIFIED"
	var body := "%d rounds   |   %d hits   |   plates 200-600 m\n\n%s" % [
		host.course_rows.size(), host.course_hits, "\n".join(host.course_rows),
	]
	host.last_report = "QUALIFICATION COMPLETE  |  SCORE %d / %d  |  %s" % [host.course_score, max_score, rating]
	host._update_hud()
	if host.menu != null:
		host.get_tree().paused = true
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		host._was_captured = false
		host.menu.open_result(rating, host.course_score, max_score, body)


func _mission_begin() -> void:
	if host.test_mode:
		return
	host.course_active = false
	host.mission_active = true
	host._set_mission_map(true)
	# Open world: no forced climb. The player drops on the perch above Kestrel
	# Valley with the whole 1 km x 1.5 km map walkable (the terrain collider
	# already covers it) - snipe from the lip or walk down the spur and into
	# the compound. yaw 0 looks downrange at the base, pitch -0.10 drops the
	# view onto the valley floor 46 m below.
	host.mission_phase = "overwatch"
	host.mission_climb_time = 0.0
	if host.cam != null:
		host.cam.position.y = 1.66
	if host.player != null:
		host.player.position = Vector3(0.0, host._mission_height(0.0, 0.6) + 0.25, 0.6)
		host.player.velocity = Vector3.ZERO
		host.yaw = 0.0
		host.pitch = -0.10
		if host._has_dev_start:
			host.player.position = Vector3(host._dev_start.x, host._mission_height(host._dev_start.x, host._dev_start.y) + 0.25, host._dev_start.y)
			host.yaw = deg_to_rad(host._dev_start.z)
			host.pitch = deg_to_rad(host._dev_start.w)
	host.mission_reserve = host.MISSION_ROUNDS - host.gun_mag
	host._side_reset()
	host.mission_kills = 0
	host.mission_score = 0
	host.mission_misses = 0
	host.mission_headshots = 0
	host.mission_shots = 0
	host.mission_close = 0
	host.mission_rows.clear()
	host._mission_wait = 0.0
	host._mission_done = false
	host._mission_shot_pending = false
	host._reload_take = 0
	# The steel plates all come off the range for this mode.
	for t in host.targets:
		t.visible = false
		host._set_target_active(t, false)
	for e in host.mission_enemies:
		if is_instance_valid(e):
			e.queue_free()
	host.mission_enemies.clear()
	for cfg in host.MISSION_ENEMIES:
		var en = EnemyScript.new()
		# Properties must be set before add_child: _ready() builds the figure
		# and stamps the collider metadata from `distance`.
		en.distance = float(cfg["dist"])
		en.patrol_center = float(cfg["x"])
		en.patrol_span = float(cfg["span"])
		en.patrol_speed = float(cfg["speed"])
		en.patrol_phase = float(cfg["phase"])
		en.cover_pos = cfg["cover"]
		en.cover_alt = cfg.get("cover2", Vector3.ZERO)
		host.add_child(en)
		en.position = Vector3(float(cfg["x"]), 0.0, -float(cfg["dist"]))
		en.home = en.position
		host.mission_enemies.append(en)
	host.last_report = "KESTREL VALLEY  |  FREE ROAM  |  %d HOSTILES ACROSS %d OUTPOSTS  |  %d ROUNDS" % [host.mission_enemies.size(), host.MISSION_SITES.size(), host.ammo + host.mission_reserve]
	host._update_hud()


func _mission_hit(col, pos: Vector3, shot_time: float, drop_cm: float, drift_cm: float, vel: float) -> void:
	host._mission_shot_pending = false
	var d := float(col.get_meta("distance"))
	var zone := str(col.get_meta("zone", "CHEST"))
	var en = col.get_meta("target_root", null)
	if en == null or not is_instance_valid(en):
		return
	# The round struck the soldier the watcher flagged a sub-step earlier:
	# that was a hit, not a near miss, unless a different soldier was passed.
	if host._shot_close_set.size() == 1 and host._shot_close_set[0] == en:
		if host._shot_close_call:
			host.mission_close -= 1
		host._shot_close_call = false
		en.flinch_t = 0.0
		host._shot_close_set.clear()
	# Power 2 (BRUIN .50 or HOLLOW POINT) drops a hostile with a body hit.
	var res: Dictionary = en.hit(zone, host.shot_power)
	var killed := bool(res.get("killed", false))
	var pts := int(res.get("points", 0))
	host.mission_score += pts
	if killed:
		host.mission_kills += 1
		if zone == "HEAD":
			host.mission_headshots += 1
	host.mission_rows.append("%.0f m   %-5s   %s  +%d" % [d, zone, "KILL" if killed else "HIT ", pts])
	host.last_hit = {
		"hit": true, "zone": zone, "distance": d, "time": shot_time,
		"drop_cm": drop_cm, "drift_cm": drift_cm, "velocity": vel,
	}
	host.last_report = "HOSTILE %s  |  %.0f m  |  %s  |  TOF %.2f s  |  +%d" % [
		"DOWN" if killed else "HIT", d, zone, shot_time, pts,
	]
	host.shots_hit += 1
	host.last_hit_summary = "%s %.0f m" % [zone, d]
	# A wounded survivor goes to ground. The others react by distance via
	# _mission_alert (was: every hostile in the base alerted and ran for cover
	# on one hit - user: "the entire base is alerted").
	if not killed:
		en.go_cover()
	host._mission_alert("hit", en.global_position, en)
	if not host.test_mode and host.hud != null and host.hud.reticle != null:
		host.hud.reticle.hit_t = 0.34
		if zone == "HEAD":
			host.hud.reticle.hit_col = Color(1.0, 0.84, 0.34, 1.0)
		elif zone == "CHEST":
			host.hud.reticle.hit_col = Color(1.0, 0.97, 0.88, 1.0)
		else:
			host.hud.reticle.hit_col = Color(0.96, 0.70, 0.38, 1.0)
	host._spawn_blood(pos, killed)
	if host.mission_kills >= host.mission_enemies.size() and not host._mission_done:
		host._mission_done = true
		host._mission_wait = 1.3


func _mission_finish(success: bool) -> void:
	if not host.mission_active:
		return
	host.mission_active = false
	host._mission_shot_pending = false
	host._mission_wait = 0.0
	for e in host.mission_enemies:
		if is_instance_valid(e):
			e.set_active(false)
	Engine.time_scale = 1.0
	if host.bullet_cam_node != null:
		host.bullet_cam_node.current = false
	var title := "MISSION COMPLETE" if success else "MISSION FAILED"
	var sub := "All hostiles down." if success else "Out of ammunition with a hostile still standing."
	var climb_txt := ""
	if host.mission_climb_time > 0.0:
		# Climb telemetry on the card: seconds from the rear trailhead to the pad.
		climb_txt = "\nClimb %d:%02d" % [int(host.mission_climb_time) / 60, int(host.mission_climb_time) % 60]
	var body := "%s%s\n%d rounds fired  |  %d kills  |  %d headshots  |  %d misses  |  %d near misses\n\n%s" % [
		sub, climb_txt, host.mission_shots, host.mission_kills, host.mission_headshots, host.mission_misses, host.mission_close, "\n".join(host.mission_rows),
	]
	host.last_report = "%s  |  SCORE %d / %d" % [title, host.mission_score, host.mission_enemies.size() * 100]
	host._update_hud()
	if host.menu != null:
		host.get_tree().paused = true
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		host._was_captured = false
		host.menu.open_result(title, host.mission_score, host.mission_enemies.size() * 100, body,
			"OVERWATCH  //  KESTREL VALLEY  //  244-645 m  //  4 SITES",
			"RETRY MISSION", "mission")


func _clear_mission() -> void:
	host.mission_active = false
	host.mission_phase = "overwatch"
	host.mission_climb_time = 0.0
	if host.cam != null:
		host.cam.position.y = 1.66
	host._mission_wait = 0.0
	host._mission_done = false
	host._mission_shot_pending = false
	host._reload_take = 0
	host._set_mission_map(false)
	for e in host.mission_enemies:
		if is_instance_valid(e):
			e.queue_free()
	host.mission_enemies.clear()
