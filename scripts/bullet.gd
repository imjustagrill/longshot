extends Node3D

## A single simulated round. It is not a hitscan: velocity is integrated every
## sub-step with gravity and quadratic drag relative to the wind, and the
## segment travelled each sub-step is ray-cast so fast rounds cannot tunnel
## through a target.

const Ballistics := preload("res://scripts/ballistics.gd")
const Wind := preload("res://scripts/wind.gd")
const Impact := preload("res://scripts/impact.gd")

signal struck(result: Dictionary)
signal expired
# A watched soldier whose chest the round passed within radius r of, without
# striking them. main.gd fills `watchers` per shot (mission only).
signal near_miss(enemy: Object, pos: Vector3, dist: float)

const SUBSTEP := 1.0 / 240.0
# A real 7.62 mm bullet is ~30 mm long; at chase-camera distance that would be
# ~10 px. The mesh is drawn ~16x larger (0.50 m) so the projectile reads as a
# bullet on screen, while the tracer is only a short, faint trail.
const BULLET_LEN := 0.50
const BULLET_R := 0.048
const OGIVE_START := 0.30
const TIP_SEAM_U := 0.55
const TRACER_LEN := 1.8
# Supersonic vapor cone. A real round at 820 m/s is Mach 2.4; the shock wave
# off the nose is a cone with half-angle asin(1/M), which the condensed water
# vapour makes visible as a white shell trailing behind the bullet. SOUND_SPEED
# is the only new constant: the cone's opening is derived from the round's
# actual speed each step, so it widens as drag slows the bullet toward Mach 1.
const SOUND_SPEED := 343.0
# Sizing: the first pass used a 1.35 m shell, which filled the chase frame
# like a glass pyramid and buried the bullet; 0.55 m at 0.42 alpha then read as
# barely a hazy speck. 0.62 m with a 0.19 m base radius (~4x the bullet radius)
# at 1.7 m camera distance is ~4/5 of the frame width instead of running off
# the corner.
const CONE_LEN := 0.62
# v2 (user screenshot 2026-12-18): the rim-weighted white shell read as a
# solid glass funnel with a hard bright outline. A real shock cone is mostly a
# refraction ripple with faint condensation wisps, so the shell now bends the
# scene behind it (screen texture), fades out at the silhouette line instead
# of peaking there, fades at both ends, and adds only a thin streaky haze.
const CONE_SHADER := """shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;
uniform float cone_alpha = 0.0;
uniform float cone_len = 0.62;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
varying float v_t;
varying vec3 v_lp;
void vertex() {
	// CylinderMesh is centred on its origin: +height/2 is the nose end.
	v_t = clamp(VERTEX.y / cone_len + 0.5, 0.0, 1.0);
	v_lp = VERTEX;
}
void fragment() {
	vec3 n = normalize(NORMAL);
	float edge = 1.0 - abs(dot(n, normalize(VIEW)));
	// Soft shell: strongest just inside the silhouette, zero on it.
	float shell = smoothstep(0.10, 0.70, edge) * (1.0 - smoothstep(0.86, 1.0, edge));
	// Fade in behind the nose and out well before the trailing base.
	float along = smoothstep(0.0, 0.75, v_t) * (1.0 - smoothstep(0.94, 1.0, v_t));
	float k = cone_alpha * shell * along;
	// Streaks swept back along the cone, scrolling so the haze shimmers.
	float ang = atan(v_lp.z, v_lp.x);
	float wisp = 0.5 + 0.5 * sin(ang * 7.0 + v_t * 16.0 - TIME * 24.0) * sin(ang * 3.0 - TIME * 8.0 + v_t * 5.0);
	vec3 bg = textureLod(screen_tex, SCREEN_UV + n.xy * 0.022 * k, 0.0).rgb;
	ALBEDO = mix(bg, vec3(0.93, 0.95, 1.0), 0.30 * wisp * k);
	ALPHA = clamp(k * 1.7, 0.0, 1.0);
}
"""

var velocity := Vector3.ZERO
var wind := Vector3.ZERO
# Dynamic-wind clock snapshot; < 0 keeps the fixed vector (self-test).
var wind_time := -1.0
# Per-round drag coefficient, set by setup(); defaults to the frozen 7.62 value.
var drag_k: float = Ballistics.DRAG_K
var launch_dir := Vector3.FORWARD
var start_pos := Vector3.ZERO
var flight_time := 0.0
var alive := true
var max_life := 4.0
var _tracer: MeshInstance3D
var _body: MeshInstance3D
var _cone: MeshInstance3D
var _cone_mat: ShaderMaterial
var _chase := false
# Unspent frame time. Every step is exactly SUBSTEP long, so the trajectory
# does not depend on frame rate or the slow-motion scale.
var _accum := 0.0
# [{"enemy": Node3D, "r": float, "hit": bool}] — one entry per hostile.
var watchers: Array = []
# Ricochets so far (Impact.MAX_RICOCHETS caps it; a third skip is noise).
var ricochet_count := 0


func setup(origin: Vector3, dir: Vector3, speed: float, wind_vec: Vector3, time_snapshot: float = -1.0, drag: float = -1.0) -> void:
	global_position = origin
	start_pos = origin
	launch_dir = dir.normalized()
	velocity = launch_dir * speed
	wind = wind_vec
	wind_time = time_snapshot
	if drag > 0.0:
		drag_k = drag
	_body = MeshInstance3D.new()
	_body.mesh = _make_jacket_mesh()
	_body.material_override = _bullet_material(Color(0.86, 0.58, 0.30), Color(0.30, 0.16, 0.06), 0.45)
	_body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_body)

	# Exposed lead nose (two-tone match/soft-point look) so the point reads
	# clearly instead of blending into the copper jacket at distance.
	var tip := MeshInstance3D.new()
	tip.mesh = _make_tip_mesh()
	tip.material_override = _bullet_material(Color(0.50, 0.52, 0.57), Color(0.12, 0.13, 0.16), 0.30)
	tip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_body.add_child(tip)

	# Cannelure / crimp grooves and base rings break up the smooth lathe
	# surface; a plain smooth cylinder was reading as a featureless disc.
	_add_band(_body, 0.112, 0.012, 0.0492)
	_add_band(_body, 0.158, 0.005, 0.0490)
	_add_base_detail(_body)

	_tracer = MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.012
	mesh.bottom_radius = 0.004
	mesh.height = TRACER_LEN
	mesh.radial_segments = 6
	mesh.rings = 1
	_tracer.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1.0, 0.74, 0.36, 0.34)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.62, 0.18)
	mat.emission_energy_multiplier = 1.6
	_tracer.material_override = mat
	_tracer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_tracer)

	# Vapor-cone shell, apex just behind the bullet nose. Invisible until the
	# chase camera calls set_chase_mode(true); the cone would flash across the
	# scope on a scoped shot because the round spawns at the camera.
	_cone = MeshInstance3D.new()
	var cone_mesh := CylinderMesh.new()
	cone_mesh.top_radius = 0.004
	cone_mesh.bottom_radius = 0.10
	cone_mesh.height = CONE_LEN
	cone_mesh.radial_segments = 36
	cone_mesh.rings = 1
	cone_mesh.cap_top = false
	cone_mesh.cap_bottom = false
	_cone.mesh = cone_mesh
	var csh := Shader.new()
	csh.code = CONE_SHADER
	_cone_mat = ShaderMaterial.new()
	_cone_mat.shader = csh
	_cone_mat.set_shader_parameter("cone_len", CONE_LEN)
	_cone_mat.set_shader_parameter("cone_alpha", 0.0)
	_cone.material_override = _cone_mat
	_cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_cone.position = Vector3(0.0, BULLET_LEN - 0.06 - CONE_LEN * 0.5, 0.0)
	_cone.visible = false
	# Parented to the body, not the root: _body is what carries the velocity
	# quaternion every step (the root stays unrotated), and the first pass on
	# the root left the cone standing upright above the bullet.
	_body.add_child(_cone)
	_update_tracer()



func _bullet_material(albedo: Color, emission: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = albedo
	# Low metallic + mid roughness: without an environment map a high-metallic
	# material renders nearly black on the shaded side in Compatibility mode.
	m.metallic = 0.15
	m.roughness = 0.50
	m.emission_enabled = true
	m.emission = emission
	m.emission_energy_multiplier = energy
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


func _ogive_radius(u: float) -> float:
	# Spitzer ogive: a tangent sqrt(1-u^2) ogive has a vertical tangent at the
	# tip and rendered as a blunt capsule; (1-u^1.65) keeps a visible point.
	return BULLET_R * (1.0 - pow(u, 1.65))


func _make_jacket_mesh() -> ArrayMesh:
	# Lathe profile: boat-tail base, cylindrical bearing surface, spitzer
	# ogive ending at the lead-tip seam. Entries are Vector2(radius, height);
	# local +Y is the direction of travel.
	var profile: Array[Vector2] = [
		Vector2(0.030, 0.000),
		Vector2(0.040, 0.020),
		Vector2(0.046, 0.045),
		Vector2(BULLET_R, 0.060),
		Vector2(BULLET_R, OGIVE_START),
	]
	for u in [0.10, 0.22, 0.34, 0.44, TIP_SEAM_U]:
		var uu: float = u
		profile.append(Vector2(_ogive_radius(uu), OGIVE_START + uu * (BULLET_LEN - OGIVE_START)))
	return _lathe_mesh(profile, 24, true, false)


func _make_tip_mesh() -> ArrayMesh:
	var seam_y: float = OGIVE_START + TIP_SEAM_U * (BULLET_LEN - OGIVE_START)
	var profile: Array[Vector2] = [Vector2(_ogive_radius(TIP_SEAM_U), seam_y)]
	for u in [0.65, 0.75, 0.84, 0.91, 0.96, 0.99, 1.0]:
		var uu: float = u
		profile.append(Vector2(maxf(_ogive_radius(uu), 0.0008), OGIVE_START + uu * (BULLET_LEN - OGIVE_START)))
	return _lathe_mesh(profile, 24, false, true)


func _lathe_mesh(profile: Array[Vector2], sides: int, cap_start: bool, cap_end: bool) -> ArrayMesh:
	var rings: Array = []
	for i in profile.size():
		var p: Vector2 = profile[i]
		var p0: Vector2 = profile[maxi(i - 1, 0)]
		var p1: Vector2 = profile[mini(i + 1, profile.size() - 1)]
		var dr: float = p1.x - p0.x
		var dy: float = p1.y - p0.y
		var nl: float = maxf(0.0001, sqrt(dr * dr + dy * dy))
		rings.append({"r": p.x, "y": p.y, "nr": dy / nl, "ny": -dr / nl})

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(rings.size() - 1):
		var a: Dictionary = rings[i]
		var c: Dictionary = rings[i + 1]
		for j in sides:
			var t0: float = TAU * float(j) / float(sides)
			var t1: float = TAU * float(j + 1) / float(sides)
			var c0: float = cos(t0)
			var s0: float = sin(t0)
			var c1: float = cos(t1)
			var s1: float = sin(t1)
			var a0 := Vector3(float(a.r) * c0, float(a.y), float(a.r) * s0)
			var a1 := Vector3(float(a.r) * c1, float(a.y), float(a.r) * s1)
			var b0 := Vector3(float(c.r) * c0, float(c.y), float(c.r) * s0)
			var b1 := Vector3(float(c.r) * c1, float(c.y), float(c.r) * s1)
			var na0 := Vector3(float(a.nr) * c0, float(a.ny), float(a.nr) * s0)
			var na1 := Vector3(float(a.nr) * c1, float(a.ny), float(a.nr) * s1)
			var nb0 := Vector3(float(c.nr) * c0, float(c.ny), float(c.nr) * s0)
			var nb1 := Vector3(float(c.nr) * c1, float(c.ny), float(c.nr) * s1)
			st.set_normal(na0)
			st.add_vertex(a0)
			st.set_normal(nb0)
			st.add_vertex(b0)
			st.set_normal(na1)
			st.add_vertex(a1)
			st.set_normal(na1)
			st.add_vertex(a1)
			st.set_normal(nb0)
			st.add_vertex(b0)
			st.set_normal(nb1)
			st.add_vertex(b1)
	if cap_start:
		var y0: float = profile[0].y
		var r0: float = profile[0].x
		for j in sides:
			var t0: float = TAU * float(j) / float(sides)
			var t1: float = TAU * float(j + 1) / float(sides)
			var p0 := Vector3(r0 * cos(t0), y0, r0 * sin(t0))
			var p1 := Vector3(r0 * cos(t1), y0, r0 * sin(t1))
			st.set_normal(Vector3(0, -1, 0))
			st.add_vertex(Vector3(0, y0, 0))
			st.set_normal(Vector3(0, -1, 0))
			st.add_vertex(p1)
			st.set_normal(Vector3(0, -1, 0))
			st.add_vertex(p0)
	if cap_end:
		var y1: float = profile[profile.size() - 1].y
		var r1: float = profile[profile.size() - 1].x
		for j in sides:
			var t0: float = TAU * float(j) / float(sides)
			var t1: float = TAU * float(j + 1) / float(sides)
			var p0 := Vector3(r1 * cos(t0), y1, r1 * sin(t0))
			var p1 := Vector3(r1 * cos(t1), y1, r1 * sin(t1))
			st.set_normal(Vector3(0, 1, 0))
			st.add_vertex(Vector3(0, y1, 0))
			st.set_normal(Vector3(0, 1, 0))
			st.add_vertex(p0)
			st.set_normal(Vector3(0, 1, 0))
			st.add_vertex(p1)
	return st.commit()


func _add_band(parent: Node3D, y: float, height: float, radius: float) -> void:
	var band := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	cm.radial_segments = 24
	cm.rings = 1
	band.mesh = cm
	band.position = Vector3(0, y, 0)
	band.material_override = _bullet_material(Color(0.16, 0.10, 0.05), Color(0.04, 0.025, 0.01), 0.10)
	band.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(band)


func _add_base_detail(parent: Node3D) -> void:
	# Concentric rings and a small centre mark on the base cap; the chase view
	# often sees the back of the round and a flat disc read as a plain circle.
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.017
	tm.outer_radius = 0.024
	tm.rings = 32
	tm.ring_segments = 8
	ring.mesh = tm
	ring.position = Vector3(0, 0.0008, 0)
	ring.material_override = _bullet_material(Color(0.18, 0.11, 0.06), Color(0.05, 0.03, 0.01), 0.10)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(ring)

	var dimple := MeshInstance3D.new()
	var dm := CylinderMesh.new()
	dm.top_radius = 0.007
	dm.bottom_radius = 0.007
	dm.height = 0.0012
	dm.radial_segments = 20
	dm.rings = 1
	dimple.mesh = dm
	dimple.position = Vector3(0, 0.0006, 0)
	dimple.material_override = _bullet_material(Color(0.12, 0.07, 0.04), Color(0.02, 0.01, 0.0), 0.05)
	dimple.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(dimple)


func set_chase_mode(on: bool) -> void:
	# In the chase camera show the clean bullet model and hide the trail; the
	# trail returns in the hip view.
	_chase = on
	if _tracer != null:
		_tracer.visible = not on
	if not on and _cone != null:
		_cone.visible = false


func _process(delta: float) -> void:
	if not alive:
		return
	_accum = minf(_accum + delta, 0.25)  # cap the backlog after a hitch
	while _accum >= SUBSTEP and alive:
		_accum -= SUBSTEP
		_advance(SUBSTEP)


func _wind_at(pos: Vector3) -> Vector3:
	if wind_time < 0.0:
		return wind
	# Same model the HUD and windsocks use, at this round's downrange distance.
	return Wind.vector_at(wind_time, _downrange(pos))


## Horizontal distance travelled along the launch heading. Was start_pos.z -
## pos.z, which is only right when the shot is fired straight down -Z.
func _downrange(pos: Vector3) -> float:
	var h := Vector3(launch_dir.x, 0.0, launch_dir.z)
	if h.length_squared() < 1e-8:
		return 0.0
	return maxf((pos - start_pos).dot(h.normalized()), 0.0)


func _advance(dt: float) -> void:
	var prev := global_position
	var stepped: Array = Ballistics.advance(prev, velocity, _wind_at(prev), dt, drag_k)
	var next: Vector3 = stepped[0]
	var new_vel: Vector3 = stepped[1]
	flight_time += dt
	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(prev, next)
	query.collision_mask = 1
	query.collide_with_areas = false
	var hit := space.intersect_ray(query)
	# Near-miss watch, before the hit branch so a round that passes a soldier
	# and then strikes the wall behind still reports them. The sub-step is
	# only 3.4 m at 820 m/s while a 60 fps frame is 13.7 m, so the pass is
	# measured against the sub-step segment, not the frame end point. The
	# soldier actually struck is skipped: a hit is not a near miss.
	if not watchers.is_empty():
		var struck_root = null
		if not hit.is_empty() and hit["collider"] != null and hit["collider"].has_meta("enemy"):
			struck_root = hit["collider"].get_meta("target_root", null)
		for w in watchers:
			if bool(w["hit"]):
				continue
			var en = w["enemy"]
			if not is_instance_valid(en):
				continue
			var chest: Vector3 = en.pivot.global_position + Vector3(0.0, 1.10, 0.0)
			var cp: Vector3 = Geometry3D.get_closest_point_to_segment(chest, prev, next)
			var md: float = cp.distance_to(chest)
			if md <= float(w["r"]) and en != struck_root:
				w["hit"] = true
				near_miss.emit(en, cp, md)
	if not hit.is_empty():
		var hp: Vector3 = hit["position"]
		var col = hit["collider"]
		# Bore-line point at the same distance along the bore as the hit, and
		# drift along the shooter's right instead of world +X.
		var straight := start_pos + launch_dir * (hp - start_pos).dot(launch_dir)
		var right := launch_dir.cross(Vector3.UP)
		right = right.normalized() if right.length_squared() > 1e-8 else Vector3.RIGHT
		var result := {
			"collider": col,
			"position": hp,
			"normal": hit["normal"],
			"velocity": new_vel.length(),
			"velocity_vec": new_vel,
			"time": flight_time,
			"drop": straight.y - hp.y,
			"drift": (hp - straight).dot(right),
		}
		# Penetration: thin targets (plywood, a mild-steel popper) let the round
		# through. Speed falls exponentially with the path length inside the
		# material; if enough speed is left, the round exits the far face with
		# the remaining energy and keeps flying to hit whatever is behind.
		# Material response for every surface, not just targets (impact pass
		# 2026-12-18): shallow hits on dirt/rock/steel/water skip off, thin
		# wood/steel/glass/water props are shot through, the rest stop the round.
		var surf := surface_of(col)
		result["surface"] = surf
		if col != null and not bool(col.get_meta("penetrable", false)) and not col.has_meta("enemy") \
				and ricochet_count < int(Impact.mat(surf).get("max_skips", Impact.MAX_RICOCHETS)) \
				and Impact.ricochets(new_vel, hit["normal"], surf, randf()):
			ricochet_count += 1
			velocity = Impact.ricochet_velocity(new_vel, hit["normal"], surf, randf(), randf())
			global_position = hp + Vector3(hit["normal"]) * 0.03
			# Deformed and tumbling after the skip: far more drag (keyholing).
			drag_k *= Impact.TUMBLE_DRAG
			# Hide the round after a skip: a visible tracer hopping along the
			# ground read as a bouncing ball. You see the dust where it lands.
			if _body != null:
				_body.visible = false
			if _tracer != null:
				_tracer.visible = false
			if _cone != null:
				_cone.visible = false
			result["ricochet"] = true
			result["exit_velocity"] = velocity.length()
			result["exit_velocity_vec"] = velocity
			struck.emit(result)
			return
		if col != null and not col.has_meta("penetrable") and not col.has_meta("enemy") \
				and not col.has_meta("distance") and surf != "dirt" and surf != "rock":
			var gdir: Vector3 = new_vel.normalized()
			var thick: float = _thickness(space, col, hp, gdir, float(Impact.mat(surf)["pen_m"]))
			var g_out: float = Impact.exit_speed(new_vel.length(), surf, thick) if thick >= 0.0 else 0.0
			if g_out > 0.0:
				global_position = hp + gdir * (thick + 0.04)
				velocity = gdir * g_out
				result["penetrated"] = true
				result["exit_velocity"] = g_out
				result["exit_velocity_vec"] = velocity
				struck.emit(result)
				return
		if col != null and bool(col.get_meta("penetrable", false)):
			var vdir: Vector3 = new_vel.normalized()
			var cos_i: float = maxf(absf(vdir.dot(hit["normal"])), 0.3)
			var path_m: float = float(col.get_meta("pen_mm", 0.0)) * 0.001 / cos_i
			var out_speed: float = new_vel.length() * exp(-path_m * float(col.get_meta("pen_k", 0.0)))
			if out_speed > float(col.get_meta("pen_min", 70.0)):
				global_position = hp + vdir * (path_m + 0.04)
				velocity = vdir * out_speed
				result["penetrated"] = true
				# "velocity"/"velocity_vec" stay the IMPACT values: main.gd
				# uses them for the HUD m/s, topple energy, fragments and hole
				# size. They were overwritten with the exit speed, so a
				# pass-through hit under-reported its energy.
				result["exit_velocity"] = out_speed
				result["exit_velocity_vec"] = velocity
				struck.emit(result)
				if flight_time >= max_life:
					alive = false
					_finish()
					expired.emit()
				return
		global_position = hp
		alive = false
		_finish()
		struck.emit(result)
		return
	velocity = new_vel
	global_position = next
	if flight_time >= max_life:
		alive = false
		_finish()
		expired.emit()
		return
	_update_tracer()


func _update_tracer() -> void:
	if _tracer == null:
		return
	var dir := velocity.normalized()
	if dir.length() < 0.5:
		return
	var q := Quaternion(Vector3.UP, dir)
	if _body != null:
		_body.global_position = global_position
		_body.quaternion = q
	_tracer.global_position = global_position - dir * (TRACER_LEN * 0.5 + 0.18)
	_tracer.quaternion = q
	_update_vapor_cone()


func _update_vapor_cone() -> void:
	if _cone == null:
		return
	# Only in the chase camera: from the scope the round leaves the lens and a
	# 1.35 m white shell would smear across the sight picture for a few frames.
	var speed := velocity.length()
	var mach := speed / SOUND_SPEED
	# No cone on a ricocheted (hidden, tumbling) round.
	if not _chase or mach <= 1.03 or ricochet_count > 0:
		_cone.visible = false
		return
	_cone.visible = true
	var mesh: CylinderMesh = _cone.mesh
	# Mach angle: sin(theta) = 1/M, so the base radius at CONE_LEN behind the
	# nose is CONE_LEN / sqrt(M^2 - 1). Clamped because it blows up near M=1.
	var r: float = CONE_LEN / sqrt(maxf(mach * mach - 1.0, 0.05))
	mesh.bottom_radius = clampf(r, 0.06, 0.19)
	# Fade in over the first ~0.2 Mach and cap below full white so the cone
	# never hides the bullet it is supposed to be showing off.
	_cone_mat.set_shader_parameter("cone_alpha", clampf((mach - 1.03) / 0.20, 0.0, 1.0) * 0.55)


func _finish() -> void:
	if _tracer != null:
		_tracer.visible = false
	if _cone != null:
		_cone.visible = false
	if _body != null:
		_body.visible = false
	queue_free()


## Surface name for a collider; bare colliders (the ground) are dirt.
static func surface_of(col) -> String:
	if col == null:
		return "dirt"
	if col.has_meta("enemy"):
		return "body"
	if col.has_meta("surface"):
		return str(col.get_meta("surface"))
	if col.has_meta("distance"):
		return "steel"
	return "dirt"


## Material thickness along `dir` from entry point `hp`: cast back from just
## past the deepest possible exit toward the entry and take the first face of
## the same collider. -1 if the round could never get through.
func _thickness(space: PhysicsDirectSpaceState3D, col, hp: Vector3, dir: Vector3, max_m: float) -> float:
	var far := hp + dir * (max_m + 0.02)
	var excl: Array[RID] = []
	for _i in 4:
		var q := PhysicsRayQueryParameters3D.create(far, hp + dir * 0.001)
		q.collision_mask = 1
		q.exclude = excl
		var h := space.intersect_ray(q)
		if h.is_empty():
			# Started inside the same solid and never found its back face.
			return -1.0
		if h["collider"] == col:
			return hp.distance_to(h["position"])
		excl.append(h["rid"])
	return -1.0

