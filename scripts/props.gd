extends RefCounted
## Reactive things to shoot at, on the range and around the mission base:
## glass bottles that shatter, water jugs that burst and hop, tin cans that
## fly off and tumble, melons that splat, swinging steel gongs, oil drums.
## Every prop is a StaticBody3D with a "prop" meta (the kind) and a
## "surface" meta, so the bullet's material physics (impact.gd) applies to it
## like every other surface. Knocked or broken props reset after RESET_S.

const Impact := preload("res://scripts/impact.gd")

const RESET_S := 12.0
const G := 9.81

# label, surface, collider size (m), mass (kg)
const KINDS := {
	"bottle": {"label": "BOTTLE", "surface": "glass", "size": Vector3(0.075, 0.30, 0.075), "mass": 0.45},
	"jug":    {"label": "WATER JUG", "surface": "water", "size": Vector3(0.20, 0.30, 0.20), "mass": 4.0},
	"can":    {"label": "TIN CAN", "surface": "steel", "size": Vector3(0.068, 0.12, 0.068), "mass": 0.015},
	"melon":  {"label": "MELON", "surface": "body", "size": Vector3(0.24, 0.22, 0.24), "mass": 5.0},
	"gong":   {"label": "GONG", "surface": "steel", "size": Vector3(0.60, 0.60, 0.025), "mass": 14.0},
	"drum":   {"label": "OIL DRUM", "surface": "steel", "size": Vector3(0.58, 0.88, 0.58), "mass": 30.0},
}


static func _m(c: Color, rough: float, metal: float = 0.0, alpha: float = 1.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(c.r, c.g, c.b, alpha)
	m.roughness = rough
	m.metallic = metal
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return m


static func _mesh_for(kind: String) -> Array:
	# [mesh, material, local offset]
	var s: Vector3 = KINDS[kind]["size"]
	match kind:
		"bottle":
			var cm := CylinderMesh.new()
			cm.top_radius = s.x * 0.22
			cm.bottom_radius = s.x * 0.5
			cm.height = s.y
			cm.radial_segments = 12
			return [cm, _m(Color(0.16, 0.42, 0.18), 0.08, 0.0, 0.72)]
		"jug":
			var bm := BoxMesh.new()
			bm.size = s
			return [bm, _m(Color(0.80, 0.86, 0.92), 0.35, 0.0, 0.85)]
		"can":
			var cn := CylinderMesh.new()
			cn.top_radius = s.x * 0.5
			cn.bottom_radius = s.x * 0.5
			cn.height = s.y
			cn.radial_segments = 12
			return [cn, _m(Color(0.75, 0.20, 0.16), 0.35, 0.7)]
		"melon":
			var sp := SphereMesh.new()
			sp.radius = s.x * 0.5
			sp.height = s.y
			sp.radial_segments = 14
			sp.rings = 7
			return [sp, _m(Color(0.17, 0.36, 0.12), 0.55)]
		"gong":
			var gm := CylinderMesh.new()
			gm.top_radius = s.x * 0.5
			gm.bottom_radius = s.x * 0.5
			gm.height = s.z
			gm.radial_segments = 24
			return [gm, _m(Color(0.70, 0.56, 0.22), 0.30, 0.9)]
		_:
			var dm := CylinderMesh.new()
			dm.top_radius = s.x * 0.5
			dm.bottom_radius = s.x * 0.5
			dm.height = s.y
			dm.radial_segments = 16
			return [dm, _m(Color(0.20, 0.30, 0.42), 0.5, 0.6)]


## Place one prop. `stand_h` > 0 adds a wooden post under it (also shootable).
## `solids` is the array the map toggles (range vs mission colliders).
static func add(host, parent: Node3D, kind: String, pos: Vector3, solids: Array, stand_h: float = 0.0, start_on: bool = true) -> StaticBody3D:
	var layer := 1 if start_on else 0
	var d: Dictionary = KINDS[kind]
	var s: Vector3 = d["size"]
	if stand_h > 0.0:
		var post := StaticBody3D.new()
		post.collision_layer = layer
		post.collision_mask = 0
		post.set_meta("surface", "wood")
		var pmi := MeshInstance3D.new()
		var pbm := BoxMesh.new()
		pbm.size = Vector3(0.09, stand_h, 0.09)
		pmi.mesh = pbm
		pmi.material_override = _m(Color(0.42, 0.31, 0.20), 0.9)
		post.add_child(pmi)
		var pcs := CollisionShape3D.new()
		var pbs := BoxShape3D.new()
		pbs.size = pbm.size
		pcs.shape = pbs
		post.add_child(pcs)
		parent.add_child(post)
		post.position = pos + Vector3(0.0, stand_h * 0.5, 0.0)
		solids.append(post)
	var sb := StaticBody3D.new()
	sb.collision_layer = layer
	sb.collision_mask = 0
	sb.set_meta("prop", kind)
	sb.set_meta("surface", d["surface"])
	var mm: Array = _mesh_for(kind)
	var mi := MeshInstance3D.new()
	mi.mesh = mm[0]
	mi.material_override = mm[1]
	sb.add_child(mi)
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = s
	cs.shape = bs
	sb.add_child(cs)
	parent.add_child(sb)
	var home := pos + Vector3(0.0, stand_h + s.y * 0.5, 0.0)
	if kind == "gong":
		# Hangs from a frame: two posts and a bar; the plate faces the shooter.
		var bar_h := pos.y + 1.6
		for sx in [-0.55, 0.55]:
			var fp := MeshInstance3D.new()
			var fb := BoxMesh.new()
			fb.size = Vector3(0.08, 1.7, 0.08)
			fp.mesh = fb
			fp.material_override = _m(Color(0.25, 0.25, 0.26), 0.6, 0.6)
			fp.position = Vector3(pos.x + sx, pos.y + 0.85, pos.z)
			parent.add_child(fp)
		var top := MeshInstance3D.new()
		var tb := BoxMesh.new()
		tb.size = Vector3(1.2, 0.07, 0.07)
		top.mesh = tb
		top.material_override = _m(Color(0.25, 0.25, 0.26), 0.6, 0.6)
		top.position = Vector3(pos.x, bar_h, pos.z)
		parent.add_child(top)
		mi.rotation_degrees = Vector3(90.0, 0.0, 0.0)
		home = Vector3(pos.x, bar_h - 0.55, pos.z)
		sb.set_meta("pivot", Vector3(pos.x, bar_h, pos.z))
	sb.position = home
	sb.set_meta("home", home)
	sb.set_meta("layer", 1)
	sb.set_meta("on", start_on)
	solids.append(sb)
	host.props.append(sb)
	return sb


## A bullet hit a prop: break it, knock it or swing it. Momentum transfer is
## m_bullet * dv (dv = speed lost in the prop), so a pass-through round
## barely moves a can while one that stops in a jug shoves it.
static func hit(host, sb: StaticBody3D, pos: Vector3, vel: Vector3, exit_vel: Vector3, bullet_kg: float) -> void:
	var kind := str(sb.get_meta("prop"))
	var d: Dictionary = KINDS[kind]
	var dv := vel - exit_vel
	var push := dv * bullet_kg / float(d["mass"])
	match kind:
		"bottle", "melon":
			_break(sb)
		"jug":
			# Hydraulic shock bursts the jug and throws it up and back.
			_break(sb)
		"can":
			# Thin can: a pass-through still slaps it 8-15 m/s (petalled metal
			# grabs the round), plus spin.
			var v: Vector3 = vel.normalized() * clampf(push.length() * 0.06 + 8.0, 8.0, 15.0) + Vector3(0.0, randf_range(3.0, 6.0), 0.0)
			sb.set_meta("vel", v)
			sb.set_meta("spin", Vector3(randf_range(-25.0, 25.0), randf_range(-8.0, 8.0), randf_range(-25.0, 25.0)))
			sb.set_meta("t", 0.0)
		"gong":
			# Angular kick from the impulse at the plate's lever arm.
			var w: float = float(sb.get_meta("w", 0.0))
			# Plate speed = m_b*dv/M (~0.5 m/s for a 9.7 g round at 770 m/s
			# on 14 kg); hanging 0.55 m below the bar -> w = v/L (~1 rad/s).
			sb.set_meta("w", w + push.z / 0.55)
			sb.set_meta("swing", true)
		"drum":
			sb.set_meta("rock", float(sb.get_meta("rock", 0.0)) + clampf(push.length() * 4.0, 0.02, 0.08))
			sb.set_meta("t", 0.0)


static func _break(sb: StaticBody3D) -> void:
	sb.visible = false
	sb.collision_layer = 0
	sb.set_meta("broken", true)
	sb.set_meta("t", 0.0)


static func update(host, delta: float) -> void:
	for sb in host.props:
		if not is_instance_valid(sb):
			continue
		var kind := str(sb.get_meta("prop"))
		if sb.has_meta("broken"):
			var tb: float = float(sb.get_meta("t")) + delta
			sb.set_meta("t", tb)
			if tb > RESET_S:
				reset(sb)
			continue
		if sb.has_meta("vel"):
			var t: float = float(sb.get_meta("t")) + delta
			sb.set_meta("t", t)
			var v: Vector3 = sb.get_meta("vel")
			v.y -= G * delta
			sb.position += v * delta
			sb.rotation += Vector3(sb.get_meta("spin")) * delta
			var floor_y: float = float(sb.get_meta("floor_y", 0.04))
			if sb.position.y < floor_y:
				sb.position.y = floor_y
				v = Vector3(v.x * 0.5, absf(v.y) * 0.3, v.z * 0.5)
				sb.set_meta("spin", Vector3(sb.get_meta("spin")) * 0.6)
				if v.length() < 0.6:
					v = Vector3.ZERO
					sb.set_meta("spin", Vector3.ZERO)
			sb.set_meta("vel", v)
			if t > RESET_S:
				reset(sb)
		elif kind == "gong" and sb.has_meta("swing"):
			# Damped pendulum, L = 0.55 m: theta'' = -g/L sin(theta) - c theta'.
			var th: float = float(sb.get_meta("th", 0.0))
			var w2: float = float(sb.get_meta("w", 0.0))
			w2 += (-G / 0.55 * sin(th) - 0.35 * w2) * delta
			th += w2 * delta
			sb.set_meta("th", th)
			sb.set_meta("w", w2)
			var pv: Vector3 = sb.get_meta("pivot")
			sb.position = pv + Vector3(0.0, -0.55 * cos(th), 0.55 * sin(th))
			sb.rotation.x = -th
			if absf(th) < 0.002 and absf(w2) < 0.01:
				sb.remove_meta("swing")
		elif kind == "drum" and sb.has_meta("rock"):
			var tr: float = float(sb.get_meta("t")) + delta
			sb.set_meta("t", tr)
			var a: float = float(sb.get_meta("rock")) * exp(-tr * 3.0) * sin(tr * 14.0)
			sb.rotation.x = a
			if tr > 2.0:
				sb.rotation.x = 0.0
				sb.remove_meta("rock")


static func reset(sb: StaticBody3D) -> void:
	sb.visible = true
	sb.collision_layer = 1 if bool(sb.get_meta("on", true)) else 0
	sb.position = sb.get_meta("home")
	sb.rotation = Vector3.ZERO
	for k in ["broken", "vel", "spin", "t"]:
		if sb.has_meta(k):
			sb.remove_meta(k)


## Procedural ricochet whine: a falling, wavering whistle with a hiss onset.
## 0.7 s, 22.05 kHz mono 16-bit, built once.
static func make_whine() -> AudioStreamWAV:
	var rate := 22050
	var n := int(rate * 0.7)
	var data := PackedByteArray()
	data.resize(n * 2)
	var ph := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	for i in n:
		var t := float(i) / rate
		var f := lerpf(3400.0, 1300.0, t / 0.7) * (1.0 + 0.06 * sin(t * 70.0))
		ph += TAU * f / rate
		var env := minf(t / 0.01, 1.0) * exp(-t * 4.5)
		var s := sin(ph) * 0.55 * env + rng.randf_range(-1.0, 1.0) * 0.35 * exp(-t * 30.0)
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 30000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.stereo = false
	w.data = data
	return w


## Procedural glass shatter: a crack plus a cloud of short high tinkles.
static func make_shatter() -> AudioStreamWAV:
	var rate := 22050
	var n := int(rate * 0.6)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 777
	for i in int(rate * 0.03):
		buf[i] += rng.randf_range(-1.0, 1.0) * (1.0 - float(i) / (rate * 0.03))
	for k in 26:
		var start := int(rng.randf_range(0.0, 0.35) * rate)
		var f := rng.randf_range(2500.0, 6500.0)
		var amp := rng.randf_range(0.12, 0.35)
		for j in int(rate * 0.08):
			if start + j >= n:
				break
			buf[start + j] += sin(TAU * f * j / rate) * amp * exp(-float(j) / (rate * 0.015))
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		data.encode_s16(i * 2, int(clampf(buf[i] * 0.7, -1.0, 1.0) * 30000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.data = data
	return w
