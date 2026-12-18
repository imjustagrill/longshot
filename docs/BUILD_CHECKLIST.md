# Ship-build checklist

Run through this list before tagging a public build. Tick every box and note
the build/date next to the PR or release.

## Test harness and debug hooks

- [ ] **Selftest disabled in release.** `scripts/main.gd` only honours
      `--selftest` when `OS.has_feature("editor")` or `OS.is_debug_build()`.
      Confirm by running the release/exported executable with `-- --selftest`:
      it must boot the normal menu and print no `selftest ...` lines.
- [ ] **Selftest still passes in the editor binary.** Run from the repo:
      `timeout 400 /opt/data/godot/Godot_v4.8-stable_linux.x86_64 --headless --path . -- --selftest`
      and confirm it ends with `SELFTEST PASS` and exit code 0.
- [ ] **No `?start=pad` hook on desktop.** The web query-string shortcut is in
      the `elif OS.has_feature("web"):` branch of `_ready()` in `scripts/main.gd`
      (it also sits behind `JavaScriptBridge.eval`). Confirm the desktop build
      ignores `?start=pad`; on web it should still drop straight onto the perch.
- [ ] **No `?v=` cache-buster in shipped HTML/links.** `?v=N` only belongs in
      the deploy/cache-busting tooling, not in the exported `index.html` or
      in-game references (search the export output for `?v=`).
- [ ] Grep the export output / project for leftover debug strings
      (`--selftest`, `start=pad`, `?v=`, `TODO`, `FIXME`, scratch paths).

## Exports

- [ ] **Web export** builds with the GL Compatibility renderer, loads in a
      browser (HTTP(S), not `file://`), menu appears, range and mission
      playable, audio starts after first click, `?start=pad` works on the
      mission page.
- [ ] **Windows export** builds, launches without the console/editor, menu,
      range, mission, audio and bullet-follow camera all work, window resizes
      cleanly, no `--selftest` / `?start=pad` hooks active.

## Content and copy audit

- [ ] **Audio credits screen/line present.** The boot menu footer carries the
      CC0 attribution line: `Audio (CC0, Freesound): Zott820 — bolt cycle ·
      AugustSandberg — reload`. Confirm it renders unclipped at 1280x720 (and
      if a full credits screen is added later, it names both recordings and
      their Freesound URLs; see README.md § Audio).
- [ ] **Title / menu copy review.** Working title "Longshot Range" /
      "LONGSHOT" and all boot/pause/result copy read correctly, no placeholder
      text, spelling checked, "GODOT 4.8 WEB BUILD" footer is accurate for the
      build being shipped.
- [ ] **Controls text.** The CONTROLS panel in `scripts/menu.gd` matches the
      bindings in `scripts/main.gd` (`W A S D`, Mouse/Arrows, Right mouse,
      Left mouse/Space, Q/E, Mouse wheel, R, T, B, Shift, Esc) and covers the
      mission climb/sprint keys.
- [ ] **README play instructions.** README.md describes how to play: which
      build/URL to open, controls summary, range vs qualification course vs
      sniper mission, and how to run the selftest from the editor binary.
