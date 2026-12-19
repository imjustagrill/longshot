# Longshot Range (working title)

First-person 3D sniper range in **Godot 4.8**. Every shot is a simulated
projectile, not a hitscan.

## Screenshots

![Longshot Range — free practice range](docs/screenshots/range.png)
![Kestrel Valley — sniper mission perch](docs/screenshots/valley.png)
![Wind and ballistics HUD](docs/screenshots/hud.png)

More captures in [docs/screenshots/](docs/screenshots/).

**Latest test build:** [v0.9.6-win-test](https://github.com/imjustagrill/longshot/releases/tag/v0.9.6-win-test) (Windows .exe, Dec 2026) — see [Project status](#project-status) for what's done and what's open.

New contributors: see [docs/DEVELOPER.md](docs/DEVELOPER.md) for the file map, frozen invariants, and the build/verify/deploy recipe.

## Table of Contents

- [Screenshots](#screenshots)
- [Project status](#project-status)
- [Play](#play)
- [Controls](#controls)
- [Ballistics model](#ballistics-model)
- [Targets and impact damage](#targets-and-impact-damage)
- [Loadout: rifles, ammunition and suppressor](#loadout-rifles-ammunition-and-suppressor)
- [Project layout](#project-layout)
- [Headless self-test (verified with Godot 4.8)](#headless-self-test-verified-with-godot-48)
- [Web export](#web-export)
- [Windows Desktop export](#windows-desktop-export)
- [Credits](#credits)
- [Development log](docs/DEVLOG.md) - chronological pass notes moved out of this README

The dated, append-only pass notes (menu, qualification course, sniper mission,
mission map, blood, cover and return fire, infiltration, free practice,
visuals, audio, HUD details, compound, valley shading, foliage and wind) now
live in [docs/DEVLOG.md](docs/DEVLOG.md).

## Project status

The ship target is a **Windows .exe for Steam**. The web build is only a test
harness. Latest pre-release: **v0.9.6-win-test** (2026-12-18).

Recently done:

- Windows export with the Forward+ renderer (`v0.9.2-win-test` onward)
- Graphics pass: Poly Haven photo textures, triplanar rock/building/trunk shading (`v0.9.4`)
- Trees and grass rebuilt, dirt-impact puff capped to real size (`v0.9.5`)
- Main menu cleanup, full LOADOUT screen with 3D rifle preview, reworked vapor cone (`v0.9.6`)

Open issues ([full list](https://github.com/imjustagrill/longshot/issues)):

- [#1](https://github.com/imjustagrill/longshot/issues/1) Windows build — exports and ships as test builds; still needs a confirmed run on the target PC (mouse capture, Esc, shaders)
- [#3](https://github.com/imjustagrill/longshot/issues/3) Measure frame rate on real hardware (denser foliage since v0.9.5)
- [#4](https://github.com/imjustagrill/longshot/issues/4) Audio mix has never been checked by ear
- [#5](https://github.com/imjustagrill/longshot/issues/5) Graphics polish backlog (Kestrel viewmodel/hands, buildings, scope glass)
- [#7](https://github.com/imjustagrill/longshot/issues/7) Ship-build checklist — in-game credits screen still missing
- [#2](https://github.com/imjustagrill/longshot/issues/2) Self-test gaps (kept small on purpose)
- [#8](https://github.com/imjustagrill/longshot/issues/8) CI: run the self-test on every push
- [#9](https://github.com/imjustagrill/longshot/issues/9) Split `main.gd` (~4.2k lines) into modules
- [#13](https://github.com/imjustagrill/longshot/issues/13) Content backlog: more missions and drills

## Play

**Windows:** download `longshot.exe` from the
[latest release](https://github.com/imjustagrill/longshot/releases). It is
unsigned, so SmartScreen will warn: click *More info → Run anyway*. Needs a
DirectX 12 / Vulkan capable GPU.

**Web test harness:** the exported web build is served from the dashboard
server at `http://<host>:8765/longshot/` (and through the Cloudflare tunnel).
It uses the simpler Compatibility renderer, so it looks worse than the .exe.

**Kestrel Valley (the sniper mission) is open world.** The **KESTREL VALLEY**
entry on the boot menu drops you on the perch above the valley: snipe from the
lip or walk off the spur and down into the valley (the whole 1 km x 1.5 km map
is walkable, with a jog on `Shift`). Ten hostiles hold four sites: the
compound (4), a ridge listening post east of the walls with a timber shelter,
signal mast and sandbag emplacements (2), a farm west of the walls with a
barn, silo, wind pump and paddock fence (2), and a roadblock on the approach
track north-west of the compound with a closed boom, guard booth, container
strongpoint, truck and jeep (2). There is no forced climb and no objectives
rail - the HUD strip tracks the distance to the nearest site as you move.

**Sidearms.** Every loadout carries a sidearm, drawn in the field with `F` and
holstered again with `F`: a **1911 .45** (8-round magazine, fast 0.15 s cycle,
253 m/s, 24 spare rounds) or a **REVOLVER .357** (6 rounds, slow 0.42 s hammer,
400 m/s, 18 spare, power 2 so body hits drop a hostile). Both are flat-sighted
short-range weapons: right mouse brings the iron sights up to the middle of the
screen (a mild 50 degree view, not the rifle scope), the wheel does nothing,
there is no bullet-follow camera, and every shot is a full unsuppressed report.
The sidearm keeps its own magazine and spare pool; `R` reloads it, the HUD `GUN`
/ `SCOPE` / `AMMO` lines switch to it, and the out-of-ammo end condition only
fires when the rifle is dry *and* the sidearm is down to nothing.

## Controls

| Input | Action |
| --- | --- |
| Click canvas | Capture the mouse |
| `W A S D` | Walk (you can leave the firing deck, and in Kestrel Valley walk the whole map) |
| Arrow keys / mouse | Look |
| Right mouse (hold) | Scope in (FOV 62 hip -> the selected scope's field) |
| `Q` / `E` | Step the scope 8x / 12x / 16x (also picked in the loadout screen) |
| Left mouse / `Space` | Fire |
| `Shift` (hold) | Steady the scope sway |
| `Shift` (hold, Kestrel Valley) | Jog (5.4 m/s) while not scoped, so it never fights the steady hold |
| Mouse wheel | Zero the scope: 100, 200, ..., 2400 m (rounds that cannot reach report OUT OF REACH) |
| `R` | Reload (current magazine: 5 rounds, 10 on the JACKAL 6.5) |
| `1` – `5` | Select rifle: Kestrel, Badger, Bruin, Jackal, Trapper |
| `F` (Kestrel Valley / range) | Draw or holster the sidearm (1911 .45 or REVOLVER .357) |
| Right mouse (hold, sidearm out) | Iron sights: pull the pistol to centre, FOV 50 |
| `C` / `X` | Cycle ammunition (MATCH / SUBSONIC / HOLLOW POINT) / toggle the suppressor |
| `B`, or the **BULLET FOLLOW** button | Toggle bullet-follow slow motion (click the button when the mouse is free; `B` works while captured) |
| `Esc` / **PAUSE / MENU** | Pause menu (also releases the scope and the mouse) |
| `T` | Reset targets, magazine and tally |

## Ballistics model

`scripts/ballistics.gd` (shared by the live round, the zero solver and the test):

- muzzle speed **820 m/s**
- gravity **9.81 m/s²**
- quadratic drag **a = -k * |v_rel| * v_rel**, `k = 0.0011 1/m`, with
  `v_rel = v - wind` (so wind both drifts and decelerates the round)
- **dynamic wind** from `scripts/wind.gd`: base **+4.0 m/s along +X**, a slow
  gust (2.2 .. 5.8 m/s on the deck) and a gradient that adds up to +55% wind
  at 800 m. The HUD and windsocks read the same model the round feels. Wind is
  snapshotted at firing, so the round keeps the wind it was fired into.

`scripts/bullet.gd` integrates with 240 Hz sub-steps for up to 4 s of flight and
ray-casts the segment travelled each sub-step against layer 1 (ground + targets),
so the round cannot tunnel through a target. Visually the round is a
lathe-built bullet drawn ~16x real size (0.50 m) so it reads in the follow
camera: boat-tail base, cylindrical bearing surface, pointed spitzer ogive
with an exposed grey lead tip, two dark cannelure/crimp bands, and concentric
rings plus a centre dimple on the base cap. In the hip view a short tapered,
translucent tracer trail sits behind it. The follow camera rides 1.0 m behind
and 1.35 m to the right of the round, giving a ~54 degree side view of the
projectile in 0.3x slow motion. The scope zero is solved by
bisection (`Ballistics.zero_angle`): the launch direction is the camera forward
rotated up by the angle that crosses the line of sight at the selected zero
range. Beyond that range, hold over with the reticle's vertical mil dots
(12 mil below centre, 5 mil each side; the mil spacing scales with the
scope's field, so the holdover is the same in mils at 8x, 12x and 16x). Field
of view follows the scope convention (a 36 degree apparent field at the
eyepiece): 8x = 4.7 deg, 12x = 3.1 deg, 16x = 2.3 deg vertical.
An 800 m shot zeroed at 200 m needs 9.81 mil; a 2000 m .308 shot zeroed at
200 m would need ~114 mil (a 228 m drop), so long shots are meant to be
dialled on the zero wheel: a 2000 m zero is 6.7 deg up, 9.0 s of flight,
~96 m/s arrival.

## Loadout: rifles, ammunition and suppressor

`scripts/loadout.gd` holds the `GUNS` and `AMMOS` tables shared by `main.gd`,
`menu.gd` and `selftest.gd`. The **KESTREL .308 + MATCH** default keeps the
frozen 820 m/s muzzle speed and `k = 0.0011` drag above, so the approved
zero/drop/drift table stays reproducible.

| Rifle | Muzzle | Magazine | Notes |
| --- | --- | --- | --- |
| KESTREL .308 | 820 m/s | 5 | bolt-action baseline, procedural viewmodel |
| BADGER .243 | 940 m/s | 4 | bolt-action, flattest trajectory |
| BRUIN .50 | 850 m/s | 3 | anti-materiel, power 2: body hits kill outright |
| JACKAL 6.5 | 800 m/s | 10 | semi-auto (0.38 s cycle) |
| TRAPPER .30 | 720 m/s | 6 | classic, most drop and wind drift |

Each rifle also sets its own drag coefficient (0.0010–0.0013), bolt cycle
(1.15 / 1.05 / 1.60 / 0.38 / 1.10 s), magazine count and reload choreography
(`mag`, `top` clip, `break` hinge, `quick` swap, `tube`), and bullet mass
(3.9–42 g); the Badger, Bruin, Jackal and Trapper use third-party GLB models
in `assets/guns/` (3dassets.dev Mega Weapon Pack, CC0 1.0 — see Credits), fitted
by `scripts/gun_skin.gd`.

Ammunition:

| Ammo | Muzzle speed | Drag | Power | Notes |
| --- | --- | --- | --- | --- |
| MATCH | gun muzzle x1.0 | x1.0 | 1 | baseline load |
| SUBSONIC | fixed 320 m/s on every rifle | x1.8 | 1 | muffled report, no sonic crack |
| HOLLOW POINT | gun muzzle x0.92 | x1.5 | +1 | Bruin .50 + HP is the only one-shot body loadout |

Power resolves to `max(1, gun power + ammo power - 1)`. The **SUPPRESSOR**
(`X`) fits a can on the muzzle, hides the muzzle flash and swaps the shot for
the muffled `assets/audio/shot_suppressed.wav`; it does not change ballistics.
Subsonic rounds use the muffled report with or without the can. Keys `1`–`5`
pick a rifle, `C` cycles ammunition, `X` toggles the suppressor. The **LOADOUT** screen
(main menu or pause menu) does the same with a rotating 3D preview of the
rifle, stat bars and ammo descriptions; the choice persists in
`user://longshot.cfg`. The HUD shows it on the `GUN` info line.

`Loadout.SIDEARMS` holds the two sidearms (id, muzzle speed, drag, magazine,
cycle, reload, power, bullet mass, spare rounds, note) and `SIDE_AMMO` the
single BALL load they fire; the picker sits under the rifle list in the LOADOUT
screen and persists as `sidearm` in `user://longshot.cfg`.

## Targets and impact damage

The range runs fourteen lanes (`100 ply, 200 popper, 300 armor, 400 ply,
500 popper, 600 concrete, 700 armor, 800 concrete, 1000 ply, 1200 popper,
1500 armor, 1800 ply, 2000 popper, 2200 concrete`); lanes past 800 m stand
taller boards (up to 2x at 2 km) and alternate sides of the lane. Four target kinds differ
in mass, thickness, armour and what a bullet does to them:

| Kind | Mass | Thickness | Response |
| --- | --- | --- | --- |
| Plywood | 5 kg | 60 mm | penetrated; bullet leaves with `exp(-path_m × 4.0)` speed |
| Steel popper | 9 kg | 40 mm (3 mm steel) | penetrated by normal loads, loses speed fast |
| Armor plate | 40 kg | 140 mm | holds; light loads leave a blind crater; needs the Bruin / HOLLOW POINT to topple (2200 N·m) |
| Concrete | 55 kg | 160 mm | holds; heavier topple threshold (3500 N·m) and deeper blind crater |

Impacts are **real geometry, not decals** (`scripts/pierce.gd`): every plate,
ring and backing plate is a subdivided mesh. A hit clips the grid cells against
the signed distance of an irregular hole outline (four harmonics stretched
along the bullet's travel direction, plus tapered radial cracks on wood), so
the edge is a smooth curve at any zoom; the backing plate is cut 1.5× wider so
the opening reads as see-through. The exposed thickness is rebuilt as a tube
ribbon through the plate along the same outline (four ribbed layers on
plywood, flared on the exit face), blind craters get a closed floor and a
raised torn lip, and tapered splinter prisms are bent out of the rim. Each hit
accumulates as its own hole on the plate, and the hole radius scales with
`cube_root(bullet mass)` and impact speed, so a subsonic round cuts a tighter
hole than a full-power load of the same rifle.

Hits also spawn distance-scaled impact FX (`scripts/fx.gd`): CPUParticles3D
bursts shaped by surface — tan dust plus dirt clods on soil, grey dust and chips
on rock/concrete, dust and splinters on wood, and a bright spark burst with a
brief flash light on steel — all web-safe (Compatibility renderer, no decals).
A predicted-impact ring sits at the aim point (`scripts/predict.gd`) and
fragmentation is physics-based (`scripts/fragments.gd`).

## Project layout

    project.godot
    main.tscn
    export_presets.cfg        Web (preset.0) and Windows Desktop (preset.1) presets
    assets/audio/             shot/impact WAVs + real bolt/reload clips
    assets/guns/              CC0 GLB rifles for Badger, Bruin, Jackal, Trapper
    scripts/main.gd           state, input, firing, slow-mo, reset + thin host-bound wrappers
    scripts/world.gd          range/valley construction: materials, meshes, range, foliage
    scripts/mission_map.gd    mission terrain, base, outposts, vegetation, climb rig, map swap
    scripts/targets.gd        steel target plates, berm colliders, player rig
    scripts/sidearm.gd        sidearm state, actions, sidearm viewmodels
    scripts/session.gd        menu wiring, settings/loadout apply, pause flow
    scripts/modes.gd          qualification course + overwatch mission flow
    scripts/audio.gd          audio players, footsteps, one-shot helpers
    scripts/viewmodel.gd      rifle viewmodel animation, recoil, casings
    scripts/combat.gd         bullet impacts, damage, mission alerts, enemy shots
    scripts/ballistics.gd     drag/gravity model + zero solver
    scripts/wind.gd           time + downrange dynamic wind model
    scripts/bullet.gd         simulated round + bullet mesh/trail + refraction vapor cone + ray-cast sub-steps
    scripts/predict.gd        shared look-ahead used by the impact marker and hit-only slow-mo
    scripts/pierce.gd         mesh-carving impact damage (hole outlines, torn walls, splinters)
    scripts/fragments.gd      physics-based bullet/plate fragmentation shards
    scripts/loadout.gd        rifle and ammunition tables shared by main, menu and selftest
    scripts/gun_skin.gd       fits the GLB rifles onto the first-person viewmodel
    scripts/menu.gd           title, pause, settings, controls and LOADOUT screens
    scripts/enemy.gd          Kestrel Valley mission enemies
    scripts/fx.gd             muzzle smoke, impact dust, distance-scaled effect helpers
    scripts/ui_theme.gd       shared UI palette, fonts and stylebox helpers
    scripts/hud.gd            scope shader mask, readouts, stats strip, buttons
    scripts/reticle.gd        mil-dot scope reticle + hip crosshair + hit-confirm ticks
    scripts/shaders.gd        procedural shader sources (scope, terrain, weather, foliage)
    scripts/selftest.gd       headless assertions (run with `-- --selftest`)
    docs/DEVLOG.md            dated pass notes
    docs/DEVELOPER.md         architecture, invariants, build/verify recipe
    docs/BUILD_CHECKLIST.md   ship-build checklist

## Headless self-test (verified with Godot 4.8)

    /opt/data/godot/Godot_v4.8-stable_linux.x86_64 --headless \
      --path /opt/data/godot/longshot -- --selftest

Current output (2026-12-18, after the impact-damage pass):

    zero 100 m: pitch 0.000790 rad  y@range -0.0000 m  tof 0.129 s
    zero 300 m: pitch 0.002766 rad  y@range -0.0000 m  tof 0.434 s
    zero 600 m: pitch 0.007160 rad  y@range 0.0000 m  tof 1.037 s
    zero 300 m at 600 m: y -2.636 m (must be below line of sight)
    wind +4 m/s at 200 m: drift x +0.1159 m, tof 0.273 s
    live shot: CHEST  |  200 m  |  TOF 0.28 s  |  DROP 34 cm  |  DRIFT +12 cm  |  657 m/s  |  PASSED THROUGH
    wind model: t=0 deck 4.000 m/s, deck range 2.99..5.04 m/s, max step/0.1s 0.028, 800 m gain x1.55, cross -3.66..+4.17, head -4.09..+4.58
    selftest settings: sens_scale 1.00 steps [0.5, 0.75, 1.0, 1.5], volume 100% 0.00 dB, 60% -4.44 dB, 30% -10.46 dB, 0% -80.00 dB, fullscreen_allowed false
    selftest loadout: 5 guns, 3 ammo | kestrel 820 m/s drag 0.0011 | subsonic 320 m/s drag 0.0020 | 400 m tof full 0.61 s, sub 1.91 s | power bruin+hp 3
    selftest loadout: mag counts [5, 4, 3, 10, 6] | reload anims ["mag", "top", "break", "quick", "tube"]
    selftest loadout: subsonic 800 m zero 153.868 mil, round-trip miss -0.0 cm
    selftest fragments: steel 9.7 g 12 shards, mass 5.3350 g (of 5.3350 g) | .50 26 shards
    selftest targets: 4 kinds, masses [5.0, 9.0, 40.0, 55.0] | ply exits 688 m/s, popper exits 580 m/s
    selftest damage: through-hole cut 1 part(s) | plate tris 16452 -> 15552, core true
    SELFTEST PASS (fails=0)

## Web export

    Godot_v4.8-stable_linux.x86_64 --headless --path /opt/data/godot/longshot \
      --export-release "Web" ../build/longshot/index.html

Copy `../build/longshot/*` into the dashboard's `longshot/` folder to serve it.

## Windows Desktop export

`export_presets.cfg` has a `Windows Desktop` preset (`preset.1`, x86_64,
embedded `.pck`, single `.exe` for Steam) next to the Web preset (`preset.0`).
Godot 4.8 Windows export templates are installed, and every `vX-win-test`
release is built this way:

    Godot_v4.8-stable_linux.x86_64 --headless --path /opt/data/godot/longshot \
      --export-release "Windows Desktop" ../build/longshot/longshot.exe

Renderer: `project.godot` uses **Forward+** on desktop and
**Compatibility** for web and mobile (`rendering_method.web` /
`.mobile`). The build machine has no GPU, so desktop visuals, mouse
capture/Esc, audio and frame rate are only confirmed by running the .exe on
Windows (issues #1, #3, #4).

## Credits

### Audio

| Asset | Source | Author | Licence |
| --- | --- | --- | --- |
| `bolt_cycle.wav` — *Mosin Nagant Bolt Action Cycle* | <https://freesound.org/people/Zott820/sounds/370345/> (Freesound 370345) | Zott820 | CC0 / public domain |
| `reload_cycle.wav` — *Bolt Action Rifle Reload* | <https://freesound.org/people/AugustSandberg/sounds/508747/> (Freesound 508747) | AugustSandberg | CC0 / public domain |
| `shot_1911.wav` — single shot cut from *kimber 1911 shooting.mp3* | <https://freesound.org/people/cheesepuff/sounds/112073/> (Freesound 112073) | cheesepuff | CC0 / public domain |
| `shot_revolver.wav` — single shot cut from *357 Magnum Revolver Gunshot* | <https://freesound.org/people/Shark_Anthony/sounds/683186/> (Freesound 683186) | Shark_Anthony | CC0 / public domain |
| `reload_1911.wav` — magazine drop and slide close cut from *Browning Hi-Power handgun being reloaded while empty* | <https://freesound.org/people/ser%C3%B8ut%C5%8Dnin--depriv%C9%99d/sounds/674569/> (Freesound 674569) | serøutōnin--deprivə'd | CC0 / public domain |
| `reload_revolver.wav` — *Clean Revolver Reload* (prop revolver) | <https://freesound.org/people/Dredile/sounds/177863/> (Freesound 177863) | Dredile | CC0 / public domain |
| `amb_valley.wav` — 90 s seamless loop cut from *Springtime birdsong with soft wind ambiance* | <https://freesound.org/people/rubindaniel/sounds/847380/> (Freesound 847380) | rubindaniel | CC0 / public domain |
| `step_dirt_1.wav`, `step_dirt_2.wav`, `step_dirt_3.wav` — three single boot steps cut from *Hiking Boot Footsteps on Grass* | <https://freesound.org/people/Fission9/sounds/521587/> (Freesound 521587) | Fission9 | CC0 / public domain |
| `step_rock_1.wav`, `step_rock_2.wav`, `step_rock_3.wav` — three single boot steps cut from *Hiking Boot Footsteps on Gravel* | <https://freesound.org/people/Fission9/sounds/521588/> (Freesound 521588) | Fission9 | CC0 / public domain |

### Fonts

The UI (HUD, boot menu, settings, loadout) uses four static fonts from
<https://github.com/google/fonts>, all **SIL Open Font License 1.1** (the
licence text ships beside them in `assets/fonts/OFL-*.txt`):

| File | Family | Use |
| --- | --- | --- |
| `BarlowCondensed-SemiBold.ttf` | Barlow Condensed | titles, card headers |
| `BarlowCondensed-Medium.ttf` | Barlow Condensed | buttons, reports |
| `Barlow-Regular.ttf` | Barlow | body prose |
| `IBMPlexMono-Medium.ttf` | IBM Plex Mono | live readouts (range, wind, stats) |

### Gun models

The Badger, Bruin, Jackal and Trapper viewmodels are four GLB models
(`wood_sniper.glb`, `anti_materiel.glb`, `dmr_semi_auto.glb`, `wood_stock.glb`)
from the **Mega Weapon Pack** on <https://3dassets.dev/packs/mega-weapon-pack>
(asset ids 33450, 33453, 33331, 33322); the two loadout-screen sidearms
(`pistol_1911.glb`, `revolver_357.glb`, the pack's *Target Pistol* and
*Magnum Revolver*, ids 33291 and 33297) come from the same pack. Both were
re-saved with `@gltf-transform/cli dequantize` because the download ships
`KHR_mesh_quantization`, which Godot 4.8's glTF importer rejects. The pack is
released **CC0 1.0 Universal**
(<https://3dassets.dev/license>: "every asset here is released under CC0 1.0
Universal... No payment, permission request or attribution is required"),
retrieved 2026-12-18. The asset metadata marks them as AI-generated, so a
Steam AI-content disclosure applies. The Kestrel .308 keeps its procedural
viewmodel. The suppressed shot sound `shot_suppressed.wav` is derived from the
existing `sniper_shot.wav` recording above.

### Skybox

The sky is a real 360-degree HDR sky dome: `assets/sky/citrus_orchard_4k.hdr`,
*Citrus Orchard (Pure Sky)* 4096 x 2048 from **Poly Haven**
(<https://polyhaven.com/a/citrus_orchard_puresky>), photography Dimitrios
Savva, processing Jarod Guest, **CC0 1.0 Universal** (retrieved 2026-12-18).
`Shaders.SKY_SHADER` samples the equirectangular panorama by eye direction and
`main.gd` yaw-rotates it so the photographed sun sits on the DirectionalLight.
It replaces the earlier procedural noise-cloud sky, which read as overlapping
2D cloud layers rather than a skybox.

Both recordings are used under CC0 / public domain; CC0 does not require
attribution legally, but credit is given here and is required in a shipped
game's credits screen. All other audio (`sniper_shot.wav` and the four
`impact_*.wav` files) is synthesized in-repo with stdlib Python and has no
third-party source (see the Audio sections above).

The game also needs these credits in a shipped credits screen — the in-game
credits UI is not built yet (issue #7).

- Textures: Poly Haven (CC0) — leafy_grass, rocky_trail, rock_face_03, snow_02, concrete_wall_003, corrugated_iron_02, gravelly_sand, asphalt_02, fine_grained_wood.

- Textures: Poly Haven pine_bark (CC0) for tree trunks.
