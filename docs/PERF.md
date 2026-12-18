# Foliage performance audit (issue #3)

Issue #3 asks for frame rate on real hardware after the denser foliage in
v0.9.5. **This audit cannot answer "what FPS does it run at"**: the build
machine has no GPU and `--headless` uses Godot's dummy renderer, which neither
compiles the spatial shaders nor rasterises anything. What it can do is count
exactly what the scene submits, so the Windows run on the RTX 4070 Ti starts
from known numbers. Shader compile/runtime behaviour on the GPU and the actual
frame time are still unverified here.

## How the numbers were obtained

A throwaway `SceneTree` script (not committed) instantiated `res://main.tscn`
headless, waited two frames and walked `RangeWorld` and `MissionWorld`:
every `MeshInstance3D` had its `ArrayMesh` surfaces summed
(`ARRAY_VERTEX.size()`, `ARRAY_INDEX.size() / 3`) across **all** surfaces, and
the two `MultiMeshInstance3D` grass nodes were counted as
`mesh verts x instance_count`. Tree roots were identified by their leaf-card
child (732 verts conifer, 480 verts broadleaf). Counts below are measured;
per-tree/per-tuft splits agree with the constants in `scripts/main.gd`
(`_make_tuft_mesh`, `_leaf_card_mesh`, `_add_tree`) and are given as formulas
so they can be re-checked.

## What is drawn

### Trees (and scrub — scrub uses the broadleaf builder at smaller scale)

| | Range | Mission (Kestrel Valley) |
| --- | ---: | ---: |
| Conifers | 120 | 270 |
| Broadleaf (trees + bushes/scrub) | 74 (30 trees + 44 bushes) | 228 (28 valley trees + 200 scrub) |
| Tree roots total | 194 | 498 |
| Tree `MeshInstance3D` draws | 1,922 | 5,124 |
| — of which leaf-card draws | 194 | 498 |
| — of which core (trunk/cone/limb/clump) draws | 1,728 | 4,626 |
| Tree vertices | 847,320 | 2,412,000 |
| Tree triangles | 282,440 | 804,000 |
| Leaf-card vertices | 123,360 | 307,080 |
| Leaf-card triangles | 41,120 | 102,360 |

Mission mix comes from `_build_mission_vegetation`: 170 valley trees at 82 %
conifer (142/28), 70 + 130 broadleaf scrub, 36 young conifers, and 92 of 120
attempted valley-wall/rear conifers (the rest skipped by the height gate);
measured total 270/228. Range: 150 trees (`i % 5` gives 120/30) + 44 broadleaf
bushes = 120/74.

Per tree, from `_add_tree` and `_leaf_card_mesh`:

| | Conifer | Broadleaf |
| --- | ---: | ---: |
| Draw calls (MeshInstance3D) | 8 | 13 |
| Core draws | 7 (trunk + 6 cone skirts) | 12 (trunk + 3 limbs + 8 clumps) |
| Cards per crown | 122 (6 tiers x [8 shingle + 12 sprays] + 2 leader) | 80 |
| Card quads / triangles | 122 quads, 244 tris | 80 quads, 160 tris |
| Leaf-card verts | 732 | 480 |
| Core verts / tris | 1,260 / 420 | 7,740 / 2,580 |
| Total verts / tris | 1,992 / 664 | 8,220 / 2,740 |

### Grass

`_make_tuft_mesh` now makes **20 curved blades** per tuft (the "14 blades"
figures in older notes refer to the pre-v0.9.5 mesh): 3 segments, 2+2+1
triangles per blade, no sharing = 5 tris / 15 verts per blade, so
**100 tris / 300 verts per tuft**. One draw call per field via MultiMesh.

| | Range (`_build_grass_tufts`) | Mission (`_build_mission_grass`) |
| --- | ---: | ---: |
| Tufts (instances) | 16,000 | 15,000 |
| Blades | 320,000 | 300,000 |
| Vertices | 4,800,000 | 4,500,000 |
| Triangles | 1,600,000 | 1,500,000 |
| Draw calls | 1 | 1 |

Grass is the largest vertex load and the cheapest in draws; both fields set
`cast_shadow = OFF`.

### Everything else in each world

| | Range | Mission |
| --- | ---: | ---: |
| Non-foliage `MeshInstance3D` (targets, signs, rocks, base, terrain, props) | 309 | 2,523 |
| Their vertices / triangles | 59,142 / 19,714 | 1,212,630 / 421,224 |
| Unique material overrides in the world | 109 | 71 |

The 38 foliage `ShaderMaterial`s (36 leaf-card variants from
`_leaf_card_mats` + 2 grass materials) are shared by all cards/tufts, but each
`MeshInstance3D` is still a separate draw; sharing a material does not merge
them.

## Per-frame budget (camera looking at the valley/base)

These are colour-pass submissions if the whole world is in view. Both worlds
exist in the tree, but only the active one is visible.

| | Range | Mission |
| --- | ---: | ---: |
| Draw calls (all `MeshInstance3D` + grass) | 2,232 | 7,648 |
| Vertex shader invocations | 5,706,462 | 8,124,630 |
| Triangles | 1,902,154 | 2,725,224 |
| Leaf cards as share of tree draws | 10 % | 10 % |
| Grass as share of vertices | 84 % | 55 % |

**Shadow pass is extra and is the part most likely to bite.** Leaf cards and
grass are excluded from shadows, but every tree core mesh casts:
1,728 / 4,626 shadow-caster draws. `sun` in `main.gd` uses
`SHADOW_PARALLEL_4_SPLITS` with `directional_shadow_max_distance = 690.0`, so a
caster is drawn again in each cascade whose depth range and frustum include
it (up to 4x for trees inside 690 m; mission wall trees beyond that fall out
of the shadow frustum). The shadow map is 8192 with soft-shadow filter quality
3 (`project.godot`), and desktop also has 4x MSAA
(`anti_aliasing/quality/msaa_3d=2`) plus FXAA. The likely limit on a 4070 Ti
at 1280x720 canvas is **draw-call/CPU submission and shadow cascades**, not
the 8 M grass vertices or the 4070 Ti's fill rate.

## Wind sway cost (this change)

`GRASS_SHADER` and `LEAF_CARD_SHADER` add ~2 `sin` calls and a few vector
ops per vertex: about 4.8 M grass + 0.3 M card vertex invocations in the
mission, 0 extra draws, 0 CPU work per instance, and 38 shared materials whose
two uniforms (`wind_t`, `wind_strength`) are set from `_process` (76
`set_shader_parameter` calls/frame — noise). Shaders use only `MODEL_MATRIX`,
`VERTEX`, `UV`, `COLOR`, `TIME` (fallback) and ordinary samplers/maths, so
they are Compatibility-safe (no compute, screen textures or Forward+ features).
Grass roots are pinned (`vh * vh = 0` at `y = 0`) and card sway is weighted to
zero at the trunk base, so the wind cannot lift either off its anchor.

## Verify on the Windows RTX 4070 Ti

The build machine cannot measure this, so run these on the target PC and
write the numbers down next to this file.

**What to record**

1. Run the editor (or the .exe) at the shipping 1280x720 window (stretch
   `canvas_items`) — note the actual window/monitor resolution if maximised.
2. Godot editor, **Debugger > Monitors**: FPS, Time/Process, Time/Physics,
   Time/Render, Rendering > Total Draw Calls in Frame, Total Primitives in
   Frame, Video Memory. **Debugger > Profiler** for one 10 s capture on the
   mission perch: main-thread process time vs render time.
3. External confirmation: NVIDIA overlay or MSI Afterburner (FPS, GPU
   utilisation, GPU memory), Task Manager (GPU, CPU single-core). `--print-fps`
   from a console is a quick fallback for the exported build.
4. Scenes: main menu idle / range standing on the mat / mission on the perch
   / mission after walking down into the grass / scoped at 12x. Also look at
   the sky (draw + shadow culling should drop everything) and turn to face the
   valley (worst case). Record FPS and draw calls for each.
5. Expected: menu and range should be far above 60; mission perch is the
   test. If mission draws are ~7.6 k colour + several thousand shadow draws
   and frame time is CPU-bound (render thread/process high, GPU low), the
   fixes are draw-count reductions below, not shader math.

**If it is slow — toggles in priority order** (all one-line, all in
`scripts/main.gd` unless noted)

1. **Tree core draw merging** (largest structural win, not done here):
   build trunk + cone skirts (or trunk + limbs + clumps) into one `ArrayMesh`
   per tree with one surface per material; 8/13 draws -> ~2-3 per tree,
   cutting 5,124 mission tree core draws to ~1.5 k. Touches `_add_tree` and
   `_leaf_card_mesh` consumers; placement RNG must stay untouched.
2. **Shadow cost:** `project.godot` `directional_shadow/size=8192` -> `4096`;
   `sun.directional_shadow_mode = SHADOW_PARALLEL_4_SPLITS` -> `2_SPLITS`
   (or `directional_shadow_max_distance` 690 -> 350) in `_setup_environment()`.
   Halves the shadow resolution and/or the cascades that re-draw 4,626 tree
   cores. Compare draw calls in Monitors before/after.
3. **MSAA:** `project.godot` `msaa_3d=2` (4x) -> `1` or `0` (FXAA stays).
4. **Grass load:** `_build_grass_tufts` `count := 16000` -> `8000` and
   `_build_mission_grass` `count := 15000` -> `7500`; or split each field into
   2-3 MultiMesh blocks by z with `visibility_range_end` so rear tufts cull
   (one block currently spans the whole field, so a single `visibility_range`
   would pop the lot). Halves the 4.5-4.8 M grass vertices.
5. **Tree counts:** mission valley ring `while placed < 170` -> `100`; scrub
   loops `70` / `130` -> `45` / `80`; range `for i in 150` -> `100`. Keep the
   RNG draws for skipped trees if sightline selftests must stay stable.
6. **Card density:** `_leaf_card_mesh` conifer 12 sprays per tier -> 8,
   broadleaf `80` -> `48`. Low priority: cards are 10 % of tree draws and
   13 % of tree vertices; they are the cheapest visual cut.
7. **Wind itself** is not a suspected cost; if vertex load shows up, the
   second `sin` in each shader is the first thing to drop, not the sway.

If FPS is fine (expected on a 4070 Ti at 720p), close issue #3 with the
recorded numbers for the five scenes above; if not, start at item 1 and
re-run the same five scenes.
