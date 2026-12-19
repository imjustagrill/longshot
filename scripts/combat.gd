extends RefCounted
# Longshot Range combat helper (issue #13 split from main.gd).
# Bullet impact handling, damage, mission alerts, enemy shots and target FX.
# Same host pattern as scripts/fx.gd / scripts/props.gd: this module
# borrows main.gd's state via `host` and never changes behavior.

var host

const BulletScript := preload("res://scripts/bullet.gd")
const Fx := preload("res://scripts/fx.gd")
const Fragments := preload("res://scripts/fragments.gd")
const Pierce := preload("res://scripts/pierce.gd")
const Props := preload("res://scripts/props.gd")

func _init(main_ref) -> void:
	host = main_ref

func _on_bullet_struck(result: Dictionary, b) -> void:
	# A round that punched through a thin target is still flying; only a round
	# that stopped here leaves the projectile list. The chase camera still ends
	# on the first strike either way.
	var penet := bool(result.get("penetrated", false))
	# A ricochet keeps flying too (impact.gd); it just never scores again.
	var skip := bool(result.get("ricochet", false))
	if not penet and not skip:
		host.projectiles.erase(b)
	Engine.time_scale = 1.0
	host._bullet_cam_delay_until = 0
	if b == host.active_bullet:
		host.active_bullet = null
		host.bullet_cam_hold_until = Time.get_ticks_msec() + 1000
	var pos: Vector3 = result["position"]
	var shot_time: float = result["time"]
	var drop_cm: float = float(result["drop"]) * 100.0
	var drift_cm: float = float(result["drift"]) * 100.0
	var vel: float = result["velocity"]
	var col = result["collider"]
	var surf: String = "dirt"
	if not host.test_mode:
		if col != null and col.has_meta("enemy"):
			# A body hit is a dull thud, not the steel ring of a plate.
			surf = "dirt"
		else:
			# bullet.gd resolves every collider (targets, trees, rocks, props,
			# walls, bare ground = dirt) with the same rule.
			surf = str(result.get("surface", BulletScript.surface_of(col)))
		var ip: AudioStreamPlayer = host.sfx_impact_steel
		var pitch := 1.0
		# Physics-based fragmentation: the round's mass and kinetic energy drive
		# how many shards, how big and how fast they fly (see fragments.gd).
		Fragments.spawn(host, pos, result["normal"], result.get("velocity_vec", Vector3.ZERO), host.shot_mass, surf, host.shot_frag)
		if surf == "dirt":
			ip = host.sfx_impact_dirt
		elif surf == "wood":
			ip = host.sfx_impact_wood
		elif surf == "rock":
			ip = host.sfx_impact_rock
		elif surf == "glass":
			ip = host.sfx_glass
		elif surf == "water" or surf == "body":
			# Wet slap: the dirt thud pitched up reads as a burst jug / melon.
			ip = host.sfx_impact_dirt
			pitch = 1.35
		if col != null and col.has_meta("prop"):
			var pk := str(col.get_meta("prop"))
			pitch *= 1.7 if pk == "can" else (0.55 if pk == "gong" else 1.0)
		if skip and host.sfx_ricochet != null:
			# The whine is what sells a skip: pitch follows the speed kept.
			host.sfx_ricochet.pitch_scale = clampf(float(result.get("exit_velocity", 400.0)) / 500.0, 0.7, 1.3)
			host.sfx_ricochet.volume_db = float(host.sfx_ricochet.get_meta("base_db")) + linear_to_db(clampf(120.0 / maxf(pos.distance_to(host.cam.global_position), 120.0), 0.22, 1.0))
			host.sfx_ricochet.play()
		if ip != null:
			# Reuse pitch jitter so repeated hits on the same plate/mound do not
			# sound identical.
			ip.pitch_scale = (0.94 + randf() * 0.12) * pitch
			# Scale loudness with range: an 800 m plate strike was as loud as a
			# 100 m one. Flat for the first 120 m, then -1/r to 0.22 at 800 m
			# (-13 dB), keeping far hits audible without matching a close clang.
			var hit_dist: float = pos.distance_to(host.cam.global_position)
			var atten: float = linear_to_db(clampf(120.0 / maxf(hit_dist, 120.0), 0.22, 1.0))
			ip.volume_db = float(ip.get_meta("base_db")) + atten
			ip.play()
	if col != null and col.has_meta("prop") and is_instance_valid(col):
		Props.hit(host, col, pos, result.get("velocity_vec", Vector3.ZERO), result.get("exit_velocity_vec", Vector3.ZERO), host.shot_mass)
	# A penetrating round reports the strike, flies on and reports whatever it
	# hits next. Only its first strike may score, count a miss, or resolve a
	# course shot; later strikes are just the exit spray / backstop thump.
	if b.has_meta("scored"):
		host._update_hud()
		return
	b.set_meta("scored", true)
	if col != null and col.has_meta("enemy"):
		host._mission_hit(col, pos, shot_time, drop_cm, drift_cm, vel)
	elif col != null and col.has_meta("distance"):
		var d: float = col.get_meta("distance")
		var y: float = pos.y
		var zone := str(col.get_meta("zone", "")) if col.has_meta("zone") else ""
		if zone == "":
			zone = "LEGS"
			if y > 1.55:
				zone = "HEAD"
			elif y > 0.82:
				zone = "CHEST"
		var hit_root = col.get_meta("target_root", col.get_parent())
		# A heavy target is only knocked over if the round carries enough
		# energy; a light round into an armour plate or concrete block rings it
		# and spalls but leaves it standing. Topple time grows with sqrt(mass),
		# so a 5 kg plywood silhouette drops about twice as fast as a 40 kg plate.
		var topple: float = float(col.get_meta("topple", 0.0))
		var energy: float = 0.5 * float(host.gun_def.get("mass_g", 9.7)) * 0.001 * vel * vel
		var holds: bool = energy < topple
		if hit_root is Node3D and not hit_root.has_meta("fall_t") and not holds:
			hit_root.set_meta("fall_t", 0.0)
			var fm: float = clampf(0.42 * sqrt(maxf(float(hit_root.get_meta("mass", 9.0)), 1.0) / 9.0), 0.16, 1.6)
			hit_root.set_meta("fall_time", fm)
		host.last_hit = {
			"hit": true, "zone": zone, "distance": d, "time": shot_time,
			"drop_cm": drop_cm, "drift_cm": drift_cm, "velocity": vel,
		}
		host.last_report = "%s  |  %.0f m  |  TOF %.2f s  |  DROP %.0f cm  |  DRIFT %+.0f cm  |  %.0f m/s" % [
			zone, d, shot_time, drop_cm, drift_cm, vel,
		]
		if penet:
			host.last_report += "  |  PASSED THROUGH"
		if holds:
			var kl: String = str(host.TARGET_KIND_DEFS.get(str(hit_root.get_meta("kind", "armor")), {}).get("label", "PLATE"))
			host.last_report += "  |  %s HOLDS" % kl
		host.shots_hit += 1
		host.last_hit_summary = "%s  %.0f m" % [zone, d]
		if host.course_active and host._course_shot_pending:
			host._course_resolve(true, zone, d)
		if not host.test_mode and host.hud != null and host.hud.reticle != null:
			# Hit-confirm ticks at the reticle centre, coloured by zone; the
			# score readout is gone with the mission, so this is the only
			# instant "you struck it" cue in the scope.
			host.hud.reticle.hit_t = 0.34
			if zone == "HEAD":
				host.hud.reticle.hit_col = Color(1.0, 0.84, 0.34, 1.0)
			elif zone == "CHEST":
				host.hud.reticle.hit_col = Color(1.0, 0.97, 0.88, 1.0)
			else:
				host.hud.reticle.hit_col = Color(0.96, 0.70, 0.38, 1.0)
		# Issue #5: pass the surface normal too so the dust/clods leave along
		# the struck face (wall vs ground) instead of always straight up.
		host._spawn_marker(pos, surf, result.get("normal", Vector3.UP))
		if not host.test_mode:
			_apply_target_damage(hit_root, pos, surf, host.gun_def, result.get("velocity_vec", Vector3.ZERO))
	else:
		var gd := Vector2(pos.x, pos.z).length()
		host.last_hit = {"hit": false, "distance": gd, "time": shot_time, "drop_cm": drop_cm, "drift_cm": drift_cm}
		host.last_report = "MISS  |  backstop at %.0f m  |  TOF %.2f s  |  DROP %.0f cm  |  DRIFT %+.0f cm" % [
			gd, shot_time, drop_cm, drift_cm,
		]
		host.last_hit_summary = "MISS"
		if col != null and col.has_meta("prop"):
			# Plinking a prop is not a plate hit, but say what was hit.
			var pl: String = str(Props.KINDS.get(str(col.get_meta("prop")), {}).get("label", "PROP"))
			host.last_report = "%s  |  %.0f m  |  TOF %.2f s  |  DROP %.0f cm  |  DRIFT %+.0f cm" % [pl, gd, shot_time, drop_cm, drift_cm]
			host.last_hit_summary = pl
		else:
			# Mark the real material now that trees/rocks/walls are solid.
			# Issue #5: Fx knows dirt, rock, wood, glass, water and steel
			# (metal) and falls back to dirt for anything else, so hand it the
			# raw surface + normal instead of collapsing everything to dirt.
			host._spawn_marker(pos, surf, result.get("normal", Vector3.UP))
		if skip:
			host.last_report += "  |  RICOCHET"
		if host.mission_active and host._mission_shot_pending:
			host.mission_misses += 1
			host._mission_shot_pending = false
			# Soldiers near the strike react by distance (_mission_alert);
			# one inside NEAR_LAND_R flinches and counts as a close call.
			_mission_alert("impact", pos, null)
			for other in host.mission_enemies:
				if is_instance_valid(other) and not other.down:
					if pos.distance_to(other.global_position) <= host.NEAR_LAND_R:
						if not host._shot_close_call:
							host._shot_close_call = true
							host.mission_close += 1
			if host._shot_close_call:
				host.last_report += "  |  NEAR MISS"
		if host.course_active and host._course_shot_pending and not host.course_targets.is_empty():
			# Record the plate the shot was aimed at, not where the round
			# landed on the dirt behind it.
			var plate_d: float = float(host.course_targets[mini(host.course_index, host.course_targets.size() - 1)].get_meta("distance"))
			host._course_resolve(false, "", plate_d)
	host._update_hud()


func _on_bullet_expired(b) -> void:
	host.projectiles.erase(b)
	Engine.time_scale = 1.0
	host._bullet_cam_delay_until = 0
	if b == host.active_bullet:
		host.active_bullet = null
		host.bullet_cam_hold_until = 0
		if host.bullet_cam_node != null:
			host.bullet_cam_node.current = false
	if b.has_meta("scored"):
		# A round that already struck its target and flew on out of range must
		# not be reported as a miss.
		host._update_hud()
		return
	host.last_hit = {"hit": false}
	host.last_report = "MISS  |  out of range"
	host.last_hit_summary = "MISS"
	if host.mission_active and host._mission_shot_pending:
		host.mission_misses += 1
		host._mission_shot_pending = false
	if host.course_active and host._course_shot_pending and not host.course_targets.is_empty():
		# A round that leaves the world without striking anything still burns
		# a course shot, otherwise the course would wait forever.
		host._course_resolve(false, "", float(host.course_targets[mini(host.course_index, host.course_targets.size() - 1)].get_meta("distance")))
	host._update_hud()


func _fx_ball(pos: Vector3, radius: float, col: Color, life: float, grow: float, alpha: float, vel: Vector3, grav: bool, gs: float, glow: float) -> void:
	Fx.fx_ball(host, pos, radius, col, life, grow, alpha, vel, grav, gs, glow)


func _spawn_blood(pos: Vector3, killed: bool) -> void:
	Fx.spawn_blood(host, pos, killed)


func _on_bullet_near_miss(en, pos: Vector3, dist: float) -> void:
	if not host.mission_active or en == null or not is_instance_valid(en) or bool(en.down):
		return
	# A round aimed at a soldier's chest trips this watcher on the way in (one
	# sub-step out, still inside NEAR_PASS_R); _mission_hit() undoes it when
	# the round actually strikes them, so a hit is never counted as a close call.
	if not host._shot_close_set.has(en):
		host._shot_close_set.append(en)
	# The crack of a supersonic round inside NEAR_PASS_R: dive now, then hold
	# the alert crouch so the silhouette stays small for the next shot.
	en.flinch(1.1)
	en.go_cover()
	_mission_alert("crack", en.global_position, en)
	if not host._shot_close_call:
		host._shot_close_call = true
		host.mission_close += 1


func _mission_alert(kind: String, pos: Vector3, src = null) -> void:
	for en in host.mission_enemies:
		if not is_instance_valid(en) or bool(en.down) or en == src:
			continue
		var d: float = Vector2(en.global_position.x - pos.x, en.global_position.z - pos.z).length()
		var snd: float = d / BulletScript.SOUND_SPEED
		match kind:
			"shot_loud":
				en.stimulus(0.35, 0.6, pos, snd)
				# Already looking around: 25 % chance to spot the flash/dust.
				if float(en.awareness) >= 0.3 and randf() < 0.25:
					en.stimulus(0.5, 1.0, pos, snd + 0.6)
			"shot_muffled":
				en.stimulus(0.12, 0.45, pos, snd)
			"shot_quiet":
				en.stimulus(0.03, 0.2, pos, snd)
			"impact":
				if d <= host.NEAR_LAND_R:
					en.flinch(1.2)
					en.stimulus(1.0, 1.5, host.player.position, 0.0)
				elif d <= 25.0:
					en.stimulus(0.5, 1.0, pos, snd, true)
				elif d <= 60.0:
					en.stimulus(0.2, 0.6, pos, snd, true)
			"hit":
				if d <= 30.0:
					en.stimulus(1.0, 1.5, pos, 0.2)
				elif d <= 110.0:
					en.stimulus(0.45, 0.9, pos, 0.3, true)
				else:
					en.stimulus(0.15, 0.5, pos, snd)
			"crack":
				if d <= 25.0:
					en.stimulus(0.5, 1.0, pos, snd)
			"shout":
				if d <= 40.0:
					en.stimulus(0.8, 1.0, pos, snd)
				elif d <= 130.0:
					en.stimulus(0.3, 0.65, pos, snd)


func _enemy_shot(en) -> void:
	# Return fire from cover. Muzzle flash at the hostile's rifle (0.55 m ball
	# glows ~8-9 px across for 0.13 s at 455 m, a visible wink in the scope),
	# then after dist / 343 m/s the report and a rock-dust puff on the spur
	# beside the shooter. No damage model: this is suppression, not a hit.
	var ep: Vector3 = en.global_position
	var d: float = ep.distance_to(host.player.position)
	var dir: Vector3 = (host.player.position + Vector3(0.0, 1.6, 0.0) - ep).normalized()
	var mz: Vector3 = ep + Vector3(0.0, 1.0, 0.0) + Vector3(dir.x, 0.0, dir.z).normalized() * 0.45
	_fx_ball(mz, 0.55, Color(1.0, 0.82, 0.42), 0.13, 1.8, 0.95, Vector3.ZERO, false, 0.0, 2.5)
	await host.get_tree().create_timer(d / BulletScript.SOUND_SPEED).timeout
	if not host.mission_active or not is_instance_valid(en):
		return
	if host.sfx_enemy_shot != null and not host.test_mode:
		host.sfx_enemy_shot.pitch_scale = randf_range(0.78, 0.86)
		host.sfx_enemy_shot.volume_db = randf_range(-15.0, -11.0)
		host.sfx_enemy_shot.play()
	# Dust kicked up on the rock a metre or two in front of the shooter.
	var pp: Vector3 = host.player.position + Vector3(randf_range(-2.4, 2.4), 0.12, randf_range(-4.4, -0.9))
	_fx_ball(pp, 0.16, Color(0.56, 0.51, 0.45), 0.55, 2.6, 0.40, Vector3(0.0, 0.30, -0.30), false, 0.5, 0.0)
	if host.sfx_impact_rock != null and not host.test_mode:
		host.sfx_impact_rock.pitch_scale = randf_range(0.90, 1.05)
		host.sfx_impact_rock.volume_db = -11.0
		host.sfx_impact_rock.play()


func _apply_target_damage(hit_root: Node3D, pos: Vector3, surface: String, gun_def: Dictionary, vel: Vector3 = Vector3.ZERO) -> void:
	# Real impact geometry via Pierce: cells of the struck plate, its backing
	# plate and the painted rings are deleted inside an irregular torn outline
	# and a wall of raw material is built through the plate thickness, so the
	# backdrop or sky is genuinely visible through the opening. Penetrable
	# plates get a through-hole; armour and concrete get a recessed jagged
	# crater. Radius is exaggerated from the 8 mm bullet so it still reads at
	# 100-800 m (chest ~34 px in the scope) and scales with cuberoot bullet mass.
	if hit_root == null or not is_instance_valid(hit_root):
		return
	var piv: Node3D = hit_root
	if hit_root.has_meta("pivot") and is_instance_valid(hit_root.get_meta("pivot")):
		piv = hit_root.get_meta("pivot")
	var kind: String = str(hit_root.get_meta("kind", "armor"))
	var kdef: Dictionary = host.TARGET_KIND_DEFS.get(kind, host.TARGET_KIND_DEFS["armor"])
	var r: float = 0.080 * pow(maxf(float(gun_def.get("mass_g", 9.7)), 1.0) / 9.7, 1.0 / 3.0)
	# Impact energy matters too: a subsonic round at 320 m/s cuts a visibly
	# tighter hole than the full-power 820 m/s load of the same bullet.
	var spd: float = vel.length()
	if spd > 1.0:
		r *= clampf(spd / 820.0, 0.70, 1.25)
	var lp: Vector3 = piv.to_local(pos)
	var thick: float = float(kdef["thick"])
	var blind: bool = not bool(kdef["penetrable"])
	var depth: float = minf(thick * 0.55, r * 1.1) if blind else 0.0
	var spall: float = 1.55 if surface == "wood" else (1.10 if surface == "steel" else 1.25)
	# Tear direction: the bullet's travel projected into the plate plane (drop,
	# drift); fall back to straight down for a perfectly square shot.
	var dir_ang: float = -PI * 0.5
	if spd > 1.0 and piv.is_inside_tree():
		var lv: Vector3 = piv.global_transform.basis.inverse() * vel
		if Vector2(lv.x, lv.y).length() > spd * 0.01:
			dir_ang = atan2(lv.y, lv.x)
	var cracks: int = 8 if surface == "wood" else 0
	var rows: int = 4 if surface == "wood" else 2
	# Wood splinters into deep lobes; steel tears almost round, concrete chips
	# in between.
	var jag: float = 1.45 if surface == "wood" else (0.6 if surface == "steel" else 0.9)
	# Spread over frames (one part per frame, front-most first): rebuilding the
	# whole target inside the impact frame froze the game on every hit.
	var cut: int = Pierce.add_hit_spread(piv, lp, r, blind, depth, spall, dir_ang, cracks, rows, jag)
	# Loose splinters still hinged on the rim: the hole itself is geometry, but
	# torn strips hanging off the edge sell the break at close range.
	if cut > 0 and surface == "wood":
		var pale2 := _flat_mat(Color(0.92, 0.81, 0.60), 0.88, 0.0)
		var shade2 := _flat_mat(Color(0.27, 0.19, 0.11), 0.92, 0.0)
		var c0 := Vector3(lp.x, lp.y, 0.02 + thick * 0.5)
		for i in 6:
			var a3: float = TAU * float(i) / 6.0 + randf_range(-0.35, 0.35)
			var col := pale2 if i % 2 == 0 else shade2
			_petal(piv, c0, r * randf_range(1.15, 1.45), a3, r * randf_range(0.55, 1.15), r * randf_range(0.14, 0.26), randf_range(0.15, 0.8), col, 0.0)


func _flat_mat(color: Color, roughness: float = 0.92, metallic: float = 0.0) -> StandardMaterial3D:
	# Flat mark material: double-sided because petals tilt and the jagged discs
	# are single fans with no back faces.
	var m = host._mat(color, roughness, metallic)
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


func _petal(piv: Node3D, center: Vector3, hinge: float, ang: float, length: float, width: float, tilt: float, mat: Material, z: float) -> void:
	# Tapered splinter (triangular prism, apex outward) hinged at radius `hinge`
	# on the hole rim and bent out toward +Z by `tilt` (rad), pointing along
	# `ang` in the plate plane. Tapered instead of a strip so it reads as a
	# torn wood shard rather than a cut plank.
	var mesh := PrismMesh.new()
	mesh.size = Vector3(width, length, 0.006)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	var b := Basis(Vector3(sin(ang), -cos(ang), 0.0), tilt) * Basis(Vector3(0, 0, 1), ang - PI * 0.5)
	var dir := Vector3(cos(ang), sin(ang), 0.0)
	mi.transform = Transform3D(b, center + dir * (hinge + length * 0.5 * cos(tilt)) + Vector3(0, 0, z + length * 0.5 * sin(tilt)))
	piv.add_child(mi)
