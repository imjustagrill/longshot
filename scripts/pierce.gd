extends RefCounted
# Real impact geometry: plates, backing plates and scored rings are built as
# subdivided meshes, and a hit removes the cells inside an irregular hole
# (through-hole for penetrable plates, recessed crater for armour/concrete)
# and builds the torn wall of the plate thickness inside the opening. The hole
# is actual missing geometry, so the range backdrop and sky show through it.

const CELL := 0.022
const DISC_SEGS := 44


static func make_hole(c: Vector2, r: float, blind: bool, depth: float) -> Dictionary:
	return {
		"c": c,
		"r": r,
		"a": [randf_range(0.10, 0.20), randf_range(0.07, 0.14), randf_range(0.04, 0.09)],
		"f": [float(rndi(2, 3)), float(rndi(4, 6)), float(rndi(7, 10))],
		"p": [randf_range(0.0, TAU), randf_range(0.0, TAU), randf_range(0.0, TAU)],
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
		+ float(amp[2]) * sin(ang * float(frq[2]) + float(ph[2]))
	return float(h["r"]) * maxf(0.45, k)


static func inside(holes: Array, x: float, y: float, back: bool, spall: float) -> bool:
	for h in holes:
		if back and bool(h["blind"]):
			continue
		var dx: float = x - float(h["c"].x)
		var dy: float = y - float(h["c"].y)
		var rr: float = hole_r(h, atan2(dy, dx))
		if back:
			rr *= spall
		if dx * dx + dy * dy < rr * rr:
			return true
	return false


static func _v(st: SurfaceTool, p: Vector3, n: Vector3) -> void:
	st.set_normal(n)
	st.add_vertex(p)


static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	var n: Vector3 = (b - a).cross(c - a).normalized()
	# Godot front faces are clockwise from the viewer: our quads arrive
	# counter-clockwise about the +Z normal, so emit them reversed or every
	# plate face is back-face culled and the target turns invisible.
	_v(st, a, n)
	_v(st, c, n)
	_v(st, b, n)
	_v(st, a, n)
	_v(st, d, n)
	_v(st, c, n)


static func _build_plate(size: Vector3, holes: Array, spall: float) -> Array:
	# Returns [skin_mesh, core_mesh]; either may be null.
	var hx: float = size.x * 0.5
	var hy: float = size.y * 0.5
	var hz: float = size.z * 0.5
	var nx: int = maxi(1, int(ceil(size.x / CELL)))
	var ny: int = maxi(1, int(ceil(size.y / CELL)))
	var cw: float = size.x / float(nx)
	var ch: float = size.y / float(ny)
	var fx := func(i: int) -> float: return -hx + float(i) * cw
	var fy := func(j: int) -> float: return -hy + float(j) * ch
	var front_rm := []
	var back_rm := []
	var blind_holes: Array = []
	for h in holes:
		if bool(h["blind"]):
			blind_holes.append(h)
	# Front cells removed by any hole; back cells by through holes only.
	for j in ny:
		var row_f: Array = []
		var row_b: Array = []
		for i in nx:
			var cx: float = -hx + (float(i) + 0.5) * cw
			var cy: float = -hy + (float(j) + 0.5) * ch
			row_f.append(inside(holes, cx, cy, false, 1.0))
			row_b.append(inside(holes, cx, cy, true, spall))
		front_rm.append(row_f)
		back_rm.append(row_b)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Front (+Z) and back (-Z) faces.
	for j in ny:
		for i in nx:
			var x0: float = fx.call(i)
			var x1: float = fx.call(i + 1)
			var y0: float = fy.call(j)
			var y1: float = fy.call(j + 1)
			if not bool(front_rm[j][i]):
				_quad(st, Vector3(x0, y0, hz), Vector3(x1, y0, hz), Vector3(x1, y1, hz), Vector3(x0, y1, hz))
			if not bool(back_rm[j][i]):
				_quad(st, Vector3(x1, y0, -hz), Vector3(x0, y0, -hz), Vector3(x0, y1, -hz), Vector3(x1, y1, -hz))
	# Outer sides.
	_quad(st, Vector3(-hx, -hy, -hz), Vector3(-hx, hy, -hz), Vector3(-hx, hy, hz), Vector3(-hx, -hy, hz))
	_quad(st, Vector3(hx, -hy, hz), Vector3(hx, hy, hz), Vector3(hx, hy, -hz), Vector3(hx, -hy, -hz))
	_quad(st, Vector3(-hx, -hy, hz), Vector3(hx, -hy, hz), Vector3(hx, -hy, -hz), Vector3(-hx, -hy, -hz))
	_quad(st, Vector3(-hx, hy, -hz), Vector3(hx, hy, -hz), Vector3(hx, hy, hz), Vector3(-hx, hy, hz))
	var skin: ArrayMesh = st.commit()
	# Core: torn thickness walls around every removed cell edge, plus the
	# recessed floor of blind craters.
	var ct := SurfaceTool.new()
	ct.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in ny:
		for i in nx:
			var x0: float = fx.call(i)
			var x1: float = fx.call(i + 1)
			var y0: float = fy.call(j)
			var y1: float = fy.call(j + 1)
			# Front boundary walls: kept cell whose neighbour is removed.
			if not bool(front_rm[j][i]):
				var bottom: float = -hz
				for h in blind_holes:
					var dx: float = (x0 + x1) * 0.5 - float(h["c"].x)
					var dy: float = (y0 + y1) * 0.5 - float(h["c"].y)
					if dx * dx + dy * dy < pow(float(h["r"]) * 2.0, 2.0):
						bottom = maxf(bottom, hz - float(h["depth"]))
				if j > 0 and bool(front_rm[j - 1][i]):
					_quad(ct, Vector3(x0, y1, hz), Vector3(x1, y1, hz), Vector3(x1, y1, bottom), Vector3(x0, y1, bottom))
				if j < ny - 1 and bool(front_rm[j + 1][i]):
					_quad(ct, Vector3(x1, y0, hz), Vector3(x0, y0, hz), Vector3(x0, y0, bottom), Vector3(x1, y0, bottom))
				if i > 0 and bool(front_rm[j][i - 1]):
					_quad(ct, Vector3(x0, y0, hz), Vector3(x0, y1, hz), Vector3(x0, y1, bottom), Vector3(x0, y0, bottom))
				if i < nx - 1 and bool(front_rm[j][i + 1]):
					_quad(ct, Vector3(x1, y1, hz), Vector3(x1, y0, hz), Vector3(x1, y0, bottom), Vector3(x1, y1, bottom))
			# Back boundary walls for through-holes (spalled exit side).
			if not bool(back_rm[j][i]):
				if j > 0 and bool(back_rm[j - 1][i]):
					_quad(ct, Vector3(x1, y1, -hz), Vector3(x0, y1, -hz), Vector3(x0, y1, hz), Vector3(x1, y1, hz))
				if j < ny - 1 and bool(back_rm[j + 1][i]):
					_quad(ct, Vector3(x0, y0, -hz), Vector3(x1, y0, -hz), Vector3(x1, y0, hz), Vector3(x0, y0, hz))
				if i > 0 and bool(back_rm[j][i - 1]):
					_quad(ct, Vector3(x0, y1, -hz), Vector3(x0, y0, -hz), Vector3(x0, y0, hz), Vector3(x0, y1, hz))
				if i < nx - 1 and bool(back_rm[j][i + 1]):
					_quad(ct, Vector3(x1, y0, -hz), Vector3(x1, y1, -hz), Vector3(x1, y1, hz), Vector3(x1, y0, hz))
	# Crater floors: jagged fans at the blind depth, facing +Z.
	for h in blind_holes:
		var zf: float = hz - float(h["depth"])
		var c: Vector2 = h["c"]
		var segs: int = 24
		for s in segs:
			var a0: float = TAU * float(s) / float(segs)
			var a1: float = TAU * float(s + 1) / float(segs)
			var r0: float = hole_r(h, a0) * 1.06 + CELL * 0.5
			var r1: float = hole_r(h, a1) * 1.06 + CELL * 0.5
			var p0 := Vector3(c.x + cos(a0) * r0, c.y + sin(a0) * r0, zf)
			var p1 := Vector3(c.x + cos(a1) * r1, c.y + sin(a1) * r1, zf)
			_quad(ct, Vector3(c.x, c.y, zf), p0, p1, p1)
	var core: ArrayMesh = ct.commit()
	if core.get_surface_count() == 0:
		core = null
	return [skin, core]


static func _build_disc(radius: float, thick: float, holes: Array) -> ArrayMesh:
	# Flat ring layer disc facing +Z with the hole mask removed.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings: int = maxi(1, int(ceil(radius / 0.026)))
	for k in rings:
		var r0: float = radius * float(k) / float(rings)
		var r1: float = radius * float(k + 1) / float(rings)
		for s in DISC_SEGS:
			var a0: float = TAU * float(s) / float(DISC_SEGS)
			var a1: float = TAU * float(s + 1) / float(DISC_SEGS)
			var rc: float = (r0 + r1) * 0.5
			var ac: float = (a0 + a1) * 0.5
			if inside(holes, cos(ac) * rc, sin(ac) * rc, false, 1.0):
				continue
			_quad(st,
				Vector3(cos(a0) * r0, sin(a0) * r0, thick * 0.5),
				Vector3(cos(a0) * r1, sin(a0) * r1, thick * 0.5),
				Vector3(cos(a1) * r1, sin(a1) * r1, thick * 0.5),
				Vector3(cos(a1) * r0, sin(a1) * r0, thick * 0.5))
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


static func add_hit(pivot: Node3D, hit: Vector3, r: float, blind: bool, depth: float, spall: float) -> int:
	# Cuts one hole (shared jagged outline) through every pierceable part that
	# overlaps it. Returns the number of parts cut.
	var base: Dictionary = make_hole(Vector2(hit.x, hit.y), r, blind, depth)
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
