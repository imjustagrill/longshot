# Ship-build checklist (Windows / Steam)

Practical pre-release checklist for the Windows `.exe` that ships on Steam.
Run it on a clean `main` checkout at `/opt/data/godot/longshot`; tick every box
and note the build tag/date next to the PR or release. Commands assume:

    G=/opt/data/godot/Godot_v4.8-stable_linux.x86_64
    R=/opt/data/godot/longshot
    B=/opt/data/godot/build/longshot

Web is a **test harness only** (Compatibility renderer); the Windows export
(Forward+, single `.exe`, embedded `.pck`) is the ship target.

## 1. Selftest and CI

- [ ] **CI selftest is green** on the release commit: `.github/workflows/selftest.yml`
      runs on push/PR on `ubuntu-latest`, downloads the Godot version from the
      single `GODOT_VERSION` env var (asset pattern
      `Godot_v<version>_linux.x86_64.zip` from `godotengine/godot` releases;
      `4.8-stable` verified public), runs `--headless --path . -- --selftest`,
      fails unless the log contains `SELFTEST PASS (fails=0)`, and uploads
      `selftest-log`. Check the workflow artifact from the release commit.
- [ ] **Local headless selftest passes** (exit 0, ends `SELFTEST PASS (fails=0)`):

      timeout 390 $G --headless --path $R -- --selftest

- [ ] **Local smoke is clean** (exit 0, no `ERROR`/`SCRIPT` lines):

      timeout 90 $G --headless --path $R --quit

## 2. Dev-harness guard (strip `?start=` / `--selftest` from release)

The dev hooks live in `scripts/main.gd` behind `_is_dev_harness()`:
`OS.has_feature("editor") or OS.is_debug_build() or OS.has_feature("web")`.

- [ ] **Windows release ignores both hooks.** The Windows preset has no
      `editor`/`web` feature and release export templates set
      `is_debug_build() == false`, so `--selftest` and `?start=x,z,yaw,pitch`
      are both no-ops there. Do **not** add `editor`, `web` or `debug` to the
      Windows preset's `custom_features`; confirm `grep custom_features
      export_presets.cfg` shows `custom_features=""` for both presets.
- [ ] **Verify on the built exe** (Windows): run `longshot.exe -- --selftest`;
      it must boot the normal menu and print no `SELFTEST` lines. A `?start=`
      in a desktop shortcut must not teleport (the query parser is inside the
      `OS.has_feature("web")` branch).
- [ ] **Web harness still works** (the parent tests with
      `index.html?start=x,z,yaw,pitch`): the Web export is built with the
      release template, so the guard deliberately keeps `"web"` allowed.
      Do not gate the web path on `OS.is_debug_build()` alone — it is false in
      the exported web build and would break the `?start=` harness.
- [ ] **No `?v=` cache-buster in shipped files.** `?v=N` is only a human URL
      convention for the dashboard server; the exported `index.html` and the
      game must not read or embed it.
- [ ] No leftover debug strings in the export/code (`--selftest`, `?start=`,
      `?v=`, `TODO`, `FIXME`, scratch paths) — grep the repo and export output;
      `?start=`/`--selftest` may exist in source only behind the guard.

## 3. Exports (both presets)

From `$R`, presets in `export_presets.cfg` are `Web` (`preset.0`) and
`Windows Desktop` (`preset.1`, x86_64, `embed_pck=true`, excludes `build/*`).

- [ ] **Web export** (test harness): `timeout 400 $G --headless --path $R
      --export-release "Web" ../build/longshot/index.html` — produces
      `index.html`, `index.js`, `index.wasm`, `index.pck` (GL Compatibility;
      `thread_support=false`, keep it off; do not enable COOP/COEP).
- [ ] **Windows export**: `timeout 400 $G --headless --path $R
      --export-release "Windows Desktop" ../build/longshot/longshot.exe` —
      single self-contained `.exe` with the `.pck` embedded.

## 4. Verify the Windows build

- [ ] **Exe size and format sanity:** `ls -lh $B/longshot.exe` and `file
      $B/longshot.exe`. The last build (`v0.9.6-win-test`) was ~224 MB
      (Forward+ data + assets + embedded pck). A sudden drop (e.g. < 50 MB) or
      unexpected growth means assets/templates are missing or duplicated.
- [ ] **Launch on the target Windows PC** (unsigned → SmartScreen: *More info
      → Run anyway*): main menu appears, no console wrapper/editor; free range,
      qualification course and Kestrel Valley mission load; mouse capture and
      `Esc` work; scope, bullet-follow camera, reload/sidearm and audio after
      the first click work; window resize and fullscreen toggle behave
      (issues #1, #3, #4 are the real-hardware checks).
- [ ] **`-- --selftest` and `?start=` do nothing on the exe** (see section 2).
- [ ] **Version/tag in the build matches** the release being cut.

## 5. Web test harness deploy (parent's job)

- [ ] Copy the fresh export to the dashboard copy (do not hand-edit files in
      the dashboard, and do not edit `/opt/data/godot/build`):

      cp /opt/data/godot/build/longshot/* /opt/data/dashboard/longshot/

- [ ] Confirm the served copy is the fresh export (hashes match, not stale):

      sha256sum $B/index.pck /opt/data/dashboard/longshot/index.pck
      sha256sum $B/index.js /opt/data/dashboard/longshot/index.js

- [ ] Load `http://<host>:8765/longshot/` over HTTP(S): menu appears, range and
      mission play, audio starts after first click, and the `?start=` shortcut
      still places the player on the valley/mission page (`index.html?start=...`).

## 6. Credits, licences and Steam disclosure

- [ ] **README § Credits covers every third-party asset** (all CC0, see
      `README.md`):
  - Audio (Freesound, CC0): `bolt_cycle.wav` (Zott820 370345),
    `reload_cycle.wav` (AugustSandberg 508747), `shot_1911.wav` (cheesepuff
    112073), `shot_revolver.wav` (Shark_Anthony 683186), `reload_1911.wav`
    (serøutōnin--deprivə'd 674569), `reload_revolver.wav` (Dredile 177863);
    `sniper_shot.wav` and the `impact_*.wav` files are synthesized in-repo.
  - Gun models: six GLBs from the **Mega Weapon Pack** (3dassets.dev, CC0 1.0;
    ids 33450, 33453, 33331, 33322, 33291, 33297), re-saved with
    `@gltf-transform/cli dequantize` to drop `KHR_mesh_quantization`.
  - Skybox: Poly Haven *Citrus Orchard (Pure Sky)* HDR, Dimitrios Savva /
    Jarod Guest, CC0.
  - Textures: Poly Haven CC0 set listed in README § Credits (leafy_grass,
    rocky_trail, rock_face_03, snow_02, concrete_wall_003,
    corrugated_iron_02, gravelly_sand, asphalt_02, fine_grained_wood,
    pine_bark).
  Add any new asset to README § Credits before shipping.
- [ ] **In-game credits screen exists and names those credits** (README notes
      it is still missing — issue #7; do not ship publicly without it).
- [ ] **`LICENSE` file is final and consistent.** The current file is the
      default proprietary notice ("not yet licensed…") and its third-party
      audio paragraph lists only the two old recordings — decide the final
      licence and update the file so its third-party note matches README §
      Credits (six audio clips, weapon models, textures, sky).
- [ ] **Steam AI-content disclosure is set** (Steamworks → Store Page →
      AI-generated content disclosure): mark **Yes — pre-generated AI content**
      for the Mega Weapon Pack GLBs (asset metadata marks them AI-generated);
      no live-generated AI content at runtime. Record the same in the release
      notes/store copy.

## 7. Version bump, release notes, publish

- [ ] **Version bump:** choose the next prerelease tag after `v0.9.6-win-test`
      (naming `vX.Y-win-test`), update README "Latest test build" link and
      Project status/Recently done, update `scripts/menu.gd`'s footer label
      (`LONGSHOT RANGE · EARLY TEST BUILD`, line ~260) if the build is no
      longer an early test build, and add a `docs/DEVLOG.md` section for the
      pass. `project.godot` has no `application/config/version`; if one is
      added, bump it here too.
- [ ] **Release notes** drafted from the new DEVLOG section: what changed,
      known issues (#1, #3, #4), unsigned-exe SmartScreen note, AI-content
      disclosure, CC0 credits summary.
- [ ] **GitHub release** published as a prerelease named `vX.Y-win-test` with
      `longshot.exe` attached (parent's job; subagents never push or call `gh`).

## 8. Content / copy audit

- [ ] Title/menu copy ("Longshot Range" / "LONGSHOT") and all boot/pause/result
      text proofread, no placeholder text, footer accurate for the build.
- [ ] CONTROLS panel in `scripts/menu.gd` matches the bindings in
      `scripts/main.gd` (`W A S D`, Mouse/Arrows, Right mouse, Left
      mouse/Space, Q/E, Mouse wheel, R, T, B, F, Shift, Esc) including mission
      climb/sprint keys and the sidearm toggle (`F`).
- [ ] README play instructions match the shipped build (Windows download link,
      web test harness URL, controls summary, range vs qualification course vs
      Kestrel Valley mission, how to run the selftest).
