extends Node3D

## LONGSHOT — a first-person 3D sniper range whose bullets are simulated, not
## hitscan. One round = gravity + quadratic drag (relative to wind), sub-stepped
## at 240 Hz and ray-cast between sub-steps. Scope zeroing solves the launch
## elevation needed to cross the line of sight at the selected range.

const BulletScript := preload("res://scripts/bullet.gd")
const Ballistics := preload("res://scripts/ballistics.gd")
const HudScript := preload("res://scripts/hud.gd")
const Wind := preload("res://scripts/wind.gd")
const MenuScript := preload("res://scripts/menu.gd")
const EnemyScript := preload("res://scripts/enemy.gd")
const Shaders := preload("res://scripts/shaders.gd")
const Fx := preload("res://scripts/fx.gd")
const Fragments := preload("res://scripts/fragments.gd")
const Lookahead := preload("res://scripts/predict.gd")
const Pierce := preload("res://scripts/pierce.gd")
const Selftest := preload("res://scripts/selftest.gd")
const Loadout := preload("res://scripts/loadout.gd")
const GunSkin := preload("res://scripts/gun_skin.gd")
const Props := preload("res://scripts/props.gd")
const SettingsScript := preload("res://scripts/settings.gd")


# Long-range lanes (2026-12-18): six more boards out to 2200 m. A .308 in
# MATCH still arrives at 2000 m (~9 s flight, ~100 m/s); a .50 at 2200 m.
const TARGET_DISTS := [100.0, 200.0, 300.0, 400.0, 500.0, 600.0, 700.0, 800.0, 1000.0, 1200.0, 1500.0, 1800.0, 2000.0, 2200.0]
# Lateral offsets so nearer silhouettes never sit exactly on a farther target's
# line of sight from the firing point (the old straight lane blocked 200 m at 100 m).
const TARGET_X := {
	100.0: 6.0, 200.0: -6.0, 300.0: 4.0, 400.0: -4.0,
	500.0: 2.5, 600.0: -2.5, 700.0: 5.5, 800.0: -5.5,
	# Far lanes alternate wider so no near silhouette sits in a far line of
	# sight from the deck (x=0); 1000/1200 clear the +-8.15 m sign boards.
	1000.0: 10.5, 1200.0: -10.5, 1500.0: 6.5, 1800.0: -6.5, 2000.0: 4.0, 2200.0: -4.0,
}
# Each lane now carries a different target: mass (kg) sets how fast it topples
# and how much energy it takes to knock down, thick (m) is what the round has
# to cross, and the pen_* fields let thin targets be shot through (speed falls
# by exp(-path_m * pen_k), a round below pen_min m/s lodges). Heavy armour and
# concrete only go over when a heavy round lands with more than `topple` J.
const TARGET_KINDS := {
	100.0: "ply", 200.0: "popper", 300.0: "armor", 400.0: "ply",
	500.0: "popper", 600.0: "concrete", 700.0: "armor", 800.0: "concrete",
	1000.0: "ply", 1200.0: "popper", 1500.0: "armor",
	1800.0: "ply", 2000.0: "popper", 2200.0: "concrete",
}
const TARGET_KIND_DEFS := {
	"ply": {"label": "PLYWOOD", "mass": 5.0, "thick": 0.060, "penetrable": true, "pen_mm": 25.0, "pen_k": 4.0, "pen_min": 70.0, "surface": "wood", "topple": 0.0, "color": Color(0.42, 0.31, 0.18), "rough": 0.86, "metal": 0.0},
	"popper": {"label": "STEEL POPPER", "mass": 9.0, "thick": 0.040, "penetrable": true, "pen_mm": 3.0, "pen_k": 90.0, "pen_min": 70.0, "surface": "steel", "topple": 0.0, "color": Color(0.24, 0.29, 0.24), "rough": 0.55, "metal": 0.55},
	"armor": {"label": "ARMOR PLATE", "mass": 40.0, "thick": 0.140, "penetrable": false, "pen_mm": 20.0, "pen_k": 0.0, "pen_min": 9999.0, "surface": "steel", "topple": 2200.0, "color": Color(0.075, 0.085, 0.095), "rough": 0.58, "metal": 0.75},
	"concrete": {"label": "CONCRETE", "mass": 55.0, "thick": 0.160, "penetrable": false, "pen_mm": 80.0, "pen_k": 0.0, "pen_min": 9999.0, "surface": "rock", "topple": 3500.0, "color": Color(0.42, 0.41, 0.38), "rough": 0.95, "metal": 0.0},
}
# 62 deg instead of 75: at 75 the 100 m silhouette was only 10 px tall at
# 720p and the opening frame read as empty grass and sky.
const HIP_FOV := 62.0
# No fixed scope FOV any more: the field of view comes from the chosen
# scope's magnification (Loadout.SCOPES) via _scope_fov().
const BOLT_TIME := 1.15
# 2.0 s gives the magazine drop, off-screen reach, fresh-mag lift and seat
# beat room to read in first person (was 1.0 s, which was too quick to see).
const RELOAD_TIME := 2.0
const BOLT_TRAVEL := 0.108
const BOLT_BASE := Vector3(0.0, -0.085, 0.095)
const VM_BASE := Vector3(0.20, -0.135, -0.55)
# Sidearm viewmodel: hip pose bottom-right, iron sights pose centred, and the
# mild zoom the sights give while RMB is held (no glass, so not the scope FOV).
const SIDE_BASE := Vector3(0.155, -0.168, -0.400)
const SIDE_AIM_BASE := Vector3(0.0, -0.052, -0.300)
const SIDE_AIM_FOV := 50.0
const MAG_BASE := Vector3(0.0, -0.168, 0.025)
const MAG_SIZE := 5
const ZERO_STEP := 100.0
const ZERO_MIN := 100.0
const ZERO_MAX := 2400.0
const SLOWMO_SCALE := 0.3
const BASE_SENS := 0.0022
const TARGET_Y := 1.25

var test_mode := false
var player: CharacterBody3D
var cam: Camera3D
var viewmodel: Node3D
var bolt_root: Node3D
var mag_root: Node3D
var hand_r_root: Node3D
var flash_root: Node3D
var flash_light: OmniLight3D
var casings: Array = []
var fragments: Array = []
# Reactive props (props.gd) and the range-only colliders (trees, rocks, props)
# that _set_mission_map turns off when the mountain map is up.
var props: Array = []
var _range_solids: Array = []
var sfx_ricochet: AudioStreamPlayer
var sfx_glass: AudioStreamPlayer
var _recoil_age := -1.0
var _flash_t := 0.0
var _eject_done := true
var _bolt_wait_cam := false
var _bullet_cam_delay_until := 0
var hud
var menu
var targets: Array[Node3D] = []
var moving_target: Node3D = null
var bullet_cam_node: Camera3D
var active_bullet = null
var bullet_cam_hold_until := 0
var projectiles: Array = []
var flags: Array[Node3D] = []
# Procedural leaf-card foliage: generated textures and tinted materials, cached
# so the range and mission trees share one 128x128 atlas each.
var _leaf_card_tex: Dictionary = {}
var _leaf_card_mats: Dictionary = {}
var _leaf_card_shader: Shader = null
# Foliage wind materials (range/mission grass, all leaf-card variants):
# _process updates wind_t and wind_strength on every one each frame.
var _foliage_mats: Array = []

var wind := Vector3(Wind.BASE_SPEED, 0.0, 0.0)
var _wind_time := 0.0
var zero_range := 200.0
var ammo := MAG_SIZE
# Active loadout (see loadout.gd). Defaults reproduce the frozen baseline.
var gun_index := 0
var ammo_index := 0
var supp_on := false
var gun_def: Dictionary = {}
var ammo_def: Dictionary = {}
var gun_mag := MAG_SIZE
var gun_bolt_time := BOLT_TIME
var gun_reload_time := RELOAD_TIME
var gun_anim := "mag"
var gun_power := 1
var gun_speed := 820.0
var gun_drag := 0.0011
var gun_muzzle := Vector3(0.0, -0.082, -1.20)
var gun_skin: Node3D
var suppressor: Node3D
var mat_supp: Material
var bolt_timer := 0.0
var reload_timer := 0.0
# Sidearm state: a second small weapon on F with its own magazine, spare pool
# and timers, so drawing it never disturbs a bolt cycle or the mission round
# budget. shot_* snapshot the firing weapon for the delayed impact callbacks.
var side_index := 0
var side_def: Dictionary = {}
var side_mag := 8
var side_ammo := 8
var side_reserve := 0
var side_speed := 253.0
var side_drag := 0.0042
var side_power := 1
var side_muzzle := Vector3(0.0, 0.030, -0.180)
var side_timer := 0.0
var side_reloading := false
var side_reload_n := 0
var side_out := false
var side_aim := 0.0
var side_anim_t := 0.0
var side_kick_time := 0.16
var shot_power := 1
var shot_mass := 0.0097
var shot_frag := 1.0
var side_vm: Node3D
var side_model_1911: Node3D
var side_model_rev: Node3D
var side_slide: Node3D
var side_cyl: Node3D
# Rest pose + travel of the GLB's named slide/cylinder parts: the 1911 GLB
# slide sits at its own local offset, so reset returns it there, not origin.
var side_slide_rest := Vector3.ZERO
var side_slide_dir := Vector3.ZERO
var side_cyl_rest := Vector3.ZERO
var side_flash: Node3D
var side_flash_light: OmniLight3D
var reload_pending := false
var sway_t := 0.0
var aiming := false
var bullet_cam := true
# Hit-only slow-motion: the chase camera (and its 0.3x time scale) is only
# armed when the shot is predicted to strike a plate or a soldier.
var hit_cam := true
var _impact_tick := 0
# Mouse look multiplier from the Settings panel (0.5x/0.75x/1x/1.5x). BASE_SENS
# itself is frozen; this starts at 1.0 so the selftest baseline is unchanged.
var sens_scale := 1.0
var scope_index := 1
var _was_captured := false
var _bolt_sfx_done := false
var sfx_shot: AudioStreamPlayer
var sfx_supp: AudioStreamPlayer
var sfx_enemy_shot: AudioStreamPlayer
var sfx_bolt: AudioStreamPlayer
var sfx_reload: AudioStreamPlayer
var sfx_impact_steel: AudioStreamPlayer
var sfx_impact_dirt: AudioStreamPlayer
var sfx_impact_wood: AudioStreamPlayer
var sfx_impact_rock: AudioStreamPlayer
# Sidearm recordings (Freesound CC0, see README Credits): one shot clip per
# gun plus one reload clip each, so the 1911 and the .357 never share a sound.
var sfx_side_1911: AudioStreamPlayer
var sfx_side_rev: AudioStreamPlayer
var sfx_reload_1911: AudioStreamPlayer
var sfx_reload_rev: AudioStreamPlayer
# Valley ambience + footsteps (issue #6): one looping bed and two banks of
# single boot steps picked by the floor collider's "surface" meta.
var sfx_amb: AudioStreamPlayer
var sfx_step: AudioStreamPlayer
var _step_dirt: Array = []
var _step_rock: Array = []
var _step_accum := 1.2
var _step_idx := 0
# Start looking a touch to the right so the 100 m lane is in frame on load.
var yaw := -0.0593
var pitch := -0.0045  # start with the 100 m aiming disc, not its head, on the crosshair
var last_report := "RANGE HOT  |  100 to 2200 m"
var last_hit: Dictionary = {}
var zero_cache: Dictionary = {}
var _hud_tick := 0.0
var _time := 0.0
# Short-lived impact puffs/sparks; dictionaries so a whole volley can age and
# fade independently without a particle shader (Web gl_compatibility path).
var impact_fx: Array = []

# Free-practice session tally shown in the top strip (no timer, no limit).
var shots_fired := 0
var shots_hit := 0
var last_hit_summary := ""

# ---- Qualification course -------------------------------------------------
# Opt-in mode selected from the boot menu: five rounds, one plate at a time
# at 200 to 600 m, no clock. Free practice is untouched. Scoring is the same
# head/chest/legs zone split the reticle already reports; the card at the end
# is the only place the score is shown, so free practice stays score-free.
const COURSE_DISTS := [200.0, 300.0, 400.0, 500.0, 600.0]
const COURSE_POINTS := {"HEAD": 100, "CHEST": 60, "LEGS": 30}
const COURSE_NEXT_DELAY := 1.3
var course_active := false
var course_index := 0
var course_score := 0
var course_hits := 0
var course_rows: Array = []
var course_targets: Array[Node3D] = []
var _course_wait := 0.0
var _course_shot_pending := false
var _course_done := false

# Sniper mission "OVERWATCH": four hostiles at 420-680 m, two of them walking
# a lane, fifteen rounds in total (five in the magazine, ten spare). A head
# hit kills outright; a body hit wounds (second body hit kills). Every hit
# makes the survivors crouch and quicken for five seconds. Out of rounds with
# a hostile still standing is a failed mission. Free practice and the
# qualification course are untouched.
# Patrol speeds were cut from 0.55/0.45/0.70 m/s after a probe measured the
# lead a 500-680 m hostile covers during its 0.8-1.3 s flight (~0.45-0.9 m,
# a full body width): 0.34/0.28/0.42 m/s keeps the lead needed at ~0.25-0.5 m.
# "cover" is the point just behind each hostile's blast wall (MISSION_WALLS):
# a hostile that hears a crack or sees a buddy go down sprints there (3-5 m,
# to the right of its mark), crouches out of sight, and peeks up to return fire.
const MISSION_ENEMIES := [
# "cover2" (2026-12-18 AI rewrite): a second emplacement 4 m to the LEFT of
# the mark, so a hostile in combat can relocate across ~7.5 m of open ground.
	{"dist": 380.0, "x": -16.0, "span": 0.0, "speed": 0.0, "phase": 0.0, "cover": Vector3(-12.5, 0.0, -379.15), "cover2": Vector3(-20.0, 0.0, -379.15)},
	{"dist": 455.0, "x": 18.0, "span": 3.6, "speed": 0.30, "phase": 0.4, "cover": Vector3(21.5, 0.0, -454.15), "cover2": Vector3(14.0, 0.0, -454.15)},
	{"dist": 540.0, "x": -26.0, "span": 3.2, "speed": 0.26, "phase": 1.9, "cover": Vector3(-22.5, 0.0, -539.15), "cover2": Vector3(-30.0, 0.0, -539.15)},
	{"dist": 625.0, "x": 14.0, "span": 4.0, "speed": 0.34, "phase": 3.1, "cover": Vector3(17.5, 0.0, -624.15), "cover2": Vector3(10.0, 0.0, -624.15)},
	# Stage 1 outposts (2026-12-18): the valley is three sites, not one compound.
	# Ridge listening post east of the walls (x 205, z -300): two hostiles, one
	# walking the shelter front, one standing to the right.
	{"dist": 300.0, "x": 205.0, "span": 2.6, "speed": 0.30, "phase": 0.9, "cover": Vector3(208.6, 0.0, -299.15), "cover2": Vector3(201.4, 0.0, -299.15)},
	{"dist": 306.0, "x": 213.5, "span": 0.0, "speed": 0.0, "phase": 0.0, "cover": Vector3(217.1, 0.0, -305.15), "cover2": Vector3(209.9, 0.0, -305.15)},
	# Farm west of the walls (x -212, z -610): one walking the yard, one static.
	{"dist": 610.0, "x": -212.0, "span": 3.0, "speed": 0.28, "phase": 2.2, "cover": Vector3(-208.4, 0.0, -609.15), "cover2": Vector3(-215.6, 0.0, -609.15)},
	{"dist": 618.0, "x": -220.5, "span": 0.0, "speed": 0.0, "phase": 0.0, "cover": Vector3(-216.9, 0.0, -617.15), "cover2": Vector3(-224.1, 0.0, -617.15)},
	# Third outpost (2026-12-18): the roadblock on the approach track, north-west
	# of the compound (-140, -244). One hostile walks the boom, one holds the
	# container end. z is -dist here, so the marks sit on z -244.
	{"dist": 244.0, "x": -143.0, "span": 2.6, "speed": 0.26, "phase": 1.2, "cover": Vector3(-139.5, 0.0, -243.15), "cover2": Vector3(-147.0, 0.0, -243.15)},
	{"dist": 244.0, "x": -131.5, "span": 0.0, "speed": 0.0, "phase": 0.0, "cover": Vector3(-128.0, 0.0, -243.15), "cover2": Vector3(-135.5, 0.0, -243.15)},
]
# The three sites the valley mission is fought through, for the HUD distance.
const MISSION_SITES := [
	{"name": "KESTREL COMPOUND", "x": 0.0, "z": -455.0},
	{"name": "RIDGE POST", "x": 205.0, "z": -300.0},
	{"name": "FARM", "x": -212.0, "z": -625.0},
	{"name": "ROADBLOCK", "x": -140.0, "z": -244.0},
]
# Concrete blast walls, 1.45 m tall + a 0.06 m cap, 3.0 m wide, thrown up 3.5 m
# to the RIGHT of each hostile's mark (z = -dist + 1.5). From the 46.4 m perch
# the sightline falls 0.123 m per metre, so the 1.57 m top 0.65 m in front of a
# figure hides it below ~1.49 m: a crouched hostile (-0.51 m, top 1.25 m) is out
# of sight and a peek (-0.03 m, top 1.73 m) shows helmet and head ~0.24 m over
# the top (~4 px at 455 m, ~5 px at 380 m).
# Standing on the mark the hostile is NOT behind the wall, so the opening
# silhouette is unchanged; the run to cover never crosses the wall.
const MISSION_WALLS := [
	Vector3(-12.5, 0.725, -378.5),
	Vector3(21.5, 0.725, -453.5),
	Vector3(-22.5, 0.725, -538.5),
	Vector3(17.5, 0.725, -623.5),
	# Left-hand emplacements for "cover2" (z offset matches, 1.5 m short of
	# the mark, so the standing silhouette on the mark is still clear).
	Vector3(-20.0, 0.725, -378.5),
	Vector3(14.0, 0.725, -453.5),
	Vector3(-30.0, 0.725, -538.5),
	Vector3(10.0, 0.725, -623.5),
	# Outpost emplacements (Stage 1): same convention, 1.5 m short of the mark.
	Vector3(208.6, 0.725, -298.5),
	Vector3(201.4, 0.725, -298.5),
	Vector3(217.1, 0.725, -304.5),
	Vector3(209.9, 0.725, -304.5),
	Vector3(-208.4, 0.725, -608.5),
	Vector3(-215.6, 0.725, -608.5),
	Vector3(-216.9, 0.725, -616.5),
	Vector3(-224.1, 0.725, -616.5),
	Vector3(-139.5, 0.725, -242.5),
	Vector3(-147.0, 0.725, -242.5),
	Vector3(-128.0, 0.725, -242.5),
	Vector3(-135.5, 0.725, -242.5),
]
# Mountain map for the mission: the shooter lies on a rock pad at the lip of
# a spur MISSION_PERCH_H above the valley floor and fires down into a walled
# base (|x| <= 175, z -295..-705) that sits on the flat floor at y = 0.
# Downhill fire is NOT compensated in the solver: gravity and drag stay the
# frozen values, so at 380-625 m the 3-5 degree angle of fall only changes
# drop along the line of sight by cos(angle) (under 0.4 %), i.e. a few cm.
const MISSION_PERCH_H := 46.0
const MISSION_ROUNDS := 30
# Blood + near-miss tuning. Through the scope (FOV 6.2, 720 p) 1 m at 455 m is
# ~15 px, so a life-size 5 cm blood drop is under one pixel: the mist sphere
# is drawn 0.30 m (grown 3.2x) and droplets 0.055-0.10 m, the same licence the
# 0.50 m bullet mesh takes. A close pass is a chest-line miss inside
# NEAR_PASS_R; a round striking within NEAR_LAND_R of a soldier's feet is a
# round that landed on them.
const BLOOD_MIST_R := 0.30
const NEAR_PASS_R := 2.5
const NEAR_LAND_R := 8.0
# OPEN WORLD (Stage 0). The mission opens as a free-roam drop on the perch:
# no forced climb and no pad clamp, the player can snipe from the lip or walk
# down the spur into the valley and the compound. The yellow-stake trail up
# the rear flank is kept as scenery, not as a gate.
# Route (3, 140) -> (1, 60) -> (0, 6) -> pad (0, 0.6): 140 m straight (134 m of
# stake trail to the pad edge), rise 35.5 m,
# max slope 20.4 deg at (2.9, 77) measured on 1 m samples, inside the 45 degree
# floor limit of the character. The back valley floor is 10.5 m at z 140-150
# and the rear rim climbs from z 150 to a 138 m crest at z 300.
# The walk itself: 3.4 m/s walk, 5.4 m/s jog with SHIFT in free roam (the same
# key is the scoped steady hold, so the jog switches off while aiming).
# Start x 3.0, not 6.0: the arrival circle is 6 m about (0, 0.6), so a start at
# x 6 walking due north only grazes it (dist exactly 6.0 at z 0.6 and it misses),
# which let an early browser walk sail over the pad and down the front cliff.
# 3.0 puts the straight walk 3 m off the pad centre, inside half the radius.
const CLIMB_START := Vector3(3.0, 0.0, 140.0)
const CLIMB_ARRIVE_R := 6.0
const CLIMB_WALK := 3.4
const CLIMB_RUN := 5.4
const CLIMB_PATH := [Vector2(3.0, 140.0), Vector2(1.0, 60.0), Vector2(0.0, 6.0)]
var mission_active := false
# Free roam keeps the name "overwatch" (the old on-perch phase); the scripted
# "climb" phase is gone.
var mission_phase := "overwatch"
# Climb telemetry: seconds from the rear trailhead to the pad, printed on the
# arrival line and the result card.
var mission_climb_time := 0.0
var mission_enemies: Array = []
var mission_reserve := 0
var mission_kills := 0
var mission_score := 0
var mission_misses := 0
var mission_headshots := 0
var mission_shots := 0
var mission_close := 0
var _shot_close_call := false
var _shot_close_set: Array = []
var mission_rows: Array = []
var _mission_wait := 0.0
var _mission_done := false
var _mission_shot_pending := false
var _reload_take := 0
var range_root: Node3D
var base_root: Node3D
var _range_ground_body: StaticBody3D
var _base_solids: Array = []
var _env: Environment
# Persistent player settings (scripts/settings.gd, issue #9): look sensitivity,
# hip FOV, quality preset and keybinds. Defaults keep today's behaviour.
var settings
var hip_fov := HIP_FOV
var _sun: DirectionalLight3D
var _mission_map_on := false
var _radar_spinner: Node3D
var _rotor_spinner: Node3D
var _patrol_truck: Node3D
# Yard life (2026-12-17): a jeep on the central avenue, one on the front road,
# pulsing obstruction lights and the flag cloths (their wave_t uniform).
var _jeep_avenue: Node3D
var _jeep_front: Node3D
var _beacons: Array = []
var _flags: Array = []
var _mm: Dictionary = {}
# Web art-harness shortcut (?start=x,z,yaw,pitch): drop the player at any point
# on the valley so an art pass can be inspected up close without walking there.
var _dev_start := Vector4.ZERO
var _has_dev_start := false

var _mat_plate: StandardMaterial3D
var _mat_metal: StandardMaterial3D
var _mat_wood: StandardMaterial3D

# Issue #13 split: helper modules take a `host` reference to this script
# (same pattern as fx.gd / props.gd) and own the bulk logic; main.gd keeps
# the state plus thin delegating wrappers below.
const WorldHelper := preload("res://scripts/world.gd")
const MissionMapHelper := preload("res://scripts/mission_map.gd")
const TargetsHelper := preload("res://scripts/targets.gd")
const SidearmHelper := preload("res://scripts/sidearm.gd")
const SessionHelper := preload("res://scripts/session.gd")
const ModesHelper := preload("res://scripts/modes.gd")
const AudioHelper := preload("res://scripts/audio.gd")
const ViewModelHelper := preload("res://scripts/viewmodel.gd")
const CombatHelper := preload("res://scripts/combat.gd")
var world_h
var mission_map_h
var targets_h
var sidearm_h
var session_h
var modes_h
var audio_h
var view_model_h
var combat_h


## Dev/test harness gate for --selftest and the ?start= teleport (ship build
## must not honour either). Editor runs and debug builds are dev builds; the
## web export is the test harness even though it is exported with the release
## template (so OS.is_debug_build() is false there) and the parent drives it
## with index.html?start=x,z,yaw,pitch. The Windows release export has none of
## "editor", "web" or debug, so it ignores both hooks. export_presets.cfg is
## intentionally untouched: the built-in "web" feature tag is the only marker
## the web harness needs.
func _is_dev_harness() -> bool:
	return OS.has_feature("editor") or OS.is_debug_build() or OS.has_feature("web")


func _ready() -> void:
	# Run after the projectile nodes (default priority 0) so the chase camera
	# reads the bullet's position for this frame instead of guessing it from
	# velocity * delta. At 0.3x slow motion that guess is ~4 m, which put the
	# camera in front of the round and left only a clipped blob at the edge.
	process_priority = 10
	# Harness hook: only honour --selftest in dev/test builds (editor or debug
	# binary; the web export is the test harness too). A shipped Windows
	# release has none of those features, so the test path is unreachable.
	test_mode = false
	if "--selftest" in OS.get_cmdline_user_args():
		if _is_dev_harness():
			test_mode = true
	Engine.time_scale = 1.0
	# Issue #13 split: bind helpers to this host before any wrapper runs.
	world_h = WorldHelper.new(self)
	mission_map_h = MissionMapHelper.new(self)
	targets_h = TargetsHelper.new(self)
	sidearm_h = SidearmHelper.new(self)
	session_h = SessionHelper.new(self)
	modes_h = ModesHelper.new(self)
	audio_h = AudioHelper.new(self)
	view_model_h = ViewModelHelper.new(self)
	combat_h = CombatHelper.new(self)
	_setup_input()
	# Load persisted look/quality/keybinds before the first mission. Test mode
	# keeps defaults so the selftest baseline stays frozen.
	settings = SettingsScript.new()
	if not test_mode:
		settings.load_settings()
	settings.apply_keys()
	_setup_environment()
	_apply_settings()
	_build_range()
	_build_mission_map()
	_spawn_targets()
	_spawn_player()
	_setup_hud()
	if not test_mode:
		_setup_audio()
		_setup_menu()
	_loadout_apply(true)
	if test_mode:
		bullet_cam = false
		Wind.scale = 1.0
	elif OS.has_feature("web") and _is_dev_harness():
		# Art-harness shortcut: ?start=x,z,yaw,pitch places the player anywhere
		# on the valley at mission start (metres and degrees). Handy for
		# eyeballing the compound or an enemy model without walking 400 m.
		# Never reached on desktop (no "web" feature), so the Windows release
		# ignores the query string even if a shortcut carries one.
		var q := str(JavaScriptBridge.eval("window.location.search"))
		var qi := q.find("start=")
		if qi >= 0:
			var bits := q.substr(qi + 6).split("&")[0].split(",")
			if bits.size() >= 2:
				_dev_start = Vector4(bits[0].to_float(), bits[1].to_float(), bits[2].to_float() if bits.size() > 2 else 0.0, bits[3].to_float() if bits.size() > 3 else 0.0)
				_has_dev_start = true
	# Never request pointer lock here: browsers only grant it from a click.
	# The click handler in _unhandled_input asks for it, and arrow keys plus
	# Space keep the range playable when capture is refused.
	_update_hud()
	if test_mode:
		call_deferred("_run_selftest")


func _setup_input() -> void:
	_add_key("move_forward", KEY_W)
	_add_key("move_back", KEY_S)
	_add_key("move_left", KEY_A)
	_add_key("move_right", KEY_D)
	_add_key("reload", KEY_R)
	_add_key("bullet_cam", KEY_B)
	# Rebindable action set read by _unhandled_input (scripts/settings.gd).
	# Defaults are exactly the old hardcoded bindings: LMB + Space fire, RMB
	# scope, wheel zeros, Esc pauses.
	_add_mouse("fire", MOUSE_BUTTON_LEFT)
	_add_key("fire", KEY_SPACE)
	_add_mouse("scope", MOUSE_BUTTON_RIGHT)
	_add_mouse("zero_up", MOUSE_BUTTON_WHEEL_UP)
	_add_mouse("zero_down", MOUSE_BUTTON_WHEEL_DOWN)
	_add_key("pause", KEY_ESCAPE)


func _add_mouse(action: String, button: int) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	InputMap.action_add_event(action, ev)


func _add_key(action: String, keycode: int) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	var ev := InputEventKey.new()
	ev.physical_keycode = keycode
	InputMap.action_add_event(action, ev)


# --- Delegates to scripts/world.gd (issue #13 split) ---
# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _setup_environment() -> void:
	world_h._setup_environment()


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _bark_mat() -> StandardMaterial3D:
	return world_h._bark_mat()


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _mat(color: Color, roughness: float = 0.92, metallic: float = 0.0) -> StandardMaterial3D:
	return world_h._mat(color, roughness, metallic)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _weather_mat(sh: Shader, base: Color, mode: int, stain: Color, rough: float, rust: Color) -> ShaderMaterial:
	return world_h._weather_mat(sh, base, mode, stain, rough, rust)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _box(parent: Node, size: Vector3, pos: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	return world_h._box(parent, size, pos, mat, rot_deg)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _cyl(parent: Node, radius: float, height: float, pos: Vector3, rot_deg: Vector3, mat: Material) -> MeshInstance3D:
	return world_h._cyl(parent, radius, height, pos, rot_deg, mat)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _limb(parent: Node, a: Vector3, b: Vector3, r_a: float, r_b: float, mat: Material) -> MeshInstance3D:
	return world_h._limb(parent, a, b, r_a, r_b, mat)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _ball(parent: Node, radius: float, pos: Vector3, mat: Material, scl: Vector3 = Vector3.ONE) -> MeshInstance3D:
	return world_h._ball(parent, radius, pos, mat, scl)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _plate_box(parent: Node, size: Vector3, pos: Vector3, mat: Material, edge: Material, core: Material) -> void:
	world_h._plate_box(parent, size, pos, mat, edge, core)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _build_range() -> void:
	world_h._build_range()


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _add_range_props(rw: Node3D) -> void:
	world_h._add_range_props(rw)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _add_mission_props(r: Node3D) -> void:
	world_h._add_mission_props(r)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _add_bag(parent: Node, pos: Vector3, yaw: float, mat: Material, scale_f: float = 1.0) -> void:
	world_h._add_bag(parent, pos, yaw, mat, scale_f)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _add_range_sign(d: float, side: float, wood: Material, board: Material, dark: Material) -> void:
	world_h._add_range_sign(d, side, wood, board, dark)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _build_ridge(parent: Node, r_in: float, r_mid: float, r_out: float, base_h: float, amp: float, phase: float, mat: Material) -> void:
	world_h._build_ridge(parent, r_in, r_mid, r_out, base_h, amp, phase, mat)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _draw_ellipse(img: Image, cx: float, cy: float, rx: float, ry: float, ang: float, col: Color) -> void:
	world_h._draw_ellipse(img, cx, cy, rx, ry, ang, col)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _leaf_card_texture(broad: bool) -> ImageTexture:
	return world_h._leaf_card_texture(broad)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _leaf_card_mat(leaf_mat: Material, variant: int, broad: bool) -> ShaderMaterial:
	return world_h._leaf_card_mat(leaf_mat, variant, broad)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _card_quad(st: SurfaceTool, c: Vector3, n: Vector3, u_hint: Vector3, hw: float, hh: float, col: Color) -> void:
	world_h._card_quad(st, c, n, u_hint, hw, hh, col)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _leaf_card_mesh(kind: int, rng: RandomNumberGenerator) -> ArrayMesh:
	return world_h._leaf_card_mesh(kind, rng)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _add_tree(parent: Node, kind: int, pos: Vector3, scale_f: float, trunk_mat: Material, leaf_mats: Array, rng: RandomNumberGenerator, solids = null) -> void:
	world_h._add_tree(parent, kind, pos, scale_f, trunk_mat, leaf_mats, rng, solids)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _add_rock(parent: Node, pos: Vector3, size: Vector3, mat: Material, yaw: float, solids = null) -> void:
	world_h._add_rock(parent, pos, size, mat, yaw, solids)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _make_tuft_mesh(rng: RandomNumberGenerator) -> ArrayMesh:
	return world_h._make_tuft_mesh(rng)


# Moved to scripts/world.gd (issue #13): thin wrapper keeps callers stable.
func _build_grass_tufts(grass_mat: Material) -> void:
	world_h._build_grass_tufts(grass_mat)


# ---------------------------------------------------------------------------
# Mission world: mountain perch over a valley base ("Kestrel Valley")
# ---------------------------------------------------------------------------


# 12 m grid the mission terrain mesh is built on (shared by the mesh builder
# and the height sampler below so the two can never drift apart).
const MISSION_X0 := -492.0
const MISSION_Z0 := -1020.0
const MISSION_STEP := 12.0
const MISSION_NX := 83
const MISSION_NZ := 126


# --- Delegates to scripts/mission_map.gd (issue #13 split) ---
# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _mission_h(x: float, z: float) -> float:
	return mission_map_h._mission_h(x, z)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _mission_height(x: float, z: float) -> float:
	return mission_map_h._mission_height(x, z)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _build_mission_terrain(parent: Node3D) -> void:
	mission_map_h._build_mission_terrain(parent)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _build_mission_map() -> void:
	mission_map_h._build_mission_map()


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_box(parent: Node, size: Vector3, pos: Vector3, mat: Material, solid: bool = false, surface: String = "rock", rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	return mission_map_h._base_box(parent, size, pos, mat, solid, surface, rot_deg)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_solid(parent: Node, size: Vector3, pos: Vector3, surface: String, rot_deg: Vector3 = Vector3.ZERO) -> StaticBody3D:
	return mission_map_h._base_solid(parent, size, pos, surface, rot_deg)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_prism(parent: Node, base_z: float, height: float, depth_x: float, pos: Vector3, mat: Material) -> void:
	mission_map_h._base_prism(parent, base_z, height, depth_x, pos, mat)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_barracks(r: Node3D, pos: Vector3, roof: Material) -> void:
	mission_map_h._base_barracks(r, pos, roof)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_hangar(r: Node3D, pos: Vector3, roof: Material) -> void:
	mission_map_h._base_hangar(r, pos, roof)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_tower(r: Node3D, pos: Vector3) -> void:
	mission_map_h._base_tower(r, pos)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_watertower(r: Node3D, pos: Vector3) -> void:
	mission_map_h._base_watertower(r, pos)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_tank(r: Node3D, pos: Vector3) -> void:
	mission_map_h._base_tank(r, pos)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_container(r: Node3D, pos: Vector3, yaw: float, mat: Material) -> void:
	mission_map_h._base_container(r, pos, yaw, mat)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_truck(r: Node3D, pos: Vector3, yaw: float, mat: Material) -> Node3D:
	return mission_map_h._base_truck(r, pos, yaw, mat)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_heli(r: Node3D, pos: Vector3, yaw: float) -> Node3D:
	return mission_map_h._base_heli(r, pos, yaw)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_radar(r: Node3D, pos: Vector3) -> Node3D:
	return mission_map_h._base_radar(r, pos)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _build_mission_base(r: Node3D) -> void:
	mission_map_h._build_mission_base(r)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _build_outposts(r: Node3D) -> void:
	mission_map_h._build_outposts(r)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _nearest_site_dist() -> float:
	return mission_map_h._nearest_site_dist()


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _yard_clear(x: float, z: float, half: float) -> bool:
	return mission_map_h._yard_clear(x, z, half)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_sandbags(r: Node3D, centre: Vector3) -> void:
	mission_map_h._base_sandbags(r, centre)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_jeep(r: Node3D, pos: Vector3, yaw: float, mat: Material) -> Node3D:
	return mission_map_h._base_jeep(r, pos, yaw, mat)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_tent(r: Node3D, pos: Vector3, yaw: float) -> void:
	mission_map_h._base_tent(r, pos, yaw)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_crates(r: Node3D, pos: Vector3, yaw: float) -> void:
	mission_map_h._base_crates(r, pos, yaw)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_drums(r: Node3D, pos: Vector3) -> void:
	mission_map_h._base_drums(r, pos)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_light_pole(r: Node3D, pos: Vector3, yaw: float) -> void:
	mission_map_h._base_light_pole(r, pos, yaw)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_flagpole(r: Node3D, pos: Vector3) -> void:
	mission_map_h._base_flagpole(r, pos)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_beacon(parent: Node, pos: Vector3) -> void:
	mission_map_h._base_beacon(parent, pos)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _base_mast(r: Node3D, pos: Vector3, height: float) -> void:
	mission_map_h._base_mast(r, pos, height)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _build_mission_vegetation(r: Node3D) -> void:
	mission_map_h._build_mission_vegetation(r)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _build_mission_grass(r: Node3D) -> void:
	mission_map_h._build_mission_grass(r)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _build_climb_rig(r: Node3D) -> void:
	mission_map_h._build_climb_rig(r)


# Moved to scripts/mission_map.gd (issue #13): thin wrapper keeps callers stable.
func _set_mission_map(on: bool) -> void:
	mission_map_h._set_mission_map(on)


# --- Delegates to scripts/targets.gd (issue #13 split) ---
# Moved to scripts/targets.gd (issue #13): thin wrapper keeps callers stable.
func _spawn_targets() -> void:
	targets_h._spawn_targets()


# Moved to scripts/targets.gd (issue #13): thin wrapper keeps callers stable.
func _make_target(dist: float) -> Node3D:
	return targets_h._make_target(dist)


# Moved to scripts/targets.gd (issue #13): thin wrapper keeps callers stable.
func _add_target_collider(parent: Node3D, root: Node3D, size: Vector3, center: Vector3, dist: float, zone: String) -> StaticBody3D:
	return targets_h._add_target_collider(parent, root, size, center, dist, zone)


# Moved to scripts/targets.gd (issue #13): thin wrapper keeps callers stable.
func _set_target_active(t: Node3D, active: bool) -> void:
	targets_h._set_target_active(t, active)


# Moved to scripts/targets.gd (issue #13): thin wrapper keeps callers stable.
func _spawn_player() -> void:
	targets_h._spawn_player()


# ---------------------------------------------------------------------------
# Sidearms: a 1911 and a .357 revolver, drawn on F on the camera like the
# rifle viewmodel. Both held models are the credited GLBs (see
# _build_sidearms); short-range weapons: flat trajectory, no scope, no zero,
# no bullet-follow camera.
# ---------------------------------------------------------------------------

# --- Delegates to scripts/sidearm.gd (issue #13 split) ---
# Moved to scripts/sidearm.gd (issue #13): thin wrapper keeps callers stable.
func _side_reset() -> void:
	sidearm_h._side_reset()


# Moved to scripts/sidearm.gd (issue #13): thin wrapper keeps callers stable.
func _side_reanim_reset() -> void:
	sidearm_h._side_reanim_reset()


# Moved to scripts/sidearm.gd (issue #13): thin wrapper keeps callers stable.
func _toggle_sidearm() -> void:
	sidearm_h._toggle_sidearm()


# Moved to scripts/sidearm.gd (issue #13): thin wrapper keeps callers stable.
func _side_reload() -> void:
	sidearm_h._side_reload()


# Moved to scripts/sidearm.gd (issue #13): thin wrapper keeps callers stable.
func _fire_sidearm() -> void:
	sidearm_h._fire_sidearm()


# Moved to scripts/sidearm.gd (issue #13): thin wrapper keeps callers stable.
func _side_hand(parent: Node, glove: Material, sleeve: Material, gy: float, gz: float = 0.0) -> void:
	sidearm_h._side_hand(parent, glove, sleeve, gy, gz)


# Path of a credited sidearm GLB by its Loadout id.
# --- Delegates to scripts/sidearm.gd (issue #13 split) ---
# Moved to scripts/sidearm.gd (issue #13): thin wrapper keeps callers stable.
func _side_model_path(id: String) -> String:
	return sidearm_h._side_model_path(id)


# Moved to scripts/sidearm.gd (issue #13): thin wrapper keeps callers stable.
func _build_sidearms() -> void:
	sidearm_h._build_sidearms()


# --- Delegates to scripts/session.gd (issue #13 split) ---
# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _setup_hud() -> void:
	session_h._setup_hud()


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _setup_menu() -> void:
	session_h._setup_menu()


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _apply_menu_settings() -> void:
	session_h._apply_menu_settings()


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _apply_settings() -> void:
	session_h._apply_settings()


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _on_menu_setting_changed(key: String, _value) -> void:
	session_h._on_menu_setting_changed(key, _value)


## Push a menu loadout choice (rifle / ammo / suppressor) into the live gun:
## cancels any cycle in flight and refills so the new capacity takes effect.
## Mid-mission it must NOT refill: toggling the suppressor used to hand out a
## free full magazine and bypass the MISSION_ROUNDS cap; it only clamps ammo to
## the new capacity instead, and the rifle itself is locked for the mission.
# --- Delegates to scripts/session.gd (issue #13 split) ---
# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _loadout_changed() -> void:
	session_h._loadout_changed()


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _select_gun(idx: int) -> void:
	session_h._select_gun(idx)


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _select_ammo(idx: int) -> void:
	session_h._select_ammo(idx)


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _select_supp(on: bool) -> void:
	session_h._select_supp(on)


# Scope changes never touch the magazine: _swap_loadout() would refill in
# free practice and cancel a bolt cycle, so cycle the optic in place.
# --- Delegates to scripts/session.gd (issue #13 split) ---
# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _select_scope(idx: int) -> void:
	session_h._select_scope(idx)


## Scope field of view: true field of a real-scope eyepiece (Loadout.scope_fov).
## The first pass used tan(hip/2)/mag, which made 16x a 4.3 deg field and read
## on screen as ~8x; 36 deg apparent gives 8x = 4.5, 12x = 3.0, 16x = 2.3 deg.
# --- Delegates to scripts/session.gd (issue #13 split) ---
# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _scope_fov() -> float:
	return session_h._scope_fov()


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _swap_loadout() -> void:
	session_h._swap_loadout()


## Resolve the active gun + ammunition into the runtime numbers the firing
## path reads, and swap the viewmodel between the procedural Kestrel, an
## imported GLB rifle, and the optional suppressor can on the muzzle.
# --- Delegates to scripts/session.gd (issue #13 split) ---
# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _loadout_apply(sync_from_menu: bool) -> void:
	session_h._loadout_apply(sync_from_menu)


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _open_main_menu() -> void:
	session_h._open_main_menu()


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func open_pause() -> void:
	session_h.open_pause()


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _close_menu() -> void:
	session_h._close_menu()


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _on_menu_start() -> void:
	session_h._on_menu_start()


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _on_menu_resume() -> void:
	session_h._on_menu_resume()


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _on_menu_restart() -> void:
	session_h._on_menu_restart()


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _on_menu_course() -> void:
	session_h._on_menu_course()


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _on_menu_mission() -> void:
	session_h._on_menu_mission()


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _on_menu_retry() -> void:
	session_h._on_menu_retry()


# Moved to scripts/session.gd (issue #13): thin wrapper keeps callers stable.
func _on_menu_to_main() -> void:
	session_h._on_menu_to_main()


# ---------------------------------------------------------------------------
# Qualification course
# ---------------------------------------------------------------------------

# --- Delegates to scripts/modes.gd (issue #13 split) ---
# Moved to scripts/modes.gd (issue #13): thin wrapper keeps callers stable.
func _course_begin() -> void:
	modes_h._course_begin()


# Moved to scripts/modes.gd (issue #13): thin wrapper keeps callers stable.
func _course_show_current() -> void:
	modes_h._course_show_current()


# Moved to scripts/modes.gd (issue #13): thin wrapper keeps callers stable.
func _course_resolve(hit: bool, zone: String, dist: float) -> void:
	modes_h._course_resolve(hit, zone, dist)


# Moved to scripts/modes.gd (issue #13): thin wrapper keeps callers stable.
func _course_finish() -> void:
	modes_h._course_finish()


# ---------------------------------------------------------------------------
# Sniper mission "OVERWATCH"
# ---------------------------------------------------------------------------

# --- Delegates to scripts/modes.gd (issue #13 split) ---
# Moved to scripts/modes.gd (issue #13): thin wrapper keeps callers stable.
func _mission_begin() -> void:
	modes_h._mission_begin()


# Moved to scripts/modes.gd (issue #13): thin wrapper keeps callers stable.
func _mission_hit(col, pos: Vector3, shot_time: float, drop_cm: float, drift_cm: float, vel: float) -> void:
	modes_h._mission_hit(col, pos, shot_time, drop_cm, drift_cm, vel)


# Moved to scripts/modes.gd (issue #13): thin wrapper keeps callers stable.
func _mission_finish(success: bool) -> void:
	modes_h._mission_finish(success)


# Moved to scripts/modes.gd (issue #13): thin wrapper keeps callers stable.
func _clear_mission() -> void:
	modes_h._clear_mission()


func _grab_mouse() -> void:
	# Called from a button press, which is a user gesture, so the browser is
	# allowed to grant pointer lock here. If it refuses, the HUD prompt tells
	# the player to click the range and the next click captures.
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	_was_captured = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED


# --- Delegates to scripts/audio.gd (issue #13 split) ---
# Moved to scripts/audio.gd (issue #13): thin wrapper keeps callers stable.
func _setup_audio() -> void:
	audio_h._setup_audio()


# Moved to scripts/audio.gd (issue #13): thin wrapper keeps callers stable.
func _play_step(surface: String, sprinting: bool) -> void:
	audio_h._play_step(surface, sprinting)


# Moved to scripts/audio.gd (issue #13): thin wrapper keeps callers stable.
func _foot_surface() -> String:
	return audio_h._foot_surface()


# Moved to scripts/audio.gd (issue #13): thin wrapper keeps callers stable.
func _audio_player(path: String, db: float) -> AudioStreamPlayer:
	return audio_h._audio_player(path, db)


func _exit_tree() -> void:
	# The looping valley bed keeps its playback alive through teardown and
	# Godot then logs "1 resources still in use at exit" on quit. Stop and
	# release the stream under the audio lock so shutdown is clean.
	if sfx_amb != null:
		AudioServer.lock()
		sfx_amb.stop()
		sfx_amb.stream = null
		AudioServer.unlock()
		# The mixer thread drops a stopped voice on its next step; quit wins
		# the race about one run in five otherwise and the loop leaks.
		OS.delay_msec(80)


func _notification(what: int) -> void:
	# Alt-tabbing away must not leave the scope or a held key stuck on return.
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		aiming = false
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func _process(delta: float) -> void:
	_time += delta
	if _mission_map_on:
		# Keep the base alive: radar sweep, idle rotor, and a truck doing a slow
		# 9 m/s loop along the back road (z = -690, 240 m). It sits behind the
		# compound from the perch, so it never crosses a hostile in the scope.
		if _radar_spinner != null:
			_radar_spinner.rotation.y = _time * 0.9
		if _rotor_spinner != null:
			_rotor_spinner.rotation.y = _time * 3.2
		if _patrol_truck != null:
			_patrol_truck.position.x = -120.0 + fposmod(_time * 9.0, 240.0)
			_patrol_truck.rotation.y = deg_to_rad(-90.0)
		# Central-avenue jeep: 8 m/s away from the gate for 180 m, then back.
		if _jeep_avenue != null:
			var span := 180.0
			var u := fposmod(_time * 8.0, span * 2.0)
			var away := u < span
			var jz := -310.0 - (u if away else span * 2.0 - u)
			_jeep_avenue.position = Vector3(0.0, 0.0, jz)
			_jeep_avenue.rotation.y = 0.0 if away else PI
		if _jeep_front != null:
			_jeep_front.position.x = -150.0 + fposmod(_time * 7.0, 300.0)
			_jeep_front.rotation.y = deg_to_rad(-90.0)
		for bi in _beacons.size():
			var bm: StandardMaterial3D = _beacons[bi]
			bm.emission_energy_multiplier = 0.35 + 3.4 * pow(maxf(0.0, sin(_time * 1.9 + float(bi) * 1.7)), 8.0)
		for fi in _flags.size():
			var fmat: ShaderMaterial = _flags[fi]
			fmat.set_shader_parameter("wave_t", _time + float(fi) * 1.3)
	# Course pacing: hold the hit/miss on screen (and let the chase camera
	# finish its 1.1 s hold) before standing the next plate up.
	if course_active and _course_wait > 0.0:
		_course_wait = maxf(0.0, _course_wait - delta)
		if _course_wait <= 0.0:
			if _course_done:
				_course_finish()
			else:
				_course_show_current()
	if mission_active:
		for en in mission_enemies:
			if is_instance_valid(en):
				en.tick(delta, _time)
				# A hostile in cover raises its head to fire: the muzzle flash
				# goes off here, the report and the round's dust arrive later.
				if en.shoot_now and not bool(en.down):
					en.shoot_now = false
					_enemy_shot(en)
				# A soldier who went to combat calls it out to the others.
				if en.shout_now:
					en.shout_now = false
					if not bool(en.down):
						_mission_alert("shout", en.global_position, en)
		if _mission_wait > 0.0:
			_mission_wait = maxf(0.0, _mission_wait - delta)
			if _mission_wait <= 0.0:
				_mission_finish(true)
		elif not _mission_done and ammo <= 0 and mission_reserve <= 0 and side_ammo + side_reserve <= 0 and side_timer <= 0.0 and bolt_timer <= 0.0 and reload_timer <= 0.0 and active_bullet == null:
			_mission_finish(false)
	# Hold the hit-confirm ticks until the reticle is back on screen: with
	# bullet follow on, the strike happens under the chase camera, and a flash
	# that decayed during the 1.1 s hold would never be seen.
	if hud != null and hud.reticle != null and hud.reticle.hit_t > 0.0 and hud.reticle.visible:
		hud.reticle.hit_t = maxf(0.0, hud.reticle.hit_t - delta)
	Fx.update_impacts(self, delta)
	Fragments.update(self, delta)
	Props.update(self, delta)
	if not test_mode:
		_update_impact_marker()
	_update_casings(delta)
	if not test_mode:
		# Browsers consume Esc for pointer lock and may not send it as a key
		# event, so release the scope as soon as capture is lost.
		var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
		if _was_captured and not captured:
			aiming = false
			open_pause()
		_was_captured = captured
		_wind_time += delta
		wind = Wind.deck_vector(_wind_time)
	# Foliage wind: one clock and the deck wind speed for every grass / leaf
	# card material (the shaders read them per vertex; nothing per-instance on
	# the CPU). CALM (Wind.scale 0) stills the grass, GUSTY sways it more.
	if not _foliage_mats.is_empty():
		var wind_strength := clampf(wind.length() / Wind.BASE_SPEED, 0.0, 2.0)
		for fm in _foliage_mats:
			var sm := fm as ShaderMaterial
			if sm != null:
				sm.set_shader_parameter("wind_t", _time)
				sm.set_shader_parameter("wind_strength", wind_strength)
	# The mover patrols its own lane to the right of the static targets; at
	# +/-3 m around x=2.5 its body used to cross the 600/700/800 m aim lines.
	if moving_target != null and not test_mode:
		# Lane 8.0..11.6 m keeps the mover clear of the 300 m silhouette and
		# its berm clear of the 700 m sightline.
		moving_target.position.x = 9.8 + sin(_time * 0.72) * 1.8
	if bolt_timer > 0.0:
		# Hip shots hold the bolt at its start for the bullet-cam cut so the
		# whole lift/pull/return cycle is seen when the camera comes back;
		# scoped shots keep ticking so the optic is ready as before.
		var cam_cut: bool = bullet_cam_node != null and bullet_cam_node.current
		if not (_bolt_wait_cam and cam_cut):
			bolt_timer = max(0.0, bolt_timer - delta)
		# Start the bolt clip as soon as the animation leaves its start (0.02 s),
		# not 0.30 s in: the clip's lift click is timed to the visual lift.
		if not test_mode and sfx_bolt != null and not _bolt_sfx_done and bolt_timer <= gun_bolt_time - 0.02:
			_bolt_sfx_done = true
			# +-3% pitch per cycle: the single real recording plays after every
			# shot, and an identical sample each time starts to read as a loop.
			sfx_bolt.pitch_scale = 0.97 + randf() * 0.06
			sfx_bolt.play()
	if reload_timer > 0.0:
		reload_timer = max(0.0, reload_timer - delta)
		if reload_timer <= 0.0 and reload_pending:
			reload_pending = false
			if mission_active and _reload_take > 0:
				mission_reserve = maxi(0, mission_reserve - _reload_take)
			_reload_take = 0
			ammo = gun_mag
			last_report = "RELOADED  |  %d rounds" % gun_mag
			# If the player is still holding RMB, bring the optic back up.
			if not test_mode and Input.is_action_pressed("scope"):
				aiming = true
			_update_hud()
	# Sidearm: one timer covers both the shot-to-shot hammer and the reload.
	# It only runs while the pistol is in hand; _toggle_sidearm() refuses to
	# holster mid-cycle, so it can never strand the timer.
	if side_anim_t > 0.0:
		side_anim_t = maxf(0.0, side_anim_t - delta)
	if side_timer > 0.0 and side_out:
		side_timer = maxf(0.0, side_timer - delta)
		if side_timer <= 0.0 and side_reloading:
			side_reloading = false
			side_ammo += side_reload_n
			if mission_active and not test_mode:
				side_reserve = maxi(0, side_reserve - side_reload_n)
			side_reload_n = 0
			last_report = "SIDEARM READY  |  %s  |  %d / %d" % [str(side_def["name"]), side_ammo, side_mag]
			_update_hud()
	# Tip a struck target away from the shooter over 0.42 s. Only the pivot
	# (silhouette + hit boxes) tips; the berm and base stay put.
	for t in targets:
		if t.has_meta("fall_t"):
			var piv = t.get_meta("pivot", null)
			if piv != null and is_instance_valid(piv) and piv.rotation.x > -1.45:
				var ft: float = float(t.get_meta("fall_t")) + delta
				t.set_meta("fall_t", ft)
				# Topple time scales with sqrt(mass): a 5 kg plywood silhouette
				# drops ~2x faster than a 40 kg armour plate.
				# 1.6 s stagger before the tip starts: the hit-cam (1.0 s) plays
				# first and then the scope returns to a still-standing plate for
				# ~0.6 s with the punched-out hole on it, instead of the
				# silhouette already gone when the scope comes back.
				var f: float = clampf((ft - 1.6) / maxf(float(t.get_meta("fall_time", 0.42)), 0.05), 0.0, 1.0)
				piv.rotation.x = -1.45 * f * f
				if f >= 1.0 and not t.has_meta("down"):
					t.set_meta("down", true)
					_set_target_active(t, false)
	if not test_mode and cam != null:
		_vm_update(delta)
		# Bullet-follow cuts away ~0.19 s after the shot so the muzzle flash,
		# recoil kick and first bit of bolt lift are seen in first person
		# before the camera chases the round. An instant cut hid all of it.
		if _bullet_cam_delay_until > 0 and Time.get_ticks_msec() >= _bullet_cam_delay_until:
			_bullet_cam_delay_until = 0
			if bullet_cam and active_bullet != null and is_instance_valid(active_bullet) and active_bullet.alive:
				bullet_cam_hold_until = 0
				bullet_cam_node.current = true
				active_bullet.set_chase_mode(true)
		# Arrow keys look around as a fallback for browsers or trackpads where
		# pointer lock is unavailable, so the range is playable without capture.
		var look := Vector2.ZERO
		if Input.is_physical_key_pressed(KEY_LEFT):
			look.x += 1.0
		if Input.is_physical_key_pressed(KEY_RIGHT):
			look.x -= 1.0
		if Input.is_physical_key_pressed(KEY_UP):
			look.y += 1.0
		if Input.is_physical_key_pressed(KEY_DOWN):
			look.y -= 1.0
		if look != Vector2.ZERO and player != null:
			# Scale keyboard look with FOV the way mouse sensitivity is scaled,
			# so aiming through the 2-5 degree scope is not a twitch reflex.
			var ks := 1.1 * (cam.fov / hip_fov)
			yaw += look.x * ks * delta
			pitch = clamp(pitch + look.y * ks * delta, -1.35, 1.35)
		# Scope sway: about 1.1 mrad of slow breathing wobble (22 cm at
		# 200 m). Holding Shift steadies it to a quarter, like a hold-breath.
		sway_t += delta
		var sway_x := 0.0
		var sway_y := 0.0
		if aiming and bullet_cam_node != null and not bullet_cam_node.current:
			var steady := Input.is_physical_key_pressed(KEY_SHIFT)
			var amp := 0.0011 * (0.25 if steady else 1.0)
			sway_x = (sin(sway_t * 1.15) + sin(sway_t * 2.3 + 0.7) * 0.35) * amp
			sway_y = (sin(sway_t * 1.7 + 0.4) + sin(sway_t * 0.63) * 0.3) * amp * 0.8
		if player != null:
			player.rotation.y = yaw + sway_x + _camera_recoil_yaw()
			cam.rotation.x = pitch + sway_y + _camera_recoil_pitch()
			cam.rotation.z = _camera_recoil_roll()
		# Sidearm: no glass. RMB only tucks the pistol to the middle of the
		# screen and tightens the view to SIDE_AIM_FOV for iron sights.
		var want := hip_fov
		if aiming:
			want = SIDE_AIM_FOV if side_out else _scope_fov()
		cam.fov = lerp(cam.fov, want, 1.0 - exp(-delta * 18.0))
		var in_bullet_cam: bool = bullet_cam_node != null and bullet_cam_node.current
		var scoped := cam.fov < 18.0 and not in_bullet_cam
		# Scope near plane 0.05 m left only ~10 cm of depth precision at 300 m on
		# a 24-bit buffer: sign labels, sign boards and target rings z-fought and
		# looked torn. Nothing is within 20 m inside a 4-6 deg scope view, so
		# pushing the near plane out gives mm-level precision at 100-800 m.
		cam.near = 20.0 if scoped else 0.05
		hud.set_scope_active(scoped)
		hud.reticle.px_per_mil = maxf(1.0, hud.reticle.size.y * 0.5 / tan(deg_to_rad(maxf(cam.fov, 0.1) * 0.5)) * 0.001)
		viewmodel.visible = not scoped and not in_bullet_cam and not side_out
		if side_vm != null:
			side_vm.visible = side_out and not scoped and not in_bullet_cam
		hud.reticle.visible = not in_bullet_cam
		if not test_mode:
			if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				hud.prompt_label.visible = not scoped and not in_bullet_cam
				hud.prompt_label.text = "HOLD RMB TO SCOPE  ·  LMB TO FIRE  ·  SHIFT STEADY"
				if mission_active:
					hud.prompt_label.text = "WASD MOVE  ·  SHIFT SPRINT / STEADY  ·  RMB SCOPE  ·  LMB FIRE"
				if side_out:
					hud.prompt_label.text = "SIDEARM  ·  LMB FIRE  ·  RMB SIGHTS  ·  R RELOAD  ·  F RIFLE"
			else:
				# Never draw the capture prompt across the scope aperture.
				hud.prompt_label.visible = not scoped and not in_bullet_cam
				hud.prompt_label.text = "CLICK TO CAPTURE MOUSE  ·  ARROWS LOOK  ·  SPACE FIRE"
		else:
			hud.prompt_label.visible = false
		if in_bullet_cam:
			hud.range_label.text = ""
			_update_bullet_cam(delta)
		elif scoped:
			_update_rangefinder()
		else:
			hud.range_label.text = ""
		for f in flags:
			if is_instance_valid(f):
				# Same wind model as the bullets, at this sock's range: more wind
				# downrange -> less droop, faster flutter, more stretch.
				var sock_range := float(f.get_meta("range", 0.0))
				var spd := Wind.speed_at(_wind_time, sock_range)
				var load := clampf((spd - 1.5) / 6.0, 0.0, 1.0)
				var phase := float(f.get_meta("phase", 0.0))
				f.rotation.z = -0.62 * (1.0 - load) + sin(_time * (3.4 + spd * 0.55) + phase) * (0.05 + 0.13 * load)
				# The sock swings with the heading (Godot Y rotation turns +X toward -Z,
				# hence the minus): with the veering wind it now points left, right,
				# downrange or back at the shooter instead of always straight right.
				f.rotation.y = -Wind.heading_at(_wind_time) + sin(_time * 1.7 + phase * 1.7) * 0.22 * load
				f.scale.x = 0.62 + 0.38 * load
	_hud_tick -= delta
	if _hud_tick <= 0.0:
		_hud_tick = 0.08
		_update_hud()


func _physics_process(delta: float) -> void:
	if player == null or test_mode:
		return
	var iv := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var basis := player.global_transform.basis
	var wish := basis.x * iv.x + basis.z * iv.y
	var v := player.velocity
	var speed := 3.4
	# Free roam: jog the valley with SHIFT. SHIFT doubles as the scoped steady
	# hold, so the jog switches off while aiming.
	if mission_active and not aiming:
		speed = CLIMB_RUN if Input.is_physical_key_pressed(KEY_SHIFT) else CLIMB_WALK
	v.x = wish.x * speed
	v.z = wish.z * speed
	if player.is_on_floor():
		v.y = 0.0
	else:
		v.y -= 9.81 * delta
	player.velocity = v
	player.move_and_slide()
	# Footsteps: distance accumulation gives a walk cadence of ~1.8 m and a
	# jog cadence of ~2.15 m; the surface is read from the floor collider.
	var hspeed := Vector2(player.velocity.x, player.velocity.z).length()
	if player.is_on_floor() and hspeed > 0.6:
		var sprinting := hspeed > CLIMB_WALK + 0.5
		_step_accum += hspeed * delta
		if _step_accum >= (2.15 if sprinting else 1.8):
			_step_accum = 0.0
			_play_step(_foot_surface(), sprinting)
	else:
		# Hold a 0.6 m head start so the first step lands ~0.2 s after setting
		# off instead of on the keydown.
		_step_accum = 1.2
	if mission_active and _mission_map_on:
		# Free roam over the whole terrain slab (mesh x -492..492, z -1020..480):
		# clamp inside the mesh edge (the valley walls stop the climb long before
		# this) and fish the capsule back to the perch if it ever drops under it.
		player.position.x = clampf(player.position.x, -468.0, 468.0)
		player.position.z = clampf(player.position.z, -1004.0, 464.0)
		if player.position.y < -30.0:
			player.position = Vector3(0.0, _mission_height(0.0, 0.6) + 0.25, 0.6)
			player.velocity = Vector3.ZERO


func _unhandled_input(event: InputEvent) -> void:
	if test_mode:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var sens := BASE_SENS * sens_scale * (cam.fov / hip_fov)
		yaw -= event.relative.x * sens
		pitch -= event.relative.y * sens
		pitch = clamp(pitch, -1.35, 1.35)
		# Do not write the rotations here: _process re-applies them with sway,
		# and writing the bare yaw/pitch erased sway on any frame with mouse input.
		return
	# First click on an uncaptured window grabs the pointer; it must never fire,
	# even when "fire" is bound to left mouse (same as the old behaviour).
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
		return
	# Main actions read the InputMap so a keybind change in the Settings screen
	# (scripts/settings.gd) takes effect immediately.
	if event.is_action_pressed("fire"):
		fire()
		return
	if event.is_action_pressed("scope"):
		aiming = true
		return
	if event.is_action_released("scope"):
		aiming = false
		return
	if event.is_action_pressed("zero_up"):
		adjust_zero(1)
		return
	if event.is_action_pressed("zero_down"):
		adjust_zero(-1)
		return
	if event.is_action_pressed("pause"):
		# Esc is also the browser's pointer-lock exit; if the browser eats
		# the key, losing capture in _process opens the same pause card.
		open_pause()
		return
	if event.is_action_pressed("bullet_cam"):
		toggle_bullet_cam()
		return
	if event.is_action_pressed("reload"):
		reload()
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_F:
			_toggle_sidearm()
		elif event.physical_keycode == KEY_T:
			if mission_active:
				reset_range(false)
				_mission_begin()
			else:
				reset_range(true)
		elif event.physical_keycode == KEY_Q:
			_select_scope(scope_index - 1)
		elif event.physical_keycode == KEY_E:
			_select_scope(scope_index + 1)
		elif event.physical_keycode >= KEY_1 and event.physical_keycode <= KEY_5:
			# 1-5 pick the rifle in place; C cycles the ammunition, X toggles
			# the suppressor. The menu records the choice so it persists.
			_select_gun(event.physical_keycode - KEY_1)
		elif event.physical_keycode == KEY_C:
			_select_ammo(ammo_index + 1)
		elif event.physical_keycode == KEY_X:
			_select_supp(not supp_on)


func _update_bullet_cam(delta: float) -> void:
	if active_bullet != null and is_instance_valid(active_bullet) and active_bullet.alive:
		# main._process has priority 10, so this runs after the bullet has
		# advanced for the frame. Use its exact position: the old velocity*delta
		# prediction jumped ~4 m ahead at 0.3x and framed the round from in front.
		var bp: Vector3 = active_bullet.global_position
		var vd: Vector3 = active_bullet.velocity.normalized()
		var right := vd.cross(Vector3.UP)
		if right.length() < 0.05:
			right = Vector3.RIGHT
		right = right.normalized()
		# The round is a 0.50 m bullet model, not a 4 m glowing tracer. Sit
		# 1.0 m behind and 1.35 m to the right (~54 degree side angle) so the
		# chase view shows a long profile of the ogive, bearing surface, cannelure
		# and boat-tail (~170 px long at 720p) instead of nearly looking up the
		# tail. Aim only 2.2 m ahead of the round rather than 18 m: with the old
		# look point the camera's forward ray stayed almost parallel to the
		# bullet axis, pushing the round far off-centre and foreshortening it.
		if active_bullet.has_method("set_chase_mode"):
			active_bullet.set_chase_mode(true)
		bullet_cam_node.global_position = bp - vd * 1.0 + right * 1.35 + Vector3.UP * 0.30
		bullet_cam_node.look_at(bp + vd * 2.2, Vector3.UP)
		# Live telemetry under the chase view. With slow-mo the round takes
		# several real seconds to reach the target, and the bottom report was
		# frozen on "ROUND AWAY" the whole time; showing Mach as it falls makes
		# the vapor cone legible as the sound barrier instead of decoration.
		if hud != null and hud.report_label != null:
			var spd: float = active_bullet.velocity.length()
			var mach: float = spd / BulletScript.SOUND_SPEED
			var tag := "SUPERSONIC"
			if mach < 1.0:
				tag = "SUBSONIC"
			elif mach < 1.10:
				tag = "TRANSONIC"
			var flown: float = bp.distance_to(active_bullet.start_pos)
			var tele := "BULLET  |  MACH %.2f  |  %.0f m/s  |  %.0f m  |  %s" % [
				mach, spd, flown, tag,
			]
			# Also write last_report: _update_hud() runs every 0.08 s from the
			# same _process and re-copies last_report into the label, so setting
			# only the label made the telemetry flicker off on every fourth frame.
			last_report = tele
			hud.report_label.text = tele
	elif Time.get_ticks_msec() >= bullet_cam_hold_until:
		bullet_cam_node.current = false


func _update_rangefinder() -> void:
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(cam.global_position, cam.global_position + (-cam.global_transform.basis.z) * 1400.0)
	q.collision_mask = 1
	var hit := space.intersect_ray(q)
	if not hit.is_empty() and hit["collider"] != null and hit["collider"].has_meta("distance"):
		hud.range_label.text = "RANGE  %d m" % int(hit["collider"].get_meta("distance"))
	else:
		hud.range_label.text = ""


## Projected point of impact for the next shot, drawn as the small marker on
## the scope and as the hip-fire reticle. Re-run every other frame: a scoped
## aim swing needs 30 Hz to feel attached to the rifle, and the look-ahead
## walks up to 460 ray-cast steps for a subsonic round.
func _update_impact_marker() -> void:
	if hud == null or hud.reticle == null or cam == null:
		return
	var r = hud.reticle
	_impact_tick += 1
	if active_bullet != null or (bullet_cam_node != null and bullet_cam_node.current) or (_impact_tick % 2) != 0:
		if active_bullet != null or (bullet_cam_node != null and bullet_cam_node.current):
			if r.marker_on:
				r.marker_on = false
				r.queue_redraw()
		return
	var fwd := -cam.global_transform.basis.z
	var up := cam.global_transform.basis.y
	var ang := 0.0 if side_out else _zero_angle(zero_range)
	var dir := (fwd * cos(ang) + up * sin(ang)).normalized()
	var origin := cam.global_position + fwd * 0.05
	# The pistol is flat-sighted and uses its own short flight model; with the
	# rifle's 200 m zero the marker would predict a wild arc at 10 m.
	var la: Dictionary = Lookahead.impact(get_world_3d().direct_space_state, origin, dir,
		side_speed if side_out else gun_speed, wind, side_drag if side_out else gun_drag,
		float(Loadout.SIDE_AMMO["life"]) if side_out else float(ammo_def["life"]))
	var pt: Vector3 = la["pos"]
	var screen_pt: Vector2 = cam.unproject_position(pt)
	var vp: Vector2 = r.size
	if vp.x < 2.0:
		vp = get_viewport().get_visible_rect().size
	var on_screen: bool = screen_pt.x > -20.0 and screen_pt.y > -20.0 and screen_pt.x < vp.x + 20.0 and screen_pt.y < vp.y + 20.0
	r.marker_on = true
	r.marker_hit = bool(la["target"])
	r.marker_pos = Vector2(clampf(screen_pt.x, 26.0, vp.x - 26.0), clampf(screen_pt.y, 26.0, vp.y - 26.0))
	r.marker_clamped = not on_screen
	r.queue_redraw()


func _zero_angle(range_m: float) -> float:
	if not zero_cache.has(range_m):
		zero_cache[range_m] = Ballistics.zero_angle(gun_speed, range_m, Vector3.ZERO, gun_drag)
	return zero_cache[range_m]


func adjust_zero(step: int) -> void:
	if side_out:
		return
	zero_range = clampf(zero_range + ZERO_STEP * step, ZERO_MIN, ZERO_MAX)
	if _zero_angle(zero_range) >= 0.699:
		# Solver hit its 40 deg ceiling: this round cannot reach that far
		# (subsonic tops out ~1.0 km, the .30 ~2.07 km).
		last_report = "ZERO SET  |  %d m  |  OUT OF REACH FOR THIS ROUND" % int(zero_range)
	else:
		last_report = "ZERO SET  |  %d m" % int(zero_range)
	_update_hud()


func fire() -> void:
	if side_out:
		_fire_sidearm()
		return
	if bolt_timer > 0.0 or reload_timer > 0.0:
		return
	if ammo <= 0:
		last_report = "EMPTY  |  press R to reload"
		_update_hud()
		return
	ammo -= 1
	bolt_timer = gun_bolt_time
	shot_power = gun_power
	shot_mass = float(gun_def.get("mass_g", 9.7)) * 0.001
	shot_frag = float(ammo_def.get("frag", 1.0))
	_eject_done = false
	_recoil_age = 0.0
	_flash_t = 0.06
	_bolt_wait_cam = not aiming
	_bullet_cam_delay_until = 0
	shots_fired += 1
	if course_active:
		_course_shot_pending = true
	if mission_active:
		_mission_shot_pending = true
		mission_shots += 1
		# The report reaches each hostile at 343 m/s; a suppressor and/or
		# subsonic ammo makes it much quieter (see _mission_alert).
		var loud := 2 - int(supp_on) - int(bool(ammo_def["dry"]))
		_mission_alert(["shot_quiet", "shot_muffled", "shot_loud"][loud], player.position, null)
	if not test_mode:
		# Suppressed or subsonic rounds use the muffled report; semi-auto guns
		# cycle without the bolt clip.
		if supp_on or bool(ammo_def["dry"]):
			if sfx_supp != null:
				sfx_supp.play()
		elif sfx_shot != null:
			# Reset the pitch the sidearm borrows for its handgun crack.
			sfx_shot.pitch_scale = 1.0
			sfx_shot.play()
		_bolt_sfx_done = bool(gun_def["auto"])
		if flash_root != null:
			flash_root.rotation.z = randf_range(0.0, TAU)
			flash_root.scale = Vector3.ONE * randf_range(0.88, 1.15)
			flash_root.visible = not supp_on
	var fwd := -cam.global_transform.basis.z
	var up := cam.global_transform.basis.y
	var ang := _zero_angle(zero_range)
	var dir := (fwd * cos(ang) + up * sin(ang)).normalized()
	var origin := cam.global_position + fwd * 0.05
	if not test_mode and not aiming and viewmodel != null:
		var mz: Vector3 = viewmodel.global_transform * gun_muzzle
		Fx.muzzle_smoke(self, mz, fwd, up, cam.global_transform.basis.x)
	# Look ahead with the same flight model before the round leaves: decides
	# whether hit-only slow-motion should arm. test_mode has no physics space
	# to query and never runs the camera anyway.
	var will_hit: bool = false
	if not test_mode:
		var la: Dictionary = Lookahead.impact(get_world_3d().direct_space_state, origin, dir, gun_speed, wind, gun_drag, float(ammo_def["life"]))
		will_hit = bool(la["target"])
	var b := BulletScript.new()
	add_child(b)
	# Snapshot the wind clock at firing; test_mode keeps the fixed-wind path.
	b.setup(origin, dir, gun_speed, wind, -1.0 if test_mode else _wind_time, gun_drag)
	b.max_life = float(ammo_def["life"])
	b.struck.connect(_on_bullet_struck.bind(b))
	b.expired.connect(_on_bullet_expired.bind(b))
	# Near-miss watch: the bullet measures its own sub-step segments against
	# each standing hostile's chest (3.4 m per sub-step vs 13.7 m per 60 fps
	# frame, so a frame-level check would step straight over a close pass).
	b.near_miss.connect(_on_bullet_near_miss)
	_shot_close_call = false
	_shot_close_set.clear()
	if mission_active:
		for en in mission_enemies:
			if is_instance_valid(en) and not en.down:
				b.watchers.append({"enemy": en, "r": NEAR_PASS_R, "hit": false})
	projectiles.append(b)
	active_bullet = b
	if bullet_cam and (not hit_cam or will_hit):
		Engine.time_scale = SLOWMO_SCALE
		bullet_cam_hold_until = 0
		# Delay the cut so the first-person flash and kick are visible; the
		# switch happens in _process after 190 ms.
		_bullet_cam_delay_until = Time.get_ticks_msec() + 190
	last_report = "ROUND AWAY  |  %s  %s  |  ZERO %d m  |  WIND %.1f m/s" % [str(gun_def["name"]), str(ammo_def["name"]), int(zero_range), wind.length()]
	_update_hud()


func reload() -> void:
	if side_out:
		_side_reload()
		return
	if ammo >= gun_mag or reload_timer > 0.0:
		return
	if mission_active:
		if mission_reserve <= 0:
			last_report = "NO SPARE AMMO  |  %d ROUNDS LEFT" % ammo
			_update_hud()
			return
		# Only the rounds actually needed are drawn from the reserve.
		_reload_take = mini(mission_reserve, gun_mag - ammo)
	reload_pending = true
	reload_timer = gun_reload_time
	bolt_timer = max(bolt_timer, gun_reload_time)
	_bolt_sfx_done = true
	_bolt_wait_cam = false
	_eject_done = true
	# Lower the optic for the swap so the magazine animation is actually seen.
	# If RMB is still down when the swap finishes, _process re-scopes.
	aiming = false
	if not test_mode and sfx_reload != null:
		sfx_reload.pitch_scale = 0.96 + randf() * 0.08
		sfx_reload.play()
	last_report = "RELOADING  |  %d rounds" % gun_mag
	_update_hud()


# --- Delegates to scripts/viewmodel.gd (issue #13 split) ---
# Moved to scripts/viewmodel.gd (issue #13): thin wrapper keeps callers stable.
func _sstep(t: float) -> float:
	return view_model_h._sstep(t)


# Moved to scripts/viewmodel.gd (issue #13): thin wrapper keeps callers stable.
func _recoil_kick() -> float:
	return view_model_h._recoil_kick()


# Moved to scripts/viewmodel.gd (issue #13): thin wrapper keeps callers stable.
func _camera_recoil_pitch() -> float:
	return view_model_h._camera_recoil_pitch()


# Moved to scripts/viewmodel.gd (issue #13): thin wrapper keeps callers stable.
func _camera_recoil_yaw() -> float:
	return view_model_h._camera_recoil_yaw()


# Moved to scripts/viewmodel.gd (issue #13): thin wrapper keeps callers stable.
func _camera_recoil_roll() -> float:
	return view_model_h._camera_recoil_roll()


# Moved to scripts/viewmodel.gd (issue #13): thin wrapper keeps callers stable.
func _vm_update(delta: float) -> void:
	view_model_h._vm_update(delta)


# Moved to scripts/viewmodel.gd (issue #13): thin wrapper keeps callers stable.
func _spawn_casing() -> void:
	view_model_h._spawn_casing()


# Moved to scripts/viewmodel.gd (issue #13): thin wrapper keeps callers stable.
func _update_casings(delta: float) -> void:
	view_model_h._update_casings(delta)


func toggle_bullet_cam() -> void:
	bullet_cam = not bullet_cam
	_bullet_cam_delay_until = 0
	if not bullet_cam:
		Engine.time_scale = 1.0
		last_report = "BULLET FOLLOW  |  OFF"
		if active_bullet != null and is_instance_valid(active_bullet):
			active_bullet.set_chase_mode(false)
		if bullet_cam_node != null:
			bullet_cam_node.current = false
	elif active_bullet != null and is_instance_valid(active_bullet) and active_bullet.alive:
		# Turning follow on mid-flight picks up the round already in the air.
		Engine.time_scale = SLOWMO_SCALE
		bullet_cam_hold_until = 0
		bullet_cam_node.current = true
		active_bullet.set_chase_mode(true)
	elif not projectiles.is_empty():
		Engine.time_scale = SLOWMO_SCALE
	last_report = "BULLET FOLLOW  |  " + ("ON" if bullet_cam else "OFF")
	_update_hud()


# --- Delegates to scripts/combat.gd (issue #13 split) ---
# Moved to scripts/combat.gd (issue #13): thin wrapper keeps callers stable.
func _on_bullet_struck(result: Dictionary, b) -> void:
	combat_h._on_bullet_struck(result, b)


# Moved to scripts/combat.gd (issue #13): thin wrapper keeps callers stable.
func _on_bullet_expired(b) -> void:
	combat_h._on_bullet_expired(b)


# Moved to scripts/combat.gd (issue #13): thin wrapper keeps callers stable.
func _fx_ball(pos: Vector3, radius: float, col: Color, life: float, grow: float, alpha: float, vel: Vector3, grav: bool, gs: float, glow: float) -> void:
	combat_h._fx_ball(pos, radius, col, life, grow, alpha, vel, grav, gs, glow)


# Moved to scripts/combat.gd (issue #13): thin wrapper keeps callers stable.
func _spawn_blood(pos: Vector3, killed: bool) -> void:
	combat_h._spawn_blood(pos, killed)


# Moved to scripts/combat.gd (issue #13): thin wrapper keeps callers stable.
func _on_bullet_near_miss(en, pos: Vector3, dist: float) -> void:
	combat_h._on_bullet_near_miss(en, pos, dist)


## Per-soldier reaction to an event at `pos` (AI rewrite 2026-12-18). Sounds
## travel at 343 m/s; reaction time is added in enemy.stimulus(). Shot reports
## are capped at "suspicious" (0.6 < 0.7 combat): only close evidence starts a
## firefight. Enemy spacing is ~80-90 m, so one kill makes the neighbours stop
## and look around (heads up, often stepping out), not dive for cover.
# --- Delegates to scripts/combat.gd (issue #13 split) ---
# Moved to scripts/combat.gd (issue #13): thin wrapper keeps callers stable.
func _mission_alert(kind: String, pos: Vector3, src = null) -> void:
	combat_h._mission_alert(kind, pos, src)


# Moved to scripts/combat.gd (issue #13): thin wrapper keeps callers stable.
func _enemy_shot(en) -> void:
	await combat_h._enemy_shot(en)


# Moved to scripts/combat.gd (issue #13): thin wrapper keeps callers stable.
func _apply_target_damage(hit_root: Node3D, pos: Vector3, surface: String, gun_def: Dictionary, vel: Vector3 = Vector3.ZERO) -> void:
	combat_h._apply_target_damage(hit_root, pos, surface, gun_def, vel)


# Moved to scripts/combat.gd (issue #13): thin wrapper keeps callers stable.
func _flat_mat(color: Color, roughness: float = 0.92, metallic: float = 0.0) -> StandardMaterial3D:
	return combat_h._flat_mat(color, roughness, metallic)


# Moved to scripts/combat.gd (issue #13): thin wrapper keeps callers stable.
func _petal(piv: Node3D, center: Vector3, hinge: float, ang: float, length: float, width: float, tilt: float, mat: Material, z: float) -> void:
	combat_h._petal(piv, center, hinge, ang, length, width, tilt, mat, z)


func _spawn_marker(pos: Vector3, surface: String = "steel", normal: Vector3 = Vector3.UP) -> void:
	# Issue #5: impact burst (CPUParticles3D dust/clods/chips/sparks + flash
	# light for steel), spawned at the hit point and freed after its lifetime.
	Fx.spawn_marker(self, pos, surface, normal)


func _update_hud() -> void:
	if hud == null or hud.info_label == null:
		return
	# Wind is a vector now (the heading veers ~150 deg either side of +X), so
	# the speed is its magnitude and the arrow names the dominant component:
	# -> / <- a crosswind from the left / right, ^ tailwind, v headwind.
	var wind_dir := "->"
	if absf(wind.x) < absf(wind.z) * 0.55:
		wind_dir = "v" if wind.z > 0.0 else "^"
	elif wind.x < 0.0:
		wind_dir = "<-"
	var gust := wind.length() - Wind.BASE_SPEED * Wind.scale
	var trend := "STEADY" if test_mode else Wind.trend_at(_wind_time)
	var zoom_txt := "%s (%.1f\u00b0)" % [str(Loadout.scope(scope_index)["name"]), _scope_fov()]
	var ammo_txt := "%d / %d" % [ammo, gun_mag]
	if mission_active:
		ammo_txt += "  (+%d spare)" % mission_reserve
	var gun_txt := "%s  %s%s" % [str(gun_def.get("name", "")), str(ammo_def.get("name", "")), " +SUPP" if supp_on else ""]
	if side_out:
		gun_txt = "%s  BALL  [F RIFLE]" % str(side_def["name"])
		zoom_txt = "IRON SIGHTS"
		ammo_txt = "%d / %d" % [side_ammo, side_mag]
		if mission_active:
			ammo_txt += "  (+%d spare)" % side_reserve
	else:
		zoom_txt += " [Q/E]"
	# Crosswind on its own line: one merged WIND line ran into the centre banner.
	hud.info_label.text = "GUN    %s\nZERO   %s\nWIND   %.1f m/s %s  %s %+.1f\nCROSS  %+.1f m/s\nSCOPE  %s\nAMMO   %s\nBULLET FOLLOW  %s [B]" % [
		gun_txt, "n/a" if side_out else "%d m" % int(zero_range), wind.length(), wind_dir, trend, gust, wind.x,
		zoom_txt, ammo_txt, "ON" if bullet_cam else "OFF",
	]
	hud.set_bullet_cam(bullet_cam)
	hud.report_label.text = last_report
	if hud.stats_label != null:
		# Free practice: no clock, no round cap. The strip just keeps a running
		# tally and flags the two states that need input (empty / all down).
		var alive := 0
		for t in targets:
			if not t.has_meta("down"):
				alive += 1
		hud.stats_label.modulate = Color(1.0, 1.0, 1.0)
		if mission_active:
			# Distance is measured to the compound centre (z -455): it reads ~455 m
			# from the perch and falls as the player walks down into the valley.
			# Outposts (Stage 1): show the distance to whichever site is nearest.
			var comp_d: float = _nearest_site_dist()
			hud.stats_label.text = "FREE ROAM | HOSTILES %d/%d | OUTPOST %d m | ROUNDS %d | SCORE %d | T RESTARTS" % [
				mission_kills, mission_enemies.size(), int(round(comp_d)), ammo + mission_reserve + side_ammo + side_reserve, mission_score,
			]
		elif course_active:
			hud.stats_label.text = "QUALIFICATION | TARGET %d/%d | SCORE %d / %d | T RESTARTS" % [
				mini(course_index + 1, course_targets.size()), course_targets.size(),
				course_score, 100 * course_targets.size(),
			]
		elif alive == 0:
			hud.stats_label.text = "RANGE CLEAR | PRESS T TO RESET TARGETS"
		elif shots_fired == 0:
			hud.stats_label.text = "FREE PRACTICE | %d TARGETS UP | T RESETS RANGE" % alive
		elif ammo <= 0 and reload_timer <= 0.0:
			hud.stats_label.text = "SHOTS %d | HITS %d | EMPTY | R TO RELOAD" % [shots_fired, shots_hit]
		else:
			hud.stats_label.text = "SHOTS %d | HITS %d | LAST  %s" % [
				shots_fired, shots_hit, last_hit_summary if last_hit_summary != "" else "-",
			]


# ---------------------------------------------------------------------------
# Range reset: stands every target back up, refills the magazine and clears
# brass/spent rounds. Bound to T and the HUD button. This used to live inside
# restart_mission(), which was only reachable after the 90 s mission ended.
# ---------------------------------------------------------------------------

func reset_range(keep_course: bool = false) -> void:
	if test_mode:
		return
	_clear_mission()
	# T / RESTART during a course restarts the course; from the menu it goes
	# back to free practice.
	var resume_course := keep_course and course_active
	course_active = false
	_course_wait = 0.0
	_course_shot_pending = false
	_course_done = false
	last_hit = {}
	last_hit_summary = ""
	shots_fired = 0
	shots_hit = 0
	last_report = "RANGE RESET  |  targets up"
	ammo = gun_mag
	bolt_timer = 0.0
	reload_timer = 0.0
	reload_pending = false
	_side_reset()
	Engine.time_scale = 1.0
	if bullet_cam_node != null:
		bullet_cam_node.current = false
	active_bullet = null
	for b in projectiles:
		if is_instance_valid(b):
			b.queue_free()
	projectiles.clear()
	bullet_cam_hold_until = 0
	_bullet_cam_delay_until = 0
	aiming = false
	_bolt_sfx_done = true
	_recoil_age = -1.0
	_flash_t = 0.0
	_bolt_wait_cam = false
	_eject_done = true
	for c in casings:
		var cn = c["node"]
		if is_instance_valid(cn):
			cn.queue_free()
	casings.clear()
	if viewmodel != null:
		viewmodel.position = VM_BASE
		viewmodel.rotation = Vector3.ZERO
		if flash_root != null:
			flash_root.visible = false
		if flash_light != null:
			flash_light.light_energy = 0.0
		if bolt_root != null:
			bolt_root.position = BOLT_BASE
			bolt_root.rotation = Vector3.ZERO
		if mag_root != null:
			mag_root.position = MAG_BASE
			mag_root.rotation = Vector3.ZERO
		if gun_skin != null:
			gun_skin.pose(Vector3.ZERO, Vector3.ZERO, 0.0)
		if hand_r_root != null:
			hand_r_root.position = Vector3(-0.004, -0.214, 0.250)
			hand_r_root.rotation = Vector3.ZERO
	for t in targets:
		var piv = t.get_meta("pivot", null)
		if piv != null and is_instance_valid(piv):
			piv.rotation.x = 0.0
		if t.has_meta("fall_t"):
			t.remove_meta("fall_t")
		if t.has_meta("down"):
			t.remove_meta("down")
		# The course hides the plates it is not using; put them all back.
		t.visible = true
		_set_target_active(t, true)
	if hud != null and hud.reticle != null:
		hud.reticle.hit_t = 0.0
	_update_hud()
	if resume_course:
		_course_begin()


# ---------------------------------------------------------------------------
# Headless self-test: run with `-- --selftest`. Proves the ballistics solver,
# gravity drop, wind drift and one real physics ray-cast hit on the 200 m target.
# ---------------------------------------------------------------------------

func _run_selftest() -> void:
	await Selftest.new(self).run()
