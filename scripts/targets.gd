extends RefCounted
# Longshot Range targets helper (issue #13 split from main.gd).
# Target plates, collider/berm setup and the first-person player rig.
# Same host pattern as scripts/fx.gd / scripts/props.gd: this module
# borrows main.gd's state via `host` and never changes behavior.

var host

const Shaders := preload("res://scripts/shaders.gd")
const Pierce := preload("res://scripts/pierce.gd")

func _init(main_ref) -> void:
	host = main_ref

func _spawn_targets() -> void:
	for d in host.TARGET_DISTS:
		var t := _make_target(d)
		t.position.x = float(host.TARGET_X[d])
		host.targets.append(t)
		if int(d) == 500:
			host.moving_target = t


func _make_target(dist: float) -> Node3D:
	var t := Node3D.new()
	t.position = Vector3(0.0, 0.0, -dist)
	t.set_meta("distance", dist)
	# Long-range lanes carry larger boards (standard 2 km range practice): at
	# 2x a 2 km silhouette is ~13 px tall at 16x instead of a 6 px speck. The
	# scale carries the hit boxes and berm with it; mass/topple stay per kind.
	var grow: float = clampf(dist / 1000.0, 1.0, 2.0)
	if grow > 1.0:
		t.scale = Vector3(grow, grow, grow)
	host.add_child(t)
	# The fall animation rotates only the silhouette and its hit boxes; the
	# earth backstop stays fixed. Rotating the old root t buried the berm
	# underground (and broke its collider) on the very first hit.
	var pivot := Node3D.new()
	pivot.name = "Pivot"
	t.add_child(pivot)
	t.set_meta("pivot", pivot)
	var bodies: Array = []
	t.set_meta("hit_bodies", bodies)
	var kind: String = str(host.TARGET_KINDS.get(dist, "armor"))
	var kdef: Dictionary = host.TARGET_KIND_DEFS[kind]
	t.set_meta("kind", kind)
	t.set_meta("mass", float(kdef["mass"]))
	var pk: float = float(kdef["thick"])
	var plate = host._mat(kdef["color"], float(kdef["rough"]), float(kdef["metal"]))
	var metal = host._mat_metal

	# The base plate stays upright; post and silhouette tip from the pivot.
	host._box(t, Vector3(0.95, 0.08, 0.55), Vector3(0.0, 0.04, 0.0), metal)
	bodies.append(_add_target_collider(t, t, Vector3(0.95, 0.08, 0.55), Vector3(0.0, 0.04, 0.0), dist, "LEGS"))
	host._box(pivot, Vector3(0.08, 0.86, 0.08), Vector3(0.0, 0.48, 0.0), metal)
	var edge = host._mat(Color(0.07, 0.075, 0.08), 0.68, 0.35)
	# Torn-through material at the hole wall: raw pale plywood, bright sheared
	# steel, grey aggregate concrete.
	var core_col := Color(0.86, 0.73, 0.50)
	if str(kdef["surface"]) == "steel":
		core_col = Color(0.66, 0.68, 0.72)
	elif str(kdef["surface"]) == "rock":
		core_col = Color(0.62, 0.61, 0.57)
	var core = host._flat_mat(core_col, 0.72, 0.4 if str(kdef["surface"]) == "steel" else 0.0)
	host._plate_box(pivot, Vector3(0.20, 0.84, pk), Vector3(-0.16, 0.50, 0.02), plate, edge, core)
	host._plate_box(pivot, Vector3(0.20, 0.84, pk), Vector3(0.16, 0.50, 0.02), plate, edge, core)
	host._plate_box(pivot, Vector3(0.64, 0.70, pk), Vector3(0.0, 1.24, 0.02), plate, edge, core)
	host._plate_box(pivot, Vector3(0.80, 0.20, pk), Vector3(0.0, 1.48, 0.02), plate, edge, core)
	host._plate_box(pivot, Vector3(0.14, 0.52, pk), Vector3(-0.44, 1.22, 0.02), plate, edge, core)
	host._plate_box(pivot, Vector3(0.14, 0.52, pk), Vector3(0.44, 1.22, 0.02), plate, edge, core)
	host._plate_box(pivot, Vector3(0.27, 0.30, pk), Vector3(0.0, 1.71, 0.02), plate, edge, core)

	# Layered scoring rings on the chest, facing the shooter (+Z): alternating
	# white/black rings with a red centre and a dark bullseye, instead of one
	# white disc and one red disc with a step between them.
	var white = host._mat(Color(0.83, 0.82, 0.77), 0.80)
	var black = host._mat(Color(0.065, 0.07, 0.075), 0.72)
	var red = host._mat(Color(0.64, 0.085, 0.065), 0.68)
	var layers := [
		[0.178, 0.008, 0.084, white],
		[0.150, 0.008, 0.088, black],
		[0.122, 0.008, 0.092, white],
		[0.092, 0.008, 0.096, red],
		[0.024, 0.008, 0.100, black],
	]
	# Ring layers are Pierce discs too, so a hole punched through the chest also
	# removes the painted rings around it (real torn paper/board, not a decal).
	for layer in layers:
		var rr: float = layer[0]
		var th: float = layer[1]
		var zz: float = layer[2]
		var rm := MeshInstance3D.new()
		rm.material_override = layer[3]
		rm.position = Vector3(0.0, host.TARGET_Y, zz)
		rm.set_meta("pk", "disc")
		rm.set_meta("radius", rr)
		rm.set_meta("thick", th)
		rm.set_meta("holes", [])
		pivot.add_child(rm)
		Pierce.rebuild(rm)

	# Earth backstop behind the silhouette: gives the plate contrast and
	# catches misses instead of letting them vanish into the grass.
	var berm_mat = host._mat(Color(0.22, 0.17, 0.12), 1.0)
	var berm_mesh := SphereMesh.new()
	berm_mesh.radius = 1.0
	berm_mesh.height = 2.0
	berm_mesh.radial_segments = 18
	berm_mesh.rings = 8
	var bm := MeshInstance3D.new()
	bm.mesh = berm_mesh
	bm.material_override = berm_mat
	bm.position = Vector3(0.0, 0.02, -2.5)
	bm.scale = Vector3(3.1, 0.72, 1.35)
	t.add_child(bm)
	# Two lower shoulder lobes break up the single-squashed-sphere silhouette so
	# the backstop reads as a dug earth bank when scoped, not a brown egg.
	var lobes := [
		[Vector3(1.65, 0.02, -2.55), Vector3(1.55, 0.50, 1.15), Color(0.235, 0.185, 0.132)],
		[Vector3(-1.45, 0.02, -2.45), Vector3(1.35, 0.42, 1.05), Color(0.205, 0.160, 0.118)],
	]
	for lobe in lobes:
		var lm := MeshInstance3D.new()
		var lmesh := SphereMesh.new()
		lmesh.radius = 1.0
		lmesh.height = 2.0
		lmesh.radial_segments = 16
		lmesh.rings = 7
		lm.mesh = lmesh
		lm.material_override = host._mat(lobe[2], 1.0)
		lm.position = lobe[0]
		lm.scale = lobe[1]
		t.add_child(lm)
	# A few rocks and scrub clumps at the foot of the bank (kept outside the
	# silhouette's x span so they never block a hitbox).
	var rock_mat = host._mat(Color(0.23, 0.21, 0.18), 0.95, 0.0)
	var scrub_mat = host._mat(Color(0.115, 0.155, 0.075), 0.96, 0.0)
	for rk in [[-1.95, 0.10, -1.55, 0.17], [1.78, 0.08, -1.62, 0.14], [2.38, 0.07, -2.02, 0.12], [-2.32, 0.07, -2.00, 0.11]]:
		host._ball(t, rk[3], Vector3(rk[0], rk[1], rk[2]), rock_mat, Vector3(1.35, 0.80, 1.05))
		if float(rk[2]) > -1.70:
			# Only the two front rocks stand proud of the berm box (front face at
			# local z -1.60), so only they can be the first thing a round meets.
			var rb := StaticBody3D.new()
			rb.collision_layer = 1
			rb.collision_mask = 0
			rb.set_meta("surface", "rock")
			var rcs := CollisionShape3D.new()
			var rs := SphereShape3D.new()
			rs.radius = maxf(0.16, float(rk[3]) * 1.25)
			rcs.shape = rs
			rcs.position = Vector3(rk[0], rk[1], rk[2])
			rb.add_child(rcs)
			t.add_child(rb)
	for sb in [[-1.55, 0.12, -1.72], [1.42, 0.11, -1.78], [-2.15, 0.10, -1.35]]:
		host._ball(t, 0.16, Vector3(sb[0], sb[1], sb[2]), scrub_mat, Vector3(1.25, 0.72, 1.10))
	var berm_body := StaticBody3D.new()
	berm_body.collision_layer = 1
	berm_body.collision_mask = 0
	berm_body.set_meta("surface", "dirt")
	var bcs := CollisionShape3D.new()
	var bshape := BoxShape3D.new()
	bshape.size = Vector3(6.2, 1.05, 1.4)
	bcs.shape = bshape
	bcs.position = Vector3(0.0, 0.52, -2.3)
	berm_body.add_child(bcs)
	t.add_child(berm_body)

	# Colliders match the visible plates: the old 1.02 m chest box scored hits
	# in empty air beside the arms, and the post/base had no collider at all.
	bodies.append(_add_target_collider(pivot, t, Vector3(0.27, 0.30, 0.18), Vector3(0.0, 1.71, 0.02), dist, "HEAD"))
	bodies.append(_add_target_collider(pivot, t, Vector3(0.64, 0.70, 0.18), Vector3(0.0, 1.24, 0.02), dist, "CHEST"))
	bodies.append(_add_target_collider(pivot, t, Vector3(0.80, 0.20, 0.18), Vector3(0.0, 1.48, 0.02), dist, "CHEST"))
	bodies.append(_add_target_collider(pivot, t, Vector3(0.14, 0.52, 0.18), Vector3(-0.44, 1.22, 0.02), dist, "CHEST"))
	bodies.append(_add_target_collider(pivot, t, Vector3(0.14, 0.52, 0.18), Vector3(0.44, 1.22, 0.02), dist, "CHEST"))
	bodies.append(_add_target_collider(pivot, t, Vector3(0.22, 0.84, 0.18), Vector3(-0.16, 0.50, 0.02), dist, "LEGS"))
	bodies.append(_add_target_collider(pivot, t, Vector3(0.22, 0.84, 0.18), Vector3(0.16, 0.50, 0.02), dist, "LEGS"))
	bodies.append(_add_target_collider(pivot, t, Vector3(0.08, 0.86, 0.12), Vector3(0.0, 0.48, 0.0), dist, "LEGS"))
	return t


func _add_target_collider(parent: Node3D, root: Node3D, size: Vector3, center: Vector3, dist: float, zone: String) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.add_to_group("target")
	body.set_meta("distance", dist)
	body.set_meta("zone", zone)
	body.set_meta("target_root", root)
	# Penetration and sound come from the target kind, read off the root so the
	# four silhouettes never need a per-type collider builder.
	var kd: Dictionary = host.TARGET_KIND_DEFS.get(str(root.get_meta("kind", "armor")), host.TARGET_KIND_DEFS["armor"])
	body.set_meta("surface", str(kd["surface"]))
	body.set_meta("penetrable", bool(kd["penetrable"]))
	body.set_meta("pen_mm", float(kd["pen_mm"]))
	body.set_meta("pen_k", float(kd["pen_k"]))
	body.set_meta("pen_min", float(kd["pen_min"]))
	body.set_meta("topple", float(kd["topple"]))
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	cs.position = center
	body.add_child(cs)
	parent.add_child(body)
	return body


func _set_target_active(t: Node3D, active: bool) -> void:
	var layer := 1 if active else 0
	for b in t.get_meta("hit_bodies", []):
		if is_instance_valid(b):
			b.collision_layer = layer


func _spawn_player() -> void:
	host.player = CharacterBody3D.new()
	host.player.position = Vector3(0.0, 0.05, 1.2)
	host.player.collision_layer = 2
	host.player.collision_mask = 1
	host.add_child(host.player)
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.32
	cap.height = 1.8
	cs.shape = cap
	cs.position = Vector3(0.0, 0.9, 0.0)
	host.player.add_child(cs)

	host.cam = Camera3D.new()
	host.cam.position = Vector3(0.0, 1.66, 0.0)
	host.cam.fov = host.hip_fov
	host.cam.near = 0.05
	host.cam.far = 5000.0
	host.cam.current = true
	host.player.add_child(host.cam)

	# Chase camera for the slow-motion bullet cam. It rides behind and to the
	# side of the live round, then holds on the impact for half a second.
	host.bullet_cam_node = Camera3D.new()
	host.bullet_cam_node.fov = 55.0
	host.bullet_cam_node.near = 0.03
	host.bullet_cam_node.far = 5000.0
	host.bullet_cam_node.current = false
	host.add_child(host.bullet_cam_node)

	# First-person precision rifle built from primitives, hidden while scoped.
	# The original was three boxes and two tubes; this adds a wood fore-end and
	# buttstock, slotted top rail, banded handguard, muzzle brake with baffles,
	# a scope with objective/ocular bells, lenses, turrets and rings, folded
	# bipod, bolt handle and a separate pistol grip, so the silhouette reads as
	# a bolt-action sniper rifle rather than a grey pipe.
	host.viewmodel = Node3D.new()
	host.viewmodel.name = "Viewmodel"
	# Root sits at the scope, children are local to it, so scaling moves the
	# whole rifle deeper into the corner instead of pulling it toward the eye.
	host.viewmodel.position = Vector3(0.20, -0.135, -0.55)
	host.viewmodel.scale = Vector3(0.5, 0.5, 0.5)
	host.cam.add_child(host.viewmodel)
	var gun_mat = host._mat(Color(0.105, 0.115, 0.115), 0.40, 0.62)
	var gun_dark = host._mat(Color(0.035, 0.04, 0.042), 0.45, 0.50)
	var wood_sh := Shader.new()
	wood_sh.code = Shaders.WOOD_SHADER
	var stock_mat := ShaderMaterial.new()
	stock_mat.shader = wood_sh
	stock_mat.set_shader_parameter("wood_dark", Color(0.105, 0.060, 0.028))
	stock_mat.set_shader_parameter("wood_light", Color(0.255, 0.155, 0.080))
	var grip_mat = host._mat(Color(0.10, 0.10, 0.095), 0.84, 0.0)
	var lens_mat = host._mat(Color(0.04, 0.09, 0.13), 0.05, 0.85)
	lens_mat.emission_enabled = true
	lens_mat.emission = Color(0.05, 0.10, 0.15)
	lens_mat.emission_energy_multiplier = 0.35
	var brass_mat = host._mat(Color(0.66, 0.50, 0.22), 0.34, 0.75)

	# Receiver, bolt shroud and slotted accessory rail.
	host._box(host.viewmodel, Vector3(0.086, 0.108, 0.46), Vector3(0.0, -0.080, 0.0), gun_mat)
	host._cyl(host.viewmodel, 0.030, 0.10, Vector3(0.0, -0.078, 0.235), Vector3(90, 0, 0), gun_mat)
	host._box(host.viewmodel, Vector3(0.060, 0.026, 0.42), Vector3(0.0, -0.018, -0.02), gun_dark)
	for i in 8:
		host._box(host.viewmodel, Vector3(0.064, 0.008, 0.024), Vector3(0.0, -0.002, -0.225 + float(i) * 0.062), gun_mat)
	# Bolt group: body, shroud, handle and knob share one pivot so the cycle
	# (lift, pull back, push forward, close) can be animated from bolt_timer.
	host.bolt_root = Node3D.new()
	host.bolt_root.name = "Bolt"
	host.bolt_root.position = host.BOLT_BASE
	host.viewmodel.add_child(host.bolt_root)
	host._cyl(host.bolt_root, 0.0190, 0.30, Vector3(0.0, 0.0, 0.03), Vector3(90, 0, 0), gun_mat)
	host._cyl(host.bolt_root, 0.0215, 0.035, Vector3(0.0, 0.0, 0.160), Vector3(90, 0, 0), gun_dark)
	host._cyl(host.bolt_root, 0.0230, 0.050, Vector3(0.0, 0.0, 0.200), Vector3(90, 0, 0), gun_dark)
	# Bolt handle angled back to the right with a round knob.
	# 3.5 cm longer than before: at full 64 deg lift the shorter handle's knob
	# sat behind the near scope eyepiece and the cycling hand looked detached.
	host._cyl(host.bolt_root, 0.0095, 0.170, Vector3(0.0875, -0.015, 0.0175), Vector3(0, -28, 90), gun_mat)
	host._ball(host.bolt_root, 0.0185, Vector3(0.168, -0.015, 0.055), gun_mat)

	# Detachable box magazine: own pivot so it can drop clear of the well on
	# reload; two brass rounds sit on top and show once it leaves the receiver.
	host.mag_root = Node3D.new()
	host.mag_root.name = "Magazine"
	host.mag_root.position = host.MAG_BASE
	host.viewmodel.add_child(host.mag_root)
	host._box(host.mag_root, Vector3(0.050, 0.100, 0.115), Vector3.ZERO, gun_dark)
	host._box(host.mag_root, Vector3(0.058, 0.012, 0.125), Vector3(0.0, -0.058, 0.0), gun_mat)
	for mz in [-0.012, 0.020]:
		host._cyl(host.mag_root, 0.0100, 0.056, Vector3(0.010, 0.060, mz), Vector3(90, 0, 0), brass_mat)
		host._ball(host.mag_root, 0.0095, Vector3(0.010, 0.060, mz - 0.034), brass_mat)

	# Wood fore-end with two barrel bands and a capped tip.
	host._box(host.viewmodel, Vector3(0.086, 0.078, 0.50), Vector3(0.0, -0.096, -0.44), stock_mat)
	host._box(host.viewmodel, Vector3(0.092, 0.084, 0.032), Vector3(0.0, -0.096, -0.70), gun_dark)
	host._box(host.viewmodel, Vector3(0.096, 0.088, 0.030), Vector3(0.0, -0.096, -0.33), gun_dark)
	host._box(host.viewmodel, Vector3(0.094, 0.086, 0.030), Vector3(0.0, -0.096, -0.61), gun_dark)

	# Barrel and muzzle brake: dark body with three lighter baffle rings and a
	# brass muzzle crown.
	host._cyl(host.viewmodel, 0.0165, 0.86, Vector3(0.0, -0.082, -0.70), Vector3(90, 0, 0), gun_mat)
	host._cyl(host.viewmodel, 0.0285, 0.16, Vector3(0.0, -0.082, -1.09), Vector3(90, 0, 0), gun_dark)
	for bz in [-1.035, -1.090, -1.145]:
		host._cyl(host.viewmodel, 0.0330, 0.016, Vector3(0.0, -0.082, bz), Vector3(90, 0, 0), gun_mat)
	host._cyl(host.viewmodel, 0.0210, 0.014, Vector3(0.0, -0.082, -1.178), Vector3(90, 0, 0), brass_mat)

	# Walnut buttstock, raised cheek piece, butt pad and sling swivel.
	host._box(host.viewmodel, Vector3(0.078, 0.122, 0.40), Vector3(0.0, -0.112, 0.50), stock_mat)
	host._box(host.viewmodel, Vector3(0.068, 0.046, 0.29), Vector3(0.0, -0.046, 0.40), stock_mat)
	host._box(host.viewmodel, Vector3(0.090, 0.148, 0.036), Vector3(0.0, -0.118, 0.715), gun_dark)
	host._box(host.viewmodel, Vector3(0.030, 0.036, 0.045), Vector3(0.0, -0.188, 0.62), gun_mat)
	host._cyl(host.viewmodel, 0.012, 0.02, Vector3(0.0, -0.178, -0.70), Vector3(0, 0, 90), gun_mat)

	# Pistol grip, trigger guard and trigger.
	host._box(host.viewmodel, Vector3(0.058, 0.175, 0.090), Vector3(0.0, -0.188, 0.215), grip_mat, Vector3(-13, 0, 0))
	host._box(host.viewmodel, Vector3(0.050, 0.012, 0.14), Vector3(0.0, -0.150, 0.115), gun_dark)
	host._box(host.viewmodel, Vector3(0.012, 0.042, 0.018), Vector3(0.0, -0.128, 0.12), gun_mat, Vector3(12, 0, 0))

	# Scope: 46 cm tube, flared objective bell, ocular bell, two glass lenses,
	# elevation/windage turrets and two ring mounts on the rail.
	var sy := 0.046
	host._cyl(host.viewmodel, 0.026, 0.50, Vector3(0.0, sy, 0.03), Vector3(90, 0, 0), gun_dark)
	host._cyl(host.viewmodel, 0.039, 0.115, Vector3(0.0, sy, -0.268), Vector3(90, 0, 0), gun_dark)
	host._cyl(host.viewmodel, 0.045, 0.020, Vector3(0.0, sy, -0.330), Vector3(90, 0, 0), gun_mat)
	host._cyl(host.viewmodel, 0.034, 0.10, Vector3(0.0, sy, 0.315), Vector3(90, 0, 0), gun_dark)
	host._cyl(host.viewmodel, 0.037, 0.016, Vector3(0.0, sy, 0.368), Vector3(90, 0, 0), gun_mat)
	host._cyl(host.viewmodel, 0.0345, 0.010, Vector3(0.0, sy, -0.334), Vector3(90, 0, 0), lens_mat)
	host._cyl(host.viewmodel, 0.0285, 0.010, Vector3(0.0, sy, 0.370), Vector3(90, 0, 0), lens_mat)
	host._cyl(host.viewmodel, 0.0125, 0.036, Vector3(0.0, sy + 0.040, 0.03), Vector3.ZERO, gun_mat)
	host._cyl(host.viewmodel, 0.0125, 0.038, Vector3(sy + 0.034, sy, 0.03), Vector3(0, 0, 90), gun_mat)
	for rz in [-0.155, 0.175]:
		host._cyl(host.viewmodel, 0.0315, 0.040, Vector3(0.0, sy, rz), Vector3(90, 0, 0), gun_mat)
		host._box(host.viewmodel, Vector3(0.032, 0.062, 0.046), Vector3(0.0, sy - 0.050, rz), gun_mat)
		host._box(host.viewmodel, Vector3(0.064, 0.020, 0.050), Vector3(0.0, sy - 0.078, rz), gun_dark)

	# Folded bipod tucked under the fore-end.
	host._box(host.viewmodel, Vector3(0.092, 0.030, 0.050), Vector3(0.0, -0.140, -0.31), gun_dark)
	for bpx in [-0.034, 0.034]:
		host._cyl(host.viewmodel, 0.0075, 0.30, Vector3(bpx, -0.148, -0.44), Vector3(90, 0, 0), gun_mat)
		host._cyl(host.viewmodel, 0.0110, 0.030, Vector3(bpx, -0.148, -0.60), Vector3(90, 0, 0), gun_dark)

	# Hands and sleeves: gloved left hand cradling the fore-end, right hand on
	# the pistol grip, both arms running off the lower corners. Without these
	# the whole rifle hung in space under the HUD.
	var glove_mat = host._mat(Color(0.048, 0.040, 0.032), 0.88, 0.0)
	var sleeve_mat = host._mat(Color(0.072, 0.086, 0.056), 0.95, 0.0)
	var cuff_mat = host._mat(Color(0.045, 0.052, 0.034), 0.92, 0.0)
	var arm_n0 = host.viewmodel.get_child_count()
	# Left palm under the fore-end, fingers curled up its camera-side face.
	host._ball(host.viewmodel, 0.060, Vector3(-0.010, -0.176, -0.475), glove_mat, Vector3(0.95, 0.70, 1.12))
	for i in 4:
		var lf = host._ball(host.viewmodel, 0.0155, Vector3(-0.051, -0.108, -0.535 + float(i) * 0.037), glove_mat, Vector3(0.95, 2.5, 0.95))
		lf.rotation_degrees = Vector3(4.0, 0.0, -5.0 + float(i) * 2.0)
	host._limb(host.viewmodel, Vector3(-0.012, -0.200, -0.405), Vector3(-0.420, -1.000, 0.020), 0.088, 0.135, sleeve_mat)
	host._limb(host.viewmodel, Vector3(-0.018, -0.215, -0.385), Vector3(-0.055, -0.285, -0.330), 0.096, 0.104, cuff_mat)
	# Tag the left hand/arm so the menu's loadout preview copies only the
	# rifle (v120 capture showed the sleeve hanging under the Kestrel).
	for ai in range(arm_n0, host.viewmodel.get_child_count()):
		host.viewmodel.get_child(ai).set_meta("arm", true)
	# Right palm wrapped on the grip, fingers on its camera side. The whole
	# hand lives under one pivot so it can travel to the bolt knob and to the
	# magazine during their animations.
	host.hand_r_root = Node3D.new()
	host.hand_r_root.name = "RightHand"
	host.hand_r_root.position = Vector3(-0.004, -0.214, 0.250)
	host.viewmodel.add_child(host.hand_r_root)
	host._ball(host.hand_r_root, 0.052, Vector3.ZERO, glove_mat, Vector3(0.88, 0.86, 1.00))
	# A sleeve stub trails back from the palm: without it the cycling fist read as
	# a grey ball floating beside the scope with nothing attached behind it.
	host._limb(host.hand_r_root, Vector3(0.006, 0.012, 0.030), Vector3(0.36, -0.50, 0.72), 0.058, 0.094, sleeve_mat)
	host._limb(host.hand_r_root, Vector3(0.004, 0.008, 0.010), Vector3(0.030, 0.040, 0.075), 0.062, 0.070, cuff_mat)
	for i in 4:
		var rf = host._ball(host.hand_r_root, 0.0155, Vector3(-0.045, 0.002, -0.072 + float(i) * 0.028), glove_mat, Vector3(0.95, 2.4, 0.95))
		rf.rotation_degrees = Vector3(10.0, 0.0, 8.0)

	# Muzzle flash: additive unshaded spikes plus a brief omni light, hidden
	# until a shot. Kept in its own pivot so it never inherits the bolt pose.
	host.flash_root = Node3D.new()
	host.flash_root.name = "MuzzleFlash"
	host.flash_root.position = Vector3(0.0, -0.082, -1.20)
	host.flash_root.visible = false
	host.viewmodel.add_child(host.flash_root)
	var flash_mat := StandardMaterial3D.new()
	flash_mat.albedo_color = Color(1.0, 0.72, 0.30, 0.95)
	flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	flash_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	flash_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	host._ball(host.flash_root, 0.070, Vector3(0.0, 0.0, -0.01), flash_mat, Vector3(1.0, 1.0, 1.6))
	host._ball(host.flash_root, 0.042, Vector3(0.0, 0.0, -0.10), flash_mat, Vector3(0.55, 0.55, 3.4))
	host._ball(host.flash_root, 0.036, Vector3(0.0, 0.0, -0.03), flash_mat, Vector3(3.0, 0.55, 0.75))
	host._ball(host.flash_root, 0.034, Vector3(0.0, 0.02, -0.03), flash_mat, Vector3(0.55, 2.4, 0.75))
	for fm in host.flash_root.get_children():
		if fm is MeshInstance3D:
			fm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	host.flash_light = OmniLight3D.new()
	host.flash_light.name = "FlashLight"
	host.flash_light.position = Vector3(0.0, -0.082, -1.25)
	host.flash_light.light_color = Color(1.0, 0.72, 0.36)
	host.flash_light.light_energy = 0.0
	host.flash_light.omni_range = 2.2
	host.flash_light.omni_attenuation = 1.6
	host.flash_light.shadow_enabled = false
	host.viewmodel.add_child(host.flash_light)

	for mi in host.viewmodel.get_children():
		if mi is MeshInstance3D:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Imported GLB guns hide every procedural rifle part and keep only the
	# right hand, so _show_gun() swaps visibility instead of rebuilding.
	for mi in host.viewmodel.get_children():
		if mi != host.hand_r_root and mi != host.flash_root and mi != host.flash_light:
			mi.set_meta("proc_only", true)
	host._build_sidearms()
