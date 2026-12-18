extends Node3D
# Enemy rifleman for the sniper mission, rewritten 2026-12-18.
# User: "if you shoot one time the entire base is alerted and all the enemies
# hide behind sandbags ... their heads aren't out long enough ... make them
# much more dynamic". Old model: any shot alerted all four, each ran to its
# wall and showed its head for 1.25 s every 2.6-5.2 s.
#
# New model: each soldier has its own AWARENESS (0..1.5) fed by stimuli that
# main.gd sends with a reaction delay (sound travels at 343 m/s, so a hostile
# 600 m away hears the shot ~1.7 s after the muzzle flash):
#   calm       < 0.3  patrol / sentry, idle head turns
#   suspicious 0.3+   stop, rifle up, half crouch, scan, maybe walk a few
#                     metres toward what they heard; HEAD AND BODY EXPOSED
#   combat     0.7+   take cover, peek 2.4-3.8 s (was 1.25) to aim and fire,
#                     relocate between two covers across open ground
#   search     after combat calms: stand up beside cover and scan, then
#                     walk back to the patrol
# Shot sounds alone are capped at "suspicious"; only direct evidence (a round
# landing near them, a crack past the head, a wound, a buddy dropping within
# 30 m, or a shout from a soldier within 40 m) puts a hostile into combat.
#
# Figure: articulated low-poly soldier (hips/knees bend for crouch and walk,
# rifle swings from carry to shouldered aim, head turns while scanning) with
# the same HEAD/CHEST/LEGS collider split the steel plates use.

const UNIFORMS := [Color(0.205, 0.225, 0.150), Color(0.290, 0.262, 0.185), Color(0.170, 0.190, 0.160), Color(0.235, 0.215, 0.165)]
const VEST := Color(0.105, 0.115, 0.085)
const HELMET := Color(0.165, 0.180, 0.120)
const SKIN := Color(0.520, 0.405, 0.310)
const BOOT := Color(0.070, 0.065, 0.055)
const STEEL := Color(0.075, 0.080, 0.085)
const PACK := Color(0.240, 0.215, 0.160)
const LEG := 0.44  # thigh and shin length; hip at 0.88 m standing

var distance := 500.0
var patrol_center := 0.0
var patrol_span := 0.0
var patrol_speed := 0.5
var patrol_phase := 0.0
var hp := 2
var down := false
var pivot: Node3D
var bodies: Array = []
# Two covers: cover_pos (main.gd, right-hand sandbags) and cover_alt (left).
var cover_pos := Vector3.ZERO
var cover_alt := Vector3.ZERO
var home := Vector3.ZERO
# AI state (read by main.gd and the self-test).
var state := "calm"
var awareness := 0.0
var flinch_t := 0.0
var cover_going := false
var in_cover := false
var peeking := false
var shoot_now := false
var shout_now := false
var fire_cd := 0.0
var focus := Vector3(0.0, 46.0, 3.0)
# Personality, rolled at spawn: reaction time and courage (brave ones peek
# longer, fire twice and relocate in the open more often).
var react := 0.5
var courage := 0.5

var _upper: Node3D
var _head: Node3D
var _rifle: Node3D
var _hips: Array = []
var _knees: Array = []
var _arms: Array = []
var _crouch := 0.0
var _want_crouch := 0.0
var _aim := 0.0
var _want_aim := 0.0
var _speed := 0.0
var _walk := 0.0
var _fall_t := -1.0
var _fall_side := 0.0
var _pending: Array = []
var _calm_t := 0.0
var _phase_t := 0.0
var _sub := "hide"
var _peek_len := 0.0
var _shot_at := 0.0
var _shots_left := 0
var _peeks_left := 3
var _cover_target := Vector3.ZERO
var _shout_t := -1.0
var _investigate := Vector3.ZERO
var _returning := false
var _scan := 0.0


func _ready() -> void:
	set_meta("distance", distance)
	set_meta("enemy", true)
	var seed_i := int(absf(distance * 7.0 + patrol_center * 13.0))
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_i
	react = rng.randf_range(0.30, 0.85)
	courage = rng.randf_range(0.2, 0.9)
	_scan = rng.randf_range(0.0, TAU)
	pivot = Node3D.new()
	pivot.name = "Pivot"
	add_child(pivot)
	set_meta("pivot", pivot)
	_build_figure(rng)
	# Colliders ride on the upper body so a crouch really lowers the head.
	bodies.append(_add_body(Vector3(0.26, 0.26, 0.26), Vector3(0.0, 1.62, 0.01), "HEAD"))
	bodies.append(_add_body(Vector3(0.56, 0.64, 0.30), Vector3(0.0, 1.17, 0.0), "CHEST"))
	bodies.append(_add_body(Vector3(0.17, 0.54, 0.19), Vector3(-0.33, 1.13, 0.02), "CHEST"))
	bodies.append(_add_body(Vector3(0.17, 0.54, 0.19), Vector3(0.33, 1.13, 0.02), "CHEST"))
	bodies.append(_add_body(Vector3(0.42, 0.86, 0.24), Vector3(0.0, 0.45, 0.0), "LEGS"))


func _build_figure(rng: RandomNumberGenerator) -> void:
	var uniform := _mat(UNIFORMS[rng.randi() % UNIFORMS.size()], 0.95)
	var vest := _mat(VEST, 0.92)
	var helmet := _mat(HELMET, 0.80)
	var skin := _mat(SKIN.darkened(rng.randf_range(0.0, 0.35)), 0.86)
	var boot := _mat(BOOT, 0.90)
	var steel := _mat(STEEL, 0.55, 0.45)
	var pack := _mat(PACK, 0.94)
	# Legs: hip joint -> thigh, knee joint -> shin + boot. Bending these
	# (not sinking the figure into the ground) is what a crouch looks like.
	for sx in [-0.12, 0.12]:
		var hip := Node3D.new()
		hip.position = Vector3(sx, LEG * 2.0, 0.0)
		pivot.add_child(hip)
		_box(hip, Vector3(0.17, LEG + 0.02, 0.20), Vector3(0.0, -LEG * 0.5, 0.0), uniform)
		var knee := Node3D.new()
		knee.position = Vector3(0.0, -LEG, 0.0)
		hip.add_child(knee)
		_box(knee, Vector3(0.155, LEG - 0.04, 0.18), Vector3(0.0, -LEG * 0.5 + 0.03, 0.0), uniform)
		_box(knee, Vector3(0.17, 0.08, 0.07), Vector3(0.0, -0.02, 0.10), vest)  # knee pad
		_box(knee, Vector3(0.19, 0.12, 0.30), Vector3(0.0, -LEG + 0.04, 0.04), boot)
		_hips.append(hip)
		_knees.append(knee)
	_upper = Node3D.new()
	pivot.add_child(_upper)
	# Torso, plate carrier with pouches, pack, belt.
	_box(_upper, Vector3(0.44, 0.30, 0.24), Vector3(0.0, 0.98, 0.0), uniform)
	_box(_upper, Vector3(0.50, 0.50, 0.26), Vector3(0.0, 1.22, 0.0), uniform)
	_box(_upper, Vector3(0.52, 0.38, 0.30), Vector3(0.0, 1.25, 0.0), vest)
	for px in [-0.14, 0.0, 0.14]:
		_box(_upper, Vector3(0.11, 0.13, 0.06), Vector3(px, 1.12, 0.17), vest)
	_box(_upper, Vector3(0.46, 0.06, 0.27), Vector3(0.0, 0.88, 0.0), vest)
	if rng.randf() < 0.75:
		_box(_upper, Vector3(0.34, 0.42, 0.18), Vector3(0.0, 1.22, -0.22), pack)
		if rng.randf() < 0.5:
			# Radio whip: a thin dark line above the shoulder reads at range.
			_box(_upper, Vector3(0.015, 0.70, 0.015), Vector3(-0.12, 1.70, -0.26), steel, Vector3(-8.0, 0.0, 0.0))
	# Arms on shoulder joints (pose blended between carry and aim).
	for sx in [-0.31, 0.31]:
		var sh := Node3D.new()
		sh.position = Vector3(sx, 1.42, 0.02)
		_upper.add_child(sh)
		_box(sh, Vector3(0.14, 0.56, 0.16), Vector3(0.0, -0.27, 0.0), uniform)
		_box(sh, Vector3(0.10, 0.11, 0.12), Vector3(0.0, -0.57, 0.0), skin)
		_arms.append(sh)
	# Head on its own joint so it can turn while scanning.
	_head = Node3D.new()
	_head.position = Vector3(0.0, 1.47, 0.0)
	_upper.add_child(_head)
	_box(_head, Vector3(0.12, 0.10, 0.12), Vector3(0.0, 0.02, 0.0), skin)
	_ball(_head, 0.115, Vector3(0.0, 0.14, 0.01), skin)
	if rng.randf() < 0.7:
		var helm := _ball(_head, 0.135, Vector3(0.0, 0.185, -0.005), helmet)
		helm.scale = Vector3(1.04, 0.78, 1.06)
		_box(_head, Vector3(0.20, 0.035, 0.04), Vector3(0.0, 0.20, 0.12), steel)  # goggles
	else:
		# Boonie hat: crown + wide brim, a different silhouette at range.
		var crown := _ball(_head, 0.125, Vector3(0.0, 0.20, 0.0), uniform)
		crown.scale = Vector3(1.0, 0.62, 1.0)
		var brim := CylinderMesh.new()
		brim.top_radius = 0.20
		brim.bottom_radius = 0.20
		brim.height = 0.02
		var bm := MeshInstance3D.new()
		bm.mesh = brim
		bm.material_override = uniform
		bm.position = Vector3(0.0, 0.18, 0.0)
		_head.add_child(bm)
	# Rifle on its own node: body, magazine, optic.
	_rifle = Node3D.new()
	_upper.add_child(_rifle)
	_box(_rifle, Vector3(0.05, 0.075, 0.95), Vector3.ZERO, steel)
	_box(_rifle, Vector3(0.04, 0.16, 0.06), Vector3(0.0, -0.10, 0.08), steel)
	_box(_rifle, Vector3(0.04, 0.05, 0.16), Vector3(0.0, 0.06, -0.02), steel)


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
	_upper.add_child(body)
	return body


func set_active(on: bool) -> void:
	var layer := 1 if on else 0
	for b in bodies:
		if is_instance_valid(b):
			b.collision_layer = layer


## Something was heard or seen. `amount` adds awareness but never lifts it
## past `cap` (shot sounds are capped below combat); applied after `delay`
## seconds plus this soldier's own reaction time. `look` != ZERO also walks
## a suspicious soldier a few metres toward that point.
func stimulus(amount: float, cap: float, pos: Vector3, delay: float = 0.0, look: bool = false) -> void:
	if down:
		return
	_pending.append({"t": delay + react, "a": amount, "cap": cap, "pos": pos, "look": look})


func _apply(s: Dictionary) -> void:
	var cap: float = float(s["cap"])
	if awareness < cap:
		awareness = minf(cap, awareness + float(s["a"]))
	_calm_t = 0.0
	focus = s["pos"]
	if bool(s["look"]) and state != "combat":
		var to: Vector3 = focus - home
		to.y = 0.0
		var dl := to.length()
		# Walk at most 12 m off the mark: enough to step into the open and
		# change the shot, not enough to wander behind the buildings.
		_investigate = home + to / maxf(dl, 0.01) * clampf(dl - 3.0, 0.0, 12.0) if dl > 4.0 else Vector3.ZERO
	if in_cover and _sub == "hide":
		# Rounds landing while they are down keep their head down longer.
		_phase_t = minf(_phase_t + 0.8, 5.0)


# Compatibility shim for older callers: a moderate suspicious stimulus.
func alert(_seconds: float) -> void:
	stimulus(0.4, 0.6, focus, 0.0)


# A round cracking past or striking beside them: dive hard (18/s instead of
# 7/s), and abort a peek so they drop back behind the bags.
func flinch(seconds: float = 1.0) -> void:
	flinch_t = maxf(flinch_t, seconds)
	if peeking:
		peeking = false
		_sub = "hide"
		_phase_t = randf_range(2.2, 3.6)


## Direct threat (wound, crack past the head): go to combat and run for cover.
func go_cover() -> void:
	if down:
		return
	awareness = maxf(awareness, 1.0)
	_calm_t = 0.0
	_pending.clear()
	if state != "combat":
		_enter_combat()
	elif not in_cover and not cover_going:
		cover_going = true


## Self-test helper: stand on the mark, calm, no pending stimuli.
func reset_to_mark() -> void:
	position = Vector3(home.x, position.y, home.z)
	rotation.y = 0.0
	state = "calm"
	awareness = 0.0
	cover_going = false
	in_cover = false
	peeking = false
	shoot_now = false
	_pending.clear()
	_investigate = Vector3.ZERO
	_returning = false
	flinch_t = 0.0


func _enter_combat() -> void:
	state = "combat"
	_investigate = Vector3.ZERO
	_returning = false
	in_cover = false
	peeking = false
	_peeks_left = randi_range(2, 4)
	_shout_t = randf_range(1.5, 3.5)
	_cover_target = _nearest_cover()
	cover_going = _cover_target != Vector3.ZERO


func _nearest_cover() -> Vector3:
	if cover_alt == Vector3.ZERO:
		return cover_pos
	if cover_pos == Vector3.ZERO:
		return cover_alt
	var da := Vector2(cover_pos.x - position.x, cover_pos.z - position.z).length()
	var db := Vector2(cover_alt.x - position.x, cover_alt.z - position.z).length()
	return cover_pos if da <= db else cover_alt


# Apply one hit. Returns {"killed": bool, "points": int}.
func hit(zone: String, power: int = 1) -> Dictionary:
	if down:
		return {"killed": false, "points": 0}
	if zone == "HEAD":
		_die()
		return {"killed": true, "points": 100}
	hp -= maxi(1, power)
	if hp <= 0:
		_die()
		return {"killed": true, "points": 55 if zone == "CHEST" else 40}
	flinch(0.6)
	return {"killed": false, "points": 15}


func _die() -> void:
	down = true
	_fall_t = 0.0
	# Fall backward or crumple to one side, so the bodies don't all match.
	_fall_side = [-1.0, 0.0, 1.0][randi() % 3]
	peeking = false
	shoot_now = false


func _move_to(p: Vector3, speed: float, delta: float) -> bool:
	var to: Vector3 = p - position
	to.y = 0.0
	var d := to.length()
	if d <= 0.12:
		position = Vector3(p.x, position.y, p.z)
		_speed = 0.0
		return true
	var step := minf(d, speed * delta)
	position += to / d * step
	_speed = step / maxf(delta, 0.0001)
	rotation.y = lerp_angle(rotation.y, atan2(to.x, to.z), 1.0 - exp(-delta * 10.0))
	return false


func _face(p: Vector3, delta: float, rate: float = 5.0) -> void:
	var to: Vector3 = p - position
	if Vector2(to.x, to.z).length() > 0.5:
		rotation.y = lerp_angle(rotation.y, atan2(to.x, to.z), 1.0 - exp(-delta * rate))


func tick(delta: float, t: float) -> void:
	if down:
		_tick_fall(delta)
		return
	if home == Vector3.ZERO:
		home = position
	# Deliver queued stimuli whose delay has run out.
	var i := 0
	while i < _pending.size():
		_pending[i]["t"] = float(_pending[i]["t"]) - delta
		if float(_pending[i]["t"]) <= 0.0:
			_apply(_pending[i])
			_pending.remove_at(i)
		else:
			i += 1
	# Awareness decays once things go quiet: ~15 s before a combat soldier
	# starts to relax, ~6 s for a suspicious one.
	_calm_t += delta
	if state == "combat":
		if _calm_t > 15.0:
			awareness -= 0.025 * delta
	elif _calm_t > 6.0:
		awareness -= 0.035 * delta
	awareness = maxf(0.0, awareness)
	_think()
	_speed = 0.0
	_head.rotation.y = lerp_angle(_head.rotation.y, 0.0, 1.0 - exp(-delta * 3.0))
	match state:
		"calm":
			_tick_calm(delta, t)
		"suspicious":
			_tick_suspicious(delta, t)
		"combat":
			_tick_combat(delta)
		"search":
			_tick_search(delta, t)
	if _shout_t > 0.0:
		_shout_t -= delta
		if _shout_t <= 0.0:
			shout_now = true
	_animate(delta, t)


func _think() -> void:
	if awareness >= 0.7 and state != "combat":
		_enter_combat()
	elif state == "combat" and awareness < 0.7:
		state = "search"
		cover_going = false
		in_cover = false
		peeking = false
		_phase_t = randf_range(6.0, 10.0)
	elif state == "calm" and awareness >= 0.3:
		state = "suspicious"
	elif state == "suspicious" and awareness < 0.3:
		state = "calm"
		_returning = true
		_investigate = Vector3.ZERO


func _patrol_point() -> Vector3:
	return Vector3(patrol_center + sin(patrol_phase) * patrol_span, position.y, home.z)


func _tick_calm(delta: float, t: float) -> void:
	_want_crouch = 0.0
	_want_aim = 0.0
	if _returning:
		if _move_to(_patrol_point(), 1.0, delta):
			_returning = false
		return
	if patrol_span > 0.0:
		var x0 := position.x
		patrol_phase += delta * patrol_speed / maxf(patrol_span, 0.1)
		position.x = patrol_center + sin(patrol_phase) * patrol_span
		_speed = absf(position.x - x0) / maxf(delta, 0.0001)
		# Shoulders turn a little with the direction of travel.
		rotation.y = clampf(cos(patrol_phase) * 0.30, -0.30, 0.30)
	else:
		rotation.y = lerp_angle(rotation.y, 0.0, 1.0 - exp(-delta * 2.0))
	# Bored idle look-around.
	_head.rotation.y = sin(t * 0.35 + _scan) * 0.55


func _tick_suspicious(delta: float, t: float) -> void:
	# Heard something: rifle up, half crouch, look for it. This is the long
	# head-exposed window the old model never gave.
	_want_crouch = 0.30
	_want_aim = 0.55
	if _investigate != Vector3.ZERO:
		if _move_to(_investigate, 1.1, delta):
			_investigate = Vector3.ZERO
		return
	_face(focus, delta, 3.0)
	_head.rotation.y = sin(t * 0.8 + _scan) * 0.6


func _tick_search(delta: float, t: float) -> void:
	# Combat has cooled: stand up beside the cover and glass the hills.
	_want_crouch = 0.0
	_want_aim = 0.75
	_face(focus, delta, 3.0)
	_head.rotation.y = sin(t * 0.6 + _scan) * 0.5
	_phase_t -= delta
	if _phase_t <= 0.0:
		awareness = minf(awareness, 0.25)
		state = "calm"
		_returning = true


func _tick_combat(delta: float) -> void:
	if cover_going:
		_want_crouch = 0.45
		_want_aim = 0.2
		if _move_to(_cover_target, 3.0 if hp >= 2 else 1.7, delta):
			cover_going = false
			in_cover = true
			_sub = "hide"
			_phase_t = randf_range(1.2, 2.4)
		return
	if not in_cover:
		_cover_target = _nearest_cover()
		cover_going = _cover_target != Vector3.ZERO
		return
	rotation.y = lerp_angle(rotation.y, 0.0, 1.0 - exp(-delta * 8.0))
	_phase_t -= delta
	if _sub == "hide":
		_want_crouch = 1.70
		_want_aim = 0.3
		fire_cd = maxf(0.0, _phase_t)
		if _phase_t <= 0.0:
			# Rise and aim. 2.4-3.8 s up (brave ones longer) instead of 1.25 s.
			_sub = "peek"
			peeking = true
			_peek_len = randf_range(2.4, 3.2) + courage * 0.6
			_phase_t = _peek_len
			_shot_at = _peek_len * randf_range(0.35, 0.6)
			_shots_left = 2 if courage > 0.6 else 1
	else:
		# 0.05 crouch: head and the top of the shoulders clear the bags.
		_want_crouch = 0.05
		_want_aim = 1.0
		if _shots_left > 0 and _peek_len - _phase_t >= _shot_at:
			shoot_now = true
			_shots_left -= 1
			_shot_at += 1.0
		if _phase_t <= 0.0:
			peeking = false
			_sub = "hide"
			_phase_t = randf_range(1.6, 3.2)
			fire_cd = _phase_t
			_peeks_left -= 1
			if _peeks_left <= 0:
				_peeks_left = randi_range(2, 4)
				# Relocate to the other cover across open ground.
				if cover_alt != Vector3.ZERO and randf() < 0.35 + courage * 0.4:
					var here := Vector3(position.x, 0.0, position.z)
					var other := cover_alt if here.distance_to(Vector3(cover_alt.x, 0.0, cover_alt.z)) > 0.5 else cover_pos
					if other != Vector3.ZERO:
						_cover_target = other
						in_cover = false
						cover_going = true


func _animate(delta: float, t: float) -> void:
	var want := _want_crouch
	var rate := 7.0
	if flinch_t > 0.0:
		flinch_t = maxf(0.0, flinch_t - delta)
		want = maxf(want, 1.45)
		rate = 18.0
	_crouch = lerpf(_crouch, want, 1.0 - exp(-delta * rate))
	_aim = lerpf(_aim, _want_aim, 1.0 - exp(-delta * 6.0))
	var drop := 0.30 * _crouch
	_upper.position.y = -drop
	_upper.rotation.x = 0.10 * minf(_crouch, 1.0) + (0.12 if _speed > 2.0 else 0.0)
	# Knees: hip height H = 0.88 - drop; each leg folds by acos(H/2 / LEG).
	var half := clampf((LEG * 2.0 - drop) * 0.5 / LEG, -1.0, 1.0)
	var bend := acos(half)
	_walk += _speed * delta * 3.2
	var stride := clampf(_speed / 1.2, 0.0, 1.0)
	for k in 2:
		var ph := _walk + PI * float(k)
		var swing := sin(ph) * 0.45 * stride
		var lift := maxf(0.0, -cos(ph)) * 0.7 * stride
		_hips[k].position.y = LEG * 2.0 - drop
		_hips[k].rotation.x = -bend - swing
		_knees[k].rotation.x = bend * 2.0 + lift
	# Arms and rifle: carry (slung across the chest) -> shouldered aim.
	_arms[0].rotation.x = lerpf(-0.55, -1.45, _aim)
	_arms[0].rotation.z = lerpf(-0.35, -0.15, _aim)
	_arms[1].rotation.x = lerpf(-0.30, -1.25, _aim)
	_arms[1].rotation.z = lerpf(0.10, 0.05, _aim)
	_rifle.position = Vector3(0.10, 1.04, 0.15).lerp(Vector3(0.12, 1.42, 0.32), _aim)
	_rifle.rotation = Vector3(deg_to_rad(-12.0), deg_to_rad(-20.0), deg_to_rad(6.0)).lerp(Vector3.ZERO, _aim)
	if _speed <= 0.01 and state == "calm":
		_upper.position.y += sin(t * 0.9 + patrol_center) * 0.008


func _tick_fall(delta: float) -> void:
	if _fall_t < 0.0:
		return
	_fall_t += delta
	var f: float = clampf(_fall_t / 0.6, 0.0, 1.0)
	# Knees give first, then the body topples.
	for k in 2:
		_hips[k].rotation.x = lerpf(_hips[k].rotation.x, -1.1, f)
		_knees[k].rotation.x = lerpf(_knees[k].rotation.x, 2.0, f)
	pivot.position.y = -0.25 * f
	if _fall_side == 0.0:
		pivot.rotation.x = -1.50 * f * f
	else:
		pivot.rotation.z = 1.45 * _fall_side * f * f
		pivot.rotation.x = -0.3 * f
	if f >= 1.0:
		_fall_t = -1.0
		set_meta("down", true)
		set_active(false)
