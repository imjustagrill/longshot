extends RefCounted
# Longshot Range mission_map helper (issue #13 split from main.gd).
# Mission valley construction: height field, terrain, the compound base,
# outposts, vegetation, grass, climb rig and the range<->mission swap.
# Same host pattern as scripts/fx.gd / scripts/props.gd: this module
# borrows main.gd's state via `host` and never changes behavior.

var host

const Shaders := preload("res://scripts/shaders.gd")
const Props := preload("res://scripts/props.gd")

func _init(main_ref) -> void:
	host = main_ref

func _mission_h(x: float, z: float) -> float:
	# Analytic terrain for the mission map (the smooth field the mesh samples). The shooter stands on a rock pad at
	# z = 0, MISSION_PERCH_H above the valley floor; a 12 m cliff drops away in
	# front so the sightline clears the lip, then the spur slopes down to the
	# flat valley floor (y = 0) by z = -155. The base sits on that floor between
	# z = -295 and z = -705. Valley walls, the rear rim behind the back valley
	# (z 150-300) and the far rim rise from a rim term with a little noise so
	# the skyline stays uneven.
	var h := 0.0
	if z > 0.0:
		# Rear flank: the pad is the summit ridge and the ground falls away
		# behind it to a ~10 m back valley at z 140-150 at the foot of the rear
		# rim, so the climb comes up the far side of the mountain. Rear route
		# (6, 140) -> (0, 0.6) is 140 m, max slope 20.4 deg, start y 10.5.
		h = lerpf(host.MISSION_PERCH_H, 10.0, smoothstep(4.0, 150.0, z))
	elif z > -3.0:
		h = host.MISSION_PERCH_H
	elif z > -15.0:
		var k: float = (z + 3.0) / -12.0
		h = host.MISSION_PERCH_H - 15.0 * (k * k * (3.0 - 2.0 * k))
	elif z > -155.0:
		var k2: float = (z + 15.0) / -140.0
		h = (host.MISSION_PERCH_H - 15.0) * (1.0 - k2 * k2 * (3.0 - 2.0 * k2))
	# The spur narrows to a nose: ground falls away on both flanks of the lane.
	if h > 0.0:
		h *= 1.0 - 0.55 * smoothstep(9.0, 75.0, absf(x))
	# Rim wall: only broad wavelengths survive the 12 m grid. A 100 m sine here
	# aliased into a sawtooth skyline, so the profile is two low harmonics (the
	# shorter one ~ 300 m) and the ramps are 190 m wide, which reads as ridges
	# rather than spikes. Crests stay >= 60 m above the valley floor so the
	# mesh edge is always hidden behind them from the 47.8 m eye.
	var rim := 0.0
	rim = maxf(rim, smoothstep(240.0, 430.0, absf(x)))
	rim = maxf(rim, smoothstep(820.0, 990.0, -z))
	if z > 0.0:
		# Rear rim moved out to z 150-300 so it closes the back valley instead
		# of swallowing it: floor 10.5 m at z 140, crest 138 m at z 300.
		rim = maxf(rim, smoothstep(150.0, 300.0, z) * 0.70)
	if rim <= 0.0:
		return h
	var n := 0.5 + 0.34 * sin(x * 0.0071 + 1.3) * sin(z * 0.0061 + 0.4) + 0.12 * sin(x * 0.0165 + z * 0.0129 + 2.1)
	return h + rim * (60.0 + 170.0 * clampf(n, 0.0, 1.0))


func _mission_height(x: float, z: float) -> float:
	# Height of the RENDERED terrain, not the analytic field: the mesh is a 12 m
	# grid, so between vertices the visible surface is one of the cell's two flat
	# triangles, which sits up to 4.5 m off the smooth _mission_h on the cliff lip
	# (and ~0.4 m on the rear flank). Trees, grass, boulders, stakes and the
	# player's feet sample this so nothing floats above or sinks into the ground.
	var fx := clampf((x - host.MISSION_X0) / host.MISSION_STEP, 0.0, float(host.MISSION_NX - 1) - 0.0001)
	var fz := clampf((z - host.MISSION_Z0) / host.MISSION_STEP, 0.0, float(host.MISSION_NZ - 1) - 0.0001)
	var i := int(fx)
	var j := int(fz)
	var tx := fx - float(i)
	var tz := fz - float(j)
	var xa = host.MISSION_X0 + float(i) * host.MISSION_STEP
	var za = host.MISSION_Z0 + float(j) * host.MISSION_STEP
	var ha := _mission_h(xa, za)
	var hb := _mission_h(xa + host.MISSION_STEP, za)
	var hc := _mission_h(xa + host.MISSION_STEP, za + host.MISSION_STEP)
	var hd := _mission_h(xa, za + host.MISSION_STEP)
	if tx >= tz:
		# Triangle a-b-c: the tx >= tz half of the cell (diagonal a-c).
		return ha + (hb - ha) * tx + (hc - hb) * tz
	# Triangle a-c-d: the tx < tz half.
	return ha + (hc - hd) * tx + (hd - ha) * tz


func _build_mission_terrain(parent: Node3D) -> void:
	# 12 m grid, 83 x 126 vertices (x -492..492, z -1020..480, extended south to
	# carry the back valley and the rear rim; 12 m is the
	# coarsest cell that still gives a clean cliff lip at the perch pad and a
	# dead-flat floor (vertices at z = -300, -312 ... are all y = 0 between the
	# walls). Per-vertex normals come from the analytic gradient.
	var x0 = host.MISSION_X0
	var z0 = host.MISSION_Z0
	var step = host.MISSION_STEP
	var nx = host.MISSION_NX
	var nz = host.MISSION_NZ
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var faces := PackedVector3Array()
	var idx := PackedInt32Array()
	verts.resize(nx * nz)
	norms.resize(nx * nz)
	for j in nz:
		var z = z0 + float(j) * step
		for i in nx:
			var x = x0 + float(i) * step
			var y := _mission_h(x, z)
			verts[j * nx + i] = Vector3(x, y, z)
			var e := 3.0
			var hx := _mission_h(x + e, z) - _mission_h(x - e, z)
			var hz := _mission_h(x, z + e) - _mission_h(x, z - e)
			norms[j * nx + i] = Vector3(-hx, 2.0 * e, -hz).normalized()
	for j in nz - 1:
		for i in nx - 1:
			var a = j * nx + i
			var b = a + 1
			var c = a + nx + 1
			var d = a + nx
			# Godot front faces are clockwise: a, b, c reads clockwise from above
			# (+x right, +z toward the bottom of the screen).
			idx.append(a)
			idx.append(b)
			idx.append(c)
			idx.append(a)
			idx.append(c)
			idx.append(d)
			faces.append(verts[a])
			faces.append(verts[b])
			faces.append(verts[c])
			faces.append(verts[a])
			faces.append(verts[c])
			faces.append(verts[d])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var tsh := Shader.new()
	tsh.code = Shaders.MISSION_TERRAIN_SHADER
	var tmat := ShaderMaterial.new()
	tmat.shader = tsh
	Shaders.bind(tmat, "grass", "grass")
	Shaders.bind(tmat, "rock", "rock")
	Shaders.bind(tmat, "snow", "snow")
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = tmat
	parent.add_child(mi)
	# Concave collider for the player's footing and for every shot that misses
	# a hostile: tagged "dirt" so the existing impact handler plays the thud and
	# applies the same distance loudness trim. Layer 0 until the map is shown.
	var sb := StaticBody3D.new()
	sb.collision_layer = 0
	sb.collision_mask = 0
	sb.set_meta("surface", "dirt")
	var cs := CollisionShape3D.new()
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	cs.shape = shape
	sb.add_child(cs)
	parent.add_child(sb)
	host._base_solids.append(sb)


func _build_mission_map() -> void:
	# Built once at boot under `base_root`, hidden until the mission starts, so
	# free practice and the qualification course keep the flat range untouched.
	host.base_root = Node3D.new()
	host.base_root.name = "MissionWorld"
	host.base_root.visible = false
	host.add_child(host.base_root)
	var r = host.base_root
	# Albedos are kept low on purpose: sun energy 1.58 + exposure 1.18 push a
	# 0.36 albedo to ~0.9 sRGB in the scope, so the 0.56 concrete / 0.61 sand
	# walls read as blown-white. Halved here to sit at 0.65-0.85 on screen.
	# Concrete, roofs, gravel and tarmac go through WEATHER_SHADER (same base
	# albedos as before) so the compound reads as weathered material instead of
	# flat paint at scope zoom; props keep the plain _mat.
	var wsh := Shader.new()
	wsh.code = Shaders.WEATHER_SHADER
	host._mm = {
		"concrete": host._weather_mat(wsh, Color(0.265, 0.252, 0.222), 0, Color(0.20, 0.19, 0.17), 0.93, Color(0.30, 0.17, 0.09)),
		"concrete_dk": host._weather_mat(wsh, Color(0.170, 0.166, 0.150), 0, Color(0.13, 0.125, 0.115), 0.93, Color(0.30, 0.17, 0.09)),
		"tarmac": host._weather_mat(wsh, Color(0.082, 0.086, 0.096), 3, Color(0.20, 0.19, 0.17), 0.90, Color(0.30, 0.17, 0.09)),
		"wall": host._weather_mat(wsh, Color(0.33, 0.285, 0.205), 0, Color(0.22, 0.19, 0.14), 0.94, Color(0.30, 0.17, 0.09)),
		"roof_olive": host._weather_mat(wsh, Color(0.135, 0.155, 0.118), 1, Color(0.20, 0.19, 0.17), 0.82, Color(0.24, 0.16, 0.09)),
		"roof_rust": host._weather_mat(wsh, Color(0.265, 0.170, 0.115), 1, Color(0.20, 0.19, 0.17), 0.86, Color(0.33, 0.17, 0.08)),
		"olive": host._mat(Color(0.25, 0.27, 0.175), 0.88),
		"olive_dk": host._mat(Color(0.145, 0.16, 0.115), 0.88),
		"tank": host._mat(Color(0.60, 0.60, 0.55), 0.64),
		"blue": host._mat(Color(0.12, 0.22, 0.32), 0.72),
		"red": host._mat(Color(0.44, 0.15, 0.11), 0.78),
		"glass": host._mat(Color(0.045, 0.065, 0.080), 0.22, 0.45),
		"hazard": host._mat(Color(0.64, 0.47, 0.07), 0.82),
		"rubber": host._mat(Color(0.045, 0.045, 0.050), 0.96),
		"white": host._mat(Color(0.66, 0.65, 0.60), 0.74),
		"metal": host._mat(Color(0.10, 0.11, 0.115), 0.50, 0.45),
		"gravel": host._weather_mat(wsh, Color(0.112, 0.098, 0.076), 2, Color(0.20, 0.19, 0.17), 0.95, Color(0.30, 0.17, 0.09)),
		"sand": host._mat(Color(0.31, 0.26, 0.17), 0.97),
		"crate": host._mat(Color(0.26, 0.20, 0.12), 0.95),
	}
	_build_mission_terrain(r)
	_build_mission_base(r)
	_build_mission_vegetation(r)
	_build_mission_grass(r)
	_build_climb_rig(r)


func _base_box(parent: Node, size: Vector3, pos: Vector3, mat: Material, solid: bool = false, surface: String = "rock", rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi = host._box(parent, size, pos, mat, rot_deg)
	if solid:
		_base_solid(parent, size, pos, surface, rot_deg)
	return mi


func _base_solid(parent: Node, size: Vector3, pos: Vector3, surface: String, rot_deg: Vector3 = Vector3.ZERO) -> StaticBody3D:
	# Colliders for walls and buildings so a miss that hits the base thuds
	# against it (and counts as a miss) instead of passing through. Layer 0 at
	# build time; _set_mission_map turns them on with the map.
	var sb := StaticBody3D.new()
	sb.collision_layer = 0
	sb.collision_mask = 0
	sb.set_meta("surface", surface)
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	sb.add_child(cs)
	parent.add_child(sb)
	sb.position = pos
	sb.rotation_degrees = rot_deg
	host._base_solids.append(sb)
	return sb


func _base_prism(parent: Node, base_z: float, height: float, depth_x: float, pos: Vector3, mat: Material) -> void:
	# Gable roof: a triangular prism with its ridge along X.
	var pm := PrismMesh.new()
	pm.size = Vector3(base_z, height, depth_x)
	var pmi := MeshInstance3D.new()
	pmi.mesh = pm
	pmi.material_override = mat
	pmi.rotation_degrees = Vector3(0.0, 90.0, 0.0)
	pmi.position = pos
	parent.add_child(pmi)


func _base_barracks(r: Node3D, pos: Vector3, roof: Material) -> void:
	# Base rework (2026-12-18): footing plinth, overhanging eave fascia, ridge
	# cap and roof ribs, framed windows with sills, a door with a canopy and a
	# wall lamp. The box is now the same size as before behind the detail.
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	var dark: Material = host._mm["olive_dk"]
	var concrete: Material = host._mm["concrete"]
	var concrete_dk: Material = host._mm["concrete_dk"]
	_base_box(root, Vector3(30.5, 0.5, 8.5), Vector3(0.0, 0.25, 0.0), concrete_dk, true, "rock")
	_base_box(root, Vector3(30.0, 3.9, 8.0), Vector3(0.0, 2.2, 0.0), host._mm["wall"], true, "wood")
	_base_prism(root, 8.24, 1.95, 30.3, Vector3(0.0, 4.95, 0.0), roof)
	host._box(root, Vector3(30.9, 0.22, 8.9), Vector3(0.0, 4.16, 0.0), dark)
	host._cyl(root, 0.14, 30.9, Vector3(0.0, 5.95, 0.0), Vector3(0.0, 0.0, 90.0), roof)
	# Roof ribs run down the slope at atan(1.95 / 4.12) = 25.3 deg.
	for i in 7:
		var rx := -12.6 + float(i) * 4.2
		for sgn in [-1.0, 1.0]:
			var sd: float = sgn
			host._box(root, Vector3(0.10, 0.09, 4.5), Vector3(rx, 4.99, sd * 2.04), roof, Vector3(sd * 25.3, 0.0, 0.0))
	# Roof vents: a pair of short stacks near the ridge.
	for vx in [-9.0, 9.0]:
		host._box(root, Vector3(0.55, 0.65, 0.55), Vector3(vx, 5.55, -1.55), concrete_dk)
		host._box(root, Vector3(0.75, 0.10, 0.75), Vector3(vx, 5.90, -1.55), dark)
	# Windows: frame behind, glass proud, mullion and sill.
	for i in 5:
		var wx := -12.0 + float(i) * 6.0
		host._box(root, Vector3(1.92, 1.42, 0.16), Vector3(wx, 2.7, 4.00), dark)
		host._box(root, Vector3(1.7, 1.2, 0.12), Vector3(wx, 2.7, 4.03), host._mm["glass"])
		host._box(root, Vector3(0.07, 1.2, 0.03), Vector3(wx, 2.7, 4.10), dark)
		host._box(root, Vector3(2.05, 0.10, 0.24), Vector3(wx, 1.97, 4.06), concrete)
	# Door: frame, leaf, canopy and a bulkhead lamp on the right of the frame.
	host._box(root, Vector3(1.34, 2.30, 0.14), Vector3(0.0, 1.16, 4.02), dark)
	host._box(root, Vector3(1.06, 2.08, 0.08), Vector3(0.0, 1.04, 4.06), host._mm["olive"])
	host._box(root, Vector3(0.10, 0.10, 0.05), Vector3(0.36, 1.02, 4.11), host._mm["metal"])
	host._box(root, Vector3(2.0, 0.14, 1.15), Vector3(0.0, 2.44, 4.58), dark)
	host._box(root, Vector3(0.16, 0.11, 0.13), Vector3(0.86, 2.62, 4.06), host._mm["white"])
	# Side: AC condenser with a grille and a drain pipe at the corner.
	# Side wall: AC condenser with a grille and a downpipe at the corner.
	host._box(root, Vector3(0.55, 0.75, 1.1), Vector3(15.15, 2.5, -1.6), concrete)
	host._box(root, Vector3(0.06, 0.55, 0.9), Vector3(15.44, 2.5, -1.6), dark)
	host._cyl(root, 0.08, 3.9, Vector3(15.10, 1.95, 3.85), Vector3.ZERO, dark)


func _base_hangar(r: Node3D, pos: Vector3, roof: Material) -> void:
	# Base rework (2026-12-18): plinth, eave fascia, ribbed roof with a ridge cap
	# and vents, side windows beside the hangar mouth, door lamps. Same footprint.
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	var dark: Material = host._mm["olive_dk"]
	var concrete: Material = host._mm["concrete"]
	var concrete_dk: Material = host._mm["concrete_dk"]
	_base_box(root, Vector3(36.6, 0.55, 24.6), Vector3(0.0, 0.275, 0.0), concrete_dk, true, "rock")
	_base_box(root, Vector3(36.0, 7.6, 24.0), Vector3(0.0, 4.25, 0.0), concrete, true, "rock")
	_base_prism(root, 24.0, 4.6, 36.4, Vector3(0.0, 10.3, 0.0), roof)
	host._box(root, Vector3(36.9, 0.26, 24.9), Vector3(0.0, 8.02, 0.0), dark)
	host._cyl(root, 0.18, 36.9, Vector3(0.0, 12.66, 0.0), Vector3(0.0, 0.0, 90.0), roof)
	# Roof ribs: slope atan(4.6 / 12.0) = 21.0 deg, slope length 12.85 m.
	for i in 9:
		var rx := -16.0 + float(i) * 4.0
		for sgn in [-1.0, 1.0]:
			var sd: float = sgn
			host._box(root, Vector3(0.12, 0.10, 12.9), Vector3(rx, 10.31, sd * 6.0), roof, Vector3(sd * 21.0, 0.0, 0.0))
	# Ridge turbine vents.
	for vx in [-10.0, 10.0]:
		host._cyl(root, 0.55, 0.85, Vector3(vx, 12.95, 0.0), Vector3.ZERO, concrete_dk)
		host._ball(root, 0.55, Vector3(vx, 13.45, 0.0), dark, Vector3(1.0, 0.55, 1.0))
	# Dark hangar mouth with a yellow hazard frame on the face toward the shooter.
	host._box(root, Vector3(24.0, 6.2, 0.2), Vector3(0.0, 3.3, 12.05), host._mm["glass"])
	host._box(root, Vector3(28.0, 0.4, 0.36), Vector3(0.0, 6.55, 12.15), host._mm["hazard"])
	for sx in [-13.6, 13.6]:
		host._box(root, Vector3(0.4, 6.6, 0.36), Vector3(sx, 3.3, 12.15), host._mm["hazard"])
	# High windows on the flanking wall at the mouth, frames and sills.
	for wx in [-16.2, 16.2]:
		host._box(root, Vector3(1.7, 2.0, 0.16), Vector3(wx, 4.4, 12.02), dark)
		host._box(root, Vector3(1.45, 1.75, 0.12), Vector3(wx, 4.4, 12.05), host._mm["glass"])
		host._box(root, Vector3(0.07, 1.75, 0.03), Vector3(wx, 4.4, 12.12), dark)
	# Lamps over the mouth corners and a downpipe at the left corner.
	for lx in [-11.6, 11.6]:
		host._box(root, Vector3(0.22, 0.14, 0.18), Vector3(lx, 7.05, 12.20), host._mm["white"])
	host._cyl(root, 0.09, 7.4, Vector3(-18.2, 4.2, 12.10), Vector3.ZERO, dark)


func _base_tower(r: Node3D, pos: Vector3) -> void:
	# Base rework (2026-12-18): ladder with rungs, platform railing, a searchlight
	# slung under the deck and a whip antenna on the roof, so the tower reads as a
	# manned post rather than an empty bucket.
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	var dark: Material = host._mm["olive_dk"]
	for lx in [-1.5, 1.5]:
		for lz in [-1.5, 1.5]:
			host._cyl(root, 0.16, 7.4, Vector3(lx, 3.7, lz), Vector3.ZERO, dark)
	for lv in 2:
		for sgn in [-1.0, 1.0]:
			var sd: float = sgn
			host._limb(root, Vector3(-1.5, 1.0 + lv * 2.8, sd * 1.5), Vector3(1.5, 3.2 + lv * 2.8, sd * 1.5), 0.07, 0.07, dark)
			host._limb(root, Vector3(sd * 1.5, 1.0 + lv * 2.8, -1.5), Vector3(sd * 1.5, 3.2 + lv * 2.8, 1.5), 0.07, 0.07, dark)
	host._box(root, Vector3(4.2, 0.28, 4.2), Vector3(0.0, 7.5, 0.0), host._mm["concrete_dk"])
	# Railing: four rails on corner posts.
	for y in [7.95, 8.45]:
		for sgn in [-1.0, 1.0]:
			var sd: float = sgn
			host._box(root, Vector3(4.1, 0.07, 0.07), Vector3(0.0, y, sd * 2.02), dark)
			host._box(root, Vector3(0.07, 0.07, 4.1), Vector3(sd * 2.02, y, 0.0), dark)
	for px in [-2.0, 0.0, 2.0]:
		for pz in [-2.0, 2.0]:
			host._box(root, Vector3(0.08, 1.0, 0.08), Vector3(px, 7.85, pz), dark)
	for pz in [-2.0, 0.0, 2.0]:
		for px in [-2.0, 2.0]:
			host._box(root, Vector3(0.08, 1.0, 0.08), Vector3(px, 7.85, pz), dark)
	host._cyl(root, 2.0, 2.2, Vector3(0.0, 8.8, 0.0), Vector3.ZERO, host._mm["olive"])
	host._cyl(root, 2.4, 0.35, Vector3(0.0, 10.05, 0.0), Vector3.ZERO, dark)
	host._box(root, Vector3(2.6, 0.9, 0.14), Vector3(0.0, 9.05, 1.95), host._mm["glass"])
	host._box(root, Vector3(2.8, 0.10, 0.30), Vector3(0.0, 9.55, 2.12), dark)
	# Searchlight under the deck, facing outward.
	host._box(root, Vector3(0.16, 0.22, 0.16), Vector3(0.0, 7.30, 1.70), host._mm["metal"])
	host._box(root, Vector3(0.36, 0.30, 0.44), Vector3(0.0, 7.16, 1.95), host._mm["metal"])
	host._box(root, Vector3(0.26, 0.22, 0.05), Vector3(0.0, 7.16, 2.18), host._mm["white"])
	# Ladder up the front face (-z, away from the compound): rails and rungs.
	for lx in [-0.26, 0.26]:
		host._cyl(root, 0.035, 7.0, Vector3(lx, 3.5, -1.72), Vector3.ZERO, host._mm["metal"])
	for ri in 18:
		host._box(root, Vector3(0.52, 0.045, 0.045), Vector3(0.0, 0.55 + float(ri) * 0.37, -1.72), host._mm["metal"])
	# Whip antenna on the roof.
	host._cyl(root, 0.025, 2.3, Vector3(0.7, 11.3, -0.6), Vector3.ZERO, host._mm["metal"])
	host._ball(root, 0.07, Vector3(0.7, 12.45, -0.6), host._mm["hazard"])


func _base_watertower(r: Node3D, pos: Vector3) -> void:
	# Base rework (2026-12-18): a 22 m water tower gives the compound a landmark
	# that reads from the perch. Legs splay 3.4 m -> 2.0 m, braced at two levels.
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	var dark: Material = host._mm["olive_dk"]
	var concrete: Material = host._mm["concrete"]
	var tank: Material = host._mm["tank"]
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			host._limb(root, Vector3(sx * 3.4, 0.0, sz * 3.4), Vector3(sx * 2.0, 15.6, sz * 2.0), 0.26, 0.14, dark)
	for lv in [5.4, 10.6]:
		var lv_f: float = lv
		var lr: float = 3.4 - (3.4 - 2.0) * (lv_f / 15.6)
		for sgn in [-1.0, 1.0]:
			var sd: float = sgn
			host._limb(root, Vector3(-lr, lv, sd * lr), Vector3(lr, lv + 0.4, sd * lr), 0.07, 0.07, dark)
			host._limb(root, Vector3(sd * lr, lv, -lr), Vector3(sd * lr, lv + 0.4, lr), 0.07, 0.07, dark)
	# Central riser and the cross-bracing on each face.
	host._cyl(root, 0.32, 15.6, Vector3(0.0, 7.8, 0.0), Vector3.ZERO, concrete)
	for sd2 in [-1.0, 1.0]:
		var sd: float = sd2
		host._limb(root, Vector3(-3.4, 0.3, sd * 3.4), Vector3(2.0, 15.4, sd * 2.0), 0.055, 0.055, dark)
		host._limb(root, Vector3(3.4, 0.3, sd * 3.4), Vector3(-2.0, 15.4, sd * 2.0), 0.055, 0.055, dark)
		host._limb(root, Vector3(sd * 3.4, 0.3, -3.4), Vector3(sd * 2.0, 15.4, 2.0), 0.055, 0.055, dark)
		host._limb(root, Vector3(sd * 3.4, 0.3, 3.4), Vector3(sd * 2.0, 15.4, -2.0), 0.055, 0.055, dark)
	# Tank: platform ring, drum, conical roof, finial.
	host._cyl(root, 4.3, 0.35, Vector3(0.0, 15.75, 0.0), Vector3.ZERO, dark)
	# Collider is a box; the drum itself is the cylinder so it reads round.
	_base_solid(root, Vector3(7.4, 6.4, 7.4), Vector3(0.0, 19.1, 0.0), "steel")
	host._cyl(root, 3.85, 6.4, Vector3(0.0, 19.1, 0.0), Vector3.ZERO, tank)
	for by in [16.3, 22.0]:
		host._cyl(root, 3.93, 0.28, Vector3(0.0, by, 0.0), Vector3.ZERO, dark)
	host._cyl(root, 0.55, 3.2, Vector3(0.0, 23.85, 0.0), Vector3.ZERO, dark)
	host._ball(root, 0.55, Vector3(0.0, 25.5, 0.0), host._mm["hazard"])
	# Access ladder up the drum side, from the platform ring to the roof.
	for lz in [-0.26, 0.26]:
		host._cyl(root, 0.04, 6.6, Vector3(3.98, 19.1, lz), Vector3.ZERO, host._mm["metal"])
	for ri in 16:
		host._box(root, Vector3(0.05, 0.05, 0.52), Vector3(3.98, 16.1 + float(ri) * 0.40, 0.0), host._mm["metal"])


func _base_tank(r: Node3D, pos: Vector3) -> void:
	host._cyl(r, 5.5, 10.5, pos + Vector3(0.0, 5.25, 0.0), Vector3.ZERO, host._mm["tank"])
	host._cyl(r, 5.64, 0.5, pos + Vector3(0.0, 1.8, 0.0), Vector3.ZERO, host._mm["concrete_dk"])
	host._cyl(r, 5.64, 0.5, pos + Vector3(0.0, 8.8, 0.0), Vector3.ZERO, host._mm["concrete_dk"])
	host._cyl(r, 5.60, 1.1, pos + Vector3(0.0, 7.5, 0.0), Vector3.ZERO, host._mm["red"])
	host._ball(r, 5.5, pos + Vector3(0.0, 10.5, 0.0), host._mm["tank"], Vector3(1.0, 0.42, 1.0))
	host._cyl(r, 0.32, 1.4, pos + Vector3(0.0, 12.1, 0.0), Vector3.ZERO, host._mm["metal"])


func _base_container(r: Node3D, pos: Vector3, yaw: float, mat: Material) -> void:
	var root := Node3D.new()
	root.position = pos
	root.rotation_degrees.y = yaw
	r.add_child(root)
	_base_box(root, Vector3(6.2, 2.55, 2.45), Vector3(0.0, 1.30, 0.0), mat, true, "steel")
	host._box(root, Vector3(6.28, 0.16, 2.53), Vector3(0.0, 2.62, 0.0), host._mm["concrete_dk"])


func _base_truck(r: Node3D, pos: Vector3, yaw: float, mat: Material) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	root.rotation_degrees.y = yaw
	r.add_child(root)
	var dark: Material = host._mm["olive_dk"]
	host._box(root, Vector3(2.5, 0.55, 8.3), Vector3(0.0, 1.0, 0.0), dark)
	host._box(root, Vector3(2.45, 2.35, 2.3), Vector3(0.0, 2.15, -2.95), mat)
	host._box(root, Vector3(2.1, 0.85, 0.14), Vector3(0.0, 2.65, -4.12), host._mm["glass"])
	host._box(root, Vector3(2.55, 1.25, 5.4), Vector3(0.0, 1.95, 1.35), mat)
	host._box(root, Vector3(2.75, 0.16, 5.9), Vector3(0.0, 2.68, 1.3), dark)
	for wz in [-3.1, 0.4, 2.6]:
		for wx in [-1.18, 1.18]:
			host._cyl(root, 0.58, 0.36, Vector3(wx, 0.58, wz), Vector3(0.0, 0.0, 90.0), host._mm["rubber"])
	return root


func _base_heli(r: Node3D, pos: Vector3, yaw: float) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	root.rotation_degrees.y = yaw
	r.add_child(root)
	host._box(root, Vector3(2.6, 2.5, 7.6), Vector3(0.0, 2.6, 0.0), host._mm["olive"])
	host._ball(root, 1.3, Vector3(0.0, 2.7, -4.0), host._mm["glass"], Vector3(1.0, 0.95, 1.3))
	host._box(root, Vector3(0.55, 0.75, 6.4), Vector3(0.0, 3.15, 6.4), host._mm["olive"])
	host._box(root, Vector3(0.14, 2.4, 1.5), Vector3(0.0, 4.2, 9.3), host._mm["olive_dk"], Vector3(-22.0, 0.0, 0.0))
	host._cyl(root, 0.24, 0.9, Vector3(0.0, 4.15, 0.0), Vector3.ZERO, host._mm["olive_dk"])
	var rotor := Node3D.new()
	rotor.position = Vector3(0.0, 4.72, 0.0)
	root.add_child(rotor)
	host._box(rotor, Vector3(15.4, 0.07, 0.44), Vector3.ZERO, host._mm["olive_dk"])
	host._box(rotor, Vector3(0.44, 0.07, 15.4), Vector3(0.0, 0.04, 0.0), host._mm["olive_dk"])
	for sx in [-1.35, 1.35]:
		host._limb(root, Vector3(sx, 1.55, 1.9), Vector3(sx * 1.25, 0.22, 1.3), 0.09, 0.09, host._mm["olive_dk"])
		host._limb(root, Vector3(sx, 1.55, -1.9), Vector3(sx * 1.25, 0.22, -1.3), 0.09, 0.09, host._mm["olive_dk"])
		host._box(root, Vector3(0.16, 0.14, 4.6), Vector3(sx * 1.25, 0.2, 0.0), host._mm["olive_dk"])
	return rotor


func _base_radar(r: Node3D, pos: Vector3) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	host._cyl(root, 0.55, 3.4, Vector3(0.0, 1.7, 0.0), Vector3.ZERO, host._mm["metal"])
	var head := Node3D.new()
	head.position = Vector3(0.0, 4.35, 0.0)
	root.add_child(head)
	var dish = host._ball(head, 2.1, Vector3(0.0, 0.0, 0.3), host._mm["white"], Vector3(1.0, 34.0 / 100.0, 1.0))
	dish.rotation_degrees = Vector3(58.0, 0.0, 0.0)
	host._limb(head, Vector3(0.0, 0.55, 0.35), Vector3(0.0, 1.25, 2.0), 0.07, 0.03, host._mm["metal"])
	return head


func _build_mission_base(r: Node3D) -> void:
	var concrete: Material = host._mm["concrete"]
	var concrete_dk: Material = host._mm["concrete_dk"]
	var tarmac: Material = host._mm["tarmac"]
	var wall: Material = host._mm["wall"]
	var roof_olive: Material = host._mm["roof_olive"]
	var roof_rust: Material = host._mm["roof_rust"]
	var olive: Material = host._mm["olive"]
	var glass: Material = host._mm["glass"]
	var hazard: Material = host._mm["hazard"]

	# Roads and the parade ground are 8 cm slabs centred on the floor (top at
	# +0.04 m): never coplanar with the terrain, and 4 cm is under half a pixel
	# from the perch, so nobody's boots visibly sink in.
	# Inside the walls everything is a gravel apron (0.06 thick, top 0.03) so the
	# compound reads as built-up ground against the green valley; tarmac roads
	# sit 3 cm prouder (top 0.06) and the parade 4 cm prouder again (top 0.08).
	host._box(r, Vector3(346.0, 0.06, 408.0), Vector3(0.0, 0.0, -500.0), host._mm["gravel"])
	host._box(r, Vector3(340.0, 0.08, 9.0), Vector3(0.0, 0.02, -311.0), tarmac)
	host._box(r, Vector3(340.0, 0.08, 9.0), Vector3(0.0, 0.02, -690.0), tarmac)
	host._box(r, Vector3(9.0, 0.08, 385.0), Vector3(-165.0, 0.02, -500.0), tarmac)
	host._box(r, Vector3(9.0, 0.08, 385.0), Vector3(165.0, 0.02, -500.0), tarmac)
	host._box(r, Vector3(10.0, 0.08, 385.0), Vector3(0.0, 0.02, -500.0), tarmac)
	host._box(r, Vector3(96.0, 0.08, 64.0), Vector3(0.0, 0.04, -452.0), concrete_dk)
	host._box(r, Vector3(14.0, 0.08, 46.0), Vector3(0.0, 0.0, -268.0), tarmac)
	for i in 36:
		host._box(r, Vector3(0.35, 0.02, 4.0), Vector3(0.0, 0.095, -318.0 - float(i) * 10.0), hazard)

	# Perimeter wall: 3.6 m tall, capped, buttressed every 25 m, gate in the
	# middle of the near side (z = -295) with a 48 m opening.
	_base_box(r, Vector3(0.6, 3.6, 410.0), Vector3(-175.0, 1.8, -500.0), wall, true, "rock")
	_base_box(r, Vector3(0.6, 3.6, 410.0), Vector3(175.0, 1.8, -500.0), wall, true, "rock")
	_base_box(r, Vector3(149.0, 3.6, 0.6), Vector3(-100.5, 1.8, -295.0), wall, true, "rock")
	_base_box(r, Vector3(149.0, 3.6, 0.6), Vector3(100.5, 1.8, -295.0), wall, true, "rock")
	_base_box(r, Vector3(350.0, 3.6, 0.6), Vector3(0.0, 1.8, -705.0), wall, true, "rock")
	host._box(r, Vector3(0.82, 0.34, 410.4), Vector3(-175.0, 3.72, -500.0), concrete_dk)
	host._box(r, Vector3(0.82, 0.34, 410.4), Vector3(175.0, 3.72, -500.0), concrete_dk)
	host._box(r, Vector3(350.4, 0.34, 0.82), Vector3(0.0, 3.72, -705.0), concrete_dk)
	host._box(r, Vector3(149.4, 0.34, 0.82), Vector3(-100.5, 3.72, -295.0), concrete_dk)
	host._box(r, Vector3(149.4, 0.34, 0.82), Vector3(100.5, 3.72, -295.0), concrete_dk)
	for px in [-150.0, -125.0, -100.0, -75.0, -50.0, 50.0, 75.0, 100.0, 125.0, 150.0]:
		host._box(r, Vector3(0.95, 4.3, 0.95), Vector3(px, 2.15, -295.0), concrete)
		host._box(r, Vector3(1.15, 0.28, 1.15), Vector3(px, 4.44, -295.0), concrete_dk)
	for pz in [-320.0, -345.0, -370.0, -395.0, -420.0, -445.0, -470.0, -495.0, -520.0, -545.0, -570.0, -595.0, -620.0, -645.0, -670.0, -695.0]:
		host._box(r, Vector3(0.95, 4.3, 0.95), Vector3(-175.0, 2.15, pz), concrete)
		host._box(r, Vector3(1.15, 0.28, 1.15), Vector3(-175.0, 4.44, pz), concrete_dk)
		host._box(r, Vector3(0.95, 4.3, 0.95), Vector3(175.0, 2.15, pz), concrete)
		host._box(r, Vector3(1.15, 0.28, 1.15), Vector3(175.0, 4.44, pz), concrete_dk)

	# Gatehouse: two towers, a beam across the road with the base name on it,
	# a barrier arm on the right jamb and a guard booth just outside.
	for gx in [-24.0, 24.0]:
		_base_box(r, Vector3(6.4, 8.0, 6.4), Vector3(gx, 4.0, -295.0), concrete, true, "rock")
		host._box(r, Vector3(7.4, 0.8, 7.4), Vector3(gx, 8.4, -295.0), concrete_dk)
		host._box(r, Vector3(4.6, 1.3, 6.6), Vector3(gx, 6.6, -295.0), glass)
	_base_box(r, Vector3(54.0, 1.3, 2.4), Vector3(0.0, 7.7, -295.0), concrete, true, "rock")
	host._box(r, Vector3(54.4, 0.22, 2.8), Vector3(0.0, 8.46, -295.0), hazard)
	host._box(r, Vector3(0.4, 1.3, 0.4), Vector3(14.0, 0.65, -291.0), concrete_dk)
	host._box(r, Vector3(13.0, 0.22, 0.22), Vector3(7.6, 1.15, -291.0), hazard)
	for bi in 3:
		host._box(r, Vector3(1.3, 0.30, 0.26), Vector3(3.6 + float(bi) * 4.0, 1.15, -291.0), host._mm["red"])
	_base_box(r, Vector3(3.4, 3.1, 3.4), Vector3(-30.0, 1.55, -288.0), concrete, true, "rock")
	host._box(r, Vector3(2.4, 1.1, 0.14), Vector3(-30.0, 2.05, -286.24), glass)
	var gate_sign := Label3D.new()
	gate_sign.text = "KESTREL VALLEY"
	gate_sign.font_size = 96
	gate_sign.pixel_size = 0.014
	gate_sign.modulate = Color(0.90, 0.89, 0.82)
	gate_sign.outline_size = 0
	gate_sign.double_sided = false
	gate_sign.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	gate_sign.position = Vector3(0.0, 7.7, -293.72)
	r.add_child(gate_sign)
	# Concrete bollards down both sides of the approach road outside the gate.
	for bz in [-284.0, -277.0, -270.0, -263.0, -256.0]:
		for bx in [-6.6, 6.6]:
			host._cyl(r, 0.34, 1.0, Vector3(bx, 0.5, bz), Vector3.ZERO, concrete_dk)

	# Barracks row on the left, hangars on the right: both set back from the
	# firing lane (|x| <= 48) so nothing masks a hostile.
	_base_barracks(r, Vector3(-120.0, 0.0, -365.0), roof_rust)
	_base_barracks(r, Vector3(-120.0, 0.0, -405.0), roof_olive)
	_base_barracks(r, Vector3(-120.0, 0.0, -445.0), roof_rust)
	_base_barracks(r, Vector3(-120.0, 0.0, -485.0), roof_olive)
	_base_hangar(r, Vector3(118.0, 0.0, -372.0), roof_olive)
	_base_hangar(r, Vector3(118.0, 0.0, -436.0), roof_rust)
	# Warehouse at the back left and a small block just inside the front-right
	# wall: both clear of the |x| <= 48 lane, like everything else.
	_base_hangar(r, Vector3(-74.0, 0.0, -632.0), roof_rust)
	_base_barracks(r, Vector3(66.0, 0.0, -338.0), roof_olive)

	# Guard towers inside the wall, either side of the gate sightline.
	_base_tower(r, Vector3(-160.0, 0.0, -312.0))
	_base_tower(r, Vector3(160.0, 0.0, -312.0))
	_base_beacon(r, Vector3(-160.0, 10.5, -312.0))
	_base_beacon(r, Vector3(160.0, 10.5, -312.0))

	# Control tower (62, -650) with the radar dish on the roof, 25 m to the
	# shaft; the dish spin is driven from _process.
	_base_box(r, Vector3(6.0, 17.0, 6.0), Vector3(62.0, 8.5, -650.0), concrete, true, "rock")
	host._box(r, Vector3(9.6, 2.6, 9.6), Vector3(62.0, 18.3, -650.0), glass)
	host._box(r, Vector3(9.8, 1.4, 9.8), Vector3(62.0, 20.3, -650.0), concrete)
	host._box(r, Vector3(10.6, 0.4, 10.6), Vector3(62.0, 21.2, -650.0), concrete_dk)
	host._radar_spinner = _base_radar(r, Vector3(62.0, 21.4, -650.0))

	# Fuel depot: four 11 m tanks in a bund on the far right of the lane.
	for tp in [Vector2(82.0, -628.0), Vector2(98.0, -628.0), Vector2(82.0, -650.0), Vector2(98.0, -650.0)]:
		_base_tank(r, Vector3(tp.x, 0.0, tp.y))
	_base_box(r, Vector3(44.0, 1.2, 0.4), Vector3(90.0, 0.6, -616.0), concrete, true, "rock")
	_base_box(r, Vector3(44.0, 1.2, 0.4), Vector3(90.0, 0.6, -662.0), concrete, true, "rock")
	_base_box(r, Vector3(0.4, 1.2, 46.0), Vector3(68.0, 0.6, -639.0), concrete, true, "rock")
	_base_box(r, Vector3(0.4, 1.2, 46.0), Vector3(112.0, 0.6, -639.0), concrete, true, "rock")
	host._cyl(r, 0.28, 38.0, Vector3(90.0, 1.4, -621.0), Vector3(0.0, 0.0, 90.0), host._mm["metal"])
	host._cyl(r, 0.28, 22.0, Vector3(72.0, 1.4, -639.0), Vector3(90.0, 0.0, 0.0), host._mm["metal"])

	host._add_mission_props(r)
	# Motor pool: stacked shipping containers at the back left.
	_base_container(r, Vector3(-128.0, 0.0, -612.0), 0.0, host._mm["blue"])
	_base_container(r, Vector3(-128.0, 0.0, -615.8), 0.0, host._mm["red"])
	_base_container(r, Vector3(-128.0, 2.72, -612.0), 0.0, host._mm["olive"])
	_base_container(r, Vector3(-116.0, 0.0, -634.0), 90.0, host._mm["olive"])
	_base_container(r, Vector3(-104.0, 0.0, -660.0), 0.0, host._mm["blue"])

	# Parked trucks and the one on the front-wall road patrol.
	_base_truck(r, Vector3(-88.0, 0.0, -560.0), 0.0, olive)
	_base_truck(r, Vector3(-88.0, 0.0, -590.0), 180.0, olive)
	_base_truck(r, Vector3(100.0, 0.0, -540.0), 90.0, olive)
	host._patrol_truck = _base_truck(r, Vector3(-120.0, 0.0, -690.0), 90.0, olive)

	# Helipad with a parked helicopter, rotors idling.
	host._cyl(r, 9.5, 0.10, Vector3(120.0, 0.03, -520.0), Vector3.ZERO, concrete_dk)
	host._cyl(r, 9.9, 0.06, Vector3(120.0, 0.01, -520.0), Vector3.ZERO, hazard)
	host._cyl(r, 6.0, 0.12, Vector3(120.0, 0.03, -520.0), Vector3.ZERO, host._mm["white"])
	host._rotor_spinner = _base_heli(r, Vector3(120.0, 0.08, -520.0), 20.0)

	# Floodlight poles at the parade-ground corners and the sentry post by the
	# gate approach (beside the 380 m hostile, off the lane).
	for lp in [Vector3(-52.0, 0.0, -420.0), Vector3(52.0, 0.0, -420.0), Vector3(-52.0, 0.0, -484.0), Vector3(52.0, 0.0, -484.0)]:
		host._cyl(r, 0.16, 9.4, lp + Vector3(0.0, 4.7, 0.0), Vector3.ZERO, concrete_dk)
		host._box(r, Vector3(1.8, 0.35, 0.7), lp + Vector3(0.0, 9.4, 0.3), host._mm["white"])
	_base_box(r, Vector3(2.2, 2.6, 2.2), Vector3(-19.6, 1.3, -381.4), wall, true, "wood")
	host._box(r, Vector3(2.5, 0.22, 2.5), Vector3(-19.6, 2.71, -381.4), roof_rust)
	host._box(r, Vector3(1.5, 0.85, 0.14), Vector3(-19.6, 1.72, -380.26), glass)

	# Cover a hostile can dive behind (MISSION_WALLS): sandbag emplacements on
	# the same 3.0 x 1.45 m footprint instead of loose concrete blast walls.
	for wp in host.MISSION_WALLS:
		_base_sandbags(r, wp)
		# Ammo crates beside the two nearer posts so they read as sentry posts.
		# Compound emplacements only (|x| < 40): outpost posts dress themselves,
		# and an auto crate stack beside them hid the hostile on the mark.
		if absf(wp.x) < 40.0:
			if wp.z > -500.0:
				_base_crates(r, Vector3(wp.x + 2.6, 0.0, wp.z + 0.6), 15.0)

	# ---- yard fill: a working base instead of a grey slab -------------------
	# The middle of the compound was an empty 96 x 64 m parade ground with the
	# four blast walls as its only furniture, which read through the scope as
	# a car park with random walls. Everything below is screened with
	# _yard_clear so it never masks one of the four hostiles from the pad.

	# Vehicle park on the parade ground: two ranks of trucks in painted bays.
	for side in [-1.0, 1.0]:
		var sd: float = side
		for i in 4:
			_base_truck(r, Vector3(sd * 39.5, 0.0, -428.0 - float(i) * 14.4), 0.0 if sd < 0.0 else 180.0, olive if (i % 2) == 0 else host._mm["olive_dk"])
		for k in 5:
			host._box(r, Vector3(0.14, 0.02, 56.0), Vector3(sd * (33.0 + float(k) * 3.25), 0.09, -452.0), hazard)

	# Tent rows: the field camp left of the parade ground and a store row
	# right of the avenue near the fuel depot.
	for i in 5:
		_base_tent(r, Vector3(-66.0, 0.0, -508.0 - float(i) * 9.0), 90.0)
	for i in 3:
		_base_tent(r, Vector3(66.0, 0.0, -588.0 - float(i) * 9.0), 90.0)

	# Flagpoles on the avenue (cloth waved from _process).
	_base_flagpole(r, Vector3(6.6, 0.0, -452.0))
	_base_flagpole(r, Vector3(-6.6, 0.0, -536.0))
	_base_flagpole(r, Vector3(6.4, 0.0, -604.0))

	# Clutter and furniture along the avenue: the corridor between the four
	# sightlines is 15-30 m wide, so this is where the scope actually looks.
	for wp in host.MISSION_WALLS:
		if absf(wp.x) < 40.0:
			_base_drums(r, Vector3(wp.x - 2.7, 0.0, wp.z + 0.5))
	for cpos in [Vector3(-11.0, 0.0, -424.0), Vector3(3.4, 0.0, -486.0), Vector3(-13.0, 0.0, -572.0), Vector3(6.0, 0.0, -640.0)]:
		var cp2: Vector3 = cpos
		if _yard_clear(cp2.x, cp2.z, 1.6):
			_base_crates(r, cp2, 12.0)
			_base_drums(r, Vector3(cp2.x + 2.0, 0.0, cp2.z + 1.0))
	for lp in [Vector3(-12.5, 0.0, -430.0), Vector3(6.8, 0.0, -520.0), Vector3(-15.0, 0.0, -600.0), Vector3(10.0, 0.0, -664.0)]:
		var lp3: Vector3 = lp
		if _yard_clear(lp3.x, lp3.z, 1.0):
			_base_light_pole(r, lp3, 0.0 if lp3.x < 0.0 else 180.0)

	# Checkpoint across the avenue at z = -408 (reworked 2026-12-18): a real
	# red/white striped boom on a counterweighted pivot post with a guard shack
	# on the right, instead of one flat yellow beam floating over the road.
	host._cyl(r, 0.34, 1.05, Vector3(-5.3, 0.52, -408.0), Vector3.ZERO, host._mm["concrete_dk"])
	host._cyl(r, 0.34, 1.05, Vector3(5.3, 0.52, -408.0), Vector3.ZERO, host._mm["concrete_dk"])
	host._box(r, Vector3(0.36, 1.30, 0.36), Vector3(5.05, 0.65, -408.0), host._mm["hazard"])
	host._box(r, Vector3(0.62, 0.44, 0.30), Vector3(4.82, 0.92, -408.0), host._mm["olive_dk"])
	for bi in 5:
		host._box(r, Vector3(1.72, 0.16, 0.16), Vector3(3.60 - float(bi) * 1.74, 1.02, -408.0), host._mm["red"] if (bi % 2) == 0 else host._mm["white"])
	host._box(r, Vector3(0.10, 0.34, 0.10), Vector3(4.35, 1.16, -408.0), host._mm["metal"])
	host._box(r, Vector3(1.5, 0.55, 0.08), Vector3(0.0, 1.75, -408.0), host._mm["white"])
	host._cyl(r, 0.07, 2.1, Vector3(0.0, 1.05, -408.0), Vector3.ZERO, host._mm["metal"])
	# Guard shack beside the boom: concrete box, roof lip, window, door, lamp.
	_base_box(r, Vector3(2.5, 2.5, 2.3), Vector3(8.3, 1.25, -405.8), host._mm["concrete"], true, "rock")
	host._box(r, Vector3(3.0, 0.16, 2.8), Vector3(8.3, 2.58, -405.8), host._mm["concrete_dk"])
	host._box(r, Vector3(1.55, 1.0, 0.10), Vector3(8.3, 1.65, -404.63), host._mm["glass"])
	host._box(r, Vector3(0.06, 1.0, 0.04), Vector3(8.3, 1.65, -404.57), host._mm["olive_dk"])
	host._box(r, Vector3(0.95, 1.95, 0.08), Vector3(7.16, 0.98, -404.68), host._mm["olive_dk"])
	host._box(r, Vector3(0.18, 0.11, 0.14), Vector3(8.3, 2.70, -404.70), host._mm["white"])

	# Water tower: a landmark on the left of the avenue, clear of the firing lane.
	_base_watertower(r, Vector3(-56.0, 0.0, -590.0))

	# Parked jeeps beside the avenue.
	_base_jeep(r, Vector3(6.2, 0.0, -486.0), 14.0, host._mm["olive_dk"])
	_base_jeep(r, Vector3(-11.5, 0.0, -560.0), -9.0, olive)

	# Crate dumps: only where the sightlines allow.
	for cpos in [Vector3(-30.0, 0.0, -508.0), Vector3(30.5, 0.0, -512.0), Vector3(-30.0, 0.0, -596.0), Vector3(33.0, 0.0, -566.0)]:
		var cp: Vector3 = cpos
		if _yard_clear(cp.x, cp.z, 2.5):
			_base_crates(r, cp, 20.0)

	# Container stack by the tents on the right, and two radio masts with
	# obstruction lights at the back-right and front-left corners.
	_base_container(r, Vector3(34.0, 0.0, -584.0), 90.0, host._mm["blue"])
	_base_container(r, Vector3(34.0, 0.0, -586.7), 90.0, host._mm["olive"])
	_base_container(r, Vector3(34.0, 0.0, -589.4), 90.0, host._mm["red"])
	_base_container(r, Vector3(34.0, 2.63, -587.0), 90.0, host._mm["blue"])
	_base_mast(r, Vector3(148.0, 0.0, -676.0), 22.0)
	_base_mast(r, Vector3(-150.0, 0.0, -330.0), 16.0)

	# Moving traffic: a jeep up and down the central avenue and one on the
	# front road inside the wall (positions set in _process).
	host._jeep_avenue = _base_jeep(r, Vector3(0.0, 0.0, -340.0), 0.0, olive)
	host._jeep_front = _base_jeep(r, Vector3(-140.0, 0.0, -311.0), 180.0, host._mm["olive_dk"])

	# Stage 1 outposts: the two sites outside the walls.
	_build_outposts(r)


func _build_outposts(r: Node3D) -> void:
	# Stage 1 (2026-12-18): outposts. Two small sites outside the compound's
	# walls, each with its own sandbag emplacements (MISSION_WALLS), a shelter
	# and one signature prop - a signal mast on the ridge, a barn, silo and wind
	# pump at the farm. Hostiles come from MISSION_ENEMIES unchanged.
	var timber: Material = host._mm["crate"]
	var roof_m: Material = host._mm["olive_dk"]
	var dark: Material = host._mm["olive_dk"]
	var concrete_dk: Material = host._mm["concrete_dk"]

	# --- Ridge listening post, east of the compound walls ------------------
	# Shelter sits 12 m behind the two marks so the hostiles stand in front of it
	# and the run to either sandbag wall never crosses a wall.
	var o1 := Vector3(205.0, 0.0, -314.0)
	# Timber shelter open to the valley (+z, toward the perch): two side walls,
	# back wall on the far side, slab roof with a hazard-painted front edge, and
	# a radio table inside.
	_base_box(r, Vector3(0.22, 2.35, 3.4), o1 + Vector3(-2.2, 1.175, 0.0), timber, true, "wood")
	_base_box(r, Vector3(0.22, 2.35, 3.4), o1 + Vector3(2.2, 1.175, 0.0), timber, true, "wood")
	_base_box(r, Vector3(4.6, 2.35, 0.22), o1 + Vector3(0.0, 1.175, -1.6), timber, true, "wood")
	host._box(r, Vector3(5.3, 0.18, 4.1), o1 + Vector3(0.0, 2.44, 0.0), roof_m)
	# Dark fascia instead of hazard paint: the ridge post is a listening post, not a gate.
	host._box(r, Vector3(5.1, 0.26, 0.14), o1 + Vector3(0.0, 2.55, 2.03), dark)
	host._box(r, Vector3(1.5, 0.08, 0.7), o1 + Vector3(-1.5, 0.95, -1.05), timber)
	for tx in [-2.1, -0.9]:
		host._box(r, Vector3(0.10, 0.92, 0.6), o1 + Vector3(tx, 0.46, -1.05), dark)
	host._box(r, Vector3(0.42, 0.34, 0.30), o1 + Vector3(-1.35, 1.16, -1.0), dark)
	host._cyl(r, 0.02, 1.5, o1 + Vector3(-1.12, 1.75, -1.0), Vector3.ZERO, host._mm["metal"])
	_base_mast(r, o1 + Vector3(3.4, 0.0, 1.2), 9.0)
	_base_crates(r, o1 + Vector3(-3.7, 0.0, 2.4), 20.0)
	_base_drums(r, o1 + Vector3(3.8, 0.0, 2.9))

	# --- Farm, west of the compound walls -----------------------------------
	var o2 := Vector3(-212.0, 0.0, -625.0)
	# Barn: stone plinth, timber walls, gable roof, dark door and two windows.
	_base_box(r, Vector3(9.6, 0.5, 6.6), o2 + Vector3(0.0, 0.25, -1.5), concrete_dk, true, "rock")
	_base_box(r, Vector3(9.2, 3.6, 6.2), o2 + Vector3(0.0, 2.3, -1.5), timber, true, "wood")
	_base_prism(r, 6.8, 2.3, 9.8, o2 + Vector3(0.0, 5.25, -1.5), roof_m)
	host._box(r, Vector3(2.6, 2.7, 0.14), o2 + Vector3(-2.4, 1.85, 1.68), dark)
	host._box(r, Vector3(2.2, 2.2, 0.10), o2 + Vector3(-2.4, 1.6, 1.72), timber)
	host._box(r, Vector3(0.9, 0.8, 0.12), o2 + Vector3(2.3, 3.1, 1.66), host._mm["glass"])
	_base_box(r, Vector3(0.14, 3.6, 0.14), o2 + Vector3(-2.4, 1.8, 1.78), dark, false)
	# Silo with a cap and a side pipe.
	host._cyl(r, 1.75, 7.2, Vector3(o2.x + 6.6, 3.6, o2.z - 4.2), Vector3.ZERO, host._mm["concrete"])
	host._cyl(r, 2.0, 0.26, Vector3(o2.x + 6.6, 7.35, o2.z - 4.2), Vector3.ZERO, dark)
	_base_prism(r, 3.6, 1.1, 3.6, Vector3(o2.x + 6.6, 7.5, o2.z - 4.2), roof_m)
	host._cyl(r, 0.18, 5.2, Vector3(o2.x + 5.0, 2.6, o2.z - 2.0), Vector3(0.0, 0.0, 26.0), host._mm["metal"])
	# Wind pump: four legs, head, six-blade wheel facing the valley (+z).
	var wm := Vector3(o2.x - 11.0, 0.0, o2.z - 15.0)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			host._limb(r, wm + Vector3(sx * 1.9, 0.0, sz * 1.9), wm + Vector3(sx * 0.35, 11.2, sz * 0.35), 0.08, 0.05, dark)
	for lv in [3.6, 7.4]:
		var lw: float = 1.9 - 1.55 * (lv / 11.2)
		for sgn in [-1.0, 1.0]:
			var sd: float = sgn
			host._limb(r, wm + Vector3(-lw, lv, sd * lw), wm + Vector3(lw, lv + 0.25, sd * lw), 0.05, 0.05, dark)
			host._limb(r, wm + Vector3(sd * lw, lv, -lw), wm + Vector3(sd * lw, lv + 0.25, lw), 0.05, 0.05, dark)
	host._box(r, Vector3(0.9, 0.75, 1.35), wm + Vector3(0.0, 11.55, 0.0), dark)
	host._box(r, Vector3(0.10, 0.10, 2.4), wm + Vector3(0.0, 11.5, 1.6), host._mm["metal"])
	host._box(r, Vector3(0.06, 0.95, 1.7), wm + Vector3(0.0, 11.75, 2.9), timber)
	for bi in 6:
		var ba: float = float(bi) * TAU / 6.0
		var bpos: Vector3 = wm + Vector3(sin(ba) * 1.55, 11.55 + cos(ba) * 1.55, 0.78)
		host._box(r, Vector3(0.46, 2.7, 0.07), bpos, host._mm["metal"], Vector3(0.0, 0.0, -rad_to_deg(ba)))
	host._cyl(r, 0.20, 0.34, wm + Vector3(0.0, 11.55, 0.80), Vector3(90.0, 0.0, 0.0), host._mm["metal"])
	# Paddock fence behind the barn: posts every 5 m with two rails.
	for fi in 11:
		host._box(r, Vector3(0.14, 1.25, 0.14), Vector3(o2.x - 25.0 + float(fi) * 5.0, 0.62, o2.z - 24.0), timber)
	for fy in [0.52, 1.0]:
		host._box(r, Vector3(50.0, 0.09, 0.07), Vector3(o2.x - 0.0, fy, o2.z - 24.0), timber)
	# Hay bales in the yard corner.
	for hb in [Vector3(o2.x + 2.0, 0.65, o2.z - 8.6), Vector3(o2.x + 2.9, 0.65, o2.z - 8.3), Vector3(o2.x + 2.4, 1.75, o2.z - 8.45)]:
		var hp: Vector3 = hb
		var bale = host._cyl(r, 0.62, 1.5, hp, Vector3(0.0, 0.0, 90.0), host._mm["sand"])
		bale.rotation_degrees = Vector3(0.0, 12.0, 90.0)
	_base_drums(r, Vector3(o2.x + 4.6, 0.0, o2.z + 2.4))

	# --- Roadblock on the approach track, north-west of the compound ---------
	# Gravel track running down the valley, a hazard-striped boom between two
	# jersey barriers, a guard booth, a container turned strongpoint, a truck,
	# a jeep, tent, light poles and a flagpole. Marks sit on z -244, the boom 1 m
	# in front of them and everything solid behind them.
	var o3 := Vector3(-140.0, 0.0, -244.0)
	# Track surface: lighter than the compound gravel (0.112) or the road reads
	# as wet mud from the perch.
	var track_m: Material = host._mat(Color(0.245, 0.212, 0.158), 0.96)
	host._box(r, Vector3(7.5, 0.06, 96.0), Vector3(o3.x, 0.03, o3.z + 6.0), track_m)
	# Jersey barriers flanking the road closure.
	_base_box(r, Vector3(0.62, 1.0, 2.4), Vector3(o3.x - 6.4, 0.5, o3.z + 5.4), concrete_dk, true, "rock", Vector3(0.0, 8.0, 0.0))
	_base_box(r, Vector3(0.62, 1.0, 2.4), Vector3(o3.x + 6.2, 0.5, o3.z + 5.2), concrete_dk, true, "rock", Vector3(0.0, -11.0, 0.0))
	# Closed boom across the track, 3 m in front of the sandbags: pivot post,
	# striped arm, counterweight and the rest post on the far shoulder.
	host._cyl(r, 0.13, 1.42, Vector3(o3.x - 1.5, 0.71, o3.z + 5.0), Vector3.ZERO, dark)
	host._box(r, Vector3(7.0, 0.17, 0.17), Vector3(o3.x - 0.05, 1.10, o3.z + 5.0), host._mm["hazard"], Vector3(0.0, 0.0, -3.0))
	host._box(r, Vector3(0.52, 0.44, 0.40), Vector3(o3.x - 1.85, 0.82, o3.z + 4.9), dark)
	host._cyl(r, 0.10, 1.16, Vector3(o3.x + 2.85, 0.58, o3.z + 5.0), Vector3.ZERO, dark)
	# Guard booth on a plinth, window band on the road side, door and a lamp.
	_base_box(r, Vector3(2.7, 0.22, 2.7), Vector3(o3.x - 9.4, 0.11, o3.z - 2.4), concrete_dk, true, "rock")
	_base_box(r, Vector3(2.3, 2.45, 2.3), Vector3(o3.x - 9.4, 1.44, o3.z - 2.4), host._mm["wall"], true, "rock")
	host._box(r, Vector3(3.0, 0.14, 3.0), Vector3(o3.x - 9.4, 2.74, o3.z - 2.4), roof_m)
	host._box(r, Vector3(1.5, 0.62, 0.10), Vector3(o3.x - 9.4, 1.85, o3.z - 1.24), host._mm["glass"])
	host._box(r, Vector3(0.10, 0.62, 1.3), Vector3(o3.x - 8.24, 1.85, o3.z - 2.4), host._mm["glass"])
	host._box(r, Vector3(0.86, 1.85, 0.10), Vector3(o3.x - 10.2, 1.14, o3.z - 1.24), dark)
	var booth_lamp := StandardMaterial3D.new()
	booth_lamp.albedo_color = Color(0.25, 0.24, 0.20)
	booth_lamp.emission_enabled = true
	booth_lamp.emission = Color(1.0, 0.86, 0.60)
	booth_lamp.emission_energy_multiplier = 0.9
	host._box(r, Vector3(0.3, 0.14, 0.3), Vector3(o3.x - 9.4, 2.52, o3.z - 1.12), booth_lamp)
	# Container strongpoint behind the right-hand emplacements.
	_base_container(r, Vector3(o3.x + 7.0, 0.0, o3.z - 5.5), 12.0, host._mm["olive"])
	# Vehicles, tent and poles.
	_base_truck(r, Vector3(o3.x + 1.4, 0.0, o3.z - 11.0), 194.0, host._mm["olive"])
	_base_jeep(r, Vector3(o3.x - 6.6, 0.0, o3.z + 8.6), 168.0, host._mm["olive_dk"])
	_base_tent(r, Vector3(o3.x - 10.2, 0.0, o3.z - 13.0), 8.0)
	_base_light_pole(r, Vector3(o3.x - 4.6, 0.0, o3.z + 2.6), 0.0)
	_base_light_pole(r, Vector3(o3.x + 4.4, 0.0, o3.z - 17.0), 180.0)
	_base_flagpole(r, Vector3(o3.x - 3.4, 0.0, o3.z + 6.6))
	_base_drums(r, Vector3(o3.x + 9.6, 0.0, o3.z - 9.6))
	_base_crates(r, Vector3(o3.x - 8.6, 0.0, o3.z - 8.4), 15.0)


func _nearest_site_dist() -> float:
	var best := 1.0e9
	for st in host.MISSION_SITES:
		var sd: Dictionary = st
		var d: float = Vector2(host.player.position.x, host.player.position.z).distance_to(Vector2(float(sd["x"]), float(sd["z"])))
		best = minf(best, d)
	return best


func _yard_clear(x: float, z: float, half: float) -> bool:
	# Every hostile must stay readable from the pad (0, 46, 3): a footprint of
	# radius `half` at (x, z) is rejected when it comes within 4 m of the
	# straight line to any mark in MISSION_ENEMIES.
	for e in host.MISSION_ENEMIES:
		var ed: Dictionary = e
		var hz: float = -float(ed["dist"])
		var t: float = (3.0 - z) / (3.0 - hz)
		var lx: float = float(ed["x"]) * t
		if absf(x - lx) < half + 4.0:
			return false
	return true


func _base_sandbags(r: Node3D, centre: Vector3) -> void:
	# Sentry-post cover: the four 3.0 x 1.45 m concrete blast walls that used
	# to stand alone in the yard read as random walls through the scope. Same
	# footprint and height here (six courses, stretcher bond, two bags deep),
	# but it reads as a dug-in sandbag emplacement next to the sentry's booth
	# or crates, and the cover logic in MISSION_ENEMIES is untouched.
	var bag: Material = host._mm["sand"]
	for row in 6:
		var y: float = 0.115 + float(row) * 0.212
		var shift: float = 0.0 if (row % 2) == 0 else 0.14
		for i in 5:
			for iz in [-0.145, 0.145]:
				host._add_bag(r, Vector3(centre.x - 1.12 + shift + float(i) * 0.56, y + (0.0 if iz > 0.0 else 0.0), centre.z + float(iz)), 0.0, bag, 1.0)
	_base_solid(r, Vector3(3.05, 1.42, 0.58), Vector3(centre.x, 0.71, centre.z), "dirt")


func _base_jeep(r: Node3D, pos: Vector3, yaw: float, mat: Material) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	root.rotation_degrees.y = yaw
	r.add_child(root)
	var dark: Material = host._mm["olive_dk"]
	host._box(root, Vector3(1.9, 0.72, 4.2), Vector3(0.0, 0.95, 0.0), mat)
	host._box(root, Vector3(1.74, 0.62, 1.5), Vector3(0.0, 1.55, 0.15), mat)
	host._box(root, Vector3(1.6, 0.46, 0.10), Vector3(0.0, 1.62, 0.92), host._mm["glass"])
	host._box(root, Vector3(1.8, 0.5, 1.9), Vector3(0.0, 1.42, -1.15), dark)
	for wz in [-1.3, 1.3]:
		for wx in [-0.95, 0.95]:
			host._cyl(root, 0.42, 0.28, Vector3(wx, 0.42, wz), Vector3(0.0, 0.0, 90.0), host._mm["rubber"])
	return root


func _base_tent(r: Node3D, pos: Vector3, yaw: float) -> void:
	var root := Node3D.new()
	root.position = pos
	root.rotation_degrees.y = yaw
	r.add_child(root)
	_base_box(root, Vector3(5.2, 1.9, 3.6), Vector3(0.0, 0.95, 0.0), host._mm["olive"], true, "wood")
	_base_prism(root, 3.7, 1.25, 5.3, Vector3(0.0, 2.52, 0.0), host._mm["olive_dk"])
	host._box(root, Vector3(1.0, 1.5, 0.12), Vector3(2.62, 0.78, 0.0), host._mm["olive_dk"], Vector3(0.0, 90.0, 0.0))


func _base_crates(r: Node3D, pos: Vector3, yaw: float) -> void:
	var root := Node3D.new()
	root.position = pos
	root.rotation_degrees.y = yaw
	r.add_child(root)
	var wood: Material = host._mm["crate"]
	for layer in 2:
		for i in (3 - layer):
			host._box(root, Vector3(1.3, 0.95, 1.2), Vector3(-1.4 + float(i + layer) * 1.4, 0.5 + float(layer) * 0.95, 0.0), wood)


func _base_drums(r: Node3D, pos: Vector3) -> void:
	# Fuel drums: the small red/olive clutter that makes a yard look used.
	var mats: Array = [host._mm["red"], host._mm["olive"], host._mm["blue"]]
	var offs: Array = [Vector2(0.0, 0.0), Vector2(0.66, 0.12), Vector2(0.30, 0.70)]
	for i in 3:
		var o: Vector2 = offs[i]
		host._cyl(r, 0.29, 0.88, Vector3(pos.x + o.x, 0.44, pos.z + o.y), Vector3.ZERO, mats[i])


func _base_light_pole(r: Node3D, pos: Vector3, yaw: float) -> void:
	var root := Node3D.new()
	root.position = pos
	root.rotation_degrees.y = yaw
	r.add_child(root)
	host._cyl(root, 0.11, 6.6, Vector3(0.0, 3.3, 0.0), Vector3.ZERO, host._mm["metal"])
	host._box(root, Vector3(0.10, 0.10, 1.1), Vector3(0.0, 6.6, -0.5), host._mm["metal"])
	var lamp := StandardMaterial3D.new()
	lamp.albedo_color = Color(0.25, 0.24, 0.20)
	lamp.emission_enabled = true
	lamp.emission = Color(1.0, 0.86, 0.60)
	lamp.emission_energy_multiplier = 0.9
	host._box(root, Vector3(0.42, 0.16, 0.62), Vector3(0.0, 6.50, -1.05), lamp)


func _base_flagpole(r: Node3D, pos: Vector3) -> void:
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	host._cyl(root, 0.09, 13.0, Vector3(0.0, 6.5, 0.0), Vector3.ZERO, host._mm["white"])
	host._ball(root, 0.16, Vector3(0.0, 13.05, 0.0), host._mm["hazard"])
	var pm := PlaneMesh.new()
	pm.size = Vector2(2.2, 1.35)
	pm.subdivide_width = 8
	pm.subdivide_depth = 2
	var mi := MeshInstance3D.new()
	mi.mesh = pm
	var fm := ShaderMaterial.new()
	var fsh := Shader.new()
	fsh.code = Shaders.FLAG_SHADER
	fm.shader = fsh
	mi.material_override = fm
	mi.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	mi.position = Vector3(1.15, 12.2, 0.0)
	root.add_child(mi)
	host._flags.append(fm)


func _base_beacon(parent: Node, pos: Vector3) -> void:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.55, 0.10, 0.07)
	m.emission_enabled = true
	m.emission = Color(1.0, 0.16, 0.08)
	m.emission_energy_multiplier = 1.0
	host._ball(parent, 0.26, pos, m)
	host._beacons.append(m)


func _base_mast(r: Node3D, pos: Vector3, height: float) -> void:
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	host._cyl(root, 0.14, height, Vector3(0.0, height * 0.5, 0.0), Vector3.ZERO, host._mm["metal"])
	for gy in [0.55, 0.8, 1.0]:
		var g: float = gy
		host._box(root, Vector3(1.6 - (g - 0.55) * 2.2, 0.08, 0.08), Vector3(0.0, height * g, 0.0), host._mm["metal"])
	_base_beacon(root, Vector3(0.0, height + 0.1, 0.0))


func _build_mission_vegetation(r: Node3D) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 905321
	var trunk_mat = host._bark_mat()
	var leaf_sh := Shader.new()
	leaf_sh.code = Shaders.LEAF_SHADER
	var leaf_mats := []
	var leaf_pairs := [
		[Color(0.036, 0.070, 0.040), Color(0.095, 0.160, 0.080)],
		[Color(0.050, 0.090, 0.048), Color(0.135, 0.195, 0.092)],
		[Color(0.062, 0.105, 0.050), Color(0.165, 0.215, 0.098)],
	]
	for pair in leaf_pairs:
		var lsm := ShaderMaterial.new()
		lsm.shader = leaf_sh
		lsm.set_shader_parameter("leaf_dark", pair[0])
		lsm.set_shader_parameter("leaf_light", pair[1])
		leaf_mats.append(lsm)
	var rsh := Shader.new()
	rsh.code = Shaders.ROCK_SHADER
	var stone := []
	for pair in [[Color(0.150, 0.140, 0.128), Color(0.360, 0.335, 0.295)], [Color(0.110, 0.105, 0.098), Color(0.285, 0.265, 0.235)]]:
		var rsm := ShaderMaterial.new()
		rsm.shader = rsh
		Shaders.bind(rsm, "rock", "rock", true)
		rsm.set_shader_parameter("rock_dark", pair[0])
		rsm.set_shader_parameter("rock_light", pair[1])
		stone.append(rsm)
	# Valley trees ring the compound (never inside it) and stay out of the
	# corridor between the cliff foot and the gate where the sightline runs low.
	var placed := 0
	var guard := 0
	while placed < 170 and guard < 3000:
		guard += 1
		var tx := rng.randf_range(-250.0, 250.0)
		var tz := rng.randf_range(-800.0, -170.0)
		if absf(tx) < 188.0 and tz < -288.0 and tz > -712.0:
			continue
		if tz > -300.0 and absf(tx) < 80.0:
			continue
		# Valley walls now start at |x| = 240, so trees there climb the slope.
		var kind := 0 if rng.randf() < 0.82 else 1
		host._add_tree(r, kind, Vector3(tx, _mission_height(tx, tz), tz), rng.randf_range(1.0, 2.1), trunk_mat, leaf_mats, rng, host._base_solids)
		placed += 1
	# Scrub along the spur flanks.
	for i in 70:
		var rx := rng.randf_range(14.0, 120.0) * (-1.0 if (i % 2 == 0) else 1.0)
		var rz := rng.randf_range(-150.0, 30.0)
		host._add_tree(r, 1, Vector3(rx, _mission_height(rx, rz), rz), rng.randf_range(0.22, 0.42), trunk_mat, leaf_mats, rng)
	# Scrub on the rear flank, kept clear of the rear trail (|x| <= 3) so the
	# stake line reads cleanly. With the climb on the back slope this is the
	# view straight ahead, so the scrub is fuller (0.32..0.72) and 36 young
	# conifers stand on the far flanks of the same slope.
	for i in 130:
		var qx := rng.randf_range(7.0, 110.0) * (-1.0 if (i % 2 == 0) else 1.0)
		var qz := rng.randf_range(14.0, 160.0)
		host._add_tree(r, 1, Vector3(qx, _mission_height(qx, qz), qz), rng.randf_range(0.32, 0.72), trunk_mat, leaf_mats, rng)
	for i in 36:
		var cx := rng.randf_range(24.0, 108.0) * (-1.0 if (i % 2 == 0) else 1.0)
		var cz := rng.randf_range(16.0, 156.0)
		host._add_tree(r, 0, Vector3(cx, _mission_height(cx, cz), cz), rng.randf_range(0.60, 1.25), trunk_mat, leaf_mats, rng, host._base_solids)
	# Conifers climbing the valley walls, under the shader's forest belt (the
	# shader stops painting forest above ~140 m, so nothing stands on the snow).
	for i in 90:
		var fx := rng.randf_range(248.0, 420.0) * (-1.0 if (i % 2 == 0) else 1.0)
		var fz := rng.randf_range(-760.0, 110.0)
		var fy := _mission_height(fx, fz)
		if fy > 128.0 or fy < 2.0:
			continue
		host._add_tree(r, 0, Vector3(fx, fy, fz), rng.randf_range(1.5, 2.6), trunk_mat, leaf_mats, rng, host._base_solids)
	for i in 30:
		var gx2 := rng.randf_range(-250.0, 250.0)
		var gz2 := rng.randf_range(-970.0, -840.0)
		var gy2 := _mission_height(gx2, gz2)
		if gy2 > 128.0:
			continue
		host._add_tree(r, 0, Vector3(gx2, gy2, gz2), rng.randf_range(1.5, 2.6), trunk_mat, leaf_mats, rng, host._base_solids)
	# Boulders on the cliff and spur shoulders: never within 9 m of the lane,
	# so they cannot sit in the 6-degree cone of fire from the perch.
	for i in 34:
		var bx := rng.randf_range(9.0, 46.0) * (-1.0 if (i % 2 == 0) else 1.0)
		var bz := rng.randf_range(-120.0, 4.0)
		var sz := Vector3(rng.randf_range(1.0, 3.2), rng.randf_range(0.8, 2.4), rng.randf_range(1.0, 3.2))
		host._add_rock(r, Vector3(bx, _mission_height(bx, bz) + sz.y * 0.25, bz), sz, stone[i % 2], rng.randf() * TAU, host._base_solids)
	# A few boulders on the valley floor outside the wall.
	for i in 30:
		var gx := rng.randf_range(-240.0, 240.0)
		var gz := rng.randf_range(-790.0, -180.0)
		if absf(gx) < 190.0 and gz < -285.0 and gz > -715.0:
			continue
		if gz > -300.0 and absf(gx) < 80.0:
			continue
		var gs := Vector3(rng.randf_range(1.2, 3.6), rng.randf_range(0.7, 2.0), rng.randf_range(1.2, 3.6))
		host._add_rock(r, Vector3(gx, gs.y * 0.3, gz), gs, stone[(i + 1) % 2], rng.randf() * TAU, host._base_solids)


func _build_mission_grass(r: Node3D) -> void:
	# 11,000 grass tufts (the same 14-blade mesh as the range) on the rear flank
	# and the pad shoulder: the player now walks 140 m up this slope, so the
	# ground needs foreground detail instead of one flat shader tone. Root/tip
	# colours are tuned to the mission scrub palette, and cast shadows stay off
	# like the range tufts.
	var rng := RandomNumberGenerator.new()
	rng.seed = 447021
	var mesh = host._make_tuft_mesh(rng)
	var gsh := Shader.new()
	gsh.code = Shaders.GRASS_SHADER
	var gmat := ShaderMaterial.new()
	gmat.shader = gsh
	gmat.set_shader_parameter("root_color", Color(0.060, 0.078, 0.036))
	gmat.set_shader_parameter("tip_color", Color(0.240, 0.255, 0.125))
	gmat.set_shader_parameter("dry_color", Color(0.350, 0.295, 0.155))
	host._foliage_mats.append(gmat)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	# 15,000 (was 11,000) to match the range's denser, finer tufts.
	var count := 15000
	mm.instance_count = count
	for i in count:
		var x := 0.0
		var z := 0.0
		if i < 11000:
			# Rear flank corridor, 24 m wide around the trail (about 4.5 tufts
			# per square metre); the trail itself stays thinned so the stakes
			# line stays readable.
			var t := rng.randf_range(0.0, 1.0)
			z = 3.0 + t * 147.0
			x = rng.randf_range(-12.0, 12.0)
			if absf(x) < 2.2 and rng.randf() < 0.72:
				x = 3.2 + rng.randf_range(0.0, 4.0) * (1.0 if rng.randf() < 0.5 else -1.0)
		else:
			# Pad shoulder and the top of the front spur near the perch.
			z = rng.randf_range(-34.0, 4.0)
			x = 3.6 + absf(rng.randf_range(0.0, 16.0))
			x *= 1.0 if rng.randf() < 0.5 else -1.0
		var gy: float = _mission_height(x, z)
		var gx: float = _mission_height(x + 0.6, z)
		var gz: float = _mission_height(x, z + 0.6)
		var ny: float = 0.6 / sqrt(0.36 + (gx - gy) * (gx - gy) + (gz - gy) * (gz - gy))
		if ny < 0.80:
			continue
		var sc := rng.randf_range(0.55, 1.10)
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc * rng.randf_range(0.80, 1.25), sc))
		mm.set_instance_transform(i, Transform3D(basis, Vector3(x, gy + 0.01, z)))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = gmat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	r.add_child(mmi)


func _build_climb_rig(r: Node3D) -> void:
	# Trail stakes on alternating sides every ~16 m along the climb so the route
	# reads from the back valley (the flank is already a walkable slope, no path
	# mesh needed). Alternating yellow flags, 2.4 m off the line.
	var hazard: Material = host._mm["hazard"]
	var metal: Material = host._mm["metal"]
	var count := 0
	for i in host.CLIMB_PATH.size() - 1:
		var a: Vector2 = host.CLIMB_PATH[i]
		var b: Vector2 = host.CLIMB_PATH[i + 1]
		var dir := (b - a).normalized()
		var perp := Vector2(-dir.y, dir.x)
		var n := int(maxf(1.0, roundf(a.distance_to(b) / 16.0)))
		for k in n:
			var p: Vector2 = a.lerp(b, float(k) / float(n)) + perp * (2.4 if (count % 2 == 0) else -2.4)
			count += 1
			var gy: float = _mission_height(p.x, p.y)
			host._cyl(r, 0.07, 2.0, Vector3(p.x, gy + 1.0, p.y), Vector3.ZERO, metal)
			host._box(r, Vector3(0.46, 0.30, 0.05), Vector3(p.x, gy + 1.85, p.y), hazard)


func _set_mission_map(on: bool) -> void:
	# One switch swaps the flat range for the mountain map: visibility, the
	# range ground collider (its 5000 m plane sits at y = 0 under the whole
	# valley and would swallow every downhill shot), the base colliders, and
	# the player's feet. The terrain has to exist first (built at _ready).
	if host.range_root == null or host.base_root == null or host._mission_map_on == on:
		return
	host._mission_map_on = on
	# The valley needs real aerial perspective to layer the ridges (a ridge at
	# 1500 m is ~40% haze); the flat range keeps thin 0.00011 haze so the
	# 2200 m boards stay crisp (the old 0.00024 put 41% fog on the far lanes).
	if host._env != null:
		host._env.fog_density = 0.00034 if on else 0.00011
	host.range_root.visible = not on
	host.base_root.visible = on
	if host._range_ground_body != null:
		host._range_ground_body.collision_layer = 0 if on else 1
	for b in host._base_solids:
		if is_instance_valid(b):
			b.collision_layer = 1 if on else 0
	for b in host._range_solids:
		if is_instance_valid(b):
			b.collision_layer = 0 if on else 1
	# Props: mark which map they belong to is live, then put back anything
	# broken/knocked so a hidden prop never keeps an invisible collider.
	for p in host.props:
		if is_instance_valid(p):
			p.set_meta("on", p.collision_layer != 0)
			Props.reset(p)
	if host.player != null:
		if on:
			# The pad lip: the mesh under the capsule settles at y ~ 46.3, so the
			# eye ends up ~ 47.9 m up, looking down 4.6 degrees at the 455 m
			# walker on the parade ground.
			host.player.position = Vector3(0.0, _mission_height(0.0, 0.6) + 0.25, 0.6)
			host.player.velocity = Vector3.ZERO
			host.yaw = 0.0
			host.pitch = -0.10
		else:
			host.player.position = Vector3(0.0, 0.05, 1.2)
			host.player.velocity = Vector3.ZERO
			host.yaw = -0.0593
			host.pitch = -0.0045
