extends RefCounted
# Real impact geometry: plates, backing plates and scored rings are meshes
# carved by an analytic hole outline. Each grid cell is clipped against the
# signed distance of the hole (not just dropped whole), so the torn edge is a
# smooth curve at any zoom, and the wall through the plate thickness is a
# tube ribbon along the same outline (flaring on the spalled exit side).

const CELL := 0.011
const DISC_SEGS := 96
const DISC_RSTEP := 0.011
const WALL_SEGS := 72


static func make_hole(c: Vector2, r: float, blind: bool, depth: float, dir_ang: float = 0.0, crack_n: int = 0, rows: int = 2, jag: float = 1.0) -> Dictionary:
	# `e` stretches the outline along dir_ang (the bullet's travel direction in
	# the plate plane) so the tear is not radially symmetric; `ck` are tapered
	# radial cracks stored as factors of r so a scaled part (backing plate)
	# gets proportionally scaled cracks.
	var ck: Array = []
	for i in crack_n:
		var a: float = dir_ang + PI + randf_range(-1.9, 1.9)
		if i > 0:
			a = TAU * float(i) / float(crack_n) + randf_range(-0.35, 0.35)
		ck.append([a, randf_range(0.78, 0.92), randf_range(0.60, 1.50), randf_range(0.13, 0.24)])
	return {
		"c": c,
		"r": r,
		"a": [randf_range(0.08, 0.16) * jag, randf_range(0.06, 0.12) * jag, randf_range(0.03, 0.07) * jag, randf_range(0.015, 0.04) * jag],
		"f": [float(rndi(2, 3)), float(rndi(3, 5)), float(rndi(7, 10)), float(rndi(11, 17))],
		"p": [randf_range(0.0, TAU), randf_range(0.0, TAU), randf_range(0.0, TAU), randf_range(0.0, TAU)],
		"e": randf_range(0.14, 0.26) * jag,
		"dir": dir_ang,
		"ck": ck,
		"rows": rows,
		"lip": (1.14 if blind else 0.0),
		"blind": blind,
		"depth": depth,
	}


static func rndi(lo: int, hi: int) -> int:
	return lo + int(randf() * float(hi - lo + 1)) % (hi - lo + 1)


static func hole_r(h: Dictionary, ang: float) -> float:
	var amp: Array = h["a"]
	var frq: Array = h["f"]
	var ph: Array = h["p"]
	var k := 1.0 + float(amp[0]) * sin(ang * float(frq[0]) + float(ph[0])) \
		+ float(amp[1]) * sin(ang * float(frq[1]) + float(ph[1])) \
		+ float(amp[2]) * sin(ang * float(frq[2]) + float(ph[2])) \
		+ float(amp[3]) * sin(ang * float(frq[3]) + float(ph[3])) \
		+ float(h.get("e", 0.0)) * cos(ang - float(h.get("dir", 0.0)))
	return float(h["r"]) * maxf(0.5, k)


static func _crack(q: Vector2, c: Vector2, ang: float, start: float, length: float, w0: float) -> float:
	var dir := Vector2(cos(ang), sin(ang))
	var a: Vector2 = c + dir * start
	var b: Vector2 = c + dir * (start + length)
	var ab: Vector2 = b - a
	var t: float = clampf((q - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
	return q.distance_to(a + ab * t) - w0 * (1.0 - t)


static func sdf(holes: Array, p: Vector2, back: bool, spall: float) -> float:
	# Signed distance to the nearest hole edge (outline plus radial cracks),
	# negative inside the removed region. Back faces ignore blind craters and
	# evaluate the same shape scaled by `spall`, so the exit blowout is larger
	# and its cracks proportionally longer.
	var best: float = 1e9
	for h in holes:
		if back and bool(h["blind"]):
			continue
		var c: Vector2 = h["c"]
		var sc: float = spall if back else 1.0
		var q: Vector2 = p if not back else c + (p - c) / sc
		var dx: float = q.x - c.x
		var dy: float = q.y - c.y
		var rr: float = hole_r(h, atan2(dy, dx))
		var d: float = sqrt(dx * dx + dy * dy) - rr
		var hr: float = float(h["r"])
		for cr in h.get("ck", []):
			# Start radius at the crack's own angle so its base stays welded to
			# the rim wherever the harmonic outline sits.
			var rcr: float = hole_r(h, float(cr[0]))
			var cd: float = _crack(q, c, float(cr[0]), rcr * float(cr[1]), hr * float(cr[2]), hr * float(cr[3]))
			if cd < d:
				d = cd
		d *= sc
		if d < best:
			best = d
	return best


static func _v(st: SurfaceTool, p: Vector3, n: Vector3) -> void:
	st.set_normal(n)
	st.add_vertex(p)


static func _tri_n(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, hint: Vector3) -> void:
	var n: Vector3 = (b - a).cross(c - a)
	if n.length_squared() < 1e-16:
		return
	if n.dot(hint) < 0.0:
		var tmp := b
		b = c
		c = tmp
		n = -n
	n = n.normalized()
	# Godot front faces are clockwise from the viewer: reverse the CCW order.
	_v(st, a, n)
	_v(st, c, n)
	_v(st, b, n)


static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	# Quad whose +Z-facing normal is (b-a)x(c-a); kept for the box sides.
	var n: Vector3 = (b - a).cross(c - a).normalized()
	_v(st, a, n)
	_v(st, c, n)
	_v(st, b, n)
	_v(st, a, n)
	_v(st, d, n)
	_v(st, c, n)


static func _face_quad(st: SurfaceTool, p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, z: float, hint: Vector3, holes: Array, back: bool, spall: float) -> void:
	# Emits the part of a cell quad that lies outside every hole, clipping the
	# polygon at the analytic edge (linear crossing along each cell edge, so
	# neighbouring cells stay watertight).
	var pts: Array = [p0, p1, p2, p3]
	var val: Array = []
	var nin := 0
	for q in pts:
		var d: float = sdf(holes, q, back, spall)
		val.append(d)
		if d < 0.0:
			nin += 1
	if nin == 0:
		_tri_n(st, Vector3(p0.x, p0.y, z), Vector3(p1.x, p1.y, z), Vector3(p2.x, p2.y, z), hint)
		_tri_n(st, Vector3(p0.x, p0.y, z), Vector3(p2.x, p2.y, z), Vector3(p3.x, p3.y, z), hint)
		return
	if nin == 4:
		return
	var out: Array = []
	for i in 4:
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[(i + 1) % 4]
		var va: float = val[i]
		var vb: float = val[(i + 1) % 4]
		if va >= 0.0:
			out.append(a)
		if (va >= 0.0) != (vb >= 0.0):
			out.append(a.lerp(b, clampf(va / (va - vb), 0.0, 1.0)))
	if out.size() < 3:
		return
	var v3: Array = []
	for q in out:
		v3.append(Vector3(q.x, q.y, z))
	for k in range(1, v3.size() - 1):
		_tri_n(st, v3[0], v3[k], v3[k + 1], hint)


static func _build_plate(size: Vector3, holes: Array, spall: float) -> Array:
	# Returns [skin_mesh, core_mesh]; either may be null.
	var hx: float = size.x * 0.5
	var hy: float = size.y * 0.5
	var hz: float = size.z * 0.5
	var nx: int = maxi(1, int(ceil(size.x / CELL)))
	var ny: int = maxi(1, int(ceil(size.y / CELL)))
	var cw: float = size.x / float(nx)
	var ch: float = size.y / float(ny)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var zp := Vector3(0.0, 0.0, 1.0)
	var zm := Vector3(0.0, 0.0, -1.0)
	for j in ny:
		for i in nx:
			var x0: float = -hx + float(i) * cw
			var x1: float = x0 + cw
			var y0: float = -hy + float(j) * ch
			var y1: float = y0 + ch
			var a := Vector2(x0, y0)
			var b := Vector2(x1, y0)
			var c := Vector2(x1, y1)
			var d := Vector2(x0, y1)
			_face_quad(st, a, b, c, d, hz, zp, holes, false, spall)
			_face_quad(st, b, a, d, c, -hz, zm, holes, true, spall)
	# Outer sides.
	_quad(st, Vector3(-hx, -hy, -hz), Vector3(-hx, hy, -hz), Vector3(-hx, hy, hz), Vector3(-hx, -hy, hz))
	_quad(st, Vector3(hx, -hy, hz), Vector3(hx, hy, hz), Vector3(hx, hy, -hz), Vector3(hx, -hy, -hz))
	_quad(st, Vector3(-hx, -hy, hz), Vector3(hx, -hy, hz), Vector3(hx, -hy, -hz), Vector3(-hx, -hy, -hz))
	_quad(st, Vector3(-hx, hy, -hz), Vector3(hx, hy, -hz), Vector3(hx, hy, hz), Vector3(-hx, hy, hz))
	var skin: ArrayMesh = st.commit()
	# Core: tube wall along each hole outline from the front face through the
	# thickness, flaring to r*spall at the exit, plus the floor of blind craters.
	var ct := SurfaceTool.new()
	ct.begin(Mesh.PRIMITIVE_TRIANGLES)
	for h in holes:
		var c2: Vector2 = h["c"]
		var is_blind: bool = bool(h["blind"])
		var zb: float = (hz - float(h["depth"])) if is_blind else -hz
		var bscale: float = 1.0 if is_blind else spall
		var rows: int = maxi(2, int(h.get("rows", 2)))
		# Ribbed radius multipliers: plywood tears in layers, so alternate the
		# tube radius slightly per depth row to leave visible torn laminae.
		var rib: Array = [1.0, 1.055, 1.015, 1.075] if rows == 4 else [1.0, 1.0]
		var zs: Array = []
		var rs: Array = []
		for k in rows:
			var f: float = float(k) / float(rows - 1)
			zs.append(lerpf(hz, zb, f))
			rs.append(lerpf(1.0, bscale, f) * float(rib[k]))
		# Tuck both rims 1.2 mm past the faces and 0.5 % inward so the tube
		# hides the sub-pixel gap against the clipped skin edge.
		zs[0] = hz + 0.0012
		if not is_blind:
			zs[rows - 1] = zb - 0.0012
		for s in WALL_SEGS:
			var a0: float = TAU * float(s) / float(WALL_SEGS)
			var a1: float = TAU * float(s + 1) / float(WALL_SEGS)
			var rt0: float = hole_r(h, a0)
			var rt1: float = hole_r(h, a1)
			for k in rows - 1:
				var f0r: float = float(rs[k]) * (0.995 if k == 0 else 1.0)
				var f1r: float = float(rs[k + 1]) * (1.005 if k == rows - 2 and not is_blind else 1.0)
				var t0 := Vector3(c2.x + cos(a0) * rt0 * f0r, c2.y + sin(a0) * rt0 * f0r, float(zs[k]))
				var t1 := Vector3(c2.x + cos(a1) * rt1 * f0r, c2.y + sin(a1) * rt1 * f0r, float(zs[k]))
				var b0 := Vector3(c2.x + cos(a0) * rt0 * f1r, c2.y + sin(a0) * rt0 * f1r, float(zs[k + 1]))
				var b1 := Vector3(c2.x + cos(a1) * rt1 * f1r, c2.y + sin(a1) * rt1 * f1r, float(zs[k + 1]))
				var inward := Vector3(c2.x - (t0.x + t1.x) * 0.5, c2.y - (t0.y + t1.y) * 0.5, 0.0)
				_tri_n(ct, t0, t1, b1, inward)
				_tri_n(ct, t0, b1, b0, inward)
		if is_blind:
			# Floor fan closing the crater at the blind depth.
			var f0 := Vector3(c2.x, c2.y, zb)
			for s in WALL_SEGS:
				var a0: float = TAU * float(s) / float(WALL_SEGS)
				var a1: float = TAU * float(s + 1) / float(WALL_SEGS)
				var b0 := Vector3(c2.x + cos(a0) * hole_r(h, a0), c2.y + sin(a0) * hole_r(h, a0), zb)
				var b1 := Vector3(c2.x + cos(a1) * hole_r(h, a1), c2.y + sin(a1) * hole_r(h, a1), zb)
				_tri_n(ct, f0, b0, b1, zp)
			# Raised torn lip: a 14 % wide ring lifted 1.6 mm off the face so
			# the pit reads with a bright crumpled rim, not a flat cutout.
			var lip: float = float(h.get("lip", 0.0))
			if lip > 1.0:
				for s in WALL_SEGS:
					var a0: float = TAU * float(s) / float(WALL_SEGS)
					var a1: float = TAU * float(s + 1) / float(WALL_SEGS)
					var r0: float = hole_r(h, a0)
					var r1: float = hole_r(h, a1)
					var zl: float = hz + 0.0016 + (0.0009 if s % 2 == 0 else 0.0)
					var i0 := Vector3(c2.x + cos(a0) * r0 * 1.002, c2.y + sin(a0) * r0 * 1.002, hz + 0.0006)
					var i1 := Vector3(c2.x + cos(a1) * r1 * 1.002, c2.y + sin(a1) * r1 * 1.002, hz + 0.0006)
					var o0 := Vector3(c2.x + cos(a0) * r0 * lip, c2.y + sin(a0) * r0 * lip, zl)
					var o1 := Vector3(c2.x + cos(a1) * r1 * lip, c2.y + sin(a1) * r1 * lip, zl)
					_tri_n(ct, i0, i1, o1, zp)
					_tri_n(ct, i0, o1, o0, zp)
	var core: ArrayMesh = ct.commit()
	if core.get_surface_count() == 0:
		core = null
	return [skin, core]


static func _build_disc(radius: float, thick: float, holes: Array) -> ArrayMesh:
	# Flat ring layer disc facing +Z, cells clipped at the analytic hole edge.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var zp := Vector3(0.0, 0.0, 1.0)
	var rings: int = maxi(1, int(ceil(radius / DISC_RSTEP)))
	var hz: float = thick * 0.5
	for k in rings:
		var r0: float = radius * float(k) / float(rings)
		var r1: float = radius * float(k + 1) / float(rings)
		for s in DISC_SEGS:
			var a0: float = TAU * float(s) / float(DISC_SEGS)
			var a1: float = TAU * float(s + 1) / float(DISC_SEGS)
			var p0 := Vector2(cos(a0) * r0, sin(a0) * r0)
			var p1 := Vector2(cos(a0) * r1, sin(a0) * r1)
			var p2 := Vector2(cos(a1) * r1, sin(a1) * r1)
			var p3 := Vector2(cos(a1) * r0, sin(a1) * r0)
			if holes.is_empty():
				_tri_n(st, Vector3(p0.x, p0.y, hz), Vector3(p1.x, p1.y, hz), Vector3(p2.x, p2.y, hz), zp)
				_tri_n(st, Vector3(p0.x, p0.y, hz), Vector3(p2.x, p2.y, hz), Vector3(p3.x, p3.y, hz), zp)
			else:
				_face_quad(st, p0, p1, p2, p3, hz, zp, holes, false, 1.0)
	return st.commit()


static func rebuild(part: MeshInstance3D) -> void:
	var kind: String = str(part.get_meta("pk", "plate"))
	var holes: Array = part.get_meta("holes", [])
	var spall: float = float(part.get_meta("spall", 1.0))
	var old_core: Node = part.get_node_or_null("Core")
	if old_core != null:
		old_core.queue_free()
	if kind == "disc":
		part.mesh = _build_disc(float(part.get_meta("radius", 0.1)), float(part.get_meta("thick", 0.008)), holes)
		return
	var built: Array = _build_plate(part.get_meta("size", Vector3(0.5, 0.5, 0.05)), holes, spall)
	part.mesh = built[0]
	if built[1] != null:
		var cm := MeshInstance3D.new()
		cm.name = "Core"
		cm.mesh = built[1]
		cm.material_override = part.get_meta("core_mat", null)
		cm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		part.add_child(cm)


static func add_hit(pivot: Node3D, hit: Vector3, r: float, blind: bool, depth: float, spall: float, dir_ang: float = 0.0, crack_n: int = 0, rows: int = 2, jag: float = 1.0) -> int:
	# Cuts one hole (shared jagged outline, stretched along dir_ang, with
	# optional radial cracks and layered wall rows) through every pierceable
	# part that overlaps it. Returns the number of parts cut.
	var base: Dictionary = make_hole(Vector2(hit.x, hit.y), r, blind, depth, dir_ang, crack_n, rows, jag)
	var count := 0
	for n in pivot.get_children():
		if not n.has_meta("pk"):
			continue
		var part: MeshInstance3D = n
		if not (part is MeshInstance3D):
			continue
		var pp: Vector3 = part.position
		var kind: String = str(part.get_meta("pk"))
		var hx: float
		var hy: float
		if kind == "disc":
			hx = float(part.get_meta("radius", 0.1))
			hy = hx
		else:
			var sz: Vector3 = part.get_meta("size")
			hx = sz.x * 0.5
			hy = sz.y * 0.5
		var dx: float = hit.x - pp.x
		var dy: float = hit.y - pp.y
		if absf(dx) > hx + r * 1.7 or absf(dy) > hy + r * 1.7:
			continue
		# Discs only receive the hole if the hole actually overlaps their radius.
		if kind == "disc" and dx * dx + dy * dy > pow(hx + r * 1.4, 2.0):
			continue
		var hmul: float = float(part.get_meta("hmul", 1.0))
		if hmul != 1.0:
			r *= hmul
		var h: Dictionary = base.duplicate(true)
		h["r"] = r
		h["c"] = Vector2(dx, dy)
		r /= hmul
		var holes: Array = part.get_meta("holes", [])
		holes.append(h)
		part.set_meta("holes", holes)
		rebuild(part)
		count += 1
	return count
