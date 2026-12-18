extends Node3D

## Fits an imported rifle GLB into the procedural viewmodel frame. The
## models carry their own scale/origin, so the fit is measured from the real
## mesh AABBs: turn the long axis forward (-Z), scale to the requested length
## and centre the receiver where the procedural rifle sits.

var _inst: Node3D
var _path := ""
var _len := 0.0
# The rifle GLBs ship a separate "magazine" node and a "bolt" (bolt guns) or
# "charge" (semi-auto charging handle) node. Reloads used to animate only the
# hidden procedural Kestrel magazine, so on every GLB rifle the real magazine
# never moved and the glove pawed at empty air (user report 2026-12-18).
var mag_node: Node3D
var act_node: Node3D
var mag_center := Vector3.ZERO  # viewmodel-space centre of the magazine at rest
var act_center := Vector3.ZERO  # viewmodel-space centre of the bolt/handle at rest
var _mag_rest := Transform3D.IDENTITY
var _act_rest := Transform3D.IDENTITY


func build(path: String, target_len: float, center: Vector3) -> void:
	if _inst != null and _path == path and is_equal_approx(_len, target_len):
		return
	if _inst != null:
		_inst.queue_free()
		_inst = null
	var ps := load(path) as PackedScene
	if ps == null:
		return
	var inst := ps.instantiate() as Node3D
	if inst == null:
		return
	_inst = inst
	_path = path
	_len = target_len
	# The rifle GLBs point +Z (muzzle) and are measured on that axis; yaw 180
	# puts the muzzle down -Z, matching the procedural rifle. A quarter turn
	# (tried 01:07) laid the gun broadside across the view — do not use it.
	inst.rotation.y = PI
	add_child(inst)
	var box := AABB()
	var first := true
	for n in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		# Local-transform chain, not global_transform: also valid before the
		# skin is in the tree (selftest builds it detached).
		var rel: Transform3D = Transform3D.IDENTITY
		var nn: Node = mi
		while nn != null and nn != inst:
			if nn is Node3D:
				rel = (nn as Node3D).transform * rel
			nn = nn.get_parent()
		var b: AABB = rel * mi.mesh.get_aabb()
		box = b if first else box.merge(b)
		first = false
	if first:
		return
	var s: float = target_len / maxf(box.size.z, 0.01)
	inst.scale = Vector3.ONE * s
	inst.position = center - box.get_center() * s
	for n in inst.find_children("*", "MeshInstance3D", true, false):
		var m := n as MeshInstance3D
		if m != null:
			m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_texture_parts(m, box.size.z)
	mag_node = inst.find_child("magazine", true, false) as Node3D
	act_node = inst.find_child("bolt", true, false) as Node3D
	if act_node == null:
		act_node = inst.find_child("charge", true, false) as Node3D
	if mag_node != null:
		_mag_rest = mag_node.transform
		mag_center = _center(mag_node)
	if act_node != null:
		_act_rest = act_node.transform
		act_center = _center(act_node)


# Transform of n relative to this skin, built from local transforms so it also
# works before the node is in the tree (selftest).
func _rel(n: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	while n != null and n != self:
		if n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t


func _center(n: Node3D) -> Vector3:
	var box := AABB()
	var first := true
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var b: AABB = _rel(mi) * mi.mesh.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return _rel(n).origin if first else box.get_center()


## Pose the real parts. mag_off/mag_rot are in viewmodel space (metres /
## radians); act_back slides the bolt or charging handle toward the camera.
func pose(mag_off: Vector3, mag_rot: Vector3, act_back: float) -> void:
	if mag_node != null:
		var pb: Basis = _rel(mag_node.get_parent()).basis
		var r := Basis.from_euler(mag_rot)
		mag_node.transform = Transform3D(pb.inverse() * r * pb * _mag_rest.basis, _mag_rest.origin + pb.inverse() * mag_off)
	if act_node != null:
		var ab: Basis = _rel(act_node.get_parent()).basis
		act_node.transform = Transform3D(_act_rest.basis, _act_rest.origin + ab.inverse() * Vector3(0.0, 0.0, act_back))


# The GLBs ship flat-colour materials only (no images), which read as plastic
# at viewmodel distance. Walnut stocks get the Poly Haven fine_grained_wood
# set and polymer/paint a light stipple normal, both object-space triplanar
# at ~0.4 m per tile. The model's walnut (0.59/0.46/0.33) is brighter than
# the photo's mean (0.26/0.19/0.13): dividing pushed albedo past 2.0 and the
# v116 capture showed a washed-out blond stock, so the photo's own oiled-walnut
# colour is used with a slight lift instead.
const WALNUT_TINT := Color(1.25, 1.18, 1.1)
static var _tex_cache := {}
static func _tx(n: String) -> Texture2D:
	if not _tex_cache.has(n):
		_tex_cache[n] = load("res://assets/textures/%s.jpg" % n)
	return _tex_cache[n]

func _texture_parts(m: MeshInstance3D, native_len: float) -> void:
	var tile: float = native_len / 1.2 / 0.4
	for i in m.mesh.get_surface_count():
		var src := m.mesh.surface_get_material(i) as StandardMaterial3D
		if src == null:
			continue
		var nm := src.resource_name.to_lower()
		var wood := nm.contains("walnut")
		if not (wood or nm.contains("polymer") or nm.contains("paint") or nm == "gunmetal" or nm == "alloydark"):
			continue
		var d := src.duplicate() as StandardMaterial3D
		d.uv1_triplanar = true
		d.uv1_scale = Vector3.ONE * tile
		d.normal_enabled = true
		if wood:
			d.albedo_color = WALNUT_TINT
			d.albedo_texture = _tx("walnut_albedo")
			d.normal_texture = _tx("walnut_normal")
			d.roughness_texture = _tx("walnut_rough")
			d.normal_scale = 0.6
		else:
			d.normal_texture = _tx("concrete_normal")
			d.uv1_scale = Vector3.ONE * tile * 3.0
			# Metal gets half the stipple of polymer: a faint machined/parkerized tooth.
			d.normal_scale = 0.25 if not nm.begins_with("gun") and not nm.begins_with("alloy") else 0.12
		d.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		m.set_surface_override_material(i, d)
