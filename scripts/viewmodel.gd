extends RefCounted
# Longshot Range viewmodel helper (issue #13 split from main.gd).
# Rifle viewmodel animation, recoil impulses, bolt/scope motion and casings.
# Same host pattern as scripts/fx.gd / scripts/props.gd: this module
# borrows main.gd's state via `host` and never changes behavior.

var host

const Fx := preload("res://scripts/fx.gd")

func _init(main_ref) -> void:
	host = main_ref

func _sstep(t: float) -> float:
	t = clampf(t, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


func _recoil_kick() -> float:
	if host._recoil_age < 0.0:
		return 0.0
	# 22 ms attack / 75 ms decay: a sharp shove that has settled by the time
	# the bolt starts so it never disturbs the next shot.
	return 2.05 * (1.0 - exp(-host._recoil_age / 0.022)) * exp(-host._recoil_age / 0.075)


func _camera_recoil_pitch() -> float:
	return 0.011 * _recoil_kick()


func _camera_recoil_yaw() -> float:
	return -0.0035 * _recoil_kick()


func _camera_recoil_roll() -> float:
	return -0.010 * _recoil_kick()


func _vm_update(delta: float) -> void:
	if host.viewmodel == null:
		return
	if host._recoil_age >= 0.0:
		host._recoil_age += delta
		if host._recoil_age > 0.7:
			host._recoil_age = -1.0
	Fx.update_muzzle_flash(host, delta)
	var kick := _recoil_kick()
	# Rifle kick: back, up and muzzle rise, applied on top of the base pose.
	var vm_pos = host.VM_BASE + Vector3(0.0, 0.011 * kick, 0.058 * kick)
	var vm_rot := Vector3(deg_to_rad(2.4) * kick, 0.0, deg_to_rad(-1.25) * kick)
	var hand_pos := Vector3(-0.004, -0.214, 0.250)
	var hand_rot := Vector3.ZERO
	var bolt_lift := 0.0
	var bolt_pull := 0.0
	if host.reload_timer > 0.0:
		var ru: float = clampf(1.0 - host.reload_timer / host.gun_reload_time, 0.0, 1.0)
		var work: float = _sstep((ru - 0.05) / 0.12) * (1.0 - _sstep((ru - 0.84) / 0.12))
		# GLB rifles: animate the model's own magazine node (the procedural
		# Kestrel magazine is hidden on them) and aim the glove at it.
		var skin_on: bool = host.gun_skin != null and host.gun_skin.visible
		var mb: Vector3 = host.MAG_BASE
		if skin_on and host.gun_skin.mag_node != null:
			mb = host.gun_skin.mag_center
		var mag_off := Vector3.ZERO
		var mag_rot := Vector3.ZERO
		match host.gun_anim:
			"quick":
				# JACKAL: tight fast swap, rifle barely dips and stays on target.
				var qwork: float = _sstep((ru - 0.06) / 0.10) * (1.0 - _sstep((ru - 0.80) / 0.12))
				vm_pos += Vector3(0.035 * qwork, 0.030 * qwork, 0.020 * qwork)
				vm_rot += Vector3(deg_to_rad(-2.0) * qwork, 0.0, deg_to_rad(6.0) * qwork)
				var drop := _sstep((ru - 0.12) / 0.16)
				var rise := _sstep((ru - 0.46) / 0.18)
				var carried := drop * (1.0 - rise)
				var seat := _sstep((ru - 0.66) / 0.04) * (1.0 - _sstep((ru - 0.71) / 0.05))
				mag_off = Vector3(-0.030 * carried, -0.070 * carried + 0.008 * seat, 0.0)
				mag_rot = Vector3(deg_to_rad(10.0) * carried, 0.0, deg_to_rad(-4.0) * carried)
				var gw: float = _sstep((ru - 0.06) / 0.07) * (1.0 - _sstep((ru - 0.74) / 0.16))
				hand_pos = hand_pos.lerp(mb + mag_off + Vector3(0.055, 0.010, 0.055), gw)
				hand_rot = Vector3(deg_to_rad(-14.0), 0.0, deg_to_rad(10.0)) * gw
			_:
				# KESTREL / BADGER / TRAPPER ("mag") and BRUIN ("heavy"): box-magazine
				# drop / off-screen beat / fresh mag up / seat / hand back to grip.
				# All four models have a detachable box magazine; the old stripper
				# clip, side-load and lever-tube moves matched none of them.
				var heavy: bool = host.gun_anim == "heavy"
				var drop := _sstep((ru - 0.09) / 0.20)
				var rise := _sstep((ru - 0.48) / 0.20)
				var carried := drop * (1.0 - rise)
				var seat := _sstep((ru - 0.70) / 0.045) * (1.0 - _sstep((ru - 0.745) / 0.055))
				# 0.48 local dropped the magazine 24 cm below the well, clear off the
				# bottom edge where the whole swap happened unseen; 0.16 keeps the drop
				# and the fresh magazine rise in frame. The .50 mag is heavier: it
				# falls further, tips less and needs a harder seat.
				var depth: float = 0.15 if heavy else 0.12
				mag_off = Vector3(-0.045 * carried, -depth * carried + (0.018 if heavy else 0.012) * seat, 0.0)
				mag_rot = Vector3(deg_to_rad(10.0 if heavy else 16.0) * carried, 0.0, deg_to_rad(-4.0 if heavy else -7.0) * carried)
				var grip_w: float = _sstep((ru - 0.015) / 0.075) * (1.0 - _sstep((ru - 0.75) / 0.20))
				# Palm sits on the right face of the magazine with the fingers wrapping
				# around its camera side; a left offset hid it behind the left sleeve.
				# Well right of the magazine and nearer the camera than the stock, or the
				# swapping glove disappeared into the dark receiver behind the magazine.
				var hand_target := mb + mag_off + Vector3(0.070, 0.010, 0.070)
				hand_pos = hand_pos.lerp(hand_target, grip_w)
				hand_rot = Vector3(deg_to_rad(-18.0), 0.0, deg_to_rad(14.0)) * grip_w
				var kwork: float = _sstep((ru - 0.05) / 0.12) * (1.0 - _sstep((ru - 0.84) / 0.12))
				# Shifted right, lifted and canted: at rest the well sits behind the left
				# sleeve and low in frame, and dropping it hid the magazine behind the HUD.
				# The 21 kg .50 stays lower and cants less (it rides its bipod).
				if heavy:
					vm_pos += Vector3(0.060 * kwork, 0.050 * kwork, 0.040 * kwork)
					vm_rot += Vector3(deg_to_rad(-3.0) * kwork, 0.0, deg_to_rad(9.0) * kwork)
				else:
					vm_pos += Vector3(0.085 * kwork, 0.085 * kwork, 0.050 * kwork)
					vm_rot += Vector3(deg_to_rad(-5.0) * kwork, 0.0, deg_to_rad(14.0) * kwork)
		if host.mag_root != null:
			host.mag_root.position = host.MAG_BASE + mag_off
			host.mag_root.rotation = mag_rot
		if skin_on:
			# Chamber a round once the fresh magazine seats: glove to the model's
			# bolt / charging handle, rack it back and forward, then back to grip.
			var cham: float = _sstep((ru - 0.78) / 0.06) * (1.0 - _sstep((ru - 0.86) / 0.07))
			var cw: float = _sstep((ru - 0.74) / 0.05) * (1.0 - _sstep((ru - 0.90) / 0.07))
			hand_pos = hand_pos.lerp(host.gun_skin.act_center + Vector3(0.090, -0.035, 0.045 + host.BOLT_TRAVEL * cham), cw)
			hand_rot = hand_rot.lerp(Vector3(deg_to_rad(-26.0), deg_to_rad(-18.0), deg_to_rad(-32.0)), cw)
			host.gun_skin.pose(mag_off, mag_rot, host.BOLT_TRAVEL * cham)
	else:
		if host.bolt_timer > 0.0:
			var bu: float = clampf(1.0 - host.bolt_timer / host.gun_bolt_time, 0.0, 1.0)
			bolt_lift = _sstep((bu - 0.01) / 0.14) * (1.0 - _sstep((bu - 0.78) / 0.13))
			bolt_pull = _sstep((bu - 0.15) / 0.24) * (1.0 - _sstep((bu - 0.50) / 0.24))
			# Eject the spent case as the bolt reaches the back of its travel.
			if not host._eject_done and bu >= 0.34 and host.viewmodel.visible:
				host._eject_done = true
				_spawn_casing()
			var grab: float = _sstep((bu - 0.02) / 0.16) * (1.0 - _sstep((bu - 0.84) / 0.15))
			var lift_r: float = deg_to_rad(64.0) * bolt_lift
			var rot_basis := Basis(Vector3(0, 0, 1), lift_r)
			var knob_now: Vector3 = host.BOLT_BASE + rot_basis * Vector3(0.168, -0.015, 0.055) + Vector3(0, 0, host.BOLT_TRAVEL * bolt_pull)
			if host.gun_skin != null and host.gun_skin.visible and host.gun_skin.act_node != null:
				# GLB rifle: reach for the model's own bolt, not the hidden procedural knob.
				knob_now = host.gun_skin.act_center + Vector3(0, 0, host.BOLT_TRAVEL * bolt_pull)
			# Right of the knob and a touch below: offsets toward -X put the glove
			# inside the scope eyepiece and cheek piece where it never showed.
			var hand_target := knob_now + Vector3(0.090, -0.035, 0.045)
			hand_pos = hand_pos.lerp(hand_target, grab)
			hand_rot = Vector3(deg_to_rad(-26.0), deg_to_rad(-18.0), deg_to_rad(-32.0)) * grab
			# A slight cant helps the glove clear the eyepiece; 18 deg looked like
			# the rifle was falling over, so the handle length does most of the work.
			vm_pos += Vector3(0.012 * bolt_lift, 0.003 * bolt_lift, 0.0)
			vm_rot.z += deg_to_rad(10.0) * bolt_lift
	if host.bolt_root != null:
		host.bolt_root.position = host.BOLT_BASE + Vector3(0.0, 0.0, host.BOLT_TRAVEL * bolt_pull)
		host.bolt_root.rotation = Vector3(0.0, 0.0, deg_to_rad(64.0) * bolt_lift)
	if host.reload_timer <= 0.0:
		if host.mag_root != null:
			host.mag_root.position = host.MAG_BASE
			host.mag_root.rotation = Vector3.ZERO
		if host.gun_skin != null and host.gun_skin.visible:
			host.gun_skin.pose(Vector3.ZERO, Vector3.ZERO, host.BOLT_TRAVEL * bolt_pull)
	if host.hand_r_root != null:
		host.hand_r_root.position = hand_pos
		host.hand_r_root.rotation = hand_rot
	host.viewmodel.position = vm_pos
	# Sidearm pose: same kick curve scaled to a handgun; SIDE_AIM_BASE pulls
	# it to the centre when the iron sights are up, reload dips it out of view.
	if host.side_vm != null:
		var in_bullet: bool = host.bullet_cam_node != null and host.bullet_cam_node.current
		host.side_aim = move_toward(host.side_aim, 1.0 if (host.aiming and host.side_out and not in_bullet) else 0.0, delta * 9.0)
		var sm: float = _sstep(host.side_aim)
		var sp: Vector3 = host.SIDE_BASE.lerp(host.SIDE_AIM_BASE, sm) + Vector3(0.0, 0.008 * kick, 0.030 * kick)
		var sr: Vector3 = Vector3(deg_to_rad(6.5) * kick, 0.0, deg_to_rad(-1.5) * kick) * (1.0 - sm)
		if host.side_reloading:
			var stu: float = clampf(1.0 - host.side_timer / maxf(float(host.side_def["reload"]), 0.1), 0.0, 1.0)
			var dip: float = _sstep((stu - 0.04) / 0.14) * (1.0 - _sstep((stu - 0.80) / 0.16))
			sp += Vector3(0.018 * dip, -0.115 * dip, 0.030 * dip)
			sr += Vector3(deg_to_rad(-34.0) * dip, 0.0, deg_to_rad(9.0) * dip)
		host.side_vm.position = sp
		host.side_vm.rotation = sr
		var sback: float = 1.0 - clampf(host.side_anim_t / maxf(host.side_kick_time, 0.05), 0.0, 1.0)
		if host.side_slide != null:
			host.side_slide.position = host.side_slide_rest + host.side_slide_dir * sin(sback * PI)
		if host.side_cyl != null:
			host.side_cyl.rotation = Vector3(host.side_cyl_rest.x, host.side_cyl_rest.y, host.side_cyl_rest.z + sback * TAU / 6.0)
		if host.side_flash != null:
			var fk2: float = clampf(host._flash_t / 0.06, 0.0, 1.0)
			host.side_flash.visible = fk2 > 0.0 and host.side_out
			if host.side_flash_light != null:
				host.side_flash_light.light_energy = 2.6 * fk2 * fk2
	host.viewmodel.rotation = vm_rot


func _spawn_casing() -> void:
	if host.cam == null or host.viewmodel == null or host.test_mode:
		return
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.0065
	mesh.bottom_radius = 0.0065
	mesh.height = 0.052
	mesh.radial_segments = 10
	mesh.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = host._mat(Color(0.74, 0.57, 0.22), 0.30, 0.82)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	host.add_child(mi)
	mi.global_position = host.viewmodel.global_transform * Vector3(0.075, -0.062, 0.055)
	mi.rotation = Vector3(randf() * TAU, randf() * TAU, randf() * TAU)
	var b = host.cam.global_transform.basis
	var pv := Vector3.ZERO
	if host.player != null:
		pv = host.player.velocity
	var vel = b.x * randf_range(2.1, 2.7) + b.y * randf_range(1.3, 1.8) + b.z * randf_range(0.6, 1.1) + pv
	host.casings.append({
		"node": mi, "vel": vel,
		"spin": Vector3(randf_range(-18.0, 18.0), randf_range(-24.0, 24.0), randf_range(-10.0, 10.0)),
		"age": 0.0, "life": 1.6,
		"floor": (host.player.global_position.y + 0.02) if host.player != null else -100.0,
	})


func _update_casings(delta: float) -> void:
	if host.casings.is_empty():
		return
	var keep: Array = []
	for c in host.casings:
		var n: MeshInstance3D = c["node"]
		if not is_instance_valid(n):
			continue
		var age: float = float(c["age"]) + delta
		c["age"] = age
		if age >= float(c["life"]):
			n.queue_free()
			continue
		var vel: Vector3 = c["vel"]
		vel.y -= 9.8 * delta
		var np: Vector3 = n.global_position + vel * delta
		if np.y < float(c["floor"]) and vel.y < 0.0:
			np.y = float(c["floor"])
			vel.y = -vel.y * 0.34
			vel.x *= 0.55
			vel.z *= 0.55
			c["spin"] = Vector3(c["spin"]) * 0.45
		c["vel"] = vel
		n.global_position = np
		var spin: Vector3 = c["spin"]
		n.rotate_x(spin.x * delta)
		n.rotate_y(spin.y * delta)
		n.rotate_z(spin.z * delta)
		keep.append(c)
	host.casings = keep
