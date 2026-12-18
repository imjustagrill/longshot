extends RefCounted
## Short-lived visual FX helpers extracted from main.gd (issue #9): blood
## bursts, impact bursts (CPUParticles3D dust/clods/sparks + a flash light),
## shoulder muzzle smoke and the muzzle flash timer. Every helper takes the
## main node as `host` (untyped so member state stays owned by main.gd) and
## reads/writes host.cam, host.impact_fx, host.flash_root, host.flash_light and
## host._flash_t directly.

# Impact particles are CPUParticles3D with plain unshaded materials and a
# code-generated soft-dot texture: no Decal, no GPU-only features, so the web
# (Compatibility) build draws the same bursts as the desktop one. The
# resources are shared by every burst and built once on first use.
static var _mat_puff: StandardMaterial3D
static var _mat_chip: StandardMaterial3D
static var _mat_spark: StandardMaterial3D
static var _mesh_quad: QuadMesh
static var _mesh_chunk: BoxMesh

# Per-surface dust/chip colours and particle counts (<= 24 per surface: the
# dust puff and the chip burst together). Steel is handled separately because
# it gets sparks and a flash light instead of dust.
const IMPACT_PRESETS := {
	"dirt":  {"dust": Color(0.60, 0.53, 0.40), "chip": Color(0.43, 0.35, 0.25), "dust_n": 16, "chip_n": 6},
	"rock":  {"dust": Color(0.68, 0.67, 0.63), "chip": Color(0.50, 0.49, 0.45), "dust_n": 16, "chip_n": 8},
	"wood":  {"dust": Color(0.66, 0.52, 0.32), "chip": Color(0.54, 0.40, 0.22), "dust_n": 14, "chip_n": 8},
	"glass": {"dust": Color(0.80, 0.86, 0.88), "chip": Color(0.86, 0.94, 0.97), "dust_n": 10, "chip_n": 10},
	"water": {"dust": Color(0.72, 0.80, 0.84), "chip": Color(0.82, 0.89, 0.93), "dust_n": 14, "chip_n": 6},
}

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


static func _soft_dot() -> GradientTexture2D:
	# Soft round falloff generated in code (no imported texture, no licence
	# question): opaque centre fading to clear at the rim, so billboarded
	# quads read as dust puffs / spark glints instead of hard squares.
	var g := Gradient.new()
	g.set_color(0, Color(1.0, 1.0, 1.0, 1.0))
	g.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	g.add_point(0.5, Color(1.0, 1.0, 1.0, 0.55))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.width = 32
	t.height = 32
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	return t


static func _puff_material() -> StandardMaterial3D:
	if _mat_puff == null:
		_mat_puff = StandardMaterial3D.new()
		_mat_puff.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mat_puff.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_mat_puff.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		_mat_puff.billboard_keep_scale = true
		_mat_puff.vertex_color_use_as_albedo = true
		_mat_puff.albedo_texture = _soft_dot()
		_mat_puff.cull_mode = BaseMaterial3D.CULL_DISABLED
		_mat_puff.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	return _mat_puff


static func _chip_material() -> StandardMaterial3D:
	if _mat_chip == null:
		_mat_chip = StandardMaterial3D.new()
		_mat_chip.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mat_chip.vertex_color_use_as_albedo = true
	return _mat_chip


static func _spark_material() -> StandardMaterial3D:
	if _mat_spark == null:
		_mat_spark = StandardMaterial3D.new()
		_mat_spark.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mat_spark.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_mat_spark.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_mat_spark.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		_mat_spark.billboard_keep_scale = true
		_mat_spark.vertex_color_use_as_albedo = true
		_mat_spark.albedo_texture = _soft_dot()
		_mat_spark.cull_mode = BaseMaterial3D.CULL_DISABLED
		_mat_spark.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	return _mat_spark


static func _quad_mesh() -> QuadMesh:
	if _mesh_quad == null:
		_mesh_quad = QuadMesh.new()
		_mesh_quad.size = Vector2(1.0, 1.0)
	return _mesh_quad


static func _chunk_mesh() -> BoxMesh:
	if _mesh_chunk == null:
		_mesh_chunk = BoxMesh.new()
		# Slightly irregular box so a tumbling clod does not read as a cube.
		_mesh_chunk.size = Vector3(0.7, 0.5, 0.9)
	return _mesh_chunk


static func _puff(root: Node3D, amount: int, life: float, col: Color, dir: Vector3, vs: float, vsp: float) -> void:
	# Short dust cloud: soft billboards that start compact, grow while they
	# fade and drift up slightly instead of falling like a clod.
	var p := CPUParticles3D.new()
	p.mesh = _quad_mesh()
	p.material_override = _puff_material()
	p.amount = amount
	p.lifetime = life
	p.one_shot = true
	p.explosiveness = 0.88
	p.randomness = 0.45
	p.local_coords = false
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.05 * vs
	p.direction = dir
	p.spread = 62.0
	p.gravity = Vector3(0.0, 0.35, 0.0)
	p.initial_velocity_min = 0.45 * vsp
	p.initial_velocity_max = 1.5 * vsp
	p.damping_min = 1.8
	p.damping_max = 3.0
	p.scale_amount_min = 0.10 * vs
	p.scale_amount_max = 0.21 * vs
	var grow := Curve.new()
	grow.add_point(Vector2(0.0, 0.55))
	grow.add_point(Vector2(1.0, 1.35))
	p.scale_amount_curve = grow
	p.color = col
	var fade := Gradient.new()
	fade.set_color(0, Color(1.0, 1.0, 1.0, 0.72))
	fade.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	fade.add_point(0.35, Color(1.0, 1.0, 1.0, 0.62))
	p.color_ramp = fade
	p.angle_min = 0.0
	p.angle_max = 360.0
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(p)
	p.emitting = true


static func _chips(root: Node3D, amount: int, life: float, col: Color, dir: Vector3, vs: float, vsp: float) -> void:
	# A few solid clods / rock chips / splinters thrown out along the surface
	# normal, tumbling under real gravity.
	var p := CPUParticles3D.new()
	p.mesh = _chunk_mesh()
	p.material_override = _chip_material()
	p.amount = amount
	p.lifetime = life
	p.one_shot = true
	p.explosiveness = 0.95
	p.randomness = 0.5
	p.local_coords = false
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.03 * vs
	p.direction = dir
	p.spread = 58.0
	p.gravity = Vector3(0.0, -9.8, 0.0)
	p.initial_velocity_min = 1.0 * vsp
	p.initial_velocity_max = 3.0 * vsp
	p.damping_min = 0.2
	p.damping_max = 0.6
	p.scale_amount_min = 0.028 * vs
	p.scale_amount_max = 0.055 * vs
	p.angle_min = 0.0
	p.angle_max = 360.0
	p.angular_velocity_min = -420.0
	p.angular_velocity_max = 420.0
	p.color = col
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(p)
	p.emitting = true


static func _sparks(root: Node3D, amount: int, life: float, vs: float, vsp: float, dir: Vector3) -> void:
	# Additive glow dots thrown mostly along the surface normal: white-hot,
	# cooling to orange and shrinking as they fly.
	var p := CPUParticles3D.new()
	p.mesh = _quad_mesh()
	p.material_override = _spark_material()
	p.amount = amount
	p.lifetime = life
	p.one_shot = true
	p.explosiveness = 0.95
	p.randomness = 0.5
	p.local_coords = false
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.04 * vs
	p.direction = dir
	p.spread = 78.0
	p.gravity = Vector3(0.0, -9.8 * 0.55, 0.0)
	p.initial_velocity_min = 2.5 * vsp
	p.initial_velocity_max = 8.0 * vsp
	p.damping_min = 1.0
	p.damping_max = 3.0
	p.scale_amount_min = 0.016 * vs
	p.scale_amount_max = 0.032 * vs
	var shrink := Curve.new()
	shrink.add_point(Vector2(0.0, 1.0))
	shrink.add_point(Vector2(1.0, 0.35))
	p.scale_amount_curve = shrink
	p.color = Color(1.0, 1.0, 1.0)
	var cool := Gradient.new()
	cool.set_color(0, Color(1.0, 0.96, 0.74, 1.0))
	cool.set_color(1, Color(0.90, 0.30, 0.06, 0.0))
	cool.add_point(0.35, Color(1.0, 0.74, 0.30, 0.9))
	p.color_ramp = cool
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(p)
	p.emitting = true


static func spawn_marker(host, pos: Vector3, surface: String = "steel", normal: Vector3 = Vector3.UP) -> void:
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
	var n: Vector3 = normal.normalized() if normal.length_squared() > 1e-6 else Vector3.UP
	# One root at the exact hit point owns the emitters (and the flash light);
	# update_impacts() frees the whole tree after the longest particle dies, so
	# a burst never outlives its own effect.
	var root := Node3D.new()
	host.add_child(root)
	root.global_position = pos
	if surface == "steel" or surface == "metal":
		# White-hot pop for the first frames, then a bright spark burst and a
		# brief flash light that lights the plate and the ground around it.
		fx_ball(host, pos, 0.045 * vs, Color(1.0, 0.88, 0.50), 0.16, 3.6, 0.85, Vector3.ZERO, false, 0.0, 3.5)
		_sparks(root, 20, 0.55, vs, vsp, n)
		var light := OmniLight3D.new()
		light.light_color = Color(1.0, 0.82, 0.52)
		light.light_energy = 4.0
		light.omni_range = 7.0 * clampf(vs, 1.0, 3.0)
		# Sit the flash just off the plate along the normal so the struck face
		# itself is lit instead of the light being buried in the geometry.
		light.position = n * 0.05 * minf(vs, 4.0)
		light.shadow_enabled = false
		root.add_child(light)
		host.impact_fx.append({"node": root, "age": 0.0, "life": 0.68, "light": light, "light_life": 0.18, "energy": 4.0})
		return
	# Dirt/rock/wood use real-world size instead of range/10: at 400 m that
	# made vs = 40, a 3.2 m ball growing 4.2x into a ~13 m artillery-sized
	# cloud (user report), and the scope's zoom already magnifies the strike.
	# Cap 3 = a ~1 m plume, still ~4 % of a 10x scope's view at 400 m.
	vs = minf(vs, 3.0)
	vsp = minf(vsp, 1.5)
	var preset: Dictionary = IMPACT_PRESETS.get(surface, IMPACT_PRESETS["dirt"])
	# White-hot flash first (a few frames), then a dust puff along the surface
	# normal and a handful of dirt clods / rock chips kicked up under gravity.
	fx_ball(host, pos, 0.035 * vs, Color(1.0, 0.95, 0.80), 0.12, 3.0, 0.80, Vector3.ZERO, false, 0.0, 2.6)
	_puff(root, int(preset["dust_n"]), 0.62, preset["dust"], n, vs, vsp)
	_chips(root, int(preset["chip_n"]), 0.58, preset["chip"], (n + Vector3.UP * 0.55).normalized(), vs, vsp)
	host.impact_fx.append({"node": root, "age": 0.0, "life": 0.74})


static func update_impacts(host, delta: float) -> void:
	var keep_fx: Array = []
	for fx in host.impact_fx:
		var node: Node3D = fx["node"]
		if not is_instance_valid(node):
			continue
		var age: float = float(fx["age"]) + delta
		fx["age"] = age
		var life: float = float(fx["life"])
		if age >= life:
			node.queue_free()
			continue
		if fx.has("light"):
			# Metal-hit flash: fade the light to zero well before the sparks
			# die; the burst root frees it together with the emitters.
			if is_instance_valid(fx["light"]):
				var lk: float = clampf(1.0 - age / float(fx["light_life"]), 0.0, 1.0)
				fx["light"].light_energy = float(fx["energy"]) * lk * lk
			keep_fx.append(fx)
			continue
		if not fx.has("mat"):
			# CPUParticles3D bursts animate themselves; only the lifetime of
			# the burst root is tracked here.
			keep_fx.append(fx)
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
