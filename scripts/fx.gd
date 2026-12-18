extends RefCounted
## Short-lived visual FX helpers extracted from main.gd (issue #9): blood
## bursts, impact puffs/sparks/markers, shoulder muzzle smoke and the muzzle
## flash timer. Every helper takes the main node as `host` (untyped so member
## state stays owned by main.gd) and reads/writes host.cam, host.impact_fx,
## host.flash_root, host.flash_light and host._flash_t directly.

static func fx_ball(host, pos: Vector3, radius: float, col: Color, life: float, grow: float, alpha: float, vel: Vector3, grav: bool, gs: float, glow: float) -> void:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 8
	mesh.rings = 4
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(col.r, col.g, col.b, alpha)
	if glow > 0.0:
		mat.emission_enabled = true
		mat.emission = col
		mat.emission_energy_multiplier = glow
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	host.add_child(mi)
	host.impact_fx.append({
		"node": mi, "mat": mat, "vel": vel, "age": 0.0, "life": life,
		"grow": grow, "alpha": alpha, "grav": grav, "gs": gs,
	})


static func spawn_blood(host, pos: Vector3, killed: bool) -> void:
	# Code-built blood (no imported art): three overlapping mist puffs with
	# staggered growth (a single unshaded sphere read as a solid red ball in
	# the chase cam), a darker core, then a cone of droplets thrown along the
	# bullet's path and up under real gravity. dir = shooter -> wound, so the
	# spray leaves away from the player. Radii are ~5x life size: 1 m at 455 m
	# is only ~15 px in the scope, so a 5 cm drop would be sub-pixel.
	var dir: Vector3 = (pos - host.cam.global_position).normalized()
	var right: Vector3 = dir.cross(Vector3.UP)
	if right.length() < 0.01:
		right = Vector3.RIGHT
	right = right.normalized()
	var upv: Vector3 = right.cross(dir).normalized()
	var t_big: float = 0.62 if killed else 0.48
	fx_ball(host, pos, 0.24, Color(0.520, 0.050, 0.040), t_big, 4.0, 0.34, dir * 0.30 + Vector3(0.0, 0.16, 0.0), false, 0.0, 0.0)
	for i in 3:
		var off: Vector3 = right * randf_range(-0.14, 0.14) + upv * randf_range(-0.10, 0.22) + dir * randf_range(0.0, 0.16)
		fx_ball(host, pos + off, randf_range(0.15, 0.21), Color(0.400, 0.032, 0.026), t_big * randf_range(0.75, 1.0), 3.4, 0.36, dir * 0.45 + Vector3(0.0, 0.22, 0.0), false, 0.0, 0.0)
	fx_ball(host, pos, 0.10, Color(0.300, 0.020, 0.018), 0.22, 1.8, 0.70, dir * 0.4, false, 0.0, 0.0)
	var n := 20 if killed else 14
	for i in n:
		var spread := Vector3(randf_range(-1.0, 1.0), randf_range(0.0, 1.1), randf_range(-1.0, 1.0))
		var v: Vector3 = dir * randf_range(1.0, 4.0) + spread * randf_range(0.6, 2.0) + Vector3(0.0, randf_range(0.3, 1.7), 0.0)
		fx_ball(host, pos + dir * 0.05, randf_range(0.045, 0.085), Color(0.44, 0.030, 0.024), randf_range(0.60, 1.05), 0.5, 0.92, v, true, 1.0, 0.0)


static func spawn_marker(host, pos: Vector3, surface: String = "steel") -> void:
	# Impact burst. Authored at a ~2 m viewing scale; everything is multiplied
	# by range/2 (clamped) so the flash, sparks and dust keep the same angular
	# size in the scope at 100 m or 800 m instead of shrinking to sub-pixel.
	# Before this a 4.5 cm flash at 100 m was 0.5 px: a plate hit looked like
	# nothing had happened.
	# Use the camera actually rendering (the chase cam at close range), not
	# host.cam, which stays at the shooter 100+ m away and would inflate the
	# burst until it fills the whole screen.
	var vcam: Camera3D = host.get_viewport().get_camera_3d()
	var dist: float = pos.distance_to(vcam.global_position) if vcam != null else 100.0
	# Range/10 for sizes keeps the burst ~0.8 % of the view radius whether seen
	# through the scope at 100 m or the chase cam at 2 m; speeds use a gentler
	# range/60 so sparks and chips do not streak across the whole scope.
	var vs: float = clampf(dist / 10.0, 1.0, 400.0)
	var vsp: float = clampf(dist / 60.0, 0.35, 8.0)
	if surface == "steel":
		fx_ball(host, pos, 0.045 * vs, Color(1.0, 0.88, 0.50), 0.16, 3.6, 0.85, Vector3.ZERO, false, 0.0, 3.5)
		for i in 16:
			var d := Vector3(randf_range(-1.0, 1.0), randf_range(0.0, 1.5), randf_range(-1.0, 1.0)).normalized()
			fx_ball(host, pos, 0.012 * vs, Color(1.0, 0.76, 0.32), randf_range(0.28, 0.55), 0.55, 1.0, d * randf_range(2.5, 7.5) * vsp, true, 0.55, 3.0)
	else:
		# Dirt/rock/wood use real-world size instead of range/10: at 400 m that
		# made vs = 40, a 3.2 m ball growing 4.2x into a ~13 m artillery-sized
		# cloud (user report), and the scope's zoom already magnifies the strike.
		# Cap 3 = a ~1 m plume, still ~4 % of a 10x scope's view at 400 m.
		vs = minf(vs, 3.0)
		vsp = minf(vsp, 1.5)
		var dust := Color(0.60, 0.53, 0.40)
		var chip := Color(0.46, 0.40, 0.30)
		if surface == "wood":
			dust = Color(0.66, 0.52, 0.32)
			chip = Color(0.58, 0.42, 0.24)
		elif surface == "rock":
			dust = Color(0.68, 0.67, 0.63)
			chip = Color(0.52, 0.51, 0.47)
		# White-hot flash first (a few frames), then a billowing dust/splinter
		# cloud with a darker core so the strike reads at a glance from scope or
		# eye, not just as loose chips.
		fx_ball(host, pos, 0.035 * vs, Color(1.0, 0.95, 0.80), 0.12, 3.0, 0.80, Vector3.ZERO, false, 0.0, 2.6)
		fx_ball(host, pos, 0.080 * vs, dust, 0.36, 4.2, 0.72, Vector3.ZERO, false, 0.0, 0.0)
		fx_ball(host, pos, 0.050 * vs, dust.darkened(0.35), 0.26, 3.2, 0.70, Vector3(0, 0.25 * vsp, 0), false, 0.0, 0.0)
		for i in 3:
			var off := Vector3(randf_range(-0.04, 0.04), randf_range(-0.02, 0.06), randf_range(-0.04, 0.04)) * vs
			fx_ball(host, pos + off, randf_range(0.04, 0.06) * vs, dust, randf_range(0.28, 0.42), 3.8, 0.60, Vector3(randf_range(-0.4, 0.4), randf_range(0.2, 0.6), randf_range(-0.4, 0.4)) * vsp, false, 0.0, 0.0)
		for i in 14:
			var d := Vector3(randf_range(-1.0, 1.0), randf_range(0.1, 1.4), randf_range(-1.0, 1.0)).normalized()
			fx_ball(host, pos, 0.024 * vs, chip, randf_range(0.45, 0.80), 2.3, 0.50, d * randf_range(0.8, 2.4) * vsp, true, 0.18, 0.0)


static func update_impacts(host, delta: float) -> void:
	var keep_fx: Array = []
	for fx in host.impact_fx:
		var node: MeshInstance3D = fx["node"]
		if not is_instance_valid(node):
			continue
		var age: float = float(fx["age"]) + delta
		fx["age"] = age
		var life: float = float(fx["life"])
		if age >= life:
			node.queue_free()
			continue
		var k: float = age / life
		var vel: Vector3 = fx["vel"]
		if bool(fx["grav"]):
			vel.y -= 9.8 * float(fx["gs"]) * delta
			vel *= maxf(0.0, 1.0 - 1.7 * delta)
		fx["vel"] = vel
		node.position += vel * delta
		node.scale = Vector3.ONE * lerpf(1.0, float(fx["grow"]), k)
		var mat: StandardMaterial3D = fx["mat"]
		var col := mat.albedo_color
		col.a = lerpf(float(fx["alpha"]), 0.0, k * k)
		mat.albedo_color = col
		keep_fx.append(fx)
	host.impact_fx = keep_fx


static func muzzle_smoke(host, mz: Vector3, fwd: Vector3, up: Vector3, right: Vector3) -> void:
	# Muzzle smoke in the world when firing from the shoulder (the scope
	# view has no visible muzzle).
	fx_ball(host, mz, 0.022, Color(0.68, 0.66, 0.62), 0.26, 3.6, 0.22, fwd * 1.4 + up * 0.35 + right * randf_range(-0.25, 0.25), false, 0.0, 0.0)
	fx_ball(host, mz + fwd * 0.06, 0.016, Color(0.56, 0.55, 0.53), 0.20, 3.0, 0.16, fwd * 2.0 + up * 0.22, false, 0.0, 0.0)


static func update_muzzle_flash(host, delta: float) -> void:
	if host._flash_t > 0.0:
		host._flash_t = maxf(0.0, host._flash_t - delta)
	var fk: float = clampf(host._flash_t / 0.06, 0.0, 1.0)
	if host.flash_root != null:
		host.flash_root.visible = fk > 0.0
		if fk > 0.0:
			host.flash_root.scale = host.flash_root.scale.lerp(Vector3.ONE * (0.80 + 0.35 * fk), 0.5)
	if host.flash_light != null:
		host.flash_light.light_energy = 3.2 * fk * fk
