extends RefCounted

## Physics-based fragmentation of a rifle round on impact.
##
## The round's kinetic energy E = 0.5 * m * v^2 is split between the target and
## a shower of jacket/lead shards. Fragment count, sizes and speeds all come
## from that energy: masses follow a heavy-tailed random split (a few big
## pieces, many small ones), directions a cosine-weighted cone around the
## surface normal, and each shard is then integrated under gravity and
## quadratic air drag, with the world ray-cast every frame so shards lodge in
## the plate, the backstop or the ground instead of flying through it.
## Lighter shards get an equal share of energy, so they leave fastest (v ~ 1/
## sqrt(m)), which is why fine spall sprays further than the big chunks.

const G := 9.81
const AIR_RHO := 1.2
const CD := 1.15
# Shards are sized as steel spheres from their mass; lead/copper is close
# enough (~ 8-11 g/cm^3 vs 7.85) for a visible radius.
const STEEL_DENSITY := 7850.0
const MAX_ALIVE := 140


## Per-surface response: how much of the impact mass turns into fragments,
## how wide the spall cone opens, how fast shards leave relative to the
## round, the base shard count, the normal bias (higher = tighter cone) and
## whether they come out hot (steel/rock sparks) or dull (dirt, wood, body).
static func surface_params(surface: String) -> Dictionary:
	match surface:
		"steel":
			return {"frac": 0.55, "cone": 0.75, "speed": 0.42, "count": 9, "bias": 1.3, "hot": 1.0}
		"rock":
			return {"frac": 0.34, "cone": 0.80, "speed": 0.34, "count": 8, "bias": 1.1, "hot": 0.0}
		"wood":
			return {"frac": 0.36, "cone": 0.60, "speed": 0.26, "count": 7, "bias": 1.0, "hot": 0.0}
		# Props (impact pass): glass and water are mostly the prop's own mass
		# flying, so a wide, many-piece cone.
		"glass":
			return {"frac": 0.60, "cone": 1.00, "speed": 0.30, "count": 14, "bias": 0.4, "hot": 0.0}
		"water":
			return {"frac": 0.50, "cone": 1.00, "speed": 0.22, "count": 12, "bias": 0.3, "hot": 0.0}
		"body":
			return {"frac": 0.62, "cone": 0.95, "speed": 0.32, "count": 8, "bias": 0.7, "hot": 0.0}
		_:
			return {"frac": 0.16, "cone": 0.90, "speed": 0.24, "count": 6, "bias": 0.5, "hot": 0.0}


## Build the fragment shower for one impact. Deterministic for a given rng, so
## the self-test can check mass conservation and direction without a scene.
## Returns [{dir, speed, mass, radius, hot}] with `dir` a unit vector.
static func burst(normal: Vector3, incoming: Vector3, mass: float, surface: String, frag_mult: float, rng: RandomNumberGenerator) -> Array:
	var sp := surface_params(surface)
	var speed_in: float = incoming.length()
	if speed_in < 1.0 or mass <= 0.0:
		return []
	var energy: float = 0.5 * mass * speed_in * speed_in
	var frac: float = minf(float(sp["frac"]) * frag_mult, 0.92)
	var total_mass: float = mass * frac
	# More energy -> more shards; a heavy .50 makes a much wider shower than a
	# .243, and hollow points multiply it via frag_mult.
	var n: int = clampi(int(round(float(sp["count"]) * frag_mult + energy / 900.0)), 5, 28)
	var weights: Array = []
	var sumw := 0.0
	for i in n:
		# Squaring a uniform draw is a cheap heavy tail: most shards tiny, the
		# odd one a jacket petal or a lead chunk.
		var w: float = pow(maxf(rng.randf(), 0.02), 2.2)
		weights.append(w)
		sumw += w
	var nrm: Vector3 = normal.normalized()
	if nrm.length() < 0.5:
		nrm = Vector3.UP
	var base_dir: Vector3 = incoming.normalized()
	var ref: Vector3 = Vector3.UP if absf(nrm.dot(Vector3.UP)) < 0.9 else Vector3.RIGHT
	var tx: Vector3 = nrm.cross(ref).normalized()
	var ty: Vector3 = nrm.cross(tx).normalized()
	var soft: bool = surface == "dirt" or surface == "body" or surface == "wood" or surface == "water"
	var e_frag: float = energy * frac * float(sp["speed"])
	var out: Array = []
	for i in n:
		var m_frac: float = float(weights[i]) / sumw
		var m_i: float = maxf(total_mass * m_frac, 1e-6)
		var r_i: float = pow(3.0 * m_i / (4.0 * PI * STEEL_DENSITY), 1.0 / 3.0)
		var ang: float = float(sp["cone"]) * sqrt(rng.randf())
		var phi: float = rng.randf() * TAU
		var dir: Vector3 = (nrm * float(sp["bias"]) + (tx * cos(phi) + ty * sin(phi)) * tan(ang)).normalized()
		if soft:
			# Soft media squirt material forward, along the bullet's path.
			dir = (dir + base_dir * 0.45).normalized()
		var e_i: float = e_frag * (0.4 + 0.9 * rng.randf()) / float(n)
		var v_i: float = minf(sqrt(2.0 * e_i / m_i), speed_in * 0.9)
		out.append({
			"dir": dir, "speed": v_i, "mass": m_i, "radius": maxf(r_i, 0.0018),
			"hot": float(sp["hot"]),
		})
	return out


## Create the nodes for one impact and queue them on `host.fragments`.
static func spawn(host, pos: Vector3, normal: Vector3, incoming: Vector3, mass: float, surface: String, frag_mult: float) -> void:
	if host == null or not is_instance_valid(host):
		return
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var parts: Array = burst(normal, incoming, mass, surface, frag_mult, rng)
	var hot_surface: bool = float(surface_params(surface)["hot"]) > 0.5
	# Shards are real millimetre sizes, which are sub-pixel past ~20 m. Scale the
	# drawn chunks and their travel by range/2 (clamped) so the shower stays
	# readable in the scope at 100-800 m; the mass/drag numbers are unchanged.
	# Measure from the camera actually rendering (chase cam up close, scope at
	# the shooter), not host.cam, so the chunks stay readable in both views.
	var cam_dist: float = 100.0
	var vcam: Camera3D = host.get_viewport().get_camera_3d()
	if vcam != null:
		cam_dist = pos.distance_to(vcam.global_position)
	var vs: float = clampf(cam_dist / 24.0, 1.0, 60.0)
	for p in parts:
		if host.fragments.size() >= MAX_ALIVE:
			break
		# Drawn 4x real size: a true 2-4 mm shard is sub-pixel past ~150 m and
		# the whole shower would be invisible from the chase camera.
		var r: float = maxf(float(p["radius"]) * 4.0, 0.0035) * vs
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(r, r, r * 2.4)
		mi.mesh = bm
		var mat := StandardMaterial3D.new()
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		if bool(p["hot"]):
			mat.albedo_color = Color(1.0, 0.74, 0.34, 1.0)
			mat.emission_enabled = true
			mat.emission = Color(1.0, 0.55, 0.20)
			mat.emission_energy_multiplier = 2.4
		elif surface == "body":
			mat.albedo_color = Color(0.42, 0.06, 0.05, 1.0)
		elif surface == "glass":
			mat.albedo_color = Color(0.55, 0.85, 0.60, 0.75)
		elif surface == "water":
			mat.albedo_color = Color(0.80, 0.90, 1.00, 0.55)
		else:
			mat.albedo_color = Color(0.46, 0.39, 0.29, 1.0)
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = pos + Vector3(rng.randf_range(-0.01, 0.01), rng.randf_range(-0.01, 0.01), rng.randf_range(-0.01, 0.01))
		host.add_child(mi)
		host.fragments.append({
			"node": mi, "mat": mat, "vel": Vector3(p["dir"]) * float(p["speed"]),
			"mass": float(p["mass"]), "radius": float(p["radius"]),
			"age": 0.0, "life": 1.3 + rng.randf() * 0.9,
			"hot": hot_surface and bool(p["hot"]),
		})


## Integrate every live shard: gravity + quadratic air drag (a_drag = -k|v|v),
## ray-cast the frame's travel so it can lodge, and fade out over its life.
static func update(host, delta: float) -> void:
	if host.fragments.is_empty():
		return
	var keep: Array = []
	var space = null
	var keep_alive: bool = host.is_inside_tree()
	if keep_alive:
		space = host.get_world_3d().direct_space_state
	for f in host.fragments:
		var n: MeshInstance3D = f["node"]
		if not is_instance_valid(n):
			continue
		var age: float = float(f["age"]) + delta
		var life: float = float(f["life"])
		if age >= life:
			n.queue_free()
			continue
		f["age"] = age
		var v: Vector3 = f["vel"]
		if v.length_squared() > 0.0001:
			var r: float = float(f["radius"])
			# Drag deceleration per unit speed: 0.5*rho*Cd*A/m.
			var k: float = 0.5 * AIR_RHO * CD * PI * r * r / maxf(float(f["mass"]), 1e-6)
			var accel: Vector3 = Vector3(0.0, -G, 0.0) - v * (k * v.length())
			v += accel * delta
			var prev: Vector3 = n.position
			var nxt: Vector3 = prev + v * delta
			if space != null:
				var q := PhysicsRayQueryParameters3D.create(prev, nxt)
				q.collision_mask = 1
				var hit: Dictionary = space.intersect_ray(q)
				if hit.is_empty():
					n.position = nxt
					f["vel"] = v
					n.quaternion = Quaternion(Vector3.UP, v.normalized())
				else:
					# Lodged in the target, the backstop or the ground: stop dead
					# at the contact point (it used to freeze up to one frame of
					# travel short, floating in front of the surface).
					n.position = hit["position"]
					f["vel"] = Vector3.ZERO
			else:
				n.position = nxt
				f["vel"] = v
		var kf: float = age / life
		var col: Color = f["mat"].albedo_color
		col.a = clampf((1.0 - kf) * 4.0, 0.0, 1.0)
		f["mat"].albedo_color = col
		keep.append(f)
	host.fragments = keep
