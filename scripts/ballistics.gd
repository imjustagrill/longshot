extends RefCounted

## Bullet physics shared by the live projectile, the scope zero solver and the
## self-test. Units are metres and seconds.

const GRAVITY := 9.81
# 7.62-class drag: at 800 m this gives ~1.56 s flight, ~340 m/s retained
# speed and ~2.3 m of drift in a 4 m/s crosswind. The earlier 0.00016 let the
# round keep 721 m/s and drift only 26 cm, so drop and wind did not matter.
const DRAG_K := 0.0011
const MUZZLE_SPEED := 820.0
# Integration step shared by simulate(), zero_angle(), the live round and the
# look-ahead. The live round used to take one Euler step per 1/240 s ray-cast
# segment, which drifted from the solver: rounds landed 2-7 cm low at the zero
# range and ~9 cm low on an 800 m hold. This is not a tuning constant. It only
# sets how closely the integration follows the continuous model.
const INTEGRATION_DT := 0.0005


## drag_k defaults to the frozen 7.62 value; other guns/ammo pass their own.
static func accel(vel: Vector3, wind: Vector3, drag_k: float = DRAG_K) -> Vector3:
	var rel := vel - wind
	return -drag_k * rel.length() * rel + Vector3(0.0, -GRAVITY, 0.0)


## Advance one ray-cast segment of length dt using fixed ~INTEGRATION_DT
## micro-steps (same semi-implicit Euler as simulate()). wind is held for the
## segment. Returns [new_pos, new_vel].
static func advance(pos: Vector3, vel: Vector3, wind: Vector3, dt: float, drag_k: float = DRAG_K) -> Array:
	var n: int = maxi(1, ceili(dt / INTEGRATION_DT - 1e-6))
	var h: float = dt / float(n)
	for i in n:
		vel += accel(vel, wind, drag_k) * h
		pos += vel * h
	return [pos, vel]


## Integrate a shot from the origin along -Z and return the state when the
## bullet reaches range_m of horizontal travel. Used to solve scope zero and to
## measure drop/drift without needing the physics server.
static func simulate(speed: float, pitch: float, wind: Vector3, range_m: float, dt: float = INTEGRATION_DT, drag_k: float = DRAG_K) -> Dictionary:
	var pos := Vector3.ZERO
	var vel := Vector3(0.0, sin(pitch), -cos(pitch)) * speed
	var t := 0.0
	# 12 s cap: a subsonic 320 m/s round needs 6.2-7.7 s to reach 800 m, so
	# the old 6.0 s cap truncated the flight (and the zero solver with it).
	while -pos.z < range_m and t < 12.0:
		var prev := pos
		var prev_z := -pos.z
		vel += accel(vel, wind, drag_k) * dt
		pos += vel * dt
		t += dt
		if -pos.z >= range_m:
			var z_new := -pos.z
			var f: float = (range_m - prev_z) / max(z_new - prev_z, 1e-9)
			var cross := prev.lerp(pos, f)
			return {
				"y": cross.y, "x": cross.x, "t": t,
				"vel": vel.length(), "pos": cross,
			}
	return {"y": pos.y, "x": pos.x, "t": t, "vel": vel.length(), "pos": pos}


## Launch elevation (radians above the line of sight) that puts the bullet on
## the line of sight at range_m with no wind.
static func zero_angle(speed: float, range_m: float, wind: Vector3 = Vector3.ZERO, drag_k: float = DRAG_K) -> float:
	var lo := -0.02
	# 0.30 rad ceiling: subsonic needs ~0.108 rad at 700 m and ~0.154 at 800 m;
	# the old 0.08 cap left Kestrel/Jackal/Badger/Bruin ~52 m low at 800 m.
	var hi := 0.30
	for i in 40:
		var mid := (lo + hi) * 0.5
		var r := simulate(speed, mid, wind, range_m, INTEGRATION_DT, drag_k)
		if r["y"] > 0.0:
			hi = mid
		else:
			lo = mid
	return (lo + hi) * 0.5
