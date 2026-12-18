extends Node3D
# Enemy rifleman for the sniper mission. Procedural low-poly figure with the
# same HEAD/CHEST/LEGS collider split the steel plates use (zone + distance +
# target_root metadata) so the existing bullet impact handler can score it.
# Two states of damage: a head hit kills outright, a body hit wounds (hp 2)
# and the second body hit kills. Getting hit makes every surviving enemy
# crouch and quicken for a few seconds, which changes the silhouette you have
# to hit next.

const UNIFORM := Color(0.205, 0.225, 0.150)
const VEST := Color(0.105, 0.115, 0.085)
const HELMET := Color(0.165, 0.180, 0.120)
const SKIN := Color(0.520, 0.405, 0.310)
const BOOT := Color(0.070, 0.065, 0.055)
const STEEL := Color(0.075, 0.080, 0.085)
const PACK := Color(0.240, 0.215, 0.160)

var distance := 500.0
var patrol_center := 0.0
var patrol_span := 0.0
var patrol_speed := 0.5
var patrol_phase := 0.0
var hp := 2
var down := false
var alert_t := 0.0
var flinch_t := 0.0
var pivot: Node3D
var bodies: Array = []
var _crouch := 0.0
var _fall_t := -1.0
var _base_y := 0.0
# Take-cover + return-fire state. cover_pos is set by main.gd at spawn: the
# point directly behind a 1.35 m blast wall on the shooter's side of the
# hostile, so the run behind it never crosses the wall. In cover the hostile
# is crouched out of sight, rises to a 0.5 crouch for ~1.25 s to fire, then
# drops again (fire_cd 2.6-5.2 s).
var cover_pos := Vector3.ZERO
var cover_going := false
var in_cover := false
var peeking := false
var shoot_now := false
var fire_cd := 0.0
var _peek_t := 0.0


func _ready() -> void:
	set_meta("distance", distance)
	set_meta("enemy", true)
	pivot = Node3D.new()
	pivot.name = "Pivot"
	add_child(pivot)
	set_meta("pivot", pivot)

	var uniform := _mat(UNIFORM, 0.95)
	var vest := _mat(VEST, 0.92)
	var helmet := _mat(HELMET, 0.80)
	var skin := _mat(SKIN, 0.86)
	var boot := _mat(BOOT, 0.90)
	var steel := _mat(STEEL, 0.55, 0.45)
	var pack := _mat(PACK, 0.94)

	# Legs and boots: 0.86 m to the hip, total height ~1.78 m.
	_box(pivot, Vector3(0.17, 0.82, 0.20), Vector3(-0.14, 0.46, 0.0), uniform)
	_box(pivot, Vector3(0.17, 0.82, 0.20), Vector3(0.14, 0.46, 0.0), uniform)
	_box(pivot, Vector3(0.19, 0.14, 0.30), Vector3(-0.14, 0.07, 0.03), boot)
	_box(pivot, Vector3(0.19, 0.14, 0.30), Vector3(0.14, 0.07, 0.03), boot)
	# Torso, plate carrier and small pack behind the shoulders.
	_box(pivot, Vector3(0.50, 0.62, 0.26), Vector3(0.0, 1.17, 0.0), uniform)
	_box(pivot, Vector3(0.52, 0.36, 0.29), Vector3(0.0, 1.25, 0.0), vest)
	_box(pivot, Vector3(0.34, 0.42, 0.16), Vector3(0.0, 1.22, -0.21), pack)
	# Arms hang slightly forward, hands on the slung rifle.
	_box(pivot, Vector3(0.15, 0.52, 0.17), Vector3(-0.33, 1.14, 0.02), uniform)
	_box(pivot, Vector3(0.15, 0.52, 0.17), Vector3(0.33, 1.14, 0.02), uniform)
	_box(pivot, Vector3(0.11, 0.12, 0.13), Vector3(-0.29, 0.90, 0.10), skin)
	_box(pivot, Vector3(0.11, 0.12, 0.13), Vector3(0.28, 0.97, 0.16), skin)
	# Neck, head, helmet.
	_box(pivot, Vector3(0.12, 0.10, 0.12), Vector3(0.0, 1.49, 0.0), skin)
	_ball(pivot, 0.115, Vector3(0.0, 1.61, 0.01), skin)
	var helm := _ball(pivot, 0.135, Vector3(0.0, 1.655, -0.005), helmet)
	helm.scale = Vector3(1.04, 0.78, 1.06)
	# Rifle slung diagonally across the chest (reads as a weapon at 400-700 m).
	_box(pivot, Vector3(0.05, 0.075, 0.95), Vector3(0.10, 1.04, 0.15), steel, Vector3(-12.0, -20.0, 6.0))

	bodies.append(_add_body(Vector3(0.26, 0.26, 0.26), Vector3(0.0, 1.62, 0.01), "HEAD"))
	bodies.append(_add_body(Vector3(0.56, 0.64, 0.30), Vector3(0.0, 1.17, 0.0), "CHEST"))
	bodies.append(_add_body(Vector3(0.17, 0.54, 0.19), Vector3(-0.33, 1.13, 0.02), "CHEST"))
	bodies.append(_add_body(Vector3(0.17, 0.54, 0.19), Vector3(0.33, 1.13, 0.02), "CHEST"))
	bodies.append(_add_body(Vector3(0.42, 0.86, 0.24), Vector3(0.0, 0.45, 0.0), "LEGS"))


func _mat(color: Color, roughness: float = 0.92, metallic: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic = metallic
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


func _ball(parent: Node, radius: float, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 14
	mesh.rings = 8
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi


func _add_body(size: Vector3, center: Vector3, zone: String) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.add_to_group("target")
	body.set_meta("distance", distance)
	body.set_meta("zone", zone)
	body.set_meta("target_root", self)
	body.set_meta("enemy", true)
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	cs.position = center
	body.add_child(cs)
	pivot.add_child(body)
	return body


func set_active(on: bool) -> void:
	var layer := 1 if on else 0
	for b in bodies:
		if is_instance_valid(b):
			b.collision_layer = layer


func alert(seconds: float) -> void:
	alert_t = maxf(alert_t, seconds)


# A round cracking past (near_miss) or striking the ground beside them: dive
# hard and fast (1.45 x the alert crouch depth at 18/s instead of 7/s, so the
# drop takes ~0.06 s instead of ~0.14 s), then settle into the alert crouch.
func flinch(seconds: float = 1.0) -> void:
	flinch_t = maxf(flinch_t, seconds)


# A round cracking past, a buddy dropping, a wound: break for the wall. Once
# in cover the hostile stays there (peeks up to fire), it does not resume the
# patrol.
func go_cover() -> void:
	if down or in_cover or cover_going or cover_pos == Vector3.ZERO:
		return
	cover_going = true


# Apply one hit. Returns {"killed": bool, "points": int}.
func hit(zone: String, power: int = 1) -> Dictionary:
	if down:
		return {"killed": false, "points": 0}
	if zone == "HEAD":
		down = true
		_fall_t = 0.0
		return {"killed": true, "points": 100}
	hp -= maxi(1, power)
	if hp <= 0:
		down = true
		_fall_t = 0.0
		return {"killed": true, "points": 55 if zone == "CHEST" else 40}
	return {"killed": false, "points": 15}


func tick(delta: float, t: float) -> void:
	if down:
		if _fall_t >= 0.0:
			_fall_t += delta
			var f: float = clampf(_fall_t / 0.5, 0.0, 1.0)
			pivot.rotation.x = -1.50 * f * f
			if f >= 1.0:
				_fall_t = -1.0
				set_meta("down", true)
				set_active(false)
		return
	if cover_going:
		# Sprint to cover: 2.6 m/s (about 8x the 0.30 m/s patrol, so 1-2.5 m of
		# running takes under a second, faster than the 0.6 s round flight).
		var to: Vector3 = cover_pos - position
		to.y = 0.0
		var dc: float = to.length()
		if dc <= 0.12:
			cover_going = false
			in_cover = true
			position = Vector3(cover_pos.x, position.y, cover_pos.z)
			fire_cd = randf_range(1.0, 2.0)
		else:
			position += to / dc * minf(dc, 2.6 * delta)
			rotation.y = lerp_angle(rotation.y, atan2(to.x, to.z), 1.0 - exp(-delta * 12.0))
	elif in_cover:
		# Behind the wall: stay down, peek up to fire.
		fire_cd = maxf(0.0, fire_cd - delta)
		if peeking:
			_peek_t -= delta
			if _peek_t <= 0.0:
				peeking = false
		elif fire_cd <= 0.0:
			peeking = true
			_peek_t = 1.25
			shoot_now = true
			fire_cd = randf_range(2.6, 5.2)
		rotation.y = lerp_angle(rotation.y, 0.0, 1.0 - exp(-delta * 8.0))
	elif patrol_span > 0.0:
		# Speed multiplier doubles when alerted; phase advances by m/s / span
		# so a 0.55 m/s patrol actually walks 0.55 m per second.
		var sp := patrol_speed * (2.4 if alert_t > 0.0 else 1.0)
		patrol_phase += delta * sp / maxf(patrol_span, 0.1)
		position.x = patrol_center + sin(patrol_phase) * patrol_span
		# Shoulders turn a little with the direction of travel.
		rotation.y = clampf(cos(patrol_phase) * 0.30, -0.30, 0.30)
	else:
		# Standing sentry: slow idle weight shift.
		pivot.position.y = _base_y + sin(t * 0.9 + patrol_center) * 0.008
	if alert_t > 0.0:
		alert_t = maxf(0.0, alert_t - delta)
	var want := 1.0 if alert_t > 0.0 else 0.0
	# In cover: 1.70 (0.51 m down) puts helmet and head below the 1.43 m
	# sightline over a 1.51 m wall from the 46.4 m perch; 0.10 while peeking
	# lifts head and helmet ~0.30 m clear of the wall for the 1.25 s peek.
	if in_cover:
		want = 0.10 if peeking else 1.70
	var rate := 7.0
	if flinch_t > 0.0:
		flinch_t = maxf(0.0, flinch_t - delta)
		want = 1.45
		rate = 18.0
	_crouch = lerpf(_crouch, want, 1.0 - exp(-delta * rate))
	if patrol_span <= 0.0:
		pivot.position.y = _base_y - 0.30 * _crouch
	else:
		pivot.position.y = -0.30 * _crouch
	pivot.rotation.z = 0.12 * _crouch
