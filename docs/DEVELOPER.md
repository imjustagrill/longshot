# Longshot Range — developer guide

Onboarding companion to `README.md` (which is a chronological pass log and
keeps growing). This file is the short "what owns what, what must not change,
how to build and verify" reference. Godot **4.8**, Web export only.

## 1. File map

| File | Lines | Owns |
|---|---:|---|
| `project.godot` | — | `rendering_method="forward_plus"` (desktop), `gl_compatibility` for web/mobile, 1280x720, `main_scene="res://main.tscn"` |
| `main.tscn` | — | One `Node3D` (`Main`) with `scripts/main.gd` attached; there are no editor-authored scenes |
| `export_presets.cfg` | — | Web preset: `thread_support=false`, `export_path="../build/longshot/index.html"`, excludes `build/*` |
| `scripts/ballistics.gd` | 55 | **Pure math**, `extends RefCounted`, all `static`, no nodes or scene tree: `accel()`, `simulate()`, `zero_angle()`, and the three frozen constants |
| `scripts/wind.gd` | 84 | **Polar wind model**, `extends RefCounted`, all `static`: speed + heading from time and downrange. `vector_at(t, range_m)`, `deck_vector(t)`, `speed_at`, `gradient_factor`, `heading_at`, `gust`, `trend_at`. Only mutable state is `static var scale` |
| `scripts/bullet.gd` | 449 | **Sub-stepped projectile**, `extends Node3D`: 240 Hz integration (`SUBSTEP = 1.0/240.0`), `max_life = 4.0` s, per-sub-step ray-cast on collision layer 1, signals `struck(result)`, `expired`, `near_miss(enemy, pos, dist)`. Also builds its procedural lathe mesh, tracer and vapor cone. Does not score or update HUD |
| `scripts/enemy.gd` | 254 | **Mission rifleman AI**, `extends Node3D`: procedural low-poly figure with HEAD/CHEST/LEGS `StaticBody3D` hit boxes tagged `zone` + `distance` + `target_root` (same contract as the steel plates). `hit(zone) -> {killed, points}`, `tick(delta, t)` (patrol, sprint to cover, peek/return fire, crouch, fall), `set_active`, `alert`, `flinch`, `go_cover` |
| `scripts/ui_theme.gd` | 118 | **Shared UI look**, `extends RefCounted`, all `static`: the UI palette (ink / brass / slate, hairline borders), the four font faces (`display()`, `ui()`, `body()`, `mono()`, all SIL OFL fonts in `assets/fonts/`), `flat()` / `card()` StyleBoxFlat builders, `tracked()` letter-spacing FontVariation, `style_label()` and `style_slider()` (brass disc grabber). No static resource cache: a static Font or Texture outlives the scene tree and trips the exit-leak check |
| `scripts/hud.gd` | 204 | **2D HUD**, `extends CanvasLayer`: scope mask shader, reticle control, readout labels (mono), session stats strip, buttons. `set_scope_active(on)` / `set_bullet_cam(on)`. Holds no game state |
| `scripts/reticle.gd` | 101 | **Reticle drawing**, `extends Control`, custom `_draw()`: mil-dot scope reticle, hip crosshair, hit-confirm ticks. `px_per_mil` is refreshed by `main.gd` each frame from the camera FOV |
| `scripts/menu.gd` | 1260 | **Front end**, `extends CanvasLayer` (layer 20, `PROCESS_MODE_ALWAYS`): boot, pause, settings, controls and result cards. Emits signals; persists settings to `user://longshot.cfg` (`wind` index 2 = STANDARD, `bullet_cam` default true) |
| `scripts/main.gd` | 2029 | **Orchestration and shared state**: preloads, all tunables and runtime state, the flat range + "Kestrel Valley" mission map, input, firing and `zero_cache`, reload/bolt animation, HUD/menu/audio wiring, the headless selftest, and thin delegating wrappers for the helper modules |
| `scripts/world.gd` | 889 | **Range/world builder** (host helper): environment, shared materials, mesh helpers, flat range, ridge, foliage cards, trees, rocks, grass |
| `scripts/mission_map.gd` | 1225 | **Mission valley builder** (host helper): height field, terrain, compound base, outposts, vegetation, grass, climb rig, range<->mission swap |
| `scripts/targets.gd` | 428 | **Targets/player rig** (host helper): steel target plates, berm colliders, player body/camera/viewmodel assembly |
| `scripts/sidearm.gd` | 238 | **Sidearm** (host helper): sidearm state, toggle/reload/fire, sidearm viewmodels |
| `scripts/session.gd` | 294 | **Menu/loadout wiring** (host helper): settings apply, loadout selection, pause/start menu flow |
| `scripts/modes.gd` | 249 | **Modes** (host helper): qualification course and overwatch mission flow |
| `scripts/audio.gd` | 119 | **Audio** (host helper): player pools, footstep surfaces, one-shot helpers |
| `scripts/viewmodel.gd` | 251 | **Rifle viewmodel** (host helper): animation, recoil impulses, bolt/scope motion, casings |
| `scripts/combat.gd` | 384 | **Combat** (host helper): bullet impact handling, damage, mission alerts, enemy shots, target FX |

Rule of thumb: physics stays in `ballistics.gd` / `wind.gd`, presentation in
`bullet.gd` / `enemy.gd` / `hud.gd` / `reticle.gd` / `menu.gd`; `main.gd` is the
only place that knows about all of them. Helper modules take a `host` reference
to `main.gd` (the same pattern as `fx.gd` and `props.gd`) and call back through
it, so `main.gd` keeps the public surface and the state. World content is built
in code — add new world content as a `_build_*` / `_setup_*` helper in
`world.gd` / `mission_map.gd`, not by introducing a `.tscn`.

## 2. Invariants — do not change without re-deriving the tables

All values below were checked in the working tree:

- `scripts/ballistics.gd`:
  - `const GRAVITY := 9.81`
  - `const DRAG_K := 0.0011` (quadratic drag `a = -k * |v_rel| * v_rel`, `v_rel = v - wind`)
  - `const MUZZLE_SPEED := 820.0`
- `scripts/main.gd`:
  - `const SCOPE_FOV := 6.2`
  - `const SCOPE_FOV_TIGHT := 4.2`
  - `const HIP_FOV := 62.0`
  - Scoped camera near plane: `cam.near = 20.0 if scoped else 0.05` (scoped means
    `cam.fov < 18.0` and the bullet camera is not current). The 20 m near plane
    exists for depth precision at 100–800 m; do not lower it.
  - `const ZERO_STEP := 100.0`, `ZERO_MIN := 100.0`, `ZERO_MAX := 800.0`,
    starting `zero_range := 200.0`.
- `scripts/wind.gd`:
  - `BASE_SPEED := 4.0` m/s along **+X** at the firing deck.
  - `Wind.vector_at(0)` / `Wind.deck_vector(0)` must be exactly `(4, 0, 0)` when
    `Wind.scale == 1.0`: `gust(0) == 0` and `heading_at(0) == 0`, so the vector
    is `Vector3(BASE_SPEED, 0, 0)`. The selftest asserts this
    (`absf(w0.x - Wind.BASE_SPEED) > 0.0001 or w0.y != 0.0 or w0.z != 0.0`).
  - The zeroing path `_zero_angle(range_m)` in `main.gd` calls
    `Ballistics.zero_angle(Ballistics.MUZZLE_SPEED, range_m)` (default wind
    `Vector3.ZERO`) and caches the result by range. The 4 m/s +X baseline is
    the wind the fixed-wind drift numbers and selftest were validated against
    (`wind +4 m/s at 200 m: drift x +0.1159 m`), so changing `DRAG_K`,
    `MUZZLE_SPEED`, `BASE_SPEED` or the `t = 0` wind breaks both the cached
    zero table and that assertion.
- `scripts/reticle.gd`:
  - `var px_per_mil := 6.65` — the hard-coded default is for 6.2 deg scope FOV
    at 720p. `main.gd` overwrites it every frame from the real FOV/aspect;
    the selftest and the README numbers refer to 6.65 px at 720p.

The wind `scale` multiplier is a settings feature, not a physics constant:
CALM 0.0 / LIGHT 0.55 / STANDARD 1.0 / GUSTY 1.65 (`menu.gd` `WIND_SCALES`).
STANDARD (1.0) must reproduce the validated ballistics; `test_mode` pins
`Wind.scale = 1.0`.

## 3. Build / verify / deploy recipe (this container)

Engine binary: `/opt/data/godot/Godot_v4.8-stable_linux.x86_64`.
Repo used for builds: `/opt/data/godot/longshot`. Export output:
`/opt/data/godot/build/longshot/`. Served copy: `/opt/data/dashboard/longshot/`
(the dashboard server on port 8765 serves `/longshot/` with
`Cache-Control: no-cache, no-store, must-revalidate`).

1. **Headless selftest** (must end `SELFTEST PASS (fails=0)`, exit code 0):

       timeout 400 /opt/data/godot/Godot_v4.8-stable_linux.x86_64 --headless \
         --path /opt/data/godot/longshot -- --selftest

   Expected tail includes the zeroing lines, `live shot`, `mission map`,
   `mission shot`, `wind model`, `selftest wind: 4.00 m/s along +X` and
   `SELFTEST PASS (fails=0)`. The Godot screen-space-AA warning under
   `--headless` is normal.

2. **Web export** (from `/opt/data/godot/longshot`, preset name is `Web`):

       timeout 400 /opt/data/godot/Godot_v4.8-stable_linux.x86_64 --headless \
         --path /opt/data/godot/longshot \
         --export-release "Web" ../build/longshot/index.html

   The preset already has `thread_support=false`; do not enable threads (the
   dashboard does not set COOP/COEP headers for a threaded build).

3. **Deploy copy to the dashboard**:

       cp /opt/data/godot/build/longshot/* /opt/data/dashboard/longshot/

4. **Hash read-back check** — confirm the served copy is byte-identical to the
   fresh export, not a stale build:

       sha256sum /opt/data/godot/build/longshot/index.pck \
                 /opt/data/dashboard/longshot/index.pck

   The two hashes must match (also worth checking `index.js` / `index.wasm`
   and the mtimes). Browsers cache the fixed filenames `index.pck`, `index.js`
   and `index.wasm`; the page URL `?v=N` query busts only the HTML, which is
   why the server also forces revalidation and why the hash check matters.

## 4. Conventions

- **`?v=` cache-buster**: each visual/gameplay pass shared with testers bumps
  the page query, e.g. `http://<host>:8765/longshot/?v=67` (latest in the
  README pass log is 67). It is a URL convention for humans, not something the
  code reads. Always increment it when telling someone to reload after a
  deploy; the server's `no-cache` headers cover the assets.
- **`?start=pad` is web-only**: in `main.gd` `_ready()`, guarded by
  `elif OS.has_feature("web")`, it reads `window.location.search` through
  `JavaScriptBridge.eval` and sets `_skip_climb = true` when the string
  contains `start=pad`, dropping straight onto the mission perch for screenshot
  and inspection passes. It is skipped in `test_mode` and unavailable on
  desktop/headless. Do not let it become a gameplay path in the selftest.
- **Mostly procedural visuals**: geometry is primitives, `ArrayMesh`/lathe
  meshes and generated shaders. The only imported art is CC0: Poly Haven
  photo textures (`assets/textures/`, used as detail over the procedural
  palette) and the Mega Weapon Pack GLB rifles (`assets/guns/`). Credit any
  new asset in README § Credits.
- **Renderers**: desktop (the ship target) runs **Forward+**; web and mobile
  use `gl_compatibility` via `rendering_method.web` / `.mobile`. Every shader
  must still compile on Compatibility so the web test harness works: no
  compute, nothing Forward+-only. Shader code that must run in the Web export
  has to be plain Godot shading language (see `bullet.gd`'s vapor cone and
  `main.gd` shader constants).
- **GDScript comments use `#`** — never `//` in a `.gd` file. `//` only appears
  *inside GLSL shader strings* (e.g. the `const ..._SHADER := """..."""` blocks
  in `main.gd`, `hud.gd`, `bullet.gd`), where `#` is invalid and broke the
  terrain shader once (it rendered white). A stray `//` outside a shader string
  is a parse error.
- **Typed-var pitfalls with `:=`**: GDScript 4 cannot infer a static type from
  a `Dictionary` / `Array` element or a `Variant`-returning call. Do not write
  `var x := dict["key"]` or `var y := arr[i]`; declare the type explicitly or
  cast: `var ed := float(cfg["dist"])`, `var rl_on := _range_ground_body.collision_layer`
  (typed property), `var pa: Vector2 = CLIMB_PATH[pi]`,
  `var r := Ballistics.simulate(...)` (result is `Dictionary`; read fields with
  `float(r["y"])`). Where inference would be `Variant`, annotate
  (`var wind := Vector3(...)`, `var hp: Vector3 = ...`) — the codebase
  consistently wraps dictionary numbers in `float(...)`/`int(...)`.
- **CC0 audio with credits**: audio lives in `assets/audio/` (7 WAVs, loaded by
  `main.gd` `_setup_audio()`). Synthesized impacts and `sniper_shot.wav` are
  generated in-repo. `bolt_cycle.wav` is *Mosin Nagant Bolt Action Cycle* by
  Zott820 (Freesound 370345, CC0) and `reload_cycle.wav` is *Bolt Action Rifle
  Reload* by AugustSandberg (Freesound 508747, CC0). Keep the attribution and
  the source URL in `README.md` (Audio section) whenever audio is added or
  replaced; only CC0 / public-domain recordings may be committed.

## 5. The headless selftest, and adding an assertion

`main.gd` enters test mode when `--selftest` is in `OS.get_cmdline_user_args()`
(`test_mode = "--selftest" in OS.get_cmdline_user_args()` in `_ready()`). In
test mode the menu and audio are skipped, `bullet_cam = false`,
`Wind.scale = 1.0`, and `_run_selftest()` is called deferred. It is an async
function that prints each measured value, increments a local `fails` counter
on every violated expectation, and ends with:

    print("SELFTEST %s (fails=%d)" % ["PASS" if fails == 0 else "FAIL", fails])
    get_tree().quit(0 if fails == 0 else 1)

Coverage, in order:

- **Zero solver** at 100 / 300 / 600 m: `|y@range| <= 0.02 m`; a 300 m zero
  fired at 600 m must be at least 0.5 m low; a 4 m/s +X wind at 200 m must
  drift right (`x > 0`, measured +0.1159 m).
- **Live physics shot** at the 200 m plate: aims from the camera, calls
  `fire()`, waits 0.9 s, then checks `last_hit["zone"] == "CHEST"` and
  `distance == 200 ± 1 m`.
- **Mission map**: perch/eye heights, flat valley floor at y = 0, mountain
  mass present, each hostile on the floor, 38-sample sightline clearance
  ≥ 1.0 m, and the `_set_mission_map(true/false)` collision-layer/visibility/
  player-y swap round-trip.
- **Mission flow**: starts in `climb` at the rear trailhead, route length/
  rise/slope limits, arrival flips to `overwatch`, four hostiles spawned,
  a 380 m chest shot scores a wound, blood FX appears, near-pass and near-land
  detection set flinch/alert, cover sprint reaches `(-12.5, -379.15)` in
  ≤ 2.2 s, the cover peek fires (cooldown ≥ 2.5 s, muzzle flash FX) and the
  hostile drops back.
- **Wind model**: `t = 0` deck vector exactly `(4, 0, 0)`; 80 s of deck speed
  stays in range (`w_min >= 1.5`, swing ≥ 1.9 m/s, step ≤ 0.15 m/s per 0.1 s);
  crosswind and head/tail components both reach both signs; 800 m gradient
  is at least ×1.3; final live wind equals `(BASE_SPEED, 0, 0)`.

To add an assertion:

1. Add it inside `_run_selftest()` **before** the final `print("SELFTEST ...")`,
   in the section it belongs to (or a new section with a `# --- Name ---`
   comment and a `print` line for the numbers).
2. Follow the existing pattern exactly — never `assert()` (a debug-only
   breakpoint that does not run in release exports and stops before the
   summary):

       print("feature: value %.2f" % v)
       if absf(v - EXPECTED) > TOL:
           print("SELFTEST FAIL: feature changed")
           fails += 1

3. Use tolerances, not equality, for floats; use `float(dict.get("key", 0.0))`
   for dictionary reads (see §4).
4. If the check needs the scene to settle, `await get_tree().physics_frame`
   and/or `await get_tree().process_frame`; for a timed shot use
   `await get_tree().create_timer(t).timeout`, and restore any state you
   mutated (`Wind.scale`, `wind`, `zero_range`, `reset_range(false)`).
5. Run the headless selftest command from §3 (with `timeout 400`) and confirm
   `SELFTEST PASS (fails=0)` and exit code 0.

## 6. Related references

- `README.md` — chronological pass log, measured numbers and the full setting /
  mission / audio descriptions.
- `scripts/ballistics.gd`, `scripts/wind.gd` — the only physics files; keep
  them headless-testable (no `Node`, no `scene_tree`).
