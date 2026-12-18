extends RefCounted
## Bullet-vs-material response for every surface in the game (ground, rock,
## trees, walls, containers, targets, props). Pure functions so the self-test
## can check them without a scene; bullet.gd calls them at each strike.
##
## Numbers are tuned for a ~10 g jacketed rifle round at 700-850 m/s:
##  - crit_deg: grazing angle (between flight path and surface) below which
##    the round skips instead of digging in. Soft soil and water ~6-8 deg,
##    hard rock ~15, hard steel ~22 (published ricochet tables for jacketed
##    rifle bullets sit in these ranges). Wood and flesh grab the round.
##  - keep: fraction of speed kept along a ricochet at a near-zero graze.
##  - rest: how much of the into-surface speed bounces back out (restitution).
##  - scatter_deg: random spread of the exit direction (rough surfaces scatter).
##  - pen_m: how far an 800 m/s round can travel through the material before
##    it drops below PEN_MIN (≈ 45 cm pine, 8 mm mild steel, 8 cm rock,
##    70 cm flesh, ~1 m water). k = ln(800 / PEN_MIN) / pen_m.

const PEN_MIN := 110.0
const MAX_RICOCHETS := 2
# After a ricochet the round is deformed and tumbling: drag rises several-fold.
const TUMBLE_DRAG := 4.0

const MATS := {
	# Soil (fix 2026-12-18, "bounces like a ball"): long shots land at 1-4
	# deg, so 7 deg skipped almost every miss. Soft ground swallows most of
	# them: 3 deg, one skip only, no rebound, heavy speed loss.
	"dirt":  {"crit_deg": 3.0,  "keep": 0.35, "rest": 0.0,  "scatter_deg": 5.0,  "pen_m": 0.35, "max_skips": 1},
	"rock":  {"crit_deg": 15.0, "keep": 0.62, "rest": 0.22, "scatter_deg": 11.0, "pen_m": 0.08},
	"steel": {"crit_deg": 22.0, "keep": 0.78, "rest": 0.30, "scatter_deg": 4.0,  "pen_m": 0.008},
	"wood":  {"crit_deg": 4.0,  "keep": 0.45, "rest": 0.08, "scatter_deg": 9.0,  "pen_m": 0.45},
	"body":  {"crit_deg": 0.0,  "keep": 0.0,  "rest": 0.0,  "scatter_deg": 0.0,  "pen_m": 0.70},
	"water": {"crit_deg": 6.0,  "keep": 0.50, "rest": 0.0, "scatter_deg": 3.0,  "pen_m": 1.00},
	"glass": {"crit_deg": 0.0,  "keep": 0.0,  "rest": 0.0,  "scatter_deg": 0.0,  "pen_m": 0.60},
}


static func mat(surface: String) -> Dictionary:
	return MATS.get(surface, MATS["dirt"])


## Grazing angle in degrees between the flight path and the surface plane.
static func graze_deg(vel: Vector3, normal: Vector3) -> float:
	var v := vel.normalized()
	return rad_to_deg(asin(clampf(absf(v.dot(normal.normalized())), 0.0, 1.0)))


## Speed decay constant (1/m) for a material.
static func pen_k(surface: String) -> float:
	return log(800.0 / PEN_MIN) / maxf(float(mat(surface)["pen_m"]), 0.001)


## Exit speed after `path_m` of material, or 0 if the round stops inside.
static func exit_speed(speed: float, surface: String, path_m: float) -> float:
	var out := speed * exp(-path_m * pen_k(surface))
	return out if out > PEN_MIN else 0.0


## Ricochet test. `roll` is a 0-1 random number: the critical angle is not a
## hard line (bullet yaw, surface bumps), so it wobbles between 75 % and 115 %.
## Slow rounds skip more easily (less energy to dig in): +25 % at 300 m/s.
static func ricochets(vel: Vector3, normal: Vector3, surface: String, roll: float) -> bool:
	var crit: float = float(mat(surface)["crit_deg"])
	if crit <= 0.0:
		return false
	var slow: float = clampf((800.0 - vel.length()) / 500.0, 0.0, 1.0) * 0.25
	return graze_deg(vel, normal) < crit * (0.75 + 0.40 * roll) * (1.0 + slow)


## Outgoing velocity of a ricochet. The along-surface part keeps `keep`
## (less the steeper it came in); the into-surface part comes back at `rest`.
## r1/r2 are 0-1 randoms for the scatter cone. Always leaves above the surface.
static func ricochet_velocity(vel: Vector3, normal: Vector3, surface: String, r1: float, r2: float) -> Vector3:
	var m: Dictionary = mat(surface)
	var n := normal.normalized()
	var vn := n * vel.dot(n)
	var vt := vel - vn
	var crit: float = maxf(float(m["crit_deg"]), 1.0)
	var keep: float = float(m["keep"]) * (1.0 - 0.5 * clampf(graze_deg(vel, n) / crit, 0.0, 1.0))
	var out := vt * keep - vn * float(m["rest"])
	var sc: float = deg_to_rad(float(m["scatter_deg"]))
	var side := out.normalized().cross(n)
	if side.length_squared() < 1e-6:
		side = n.cross(Vector3.RIGHT)
	side = side.normalized()
	out = out.rotated(n, (r1 - 0.5) * 2.0 * sc)
	out = out.rotated(side, -absf(r2 - 0.5) * sc)
	# Never back into the surface: clamp to at least a 0.5 deg climb.
	var sp := out.length()
	var d := out.normalized()
	if d.dot(n) < 0.009:
		d = (d - n * d.dot(n)).normalized() * 0.99996 + n * 0.009
	return d.normalized() * sp
