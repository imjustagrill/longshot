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
static func advance(pos: Vector3, vel: Vector3, wind: Vector3, dt: float, drag_k: float = DRAG_K, sub_dt: float = INTEGRATION_DT) -> Array:
	var n: int = maxi(1, ceili(dt / sub_dt - 1e-6))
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
	# 45 s cap: a .308 needs 6.7 s to reach 2000 m and 11.8 s to reach 2200 m;
	# a subsonic 320 m/s round needs ~13 s to reach its 1.0 km limit. The old
	# 12 s cap truncated the flight (and the zero solver) before 2200 m.
	while -pos.z < range_m and t < 45.0:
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
	# 0.70 rad (40 deg) ceiling: a .308 needs 0.117 rad at 2000 m, a .30 0.24.
	# Anything past the round's maximum range (subsonic past ~1.0 km, the .30
	# past ~2.07 km) has no solution: the ceiling is returned and the round
	# lands short, which adjust_zero() reports as OUT OF REACH.
	var hi := 0.70
	var f_lo: float = float(simulate(speed, lo, wind, range_m, INTEGRATION_DT, drag_k)["y"])
	var f_hi: float = float(simulate(speed, hi, wind, range_m, INTEGRATION_DT, drag_k)["y"])
	if f_hi <= 0.0:
		# Near maximum range y(target) is no longer monotonic in pitch: with
		# drag the farthest launch is ~30 deg, so a 40 deg shot lands SHORT
		# while a 30 deg one clears. Scan UP in 3.4 deg notches for the first
		# angle that clears the target so the solver lands on the flat
		# trajectory (a downward bracket would pick the steep 38 deg lob).
		var found := false
		var a := 0.06
		while a <= 0.70:
			var fa: float = float(simulate(speed, a, wind, range_m, INTEGRATION_DT, drag_k)["y"])
			if fa > 0.0:
				hi = a
				f_hi = fa
				found = true
				break
			lo = a
			f_lo = fa
			a += 0.06
		if not found:
			return 0.70
	# Illinois regula falsi: bracket-safe secant. ~6 simulations instead of the
	# old 40 bisection steps, which at 2200 m (22k micro-steps per pass) froze
	# the wheel for a quarter second on every zero notch.
	for i in 24:
		if hi - lo < 1e-7:
			break
		var c := lo + (hi - lo) * f_lo / (f_lo - f_hi)
		if c <= lo or c >= hi:
			c = (lo + hi) * 0.5
		var fc: float = float(simulate(speed, c, wind, range_m, INTEGRATION_DT, drag_k)["y"])
		if absf(fc) < 1e-4:
			return c
		if fc > 0.0:
			hi = c
			f_hi = fc
			f_lo *= 0.5
		else:
			lo = c
			f_lo = fc
			f_hi *= 0.5
	return (lo + hi) * 0.5
