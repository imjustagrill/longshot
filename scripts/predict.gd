extends RefCounted

## Fast forward look-ahead for the round about to be fired: march the same
## gravity + quadratic drag model bullet.gd integrates, ray-casting every
## 1/60 s step (targets are thin plates, so each step is a segment ray, not a
## point test). Used in two places:
##   * the scoped / hip-fire impact marker (where the shot will land), and
##   * the hit-only slow-motion setting (does this shot strike a target?).
## The bullet itself is the authority on the real hit; this only has to agree
## closely enough to place the icon and to decide whether to cut the camera.

const Ballistics := preload("res://scripts/ballistics.gd")
const DT := 1.0 / 60.0


## Returns {hit, pos, collider, target, t}. `target` is true only when the
## first thing struck is a range plate or a soldier.
static func impact(space: PhysicsDirectSpaceState3D, origin: Vector3, dir: Vector3, speed: float, wind: Vector3, drag_k: float, max_t: float) -> Dictionary:
	var p: Vector3 = origin
	var v: Vector3 = dir * speed
	var t := 0.0
	while t < max_t:
		# Same integrator as bullet.gd. This used to move with the old velocity
		# and then update it (explicit Euler at 1/60 s), so the marker sat
		# 2-9 cm off the real impact point.
		var stepped: Array = Ballistics.advance(p, v, wind, DT, drag_k)
		var nxt: Vector3 = stepped[0]
		var q := PhysicsRayQueryParameters3D.create(p, nxt)
		q.collision_mask = 1
		var hit: Dictionary = space.intersect_ray(q)
		if not hit.is_empty():
			var col = hit["collider"]
			var is_target: bool = col != null and (col.has_meta("enemy") or col.has_meta("distance"))
			return {"hit": true, "pos": hit["position"], "collider": col, "target": is_target, "t": t}
		p = stepped[0]
		v = stepped[1]
		t += DT
		if p.y < -20.0:
			break
	return {"hit": false, "pos": p, "collider": null, "target": false, "t": t}
