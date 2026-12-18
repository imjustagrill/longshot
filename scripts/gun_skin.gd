extends Node3D

## Fits an imported rifle GLB into the procedural viewmodel frame. The
## models carry their own scale/origin, so the fit is measured from the real
## mesh AABBs: turn the long axis forward (-Z), scale to the requested length
## and centre the receiver where the procedural rifle sits.

var _inst: Node3D
var _path := ""
var _len := 0.0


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
		var rel: Transform3D = inst.global_transform.affine_inverse() * mi.global_transform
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
