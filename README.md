# Longshot Range (working title)

First-person 3D sniper range in **Godot 4.8**. Every shot is a simulated
projectile, not a hitscan.

## Screenshots

![Longshot Range — free practice range](docs/screenshots/range.png)
![Kestrel Valley — sniper mission perch](docs/screenshots/valley.png)
![Wind and ballistics HUD](docs/screenshots/hud.png)

More captures in [docs/screenshots/](docs/screenshots/).

New contributors: see [docs/DEVELOPER.md](docs/DEVELOPER.md) for the file map, frozen invariants, and the build/verify/deploy recipe.

## Table of Contents

- [Screenshots](#screenshots)
- [Play (web build)](#play-web-build)
- [Controls](#controls)
- [Ballistics model](#ballistics-model)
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

## Play (web build)

Open the exported build from the dashboard server:

    http://<host>:8765/longshot/

The same path is available through the existing Cloudflare tunnel.

## Controls

| Input | Action |
| --- | --- |
| Click canvas | Capture the mouse |
| `W A S D` | Walk (you can leave the firing deck) |
| Arrow keys / mouse | Look |
| Right mouse (hold) | Scope in (FOV 62 hip -> 6.2 wide scope) |
| `Q` / `E` | Scope zoom wide (6.2 deg) / tight (4.2 deg) |
| Left mouse / `Space` | Fire |
| `Shift` (hold) | Steady the scope sway |
| `Shift` (hold, climb phase) | Run up the rear flank (5.4 m/s) |
| Mouse wheel | Zero the scope: 100, 200, ..., 800 m |
| `R` | Reload (current magazine: 5 rounds, 10 on the JACKAL 6.5) |
| `1` – `5` | Select rifle: Kestrel, Badger, Bruin, Jackal, Trapper |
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
(1 mil = 6.65 px at 6.2 deg / 720p; 12 mil below centre, 5 mil each side).
An 800 m shot zeroed at 200 m needs 9.81 mil, so the 12 mil of holdover covers
every zero setting.

## Loadout: rifles, ammunition and suppressor

`scripts/loadout.gd` holds the `GUNS` and `AMMOS` tables shared by `main.gd`,
`menu.gd` and `selftest.gd`. The **KESTREL .308 + MATCH** default keeps the
frozen 820 m/s muzzle speed and `k = 0.0011` drag above, so the approved
zero/drop/drift table stays reproducible.

| Rifle | Muzzle | Magazine | Notes |
| --- | --- | --- | --- |
| KESTREL .308 | 820 m/s | 5 | bolt-action baseline, procedural viewmodel |
| BADGER .243 | 940 m/s | 5 | bolt-action, flattest trajectory |
| BRUIN .50 | 850 m/s | 5 | anti-materiel, power 2: body hits kill outright |
| JACKAL 6.5 | 800 m/s | 10 | semi-auto (0.38 s cycle) |
| TRAPPER .30 | 720 m/s | 5 | classic, most drop and wind drift |

Each rifle also sets its own drag coefficient (0.0010–0.0013), bolt cycle and
reload time; the Badger, Bruin, Jackal and Trapper use third-party GLB models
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
pick a rifle, `C` cycles ammunition, `X` toggles the suppressor; the boot
screen's LOADOUT strip does the same and the choice persists in
`user://longshot.cfg`. The HUD shows it on the `GUN` info line.

## Project layout

    project.godot
    main.tscn
    export_presets.cfg        Web export preset (no threads)
    assets/audio/             shot/impact WAVs + real bolt/reload clipshot / bolt / impact WAVs
    scripts/main.gd           world, player, range, input, firing, slow-mo, reset, self-test
    scripts/ballistics.gd     drag/gravity model + zero solver
    scripts/wind.gd           time + downrange dynamic wind model
    scripts/bullet.gd         simulated round + bullet mesh/trail + vapor cone + ray-cast sub-steps
    scripts/hud.gd            scope shader mask, readouts, stats strip, buttons
    scripts/reticle.gd        mil-dot scope reticle + hip crosshair + hit-confirm ticks

## Headless self-test (verified with Godot 4.8)

    /opt/data/godot/Godot_v4.8-stable_linux.x86_64 --headless \
      --path /opt/data/godot/longshot -- --selftest

Current output (2026-12-17, after Round 3):

    zero 100 m: pitch 0.000793 rad  y@range 0.0004 m  tof 0.129 s
    zero 300 m: pitch 0.002771 rad  y@range 0.0015 m  tof 0.434 s
    zero 600 m: pitch 0.007169 rad  y@range 0.0054 m  tof 1.037 s
    zero 300 m at 600 m: y -2.633 m (must be below line of sight)
    wind +4 m/s at 200 m: drift x +0.1159 m, tof 0.273 s
    live shot: CHEST | 200 m | TOF 0.28 s | DROP 35 cm | DRIFT +12 cm | 655 m/s
    wind model: t=0 deck 4.000 m/s, deck range 2.20..5.76 m/s, max step/0.1s 0.089, 800 m gain x1.55
    SELFTEST PASS (fails=0)

## Web export

    Godot_v4.8-stable_linux.x86_64 --headless --path /opt/data/godot/longshot \
      --export-release "Web" ../build/longshot/index.html

Copy `../build/longshot/*` into the dashboard's `longshot/` folder to serve it.

## Windows Desktop export (issue #1, 2026-12-18)

`export_presets.cfg` now carries a `Windows Desktop` preset (`preset.1`) next to
the Web preset (`preset.0`, unchanged). It targets `Windows Desktop`,
`binary_format/architecture="x86_64"`, embeds the `.pck`
(`binary_format/embed_pck=true`, single `.exe` for Steam), exports all
resources except `build/*`, writes to `../build/longshot/longshot.exe`, and keeps
the project's `gl_compatibility` renderer.

    Godot_v4.8-stable_linux.x86_64 --headless --path /opt/data/godot/longshot \
      --export-release "Windows Desktop" ../build/longshot/longshot.exe

**Template status:** Godot 4.8 Windows export templates are NOT installed in
this container. `~/.local/share/godot/export_templates/4.8.stable/` contains
only the `web_*` zips (`version.txt` = `4.8.stable`); `windows_debug_x86_64.exe`
and `windows_release_x86_64.exe` are absent, so the preset loads and validates
but the export stops with "No export template found at the expected path".
Installing the 4.8.stable Windows templates (or pointing the preset's
`custom_template/debug|release` at them) is all that is needed to build.

**Unverified until a template and a Windows desktop run it:** shader
compilation on the native compatibility renderer outside WebGL, mouse capture
and Esc handling on desktop (the Web path relies on pointer-lock loss), the
audio mix (no listening pass), frame rate on the RTX 4070 Ti target machine, and
confirmation that `JavaScriptBridge` / `OS.has_feature("web")` harness code is
inert in the desktop build (it is gated on `OS.has_feature("web")` and is
expected to be skipped). The Web preset still exports cleanly and the headless
`--selftest` still passes after this change.

## Credits

### Audio

| Asset | Source | Author | Licence |
| --- | --- | --- | --- |
| `bolt_cycle.wav` — *Mosin Nagant Bolt Action Cycle* | <https://freesound.org/people/Zott820/sounds/370345/> (Freesound 370345) | Zott820 | CC0 / public domain |
| `reload_cycle.wav` — *Bolt Action Rifle Reload* | <https://freesound.org/people/AugustSandberg/sounds/508747/> (Freesound 508747) | AugustSandberg | CC0 / public domain |

### Gun models

The Badger, Bruin, Jackal and Trapper viewmodels are four GLB models
(`wood_sniper.glb`, `anti_materiel.glb`, `dmr_semi_auto.glb`, `wood_stock.glb`)
from the **Mega Weapon Pack** on <https://3dassets.dev/packs/mega-weapon-pack>
(asset ids 33450, 33453, 33331, 33322), released **CC0 1.0 Universal**
(<https://3dassets.dev/license>: "every asset here is released under CC0 1.0
Universal... No payment, permission request or attribution is required"),
retrieved 2026-12-18. The asset metadata marks them as AI-generated, so a
Steam AI-content disclosure applies. The Kestrel .308 keeps its procedural
viewmodel. The suppressed shot sound `shot_suppressed.wav` is derived from the
existing `sniper_shot.wav` recording above.

Both recordings are used under CC0 / public domain; CC0 does not require
attribution legally, but credit is given here and is required in a shipped
game's credits screen. All other audio (`sniper_shot.wav` and the four
`impact_*.wav` files) is synthesized in-repo with stdlib Python and has no
third-party source (see the Audio sections above).

The game also needs these credits in a shipped credits screen — the in-game
credits UI is not built yet.
