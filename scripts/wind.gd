extends RefCounted

## Dynamic wind model for the range. Pure functions of time and downrange
## distance so the HUD, the windsocks and the bullet physics all read the same
## numbers.
##
## The wind is polar: a speed and a heading.  The speed is BASE_SPEED plus a
## slow gust (two incommensurate sines, both zero at t = 0).  The heading is
## measured from +X, the original right-hand crosswind: it veers slowly about
## that direction with a wide arc (up to 150 deg either side), so the wind
## spends stretches as a right crosswind, swings through head/tail winds and,
## for about 30 % of the time, actually pushes the round LEFT.  The old model
## had no heading term at all - the vector was hard-wired along +X - which is
## why every shot drifted right and the HUD arrow never changed.
##
## t = 0 is exactly BASE_SPEED along +X so the fixed-wind baseline and the
## zeroing table stay valid, and the gust keeps the speed inside 3.0 .. 5.0
## m/s (the old 2.2 .. 5.8 swing with an 8 s ripple was the "fluctuates a lot"
## complaint).

const BASE_SPEED := 4.0        # m/s along +X on the firing deck
const GUST_AMP := 1.05         # m/s gust swing (deck speed stays 3.0 .. 5.0)
const GUST_PERIOD_A := 37.0    # s, slow swell
const GUST_PERIOD_B := 14.5    # s, shorter ripple
const HEAD_AMP_DEG := 150.0    # deg, how far the heading veers off +X
const HEAD_PERIOD_A := 112.0   # s, slow veer
const HEAD_PERIOD_B := 47.0    # s, shorter swing
const GRADIENT := 0.55         # extra fraction of the wind at GRADIENT_RANGE
const GRADIENT_RANGE := 800.0  # m downrange
const TREND_LEAD := 0.75       # s, look-ahead used for the rising/easing hint

## Global multiplier driven by the menu's wind setting (CALM 0, LIGHT 0.55,
## STANDARD 1, GUSTY 1.65). Kept out of the physics constants above so the
## default 1.0 reproduces the frozen ballistics and the self-test exactly.
static var scale := 1.0


## Signed gust deviation from BASE_SPEED at time t (m/s). Both sine terms are
## zero at t = 0 and incommensurate, so the gust never repeats exactly and the
## wind changes smoothly with no jumps.
static func gust(t: float) -> float:
	return GUST_AMP * (0.62 * sin(TAU * t / GUST_PERIOD_A) + 0.38 * sin(TAU * t / GUST_PERIOD_B))


## Wind heading at time t, radians from +X (positive = toward the shooter's
## flank, i.e. a headwind component; negative = downrange / tailwind). Zero at
## t = 0, peaks at +/- HEAD_AMP_DEG.
static func heading_at(t: float) -> float:
	return deg_to_rad(HEAD_AMP_DEG) * (0.64 * sin(TAU * t / HEAD_PERIOD_A) + 0.36 * sin(TAU * t / HEAD_PERIOD_B))


## Multiplier applied to the wind at distance range_m downrange.
static func gradient_factor(range_m: float) -> float:
	return 1.0 + GRADIENT * clampf(range_m / GRADIENT_RANGE, 0.0, 1.0)


## Wind speed (m/s, the magnitude - direction comes from heading_at) at time t
## and range_m downrange.
static func speed_at(t: float, range_m: float = 0.0) -> float:
	return (BASE_SPEED + gust(t)) * scale * gradient_factor(range_m)


## Full wind vector at time t and range_m downrange: (cross, 0, head) where
## cross > 0 pushes the round right and head > 0 blows back toward the shooter.
static func vector_at(t: float, range_m: float = 0.0) -> Vector3:
	var sp := speed_at(t, range_m)
	var h := heading_at(t)
	return Vector3(sp * cos(h), 0.0, sp * sin(h))


## Deck wind at time t: the vector the shooter feels and the value the HUD
## reports. Identical to vector_at(t, 0.0).
static func deck_vector(t: float) -> Vector3:
	return vector_at(t, 0.0)


## Short label for where the gust is heading, from the slope of the gust.
static func trend_at(t: float) -> String:
	var ahead := speed_at(t + TREND_LEAD, 0.0) - speed_at(t, 0.0)
	if ahead > 0.05:
		return "RISING"
	if ahead < -0.05:
		return "EASING"
	return "STEADY"
