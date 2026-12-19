# Longshot Range development log

This is the chronological development log for Longshot Range: dated, append-only
pass notes in the order they were written (menu, qualification course, sniper
mission and its map, blood and near misses, cover and return fire, infiltration,
visuals, audio, HUD, compound, valley shading, foliage and wind). The overview,
how to play, controls, ballistics model, project layout and build / self-test /
export instructions live in [README.md](../README.md).

Sections are preserved verbatim from the README, including the `### ...` pass
notes that were originally sub-sections of the old "Web export" heading.

## Menu and settings (2026-12-17)

`scripts/menu.gd` is a procedural CanvasLayer (layer 20) built from the same
flat brass-on-dark widgets as the HUD. It runs with `PROCESS_MODE_ALWAYS` so it
still accepts clicks while the scene tree is paused.

- **Boot screen** – title, three range notes, and **ENTER THE RANGE /
  SETTINGS / CONTROLS**. The range is built and visible behind a dim overlay,
  with `get_tree().paused = true` so the flags and the world stay still.
- **Pause** – `Esc` (or the **PAUSE / MENU** button once the cursor is free)
  opens RESUME / RESTART RANGE / SETTINGS / CONTROLS / MAIN MENU. In browsers
  the Esc key only exits pointer lock and is never delivered to the game, so
  losing mouse capture in `_process` opens the same pause card; clicking
  RESUME grabs the mouse again from inside the button press (a user gesture,
  which is what pointer lock requires).
- **Settings** – `WIND` cycles CALM / LIGHT / STANDARD / GUSTY (multiplier
  0 / 0.55 / 1.0 / 1.65 on `Wind.scale`, which the flags, the HUD and the
  projectile all read; STANDARD reproduces the validated ballistics exactly).
  `BULLET FOLLOW` sets the starting state. Both persist in
  `user://longshot.cfg` (IndexedDB on the web build).
- **Controls** – the full key list.

The headless self-test skips the menu entirely and pins `Wind.scale = 1.0`.

## Qualification course

`QUALIFICATION COURSE` on the boot screen is an opt-in scored run: five
rounds, one plate standing at a time at 200, 300, 400, 500 and 600 m, with
no clock. The 500 m plate is the moving one. Head 100, chest 60, legs 30,
500 points maximum; 60 % rates QUALIFIED, 84 % EXPERT, anything less
UNQUALIFIED. The HUD strip tracks target and score; the result card lists
each shot and offers RETRY COURSE (back to 200 m), FREE PRACTICE, or MAIN
MENU. `T` or RESTART RANGE during a course restarts it. Free practice is
unchanged — it never shows a score.

## Open world, Stage 0: Kestrel Valley free roam (2026-12-18)
- The scripted climb is gone: `_mission_begin()` opens directly in the
  `overwatch` phase on the perch (0, 46.25, 0.6), yaw 0, pitch -0.10, HUD
  `KESTREL VALLEY  |  FREE ROAM  |  4 HOSTILES HOLD THE COMPOUND  |  15 ROUNDS`.
- Removed `_climb_tick`, `_climb_arrived`, the climb lock-out in `fire()`, the
  climb prompt, the `CLIMB` strip and the `?start=pad` web shortcut. The pad
  clamp (x -4.5..4.5, z -0.9..3.2) is replaced by terrain-wide bounds
  (x -468..468, z -1004..464, under-world respawn at the perch).
- SHIFT jogs at 5.4 m/s in free roam (off while scoped so it stays the steady
  hold). Stats strip: `FREE ROAM  |  HOSTILES n/4  |  COMPOUND <m>  |  ROUNDS
  n  |  SCORE n  |  T RESTARTS`, distance to the compound centre (0, -455).
- Boot menu entry renamed `SNIPER MISSION` -> `KESTREL VALLEY`. Selftest: the
  climb-route assertions are replaced by a free-roam start check (phase,
  perch position, yaw/pitch, HUD report). Probe: walking right 3 s moves the
  capsule to x 10.1 (past the old 4.5 clamp), forward walks off the spur onto
  the slope and stays on the terrain collider.
- Still to come (Stage 1+): outposts, contracts, patrols, fast travel.


## Sniper mission "OVERWATCH" (2026-12-17)

Pick **SNIPER MISSION** on the boot menu. Four procedural riflemen stand at
420, 500, 580 and 680 m (the last three walk a lane, 0.34 / 0.28 / 0.42 m/s).
The steel plates are hidden and deactivated while the mission runs.

- **15 rounds** — 5 in the magazine plus 10 in reserve; `R` reloads.
- **Head hit** kills outright (+100). **Body hit** wounds (+15); a second body
  hit kills (+55 chest / +40 legs). Hitting a rifleman alerts the survivors:
  they drop to a crouch (a 30 cm lower silhouette) and walk 2.4x faster for
  five seconds. A missed round does the same.
- Clearing all four shows **MISSION COMPLETE** with score out of 400 and the
  shot-by-shot row list; running out of rounds shows **MISSION FAILED**. The
  result card's RETRY restarts the mission with fresh targets and full ammo.
- Because the rounds are real projectiles, a walking target has to be led by
  about 0.25–0.5 m at these ranges and the 420–680 m holdover / wind drift
  from the range applies unchanged (ballistics are frozen).

The mission is verified headlessly: an aiming probe killed all four with
eight body hits (two each, score 280 / 400, `MISSION COMPLETE` card, RETRY
restored 15 rounds) and a 15-miss run ended in `MISSION FAILED`. A single
head shot at 420 m recorded `HEAD KILL +100` (that probe ran on the flat range,
before the mountain map below moved the four hostiles to 380-625 m).

## Mission map: "Kestrel Valley" (2026-12-17)

The sniper mission now plays on a different map. The player starts on a rock
pad at the lip of a mountain spur **46.2 m above the valley floor** (eye level
47.82 m) and fires **down** into a walled military base lying on the flat
valley floor (|x| <= 175, z -295..-705). The free range and the qualification
course are untouched: the whole flat range sits under a `RangeWorld` node and
a single swap (`_set_mission_map(true/false)`) hides it, shows the mission
world, and moves collision to the right layer (range ground 1 -> 0, base
solids 0 -> 1; player y 46.41 when on, 0.05 when off).

- **Hostiles** stand on the valley floor at y = 0: a static sentry at 380 m
  (x -16) and three walkers at 455 / 540 / 625 m (x 18 / -26 / 14, patrol
  +-1.6..2.0 m, 0.30 / 0.26 / 0.34 m/s).
- **Ballistics stay frozen** (`GRAVITY 9.81`, `DRAG_K 0.0011`,
  `MUZZLE_SPEED 820.0`). Only the shooter is raised; the drop/drift tables
  were computed for horizontal fire, so the sightline is checked to clear the
  cliff lip and spur nose by at least 1.17 m to each hostile (38 samples,
  pinch at z = -3.2).
- **Terrain** is one procedural `ArrayMesh` height field on a 12 m grid sampled
  every 4 m, coloured by a shader: grass-green valley floor, scrub/rock slopes
  and a thin snow cap on the top ~40 m of the rim. The rim skyline is **two
  low harmonics** (the shorter ~300 m): a 100 m sine aliased on the 12 m grid
  into a sawtooth silhouette.
- **The base** is built from code primitives (`_base_*` helpers): perimeter
  wall with a gate, tarmac road, hazard strips, parade ground, hangars,
  barracks, containers, tanks, trucks and a water tower, all tagged with the
  same impact surfaces as the range so hits still play the right thud.
- **Web shader note:** comments inside GLSL strings must be `//`; a `#` comment
  failed to compile and Godot rendered the terrain fallback white.

Selftest (headless, `--selftest`) prints and asserts the map numbers:

```
mission map: perch pad h 46.16, eye 47.82, floor at z -40 28.387, -155 0.000, -455 0.000
mission map: sightline to 380 m at x -16 clears terrain by 1.17 m
mission map: sightline to 455 m at x 18 clears terrain by 1.17 m
mission map: sightline to 540 m at x -26 clears terrain by 1.17 m
mission map: sightline to 625 m at x 14 clears terrain by 1.17 m
mission map: swap range layer 0->1, base layer 1->0, player y 46.41->0.05
mission shot: HOSTILE HIT  |  380 m  |  CHEST  |  TOF 0.58 s  |  +15
SELFTEST PASS (fails=0)
```

The `mission shot` line is a real round fired from the perch at the static
380 m hostile's chest with the 400 m zero and wind zeroed: it flew the whole
downhill path, registered CHEST, scored +15, and left the two-hit hostile
standing.

## Blood and near misses (2026-12-17)

Blood is code-built (no imported art) on the `_fx_ball` sphere system: three
overlapping mist puffs that swell ~3.5x and fade (0.34-0.36 alpha, so the cloud
never reads as a solid red ball), a darker core, and 14 (20 on a kill)
droplets thrown along the bullet's path in a cone under real gravity. Radii
are about 5x life size (mist 0.24 m, droplets 0.045-0.085 m) because 1 m at
455 m is only ~15 px in the scope. A hit on a hostile now shows blood instead
of the steel-plate sparks it used to use.

Near-miss detection lives in the projectile: `bullet.gd` carries a `watchers`
list (one entry per standing hostile, radius `NEAR_PASS_R` 2.5 m) and checks
every 1/240 s sub-step segment against the hostile's chest (`pivot` + 1.10 m),
so a 13.7 m frame cannot step over a passing round. A round that passes inside
that radius, or that strikes within `NEAR_LAND_R` 8.0 m of a soldier's feet,
calls `enemy.flinch()` (a 1.45x deeper dive at 18/s instead of the 7/s alert
crouch) plus the usual 5 s alert crouch. The scope report gains `| NEAR MISS`
and the result card counts `near misses`. A round that actually hits the
soldier trips the watcher one sub-step before impact; `_mission_hit()` undoes
that, so a direct hit is never counted as a near miss.

Selftest additions:

```
mission blood: red fx peak 19 in one frame
mission near pass: MISS  |  backstop at 402 m  |  TOF 0.63 s  |  DROP 165 cm  |  DRIFT +1 cm  |  NEAR MISS  |  close 0->1 flinch 0.28 alert 4.22
mission near land: MISS  |  backstop at 378 m  |  TOF 0.58 s  |  DROP 143 cm  |  DRIFT +1 cm  |  NEAR MISS  |  close 1->2 flinch 0.38
```

- the 380 m chest hit spawns 19 red fx in one frame;
- a round aimed 1.5 m above the hostile's chest passes inside 2.5 m and is
  reported (close calls 0 -> 1, flinch and alert timers set, shot still a miss);
- a round aimed at the dirt 3 m to the side / 2.6 m short lands beside them and
  is reported the same way (close calls 1 -> 2).
- a direct hit leaves `mission_close` at 0 (checked).

## Cover and return fire (2026-12-17)

Before this pass a near miss made a hostile duck for a second and then walk on;
nothing ever came back. Now a crack, a burst beside the feet, or a buddy going
down sends that hostile to a concrete blast wall, where it hides, peeks up to
shoot back, and ducks again.

- **`MISSION_WALLS`** — four walls, `3.0 x 1.45 m` plus a `0.12 m` darker cap
  (`1.57 m` top), `0.55 m` thick, placed `3.5 m` to the RIGHT of each hostile's
  mark and `1.5 m` on the shooter's side (`z = -dist + 1.5`). They are solid
  base geometry (`_base_box`, tag `rock`) so a round that hits one raises rock
  dust and counts as a near-land for anyone within `NEAR_LAND_R`.
- **Standing on the mark is unchanged** — the walls sit beside the four marks,
  not in front of them, so the opening silhouettes and the 380 m chest shot are
  exactly as before.
- **`enemy.cover_pos / go_cover()`** — `cover_going` sprints at `2.6 m/s`
  (about 8x the 0.30 m/s patrol; 3.6 m in 1.4 s, faster than the 0.6 s flight)
  to the point `0.65 m` behind the wall, then `in_cover` holds it there for the
  rest of the mission. It is triggered by `_mission_hit` (wounded survivor or
  a buddy dying), `_on_bullet_near_miss` (crack past, `NEAR_PASS_R 2.5 m`) and
  the near-land sweep (`NEAR_LAND_R 8.0 m`).
- **Hiding is pure geometry, measured from the perch** — the sightline from
  the 46.4 m pad falls `0.123 m` per metre, so a `1.57 m` top `0.65 m` ahead of
  a figure hides it below `~1.49 m`. In cover the crouch target is `1.70`
  (`-0.51 m`, top of helmet `1.25 m`) so the figure is out of sight; while
  peeking it is `0.10` (`-0.03 m`, top `1.73 m`) and helmet plus head show
  `~0.24 m` over the wall — about 4 px at 455 m and 5 px at 380 m through the
  scope, a head-only shot.
- **Return fire** — `fire_cd` counts down `1.0-2.0 s` after arriving, then the
  hostile peeks for `1.25 s` and sets `shoot_now`; `main.gd` turns that into
  `_enemy_shot(en)`, a `0.55 m` warm muzzle-flash orb for `0.13 s`, then after
  `dist / 343 m/s` a report (`sfx_enemy_shot`: same rifle recording, pitch
  `0.78-0.86`, `-15..-11 dB`) and a rock-dust puff on the spur in front of the
  shooter (`sfx_impact_rock` at `-11 dB`). No damage model — this is
  suppression. Cooldown `2.6-5.2 s`.
- **Self-test** (`SELFTEST PASS (fails=0)`):
  - `mission cover: in_cover=true after 1.40 s, gap 0.00 m, pos (-12.50, -379.15)`
  - `mission fire: peeked=true after 1.10 s, cooldown 3.5 s, muzzle flash fx 1`
  - `mission peek done: peeking=false crouch 1.69`
  - the earlier blood / near-pass / near-land checks still pass; the near-miss
    test resets the 380 m hostile to its mark first (the wound already sent it
    to cover) so the timing stays deterministic.

## Infiltration pass 3: rear approach, searchlights removed (2026-12-17)

Two corrections to the infiltration: the climb comes up the **other side** of
the mountain, and the searchlight minigame is gone entirely (user: "I don't
really care for this searchlight thing. Can we remove it. I just want to be
able to stealthily walk up the mountain and snipe people down below").

- **Rear flank terrain** — the pad is the summit ridge. Behind it the ground
  now falls away to a ~10 m back valley (`z 140-150`) at the foot of the rear
  rim, which closes the map from `z 150` to a 138 m crest at `z 300`
  (`h = lerp(MISSION_PERCH_H, 10, smoothstep(4, 150, z))` for `z > 0`; the rim
  term that used to start at `z 40` now starts at `z 150`). Terrain mesh
  extended south: `83 x 126` vertices, `z -1020..480`. 90 scrub trees were
  scattered on the rear flank, `|x| >= 7`.
- **Start** — `CLIMB_START := Vector3(3.0, 0.0, 140.0)`, feet snap to
  `_mission_height(3, 140) + 0.25` = y 10.73, 139 m from the pad. Yaw 0 looks
  straight up the slope, pitch 0.18. RETRY returns here.
  - Start x is 3.0 and not 6.0: the arrival circle is 6 m about `(0, 0.6)`, so
    a start at x 6 walking due north only grazes it (dist exactly 6.0) — an
    early browser walk sailed over the pad and down the front cliff. A
    self-test guard now requires `|CLIMB_START.x| <= CLIMB_ARRIVE_R - 3`.
- **Route** — `CLIMB_PATH := [(3, 140), (1, 60), (0, 6)]`, 134 m of stake trail
  to the pad edge (140 m straight to the pad centre), rise 35.5 m, max slope
  20.3 deg on 1 m samples (character floor limit 45 deg). Yellow-flagged
  stakes every ~16 m, alternating 2.4 m either side; walk 3.4 m/s
  (`CLIMB_WALK`), sprint 5.4 m/s (`CLIMB_RUN`) on SHIFT (climb only).
- **Dead ground** — the whole rear climb sits behind the ridge from every
  tower and window; the compound only sees the top ~20 m of the crest. There
  is nothing to detect, so there is no meter, no light, no fail state: the
  walk is the stealth, and overwatch starts at the pad.
- **Removed** — `WATCH_RANGE/HALF/SWEEP/SPOT_R`, `LIGHT_RATE/DECAY/RUN_MULT`,
  `MISSION_LIGHTS`, the `_watch_lights` array, `_aim_cone`, the lamp masts,
  cone/landing-pool materials, lamp halos, the EXPOSURE meter and its HUD
  suffix, the amber/red strip tint, the `DETECTED` card and `mission_fail_note`,
  the `CLIMB_ROCKS` cover boulders (they were placed against the lamps), the
  `C` crouch (`CLIMB_CROUCH*`, `climb_crouch`, `| CROUCHED`), and the
  light/dark/detected/rock/crouch self-test blocks.
- **Kept** — two-phase climb -> overwatch, firing locked during the climb
  (`CLIMBING | NO FIRING POSITION YET`), climb clock, pad snap on arrival
  (`_climb_arrived` places the player on the pad: x -4.5..4.5, z -0.9..3.2,
  y 46.45).
- **HUD** — strip `CLIMB 0:00  |  PERCH 139 m`; prompt `WASD CLIMB THE REAR
  FLANK  ·  SHIFT RUN  ·  FOLLOW THE YELLOW STAKES`; intro banner
  `INFILTRATION | CLIMB THE REAR FLANK TO THE PERCH | 139 m`; arrival
  `IN POSITION  |  CLIMB 0:29  |  OVERWATCH BEGINS  |  15 ROUNDS`; result card
  `Climb 0:29`.
- **Self-test** (`SELFTEST PASS (fails=0)`):
  - `mission climb: start (3.0, 10.73, 140.0) phase climb, 139 m to the perch, rear flank z 140`
  - `mission route: 134 m, rise 35.5 m, max slope 20.3 deg`
  - `mission arrive: phase overwatch, yaw 0.00 pitch -0.10, pad (2.0, 46.25, 3.2), climb 83 s`
- Browser capture (1280x720, WASM): start faces a grassy rear slope with
  stakes leading up to the crest; holding W+Shift reached the pad, the banner
  read `IN POSITION | CLIMB 0:29 | OVERWATCH BEGINS | 15 ROUNDS` and the view
  snapped down to the compound.
- Untouched: ballistics (`GRAVITY 9.81`, `DRAG_K 0.0011`, `MUZZLE_SPEED 820.0`),
  base geometry, hostiles, `?v=61` cover/return fire.

## Targets and free practice

Eight targets at 100-800 m are offset laterally so nearer silhouettes never sit
on a farther target's line of sight. The 500 m target moves on its own lane
(x 8.0..11.6 m). Each silhouette is built from separate plates with matching
hit boxes:

- **HEAD** — head plate (0.27 x 0.30 m)
- **CHEST** — torso, shoulders and both arms
- **LEGS** — both leg plates, the steel post and the base plate

A hit tips the silhouette (pivot only; the earth backstop and base stay put)
and disables its hit boxes once down.

There is no mission, timer, round cap or score. It is a free-practice range:
`T` (or the **RESET TARGETS [T]** button) stands every silhouette back up,
refills the magazine and clears brass and rounds in flight. The top strip keeps
a plain session tally — `SHOTS n | HITS n | LAST CHEST 400 m` — and changes to
`RANGE CLEAR | PRESS T TO RESET TARGETS` when every plate is down.

## Visuals (2026-12-17 pass)

Everything is still procedural primitives + shaders, nothing downloaded:

- Sky: `sky` shader with layered fbm clouds, sun glow, sky-based ambient and
  reflections (so the metallic scope/rifle no longer goes black on the shaded
  side), filmic tonemap, fog and four-cascade sun shadows.
- Ground: world-space shader with mottled grass, dry patches, a mown firing
  lane with mowing stripes and a gently curving worn footpath.
- Grass: ~8,200 wind-swayed tuft instances (no overlap with the path/lane
  centre), plus rocks, 108 trees and 44 roadside bushes.
- Range: two layered ridge lines, plank firing deck, sandbag barricades, ammo
  crate/table, windsocks and paired `100 m`..`800 m` boards.
- Targets: dark backing outline on each steel plate for sky contrast; chest
  rings rebuilt as five stacked white/black/red discs with a dark bullseye.
- Rifle viewmodel: wood fore-end/stock, slotted rail, banded barrel, muzzle
  brake with baffles, scope tube/bells/lenses/turrets/rings, folded bipod,
  bolt handle and pistol grip.
- HUD: vignette + film-grain overlay (behind the scope mask), darker top/bottom
  fades, semi-transparent readout panel, brass title rule, softer scope mask
  with an inner shadow falloff.
- Web render settings: MSAA 2x + FXAA.
- Rifle viewmodel pass 2: procedurally grained walnut shader on stock/fore-end,
  gloved left hand with fingers wrapped round the fore-end plus olive jacket
  sleeve, right hand on the grip; rifle no longer floats in the corner.
- Backstops reshaped from one squashed sphere into a main bank plus two
  shoulder lobes with boulders and scrub at the foot.
- Impact feedback: the old 1.5 s floating yellow marker is replaced by a
  short flash plus sparks on steel or a dust puff on the earth bank; the
  bullet-cam hold after impact is 1.1 s so the burst is readable.
- Server: `/longshot/` responses now carry `Cache-Control: no-cache, no-store`
  so browsers revalidate `index.pck`/`index.js`/`index.wasm` (a `?v=N` page
  query alone did not bust those fixed filenames).

Physics constants, wind model, zero solver and bullet flight are unchanged.

## Audio

Mixed. Synthesized WAVs (stdlib Python generator) for the rifle shot and the
four material impacts (steel, dirt, wood, rock). The bolt cycle is a real CC0
recording — *Mosin Nagant Bolt Action Cycle* by Zott820, Freesound 370345,
<https://freesound.org/people/Zott820/sounds/370345/> — cut to one 1.44 s
cycle (`bolt_cycle.wav`), played with +-3% pitch variation per shot. The
magazine reload is also a real CC0 recording — *Bolt Action Rifle Reload* by
AugustSandberg, Freesound 508747,
<https://freesound.org/people/AugustSandberg/sounds/508747/> — trimmed to the
19.90-21.18 s take (1.28 s, five cartridge-seat clicks at ~5-6 kHz zero-crossing
rate, peak-normalised to 0.85, DC removed, 5 ms in / 180 ms out fades) and
played at -7 dB with +-4% pitch variation when `reload()` starts. See the
audio section below for the event table and measured spectral balance.

## HUD hit report

`ZONE | range | time of flight | drop (relative to bore line) | wind drift |
impact velocity`

## Supersonic vapor cone (2026-12-17, pass 5)

While the bullet-follow camera is on the round and it is still faster than sound,
a translucent white vapor cone trails back from its nose. The shell is a
procedural `CylinderMesh` (open-ended, 36 sides, 0.62 m long) on the bullet body,
drawn by an unshaded `gl_compatibility` shader that is rim-weighted (edges
bright, centre near-clear) and dissolves toward the trailing base.

- **Angle is real, not a fixed cone.** Half-angle `theta = asin(1/M)` with
  `M = |v| / 343`; the base radius is `0.62 / sqrt(M^2 - 1)`, clamped to
  0.06–0.19 m. At the muzzle (820 m/s, Mach 2.4) it is 0.19 m, then it widens
  as drag slows the round and closes up at Mach 1.
- **Fades with speed.** Visible above Mach 1.03; opacity ramps over the first
  0.20 Mach and caps at 0.60, so it starts closing around 600 m (424 m/s) and
  is gone by roughly 780 m just before Mach 1.
- **Chase camera only.** Hidden from the hip and scope views, where the round
  spawns at the lens and a white shell would smear across the sight picture.
- **Measured sizing.** First attempt 1.35 m / 0.58 alpha filled the chase frame
  like a glass pyramid; 0.55 m / 0.42 alpha was a barely visible haze; 0.62 m /
  0.55 alpha at a 0.19 m base radius reads as a halo around a bullet of
  0.048 m radius. Cone is parented to the oriented bullet body (not the
  unrotated root) so its axis follows the velocity vector.

## Free-practice pass (2026-12-17, pass 4)

- **Mission removed.** No 90 s clock, no 5-round limit, no scoring, no mission
  strip and no end card; `scripts/hud.gd` lost `mission_label`, `end_card` and
  `end_label`, and `main.gd` lost `MISSION_*`, `ZONE_POINTS`, `score_hit`,
  `distance_bonus`, `_mission_tick/_on_fire/_on_resolved`, `end_mission` and
  `restart_mission` plus the matching self-test score assertions. Fire as soon
  as the range loads.
- **Range reset on `T`** (was only reachable through `restart_mission`):
  `reset_range()` stands targets up, clears rounds/casings, refills the
  magazine, restores the viewmodel pose and zeroes the session tally. Added the
  **RESET TARGETS [T]** button under **BULLET FOLLOW** for pointer-free use.
- **Session tally replaces the mission strip**: `SHOTS n | HITS n | LAST ...`,
  `FREE PRACTICE | 8 TARGETS UP` before the first shot, `EMPTY | R TO RELOAD`
  on an empty magazine, `RANGE CLEAR | PRESS T TO RESET TARGETS` when all
  eight plates are down.
- **Hit-confirm ticks at the reticle**: four diagonal ticks flash for 0.34 s,
  coloured by zone (gold head, warm white chest, amber legs), held while the
  bullet camera is up so they appear when the scope returns.
- **Bolt cycle pitch variation**: each shot plays the real 1.44 s recording at
  `0.97 + randf()*0.06` so repeated cycles do not sound copy-pasted.

### Visuals (third pass)
- Lighting: sun lowered to 32 degrees and warmed, ambient slightly reduced, so
  trees and the rifle cast longer shadows and the grass has more contrast; the
  sky keeps its blue zenith with a paler warm horizon.
- Foliage: conifers rebuilt as six overlapping skirts; broadleaf crowns are
  eight smaller clumps with three visible limbs; a world-space leaf shader adds
  clumping noise and vertex displacement so crowns are lumpy, not smooth balls.
- Ground: 10,800 finer grass blades, stronger mown-lane contrast and a ragged,
  pebbled footpath instead of a smooth dirt stripe.

### Sign / scope depth fix
- Scoped view now moves the camera near plane to 20 m (it was 0.05 m),
  giving millimetre-scale depth precision at 100-800 m. The old 24-bit depth
  setup z-fought the distance-sign boards, labels and target rings at 200 m+,
  producing torn white patches and garbled digits.
- Sign layers are stacked with 9-15 cm clearance (board, backing, post), the
  label floats 9 cm in front of the board, is single-sided, and uses linear +
  mipmap filtering so distant digits stop shimmering.

### Firing and reload animation
- **Firing cycle (1.15 s):** muzzle flash + brief muzzle light, a recoil kick that
  springs back, and a bolt cycle on a dedicated `bolt_root` — the handle lifts
  64 degrees, the bolt draws back 10.8 cm and closes again, the spent casing is
  ejected from the ejection port and tumbles under gravity, and the gloved
  right hand (with a sleeve stub and cuff) reaches in from the lower right to
  cycle the knob. The handle was lengthened from 13.5 to 17 cm and the viewmodel
  cant cut from 18 to 10 degrees because the shorter knob hid behind the near
  scope eyepiece and the cycling hand read as detached. The hip-shot bolt cycle
  holds at its start while the bullet-follow camera is live so the two do not
  play on top of each other; casings are simulated in `_update_casings(delta)`.
- **Reload cycle (2.0 s, `R` or empty magazine):** the rifle lifts, shifts right
  and cants 14 degrees so the magazine well clears the left sleeve and the HUD;
  the box magazine drops 12 cm out of the well (brass top round visible), the
  gloved right hand grips its right side and brings a fresh magazine up, seats
  it with a small overshoot, and the rifle settles back to rest. Reload time
  went from 1.0 to 2.0 s so the drop / rise / seat beats actually read.
- The animation is procedural transforms on nodes under `viewmodel` plus the
  shared `WOOD_SHADER` / glove / sleeve / brass materials: no rigged mesh, no
  skeleton, works in `gl_compatibility` and the Web export. The headless
  self-test still passes (`fails=0`); animation was checked frame-by-frame in
  the browser with still-pose capture at 0.1 cycle steps.

### Audio: bolt cycle and material impacts (2026-12-17)

All audio is synthesised in-repo (stdlib Python, 44.1 kHz mono; script kept in
`/opt/data/cache/scratch/sfx2/synth2.py`) and lives under `res://assets/audio/`.

**Rechamber (`bolt_cycle.wav`, 1.44 s).** A real recording: one full cycle cut
from *Mosin Nagant Bolt Action Cycle* by Zott820 (Freesound sound 370345,
<https://freesound.org/people/Zott820/sounds/370345/>, **CC0 / public domain**;
recorded on a Blue Yeti, 48 kHz stereo). Cut 0.05–1.49 s (events at ~0.05,
0.35, 0.77, 1.11 s in the clip), 4 ms in / 100 ms out fades, peak 0.854. The
clip starts at `bolt_timer <= BOLT_TIME - 0.02` (was `- 0.30`). Earlier passes
were synthesised and rejected by ear: pass 1 had 58% of its energy below 500 Hz
(400–700 Hz modes + 106 Hz thunks, "plastic tubes"); pass 2 was modal steel
(centroid ~2.45 kHz) and read "tin can". The recording's energy is 59% above
3 kHz and <2% below 500 Hz, which is the metallic clack the synth lacked.
`sfx_bolt` trimmed `-11 dB` (RMS 0.124).

**Impacts.** Hits resolve their surface from collider metadata: target bodies
already carry `distance` → steel; the ground and berm bodies carry
`surface = "dirt"`; each distance-sign board got a wood `StaticBody3D`
(`surface = "wood"`); the two rocks that stand proud of the berm box got
`surface = "rock"` colliders. Per-surface players (`sfx_impact_steel/dirt/wood/
rock`, trimmed -6/-10/-9/-8 dB) get a 0.94–1.06 pitch jitter per hit.
`impact_thud.wav` is gone.

## Graphics pass and living compound (2026-12-17)

**Terrain and weather (`?v=63`).** `MISSION_TERRAIN_SHADER` was rewritten with
slope-driven rock (threshold lowered to `smoothstep(0.040, 0.155, ...)`, rock
starts at ~14 deg), clump shading, near-field speckle (`hash21(floor(p*14))`,
+-0.30) and grain, noise-selected boulder outcrops (`fbm3(p*0.045+31)`), and a
warm `cloud_shadow 0.22`. A new world-space `WEATHER_SHADER` replaces the flat
compound materials (mode 0 concrete with drip streaks and formwork joints /
1 corrugated roof with rust / 2 gravel pebbles / 3 tarmac), with `_weather_mat`
taking explicit `(shader, base, mode, stain, rough, rust)`. Valley trees
130 -> 170, rear-flank scrub 90 -> 130 plus 36 conifers, grass root/tip/dry
retuned with 4x density along the trail.

**Compound (`?v=64`).** The four free-standing concrete blast walls (the
"random walls" seen through the scope) are gone; the same cover points in
`MISSION_WALLS` are now sandbag emplacements (six courses, stretcher bond, two
bags deep, 3.05 x 1.42 x 0.58 m collider) with ammo crates and fuel drums
beside them. The compound was filled out with a vehicle park (two ranks of
trucks in painted bays on the parade ground), tent rows, crate dumps, a
container stack, two radio masts with pulsing obstruction lights, flagpoles
with a vertex-waved cloth shader (`FLAG_SHADER`, `wave_t` uniform), light
poles, a boom-gate checkpoint across the avenue, and parked jeeps. All
placements are screened by `_yard_clear()` so no object masks one of the four
hostiles from the pad. A jeep patrols the central avenue (8 m/s, 180 m each
way) and another the front road (7 m/s, 300 m); the back-road truck now faces
the way it drives. Ground and wall albedos were darkened (concrete 0.33 ->
0.265, gravel 0.15 -> 0.112, tarmac -> 0.082, wall 0.42 -> 0.33) and shadows
extended to 690 m (the compound sits at 300-640 m). Web-only test hook:
`?start=pad` on the mission drops straight onto the perch.

## Valley shading pass (`?v=65`, 2026-12-17)

The rim mountains dominated the perch view as flat sand-coloured sheets. The
terrain shader's rock palette was darkened (rock_dark 0.170 -> 0.098,
rock_light 0.400 -> 0.300, scree 0.330 -> 0.250) and given a second,
vertically stretched noise (`gully`, `fbm3(vec2(p.x*0.17 + p.y*0.12, wp.y*0.028))`)
that modulates both the strata mix and a `0.56 + 0.78*smoothstep(0.24,0.76,gully)`
shade, so the big valley faces read as eroded rock with drainage runs. A
conifer belt is painted where `fbm3(p*0.012 + 83)` is high below `wp.y` 60-140 m
on non-rock ground (`forest_col (0.028,0.050,0.026)`), and 120 conifers
(`scale 1.5-2.6`) were placed on the valley walls and the far slope below
128 m elevation to give the ridge silhouettes crowns. Mission-only fog is
raised from 0.00024 to 0.00034 (`_env` kept as a member; `_set_mission_map`
switches it) so the ridges layer into aerial perspective without softening
the range's 800 m boards. Measured on the perch view: slope band luminance
140 -> 146, contrast (luminance sd) 40.5 -> 32.0 before the second tuning
pass; after tightening haze and rock contrast the slopes show visible
gullies and green patches instead of a uniform tan.

## Foliage detail pass (`?v=66`, 2026-12-17)

Tree crowns were solid cones and smooth spheres, which read as plastic toys up
close on the range. `_leaf_card_texture()` now generates two 128x128 RGBA atlases
at runtime (56 overlapping leaf ellipses for broadleaf, a stem with 150 swept
needles for conifers) and `_leaf_card_mesh()` lays alpha-scissored quads onto the
crown surface:

* conifers: 8 shingles per tier, radius `rr*(1-frac)` and a normal tilted by
  `atan(rr/hh)` so they lie flush on the cone skirt and break the rim;
* broadleaf: 34 cards on a 2.45 m shell, brightened by upward normal, over core
  clumps shrunk (0.85-1.35 m radius at 0.40-1.05 m) so the cards form the surface.

Materials come from `_leaf_card_mat()` (StandardMaterial3D, alpha scissor 0.45,
cull disabled, `vertex_color_use_as_albedo`, backlight (0.18, 0.24, 0.09)) tinted
from the leaf shader's dark/light pair x3.4, cached per leaf material and
variant. Cards cast no shadows (the solid core still does) and add one draw call
per tree. Grass tufts brightened (root 0.058/0.078/0.034 -> 0.072/0.096/0.042,
tip 0.205/0.240/0.112 -> 0.258/0.292/0.128): the near field measured p5 3 -> 19
luma, mean 85 -> 93 on the range left third. The terrain `gully` field is now
domain-warped (`gw = fbm3(p*0.021+17)`, `gully = fbm3(vec2(px*0.17+py*0.12+gw*1.45,
wp.y*0.028+gw*0.20))`) and softened (`0.60 + 0.70*smoothstep`) because the
unwarped version read as corduroy.

## Wind veer and calmer gusts (`?v=67`, 2026-12-17)

`wind.gd` used to return `Vector3(speed, 0, 0)` - the wind never left +X, so
every round drifted right and the HUD arrow never changed. Playtest report:
"fluctuates a lot and mostly favors the right".

* Polar model: `speed_at(t, range) = (BASE_SPEED + gust(t)) * scale * gradient`
  and `vector_at(t, range) = speed * (cos(heading), 0, sin(heading))`.
* Heading veers `+/-150 deg` about +X on two incommensurate periods (112 s,
  47 s; weights 0.64/0.36). Over 80 s the crosswind component runs
  `-3.66 .. +4.17 m/s` and the downrange component `-4.09 .. +4.58 m/s`, so the
  wind spends about 30 % of the time pushing the round left, and also blows
  head and tail; mean crosswind over 5 min is about +1.3 m/s rather than +4.
* Gust amplitude cut `1.8 -> 1.05 m/s` and periods stretched `19/8.3 -> 37/14.5 s`:
  deck speed now `2.99 .. 5.04 m/s` (was `2.2 .. 5.8`), max step `0.028 m/s` per
  0.1 s.
* t = 0 is still exactly `BASE_SPEED` along +X and `heading_at(0) = 0`, so the
  fixed-wind zeroing table and baseline drift (11.6 cm @ 200 m) are unchanged.
* HUD: `WIND <speed> m/s <arrow> <trend> <gust>` and a separate
  `CROSS <signed> m/s` line (arrow `->`/`<-` for crosswind, `^`/`v` for
  tail/head); the `ROUND AWAY` line and the gust delta use vector length.
  Windsocks yaw with `-heading_at(t)` so they swing left/right/downrange.
* Self-test now asserts the crosswind reaches both signs and the head/tail
  component reaches both signs over 80 s; gust-range floor eased 2.0 -> 1.9 m/s.

## Loadout: rifles, ammunition and suppressor (2026-12-18)

`scripts/loadout.gd` is a new shared table (preloaded by `main.gd`, `menu.gd`
and `selftest.gd`). Five rifles: KESTREL .308 (820 m/s, 5 rounds, 1.15 s bolt,
2.0 s reload), BADGER .243 (940 m/s, 5), BRUIN .50 (850 m/s, 5, power 2),
JACKAL 6.5 (800 m/s, 10, semi-auto 0.38 s cycle) and TRAPPER .30 (720 m/s, 5);
each carries its own drag coefficient (0.0010-0.0013) and magazine. Three
ammunition types: MATCH (x1.0 speed / drag), SUBSONIC (fixed 320 m/s on every
rifle, drag x1.8, 9 s flight life, muffled report) and HOLLOW POINT
(speed x0.92, drag x1.5, power +1, 5 s life); power is
`max(1, gun power + ammo power - 1)`, so BRUIN .50 + HOLLOW POINT is the only
one-shot body loadout. The **KESTREL .308 + MATCH** default still resolves to
820 m/s and drag 0.0011, keeping the frozen physics and the approved zero table
intact (asserted in the self-test's new loadout block).

`main.gd` applies the selection in `_loadout_apply` / `_loadout_changed`
(`1`-`5` pick a rifle, `C` cycles ammo, `X` toggles the suppressor; a change
cancels any cycle in flight and refills the magazine). `gun_muzzle` drives flash,
smoke and the suppressor can position. The suppressor cylinder sits on the
muzzle, hides the muzzle flash and plays `assets/audio/shot_suppressed.wav`;
subsonic ammo also uses that report, with or without the can. `gun_skin.gd`
fits the imported GLB rifles (third-party GLB models, licence check pending -
the Kestrel keeps its procedural viewmodel). `menu.gd` gained a LOADOUT strip
(rifle / ammo / suppressor buttons plus an info line, persisted in
`user://longshot.cfg`), `hud.gd` a `GUN` line, and `selftest.gd` a loadout
block.

## Menu rebuild, per-rifle reload and settings (2026-12-18)

`scripts/menu.gd` was reworked into two right-hand cards; the settings card
grew to 612 px tall (top moved up to y = 84, 460 wide) for six rows: wind,
bullet cam, hit-only slow-mo, fullscreen, master volume, mouse sensitivity. Settings persist in
`user://longshot.cfg` under the `game/*` keys and emit `setting_changed` so
`main.gd` applies them live: wind scale, `bullet_cam`, `hit_cam`, fullscreen,
volume in dB and sensitivity multiplier (steps 0.5× / 0.75× / 1× / 1.5×).

`loadout.gd` now also carries per-rifle `mag`, `bolt`, `reload`, `anim` and
`mass_g`, so magazine counts are `[5, 4, 3, 10, 6]` for Kestrel / Badger /
Bruin / Jackal / Trapper. Each rifle plays its own reload choreography
(`mag` swap, `top` stripper clip, `break` hinge, `quick` swap, `tube` feed)
and `main.gd` reads the count from the loadout instead of the old global
`MAG_SIZE`.

## Predict, hit-only slow-mo and fragmentation (2026-12-18)

- `scripts/predict.gd` is a shared 60 Hz look-ahead (`impact(space, origin,
  dir, speed, wind, drag_k, max_t)`), used both to place the predicted-impact
  ring marker and to arm the hit-only slow-motion (`hit_cam` setting), so the
  marker and the bullet simulation can never drift apart. The marker draws as
  a ring with ticks and a dot, tinted per hit result; the hip-fire crosshair
  gained the same ring.
- `scripts/fragments.gd` adds physics-based fragmentation: a burst of shards
  with air drag and gravity, `MAX_ALIVE 140`, derived from impact energy.
  Steel converts ~0.55 of the bullet mass; 9.7 g becomes 5.335 g over 12
  shards and a 42 g .50 over 26 shards.
- Target kinds now differ (`scripts/main.gd` `TARGET_KIND_DEFS`): plywood 5 kg
  / 60 mm / penetrable, steel popper 9 kg / 40 mm, armor plate 40 kg / 140 mm
  steel / holds, concrete 55 kg / 160 mm / holds. Penetration is a speed decay
  `v_exit = v_in × exp(-path_m × pen_k)`, and a round lodges below `pen_min`.
  Lanes are `100 ply, 200 popper, 300 armor, 400 ply, 500 popper,
  600 concrete, 700 armor, 800 concrete`.
- Impact FX (`scripts/fx.gd`) scales with viewing distance: dust `vs =
  dist/10`, velocity `vsp = dist/60`, shards `cam_dist/24`, so hits stay
  visible from 100 to 800 m.

## Real-geometry impact damage (2026-12-18)

Decals were rejected ("There isn't even an actual hole ... just a black
circle"), so impact damage is now mesh carving in `scripts/pierce.gd`:

- Every plate, score ring and backing plate is a subdivided `MeshInstance3D`
  with `pk` / `size` / `holes` / `hmul` / `core_mat` metadata. `rebuild()`
  reconstructs the mesh from the accumulated holes; `add_hit()` appends one
  hole to every overlapping pierceable part.
- `make_hole()` builds a shared irregular outline from four harmonics, with
  amplitude and frequency randomised per hit. The outline is stretched along
  the bullet's in-plane travel direction (`dir_ang`, from the impact
  velocity), so the tear is not radially symmetric. Wood additionally gets
  8 tapered radial crack slits stored as factors of the radius so the 1.5×
  backing plate scales them.
- Grid cells are clipped against the signed distance of the hole curve
  (linear crossing on cell edges, watertight with neighbours) rather than
  dropped whole, so the edge is a smooth curve at any zoom. Current grid
  `CELL = 0.011` m, rings `DISC_SEGS = 96` / `DISC_RSTEP = 0.011`, wall tube
  `WALL_SEGS = 72`.
- The torn thickness wall is a tube ribbon through the plate along the same
  outline (four ribbed depth rows on plywood, flared by `spall` on the exit
  face), tucked 1.2 mm past both faces so no sub-pixel gap shows against the
  clipped skin. Wall quads are only emitted where a neighbouring cell was
  actually removed, so plate edges stay clean.
- Blind craters (armor, concrete) get a closed floor fan at `depth`, a raised
  torn lip 14 % wide and tapered splinter prisms (triangular, apex outward)
  bent out of the rim.
- The backing plate uses `hmul = 1.5` so it is cut 1.5× wider than the skin and
  the opening reads as see-through. Front faces must be emitted clockwise
  (`a,c,b / a,d,c` around the +Z normal) or Godot back-face culls them and the
  target disappears.
- Hole radius is `0.080 × cube_root(bullet_mass / 9.7)`, further scaled by
  `clamp(speed / 820, 0.70, 1.25)` so a subsonic round cuts a tighter hole.
- Selftest damage block: `through-hole cut 1 part(s) | plate tris 16452 ->
  15576, core true` (22 mm grid baseline was `4356 -> 4056`).

The web build at this point is `?v=115` (commit `4cffeab` on `main`); the
13 commits from `b836feb` to `5dd2aba` were pushed to GitHub on 2026-12-18.

## Physics fixes (2026-12-18, patch from a Claude session)

- `ballistics.gd`: added `INTEGRATION_DT := 0.0005` and `advance(pos, vel,
  wind, dt, drag_k)` implementing semi-implicit Euler micro-steps, shared by
  the live round and the look-ahead; `zero_angle()` now solves at
  `INTEGRATION_DT` instead of 1 ms.
- `bullet.gd`: `_process` now accumulates fixed `SUBSTEP` steps (capped backlog
  0.25 s) so the trajectory no longer depends on frame rate or slow-motion
  scale; `_advance` uses `Ballistics.advance`, downrange wind distance is
  measured along the launch heading (not world Z), and bore-line drift is
  measured along the shooter's right. On a pass-through, `velocity` /
  `velocity_vec` keep the IMPACT values and the exit velocity moved to
  `exit_velocity` / `exit_velocity_vec` (HUD m/s, topple energy, fragments and
  hole size now use the impact speed).
- `predict.gd`: uses the same `Ballistics.advance`, so the marker and the real
  round agree.
- `fragments.gd`: lodged shards snap to the ray hit point instead of freezing
  up to a frame short.
- `selftest.gd`: new check that the live 1/240 s integrator crosses the line of
  sight at the 600 m zero within 5 mm (`y +0.0004 m`). Zero solver now lands
  within 0.05 mm at all ranges (`zero 600 m ... y@range 0.0000 m`); subsonic
  round-trip miss went 9.6 cm -> 0.0 cm; 200 m live shot now reports 657 m/s
  impact speed (was 501 m/s exit speed).


## Reload fix: animate the real rifle parts (2026-12-18)

- Every GLB rifle (Badger, Bruin, Jackal, Trapper) used to animate the hidden procedural Kestrel magazine, so the real magazine never moved and the glove reached for empty air.
- `gun_skin.gd` now finds each model's own `magazine` and `bolt`/`charge` nodes. The reload drops and seats that magazine, then racks the bolt/handle to chamber a round. Bolt cycles between shots reach for the model's bolt too.
- All four models have detachable box magazines, so the stripper-clip (Badger), side-load (Bruin) and lever-tube (Trapper) moves were removed. Badger and Trapper use the Kestrel mag swap. Bruin gets a heavier "heavy" variant: deeper drop, less cant, harder seat. Jackal keeps its fast swap.


## Graphics pass: real textures + Forward+ (2026-12-18)
- Every surface was procedural colour/noise only; no image textures existed.
  Added 2k CC0 Poly Haven sets in `assets/textures/` (grass, rocky trail, rock
  face, snow, concrete, corrugated iron, gravel, asphalt, walnut), imported as
  VRAM-compressed with mipmaps (roughness maps capped at 1k).
- Shaders (`ground`, `weather`, `rock`, `mission terrain`) multiply the photo
  texture in as detail (texel / texture mean) so the tuned palette stays, plus
  normal maps; rocks/buildings/cliffs are triplanar. `Shaders.bind()` wires a set.
- Range rocks moved from flat StandardMaterial to the textured rock shader.
- GLB rifles: walnut gets the photo wood set; polymer/paint/metal a faint stipple
  normal (`GunSkin._texture_parts`). Dividing by the photo mean washed the stock
  out (albedo > 2), so the photo's own colour is used.
- Leaf cards 128 -> 512 px with mipmaps; foliage filter anisotropic.
- Renderer: desktop now Forward+ (web/mobile stay Compatibility as a test
  harness). SSAO + SSIL on, 8k directional shadows, soft shadow quality 3,
  MSAA 4x, 4x anisotropic. Verified shaders compile and render in the web
  build (v116); Forward+ itself is only visible in the Windows exe.

## Dirt impact size fix (2026-12-18)
- Dirt/rock/wood strike puffs scaled with range/10 (vs=40 at 400 m -> ~13 m cloud). Capped vs at 3 and speed scale at 1.5: a ~1 m plume, still visible through the scope. Steel flash unchanged.

## Trees and grass pass (2026-12-18)
- Trunks: Poly Haven pine_bark 2k + normal map, local triplanar.
- Leaf cards: 130 rimmed/midribbed leaves (was 56 blobs); fir sprays 300 finer needles.
- Firs: +12 drooping branch sprays per tier past the cone and a leader tip; broadleaf crowns 80 cards (was 34) on a deeper shell. Card mesh uses a private RNG and burns the old draw count so tree placement is unchanged.
- Grass: 20 curved 3-segment tapered blades per tuft with soft normals and a per-blade colour seed (variation, straw blades, dark base, backlight). Range 16k tufts (was 10.8k), mission 15k (was 11k).

## Main menu + loadout screen (2026-12-18)
- Main menu: inline gun/ammo/suppressor strip removed (half-buttons overflowed the card because _button fixed 380 px; _button now takes width/height). Replaced with a loadout summary card + CHANGE LOADOUT, and a LOADOUT button on main and pause menus. Footer no longer says "web build".
- New LOADOUT screen: rifle list (1-5), rotating 3D preview in a SubViewport (GLB via GunSkin; Kestrel copied from viewmodel minus the left arm, tagged meta "arm"), stat bars (velocity, power, capacity, action, reload), ammo picker with descriptions, suppressor toggle, CONFIRM returns to the calling menu.

## Vapor cone v2 (2026-12-18)
- User screenshot: the cone read as a solid white glass funnel with a bright hard outline. Shader now refracts the scene behind it (screen texture), peaks just inside the silhouette and fades to zero on it, fades at both ends, and adds only faint scrolling condensation wisps.

## Impact physics pass + reactive props (2026-12-18)
- New `scripts/impact.gd`: one material table (dirt, rock, steel, wood, body, water, glass) used for every surface in the game: critical ricochet angle, speed kept, restitution, scatter, penetration depth.
- Ricochets: shallow hits skip off dirt (~7 deg), rock (~15), steel (~22) with speed loss, scatter and 4x tumble drag; max 2 skips. Procedural ricochet whine.
- Thin non-target things (posts, props, base walls) are shot through by measured thickness and exponential speed decay; ground and rock stop the round.
- Trees and rocks now have colliders (wood / rock) on both maps; before, rounds passed through them.
- `scripts/props.gd`: 37 reactive props: bottles (shatter), water jugs (burst), tin cans (fly and tumble), melons (splat), swinging steel gongs (150/350/500/700 m), oil drums (rock). Reset after 12 s. Some placed around the mission base.
- Selftest: +2 checks (material model, props present).

## Ground ricochet fix (2026-12-18)
- User: "bullet bounces on the ground like a ball". Dirt skip threshold 7 -> 3 deg, one skip max, no rebound, keeps 35% speed; water 6 deg. Skipped rounds are hidden (no tracer/cone); you see the second dust puff only.

## Enemy AI + model rewrite (2026-12-18)
- User: one shot alerted the whole base, everyone hid, heads up too briefly.
- Per-soldier awareness (calm / suspicious / combat / search) fed by stimuli with sound delay (343 m/s) + per-soldier reaction time. Shot reports cap at suspicious; combat only from close evidence (impact <25 m, crack, wound, buddy dropping <30 m, shout <40 m). Suppressor/subsonic = quieter.
- Peeks 2.4-3.8 s (was 1.25 s), 1-2 shots; relocate between two sandbag emplacements; awareness decays (search then back to patrol).
- Articulated soldier: knees bend for crouch/walk, rifle carry->aim, head scans, helmet or boonie, packs/radio, 4 uniform tints, varied death falls.
- Probe: headshot at 380 m -> others suspicious (heads up), 0 in combat, calm again ~30 s.

## Long range 2200 m + 8x/12x/16x scopes (2026-12-18)
- User: "shoot 2000m+" and "more scopes with like 8x, 12x, and 16x zoom".
- Targets: `TARGET_DISTS` 100-800 m -> 100-2200 m (added 1000, 1200, 1500, 1800, 2000, 2200; alternating sides, ply/popper/armor/concrete mix). Far ridges moved 1080/1600 -> 2600/3300 m so the old near ridge no longer walls off the lane; trees out to 2150 m; range fog 0.00024 -> 0.00011.
- Targets past 800 m are scaled up to 2x (`grow = dist/1000`), colliders + berm included, so they read at 16x.
- Ballistics: flight cap 12 s -> 45 s; zero solver ceiling 0.30 -> 0.70 rad (40 deg) with a bracket-safe Illinois solver (~6 sims instead of 40 bisections); with drag the farthest launch is ~30 deg, so a shot near max range (the .30 at 2000 m) brackets by scanning up in 3.4 deg notches and lands on the flat 16.5 deg trajectory instead of a 38 deg lob; zero wheel range 800 -> 2400 m, and a zero past a round's reach (subsonic ~1.0 km, .30 ~2.1 km) reports OUT OF REACH FOR THIS ROUND. .308 MATCH: 2000 m in ~9 s at ~100 m/s (still 45 J). Ammo life 4-5 s -> 24 s (was deleting rounds a third of the way out).
- Preview: `predict.impact` scales its ray step (<=500) and integrator sub-step (<=6000 micro-steps) with the flight budget so the aiming marker stays cheap at 24 s.
- Scopes: `Loadout.SCOPES` 8x / 12x / 16x; FOV from a 36 deg apparent eyepiece field: 2*atan(tan(18 deg)/mag) = 4.7 / 3.1 / 2.3 deg (first pass used tan(hip/2)/mag = 8.6 / 5.7 / 4.3 deg and 16x read as ~8x next to a real scope; the old wide/tight pair was ~11x/16x at 6.2/4.2 deg). Q/E cycle, loadout screen has a SCOPE picker, saved as `game/scope` (default 12x). Scope changes do not refill the magazine.
- Selftest: +1 assertion (zero at 2000 m: |y| < 5 cm, tof >= 7 s).

## Outposts (Stage 1, 2026-12-18)
- Two new held sites outside the compound walls: a ridge listening post east at (205, -300) - timber shelter with hazard-free fascia, radio table, 9 m signal mast with beacon, crates and drums - and a farm west at (-212, -610) - stone-sided barn with gable roof, door and window, capped silo, a 12 m six-blade wind pump, a 50 m paddock fence line and hay bales.
- `MISSION_ENEMIES` grows 4 -> 8 (2 per outpost) with four new `MISSION_WALLS` sandbag emplacements so the hostiles use the existing cover/peek AI unchanged; rounds 15 -> 24. Ridge shelter set 12 m behind the marks so cover runs never cross a wall.
- `MISSION_SITES` + `_nearest_site_dist()` drive the HUD strip, now `OUTPOST %d m` (nearest of compound / ridge post / farm). Start report reads "8 HOSTILES ACROSS 3 OUTPOSTS".
- Probe: all 8 hostiles have a clear line from the perch eye to head, chest and knees; only the original 540 m and the new farm walker are partly behind their sandbags (same as before).
- Selftest: the spawn-count assertion follows the new count of 8 (no new assertions).
- Third outpost (2026-12-18): roadblock on the approach track at (-140, -244), the closest site (~283 m from the perch). Gravel track, closed hazard boom between two jersey barriers 3 m in front of the sandbags, concrete guard booth with a lamp, container strongpoint, parked truck and jeep, tent, two light poles, flagpole, drums and crates. `MISSION_ENEMIES` 8 -> 10 and 4 more `MISSION_WALLS`; rounds 24 -> 30. `MISSION_SITES` gains ROADBLOCK, banner reads "244-645 m // 4 SITES". No handler: user explicitly does not want one, so Stage 2 of the old roadmap is dropped.

## Sidearms (2026-12-18)
- `Loadout.SIDEARMS` adds two sidearms and `SIDE_AMMO` the BALL load they share: 1911 .45 (8 rounds, 0.15 s cycle, 1.5 s reload, 253 m/s, drag 0.0042, power 1, 14.9 g, 24 spare) and REVOLVER .357 (6 rounds, 0.42 s cycle, 2.4 s reload, 400 m/s, drag 0.0034, power 2, 11.2 g, 18 spare). Power 2 reuses the Bruin / hollow-point rule: a body hit drops a hostile.
- Both are built procedurally on the camera (`_build_sidearms()`) in the same blocky style as the rifle viewmodel, with a shared right hand + sleeve from `_side_hand()`, a separate slide node for the 1911 blowback and a 6-flute cylinder node for the revolver that turns one chamber per shot. `F` toggles `side_out` (`_toggle_sidearm()`) and blocks while the rifle is cycling or reloading; `viewmodel` hides in the same frame, and the HUD `GUN` / `SCOPE` / `AMMO` lines plus the prompt switch to the pistol.
- The sidearm has its own `side_ammo` / `side_reserve` / `side_timer` and never touches the rifle's `ammo`, `mission_reserve` or `bolt_timer`. Right mouse pulls the pistol to `SIDE_AIM_BASE` and eases the FOV to 50 deg (iron sights, no glass, so not the scope FOV); the wheel zero is disabled while it is out and the HUD shows `ZERO n/a`. Impact prediction (`_update_impact_marker`) uses the pistol's own speed/drag/life with no zero angle, and the impact callbacks use snapshotted `shot_power` / `shot_mass` / `shot_frag` so a delayed strike still resolves with the firing weapon's numbers.
- No pistol audio asset: `_fire_sidearm()` reuses the rifle report pitched up 1.55x (reset to 1.0 on the rifle path), plus the shared `Fx.muzzle_smoke` and its own unshaded additive flash burst + OmniLight on the pistol muzzle. All sidearm shots are unsuppressed and call `_mission_alert("shot_loud", ...)`.
- Loadout screen: a **SIDEARM** row under the rifle list with both picks and a one-line note, saved as `game/sidearm` and kept in `menu.values["sidearm"]`; the main-screen loadout card shows it. The LOADOUT info line was compacted ("Match · 12x · 1911 .45 · no suppressor · 820 m/s · 5 rounds") because the extra field pushed it into the CHANGE LOADOUT button.
- Out-of-ammo end condition now needs the rifle dry *and* `side_ammo + side_reserve == 0`; the stats strip `ROUNDS` counts both pools.
- Selftest: +1 assertion (two entries in `SIDEARMS`, the 1911 fires a round at 253 m/s and spends a sidearm round while leaving the rifle magazine and bolt timer untouched). No assertions for the viewmodel or the HUD text.

## Sidearm sounds and loadout models (2026-12-18)
- Four Freesound CC0 recordings replace the pitched rifle shot: `assets/audio/shot_1911.wav` (Kimber 1911 single shot, 0.90 s, Freesound 112073 cheesepuff), `shot_revolver.wav` (.357 Magnum single shot, 0.60 s, 683186 Shark_Anthony), `reload_1911.wav` (magazine seat + slide drop cut from a Hi-Power reload, 1.39 s, 674569 serøutōnin--deprivə'd), `reload_revolver.wav` (open, brass, cylinder shut, 2.40 s, 177863 Dredile). All mono 44.1 kHz 16-bit, peak-normalised to 0.85 with 4 ms in / 30-50 ms out fades by `scratch/snd/build_pistol_sfx.py`; levels chosen by RMS against the rifle shot, not by ear (no audio device on this box).
- `main.gd` adds `sfx_side_1911` / `sfx_side_rev` / `sfx_reload_1911` / `sfx_reload_rev` players and picks by `side_def["id"]`; the old `sfx_shot.pitch_scale = 1.55` hack is gone. Shots get ±3 % pitch jitter, reloads ±2 %; reload clips start on `_side_reload()` so the 2.4 s revolver clip ends with its cylinder shut inside the 2.4 s timer.
- Loadout screen: the preview card splits into two turntables built by `_new_preview_turntable()` — rifle on the left (566 px), sidearm on the right (258 px) with the sidearm name above it. `SIDEARMS` entries gain `model` (Mega Weapon Pack ids 33291 *Target Pistol* -> `pistol_1911.glb`, 33297 *Magnum Revolver* -> `revolver_357.glb`); `_update_side_preview()` builds it through `GunSkin.build(path, 0.40, ...)` and the pivots swing half a cycle out of phase. The rifle note label is clipped to 520 px so it cannot run under the pistol pane.
- Both GLBs ship with `KHR_mesh_quantization`, which Godot 4.8 refuses ("required extension not supported"); `@gltf-transform/cli dequantize` rewrote them to float32 (947 KB / 851 KB) and they import clean. No textures: flat colour materials only.

## Skybox: photographic HDR panorama (2026-12-18)
- User: "The sky box looks like pngs of a sky overlapping. Not a true skybox."
  The old sky was `Shaders.SKY_SHADER`, a procedural `shader_type sky` that
  painted a gradient plus two octaves of fbm noise clouds; the sharp
  `smoothstep` cloud edges read as pasted-on 2D layers.
- Replaced with a real sky dome: Poly Haven CC0 HDRI *Citrus Orchard (Pure
  Sky)* 4k equirectangular (`assets/sky/citrus_orchard_4k.hdr`, 18.4 MB, ctex
  33.5 MB), photography Dimitrios Savva / processing Jarod Guest,
  <https://polyhaven.com/a/citrus_orchard_puresky>. Chosen because its sun
  sits at 26.7 deg elevation (the DirectionalLight is at 27 deg) and it has
  natural high cloud rather than a flat gradient (picked from 20 Pure Sky
  candidates by thumbnail).
- `SKY_SHADER` now maps `EYEDIR` to equirect UV (theta = atan(x, -z) + yaw,
  phi = asin(y)) and samples the panorama; `yaw = 3.0369` rad rotates the
  photographed sun (panorama azimuth 38 deg) onto the light direction
  (azimuth -44 deg, elevation 27 deg). `Energy`/`tint` uniforms left in for
  tuning without re-exporting.
- `main.gd` `_setup_environment()` loads the HDR into the ShaderMaterial,
  sets `sky.radiance_size = RADIANCE_SIZE_256`; ambient energy 0.52 and the
  tonemap/fog settings left unchanged (web harness screenshot shows the
  grass and terrain brightness unchanged).
- `--import` clean, smoke exit 0, web pck grew 95.9 -> 129.4 MB (sky texture
  uncompressed in pck; the import is lossless because web Compatibility does
  not guarantee BC6H).
## Vegetation root fix: sample the rendered terrain (2026-12-18)

User report: "Can we fix this grass bug? The trees do the same thing." — clarified as grass and
trees floating above or sinking into the ground in Kestrel Valley.

Cause: the terrain mesh is an 83 x 126 grid on a 12 m step, so between grid vertices the surface you
see is the cell's flat triangle. Everything standing on the ground was placed with the analytic
`_mission_height()` (the smooth field), which disagrees with the rendered triangle by up to 4.6 m on
the cliff lip (x 16.8, z -5.2) and ~0.4 m along the rear trail; 18 % of the walkable x +-260,
z -260..160 area was off by more than 0.15 m. Hence tufts and trunks hovering on the downhill side
and buried on the uphill side.

Fix: the analytic field is now `_mission_h()` (and the mesh builder uses it, with the grid
constants `MISSION_X0/Z0/STEP/NX/NZ` shared between builder and sampler). `_mission_height()` keeps
its name and becomes the triangle-accurate sampler: cell lookup, then barycentric interpolation on
the a-b-c (tx >= tz) or a-c-d half, matching the index order in `_build_mission_terrain`. Trees,
grass, boulders, stakes and the player's feet all call it, so placement agrees with the mesh and
with the concave collider built from the same triangles.

Selftest: the two analytic-shape assertions (spur reaches the floor by z = -155; mountain mass and
valley walls) moved to `_mission_h()` — the sampled height at z = -155 is 0.045 m, the triangle
edge, not a regression. Floor and sightline checks stay on `_mission_height()`. `SELFTEST PASS
(fails=0)`, smoke clean, web screenshot of the rear trail shows every tuft rooted.

## Impact feedback: particle bursts for every surface (2026-12-18)

Issue #5. After v0.9.18 the next looks-and-sound pass: visible feedback where a
bullet lands, for every surface the game already tags (`dirt`, `rock`, `steel`,
`wood`, plus `glass`/`water` from `Impact.MATS`).

- `Fx.spawn_marker()` (called by `_on_bullet_struck` for plate hits, misses and
  prop/tree/wall hits, so it fires on the range and on the mission map) now
  builds one `Node3D` root at the exact hit point and hangs `CPUParticles3D`
  bursts off it instead of dozens of per-frame sphere meshes.
  - dirt/sand: tan billboard dust puff (16) + brown clods (6) = 22 particles;
  - rock/concrete: grey dust puff (16) + grey chips (8) = 24;
  - wood: brown dust (14) + splinters (8) = 22; glass (10 + 10) and water
    (14 + 6) get pale dust + chips/droplets;
  - steel/metal: 20 additive white-hot -> orange sparks + a brief `OmniLight3D`
    (energy 4.0, range 7-21 m by view distance, fades to 0 over 0.18 s).
  - the white-hot `fx_ball` pop from before is kept as the first-frames flash;
    the old dust-cloud and chip mesh balls are gone.
- `Fx.IMPACT_PRESETS` holds per-surface colours and counts (<= 24 per surface,
  20 for steel). Emitter direction is the surface normal: `_spawn_marker` takes
  an optional normal and both `main.gd` call sites pass `result["normal"]`
  (defaults to UP). The miss path now hands the raw surface name to `Fx`
  instead of collapsing everything but rock/wood/steel to dirt; `Fx` falls back
  to the dirt preset for unknown names, and `metal` aliases `steel`.
- Lifetime: the burst root is appended to `host.impact_fx` (same list the old
  FX used) and `Fx.update_impacts()` frees it with `queue_free()` after 0.68 s
  (steel) or 0.74 s (dust); the flash light energy decays every frame in the
  same loop. Nothing persists: the root, its emitters and the light go together.
- Compatibility / web: only `CPUParticles3D` (one-shot, `local_coords = false`)
  with unshaded `StandardMaterial3D` (puffs: alpha billboard + `vertex_color_use_as_albedo`;
  chips: opaque boxes; sparks: additive billboards). Puff/spark softness is a
  32x32 radial `GradientTexture2D` generated in code (`Fx._soft_dot()`), so there
  is no imported texture and no new asset to credit. No `Decal`, SSR, SDFGI or
  volumetric fog; materials, meshes and the dot texture are cached in static
  vars and shared by every burst.
- Sized as before: `vs = clamp(dist/10, 1, 400)` for sizes, `vsp = clamp(dist/60,
  0.35, 8)` for speeds, using the rendering viewport camera (chase cam up close).
  Dust/rock/wood still cap `vs` at 3 (~1 m plume at 400 m); steel keeps the full
  range so sparks + flash read at 800 m.
- Selftest: no new assertions (visual change; the existing blood / muzzle
  flash checks on `impact_fx` entries with `mat` are unchanged). Verified with
  a throwaway headless probe: each of dirt/rock/steel/wood/glass/water/metal and
  an unknown surface spawns a burst root at the exact hit point, max 24 particles
  per emitter (20 for steel), steel carries the light, and after 1.3 s
  `impact_fx` is empty with no stray children and the light energy traced
  4.0 -> 0.0. Headless smoke exit 0 (no ERROR/SCRIPT), `SELFTEST PASS (fails=0)`.
  Not verified here: how the bursts look on a GPU / in the web Compatibility
  build (no GPU or browser in this container).

## Valley ambience and surface footsteps (2026-12-18)
- Three Freesound CC0 recordings underpin issue #6, all mono 44.1 kHz 16-bit WAV
  in `assets/audio/` built by `scratch/agent_issue6/build_ambient_sfx.py`:
  `amb_valley.wav` from *Springtime birdsong with soft wind ambiance*
  (<https://freesound.org/people/rubindaniel/sounds/847380/>, Freesound 847380,
  rubindaniel); `step_dirt_1..3.wav` cut from *Hiking Boot Footsteps on Grass*
  (<https://freesound.org/people/Fission9/sounds/521587/>, Freesound 521587,
  Fission9); `step_rock_1..3.wav` cut from *Hiking Boot Footsteps on Gravel*
  (<https://freesound.org/people/Fission9/sounds/521588/>, Freesound 521588,
  Fission9). Licences verified on the sound pages (CC0 1.0 Universal) and the
  three rows added to the README Credits table.
- Ambient bed: 90 s loop taken from 30.0-122.0 s of the 265 s recording. Since
  the source is a field recording, the seam is an equal-power 2 s crossfade of
  the 2 s that follows the loop end over the first 2 s (so the last sample is
  the recording's sample before the first, no click; seam step 0.063 vs 0.038
  median sample step) rather than the one-shot fades — a fade would dip the
  loop point. Peak-normalised to 0.85, RMS 0.113, no bird or wind spike above
  the bed (crest 17.7 dB). Played at -23 dB: in-game RMS 0.008 (-41.9 dBFS),
  ~17 dB under `sniper_shot.wav` at -1 dB (0.055, -25.2 dBFS), so it sits well
  below the reports. `_setup_audio()` wires the loop at runtime with
  `AudioStreamWAV.loop_mode = LOOP_FORWARD`, `loop_begin = 0`,
  `loop_end = int(round(get_length() * mix_rate))` (3,969,000 frames; the
  import stays QOA `compress/mode=2` like the other clips) and calls `play()`
  once. The main-menu pause pauses the tree, so the bed starts when play does.
- Footsteps: onsets in the two Fission9 clips were measured from their 5 ms RMS
  envelopes; three single steps per surface were cut with a 10 ms lead and
  ~180 ms of tail (dirt 0.095-0.395, 0.795-1.095, 3.055-3.355 s; rock
  0.090-0.450, 0.850-1.250, 1.560-1.960 s), peak 0.85, 4 ms fade in and
  40 ms (dirt) / 50 ms (rock) fade out per the project recipe. `_physics_process()`
  after `move_and_slide()` accumulates ground distance while on the floor
  (strides: 1.8 m walk at 3.4 m/s, 2.15 m jog above 3.9 m/s) and calls
  `_play_step(_foot_surface(), sprinting)`, with a 1.2 m head start while idle
  so the first step lands ~0.2 s after setting off. `_foot_surface()` casts a
  downward ray (mask 1, player excluded) from the capsule and reads the
  collider's `surface` meta — `rock`/`steel` use the gravel bank at -15 dB,
  anything else (`dirt` terrain, `wood`, no hit) the grass/dirt bank at -18 dB;
  jog adds +1 dB and +4 % pitch. Variants are round-robin with a 1..n-1 skip
  and ±6 % pitch jitter so steps do not repeat back to back.
- Measured levels (clip RMS at peak 0.85, then in-game at the player trim):

  | Clip | Source | Dur | Peak | RMS | Player dB | In-game RMS |
  | --- | --- | --- | --- | --- | --- | --- |
  | `amb_valley.wav` | 847380 rubindaniel | 90.00 s | 0.85 | 0.113 | -23.0 | 0.0080 (-41.9 dBFS) |
  | `step_dirt_1.wav` | 521587 Fission9 | 0.30 s | 0.85 | 0.102 | -18.0 | 0.0129 (-37.8 dBFS) |
  | `step_dirt_2.wav` | 521587 Fission9 | 0.30 s | 0.85 | 0.098 | -18.0 | 0.0123 (-38.2 dBFS) |
  | `step_dirt_3.wav` | 521587 Fission9 | 0.30 s | 0.85 | 0.098 | -18.0 | 0.0124 (-38.2 dBFS) |
  | `step_rock_1.wav` | 521588 Fission9 | 0.36 s | 0.85 | 0.085 | -15.0 | 0.0152 (-36.4 dBFS) |
  | `step_rock_2.wav` | 521588 Fission9 | 0.40 s | 0.85 | 0.052 | -15.0 | 0.0092 (-40.7 dBFS) |
  | `step_rock_3.wav` | 521588 Fission9 | 0.40 s | 0.85 | 0.078 | -15.0 | 0.0138 (-37.2 dBFS) |
  | `sniper_shot.wav` (ref) | in-repo synth | 1.42 s | 0.90 | 0.062 | -1.0 | 0.0550 (-25.2 dBFS) |

- No selftest assertions added (audio-only change, per the project's test-bloat
  rule). Smoke exit 0 with no ERROR/SCRIPT lines; `SELFTEST PASS (fails=0)`.
  A throwaway headless probe (deleted before commit) held W for 4 s and saw 8
  footstep triggers (3.4 m/s / 1.8 m stride), `_foot_surface() == "dirt"` on the
  range ground, `step_rock` -16 dB / pitch 1.06 when forced with sprint, and the
  ambient player `playing == true` with `loop_mode = 1`, `loop_end = 3969000`
  once the tree was unpaused. Levels are set by RMS, not by ear: this box has
  no audio device, so the actual speaker mix and the loop seam were not heard.

## Foliage wind and foliage performance audit (2026-12-18)

Feature #7 (wind in the foliage) plus the issue #3 foliage perf audit.

- **Grass sway** (`GRASS_SHADER`): new `wind_t` (default -1, falls back to `TIME`) and
  `wind_strength` (default 1.0) uniforms. The sway is two sines (1.6 Hz + 0.35 x 3.1 Hz) phased by
  the tuft's world x/z (`MODEL_MATRIX[3]`) plus a spatial term so a gust front moves across the
  field; every tuft is out of phase. Weight is `vh * vh` with `vh = y / 0.44`, so it is exactly 0
  at the blade base (tufts stay rooted) and ~3.5 cm x / 2.2 cm z at the tip before
  `wind_strength`.
- **Leaf-card sway** (`LEAF_CARD_SHADER`): the leaf-card material is now a `ShaderMaterial`
  (was `StandardMaterial3D`). It reproduces the old look — 512 px atlas, vertex-colour shade x
  `tint_color` (the old x3.4 base and variant tints unchanged), 0.45 alpha scissor, cull
  disabled/two-sided lighting, `BACKLIGHT` (0.18, 0.24, 0.09), roughness 0.95, anisotropic
  filtering — and adds the same gust field. Weight `smoothstep(0, 6, y)` is 0 at the trunk base and
  caps at ~2.2 cm world offset, converted through the inverse of the tree's uniform-scale basis
  (trees are uniform scale + yaw), so the cards drift as a soft shell on the core/limbs without
  detaching or flickering.
- **Driver**: `_process` sets `wind_t = _time` and
  `wind_strength = clampf(wind.length() / Wind.BASE_SPEED, 0, 2)` on all 38 foliage materials
  (2 grass + 36 card variants) each frame; `Wind.scale` (CALM/GUSTY) therefore stills or
  strengthens the sway. Uniform rather than `TIME` in the vertex shader matches `FLAG_SHADER`
  (Compatibility/Web ignores some spatial vertex timing). No per-instance CPU work, no extra draw
  calls, shaders use only ordinary maths/samplers (Compatibility-safe). Defaults work with no
  setup (standalone shader uses `TIME` at strength 1.0).
- **Audit**: `docs/PERF.md` has measured counts from a headless scene walk — mission 270 conifers
  + 228 broadleaf (5,124 tree draws, 498 cards), 122/80 cards per crown, 15,000 grass tufts x 20
  blades x 300 verts (4.5 M verts in 1 draw), ~7,648 colour draws and 8.1 M vertices per frame;
  range 2,232 draws / 5.7 M verts. It states plainly that FPS and GPU shader compile are not
  measurable here, and lists a 5-scene Windows RTX 4070 Ti test plus ranked toggles (merge tree
  core meshes, shadow cascades/size, MSAA, grass count/chunking, tree counts, card density).
- **Tests**: smoke exit 0; `SELFTEST PASS (fails=0)`. Headless uses the dummy renderer, so it does
  not compile spatial shaders (confirmed with a deliberately broken shader, which printed no
  error); the new shader code and the sway amplitude on screen still need a GPU visual check.

## Held sidearms: credited GLB 1911 and .357 revolver (2026-12-18)

Feature #8 "Real gun models in your hands": the loadout screen already showed the credited
Mega Weapon Pack GLBs (33291 *Target Pistol* -> `assets/guns/pistol_1911.glb`, 33297 *Magnum
Revolver* -> `assets/guns/revolver_357.glb`), while the first-person viewmodels on F were still
procedural boxes in `_build_sidearms()`. Replaced both held models with those GLBs, fitted through
`GunSkin.build()` exactly as the loadout preview does (AABB-measured fit, yaw 180 so the native +Z
muzzle points down -Z, stipple/walnut textures, shadows off), inside the existing `Pistol1911` /
`Revolver` containers and `SideViewmodel` node so visibility swapping in `_loadout_apply()` and
`_toggle_sidearm()` is unchanged. The procedural rifle and `_side_hand()` glove/sleeve stay; only
the gun geometry was replaced.

Measured pivots (probe of both GLBs): 1911 merged AABB 0.0495 x 0.1533 x 0.265 m with muzzle +Z
and named `slide`, `hammer`, `magazine` nodes; revolver 0.0634 x 0.1642 x 0.2467 m with named
`cylinder`, `hammer` nodes. No asset edits: 0.26 m (1911) and 0.29 m (revolver) fits with centres
(0, -0.0245, -0.050) / (0, -0.026, -0.079) land the muzzle at z -0.180 / -0.224 (existing
`side_muzzle`) and the bore at y ~0.027 / 0.032 (vs 0.030 / 0.028 procedural), and the overall
bounds match the old procedural footprint (1911 z -0.180..+0.080, y -0.100..+0.051). The GLB grips
sit ~3.5 cm further forward than the old procedural grips, so `_side_hand()` gained an optional
`gz` offset (-0.035 / -0.038) to keep the palm/fingers/sleeve wrapped round the real grip.

Animations: the 1911 slide is the GLB's own `slide` node (rest offset `side_slide_rest`) slid
-0.030 m/scale along its local -Z for blowback; the revolver rotates the GLB's `cylinder` node
about local Z one chamber per shot (`side_cyl_rest`). `_side_reset()` / `_side_reanim_reset()` /
`_loadout_apply()` restore the measured rest poses instead of zero, and the recoil/dip/aim motion
on `SideViewmodel` is untouched. Smoke exit 0 clean; selftest `SELFTEST PASS (fails=0)`. Not
verifiable headless: the exact first-person look (hand-grip fit, sky-env brightness of the GLB
materials with GunSkin's textures) needs the parent's GPU screenshot pass.

## Settings menu: sensitivity, FOV, quality, keybinds (2026-12-18)

- New `scripts/settings.gd` (RefCounted) owns the persistent player settings: `sens` slider
  (0.25–2.5x, step 0.05, default 1.0), hip `fov` slider (50–90 deg, default 62 = `HIP_FOV`),
  quality preset `LOW / MEDIUM / HIGH` (default HIGH) and keybinds for `fire`, `scope`, `reload`,
  `zero_up`, `zero_down`, `pause`, `bullet_cam`. Defaults match the old behaviour exactly
  (1.0x, 62 deg, HIGH render set, LMB + Space fire, RMB scope, R reload, wheel zero, Esc pause,
  B bullet-follow), so an untouched install plays as before.
- Persistence: `user://settings.cfg` via `ConfigFile` (`[look] sens/fov`, `[quality] preset`,
  `[keys] bindings` as `key:<physical_keycode>` / `mouse:<button_index>` tokens). `load_settings()`
  resets to defaults and returns false when the file is missing or unreadable; `save_settings()`
  ignores write errors so the web build keeps running with in-memory values when `user://` is not
  writable. `main.gd` loads it in `_ready()` right after `_setup_input()` for both the first
  mission and the boot menu; test mode keeps defaults so the selftest baseline stays frozen.
- How the values apply: `main.gd` adds `hip_fov` (replaces `HIP_FOV` in the hip camera, scope-exit
  target, mouse and keyboard look scaling) and `_apply_settings()` sets `sens_scale`, `hip_fov`,
  `cam.fov`, the environment glow/SSAO/SSIL, the sun's cascade count (2 vs 4 splits), viewport
  MSAA / FXAA, `RenderingServer.directional_shadow_atlas_set_size()` and
  `directional_soft_shadow_filter_set_quality()`. The scope FOV comes from `_scope_fov()` and is
  untouched; releasing the scope eases back to the chosen hip FOV (verified headless: 82 -> 3.10
  deg -> 82). `_sun` is now kept on the host for `apply_quality()`.
- Input: the old hardcoded branches in `_unhandled_input()` (LMB/Space fire, RMB scope, wheel
  zero, Esc pause, B bullet-follow, R reload) are now InputMap actions with those same defaults
  added in `_setup_input()`. `settings.apply_keys()` rewrites the action events and is called at
  boot and on every Settings change, so rebinds take effect immediately; the uncaptured
  left-click grab and the browser pointer-lock fallback stay hardwired. Conflicting rebinds swap
  bindings with the displaced action instead of duplicating or leaving it unbound.
- UI: the SETTINGS screen (already reachable from the main menu and the pause card through their
  own SETTINGS buttons) is now a two-card layout over a dimmed shade: GAME keeps wind / bullet
  follow / hit cam / fullscreen / volume (the old 4-step sensitivity row is replaced by the
  slider); VIEW & CONTROLS holds the two sliders with live value labels, the three quality
  buttons (active preset highlighted) and seven binding buttons. Clicking a binding arms it
  ("PRESS A KEY..."), the next key or mouse button rebinds via `menu._input()`, Esc cancels, and
  RESET DEFAULTS restores every value. No new assets; existing `_button` / `_card` / `_label`
  styles are reused.
- Selftest: +3 assertions (defaults equal today's behaviour; settings.cfg round-trip including
  reload -> K and missing-file fallback; keybind applier writes InputMap and LOW/HIGH quality
  toggles SSAO/SSIL/glow on a real Environment). `SELFTEST PASS (fails=0)`, smoke exit 0.
  Unverified without a display: actual slider drag feel, shadow cascade visual quality, and
  rebinding by clicking a real mouse button.

## Steam-ready plumbing: CI selftest, ship checklist, dev-harness guard (2026-12-18)

Issues #8 and #7. Three pieces:

- **CI selftest (#8).** `.github/workflows/selftest.yml` (on push/PR, `ubuntu-latest`,
  `permissions: contents: read`, `persist-credentials: false`, 15 min timeout) reads the
  engine version from one `GODOT_VERSION` env var (`4.8-stable`; the official
  `godotengine/godot` release asset `Godot_v4.8-stable_linux.x86_64.zip` was verified
  HTTP 200 on 2026-12-18), runs `godot --headless --path . -- --selftest` under
  `timeout 360s`, fails the job unless `selftest.log` contains `SELFTEST PASS (fails=0)`
  and has no `SCRIPT ERROR`/`Parse Error`/`SHADER ERROR`, and uploads the log as the
  `selftest-log` artifact with `if: always()`. No secrets anywhere.
- **Ship checklist (#7).** `docs/BUILD_CHECKLIST.md` rewritten around this repo's real
  paths and commands: headless selftest + smoke, the dev-harness guard checks, export
  commands for both presets (`Web` -> `../build/longshot/index.html`, `Windows Desktop` ->
  `../build/longshot/longshot.exe`), exe size/launch verification (last build ~224 MB),
  credits/licence audit (the six CC0 Freesound clips, six Mega Weapon Pack GLBs, Poly
  Haven textures/sky), the still-missing in-game credits screen and stale default
  `LICENSE` text, the Steam AI-content disclosure for the Mega Weapon Pack, version bump
  (tag `vX.Y-win-test`, README links, DEVLOG section) and release notes, and the parent's
  `cp /opt/data/godot/build/longshot/* /opt/data/dashboard/longshot/` + hash check.
- **Dev-harness guard.** `scripts/main.gd` now gates both `--selftest` and the
  `?start=x,z,yaw,pitch` query-string teleport behind one helper, `_is_dev_harness()`:
  `OS.has_feature("editor") or OS.is_debug_build() or OS.has_feature("web")`. The Windows
  release export has none of those tags (no `custom_features` in `export_presets.cfg`, and
  the release template leaves `is_debug_build()` false), so both hooks are no-ops there;
  the editor run and the web test harness still work. `"web"` must stay in the gate
  because the web export is built with the release template and the parent drives it with
  `index.html?start=...`; gating web on `is_debug_build()` alone would break that harness.
  `export_presets.cfg` was deliberately left untouched.

Verified: smoke exit 0 with no ERROR/SCRIPT lines; selftest exit 0 ending
`SELFTEST PASS (fails=0)`. Workflow not run yet (no push from this branch; it goes live
when the parent pushes/opens the PR).

## UI restyle: one type system for menu, HUD and loadout (2026-12-19)

"Change the UI so that everything looks better." No new screens - the old ones
were rebuilt on a shared look so boot menu, pause card, settings, loadout and
the in-game HUD read as one product.

- **`scripts/ui_theme.gd` (new).** Palette constants (ink / dim ink / brass /
  slate panel / hairline), four SIL OFL 1.1 fonts in `assets/fonts/` (Barlow
  Condensed SemiBold + Medium, Barlow Regular, IBM Plex Mono Medium; licence
  text beside them and credited in README), `flat()` / `card()` StyleBoxFlat
  builders, `tracked()` for letter-spaced caps, `style_label()` and
  `style_slider()`. Fonts are loaded on demand, never cached in a `static var`:
  a static resource survives tree teardown and Godot logs
  `1 resources still in use at exit` (same class of leak as the ambience fix).
- **Menus (`menu.gd`).** Titles 80 px tracked condensed caps with a brass rule;
  card headers in tracked caps with a hairline rule (`_header`); cards use the
  shared `card()` style (slate fill, hairline, soft drop shadow); buttons use
  Barlow Condensed Medium at 18 px; sliders get a 4 px slate track, brass fill
  and a brass disc grabber drawn into an `ImageTexture` per slider.
- **HUD (`hud.gd`).** Title in tracked condensed caps; the three top-left
  controls are one compact 30 px stack styled by `_hud_button()`; readouts
  (info, range, stats) in IBM Plex Mono; reports and prompts in condensed caps;
  the stats strip is right-aligned so a long FREE ROAM line grows leftwards
  instead of running under the readout panel.
- **Quit race.** The ambience-loop leak could still reappear about one run in
  five after the font work (the mixer thread drops the stopped voice on its
  next step). `_exit_tree()` now waits 80 ms after releasing the stream; 8/8
  headless quits clean.

No gameplay, ballistics or selftest changes and no new selftest assertions.
Verified: smoke exit 0 with no ERROR/SCRIPT lines; `SELFTEST PASS (fails=0)`;
web export rebuilt and checked by screenshot (boot menu, settings, loadout,
scoped HUD, free-roam HUD).
