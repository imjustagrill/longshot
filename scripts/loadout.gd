extends RefCounted

## Gun and ammunition tables shared by the main scene, the menu and the
## self-test. The Kestrel .308 carries the frozen baseline numbers
## (820 m/s, DRAG_K 0.0011, 5 rounds, 1.15 s bolt, 2.0 s reload), so the
## approved zero/drop/drift table stays reproducible.

const GUNS := [
	{
		"id": "kestrel", "name": "KESTREL .308", "muzzle": 820.0, "drag_k": 0.0011,
		"mag": 5, "bolt": 1.15, "reload": 2.0, "power": 1, "auto": false, "anim": "mag", "mass_g": 9.7,
		"model": "", "len": 0.0, "cy": 0.0, "cz": 0.0, "my": -0.082, "mz": -1.20,
		"note": "820 m/s bolt-action baseline",
	},
	{
		"id": "badger", "name": "BADGER .243", "muzzle": 940.0, "drag_k": 0.0010,
		"mag": 4, "bolt": 1.05, "reload": 2.3, "power": 1, "auto": false, "anim": "mag", "mass_g": 3.9,
		"model": "res://assets/guns/wood_sniper.glb", "len": 1.34, "cy": -0.088, "cz": -0.14, "my": -0.088, "mz": -0.81,
		"note": "940 m/s bolt-action, 4-round box magazine, flattest trajectory",
	},
	{
		"id": "bruin", "name": "BRUIN .50", "muzzle": 850.0, "drag_k": 0.0012,
		"mag": 3, "bolt": 1.60, "reload": 2.9, "power": 2, "auto": false, "anim": "heavy", "mass_g": 42.0,
		"model": "res://assets/guns/anti_materiel.glb", "len": 1.56, "cy": -0.100, "cz": -0.16, "my": -0.100, "mz": -0.94,
		"note": "850 m/s anti-materiel, 3-round, body hits kill outright",
	},
	{
		"id": "jackal", "name": "JACKAL 6.5", "muzzle": 800.0, "drag_k": 0.0011,
		"mag": 10, "bolt": 0.38, "reload": 1.5, "power": 1, "auto": true, "anim": "quick", "mass_g": 8.0,
		"model": "res://assets/guns/dmr_semi_auto.glb", "len": 1.30, "cy": -0.088, "cz": -0.12, "my": -0.088, "mz": -0.77,
		"note": "800 m/s semi-auto, 10-round magazine, fast swap",
	},
	{
		"id": "trapper", "name": "TRAPPER .30", "muzzle": 720.0, "drag_k": 0.0013,
		"mag": 6, "bolt": 1.10, "reload": 2.4, "power": 1, "auto": false, "anim": "mag", "mass_g": 10.0,
		"model": "res://assets/guns/wood_stock.glb", "len": 1.30, "cy": -0.084, "cz": -0.12, "my": -0.084, "mz": -0.77,
		"note": "720 m/s bolt-action, 6-round box magazine, most drop and drift",
	},
]

const AMMOS := [
	# life is seconds of flight before the round is retired. A .308 reaches
	# 2200 m in 11.8 s (a .30 in ~22 s), so the old 4-5 s cap deleted rounds
	# a third of the way to the new far targets.
	{"id": "match", "name": "MATCH", "vel": 1.0, "drag": 1.0, "power": 1, "speed": 0.0, "life": 24.0, "dry": false, "frag": 1.0},
	{"id": "subsonic", "name": "SUBSONIC", "vel": 1.0, "drag": 1.8, "power": 1, "speed": 320.0, "life": 24.0, "dry": true, "frag": 0.8},
	{"id": "hp", "name": "HOLLOW POINT", "vel": 0.92, "drag": 1.5, "power": 2, "speed": 0.0, "life": 24.0, "dry": false, "frag": 1.45},
]

# Scopes: fixed magnification picked in the loadout or cycled with Q/E.
# FOV comes from scope_fov(): 8x = 4.7 deg, 12x = 3.1 deg, 16x = 2.3 deg.
const SCOPES := [
	{"id": "8x", "name": "8x", "mag": 8.0, "note": "Wide field, fastest pick-up"},
	{"id": "12x", "name": "12x", "mag": 12.0, "note": "Balanced to 1500 m"},
	{"id": "16x", "name": "16x", "mag": 16.0, "note": "Tightest hold past 2 km"},
]

const SUPP_NAME := "SUPPRESSOR"


static func gun(idx: int) -> Dictionary:
	return GUNS[posmod(idx, GUNS.size())]


static func ammo(idx: int) -> Dictionary:
	return AMMOS[posmod(idx, AMMOS.size())]


static func scope(idx: int) -> Dictionary:
	return SCOPES[posmod(idx, SCOPES.size())]


# Apparent field of view at the eyepiece (how scopes are actually spec'd):
# true field = 2*atan(tan(APPARENT/2)/mag). The first pass divided the 62 deg
# hip camera by the magnification instead, giving 4.3 deg for 16x: correct as
# an angle ratio to hip, but ~2x wider than a real 16x scope in the hand, so it
# read as ~8x on screen. 36 deg apparent is a typical 8-16x riflescope.
const SCOPE_APPARENT_FOV := 36.0

# Sidearms: drawn on F instead of scoped like the rifle, short-range only.
# The 1911 is an 8-round .45 that cycles fast; the .357 revolver is slower to
# fire and reload but strikes with power 2 (a body hit drops a hostile), the
# same rule HOLLOW POINT uses. Spare rounds are a fixed pool per weapon, kept
# apart from the mission rifle budget.
const SIDEARMS := [
	{"id": "1911", "name": "1911 .45", "muzzle": 253.0, "drag_k": 0.0042,
	 "mag": 8, "bolt": 0.15, "reload": 1.5, "power": 1, "mass_g": 14.9, "spare": 24,
	 "model": "res://assets/guns/pistol_1911.glb",
	 "note": "8-round .45 semi-auto: fast to draw and fire, drops off past 50 m"},
	{"id": "revolver", "name": "REVOLVER .357", "muzzle": 400.0, "drag_k": 0.0034,
	 "mag": 6, "bolt": 0.42, "reload": 2.4, "power": 2, "mass_g": 11.2, "spare": 18,
	 "model": "res://assets/guns/revolver_357.glb",
	 "note": "6-round .357: slow hammer, one chamber per shot, body hits drop"},
]
const SIDE_AMMO := {"id": "ball", "name": "BALL", "vel": 1.0, "drag": 1.0, "power": 1, "speed": 0.0, "life": 12.0, "dry": false, "frag": 1.0}

static func sidearm(idx: int) -> Dictionary:
	return SIDEARMS[posmod(idx, SIDEARMS.size())]


static func scope_fov(mag: float) -> float:
	return rad_to_deg(2.0 * atan(tan(deg_to_rad(SCOPE_APPARENT_FOV * 0.5)) / mag))


## Muzzle velocity for a gun + ammo pair. SUBSONIC overrides every gun to a
## fixed 320 m/s (below the 343 m/s sound barrier), otherwise the gun's own
## muzzle velocity is scaled by the ammo's velocity factor.
static func speed(g: Dictionary, a: Dictionary) -> float:
	if float(a["speed"]) > 0.0:
		return float(a["speed"])
	return float(g["muzzle"]) * float(a["vel"])


static func drag_k(g: Dictionary, a: Dictionary) -> float:
	return float(g["drag_k"]) * float(a["drag"])


## 1 = wounds like before; 2 = a body hit drops the target outright.
static func power(g: Dictionary, a: Dictionary) -> int:
	return maxi(1, int(g["power"]) + int(a["power"]) - 1)
