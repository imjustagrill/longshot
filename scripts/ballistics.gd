extends RefCounted

## Bullet physics shared by the live projectile, the scope zero solver and the
## self-test. Units are metres and seconds.

const GRAVITY := 9.81
# 7.62-class drag: at 800 m this gives ~1.56 s flight, ~340 m/s retained
# speed and ~2.3 m of drift in a 4 m/s crosswind. The earlier 0.00016 let the
# round keep 721 m/s and drift only 26 cm, so drop and wind did not matter.
const DRAG_K := 0.0011
const MUZZLE_SPEED := 820.0


static func accel(vel: Vector3, wind: Vector3) -> Vector3:
	var rel := vel - wind
	return -DRAG_K * rel.length() * rel + Vector3(0.0, -GRAVITY, 0.0)


## Integrate a shot from the origin along -Z and return the state when the
## bullet reaches range_m of horizontal travel. Used to solve scope zero and to
## measure drop/drift without needing the physics server.
static func simulate(speed: float, pitch: float, wind: Vector3, range_m: float, dt: float = 0.0005) -> Dictionary:
	var pos := Vector3.ZERO
	var vel := Vector3(0.0, sin(pitch), -cos(pitch)) * speed
	var t := 0.0
	while -pos.z < range_m and t < 6.0:
		var prev := pos
		var prev_z := -pos.z
		vel += accel(vel, wind) * dt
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
static func zero_angle(speed: float, range_m: float, wind: Vector3 = Vector3.ZERO) -> float:
	var lo := -0.02
	var hi := 0.08
	for i in 40:
		var mid := (lo + hi) * 0.5
		var r := simulate(speed, mid, wind, range_m, 0.001)
		if r["y"] > 0.0:
			hi = mid
		else:
			lo = mid
	return (lo + hi) * 0.5
