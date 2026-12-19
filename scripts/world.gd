extends RefCounted
# Longshot Range world helper (issue #13 split from main.gd).
# World/range construction: environment, shared materials, mesh helpers,
# the shooting range, ridge, foliage cards, trees, rocks and grass.
# Same host pattern as scripts/fx.gd / scripts/props.gd: this module
# borrows main.gd's state via `host` and never changes behavior.

var host

const Shaders := preload("res://scripts/shaders.gd")
const Pierce := preload("res://scripts/pierce.gd")
const Props := preload("res://scripts/props.gd")

func _init(main_ref) -> void:
	host = main_ref

func _setup_environment() -> void:
	# True skybox: Poly Haven CC0 HDR panorama (Citrus Orchard Pure Sky, 4k)
	# wrapped on a sky dome and yaw-rotated so its photographed sun sits at
	# the DirectionalLight's azimuth (-44 deg -> yaw 3.0369 rad). Replaces the
	# old procedural noise-cloud shader, which read as overlapping PNG skies.
	# The same sky still feeds ambient light and reflections, so metal rifle
	# and scope surfaces pick up the sky tint instead of going black.
	var env := Environment.new()
	host._env = env
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	var sky_sh := Shader.new()
	sky_sh.code = Shaders.SKY_SHADER
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = sky_sh
	sky_mat.set_shader_parameter("panorama", load("res://assets/sky/citrus_orchard_4k.hdr"))
	sky_mat.set_shader_parameter("yaw", 3.0369)
	sky_mat.set_shader_parameter("energy", 1.0)
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.52
	env.ambient_light_sky_contribution = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.10
	env.tonemap_white = 5.5
	env.fog_enabled = true
	env.fog_light_color = Color(0.72, 0.76, 0.80)
	env.fog_light_energy = 1.0
	env.fog_sun_scatter = 0.36
	env.fog_density = 0.00011
	env.fog_aerial_perspective = 0.46
	env.fog_sky_affect = 0.20
	# Compatibility/Web ignores some of these, but where glow runs it gives
	# the sun, muzzle flash and markers a soft HDR bloom instead of hard discs.
	env.glow_enabled = true
	env.glow_intensity = 0.30
	env.glow_strength = 0.9
	env.glow_bloom = 0.06
	env.glow_hdr_threshold = 1.05
	# Forward+ (the Windows exe) only; the Compatibility web harness ignores
	# them. Contact shadows under rocks, props and buildings, plus bounce light.
	env.ssao_enabled = true
	env.ssao_radius = 1.6
	env.ssao_intensity = 1.6
	env.ssil_enabled = true
	env.ssil_intensity = 0.6
	env.adjustment_enabled = true
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.09
	env.adjustment_saturation = 1.10
	var we := WorldEnvironment.new()
	we.environment = env
	host.add_child(we)
	var sun := DirectionalLight3D.new()
	# Sun dropped 32 -> 27 deg and swung 6 deg further round so shadows run
	# longer across the slopes and the light rakes the terrain instead of
	# sitting on top of it; colour warmed a notch to match.
	sun.rotation_degrees = Vector3(-27.0, -44.0, 0.0)
	sun.light_color = Color(1.0, 0.86, 0.68)
	sun.light_energy = 1.60
	sun.light_specular = 0.8
	sun.shadow_enabled = true
	sun.shadow_bias = 0.04
	sun.shadow_normal_bias = 1.6
	# Four cascades out to 520 m: the 100-400 m targets keep contact shadows
	# without spending the whole shadow map on the empty field beyond them.
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 690.0
	sun.directional_shadow_split_1 = 0.08
	sun.directional_shadow_split_2 = 0.22
	sun.directional_shadow_split_3 = 0.50
	sun.directional_shadow_blend_splits = true
	host.add_child(sun)
	# Kept for the quality preset (scripts/settings.gd apply_quality).
	host._sun = sun


func _bark_mat() -> StandardMaterial3D:
	# Trunks were one flat brown (0.21/0.15/0.095) with no surface at all; the
	# user asked for better trees. CC0 Poly Haven pine_bark (2k + normal map),
	# local triplanar so the procedural cylinders need no UVs, ~0.6 m per tile.
	var m := StandardMaterial3D.new()
	m.albedo_texture = load("res://assets/textures/bark_albedo.jpg")
	# v117 capture: 0.92 tint read as pale tan in sunlight; darkened to bark brown.
	m.albedo_color = Color(0.55, 0.46, 0.38)
	m.normal_enabled = true
	m.normal_texture = load("res://assets/textures/bark_normal.jpg")
	m.normal_scale = 1.4
	m.uv1_triplanar = true
	m.uv1_scale = Vector3(1.7, 1.0, 1.7)
	m.roughness = 0.96
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


func _mat(color: Color, roughness: float = 0.92, metallic: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic = metallic
	return m


func _weather_mat(sh: Shader, base: Color, mode: int, stain: Color, rough: float, rust: Color) -> ShaderMaterial:
	# One ShaderMaterial per base surface sharing the WEATHER_SHADER code; the
	# `mode` uniform picks concrete / roof / gravel / tarmac.
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("base_color", base)
	m.set_shader_parameter("mode", mode)
	m.set_shader_parameter("stain_color", stain)
	m.set_shader_parameter("rust_color", rust)
	m.set_shader_parameter("roughness", rough)
	# Photo texture per mode: concrete / corrugated roof / gravel / tarmac.
	Shaders.bind(m, "w", ["concrete", "roof", "gravel", "asphalt"][mode], true)
	m.set_shader_parameter("tex_scale", [0.45, 0.5, 0.8, 0.35][mode])
	return m


func _box(parent: Node, size: Vector3, pos: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


func _cyl(parent: Node, radius: float, height: float, pos: Vector3, rot_deg: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 10
	mesh.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


func _limb(parent: Node, a: Vector3, b: Vector3, r_a: float, r_b: float, mat: Material) -> MeshInstance3D:
	# Tapered capsule-like cylinder aligned between two viewmodel-local points,
	# used for jacket sleeves so the rifle no longer floats in the bottom corner.
	var y := (b - a).normalized()
	var x := y.cross(Vector3.FORWARD)
	if x.length() < 0.001:
		x = y.cross(Vector3.RIGHT)
	x = x.normalized()
	var z := x.cross(y).normalized()
	var mesh := CylinderMesh.new()
	mesh.top_radius = r_b
	mesh.bottom_radius = r_a
	mesh.height = (b - a).length()
	mesh.radial_segments = 12
	mesh.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.transform = Transform3D(Basis(x, y, z), (a + b) * 0.5)
	parent.add_child(mi)
	return mi


func _ball(parent: Node, radius: float, pos: Vector3, mat: Material, scl: Vector3 = Vector3.ONE) -> MeshInstance3D:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 10
	mesh.rings = 6
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.scale = scl
	parent.add_child(mi)
	return mi


func _plate_box(parent: Node, size: Vector3, pos: Vector3, mat: Material, edge: Material, core: Material) -> void:
	# A slightly larger dark plate 5 cm behind the silhouette acts as a
	# painted border, so the beige target separates from the pale sky even at
	# 800 m. Both are subdivided Pierce parts: a hit deletes real cells and
	# builds the torn wall through the thickness instead of painting a disc.
	var esize := Vector3(size.x + 0.055, size.y + 0.055, 0.07)
	# The backing plate is cut 1.5x wider than the skin so the opening reads
	# as a real see-through hole instead of a deep tunnel.
	for def in [[esize, Vector3(pos.x, pos.y, pos.z - 0.052), edge, 1.5], [size, pos, mat, 1.0]]:
		var pm := MeshInstance3D.new()
		pm.material_override = def[2]
		pm.position = def[1]
		pm.set_meta("pk", "plate")
		pm.set_meta("size", def[0])
		pm.set_meta("holes", [])
		pm.set_meta("spall", 1.0)
		pm.set_meta("hmul", def[3])
		pm.set_meta("core_mat", core)
		parent.add_child(pm)
		Pierce.rebuild(pm)


func _build_range() -> void:
	# The flat range lives under one node: the mission's mountain map hides
	# it wholesale (plates, boards, windsocks, trees, ground, ridge lines).
	host.range_root = Node3D.new()
	host.range_root.name = "RangeWorld"
	host.add_child(host.range_root)
	var rw: Node = host.range_root
	host._mat_plate = StandardMaterial3D.new()
	host._mat_plate.albedo_color = Color(0.72, 0.68, 0.57)
	host._mat_plate.roughness = 0.80
	host._mat_plate.rim_enabled = true
	host._mat_plate.rim = 0.35
	host._mat_plate.rim_tint = 0.35
	host._mat_wood = _mat(Color(0.31, 0.205, 0.12), 0.72)
	host._mat_metal = _mat(Color(0.10, 0.11, 0.115), 0.48, 0.45)
	var wood_dark := _mat(Color(0.17, 0.115, 0.075), 0.82)
	var wood_light := _mat(Color(0.40, 0.275, 0.16), 0.70)
	var white := _mat(Color(0.88, 0.87, 0.80), 0.72)
	var orange := _mat(Color(0.88, 0.32, 0.11), 0.75)
	var ink := _mat(Color(0.055, 0.06, 0.065), 0.65, 0.25)
	var bag_mats := [
		_mat(Color(0.50, 0.42, 0.29), 0.98),
		_mat(Color(0.58, 0.50, 0.36), 0.98),
		_mat(Color(0.43, 0.36, 0.25), 0.98),
	]
	var trunk_mat := _bark_mat()
	var leaf_sh := Shader.new()
	leaf_sh.code = Shaders.LEAF_SHADER
	var leaf_mats := []
	var leaf_pairs := [
		[Color(0.042, 0.078, 0.038), Color(0.115, 0.185, 0.082)],
		[Color(0.055, 0.105, 0.045), Color(0.155, 0.230, 0.100)],
		[Color(0.070, 0.125, 0.052), Color(0.185, 0.265, 0.112)],
	]
	for pair in leaf_pairs:
		var lsm := ShaderMaterial.new()
		lsm.shader = leaf_sh
		lsm.set_shader_parameter("leaf_dark", pair[0])
		lsm.set_shader_parameter("leaf_light", pair[1])
		leaf_mats.append(lsm)
	# Range rocks were flat StandardMaterial colours (read as smooth pale blobs
	# in the v116 capture); now the photo-textured ROCK_SHADER like the mission.
	var stone_mats := []
	var range_rsh := Shader.new()
	range_rsh.code = Shaders.ROCK_SHADER
	for pair in [[Color(0.170, 0.162, 0.148), Color(0.400, 0.385, 0.350)], [Color(0.125, 0.120, 0.112), Color(0.300, 0.292, 0.272)]]:
		var rm := ShaderMaterial.new()
		rm.shader = range_rsh
		Shaders.bind(rm, "rock", "rock", true)
		rm.set_shader_parameter("rock_dark", pair[0])
		rm.set_shader_parameter("rock_light", pair[1])
		stone_mats.append(rm)

	# Ground uses a world-space shader instead of a flat green colour: large
	# mottled patches, dry golden areas, fine noise, an 8 m mown firing lane
	# with mowing stripes, and a worn dirt footpath down its centre.
	var ground_mesh := PlaneMesh.new()
	ground_mesh.size = Vector2(5000.0, 5000.0)
	var ground_mat := ShaderMaterial.new()
	var ground_sh := Shader.new()
	ground_sh.code = Shaders.GROUND_SHADER
	ground_mat.shader = ground_sh
	Shaders.bind(ground_mat, "grass", "grass")
	Shaders.bind(ground_mat, "trail", "trail")
	ground_mesh.material = ground_mat
	var gm := MeshInstance3D.new()
	gm.mesh = ground_mesh
	rw.add_child(gm)
	var gb := StaticBody3D.new()
	gb.collision_layer = 1
	gb.collision_mask = 0
	gb.set_meta("surface", "dirt")
	var gcs := CollisionShape3D.new()
	var gshape := BoxShape3D.new()
	gshape.size = Vector3(5000.0, 0.4, 5000.0)
	gcs.shape = gshape
	gcs.position = Vector3(0.0, -0.2, 0.0)
	gb.add_child(gcs)
	rw.add_child(gb)
	host._range_ground_body = gb

	# Firing deck: individual planks over a dark underlay, with a front beam,
	# instead of one big flat box.
	_box(rw, Vector3(9.1, 0.10, 5.0), Vector3(0.0, -0.07, 1.0), wood_dark)
	for i in 10:
		var pm: Material = host._mat_wood if (i % 3 != 1) else wood_light
		_box(rw, Vector3(0.86, 0.06, 5.0), Vector3(-4.02 + float(i) * 0.893, -0.015, 1.0), pm)
	_box(rw, Vector3(9.12, 0.13, 0.13), Vector3(0.0, -0.04, -1.50), wood_dark)

	# Sandbag barricades: three staggered rows of flattened capsule bags.
	var bag_rng := RandomNumberGenerator.new()
	bag_rng.seed = 4417
	for side in [-1.0, 1.0]:
		for row in 3:
			var count := 5 if row < 2 else 4
			for k in count:
				var bx: float = side * (1.56 + float(k) * 0.60 + (0.24 if (row % 2 == 1) else 0.0))
				var bag_mat: Material = bag_mats[bag_rng.randi() % bag_mats.size()]
				_add_bag(rw, Vector3(bx, 0.145 + float(row) * 0.235, -0.48 + bag_rng.randf_range(-0.025, 0.025)),
					bag_rng.randf_range(-9.0, 9.0), bag_mat, bag_rng.randf_range(0.96, 1.04))
	# Timber table and green ammunition crate on the right of the deck.
	_box(rw, Vector3(1.10, 0.10, 0.62), Vector3(1.9, 0.74, 0.8), wood_light)
	for lx in [1.46, 2.34]:
		for lz in [0.58, 1.02]:
			_box(rw, Vector3(0.07, 0.70, 0.07), Vector3(lx, 0.35, lz), wood_dark)
	_box(rw, Vector3(0.80, 0.26, 0.40), Vector3(1.9, 0.92, 0.8), _mat(Color(0.20, 0.25, 0.15), 0.86))
	_box(rw, Vector3(0.82, 0.035, 0.42), Vector3(1.9, 1.055, 0.8), _mat(Color(0.13, 0.16, 0.10), 0.8))

	# Windsocks on the right show the wind at each target line. Each sock hangs
	# from a pivot at the pole top so droop, stretch and flutter can follow the
	# same wind model the bullets feel downrange. Five tapered stripes.
	for d in host.TARGET_DISTS:
		var z: float = -d
		_cyl(rw, 0.055, 4.6, Vector3(15.0, 2.3, z), Vector3.ZERO, white)
		_cyl(rw, 0.11, 0.20, Vector3(15.0, 0.10, z), Vector3.ZERO, _mat(Color(0.22, 0.22, 0.21), 0.9))
		var pivot := Node3D.new()
		pivot.position = Vector3(15.0, 4.15, z)
		pivot.set_meta("phase", d * 0.013)
		pivot.set_meta("range", d)
		rw.add_child(pivot)
		for si in 5:
			var w: float = 0.56 - float(si) * 0.048
			var seg_mat: Material = orange if (si % 2 == 0) else white
			_box(pivot, Vector3(0.31, w, 0.045), Vector3(0.17 + float(si) * 0.305, -float(si) * 0.018, 0.0), seg_mat)
		host.flags.append(pivot)

	# Distance boards beside the lane; both sides, just in front of each target.
	for d in host.TARGET_DISTS:
		_add_range_sign(d, -1.0, wood_dark, white, ink)
		_add_range_sign(d, 1.0, wood_dark, white, ink)

	# Trees: a mix of layered conifers and clustered broadleaf crowns, with
	# colour variation, instead of one lollipop sphere per trunk.
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261217
	for i in 150:
		var side := -1.0 if (i % 2 == 0) else 1.0
		var tx := side * rng.randf_range(22.0, 165.0)
		var tz := -rng.randf_range(20.0, 2150.0)
		var kind := 0 if (i % 5 != 0) else 1
		_add_tree(rw, kind, Vector3(tx, 0.0, tz), rng.randf_range(1.0, 1.85), trunk_mat, leaf_mats, rng, host._range_solids)
	# Low bushes just off the mown lane so the mid-ground is not bare.
	for i in 44:
		var bside := -1.0 if (i % 2 == 0) else 1.0
		var bx2 := bside * rng.randf_range(5.2, 19.0)
		var bz2 := -rng.randf_range(4.0, 90.0)
		_add_tree(rw, 1, Vector3(bx2, 0.0, bz2), rng.randf_range(0.20, 0.36), trunk_mat, leaf_mats, rng)

	# Low rocks along the lane shoulders break up the ground plane.
	for i in 20:
		var rx := rng.randf_range(4.2, 13.0) * (-1.0 if (i % 2 == 0) else 1.0)
		var rz := -rng.randf_range(3.0, 120.0)
		var size := Vector3(rng.randf_range(0.30, 0.85), rng.randf_range(0.18, 0.42), rng.randf_range(0.30, 0.85))
		_add_rock(rw, Vector3(rx, size.y * 0.32, rz), size, stone_mats[i % 2], rng.randf() * TAU, host._range_solids)
	_add_range_props(rw)

	# Two layered ridge lines around the horizon. Fog and distance turn the far
	# one blue-grey; the near one stays dark green, replacing the old pyramids.
	var ridge_near := _mat(Color(0.16, 0.215, 0.165), 1.0)
	ridge_near.cull_mode = BaseMaterial3D.CULL_DISABLED
	ridge_near.rim_enabled = false
	var ridge_far := _mat(Color(0.32, 0.40, 0.455), 1.0)
	ridge_far.cull_mode = BaseMaterial3D.CULL_DISABLED
	ridge_far.rim_enabled = false
	# Ridges moved back from 1080/1600 m (2026-12-18): the old near ridge cut
	# across the lane at 1080 m and walled off every target past 800 m.
	_build_ridge(rw, 2600.0, 2900.0, 3250.0, 70.0, 95.0, 1.7, ridge_near)
	_build_ridge(rw, 3300.0, 3700.0, 4300.0, 130.0, 140.0, 4.3, ridge_far)

	# Grass tufts around the deck and down the lane shoulders.
	if not host.test_mode:
		var grass_mat := ShaderMaterial.new()
		var grass_sh := Shader.new()
		grass_sh.code = Shaders.GRASS_SHADER
		grass_mat.shader = grass_sh
		host._foliage_mats.append(grass_mat)
		_build_grass_tufts(grass_mat)


func _add_range_props(rw: Node3D) -> void:
	# More things to shoot at (2026-12-18): plinking props off the target lane
	# (x = 0 carries the plates, signs sit at +-8.15), close bottles/cans for
	# warm-up, jugs and melons mid-range, swinging gongs out to 700 m.
	var rows := [
		[25.0, -1.0, ["bottle", "bottle", "bottle"]], [25.0, 1.0, ["can", "can", "can"]],
		[50.0, -1.0, ["melon", "jug"]], [50.0, 1.0, ["bottle", "can"]],
		[100.0, -1.0, ["jug", "bottle"]], [100.0, 1.0, ["melon", "can"]],
		[200.0, -1.0, ["bottle", "jug"]], [200.0, 1.0, ["melon"]],
		[300.0, 1.0, ["jug", "melon"]],
	]
	for row in rows:
		var dz: float = row[0]
		var sd: float = row[1]
		var ks: Array = row[2]
		for i in ks.size():
			Props.add(host, rw, ks[i], Vector3(sd * (3.0 + 0.6 * i), 0.0, -dz + 0.3), host._range_solids, 1.0)
	for g in [[150.0, -4.6], [350.0, 4.6], [500.0, -4.6], [700.0, 4.6]]:
		Props.add(host, rw, "gong", Vector3(g[1], 0.0, -g[0] + 0.3), host._range_solids)
	for dd in [[400.0, -5.2], [400.0, 5.2], [600.0, -5.2]]:
		Props.add(host, rw, "drum", Vector3(dd[1], 0.0, -dd[0]), host._range_solids)


func _add_mission_props(r: Node3D) -> void:
	# Mission base clutter that reacts like the range props. Colliders start
	# off (layer 0) with the rest of the base and come on with the map.
	for d in [Vector3(-123.0, 0.0, -621.0), Vector3(-122.2, 0.0, -621.8), Vector3(-123.3, 0.0, -622.6)]:
		Props.add(host, r, "drum", d, host._base_solids, 0.0, false)
	Props.add(host, r, "bottle", Vector3(-123.0, 0.88, -621.0), host._base_solids, 0.0, false)
	Props.add(host, r, "can", Vector3(-122.2, 0.88, -621.8), host._base_solids, 0.0, false)
	for x in [82.0, 86.5, 91.0, 97.0]:
		Props.add(host, r, "can" if int(x) % 2 == 0 else "bottle", Vector3(x, 1.2, -662.0), host._base_solids, 0.0, false)
	Props.add(host, r, "jug", Vector3(-85.0, 0.0, -557.0), host._base_solids, 0.0, false)
	Props.add(host, r, "jug", Vector3(-84.4, 0.0, -557.3), host._base_solids, 0.0, false)


func _add_bag(parent: Node, pos: Vector3, yaw: float, mat: Material, scale_f: float = 1.0) -> void:
	# Capsule axis is local Y; rotating 90 degrees around Z lays the bag along X.
	# Local X then points up, so scaling it 0.72 flattens the bag vertically.
	var cm := CapsuleMesh.new()
	cm.radius = 0.16
	cm.height = 0.62
	cm.radial_segments = 10
	cm.rings = 4
	var mi := MeshInstance3D.new()
	mi.mesh = cm
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = Vector3(0.0, yaw, 90.0)
	mi.scale = Vector3(0.72, scale_f, 0.88)
	parent.add_child(mi)


func _add_range_sign(d: float, side: float, wood: Material, board: Material, dark: Material) -> void:
	var root := Node3D.new()
	root.position = Vector3(side * 8.15, 0.0, -d + 1.2)
	host.range_root.add_child(root)
	# Layers are stacked with 9-15 cm of depth clearance and the label floats
	# 9 cm in front of the board; the old 4-7 mm gaps z-fought at 200 m+.
	_box(root, Vector3(0.10, 1.12, 0.10), Vector3(0.0, 0.56, -0.32), wood)
	_box(root, Vector3(1.36, 0.72, 0.04), Vector3(0.0, 1.22, -0.14), dark)
	_box(root, Vector3(1.26, 0.62, 0.06), Vector3(0.0, 1.22, 0.0), board)
	var l := Label3D.new()
	l.text = "%d m" % int(d)
	l.font_size = 96
	l.pixel_size = 0.0041
	l.outline_size = 13
	l.modulate = Color(0.90, 0.86, 0.72)
	l.outline_modulate = Color(0.06, 0.05, 0.04)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.position = Vector3(0.0, 1.22, 0.12)
	l.double_sided = false
	# Linear filtering + mipmaps: the default nearest sampling made 200-800 m
	# sign digits shimmer and look like broken squares in the tight scope.
	l.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	root.add_child(l)
	# Ballistic surface: the sign board is wood, so an off-lane round that clips
	# a sign gets a wood impact instead of passing through empty space.
	var sb := StaticBody3D.new()
	sb.collision_layer = 1
	sb.collision_mask = 0
	sb.set_meta("surface", "wood")
	var scs := CollisionShape3D.new()
	var sbox := BoxShape3D.new()
	sbox.size = Vector3(1.30, 0.66, 0.10)
	scs.shape = sbox
	scs.position = Vector3(0.0, 1.22, -0.05)
	sb.add_child(scs)
	root.add_child(sb)


func _build_ridge(parent: Node, r_in: float, r_mid: float, r_out: float, base_h: float, amp: float, phase: float, mat: Material) -> void:
	var segs := 96
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hs: Array[float] = []
	hs.resize(segs + 1)
	for i in segs + 1:
		var a := TAU * float(i) / float(segs)
		var h := base_h + amp * (0.55 + 0.26 * sin(a * 3.0 + phase) + 0.14 * sin(a * 7.0 + phase * 2.0) + 0.09 * sin(a * 13.0 + phase * 3.0))
		hs[i] = h
	for i in segs:
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var n0 := Vector3(cos(a0), 0.0, sin(a0))
		var n1 := Vector3(cos(a1), 0.0, sin(a1))
		var v0i := n0 * r_in + Vector3(0.0, -8.0, 0.0)
		var v1i := n1 * r_in + Vector3(0.0, -8.0, 0.0)
		var v0m := n0 * r_mid + Vector3(0.0, hs[i], 0.0)
		var v1m := n1 * r_mid + Vector3(0.0, hs[i + 1], 0.0)
		var v0o := n0 * r_out + Vector3(0.0, -8.0, 0.0)
		var v1o := n1 * r_out + Vector3(0.0, -8.0, 0.0)
		var norm0 := Vector3(-cos(a0), 0.72, -sin(a0)).normalized()
		var norm1 := Vector3(-cos(a1), 0.72, -sin(a1)).normalized()
		for tri in [[v0i, norm0, v1i, norm1, v1m, norm1], [v0i, norm0, v1m, norm1, v0m, norm0],
				[v0m, norm0, v1m, norm1, v1o, norm1], [v0m, norm0, v1o, norm1, v0o, norm0]]:
			for k in 3:
				st.set_normal(tri[k * 2 + 1])
				st.add_vertex(tri[k * 2])
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)


func _draw_ellipse(img: Image, cx: float, cy: float, rx: float, ry: float, ang: float, col: Color) -> void:
	var cc := cos(ang)
	var ss := sin(ang)
	var r := maxf(rx, ry) + 1.0
	var x0 := clampi(int(cx - r), 0, img.get_width() - 1)
	var x1 := clampi(int(cx + r), 0, img.get_width() - 1)
	var y0 := clampi(int(cy - r), 0, img.get_height() - 1)
	var y1 := clampi(int(cy + r), 0, img.get_height() - 1)
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var dx := float(x) + 0.5 - cx
			var dy := float(y) + 0.5 - cy
			var u := (dx * cc + dy * ss) / rx
			var v := (-dx * ss + dy * cc) / ry
			if u * u + v * v <= 1.0:
				img.set_pixel(x, y, col)


func _leaf_card_texture(broad: bool) -> ImageTexture:
	# Foliage cards replace the "plastic blob" read of the sphere crowns: a
	# 128x128 alpha-scissored atlas of overlapping leaves (or a fir spray) laid
	# over the solid core, so silhouettes break up and light passes through.
	var key := "broad" if broad else "needle"
	if host._leaf_card_tex.has(key):
		return host._leaf_card_tex[key]
	var rng := RandomNumberGenerator.new()
	rng.seed = 730117 if broad else 4411
	# Drawn at 4x (512 px, coordinates below stay in the old 128 px units)
	# with mipmaps: 128 px cards read blurry up close and shimmered at range.
	var n := 512
	var k4 := 4.0
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	if broad:
		# 130 smaller leaves (was 56 big blobs) with a dark rim and a pale
		# midrib, so each card reads as individual leaves rather than a
		# camouflage pattern of ovals.
		for k in 130:
			var cx := rng.randf_range(7.0, 121.0)
			var cy := rng.randf_range(7.0, 121.0)
			var rx := rng.randf_range(5.0, 10.5)
			var ry := rx * rng.randf_range(0.38, 0.56)
			var g := rng.randf_range(0.26, 0.56)
			var rot := rng.randf() * PI
			_draw_ellipse(img, cx * k4, cy * k4, (rx + 0.7) * k4, (ry + 0.6) * k4, rot, Color(g * 0.40, g * 0.55, g * 0.28, 1.0))
			_draw_ellipse(img, cx * k4, cy * k4, rx * k4, ry * k4, rot, Color(g * 0.74, g, g * 0.50, 1.0))
			_draw_ellipse(img, (cx + cos(rot) * rx * 0.25) * k4, (cy + sin(rot) * rx * 0.25) * k4, rx * 0.55 * k4, ry * 0.45 * k4, rot, Color(g * 0.86, g * 1.12, g * 0.58, 1.0))
			_draw_ellipse(img, cx * k4, cy * k4, rx * 0.92 * k4, 0.35 * k4, rot, Color(g * 1.05, g * 1.25, g * 0.70, 1.0))
	else:
		# Fir spray: brown stem along +x, needles swept forward from it.
		_draw_ellipse(img, 256.0, 256.0, 224.0, 9.6, 0.0, Color(0.24, 0.18, 0.11, 1.0))
		# 300 thinner needles (was 150 at 1.6 px) for a dense, fine fir spray.
		for k in 300:
			var t := rng.randf_range(0.03, 0.80)
			var sx := 6.0 + t * 114.0
			var sy := 64.0 + rng.randf_range(-1.5, 1.5)
			var side := 1.0 if rng.randf() < 0.5 else -1.0
			var a := side * rng.randf_range(0.60, 1.05) + rng.randf_range(-0.12, 0.12)
			var ln := rng.randf_range(13.0, 21.0) * (1.0 - 0.35 * t)
			var g := rng.randf_range(0.26, 0.47)
			_draw_ellipse(img, (sx + cos(a) * ln * 0.5) * k4, (sy + sin(a) * ln * 0.5) * k4, ln * 0.5 * k4, 1.15 * k4, a, Color(g * 0.70, g, g * 0.48, 1.0))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	host._leaf_card_tex[key] = tex
	return tex


func _leaf_card_mat(leaf_mat: Material, variant: int, broad: bool) -> ShaderMaterial:
	var key := "%d:%d:%s" % [leaf_mat.get_instance_id(), variant, str(broad)]
	if host._leaf_card_mats.has(key):
		return host._leaf_card_mats[key]
	if host._leaf_card_shader == null:
		host._leaf_card_shader = Shader.new()
		host._leaf_card_shader.code = Shaders.LEAF_CARD_SHADER
	var d: Color = leaf_mat.get_shader_parameter("leaf_dark")
	var l: Color = leaf_mat.get_shader_parameter("leaf_light")
	var base := Color((d.r + l.r) * 0.5, (d.g + l.g) * 0.5, (d.b + l.b) * 0.5) * 3.4
	if variant == 1:
		base = Color(base.r * 1.20, base.g * 1.02, base.b * 0.82)
	elif variant == 2:
		base = Color(base.r * 0.84, base.g * 1.04, base.b * 1.04)
	# ShaderMaterial instead of StandardMaterial3D so the cards can share the
	# grass wind field: LEAF_CARD_SHADER reproduces the old atlas + vertex-colour
	# tint, 0.45 alpha scissor, two-sided lighting and backlight, and adds a
	# gentle crown sway anchored at the trunk.
	var m := ShaderMaterial.new()
	m.shader = host._leaf_card_shader
	m.set_shader_parameter("card_tex", _leaf_card_texture(broad))
	m.set_shader_parameter("tint_color", base)
	m.set_shader_parameter("backlight_color", Color(0.18, 0.24, 0.09))
	host._leaf_card_mats[key] = m
	host._foliage_mats.append(m)
	return m


func _card_quad(st: SurfaceTool, c: Vector3, n: Vector3, u_hint: Vector3, hw: float, hh: float, col: Color) -> void:
	# Orthonormal frame from the card normal and a hint axis; two triangles with
	# the full 0..1 UV square and a flat normal pointing out of the crown.
	var u := u_hint - n * u_hint.dot(n)
	if u.length_squared() < 0.0001:
		u = Vector3.RIGHT
	u = u.normalized()
	var v := n.cross(u).normalized()
	var p00 := c - u * hw - v * hh
	var p10 := c + u * hw - v * hh
	var p11 := c + u * hw + v * hh
	var p01 := c - u * hw + v * hh
	for p in [[p00, Vector2(0.0, 1.0)], [p10, Vector2(1.0, 1.0)], [p11, Vector2(1.0, 0.0)], [p00, Vector2(0.0, 1.0)], [p11, Vector2(1.0, 0.0)], [p01, Vector2(0.0, 0.0)]]:
		st.set_color(col)
		st.set_normal(n)
		st.set_uv(p[1])
		st.add_vertex(p[0])


func _leaf_card_mesh(kind: int, rng: RandomNumberGenerator) -> ArrayMesh:
	# Cards sit ON the crown surface facing outward (not buried in the core), so
	# they shingle over the solid blob and break its smooth silhouette.
	# Denser crowns use a private RNG and then burn the old draw count (240
	# conifer / 340 broadleaf) on the shared one, so tree placement and every
	# selftest sightline stay exactly where they were.
	var lr := RandomNumberGenerator.new()
	lr.seed = rng.state
	for _i in (240 if kind == 0 else 340):
		rng.randf()
	rng = lr
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if kind == 0:
		# Conifer: shingles laid flush on each cone tier. Radius follows the
		# cone (rr*(1-frac)) and the normal leans out to match the tier slope,
		# so the cards hug the surface instead of standing out as fins.
		var tiers := [[2.25, 2.10, 2.35], [2.02, 1.95, 3.32], [1.70, 1.85, 4.26], [1.35, 1.75, 5.18], [0.96, 1.65, 6.06], [0.55, 1.55, 6.90]]
		for ti in tiers.size():
			var rr: float = tiers[ti][0]
			var hh: float = tiers[ti][1]
			var yb: float = tiers[ti][2] - hh * 0.5
			for bi in 8:
				var a := TAU * float(bi) / 8.0 + rng.randf_range(-0.18, 0.18) + float(ti) * 0.35
				var frac := rng.randf_range(0.02, 0.20)
				var y := yb + hh * frac
				var rad := rr * (1.0 - frac) * 1.03
				var dir := Vector3(cos(a), 0.0, sin(a))
				var c := dir * rad + Vector3(0.0, y, 0.0)
				var nrm := (dir * hh + Vector3(0.0, rr, 0.0)).normalized()
				var w := rr * (1.0 - frac) * rng.randf_range(0.64, 0.86)
				var h := hh * rng.randf_range(0.26, 0.38)
				var bright := clampf(0.52 + 0.40 * float(ti) / 5.0 + rng.randf_range(-0.09, 0.09), 0.36, 1.0)
				_card_quad(st, c, nrm, Vector3.UP, w, h, Color(bright, bright, bright, 1.0))
			# Drooping branch sprays poking out past the cone (12 per tier, up
			# to 35 % beyond its radius) give the fir a ragged, branchy outline
			# instead of six smooth stacked cones.
			for bj in 12:
				var a3 := TAU * float(bj) / 12.0 + rng.randf_range(-0.22, 0.22) + float(ti) * 0.9
				var fr := rng.randf_range(0.05, 0.45)
				var d3 := Vector3(cos(a3), 0.0, sin(a3))
				var out := rr * (1.0 - fr) * rng.randf_range(0.95, 1.35)
				var c3 := d3 * out * 0.62 + Vector3(0.0, yb + hh * fr - out * 0.10, 0.0)
				var n3 := (Vector3(0.0, 1.0, 0.0) + d3 * rng.randf_range(0.15, 0.45)).normalized()
				var b3 := clampf(0.45 + 0.45 * float(ti) / 5.0 + rng.randf_range(-0.10, 0.10), 0.32, 1.0)
				_card_quad(st, c3, n3, d3, out * 0.62, rng.randf_range(0.22, 0.34) * (1.0 + 0.3 * float(5 - ti) / 5.0), Color(b3, b3, b3, 1.0))
		# Leader spray at the tip.
		_card_quad(st, Vector3(0.0, 7.55, 0.0), Vector3(1.0, 0.0, 0.0), Vector3.UP, 0.18, 0.45, Color(1.0, 1.0, 1.0, 1.0))
		_card_quad(st, Vector3(0.0, 7.55, 0.0), Vector3(0.0, 0.0, 1.0), Vector3.UP, 0.18, 0.45, Color(1.0, 1.0, 1.0, 1.0))
	else:
		# Broadleaf: 26 tilted leaf cards on a shell outside the clump spheres
		# (clumps reach ~3.0 m from the trunk, so the shell sits at 2.6 m).
		# 80 cards (was 34) on a 0.8-1.12 shell so the crown has depth and a
		# broken silhouette instead of a thin skin of quads.
		for j in 80:
			var a2 := rng.randf() * TAU
			var up := rng.randf_range(-0.72, 0.86)
			var dirv := Vector3(cos(a2), up, sin(a2)).normalized()
			var sh := rng.randf_range(0.80, 1.12)
			var c := Vector3(dirv.x * 2.45 * sh, 4.90 + dirv.y * 2.05 * sh, dirv.z * 2.20 * sh) + Vector3(rng.randf_range(-0.25, 0.25), rng.randf_range(-0.25, 0.25), rng.randf_range(-0.25, 0.25))
			var nrm := (dirv + Vector3(rng.randf_range(-0.25, 0.25), rng.randf_range(0.05, 0.30), rng.randf_range(-0.25, 0.25))).normalized()
			var sz := rng.randf_range(0.70, 1.15)
			var bright := clampf(0.50 + 0.50 * clampf(dirv.y * 0.7 + 0.55, 0.0, 1.0) + rng.randf_range(-0.08, 0.08), 0.4, 1.0)
			_card_quad(st, c, nrm, Vector3.UP, sz * 0.72, sz * 0.72, Color(bright, bright, bright, 1.0))
	return st.commit()


func _add_tree(parent: Node, kind: int, pos: Vector3, scale_f: float, trunk_mat: Material, leaf_mats: Array, rng: RandomNumberGenerator, solids = null) -> void:
	var root := Node3D.new()
	root.position = pos
	root.scale = Vector3.ONE * scale_f
	root.rotation.y = rng.randf() * TAU
	parent.add_child(root)
	# Trunk collider (impact pass): trees used to be ghosts a round flew
	# straight through. Wood surface, so it thunks, chips and can be shot
	# through only near the thin top. Bushes pass no `solids` and stay soft.
	if solids != null:
		var tb := StaticBody3D.new()
		tb.collision_layer = 1 if solids == host._range_solids else 0
		tb.collision_mask = 0
		tb.set_meta("surface", "wood")
		var tcs := CollisionShape3D.new()
		var tsh := CylinderShape3D.new()
		tsh.radius = 0.14 if kind == 0 else 0.19
		tsh.height = 3.4 if kind == 0 else 4.1
		tcs.shape = tsh
		tb.add_child(tcs)
		root.add_child(tb)
		tb.position = Vector3(0.0, tsh.height * 0.5, 0.0)
		solids.append(tb)
	var lm: Material = leaf_mats[rng.randi() % leaf_mats.size()]
	if kind == 0:
		# Conifer: six overlapping skirts of shrinking radius, alternating greens
		# so the crown reads as branches rather than one solid cone.
		_cyl(root, 0.14, 3.4, Vector3(0.0, 1.7, 0.0), Vector3.ZERO, trunk_mat)
		var tiers := [[2.25, 2.10, 2.35], [2.02, 1.95, 3.32], [1.70, 1.85, 4.26], [1.35, 1.75, 5.18], [0.96, 1.65, 6.06], [0.55, 1.55, 6.90]]
		for ti in tiers.size():
			var t = tiers[ti]
			var cone := CylinderMesh.new()
			cone.top_radius = 0.0
			cone.bottom_radius = t[0]
			cone.height = t[1]
			cone.radial_segments = 12
			cone.rings = 1
			var mi := MeshInstance3D.new()
			mi.mesh = cone
			mi.material_override = leaf_mats[(ti + rng.randi() % 2) % leaf_mats.size()]
			mi.position = Vector3(rng.randf_range(-0.10, 0.10), t[2], rng.randf_range(-0.10, 0.10))
			root.add_child(mi)
	else:
		# Broadleaf: eight smaller clumps packed into an irregular crown, with
		# three visible limbs inside the canopy.
		_cyl(root, 0.19, 4.1, Vector3(0.0, 2.05, 0.0), Vector3.ZERO, trunk_mat)
		_limb(root, Vector3(0.0, 2.55, 0.0), Vector3(1.25, 4.35, 0.35), 0.115, 0.045, trunk_mat)
		_limb(root, Vector3(0.0, 2.65, 0.0), Vector3(-1.05, 4.30, -0.40), 0.105, 0.040, trunk_mat)
		_limb(root, Vector3(0.0, 2.75, 0.0), Vector3(0.15, 4.45, -1.05), 0.095, 0.038, trunk_mat)
		for j in 8:
			var sp := SphereMesh.new()
			var rr := rng.randf_range(0.85, 1.35)
			sp.radius = rr
			sp.height = rr * 1.55
			sp.radial_segments = 16
			sp.rings = 8
			var ang2 := TAU * float(j) / 8.0 + rng.randf_range(-0.35, 0.35)
			var rad2 := rng.randf_range(0.40, 1.05)
			var mi := MeshInstance3D.new()
			mi.mesh = sp
			mi.material_override = leaf_mats[rng.randi() % leaf_mats.size()]
			mi.position = Vector3(cos(ang2) * rad2, 4.55 + rng.randf_range(-0.55, 0.95), sin(ang2) * rad2 * 0.80)
			root.add_child(mi)
	# Leaf cards over the solid core: no shadows (the core still casts them) and
	# one extra draw call per tree.
	var cnode := MeshInstance3D.new()
	cnode.mesh = _leaf_card_mesh(kind, rng)
	cnode.material_override = _leaf_card_mat(lm, rng.randi() % 3, kind != 0)
	cnode.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(cnode)


func _add_rock(parent: Node, pos: Vector3, size: Vector3, mat: Material, yaw: float, solids = null) -> void:
	var sp := SphereMesh.new()
	sp.radius = 1.0
	sp.height = 2.0
	sp.radial_segments = 9
	sp.rings = 5
	if mat is StandardMaterial3D:
		(mat as StandardMaterial3D).rim_enabled = false
	var mi := MeshInstance3D.new()
	mi.mesh = sp
	mi.material_override = mat
	mi.position = pos
	mi.scale = size
	mi.rotation.y = yaw
	parent.add_child(mi)
	# Rock collider (impact pass): convex hull of the scaled sphere so shallow
	# hits skip off and steep ones spark/chip instead of passing through.
	if solids != null:
		var pts := PackedVector3Array()
		for v in sp.get_mesh_arrays()[Mesh.ARRAY_VERTEX]:
			pts.append(Vector3(v) * size)
		var rb := StaticBody3D.new()
		rb.collision_layer = 1 if solids == host._range_solids else 0
		rb.collision_mask = 0
		rb.set_meta("surface", "rock")
		var rcs := CollisionShape3D.new()
		var cps := ConvexPolygonShape3D.new()
		cps.points = pts
		rcs.shape = cps
		rb.add_child(rcs)
		parent.add_child(rb)
		rb.position = pos
		rb.rotation.y = yaw
		solids.append(rb)


func _make_tuft_mesh(rng: RandomNumberGenerator) -> ArrayMesh:
	# 20 curved blades (was 14 straight 3-triangle spikes with flat UP normals,
	# which lit every blade identically and read as green paper). Each blade
	# has three segments bending outward, tapers to a point, carries a soft
	# normal (half face, half up) and a per-blade colour seed in COLOR.r.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for b in 20:
		var ang := TAU * float(b) / 20.0 + rng.randf_range(-0.35, 0.35)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var side := Vector3(-sin(ang), 0.0, cos(ang))
		var h := rng.randf_range(0.14, 0.34)
		var bend := rng.randf_range(0.02, 0.16)
		var w0 := rng.randf_range(0.022, 0.042)
		var r0 := rng.randf_range(0.0, 0.07)
		var seedc := Color(rng.randf(), 0.0, 0.0, 1.0)
		var nrm := (dir * 0.5 + Vector3.UP).normalized()
		var pts := []
		for k in 4:
			var t := float(k) / 3.0
			var c := dir * (r0 + bend * t * t) + Vector3(0.0, h * t, 0.0)
			var hw := w0 * 0.5 * (1.0 - t * 0.92)
			pts.append([c - side * hw, c + side * hw])
		for k in 3:
			var a0: Vector3 = pts[k][0]
			var b0: Vector3 = pts[k][1]
			var a1: Vector3 = pts[k + 1][0]
			var b1: Vector3 = pts[k + 1][1]
			var tris := [[a0, b0, b1], [a0, b1, a1]] if k < 2 else [[a0, b0, (a1 + b1) * 0.5]]
			for tri in tris:
				for v in tri:
					st.set_color(seedc)
					st.set_normal(nrm)
					st.add_vertex(v)
	return st.commit()


func _build_grass_tufts(grass_mat: Material) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 881107
	var mesh := _make_tuft_mesh(rng)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	# 16,000 (was 10,800): the finer blades need more tufts to cover ground.
	var count := 16000
	mm.instance_count = count
	var placed := 0
	while placed < count:
		var z := -rng.randf_range(1.6, 72.0)
		var x := rng.randf_range(-30.0, 30.0)
		var ax := absf(x)
		# Sparse on the worn centre path and the mown lane; denser shoulders.
		if ax < 0.9 and rng.randf() < 0.90:
			continue
		if ax >= 0.9 and ax < 3.6 and rng.randf() < 0.68:
			continue
		var s := rng.randf_range(0.60, 1.28)
		if ax < 4.2:
			s *= 0.72
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s * rng.randf_range(0.82, 1.25), s))
		mm.set_instance_transform(placed, Transform3D(basis, Vector3(x, 0.0, z)))
		placed += 1
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = grass_mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	host.range_root.add_child(mmi)
