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


func _setup_environment() -> void:
	# True skybox: Poly Haven CC0 HDR panorama (Citrus Orchard Pure Sky, 4k)
	# wrapped on a sky dome and yaw-rotated so its photographed sun sits at
	# the DirectionalLight's azimuth (-44 deg -> yaw 3.0369 rad). Replaces the
	# old procedural noise-cloud shader, which read as overlapping PNG skies.
	# The same sky still feeds ambient light and reflections, so metal rifle
	# and scope surfaces pick up the sky tint instead of going black.
	var env := Environment.new()
	_env = env
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	var sky_sh := Shader.new()
	sky_sh.code = Shaders.SKY_SHADER
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = sky_sh
	sky_mat.set_shader_parameter("panorama", load("res://assets/sky/citrus_orchard_4k.hdr"))
	sky_mat.set_shader_parameter("yaw", 3.0369)
	sky_mat.set_shader_parameter("energy", 1.0)
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.52
	env.ambient_light_sky_contribution = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.10
	env.tonemap_white = 5.5
	env.fog_enabled = true
	env.fog_light_color = Color(0.72, 0.76, 0.80)
	env.fog_light_energy = 1.0
	env.fog_sun_scatter = 0.36
	env.fog_density = 0.00011
	env.fog_aerial_perspective = 0.46
	env.fog_sky_affect = 0.20
	# Compatibility/Web ignores some of these, but where glow runs it gives
	# the sun, muzzle flash and markers a soft HDR bloom instead of hard discs.
	env.glow_enabled = true
	env.glow_intensity = 0.30
	env.glow_strength = 0.9
	env.glow_bloom = 0.06
	env.glow_hdr_threshold = 1.05
	# Forward+ (the Windows exe) only; the Compatibility web harness ignores
	# them. Contact shadows under rocks, props and buildings, plus bounce light.
	env.ssao_enabled = true
	env.ssao_radius = 1.6
	env.ssao_intensity = 1.6
	env.ssil_enabled = true
	env.ssil_intensity = 0.6
	env.adjustment_enabled = true
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.09
	env.adjustment_saturation = 1.10
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	# Sun dropped 32 -> 27 deg and swung 6 deg further round so shadows run
	# longer across the slopes and the light rakes the terrain instead of
	# sitting on top of it; colour warmed a notch to match.
	sun.rotation_degrees = Vector3(-27.0, -44.0, 0.0)
	sun.light_color = Color(1.0, 0.86, 0.68)
	sun.light_energy = 1.60
	sun.light_specular = 0.8
	sun.shadow_enabled = true
	sun.shadow_bias = 0.04
	sun.shadow_normal_bias = 1.6
	# Four cascades out to 520 m: the 100-400 m targets keep contact shadows
	# without spending the whole shadow map on the empty field beyond them.
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 690.0
	sun.directional_shadow_split_1 = 0.08
	sun.directional_shadow_split_2 = 0.22
	sun.directional_shadow_split_3 = 0.50
	sun.directional_shadow_blend_splits = true
	add_child(sun)
	# Kept for the quality preset (scripts/settings.gd apply_quality).
	_sun = sun


func _bark_mat() -> StandardMaterial3D:
	# Trunks were one flat brown (0.21/0.15/0.095) with no surface at all; the
	# user asked for better trees. CC0 Poly Haven pine_bark (2k + normal map),
	# local triplanar so the procedural cylinders need no UVs, ~0.6 m per tile.
	var m := StandardMaterial3D.new()
	m.albedo_texture = load("res://assets/textures/bark_albedo.jpg")
	# v117 capture: 0.92 tint read as pale tan in sunlight; darkened to bark brown.
	m.albedo_color = Color(0.55, 0.46, 0.38)
	m.normal_enabled = true
	m.normal_texture = load("res://assets/textures/bark_normal.jpg")
	m.normal_scale = 1.4
	m.uv1_triplanar = true
	m.uv1_scale = Vector3(1.7, 1.0, 1.7)
	m.roughness = 0.96
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


func _mat(color: Color, roughness: float = 0.92, metallic: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic = metallic
	return m


func _weather_mat(sh: Shader, base: Color, mode: int, stain: Color, rough: float, rust: Color) -> ShaderMaterial:
	# One ShaderMaterial per base surface sharing the WEATHER_SHADER code; the
	# `mode` uniform picks concrete / roof / gravel / tarmac.
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("base_color", base)
	m.set_shader_parameter("mode", mode)
	m.set_shader_parameter("stain_color", stain)
	m.set_shader_parameter("rust_color", rust)
	m.set_shader_parameter("roughness", rough)
	# Photo texture per mode: concrete / corrugated roof / gravel / tarmac.
	Shaders.bind(m, "w", ["concrete", "roof", "gravel", "asphalt"][mode], true)
	m.set_shader_parameter("tex_scale", [0.45, 0.5, 0.8, 0.35][mode])
	return m


func _box(parent: Node, size: Vector3, pos: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


func _cyl(parent: Node, radius: float, height: float, pos: Vector3, rot_deg: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 10
	mesh.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


func _limb(parent: Node, a: Vector3, b: Vector3, r_a: float, r_b: float, mat: Material) -> MeshInstance3D:
	# Tapered capsule-like cylinder aligned between two viewmodel-local points,
	# used for jacket sleeves so the rifle no longer floats in the bottom corner.
	var y := (b - a).normalized()
	var x := y.cross(Vector3.FORWARD)
	if x.length() < 0.001:
		x = y.cross(Vector3.RIGHT)
	x = x.normalized()
	var z := x.cross(y).normalized()
	var mesh := CylinderMesh.new()
	mesh.top_radius = r_b
	mesh.bottom_radius = r_a
	mesh.height = (b - a).length()
	mesh.radial_segments = 12
	mesh.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.transform = Transform3D(Basis(x, y, z), (a + b) * 0.5)
	parent.add_child(mi)
	return mi


func _ball(parent: Node, radius: float, pos: Vector3, mat: Material, scl: Vector3 = Vector3.ONE) -> MeshInstance3D:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 10
	mesh.rings = 6
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.scale = scl
	parent.add_child(mi)
	return mi


func _plate_box(parent: Node, size: Vector3, pos: Vector3, mat: Material, edge: Material, core: Material) -> void:
	# A slightly larger dark plate 5 cm behind the silhouette acts as a
	# painted border, so the beige target separates from the pale sky even at
	# 800 m. Both are subdivided Pierce parts: a hit deletes real cells and
	# builds the torn wall through the thickness instead of painting a disc.
	var esize := Vector3(size.x + 0.055, size.y + 0.055, 0.07)
	# The backing plate is cut 1.5x wider than the skin so the opening reads
	# as a real see-through hole instead of a deep tunnel.
	for def in [[esize, Vector3(pos.x, pos.y, pos.z - 0.052), edge, 1.5], [size, pos, mat, 1.0]]:
		var pm := MeshInstance3D.new()
		pm.material_override = def[2]
		pm.position = def[1]
		pm.set_meta("pk", "plate")
		pm.set_meta("size", def[0])
		pm.set_meta("holes", [])
		pm.set_meta("spall", 1.0)
		pm.set_meta("hmul", def[3])
		pm.set_meta("core_mat", core)
		parent.add_child(pm)
		Pierce.rebuild(pm)


func _build_range() -> void:
	# The flat range lives under one node: the mission's mountain map hides
	# it wholesale (plates, boards, windsocks, trees, ground, ridge lines).
	range_root = Node3D.new()
	range_root.name = "RangeWorld"
	add_child(range_root)
	var rw: Node = range_root
	_mat_plate = StandardMaterial3D.new()
	_mat_plate.albedo_color = Color(0.72, 0.68, 0.57)
	_mat_plate.roughness = 0.80
	_mat_plate.rim_enabled = true
	_mat_plate.rim = 0.35
	_mat_plate.rim_tint = 0.35
	_mat_wood = _mat(Color(0.31, 0.205, 0.12), 0.72)
	_mat_metal = _mat(Color(0.10, 0.11, 0.115), 0.48, 0.45)
	var wood_dark := _mat(Color(0.17, 0.115, 0.075), 0.82)
	var wood_light := _mat(Color(0.40, 0.275, 0.16), 0.70)
	var white := _mat(Color(0.88, 0.87, 0.80), 0.72)
	var orange := _mat(Color(0.88, 0.32, 0.11), 0.75)
	var ink := _mat(Color(0.055, 0.06, 0.065), 0.65, 0.25)
	var bag_mats := [
		_mat(Color(0.50, 0.42, 0.29), 0.98),
		_mat(Color(0.58, 0.50, 0.36), 0.98),
		_mat(Color(0.43, 0.36, 0.25), 0.98),
	]
	var trunk_mat := _bark_mat()
	var leaf_sh := Shader.new()
	leaf_sh.code = Shaders.LEAF_SHADER
	var leaf_mats := []
	var leaf_pairs := [
		[Color(0.042, 0.078, 0.038), Color(0.115, 0.185, 0.082)],
		[Color(0.055, 0.105, 0.045), Color(0.155, 0.230, 0.100)],
		[Color(0.070, 0.125, 0.052), Color(0.185, 0.265, 0.112)],
	]
	for pair in leaf_pairs:
		var lsm := ShaderMaterial.new()
		lsm.shader = leaf_sh
		lsm.set_shader_parameter("leaf_dark", pair[0])
		lsm.set_shader_parameter("leaf_light", pair[1])
		leaf_mats.append(lsm)
	# Range rocks were flat StandardMaterial colours (read as smooth pale blobs
	# in the v116 capture); now the photo-textured ROCK_SHADER like the mission.
	var stone_mats := []
	var range_rsh := Shader.new()
	range_rsh.code = Shaders.ROCK_SHADER
	for pair in [[Color(0.170, 0.162, 0.148), Color(0.400, 0.385, 0.350)], [Color(0.125, 0.120, 0.112), Color(0.300, 0.292, 0.272)]]:
		var rm := ShaderMaterial.new()
		rm.shader = range_rsh
		Shaders.bind(rm, "rock", "rock", true)
		rm.set_shader_parameter("rock_dark", pair[0])
		rm.set_shader_parameter("rock_light", pair[1])
		stone_mats.append(rm)

	# Ground uses a world-space shader instead of a flat green colour: large
	# mottled patches, dry golden areas, fine noise, an 8 m mown firing lane
	# with mowing stripes, and a worn dirt footpath down its centre.
	var ground_mesh := PlaneMesh.new()
	ground_mesh.size = Vector2(5000.0, 5000.0)
	var ground_mat := ShaderMaterial.new()
	var ground_sh := Shader.new()
	ground_sh.code = Shaders.GROUND_SHADER
	ground_mat.shader = ground_sh
	Shaders.bind(ground_mat, "grass", "grass")
	Shaders.bind(ground_mat, "trail", "trail")
	ground_mesh.material = ground_mat
	var gm := MeshInstance3D.new()
	gm.mesh = ground_mesh
	rw.add_child(gm)
	var gb := StaticBody3D.new()
	gb.collision_layer = 1
	gb.collision_mask = 0
	gb.set_meta("surface", "dirt")
	var gcs := CollisionShape3D.new()
	var gshape := BoxShape3D.new()
	gshape.size = Vector3(5000.0, 0.4, 5000.0)
	gcs.shape = gshape
	gcs.position = Vector3(0.0, -0.2, 0.0)
	gb.add_child(gcs)
	rw.add_child(gb)
	_range_ground_body = gb

	# Firing deck: individual planks over a dark underlay, with a front beam,
	# instead of one big flat box.
	_box(rw, Vector3(9.1, 0.10, 5.0), Vector3(0.0, -0.07, 1.0), wood_dark)
	for i in 10:
		var pm: Material = _mat_wood if (i % 3 != 1) else wood_light
		_box(rw, Vector3(0.86, 0.06, 5.0), Vector3(-4.02 + float(i) * 0.893, -0.015, 1.0), pm)
	_box(rw, Vector3(9.12, 0.13, 0.13), Vector3(0.0, -0.04, -1.50), wood_dark)

	# Sandbag barricades: three staggered rows of flattened capsule bags.
	var bag_rng := RandomNumberGenerator.new()
	bag_rng.seed = 4417
	for side in [-1.0, 1.0]:
		for row in 3:
			var count := 5 if row < 2 else 4
			for k in count:
				var bx: float = side * (1.56 + float(k) * 0.60 + (0.24 if (row % 2 == 1) else 0.0))
				var bag_mat: Material = bag_mats[bag_rng.randi() % bag_mats.size()]
				_add_bag(rw, Vector3(bx, 0.145 + float(row) * 0.235, -0.48 + bag_rng.randf_range(-0.025, 0.025)),
					bag_rng.randf_range(-9.0, 9.0), bag_mat, bag_rng.randf_range(0.96, 1.04))
	# Timber table and green ammunition crate on the right of the deck.
	_box(rw, Vector3(1.10, 0.10, 0.62), Vector3(1.9, 0.74, 0.8), wood_light)
	for lx in [1.46, 2.34]:
		for lz in [0.58, 1.02]:
			_box(rw, Vector3(0.07, 0.70, 0.07), Vector3(lx, 0.35, lz), wood_dark)
	_box(rw, Vector3(0.80, 0.26, 0.40), Vector3(1.9, 0.92, 0.8), _mat(Color(0.20, 0.25, 0.15), 0.86))
	_box(rw, Vector3(0.82, 0.035, 0.42), Vector3(1.9, 1.055, 0.8), _mat(Color(0.13, 0.16, 0.10), 0.8))

	# Windsocks on the right show the wind at each target line. Each sock hangs
	# from a pivot at the pole top so droop, stretch and flutter can follow the
	# same wind model the bullets feel downrange. Five tapered stripes.
	for d in TARGET_DISTS:
		var z: float = -d
		_cyl(rw, 0.055, 4.6, Vector3(15.0, 2.3, z), Vector3.ZERO, white)
		_cyl(rw, 0.11, 0.20, Vector3(15.0, 0.10, z), Vector3.ZERO, _mat(Color(0.22, 0.22, 0.21), 0.9))
		var pivot := Node3D.new()
		pivot.position = Vector3(15.0, 4.15, z)
		pivot.set_meta("phase", d * 0.013)
		pivot.set_meta("range", d)
		rw.add_child(pivot)
		for si in 5:
			var w: float = 0.56 - float(si) * 0.048
			var seg_mat: Material = orange if (si % 2 == 0) else white
			_box(pivot, Vector3(0.31, w, 0.045), Vector3(0.17 + float(si) * 0.305, -float(si) * 0.018, 0.0), seg_mat)
		flags.append(pivot)

	# Distance boards beside the lane; both sides, just in front of each target.
	for d in TARGET_DISTS:
		_add_range_sign(d, -1.0, wood_dark, white, ink)
		_add_range_sign(d, 1.0, wood_dark, white, ink)

	# Trees: a mix of layered conifers and clustered broadleaf crowns, with
	# colour variation, instead of one lollipop sphere per trunk.
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261217
	for i in 150:
		var side := -1.0 if (i % 2 == 0) else 1.0
		var tx := side * rng.randf_range(22.0, 165.0)
		var tz := -rng.randf_range(20.0, 2150.0)
		var kind := 0 if (i % 5 != 0) else 1
		_add_tree(rw, kind, Vector3(tx, 0.0, tz), rng.randf_range(1.0, 1.85), trunk_mat, leaf_mats, rng, _range_solids)
	# Low bushes just off the mown lane so the mid-ground is not bare.
	for i in 44:
		var bside := -1.0 if (i % 2 == 0) else 1.0
		var bx2 := bside * rng.randf_range(5.2, 19.0)
		var bz2 := -rng.randf_range(4.0, 90.0)
		_add_tree(rw, 1, Vector3(bx2, 0.0, bz2), rng.randf_range(0.20, 0.36), trunk_mat, leaf_mats, rng)

	# Low rocks along the lane shoulders break up the ground plane.
	for i in 20:
		var rx := rng.randf_range(4.2, 13.0) * (-1.0 if (i % 2 == 0) else 1.0)
		var rz := -rng.randf_range(3.0, 120.0)
		var size := Vector3(rng.randf_range(0.30, 0.85), rng.randf_range(0.18, 0.42), rng.randf_range(0.30, 0.85))
		_add_rock(rw, Vector3(rx, size.y * 0.32, rz), size, stone_mats[i % 2], rng.randf() * TAU, _range_solids)
	_add_range_props(rw)

	# Two layered ridge lines around the horizon. Fog and distance turn the far
	# one blue-grey; the near one stays dark green, replacing the old pyramids.
	var ridge_near := _mat(Color(0.16, 0.215, 0.165), 1.0)
	ridge_near.cull_mode = BaseMaterial3D.CULL_DISABLED
	ridge_near.rim_enabled = false
	var ridge_far := _mat(Color(0.32, 0.40, 0.455), 1.0)
	ridge_far.cull_mode = BaseMaterial3D.CULL_DISABLED
	ridge_far.rim_enabled = false
	# Ridges moved back from 1080/1600 m (2026-12-18): the old near ridge cut
	# across the lane at 1080 m and walled off every target past 800 m.
	_build_ridge(rw, 2600.0, 2900.0, 3250.0, 70.0, 95.0, 1.7, ridge_near)
	_build_ridge(rw, 3300.0, 3700.0, 4300.0, 130.0, 140.0, 4.3, ridge_far)

	# Grass tufts around the deck and down the lane shoulders.
	if not test_mode:
		var grass_mat := ShaderMaterial.new()
		var grass_sh := Shader.new()
		grass_sh.code = Shaders.GRASS_SHADER
		grass_mat.shader = grass_sh
		_foliage_mats.append(grass_mat)
		_build_grass_tufts(grass_mat)


func _add_range_props(rw: Node3D) -> void:
	# More things to shoot at (2026-12-18): plinking props off the target lane
	# (x = 0 carries the plates, signs sit at +-8.15), close bottles/cans for
	# warm-up, jugs and melons mid-range, swinging gongs out to 700 m.
	var rows := [
		[25.0, -1.0, ["bottle", "bottle", "bottle"]], [25.0, 1.0, ["can", "can", "can"]],
		[50.0, -1.0, ["melon", "jug"]], [50.0, 1.0, ["bottle", "can"]],
		[100.0, -1.0, ["jug", "bottle"]], [100.0, 1.0, ["melon", "can"]],
		[200.0, -1.0, ["bottle", "jug"]], [200.0, 1.0, ["melon"]],
		[300.0, 1.0, ["jug", "melon"]],
	]
	for row in rows:
		var dz: float = row[0]
		var sd: float = row[1]
		var ks: Array = row[2]
		for i in ks.size():
			Props.add(self, rw, ks[i], Vector3(sd * (3.0 + 0.6 * i), 0.0, -dz + 0.3), _range_solids, 1.0)
	for g in [[150.0, -4.6], [350.0, 4.6], [500.0, -4.6], [700.0, 4.6]]:
		Props.add(self, rw, "gong", Vector3(g[1], 0.0, -g[0] + 0.3), _range_solids)
	for dd in [[400.0, -5.2], [400.0, 5.2], [600.0, -5.2]]:
		Props.add(self, rw, "drum", Vector3(dd[1], 0.0, -dd[0]), _range_solids)


func _add_mission_props(r: Node3D) -> void:
	# Mission base clutter that reacts like the range props. Colliders start
	# off (layer 0) with the rest of the base and come on with the map.
	for d in [Vector3(-123.0, 0.0, -621.0), Vector3(-122.2, 0.0, -621.8), Vector3(-123.3, 0.0, -622.6)]:
		Props.add(self, r, "drum", d, _base_solids, 0.0, false)
	Props.add(self, r, "bottle", Vector3(-123.0, 0.88, -621.0), _base_solids, 0.0, false)
	Props.add(self, r, "can", Vector3(-122.2, 0.88, -621.8), _base_solids, 0.0, false)
	for x in [82.0, 86.5, 91.0, 97.0]:
		Props.add(self, r, "can" if int(x) % 2 == 0 else "bottle", Vector3(x, 1.2, -662.0), _base_solids, 0.0, false)
	Props.add(self, r, "jug", Vector3(-85.0, 0.0, -557.0), _base_solids, 0.0, false)
	Props.add(self, r, "jug", Vector3(-84.4, 0.0, -557.3), _base_solids, 0.0, false)


func _add_bag(parent: Node, pos: Vector3, yaw: float, mat: Material, scale_f: float = 1.0) -> void:
	# Capsule axis is local Y; rotating 90 degrees around Z lays the bag along X.
	# Local X then points up, so scaling it 0.72 flattens the bag vertically.
	var cm := CapsuleMesh.new()
	cm.radius = 0.16
	cm.height = 0.62
	cm.radial_segments = 10
	cm.rings = 4
	var mi := MeshInstance3D.new()
	mi.mesh = cm
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = Vector3(0.0, yaw, 90.0)
	mi.scale = Vector3(0.72, scale_f, 0.88)
	parent.add_child(mi)


func _add_range_sign(d: float, side: float, wood: Material, board: Material, dark: Material) -> void:
	var root := Node3D.new()
	root.position = Vector3(side * 8.15, 0.0, -d + 1.2)
	range_root.add_child(root)
	# Layers are stacked with 9-15 cm of depth clearance and the label floats
	# 9 cm in front of the board; the old 4-7 mm gaps z-fought at 200 m+.
	_box(root, Vector3(0.10, 1.12, 0.10), Vector3(0.0, 0.56, -0.32), wood)
	_box(root, Vector3(1.36, 0.72, 0.04), Vector3(0.0, 1.22, -0.14), dark)
	_box(root, Vector3(1.26, 0.62, 0.06), Vector3(0.0, 1.22, 0.0), board)
	var l := Label3D.new()
	l.text = "%d m" % int(d)
	l.font_size = 96
	l.pixel_size = 0.0041
	l.outline_size = 13
	l.modulate = Color(0.90, 0.86, 0.72)
	l.outline_modulate = Color(0.06, 0.05, 0.04)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.position = Vector3(0.0, 1.22, 0.12)
	l.double_sided = false
	# Linear filtering + mipmaps: the default nearest sampling made 200-800 m
	# sign digits shimmer and look like broken squares in the tight scope.
	l.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	root.add_child(l)
	# Ballistic surface: the sign board is wood, so an off-lane round that clips
	# a sign gets a wood impact instead of passing through empty space.
	var sb := StaticBody3D.new()
	sb.collision_layer = 1
	sb.collision_mask = 0
	sb.set_meta("surface", "wood")
	var scs := CollisionShape3D.new()
	var sbox := BoxShape3D.new()
	sbox.size = Vector3(1.30, 0.66, 0.10)
	scs.shape = sbox
	scs.position = Vector3(0.0, 1.22, -0.05)
	sb.add_child(scs)
	root.add_child(sb)


func _build_ridge(parent: Node, r_in: float, r_mid: float, r_out: float, base_h: float, amp: float, phase: float, mat: Material) -> void:
	var segs := 96
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hs: Array[float] = []
	hs.resize(segs + 1)
	for i in segs + 1:
		var a := TAU * float(i) / float(segs)
		var h := base_h + amp * (0.55 + 0.26 * sin(a * 3.0 + phase) + 0.14 * sin(a * 7.0 + phase * 2.0) + 0.09 * sin(a * 13.0 + phase * 3.0))
		hs[i] = h
	for i in segs:
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var n0 := Vector3(cos(a0), 0.0, sin(a0))
		var n1 := Vector3(cos(a1), 0.0, sin(a1))
		var v0i := n0 * r_in + Vector3(0.0, -8.0, 0.0)
		var v1i := n1 * r_in + Vector3(0.0, -8.0, 0.0)
		var v0m := n0 * r_mid + Vector3(0.0, hs[i], 0.0)
		var v1m := n1 * r_mid + Vector3(0.0, hs[i + 1], 0.0)
		var v0o := n0 * r_out + Vector3(0.0, -8.0, 0.0)
		var v1o := n1 * r_out + Vector3(0.0, -8.0, 0.0)
		var norm0 := Vector3(-cos(a0), 0.72, -sin(a0)).normalized()
		var norm1 := Vector3(-cos(a1), 0.72, -sin(a1)).normalized()
		for tri in [[v0i, norm0, v1i, norm1, v1m, norm1], [v0i, norm0, v1m, norm1, v0m, norm0],
				[v0m, norm0, v1m, norm1, v1o, norm1], [v0m, norm0, v1o, norm1, v0o, norm0]]:
			for k in 3:
				st.set_normal(tri[k * 2 + 1])
				st.add_vertex(tri[k * 2])
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)


func _draw_ellipse(img: Image, cx: float, cy: float, rx: float, ry: float, ang: float, col: Color) -> void:
	var cc := cos(ang)
	var ss := sin(ang)
	var r := maxf(rx, ry) + 1.0
	var x0 := clampi(int(cx - r), 0, img.get_width() - 1)
	var x1 := clampi(int(cx + r), 0, img.get_width() - 1)
	var y0 := clampi(int(cy - r), 0, img.get_height() - 1)
	var y1 := clampi(int(cy + r), 0, img.get_height() - 1)
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var dx := float(x) + 0.5 - cx
			var dy := float(y) + 0.5 - cy
			var u := (dx * cc + dy * ss) / rx
			var v := (-dx * ss + dy * cc) / ry
			if u * u + v * v <= 1.0:
				img.set_pixel(x, y, col)


func _leaf_card_texture(broad: bool) -> ImageTexture:
	# Foliage cards replace the "plastic blob" read of the sphere crowns: a
	# 128x128 alpha-scissored atlas of overlapping leaves (or a fir spray) laid
	# over the solid core, so silhouettes break up and light passes through.
	var key := "broad" if broad else "needle"
	if _leaf_card_tex.has(key):
		return _leaf_card_tex[key]
	var rng := RandomNumberGenerator.new()
	rng.seed = 730117 if broad else 4411
	# Drawn at 4x (512 px, coordinates below stay in the old 128 px units)
	# with mipmaps: 128 px cards read blurry up close and shimmered at range.
	var n := 512
	var k4 := 4.0
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	if broad:
		# 130 smaller leaves (was 56 big blobs) with a dark rim and a pale
		# midrib, so each card reads as individual leaves rather than a
		# camouflage pattern of ovals.
		for k in 130:
			var cx := rng.randf_range(7.0, 121.0)
			var cy := rng.randf_range(7.0, 121.0)
			var rx := rng.randf_range(5.0, 10.5)
			var ry := rx * rng.randf_range(0.38, 0.56)
			var g := rng.randf_range(0.26, 0.56)
			var rot := rng.randf() * PI
			_draw_ellipse(img, cx * k4, cy * k4, (rx + 0.7) * k4, (ry + 0.6) * k4, rot, Color(g * 0.40, g * 0.55, g * 0.28, 1.0))
			_draw_ellipse(img, cx * k4, cy * k4, rx * k4, ry * k4, rot, Color(g * 0.74, g, g * 0.50, 1.0))
			_draw_ellipse(img, (cx + cos(rot) * rx * 0.25) * k4, (cy + sin(rot) * rx * 0.25) * k4, rx * 0.55 * k4, ry * 0.45 * k4, rot, Color(g * 0.86, g * 1.12, g * 0.58, 1.0))
			_draw_ellipse(img, cx * k4, cy * k4, rx * 0.92 * k4, 0.35 * k4, rot, Color(g * 1.05, g * 1.25, g * 0.70, 1.0))
	else:
		# Fir spray: brown stem along +x, needles swept forward from it.
		_draw_ellipse(img, 256.0, 256.0, 224.0, 9.6, 0.0, Color(0.24, 0.18, 0.11, 1.0))
		# 300 thinner needles (was 150 at 1.6 px) for a dense, fine fir spray.
		for k in 300:
			var t := rng.randf_range(0.03, 0.80)
			var sx := 6.0 + t * 114.0
			var sy := 64.0 + rng.randf_range(-1.5, 1.5)
			var side := 1.0 if rng.randf() < 0.5 else -1.0
			var a := side * rng.randf_range(0.60, 1.05) + rng.randf_range(-0.12, 0.12)
			var ln := rng.randf_range(13.0, 21.0) * (1.0 - 0.35 * t)
			var g := rng.randf_range(0.26, 0.47)
			_draw_ellipse(img, (sx + cos(a) * ln * 0.5) * k4, (sy + sin(a) * ln * 0.5) * k4, ln * 0.5 * k4, 1.15 * k4, a, Color(g * 0.70, g, g * 0.48, 1.0))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_leaf_card_tex[key] = tex
	return tex


func _leaf_card_mat(leaf_mat: Material, variant: int, broad: bool) -> ShaderMaterial:
	var key := "%d:%d:%s" % [leaf_mat.get_instance_id(), variant, str(broad)]
	if _leaf_card_mats.has(key):
		return _leaf_card_mats[key]
	if _leaf_card_shader == null:
		_leaf_card_shader = Shader.new()
		_leaf_card_shader.code = Shaders.LEAF_CARD_SHADER
	var d: Color = leaf_mat.get_shader_parameter("leaf_dark")
	var l: Color = leaf_mat.get_shader_parameter("leaf_light")
	var base := Color((d.r + l.r) * 0.5, (d.g + l.g) * 0.5, (d.b + l.b) * 0.5) * 3.4
	if variant == 1:
		base = Color(base.r * 1.20, base.g * 1.02, base.b * 0.82)
	elif variant == 2:
		base = Color(base.r * 0.84, base.g * 1.04, base.b * 1.04)
	# ShaderMaterial instead of StandardMaterial3D so the cards can share the
	# grass wind field: LEAF_CARD_SHADER reproduces the old atlas + vertex-colour
	# tint, 0.45 alpha scissor, two-sided lighting and backlight, and adds a
	# gentle crown sway anchored at the trunk.
	var m := ShaderMaterial.new()
	m.shader = _leaf_card_shader
	m.set_shader_parameter("card_tex", _leaf_card_texture(broad))
	m.set_shader_parameter("tint_color", base)
	m.set_shader_parameter("backlight_color", Color(0.18, 0.24, 0.09))
	_leaf_card_mats[key] = m
	_foliage_mats.append(m)
	return m


func _card_quad(st: SurfaceTool, c: Vector3, n: Vector3, u_hint: Vector3, hw: float, hh: float, col: Color) -> void:
	# Orthonormal frame from the card normal and a hint axis; two triangles with
	# the full 0..1 UV square and a flat normal pointing out of the crown.
	var u := u_hint - n * u_hint.dot(n)
	if u.length_squared() < 0.0001:
		u = Vector3.RIGHT
	u = u.normalized()
	var v := n.cross(u).normalized()
	var p00 := c - u * hw - v * hh
	var p10 := c + u * hw - v * hh
	var p11 := c + u * hw + v * hh
	var p01 := c - u * hw + v * hh
	for p in [[p00, Vector2(0.0, 1.0)], [p10, Vector2(1.0, 1.0)], [p11, Vector2(1.0, 0.0)], [p00, Vector2(0.0, 1.0)], [p11, Vector2(1.0, 0.0)], [p01, Vector2(0.0, 0.0)]]:
		st.set_color(col)
		st.set_normal(n)
		st.set_uv(p[1])
		st.add_vertex(p[0])


func _leaf_card_mesh(kind: int, rng: RandomNumberGenerator) -> ArrayMesh:
	# Cards sit ON the crown surface facing outward (not buried in the core), so
	# they shingle over the solid blob and break its smooth silhouette.
	# Denser crowns use a private RNG and then burn the old draw count (240
	# conifer / 340 broadleaf) on the shared one, so tree placement and every
	# selftest sightline stay exactly where they were.
	var lr := RandomNumberGenerator.new()
	lr.seed = rng.state
	for _i in (240 if kind == 0 else 340):
		rng.randf()
	rng = lr
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if kind == 0:
		# Conifer: shingles laid flush on each cone tier. Radius follows the
		# cone (rr*(1-frac)) and the normal leans out to match the tier slope,
		# so the cards hug the surface instead of standing out as fins.
		var tiers := [[2.25, 2.10, 2.35], [2.02, 1.95, 3.32], [1.70, 1.85, 4.26], [1.35, 1.75, 5.18], [0.96, 1.65, 6.06], [0.55, 1.55, 6.90]]
		for ti in tiers.size():
			var rr: float = tiers[ti][0]
			var hh: float = tiers[ti][1]
			var yb: float = tiers[ti][2] - hh * 0.5
			for bi in 8:
				var a := TAU * float(bi) / 8.0 + rng.randf_range(-0.18, 0.18) + float(ti) * 0.35
				var frac := rng.randf_range(0.02, 0.20)
				var y := yb + hh * frac
				var rad := rr * (1.0 - frac) * 1.03
				var dir := Vector3(cos(a), 0.0, sin(a))
				var c := dir * rad + Vector3(0.0, y, 0.0)
				var nrm := (dir * hh + Vector3(0.0, rr, 0.0)).normalized()
				var w := rr * (1.0 - frac) * rng.randf_range(0.64, 0.86)
				var h := hh * rng.randf_range(0.26, 0.38)
				var bright := clampf(0.52 + 0.40 * float(ti) / 5.0 + rng.randf_range(-0.09, 0.09), 0.36, 1.0)
				_card_quad(st, c, nrm, Vector3.UP, w, h, Color(bright, bright, bright, 1.0))
			# Drooping branch sprays poking out past the cone (12 per tier, up
			# to 35 % beyond its radius) give the fir a ragged, branchy outline
			# instead of six smooth stacked cones.
			for bj in 12:
				var a3 := TAU * float(bj) / 12.0 + rng.randf_range(-0.22, 0.22) + float(ti) * 0.9
				var fr := rng.randf_range(0.05, 0.45)
				var d3 := Vector3(cos(a3), 0.0, sin(a3))
				var out := rr * (1.0 - fr) * rng.randf_range(0.95, 1.35)
				var c3 := d3 * out * 0.62 + Vector3(0.0, yb + hh * fr - out * 0.10, 0.0)
				var n3 := (Vector3(0.0, 1.0, 0.0) + d3 * rng.randf_range(0.15, 0.45)).normalized()
				var b3 := clampf(0.45 + 0.45 * float(ti) / 5.0 + rng.randf_range(-0.10, 0.10), 0.32, 1.0)
				_card_quad(st, c3, n3, d3, out * 0.62, rng.randf_range(0.22, 0.34) * (1.0 + 0.3 * float(5 - ti) / 5.0), Color(b3, b3, b3, 1.0))
		# Leader spray at the tip.
		_card_quad(st, Vector3(0.0, 7.55, 0.0), Vector3(1.0, 0.0, 0.0), Vector3.UP, 0.18, 0.45, Color(1.0, 1.0, 1.0, 1.0))
		_card_quad(st, Vector3(0.0, 7.55, 0.0), Vector3(0.0, 0.0, 1.0), Vector3.UP, 0.18, 0.45, Color(1.0, 1.0, 1.0, 1.0))
	else:
		# Broadleaf: 26 tilted leaf cards on a shell outside the clump spheres
		# (clumps reach ~3.0 m from the trunk, so the shell sits at 2.6 m).
		# 80 cards (was 34) on a 0.8-1.12 shell so the crown has depth and a
		# broken silhouette instead of a thin skin of quads.
		for j in 80:
			var a2 := rng.randf() * TAU
			var up := rng.randf_range(-0.72, 0.86)
			var dirv := Vector3(cos(a2), up, sin(a2)).normalized()
			var sh := rng.randf_range(0.80, 1.12)
			var c := Vector3(dirv.x * 2.45 * sh, 4.90 + dirv.y * 2.05 * sh, dirv.z * 2.20 * sh) + Vector3(rng.randf_range(-0.25, 0.25), rng.randf_range(-0.25, 0.25), rng.randf_range(-0.25, 0.25))
			var nrm := (dirv + Vector3(rng.randf_range(-0.25, 0.25), rng.randf_range(0.05, 0.30), rng.randf_range(-0.25, 0.25))).normalized()
			var sz := rng.randf_range(0.70, 1.15)
			var bright := clampf(0.50 + 0.50 * clampf(dirv.y * 0.7 + 0.55, 0.0, 1.0) + rng.randf_range(-0.08, 0.08), 0.4, 1.0)
			_card_quad(st, c, nrm, Vector3.UP, sz * 0.72, sz * 0.72, Color(bright, bright, bright, 1.0))
	return st.commit()


func _add_tree(parent: Node, kind: int, pos: Vector3, scale_f: float, trunk_mat: Material, leaf_mats: Array, rng: RandomNumberGenerator, solids = null) -> void:
	var root := Node3D.new()
	root.position = pos
	root.scale = Vector3.ONE * scale_f
	root.rotation.y = rng.randf() * TAU
	parent.add_child(root)
	# Trunk collider (impact pass): trees used to be ghosts a round flew
	# straight through. Wood surface, so it thunks, chips and can be shot
	# through only near the thin top. Bushes pass no `solids` and stay soft.
	if solids != null:
		var tb := StaticBody3D.new()
		tb.collision_layer = 1 if solids == _range_solids else 0
		tb.collision_mask = 0
		tb.set_meta("surface", "wood")
		var tcs := CollisionShape3D.new()
		var tsh := CylinderShape3D.new()
		tsh.radius = 0.14 if kind == 0 else 0.19
		tsh.height = 3.4 if kind == 0 else 4.1
		tcs.shape = tsh
		tb.add_child(tcs)
		root.add_child(tb)
		tb.position = Vector3(0.0, tsh.height * 0.5, 0.0)
		solids.append(tb)
	var lm: Material = leaf_mats[rng.randi() % leaf_mats.size()]
	if kind == 0:
		# Conifer: six overlapping skirts of shrinking radius, alternating greens
		# so the crown reads as branches rather than one solid cone.
		_cyl(root, 0.14, 3.4, Vector3(0.0, 1.7, 0.0), Vector3.ZERO, trunk_mat)
		var tiers := [[2.25, 2.10, 2.35], [2.02, 1.95, 3.32], [1.70, 1.85, 4.26], [1.35, 1.75, 5.18], [0.96, 1.65, 6.06], [0.55, 1.55, 6.90]]
		for ti in tiers.size():
			var t = tiers[ti]
			var cone := CylinderMesh.new()
			cone.top_radius = 0.0
			cone.bottom_radius = t[0]
			cone.height = t[1]
			cone.radial_segments = 12
			cone.rings = 1
			var mi := MeshInstance3D.new()
			mi.mesh = cone
			mi.material_override = leaf_mats[(ti + rng.randi() % 2) % leaf_mats.size()]
			mi.position = Vector3(rng.randf_range(-0.10, 0.10), t[2], rng.randf_range(-0.10, 0.10))
			root.add_child(mi)
	else:
		# Broadleaf: eight smaller clumps packed into an irregular crown, with
		# three visible limbs inside the canopy.
		_cyl(root, 0.19, 4.1, Vector3(0.0, 2.05, 0.0), Vector3.ZERO, trunk_mat)
		_limb(root, Vector3(0.0, 2.55, 0.0), Vector3(1.25, 4.35, 0.35), 0.115, 0.045, trunk_mat)
		_limb(root, Vector3(0.0, 2.65, 0.0), Vector3(-1.05, 4.30, -0.40), 0.105, 0.040, trunk_mat)
		_limb(root, Vector3(0.0, 2.75, 0.0), Vector3(0.15, 4.45, -1.05), 0.095, 0.038, trunk_mat)
		for j in 8:
			var sp := SphereMesh.new()
			var rr := rng.randf_range(0.85, 1.35)
			sp.radius = rr
			sp.height = rr * 1.55
			sp.radial_segments = 16
			sp.rings = 8
			var ang2 := TAU * float(j) / 8.0 + rng.randf_range(-0.35, 0.35)
			var rad2 := rng.randf_range(0.40, 1.05)
			var mi := MeshInstance3D.new()
			mi.mesh = sp
			mi.material_override = leaf_mats[rng.randi() % leaf_mats.size()]
			mi.position = Vector3(cos(ang2) * rad2, 4.55 + rng.randf_range(-0.55, 0.95), sin(ang2) * rad2 * 0.80)
			root.add_child(mi)
	# Leaf cards over the solid core: no shadows (the core still casts them) and
	# one extra draw call per tree.
	var cnode := MeshInstance3D.new()
	cnode.mesh = _leaf_card_mesh(kind, rng)
	cnode.material_override = _leaf_card_mat(lm, rng.randi() % 3, kind != 0)
	cnode.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(cnode)


func _add_rock(parent: Node, pos: Vector3, size: Vector3, mat: Material, yaw: float, solids = null) -> void:
	var sp := SphereMesh.new()
	sp.radius = 1.0
	sp.height = 2.0
	sp.radial_segments = 9
	sp.rings = 5
	if mat is StandardMaterial3D:
		(mat as StandardMaterial3D).rim_enabled = false
	var mi := MeshInstance3D.new()
	mi.mesh = sp
	mi.material_override = mat
	mi.position = pos
	mi.scale = size
	mi.rotation.y = yaw
	parent.add_child(mi)
	# Rock collider (impact pass): convex hull of the scaled sphere so shallow
	# hits skip off and steep ones spark/chip instead of passing through.
	if solids != null:
		var pts := PackedVector3Array()
		for v in sp.get_mesh_arrays()[Mesh.ARRAY_VERTEX]:
			pts.append(Vector3(v) * size)
		var rb := StaticBody3D.new()
		rb.collision_layer = 1 if solids == _range_solids else 0
		rb.collision_mask = 0
		rb.set_meta("surface", "rock")
		var rcs := CollisionShape3D.new()
		var cps := ConvexPolygonShape3D.new()
		cps.points = pts
		rcs.shape = cps
		rb.add_child(rcs)
		parent.add_child(rb)
		rb.position = pos
		rb.rotation.y = yaw
		solids.append(rb)


func _make_tuft_mesh(rng: RandomNumberGenerator) -> ArrayMesh:
	# 20 curved blades (was 14 straight 3-triangle spikes with flat UP normals,
	# which lit every blade identically and read as green paper). Each blade
	# has three segments bending outward, tapers to a point, carries a soft
	# normal (half face, half up) and a per-blade colour seed in COLOR.r.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for b in 20:
		var ang := TAU * float(b) / 20.0 + rng.randf_range(-0.35, 0.35)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var side := Vector3(-sin(ang), 0.0, cos(ang))
		var h := rng.randf_range(0.14, 0.34)
		var bend := rng.randf_range(0.02, 0.16)
		var w0 := rng.randf_range(0.022, 0.042)
		var r0 := rng.randf_range(0.0, 0.07)
		var seedc := Color(rng.randf(), 0.0, 0.0, 1.0)
		var nrm := (dir * 0.5 + Vector3.UP).normalized()
		var pts := []
		for k in 4:
			var t := float(k) / 3.0
			var c := dir * (r0 + bend * t * t) + Vector3(0.0, h * t, 0.0)
			var hw := w0 * 0.5 * (1.0 - t * 0.92)
			pts.append([c - side * hw, c + side * hw])
		for k in 3:
			var a0: Vector3 = pts[k][0]
			var b0: Vector3 = pts[k][1]
			var a1: Vector3 = pts[k + 1][0]
			var b1: Vector3 = pts[k + 1][1]
			var tris := [[a0, b0, b1], [a0, b1, a1]] if k < 2 else [[a0, b0, (a1 + b1) * 0.5]]
			for tri in tris:
				for v in tri:
					st.set_color(seedc)
					st.set_normal(nrm)
					st.add_vertex(v)
	return st.commit()


func _build_grass_tufts(grass_mat: Material) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 881107
	var mesh := _make_tuft_mesh(rng)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	# 16,000 (was 10,800): the finer blades need more tufts to cover ground.
	var count := 16000
	mm.instance_count = count
	var placed := 0
	while placed < count:
		var z := -rng.randf_range(1.6, 72.0)
		var x := rng.randf_range(-30.0, 30.0)
		var ax := absf(x)
		# Sparse on the worn centre path and the mown lane; denser shoulders.
		if ax < 0.9 and rng.randf() < 0.90:
			continue
		if ax >= 0.9 and ax < 3.6 and rng.randf() < 0.68:
			continue
		var s := rng.randf_range(0.60, 1.28)
		if ax < 4.2:
			s *= 0.72
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s * rng.randf_range(0.82, 1.25), s))
		mm.set_instance_transform(placed, Transform3D(basis, Vector3(x, 0.0, z)))
		placed += 1
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = grass_mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	range_root.add_child(mmi)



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


func _mission_h(x: float, z: float) -> float:
	# Analytic terrain for the mission map (the smooth field the mesh samples). The shooter stands on a rock pad at
	# z = 0, MISSION_PERCH_H above the valley floor; a 12 m cliff drops away in
	# front so the sightline clears the lip, then the spur slopes down to the
	# flat valley floor (y = 0) by z = -155. The base sits on that floor between
	# z = -295 and z = -705. Valley walls, the rear rim behind the back valley
	# (z 150-300) and the far rim rise from a rim term with a little noise so
	# the skyline stays uneven.
	var h := 0.0
	if z > 0.0:
		# Rear flank: the pad is the summit ridge and the ground falls away
		# behind it to a ~10 m back valley at z 140-150 at the foot of the rear
		# rim, so the climb comes up the far side of the mountain. Rear route
		# (6, 140) -> (0, 0.6) is 140 m, max slope 20.4 deg, start y 10.5.
		h = lerpf(MISSION_PERCH_H, 10.0, smoothstep(4.0, 150.0, z))
	elif z > -3.0:
		h = MISSION_PERCH_H
	elif z > -15.0:
		var k: float = (z + 3.0) / -12.0
		h = MISSION_PERCH_H - 15.0 * (k * k * (3.0 - 2.0 * k))
	elif z > -155.0:
		var k2: float = (z + 15.0) / -140.0
		h = (MISSION_PERCH_H - 15.0) * (1.0 - k2 * k2 * (3.0 - 2.0 * k2))
	# The spur narrows to a nose: ground falls away on both flanks of the lane.
	if h > 0.0:
		h *= 1.0 - 0.55 * smoothstep(9.0, 75.0, absf(x))
	# Rim wall: only broad wavelengths survive the 12 m grid. A 100 m sine here
	# aliased into a sawtooth skyline, so the profile is two low harmonics (the
	# shorter one ~ 300 m) and the ramps are 190 m wide, which reads as ridges
	# rather than spikes. Crests stay >= 60 m above the valley floor so the
	# mesh edge is always hidden behind them from the 47.8 m eye.
	var rim := 0.0
	rim = maxf(rim, smoothstep(240.0, 430.0, absf(x)))
	rim = maxf(rim, smoothstep(820.0, 990.0, -z))
	if z > 0.0:
		# Rear rim moved out to z 150-300 so it closes the back valley instead
		# of swallowing it: floor 10.5 m at z 140, crest 138 m at z 300.
		rim = maxf(rim, smoothstep(150.0, 300.0, z) * 0.70)
	if rim <= 0.0:
		return h
	var n := 0.5 + 0.34 * sin(x * 0.0071 + 1.3) * sin(z * 0.0061 + 0.4) + 0.12 * sin(x * 0.0165 + z * 0.0129 + 2.1)
	return h + rim * (60.0 + 170.0 * clampf(n, 0.0, 1.0))


func _mission_height(x: float, z: float) -> float:
	# Height of the RENDERED terrain, not the analytic field: the mesh is a 12 m
	# grid, so between vertices the visible surface is one of the cell's two flat
	# triangles, which sits up to 4.5 m off the smooth _mission_h on the cliff lip
	# (and ~0.4 m on the rear flank). Trees, grass, boulders, stakes and the
	# player's feet sample this so nothing floats above or sinks into the ground.
	var fx := clampf((x - MISSION_X0) / MISSION_STEP, 0.0, float(MISSION_NX - 1) - 0.0001)
	var fz := clampf((z - MISSION_Z0) / MISSION_STEP, 0.0, float(MISSION_NZ - 1) - 0.0001)
	var i := int(fx)
	var j := int(fz)
	var tx := fx - float(i)
	var tz := fz - float(j)
	var xa := MISSION_X0 + float(i) * MISSION_STEP
	var za := MISSION_Z0 + float(j) * MISSION_STEP
	var ha := _mission_h(xa, za)
	var hb := _mission_h(xa + MISSION_STEP, za)
	var hc := _mission_h(xa + MISSION_STEP, za + MISSION_STEP)
	var hd := _mission_h(xa, za + MISSION_STEP)
	if tx >= tz:
		# Triangle a-b-c: the tx >= tz half of the cell (diagonal a-c).
		return ha + (hb - ha) * tx + (hc - hb) * tz
	# Triangle a-c-d: the tx < tz half.
	return ha + (hc - hd) * tx + (hd - ha) * tz


func _build_mission_terrain(parent: Node3D) -> void:
	# 12 m grid, 83 x 126 vertices (x -492..492, z -1020..480, extended south to
	# carry the back valley and the rear rim; 12 m is the
	# coarsest cell that still gives a clean cliff lip at the perch pad and a
	# dead-flat floor (vertices at z = -300, -312 ... are all y = 0 between the
	# walls). Per-vertex normals come from the analytic gradient.
	var x0 := MISSION_X0
	var z0 := MISSION_Z0
	var step := MISSION_STEP
	var nx := MISSION_NX
	var nz := MISSION_NZ
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var faces := PackedVector3Array()
	var idx := PackedInt32Array()
	verts.resize(nx * nz)
	norms.resize(nx * nz)
	for j in nz:
		var z := z0 + float(j) * step
		for i in nx:
			var x := x0 + float(i) * step
			var y := _mission_h(x, z)
			verts[j * nx + i] = Vector3(x, y, z)
			var e := 3.0
			var hx := _mission_h(x + e, z) - _mission_h(x - e, z)
			var hz := _mission_h(x, z + e) - _mission_h(x, z - e)
			norms[j * nx + i] = Vector3(-hx, 2.0 * e, -hz).normalized()
	for j in nz - 1:
		for i in nx - 1:
			var a := j * nx + i
			var b := a + 1
			var c := a + nx + 1
			var d := a + nx
			# Godot front faces are clockwise: a, b, c reads clockwise from above
			# (+x right, +z toward the bottom of the screen).
			idx.append(a)
			idx.append(b)
			idx.append(c)
			idx.append(a)
			idx.append(c)
			idx.append(d)
			faces.append(verts[a])
			faces.append(verts[b])
			faces.append(verts[c])
			faces.append(verts[a])
			faces.append(verts[c])
			faces.append(verts[d])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var tsh := Shader.new()
	tsh.code = Shaders.MISSION_TERRAIN_SHADER
	var tmat := ShaderMaterial.new()
	tmat.shader = tsh
	Shaders.bind(tmat, "grass", "grass")
	Shaders.bind(tmat, "rock", "rock")
	Shaders.bind(tmat, "snow", "snow")
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = tmat
	parent.add_child(mi)
	# Concave collider for the player's footing and for every shot that misses
	# a hostile: tagged "dirt" so the existing impact handler plays the thud and
	# applies the same distance loudness trim. Layer 0 until the map is shown.
	var sb := StaticBody3D.new()
	sb.collision_layer = 0
	sb.collision_mask = 0
	sb.set_meta("surface", "dirt")
	var cs := CollisionShape3D.new()
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	cs.shape = shape
	sb.add_child(cs)
	parent.add_child(sb)
	_base_solids.append(sb)


func _build_mission_map() -> void:
	# Built once at boot under `base_root`, hidden until the mission starts, so
	# free practice and the qualification course keep the flat range untouched.
	base_root = Node3D.new()
	base_root.name = "MissionWorld"
	base_root.visible = false
	add_child(base_root)
	var r := base_root
	# Albedos are kept low on purpose: sun energy 1.58 + exposure 1.18 push a
	# 0.36 albedo to ~0.9 sRGB in the scope, so the 0.56 concrete / 0.61 sand
	# walls read as blown-white. Halved here to sit at 0.65-0.85 on screen.
	# Concrete, roofs, gravel and tarmac go through WEATHER_SHADER (same base
	# albedos as before) so the compound reads as weathered material instead of
	# flat paint at scope zoom; props keep the plain _mat.
	var wsh := Shader.new()
	wsh.code = Shaders.WEATHER_SHADER
	_mm = {
		"concrete": _weather_mat(wsh, Color(0.265, 0.252, 0.222), 0, Color(0.20, 0.19, 0.17), 0.93, Color(0.30, 0.17, 0.09)),
		"concrete_dk": _weather_mat(wsh, Color(0.170, 0.166, 0.150), 0, Color(0.13, 0.125, 0.115), 0.93, Color(0.30, 0.17, 0.09)),
		"tarmac": _weather_mat(wsh, Color(0.082, 0.086, 0.096), 3, Color(0.20, 0.19, 0.17), 0.90, Color(0.30, 0.17, 0.09)),
		"wall": _weather_mat(wsh, Color(0.33, 0.285, 0.205), 0, Color(0.22, 0.19, 0.14), 0.94, Color(0.30, 0.17, 0.09)),
		"roof_olive": _weather_mat(wsh, Color(0.135, 0.155, 0.118), 1, Color(0.20, 0.19, 0.17), 0.82, Color(0.24, 0.16, 0.09)),
		"roof_rust": _weather_mat(wsh, Color(0.265, 0.170, 0.115), 1, Color(0.20, 0.19, 0.17), 0.86, Color(0.33, 0.17, 0.08)),
		"olive": _mat(Color(0.25, 0.27, 0.175), 0.88),
		"olive_dk": _mat(Color(0.145, 0.16, 0.115), 0.88),
		"tank": _mat(Color(0.60, 0.60, 0.55), 0.64),
		"blue": _mat(Color(0.12, 0.22, 0.32), 0.72),
		"red": _mat(Color(0.44, 0.15, 0.11), 0.78),
		"glass": _mat(Color(0.045, 0.065, 0.080), 0.22, 0.45),
		"hazard": _mat(Color(0.64, 0.47, 0.07), 0.82),
		"rubber": _mat(Color(0.045, 0.045, 0.050), 0.96),
		"white": _mat(Color(0.66, 0.65, 0.60), 0.74),
		"metal": _mat(Color(0.10, 0.11, 0.115), 0.50, 0.45),
		"gravel": _weather_mat(wsh, Color(0.112, 0.098, 0.076), 2, Color(0.20, 0.19, 0.17), 0.95, Color(0.30, 0.17, 0.09)),
		"sand": _mat(Color(0.31, 0.26, 0.17), 0.97),
		"crate": _mat(Color(0.26, 0.20, 0.12), 0.95),
	}
	_build_mission_terrain(r)
	_build_mission_base(r)
	_build_mission_vegetation(r)
	_build_mission_grass(r)
	_build_climb_rig(r)


func _base_box(parent: Node, size: Vector3, pos: Vector3, mat: Material, solid: bool = false, surface: String = "rock", rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := _box(parent, size, pos, mat, rot_deg)
	if solid:
		_base_solid(parent, size, pos, surface, rot_deg)
	return mi


func _base_solid(parent: Node, size: Vector3, pos: Vector3, surface: String, rot_deg: Vector3 = Vector3.ZERO) -> StaticBody3D:
	# Colliders for walls and buildings so a miss that hits the base thuds
	# against it (and counts as a miss) instead of passing through. Layer 0 at
	# build time; _set_mission_map turns them on with the map.
	var sb := StaticBody3D.new()
	sb.collision_layer = 0
	sb.collision_mask = 0
	sb.set_meta("surface", surface)
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	sb.add_child(cs)
	parent.add_child(sb)
	sb.position = pos
	sb.rotation_degrees = rot_deg
	_base_solids.append(sb)
	return sb


func _base_prism(parent: Node, base_z: float, height: float, depth_x: float, pos: Vector3, mat: Material) -> void:
	# Gable roof: a triangular prism with its ridge along X.
	var pm := PrismMesh.new()
	pm.size = Vector3(base_z, height, depth_x)
	var pmi := MeshInstance3D.new()
	pmi.mesh = pm
	pmi.material_override = mat
	pmi.rotation_degrees = Vector3(0.0, 90.0, 0.0)
	pmi.position = pos
	parent.add_child(pmi)


func _base_barracks(r: Node3D, pos: Vector3, roof: Material) -> void:
	# Base rework (2026-12-18): footing plinth, overhanging eave fascia, ridge
	# cap and roof ribs, framed windows with sills, a door with a canopy and a
	# wall lamp. The box is now the same size as before behind the detail.
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	var dark: Material = _mm["olive_dk"]
	var concrete: Material = _mm["concrete"]
	var concrete_dk: Material = _mm["concrete_dk"]
	_base_box(root, Vector3(30.5, 0.5, 8.5), Vector3(0.0, 0.25, 0.0), concrete_dk, true, "rock")
	_base_box(root, Vector3(30.0, 3.9, 8.0), Vector3(0.0, 2.2, 0.0), _mm["wall"], true, "wood")
	_base_prism(root, 8.24, 1.95, 30.3, Vector3(0.0, 4.95, 0.0), roof)
	_box(root, Vector3(30.9, 0.22, 8.9), Vector3(0.0, 4.16, 0.0), dark)
	_cyl(root, 0.14, 30.9, Vector3(0.0, 5.95, 0.0), Vector3(0.0, 0.0, 90.0), roof)
	# Roof ribs run down the slope at atan(1.95 / 4.12) = 25.3 deg.
	for i in 7:
		var rx := -12.6 + float(i) * 4.2
		for sgn in [-1.0, 1.0]:
			var sd: float = sgn
			_box(root, Vector3(0.10, 0.09, 4.5), Vector3(rx, 4.99, sd * 2.04), roof, Vector3(sd * 25.3, 0.0, 0.0))
	# Roof vents: a pair of short stacks near the ridge.
	for vx in [-9.0, 9.0]:
		_box(root, Vector3(0.55, 0.65, 0.55), Vector3(vx, 5.55, -1.55), concrete_dk)
		_box(root, Vector3(0.75, 0.10, 0.75), Vector3(vx, 5.90, -1.55), dark)
	# Windows: frame behind, glass proud, mullion and sill.
	for i in 5:
		var wx := -12.0 + float(i) * 6.0
		_box(root, Vector3(1.92, 1.42, 0.16), Vector3(wx, 2.7, 4.00), dark)
		_box(root, Vector3(1.7, 1.2, 0.12), Vector3(wx, 2.7, 4.03), _mm["glass"])
		_box(root, Vector3(0.07, 1.2, 0.03), Vector3(wx, 2.7, 4.10), dark)
		_box(root, Vector3(2.05, 0.10, 0.24), Vector3(wx, 1.97, 4.06), concrete)
	# Door: frame, leaf, canopy and a bulkhead lamp on the right of the frame.
	_box(root, Vector3(1.34, 2.30, 0.14), Vector3(0.0, 1.16, 4.02), dark)
	_box(root, Vector3(1.06, 2.08, 0.08), Vector3(0.0, 1.04, 4.06), _mm["olive"])
	_box(root, Vector3(0.10, 0.10, 0.05), Vector3(0.36, 1.02, 4.11), _mm["metal"])
	_box(root, Vector3(2.0, 0.14, 1.15), Vector3(0.0, 2.44, 4.58), dark)
	_box(root, Vector3(0.16, 0.11, 0.13), Vector3(0.86, 2.62, 4.06), _mm["white"])
	# Side: AC condenser with a grille and a drain pipe at the corner.
	# Side wall: AC condenser with a grille and a downpipe at the corner.
	_box(root, Vector3(0.55, 0.75, 1.1), Vector3(15.15, 2.5, -1.6), concrete)
	_box(root, Vector3(0.06, 0.55, 0.9), Vector3(15.44, 2.5, -1.6), dark)
	_cyl(root, 0.08, 3.9, Vector3(15.10, 1.95, 3.85), Vector3.ZERO, dark)


func _base_hangar(r: Node3D, pos: Vector3, roof: Material) -> void:
	# Base rework (2026-12-18): plinth, eave fascia, ribbed roof with a ridge cap
	# and vents, side windows beside the hangar mouth, door lamps. Same footprint.
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	var dark: Material = _mm["olive_dk"]
	var concrete: Material = _mm["concrete"]
	var concrete_dk: Material = _mm["concrete_dk"]
	_base_box(root, Vector3(36.6, 0.55, 24.6), Vector3(0.0, 0.275, 0.0), concrete_dk, true, "rock")
	_base_box(root, Vector3(36.0, 7.6, 24.0), Vector3(0.0, 4.25, 0.0), concrete, true, "rock")
	_base_prism(root, 24.0, 4.6, 36.4, Vector3(0.0, 10.3, 0.0), roof)
	_box(root, Vector3(36.9, 0.26, 24.9), Vector3(0.0, 8.02, 0.0), dark)
	_cyl(root, 0.18, 36.9, Vector3(0.0, 12.66, 0.0), Vector3(0.0, 0.0, 90.0), roof)
	# Roof ribs: slope atan(4.6 / 12.0) = 21.0 deg, slope length 12.85 m.
	for i in 9:
		var rx := -16.0 + float(i) * 4.0
		for sgn in [-1.0, 1.0]:
			var sd: float = sgn
			_box(root, Vector3(0.12, 0.10, 12.9), Vector3(rx, 10.31, sd * 6.0), roof, Vector3(sd * 21.0, 0.0, 0.0))
	# Ridge turbine vents.
	for vx in [-10.0, 10.0]:
		_cyl(root, 0.55, 0.85, Vector3(vx, 12.95, 0.0), Vector3.ZERO, concrete_dk)
		_ball(root, 0.55, Vector3(vx, 13.45, 0.0), dark, Vector3(1.0, 0.55, 1.0))
	# Dark hangar mouth with a yellow hazard frame on the face toward the shooter.
	_box(root, Vector3(24.0, 6.2, 0.2), Vector3(0.0, 3.3, 12.05), _mm["glass"])
	_box(root, Vector3(28.0, 0.4, 0.36), Vector3(0.0, 6.55, 12.15), _mm["hazard"])
	for sx in [-13.6, 13.6]:
		_box(root, Vector3(0.4, 6.6, 0.36), Vector3(sx, 3.3, 12.15), _mm["hazard"])
	# High windows on the flanking wall at the mouth, frames and sills.
	for wx in [-16.2, 16.2]:
		_box(root, Vector3(1.7, 2.0, 0.16), Vector3(wx, 4.4, 12.02), dark)
		_box(root, Vector3(1.45, 1.75, 0.12), Vector3(wx, 4.4, 12.05), _mm["glass"])
		_box(root, Vector3(0.07, 1.75, 0.03), Vector3(wx, 4.4, 12.12), dark)
	# Lamps over the mouth corners and a downpipe at the left corner.
	for lx in [-11.6, 11.6]:
		_box(root, Vector3(0.22, 0.14, 0.18), Vector3(lx, 7.05, 12.20), _mm["white"])
	_cyl(root, 0.09, 7.4, Vector3(-18.2, 4.2, 12.10), Vector3.ZERO, dark)


func _base_tower(r: Node3D, pos: Vector3) -> void:
	# Base rework (2026-12-18): ladder with rungs, platform railing, a searchlight
	# slung under the deck and a whip antenna on the roof, so the tower reads as a
	# manned post rather than an empty bucket.
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	var dark: Material = _mm["olive_dk"]
	for lx in [-1.5, 1.5]:
		for lz in [-1.5, 1.5]:
			_cyl(root, 0.16, 7.4, Vector3(lx, 3.7, lz), Vector3.ZERO, dark)
	for lv in 2:
		for sgn in [-1.0, 1.0]:
			var sd: float = sgn
			_limb(root, Vector3(-1.5, 1.0 + lv * 2.8, sd * 1.5), Vector3(1.5, 3.2 + lv * 2.8, sd * 1.5), 0.07, 0.07, dark)
			_limb(root, Vector3(sd * 1.5, 1.0 + lv * 2.8, -1.5), Vector3(sd * 1.5, 3.2 + lv * 2.8, 1.5), 0.07, 0.07, dark)
	_box(root, Vector3(4.2, 0.28, 4.2), Vector3(0.0, 7.5, 0.0), _mm["concrete_dk"])
	# Railing: four rails on corner posts.
	for y in [7.95, 8.45]:
		for sgn in [-1.0, 1.0]:
			var sd: float = sgn
			_box(root, Vector3(4.1, 0.07, 0.07), Vector3(0.0, y, sd * 2.02), dark)
			_box(root, Vector3(0.07, 0.07, 4.1), Vector3(sd * 2.02, y, 0.0), dark)
	for px in [-2.0, 0.0, 2.0]:
		for pz in [-2.0, 2.0]:
			_box(root, Vector3(0.08, 1.0, 0.08), Vector3(px, 7.85, pz), dark)
	for pz in [-2.0, 0.0, 2.0]:
		for px in [-2.0, 2.0]:
			_box(root, Vector3(0.08, 1.0, 0.08), Vector3(px, 7.85, pz), dark)
	_cyl(root, 2.0, 2.2, Vector3(0.0, 8.8, 0.0), Vector3.ZERO, _mm["olive"])
	_cyl(root, 2.4, 0.35, Vector3(0.0, 10.05, 0.0), Vector3.ZERO, dark)
	_box(root, Vector3(2.6, 0.9, 0.14), Vector3(0.0, 9.05, 1.95), _mm["glass"])
	_box(root, Vector3(2.8, 0.10, 0.30), Vector3(0.0, 9.55, 2.12), dark)
	# Searchlight under the deck, facing outward.
	_box(root, Vector3(0.16, 0.22, 0.16), Vector3(0.0, 7.30, 1.70), _mm["metal"])
	_box(root, Vector3(0.36, 0.30, 0.44), Vector3(0.0, 7.16, 1.95), _mm["metal"])
	_box(root, Vector3(0.26, 0.22, 0.05), Vector3(0.0, 7.16, 2.18), _mm["white"])
	# Ladder up the front face (-z, away from the compound): rails and rungs.
	for lx in [-0.26, 0.26]:
		_cyl(root, 0.035, 7.0, Vector3(lx, 3.5, -1.72), Vector3.ZERO, _mm["metal"])
	for ri in 18:
		_box(root, Vector3(0.52, 0.045, 0.045), Vector3(0.0, 0.55 + float(ri) * 0.37, -1.72), _mm["metal"])
	# Whip antenna on the roof.
	_cyl(root, 0.025, 2.3, Vector3(0.7, 11.3, -0.6), Vector3.ZERO, _mm["metal"])
	_ball(root, 0.07, Vector3(0.7, 12.45, -0.6), _mm["hazard"])


func _base_watertower(r: Node3D, pos: Vector3) -> void:
	# Base rework (2026-12-18): a 22 m water tower gives the compound a landmark
	# that reads from the perch. Legs splay 3.4 m -> 2.0 m, braced at two levels.
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	var dark: Material = _mm["olive_dk"]
	var concrete: Material = _mm["concrete"]
	var tank: Material = _mm["tank"]
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_limb(root, Vector3(sx * 3.4, 0.0, sz * 3.4), Vector3(sx * 2.0, 15.6, sz * 2.0), 0.26, 0.14, dark)
	for lv in [5.4, 10.6]:
		var lv_f: float = lv
		var lr: float = 3.4 - (3.4 - 2.0) * (lv_f / 15.6)
		for sgn in [-1.0, 1.0]:
			var sd: float = sgn
			_limb(root, Vector3(-lr, lv, sd * lr), Vector3(lr, lv + 0.4, sd * lr), 0.07, 0.07, dark)
			_limb(root, Vector3(sd * lr, lv, -lr), Vector3(sd * lr, lv + 0.4, lr), 0.07, 0.07, dark)
	# Central riser and the cross-bracing on each face.
	_cyl(root, 0.32, 15.6, Vector3(0.0, 7.8, 0.0), Vector3.ZERO, concrete)
	for sd2 in [-1.0, 1.0]:
		var sd: float = sd2
		_limb(root, Vector3(-3.4, 0.3, sd * 3.4), Vector3(2.0, 15.4, sd * 2.0), 0.055, 0.055, dark)
		_limb(root, Vector3(3.4, 0.3, sd * 3.4), Vector3(-2.0, 15.4, sd * 2.0), 0.055, 0.055, dark)
		_limb(root, Vector3(sd * 3.4, 0.3, -3.4), Vector3(sd * 2.0, 15.4, 2.0), 0.055, 0.055, dark)
		_limb(root, Vector3(sd * 3.4, 0.3, 3.4), Vector3(sd * 2.0, 15.4, -2.0), 0.055, 0.055, dark)
	# Tank: platform ring, drum, conical roof, finial.
	_cyl(root, 4.3, 0.35, Vector3(0.0, 15.75, 0.0), Vector3.ZERO, dark)
	# Collider is a box; the drum itself is the cylinder so it reads round.
	_base_solid(root, Vector3(7.4, 6.4, 7.4), Vector3(0.0, 19.1, 0.0), "steel")
	_cyl(root, 3.85, 6.4, Vector3(0.0, 19.1, 0.0), Vector3.ZERO, tank)
	for by in [16.3, 22.0]:
		_cyl(root, 3.93, 0.28, Vector3(0.0, by, 0.0), Vector3.ZERO, dark)
	_cyl(root, 0.55, 3.2, Vector3(0.0, 23.85, 0.0), Vector3.ZERO, dark)
	_ball(root, 0.55, Vector3(0.0, 25.5, 0.0), _mm["hazard"])
	# Access ladder up the drum side, from the platform ring to the roof.
	for lz in [-0.26, 0.26]:
		_cyl(root, 0.04, 6.6, Vector3(3.98, 19.1, lz), Vector3.ZERO, _mm["metal"])
	for ri in 16:
		_box(root, Vector3(0.05, 0.05, 0.52), Vector3(3.98, 16.1 + float(ri) * 0.40, 0.0), _mm["metal"])


func _base_tank(r: Node3D, pos: Vector3) -> void:
	_cyl(r, 5.5, 10.5, pos + Vector3(0.0, 5.25, 0.0), Vector3.ZERO, _mm["tank"])
	_cyl(r, 5.64, 0.5, pos + Vector3(0.0, 1.8, 0.0), Vector3.ZERO, _mm["concrete_dk"])
	_cyl(r, 5.64, 0.5, pos + Vector3(0.0, 8.8, 0.0), Vector3.ZERO, _mm["concrete_dk"])
	_cyl(r, 5.60, 1.1, pos + Vector3(0.0, 7.5, 0.0), Vector3.ZERO, _mm["red"])
	_ball(r, 5.5, pos + Vector3(0.0, 10.5, 0.0), _mm["tank"], Vector3(1.0, 0.42, 1.0))
	_cyl(r, 0.32, 1.4, pos + Vector3(0.0, 12.1, 0.0), Vector3.ZERO, _mm["metal"])


func _base_container(r: Node3D, pos: Vector3, yaw: float, mat: Material) -> void:
	var root := Node3D.new()
	root.position = pos
	root.rotation_degrees.y = yaw
	r.add_child(root)
	_base_box(root, Vector3(6.2, 2.55, 2.45), Vector3(0.0, 1.30, 0.0), mat, true, "steel")
	_box(root, Vector3(6.28, 0.16, 2.53), Vector3(0.0, 2.62, 0.0), _mm["concrete_dk"])


func _base_truck(r: Node3D, pos: Vector3, yaw: float, mat: Material) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	root.rotation_degrees.y = yaw
	r.add_child(root)
	var dark: Material = _mm["olive_dk"]
	_box(root, Vector3(2.5, 0.55, 8.3), Vector3(0.0, 1.0, 0.0), dark)
	_box(root, Vector3(2.45, 2.35, 2.3), Vector3(0.0, 2.15, -2.95), mat)
	_box(root, Vector3(2.1, 0.85, 0.14), Vector3(0.0, 2.65, -4.12), _mm["glass"])
	_box(root, Vector3(2.55, 1.25, 5.4), Vector3(0.0, 1.95, 1.35), mat)
	_box(root, Vector3(2.75, 0.16, 5.9), Vector3(0.0, 2.68, 1.3), dark)
	for wz in [-3.1, 0.4, 2.6]:
		for wx in [-1.18, 1.18]:
			_cyl(root, 0.58, 0.36, Vector3(wx, 0.58, wz), Vector3(0.0, 0.0, 90.0), _mm["rubber"])
	return root


func _base_heli(r: Node3D, pos: Vector3, yaw: float) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	root.rotation_degrees.y = yaw
	r.add_child(root)
	_box(root, Vector3(2.6, 2.5, 7.6), Vector3(0.0, 2.6, 0.0), _mm["olive"])
	_ball(root, 1.3, Vector3(0.0, 2.7, -4.0), _mm["glass"], Vector3(1.0, 0.95, 1.3))
	_box(root, Vector3(0.55, 0.75, 6.4), Vector3(0.0, 3.15, 6.4), _mm["olive"])
	_box(root, Vector3(0.14, 2.4, 1.5), Vector3(0.0, 4.2, 9.3), _mm["olive_dk"], Vector3(-22.0, 0.0, 0.0))
	_cyl(root, 0.24, 0.9, Vector3(0.0, 4.15, 0.0), Vector3.ZERO, _mm["olive_dk"])
	var rotor := Node3D.new()
	rotor.position = Vector3(0.0, 4.72, 0.0)
	root.add_child(rotor)
	_box(rotor, Vector3(15.4, 0.07, 0.44), Vector3.ZERO, _mm["olive_dk"])
	_box(rotor, Vector3(0.44, 0.07, 15.4), Vector3(0.0, 0.04, 0.0), _mm["olive_dk"])
	for sx in [-1.35, 1.35]:
		_limb(root, Vector3(sx, 1.55, 1.9), Vector3(sx * 1.25, 0.22, 1.3), 0.09, 0.09, _mm["olive_dk"])
		_limb(root, Vector3(sx, 1.55, -1.9), Vector3(sx * 1.25, 0.22, -1.3), 0.09, 0.09, _mm["olive_dk"])
		_box(root, Vector3(0.16, 0.14, 4.6), Vector3(sx * 1.25, 0.2, 0.0), _mm["olive_dk"])
	return rotor


func _base_radar(r: Node3D, pos: Vector3) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	_cyl(root, 0.55, 3.4, Vector3(0.0, 1.7, 0.0), Vector3.ZERO, _mm["metal"])
	var head := Node3D.new()
	head.position = Vector3(0.0, 4.35, 0.0)
	root.add_child(head)
	var dish := _ball(head, 2.1, Vector3(0.0, 0.0, 0.3), _mm["white"], Vector3(1.0, 34.0 / 100.0, 1.0))
	dish.rotation_degrees = Vector3(58.0, 0.0, 0.0)
	_limb(head, Vector3(0.0, 0.55, 0.35), Vector3(0.0, 1.25, 2.0), 0.07, 0.03, _mm["metal"])
	return head


func _build_mission_base(r: Node3D) -> void:
	var concrete: Material = _mm["concrete"]
	var concrete_dk: Material = _mm["concrete_dk"]
	var tarmac: Material = _mm["tarmac"]
	var wall: Material = _mm["wall"]
	var roof_olive: Material = _mm["roof_olive"]
	var roof_rust: Material = _mm["roof_rust"]
	var olive: Material = _mm["olive"]
	var glass: Material = _mm["glass"]
	var hazard: Material = _mm["hazard"]

	# Roads and the parade ground are 8 cm slabs centred on the floor (top at
	# +0.04 m): never coplanar with the terrain, and 4 cm is under half a pixel
	# from the perch, so nobody's boots visibly sink in.
	# Inside the walls everything is a gravel apron (0.06 thick, top 0.03) so the
	# compound reads as built-up ground against the green valley; tarmac roads
	# sit 3 cm prouder (top 0.06) and the parade 4 cm prouder again (top 0.08).
	_box(r, Vector3(346.0, 0.06, 408.0), Vector3(0.0, 0.0, -500.0), _mm["gravel"])
	_box(r, Vector3(340.0, 0.08, 9.0), Vector3(0.0, 0.02, -311.0), tarmac)
	_box(r, Vector3(340.0, 0.08, 9.0), Vector3(0.0, 0.02, -690.0), tarmac)
	_box(r, Vector3(9.0, 0.08, 385.0), Vector3(-165.0, 0.02, -500.0), tarmac)
	_box(r, Vector3(9.0, 0.08, 385.0), Vector3(165.0, 0.02, -500.0), tarmac)
	_box(r, Vector3(10.0, 0.08, 385.0), Vector3(0.0, 0.02, -500.0), tarmac)
	_box(r, Vector3(96.0, 0.08, 64.0), Vector3(0.0, 0.04, -452.0), concrete_dk)
	_box(r, Vector3(14.0, 0.08, 46.0), Vector3(0.0, 0.0, -268.0), tarmac)
	for i in 36:
		_box(r, Vector3(0.35, 0.02, 4.0), Vector3(0.0, 0.095, -318.0 - float(i) * 10.0), hazard)

	# Perimeter wall: 3.6 m tall, capped, buttressed every 25 m, gate in the
	# middle of the near side (z = -295) with a 48 m opening.
	_base_box(r, Vector3(0.6, 3.6, 410.0), Vector3(-175.0, 1.8, -500.0), wall, true, "rock")
	_base_box(r, Vector3(0.6, 3.6, 410.0), Vector3(175.0, 1.8, -500.0), wall, true, "rock")
	_base_box(r, Vector3(149.0, 3.6, 0.6), Vector3(-100.5, 1.8, -295.0), wall, true, "rock")
	_base_box(r, Vector3(149.0, 3.6, 0.6), Vector3(100.5, 1.8, -295.0), wall, true, "rock")
	_base_box(r, Vector3(350.0, 3.6, 0.6), Vector3(0.0, 1.8, -705.0), wall, true, "rock")
	_box(r, Vector3(0.82, 0.34, 410.4), Vector3(-175.0, 3.72, -500.0), concrete_dk)
	_box(r, Vector3(0.82, 0.34, 410.4), Vector3(175.0, 3.72, -500.0), concrete_dk)
	_box(r, Vector3(350.4, 0.34, 0.82), Vector3(0.0, 3.72, -705.0), concrete_dk)
	_box(r, Vector3(149.4, 0.34, 0.82), Vector3(-100.5, 3.72, -295.0), concrete_dk)
	_box(r, Vector3(149.4, 0.34, 0.82), Vector3(100.5, 3.72, -295.0), concrete_dk)
	for px in [-150.0, -125.0, -100.0, -75.0, -50.0, 50.0, 75.0, 100.0, 125.0, 150.0]:
		_box(r, Vector3(0.95, 4.3, 0.95), Vector3(px, 2.15, -295.0), concrete)
		_box(r, Vector3(1.15, 0.28, 1.15), Vector3(px, 4.44, -295.0), concrete_dk)
	for pz in [-320.0, -345.0, -370.0, -395.0, -420.0, -445.0, -470.0, -495.0, -520.0, -545.0, -570.0, -595.0, -620.0, -645.0, -670.0, -695.0]:
		_box(r, Vector3(0.95, 4.3, 0.95), Vector3(-175.0, 2.15, pz), concrete)
		_box(r, Vector3(1.15, 0.28, 1.15), Vector3(-175.0, 4.44, pz), concrete_dk)
		_box(r, Vector3(0.95, 4.3, 0.95), Vector3(175.0, 2.15, pz), concrete)
		_box(r, Vector3(1.15, 0.28, 1.15), Vector3(175.0, 4.44, pz), concrete_dk)

	# Gatehouse: two towers, a beam across the road with the base name on it,
	# a barrier arm on the right jamb and a guard booth just outside.
	for gx in [-24.0, 24.0]:
		_base_box(r, Vector3(6.4, 8.0, 6.4), Vector3(gx, 4.0, -295.0), concrete, true, "rock")
		_box(r, Vector3(7.4, 0.8, 7.4), Vector3(gx, 8.4, -295.0), concrete_dk)
		_box(r, Vector3(4.6, 1.3, 6.6), Vector3(gx, 6.6, -295.0), glass)
	_base_box(r, Vector3(54.0, 1.3, 2.4), Vector3(0.0, 7.7, -295.0), concrete, true, "rock")
	_box(r, Vector3(54.4, 0.22, 2.8), Vector3(0.0, 8.46, -295.0), hazard)
	_box(r, Vector3(0.4, 1.3, 0.4), Vector3(14.0, 0.65, -291.0), concrete_dk)
	_box(r, Vector3(13.0, 0.22, 0.22), Vector3(7.6, 1.15, -291.0), hazard)
	for bi in 3:
		_box(r, Vector3(1.3, 0.30, 0.26), Vector3(3.6 + float(bi) * 4.0, 1.15, -291.0), _mm["red"])
	_base_box(r, Vector3(3.4, 3.1, 3.4), Vector3(-30.0, 1.55, -288.0), concrete, true, "rock")
	_box(r, Vector3(2.4, 1.1, 0.14), Vector3(-30.0, 2.05, -286.24), glass)
	var gate_sign := Label3D.new()
	gate_sign.text = "KESTREL VALLEY"
	gate_sign.font_size = 96
	gate_sign.pixel_size = 0.014
	gate_sign.modulate = Color(0.90, 0.89, 0.82)
	gate_sign.outline_size = 0
	gate_sign.double_sided = false
	gate_sign.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	gate_sign.position = Vector3(0.0, 7.7, -293.72)
	r.add_child(gate_sign)
	# Concrete bollards down both sides of the approach road outside the gate.
	for bz in [-284.0, -277.0, -270.0, -263.0, -256.0]:
		for bx in [-6.6, 6.6]:
			_cyl(r, 0.34, 1.0, Vector3(bx, 0.5, bz), Vector3.ZERO, concrete_dk)

	# Barracks row on the left, hangars on the right: both set back from the
	# firing lane (|x| <= 48) so nothing masks a hostile.
	_base_barracks(r, Vector3(-120.0, 0.0, -365.0), roof_rust)
	_base_barracks(r, Vector3(-120.0, 0.0, -405.0), roof_olive)
	_base_barracks(r, Vector3(-120.0, 0.0, -445.0), roof_rust)
	_base_barracks(r, Vector3(-120.0, 0.0, -485.0), roof_olive)
	_base_hangar(r, Vector3(118.0, 0.0, -372.0), roof_olive)
	_base_hangar(r, Vector3(118.0, 0.0, -436.0), roof_rust)
	# Warehouse at the back left and a small block just inside the front-right
	# wall: both clear of the |x| <= 48 lane, like everything else.
	_base_hangar(r, Vector3(-74.0, 0.0, -632.0), roof_rust)
	_base_barracks(r, Vector3(66.0, 0.0, -338.0), roof_olive)

	# Guard towers inside the wall, either side of the gate sightline.
	_base_tower(r, Vector3(-160.0, 0.0, -312.0))
	_base_tower(r, Vector3(160.0, 0.0, -312.0))
	_base_beacon(r, Vector3(-160.0, 10.5, -312.0))
	_base_beacon(r, Vector3(160.0, 10.5, -312.0))

	# Control tower (62, -650) with the radar dish on the roof, 25 m to the
	# shaft; the dish spin is driven from _process.
	_base_box(r, Vector3(6.0, 17.0, 6.0), Vector3(62.0, 8.5, -650.0), concrete, true, "rock")
	_box(r, Vector3(9.6, 2.6, 9.6), Vector3(62.0, 18.3, -650.0), glass)
	_box(r, Vector3(9.8, 1.4, 9.8), Vector3(62.0, 20.3, -650.0), concrete)
	_box(r, Vector3(10.6, 0.4, 10.6), Vector3(62.0, 21.2, -650.0), concrete_dk)
	_radar_spinner = _base_radar(r, Vector3(62.0, 21.4, -650.0))

	# Fuel depot: four 11 m tanks in a bund on the far right of the lane.
	for tp in [Vector2(82.0, -628.0), Vector2(98.0, -628.0), Vector2(82.0, -650.0), Vector2(98.0, -650.0)]:
		_base_tank(r, Vector3(tp.x, 0.0, tp.y))
	_base_box(r, Vector3(44.0, 1.2, 0.4), Vector3(90.0, 0.6, -616.0), concrete, true, "rock")
	_base_box(r, Vector3(44.0, 1.2, 0.4), Vector3(90.0, 0.6, -662.0), concrete, true, "rock")
	_base_box(r, Vector3(0.4, 1.2, 46.0), Vector3(68.0, 0.6, -639.0), concrete, true, "rock")
	_base_box(r, Vector3(0.4, 1.2, 46.0), Vector3(112.0, 0.6, -639.0), concrete, true, "rock")
	_cyl(r, 0.28, 38.0, Vector3(90.0, 1.4, -621.0), Vector3(0.0, 0.0, 90.0), _mm["metal"])
	_cyl(r, 0.28, 22.0, Vector3(72.0, 1.4, -639.0), Vector3(90.0, 0.0, 0.0), _mm["metal"])

	_add_mission_props(r)
	# Motor pool: stacked shipping containers at the back left.
	_base_container(r, Vector3(-128.0, 0.0, -612.0), 0.0, _mm["blue"])
	_base_container(r, Vector3(-128.0, 0.0, -615.8), 0.0, _mm["red"])
	_base_container(r, Vector3(-128.0, 2.72, -612.0), 0.0, _mm["olive"])
	_base_container(r, Vector3(-116.0, 0.0, -634.0), 90.0, _mm["olive"])
	_base_container(r, Vector3(-104.0, 0.0, -660.0), 0.0, _mm["blue"])

	# Parked trucks and the one on the front-wall road patrol.
	_base_truck(r, Vector3(-88.0, 0.0, -560.0), 0.0, olive)
	_base_truck(r, Vector3(-88.0, 0.0, -590.0), 180.0, olive)
	_base_truck(r, Vector3(100.0, 0.0, -540.0), 90.0, olive)
	_patrol_truck = _base_truck(r, Vector3(-120.0, 0.0, -690.0), 90.0, olive)

	# Helipad with a parked helicopter, rotors idling.
	_cyl(r, 9.5, 0.10, Vector3(120.0, 0.03, -520.0), Vector3.ZERO, concrete_dk)
	_cyl(r, 9.9, 0.06, Vector3(120.0, 0.01, -520.0), Vector3.ZERO, hazard)
	_cyl(r, 6.0, 0.12, Vector3(120.0, 0.03, -520.0), Vector3.ZERO, _mm["white"])
	_rotor_spinner = _base_heli(r, Vector3(120.0, 0.08, -520.0), 20.0)

	# Floodlight poles at the parade-ground corners and the sentry post by the
	# gate approach (beside the 380 m hostile, off the lane).
	for lp in [Vector3(-52.0, 0.0, -420.0), Vector3(52.0, 0.0, -420.0), Vector3(-52.0, 0.0, -484.0), Vector3(52.0, 0.0, -484.0)]:
		_cyl(r, 0.16, 9.4, lp + Vector3(0.0, 4.7, 0.0), Vector3.ZERO, concrete_dk)
		_box(r, Vector3(1.8, 0.35, 0.7), lp + Vector3(0.0, 9.4, 0.3), _mm["white"])
	_base_box(r, Vector3(2.2, 2.6, 2.2), Vector3(-19.6, 1.3, -381.4), wall, true, "wood")
	_box(r, Vector3(2.5, 0.22, 2.5), Vector3(-19.6, 2.71, -381.4), roof_rust)
	_box(r, Vector3(1.5, 0.85, 0.14), Vector3(-19.6, 1.72, -380.26), glass)

	# Cover a hostile can dive behind (MISSION_WALLS): sandbag emplacements on
	# the same 3.0 x 1.45 m footprint instead of loose concrete blast walls.
	for wp in MISSION_WALLS:
		_base_sandbags(r, wp)
		# Ammo crates beside the two nearer posts so they read as sentry posts.
		# Compound emplacements only (|x| < 40): outpost posts dress themselves,
		# and an auto crate stack beside them hid the hostile on the mark.
		if absf(wp.x) < 40.0:
			if wp.z > -500.0:
				_base_crates(r, Vector3(wp.x + 2.6, 0.0, wp.z + 0.6), 15.0)

	# ---- yard fill: a working base instead of a grey slab -------------------
	# The middle of the compound was an empty 96 x 64 m parade ground with the
	# four blast walls as its only furniture, which read through the scope as
	# a car park with random walls. Everything below is screened with
	# _yard_clear so it never masks one of the four hostiles from the pad.

	# Vehicle park on the parade ground: two ranks of trucks in painted bays.
	for side in [-1.0, 1.0]:
		var sd: float = side
		for i in 4:
			_base_truck(r, Vector3(sd * 39.5, 0.0, -428.0 - float(i) * 14.4), 0.0 if sd < 0.0 else 180.0, olive if (i % 2) == 0 else _mm["olive_dk"])
		for k in 5:
			_box(r, Vector3(0.14, 0.02, 56.0), Vector3(sd * (33.0 + float(k) * 3.25), 0.09, -452.0), hazard)

	# Tent rows: the field camp left of the parade ground and a store row
	# right of the avenue near the fuel depot.
	for i in 5:
		_base_tent(r, Vector3(-66.0, 0.0, -508.0 - float(i) * 9.0), 90.0)
	for i in 3:
		_base_tent(r, Vector3(66.0, 0.0, -588.0 - float(i) * 9.0), 90.0)

	# Flagpoles on the avenue (cloth waved from _process).
	_base_flagpole(r, Vector3(6.6, 0.0, -452.0))
	_base_flagpole(r, Vector3(-6.6, 0.0, -536.0))
	_base_flagpole(r, Vector3(6.4, 0.0, -604.0))

	# Clutter and furniture along the avenue: the corridor between the four
	# sightlines is 15-30 m wide, so this is where the scope actually looks.
	for wp in MISSION_WALLS:
		if absf(wp.x) < 40.0:
			_base_drums(r, Vector3(wp.x - 2.7, 0.0, wp.z + 0.5))
	for cpos in [Vector3(-11.0, 0.0, -424.0), Vector3(3.4, 0.0, -486.0), Vector3(-13.0, 0.0, -572.0), Vector3(6.0, 0.0, -640.0)]:
		var cp2: Vector3 = cpos
		if _yard_clear(cp2.x, cp2.z, 1.6):
			_base_crates(r, cp2, 12.0)
			_base_drums(r, Vector3(cp2.x + 2.0, 0.0, cp2.z + 1.0))
	for lp in [Vector3(-12.5, 0.0, -430.0), Vector3(6.8, 0.0, -520.0), Vector3(-15.0, 0.0, -600.0), Vector3(10.0, 0.0, -664.0)]:
		var lp3: Vector3 = lp
		if _yard_clear(lp3.x, lp3.z, 1.0):
			_base_light_pole(r, lp3, 0.0 if lp3.x < 0.0 else 180.0)

	# Checkpoint across the avenue at z = -408 (reworked 2026-12-18): a real
	# red/white striped boom on a counterweighted pivot post with a guard shack
	# on the right, instead of one flat yellow beam floating over the road.
	_cyl(r, 0.34, 1.05, Vector3(-5.3, 0.52, -408.0), Vector3.ZERO, _mm["concrete_dk"])
	_cyl(r, 0.34, 1.05, Vector3(5.3, 0.52, -408.0), Vector3.ZERO, _mm["concrete_dk"])
	_box(r, Vector3(0.36, 1.30, 0.36), Vector3(5.05, 0.65, -408.0), _mm["hazard"])
	_box(r, Vector3(0.62, 0.44, 0.30), Vector3(4.82, 0.92, -408.0), _mm["olive_dk"])
	for bi in 5:
		_box(r, Vector3(1.72, 0.16, 0.16), Vector3(3.60 - float(bi) * 1.74, 1.02, -408.0), _mm["red"] if (bi % 2) == 0 else _mm["white"])
	_box(r, Vector3(0.10, 0.34, 0.10), Vector3(4.35, 1.16, -408.0), _mm["metal"])
	_box(r, Vector3(1.5, 0.55, 0.08), Vector3(0.0, 1.75, -408.0), _mm["white"])
	_cyl(r, 0.07, 2.1, Vector3(0.0, 1.05, -408.0), Vector3.ZERO, _mm["metal"])
	# Guard shack beside the boom: concrete box, roof lip, window, door, lamp.
	_base_box(r, Vector3(2.5, 2.5, 2.3), Vector3(8.3, 1.25, -405.8), _mm["concrete"], true, "rock")
	_box(r, Vector3(3.0, 0.16, 2.8), Vector3(8.3, 2.58, -405.8), _mm["concrete_dk"])
	_box(r, Vector3(1.55, 1.0, 0.10), Vector3(8.3, 1.65, -404.63), _mm["glass"])
	_box(r, Vector3(0.06, 1.0, 0.04), Vector3(8.3, 1.65, -404.57), _mm["olive_dk"])
	_box(r, Vector3(0.95, 1.95, 0.08), Vector3(7.16, 0.98, -404.68), _mm["olive_dk"])
	_box(r, Vector3(0.18, 0.11, 0.14), Vector3(8.3, 2.70, -404.70), _mm["white"])

	# Water tower: a landmark on the left of the avenue, clear of the firing lane.
	_base_watertower(r, Vector3(-56.0, 0.0, -590.0))

	# Parked jeeps beside the avenue.
	_base_jeep(r, Vector3(6.2, 0.0, -486.0), 14.0, _mm["olive_dk"])
	_base_jeep(r, Vector3(-11.5, 0.0, -560.0), -9.0, olive)

	# Crate dumps: only where the sightlines allow.
	for cpos in [Vector3(-30.0, 0.0, -508.0), Vector3(30.5, 0.0, -512.0), Vector3(-30.0, 0.0, -596.0), Vector3(33.0, 0.0, -566.0)]:
		var cp: Vector3 = cpos
		if _yard_clear(cp.x, cp.z, 2.5):
			_base_crates(r, cp, 20.0)

	# Container stack by the tents on the right, and two radio masts with
	# obstruction lights at the back-right and front-left corners.
	_base_container(r, Vector3(34.0, 0.0, -584.0), 90.0, _mm["blue"])
	_base_container(r, Vector3(34.0, 0.0, -586.7), 90.0, _mm["olive"])
	_base_container(r, Vector3(34.0, 0.0, -589.4), 90.0, _mm["red"])
	_base_container(r, Vector3(34.0, 2.63, -587.0), 90.0, _mm["blue"])
	_base_mast(r, Vector3(148.0, 0.0, -676.0), 22.0)
	_base_mast(r, Vector3(-150.0, 0.0, -330.0), 16.0)

	# Moving traffic: a jeep up and down the central avenue and one on the
	# front road inside the wall (positions set in _process).
	_jeep_avenue = _base_jeep(r, Vector3(0.0, 0.0, -340.0), 0.0, olive)
	_jeep_front = _base_jeep(r, Vector3(-140.0, 0.0, -311.0), 180.0, _mm["olive_dk"])

	# Stage 1 outposts: the two sites outside the walls.
	_build_outposts(r)


func _build_outposts(r: Node3D) -> void:
	# Stage 1 (2026-12-18): outposts. Two small sites outside the compound's
	# walls, each with its own sandbag emplacements (MISSION_WALLS), a shelter
	# and one signature prop - a signal mast on the ridge, a barn, silo and wind
	# pump at the farm. Hostiles come from MISSION_ENEMIES unchanged.
	var timber: Material = _mm["crate"]
	var roof_m: Material = _mm["olive_dk"]
	var dark: Material = _mm["olive_dk"]
	var concrete_dk: Material = _mm["concrete_dk"]

	# --- Ridge listening post, east of the compound walls ------------------
	# Shelter sits 12 m behind the two marks so the hostiles stand in front of it
	# and the run to either sandbag wall never crosses a wall.
	var o1 := Vector3(205.0, 0.0, -314.0)
	# Timber shelter open to the valley (+z, toward the perch): two side walls,
	# back wall on the far side, slab roof with a hazard-painted front edge, and
	# a radio table inside.
	_base_box(r, Vector3(0.22, 2.35, 3.4), o1 + Vector3(-2.2, 1.175, 0.0), timber, true, "wood")
	_base_box(r, Vector3(0.22, 2.35, 3.4), o1 + Vector3(2.2, 1.175, 0.0), timber, true, "wood")
	_base_box(r, Vector3(4.6, 2.35, 0.22), o1 + Vector3(0.0, 1.175, -1.6), timber, true, "wood")
	_box(r, Vector3(5.3, 0.18, 4.1), o1 + Vector3(0.0, 2.44, 0.0), roof_m)
	# Dark fascia instead of hazard paint: the ridge post is a listening post, not a gate.
	_box(r, Vector3(5.1, 0.26, 0.14), o1 + Vector3(0.0, 2.55, 2.03), dark)
	_box(r, Vector3(1.5, 0.08, 0.7), o1 + Vector3(-1.5, 0.95, -1.05), timber)
	for tx in [-2.1, -0.9]:
		_box(r, Vector3(0.10, 0.92, 0.6), o1 + Vector3(tx, 0.46, -1.05), dark)
	_box(r, Vector3(0.42, 0.34, 0.30), o1 + Vector3(-1.35, 1.16, -1.0), dark)
	_cyl(r, 0.02, 1.5, o1 + Vector3(-1.12, 1.75, -1.0), Vector3.ZERO, _mm["metal"])
	_base_mast(r, o1 + Vector3(3.4, 0.0, 1.2), 9.0)
	_base_crates(r, o1 + Vector3(-3.7, 0.0, 2.4), 20.0)
	_base_drums(r, o1 + Vector3(3.8, 0.0, 2.9))

	# --- Farm, west of the compound walls -----------------------------------
	var o2 := Vector3(-212.0, 0.0, -625.0)
	# Barn: stone plinth, timber walls, gable roof, dark door and two windows.
	_base_box(r, Vector3(9.6, 0.5, 6.6), o2 + Vector3(0.0, 0.25, -1.5), concrete_dk, true, "rock")
	_base_box(r, Vector3(9.2, 3.6, 6.2), o2 + Vector3(0.0, 2.3, -1.5), timber, true, "wood")
	_base_prism(r, 6.8, 2.3, 9.8, o2 + Vector3(0.0, 5.25, -1.5), roof_m)
	_box(r, Vector3(2.6, 2.7, 0.14), o2 + Vector3(-2.4, 1.85, 1.68), dark)
	_box(r, Vector3(2.2, 2.2, 0.10), o2 + Vector3(-2.4, 1.6, 1.72), timber)
	_box(r, Vector3(0.9, 0.8, 0.12), o2 + Vector3(2.3, 3.1, 1.66), _mm["glass"])
	_base_box(r, Vector3(0.14, 3.6, 0.14), o2 + Vector3(-2.4, 1.8, 1.78), dark, false)
	# Silo with a cap and a side pipe.
	_cyl(r, 1.75, 7.2, Vector3(o2.x + 6.6, 3.6, o2.z - 4.2), Vector3.ZERO, _mm["concrete"])
	_cyl(r, 2.0, 0.26, Vector3(o2.x + 6.6, 7.35, o2.z - 4.2), Vector3.ZERO, dark)
	_base_prism(r, 3.6, 1.1, 3.6, Vector3(o2.x + 6.6, 7.5, o2.z - 4.2), roof_m)
	_cyl(r, 0.18, 5.2, Vector3(o2.x + 5.0, 2.6, o2.z - 2.0), Vector3(0.0, 0.0, 26.0), _mm["metal"])
	# Wind pump: four legs, head, six-blade wheel facing the valley (+z).
	var wm := Vector3(o2.x - 11.0, 0.0, o2.z - 15.0)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_limb(r, wm + Vector3(sx * 1.9, 0.0, sz * 1.9), wm + Vector3(sx * 0.35, 11.2, sz * 0.35), 0.08, 0.05, dark)
	for lv in [3.6, 7.4]:
		var lw: float = 1.9 - 1.55 * (lv / 11.2)
		for sgn in [-1.0, 1.0]:
			var sd: float = sgn
			_limb(r, wm + Vector3(-lw, lv, sd * lw), wm + Vector3(lw, lv + 0.25, sd * lw), 0.05, 0.05, dark)
			_limb(r, wm + Vector3(sd * lw, lv, -lw), wm + Vector3(sd * lw, lv + 0.25, lw), 0.05, 0.05, dark)
	_box(r, Vector3(0.9, 0.75, 1.35), wm + Vector3(0.0, 11.55, 0.0), dark)
	_box(r, Vector3(0.10, 0.10, 2.4), wm + Vector3(0.0, 11.5, 1.6), _mm["metal"])
	_box(r, Vector3(0.06, 0.95, 1.7), wm + Vector3(0.0, 11.75, 2.9), timber)
	for bi in 6:
		var ba: float = float(bi) * TAU / 6.0
		var bpos: Vector3 = wm + Vector3(sin(ba) * 1.55, 11.55 + cos(ba) * 1.55, 0.78)
		_box(r, Vector3(0.46, 2.7, 0.07), bpos, _mm["metal"], Vector3(0.0, 0.0, -rad_to_deg(ba)))
	_cyl(r, 0.20, 0.34, wm + Vector3(0.0, 11.55, 0.80), Vector3(90.0, 0.0, 0.0), _mm["metal"])
	# Paddock fence behind the barn: posts every 5 m with two rails.
	for fi in 11:
		_box(r, Vector3(0.14, 1.25, 0.14), Vector3(o2.x - 25.0 + float(fi) * 5.0, 0.62, o2.z - 24.0), timber)
	for fy in [0.52, 1.0]:
		_box(r, Vector3(50.0, 0.09, 0.07), Vector3(o2.x - 0.0, fy, o2.z - 24.0), timber)
	# Hay bales in the yard corner.
	for hb in [Vector3(o2.x + 2.0, 0.65, o2.z - 8.6), Vector3(o2.x + 2.9, 0.65, o2.z - 8.3), Vector3(o2.x + 2.4, 1.75, o2.z - 8.45)]:
		var hp: Vector3 = hb
		var bale := _cyl(r, 0.62, 1.5, hp, Vector3(0.0, 0.0, 90.0), _mm["sand"])
		bale.rotation_degrees = Vector3(0.0, 12.0, 90.0)
	_base_drums(r, Vector3(o2.x + 4.6, 0.0, o2.z + 2.4))

	# --- Roadblock on the approach track, north-west of the compound ---------
	# Gravel track running down the valley, a hazard-striped boom between two
	# jersey barriers, a guard booth, a container turned strongpoint, a truck,
	# a jeep, tent, light poles and a flagpole. Marks sit on z -244, the boom 1 m
	# in front of them and everything solid behind them.
	var o3 := Vector3(-140.0, 0.0, -244.0)
	# Track surface: lighter than the compound gravel (0.112) or the road reads
	# as wet mud from the perch.
	var track_m: Material = _mat(Color(0.245, 0.212, 0.158), 0.96)
	_box(r, Vector3(7.5, 0.06, 96.0), Vector3(o3.x, 0.03, o3.z + 6.0), track_m)
	# Jersey barriers flanking the road closure.
	_base_box(r, Vector3(0.62, 1.0, 2.4), Vector3(o3.x - 6.4, 0.5, o3.z + 5.4), concrete_dk, true, "rock", Vector3(0.0, 8.0, 0.0))
	_base_box(r, Vector3(0.62, 1.0, 2.4), Vector3(o3.x + 6.2, 0.5, o3.z + 5.2), concrete_dk, true, "rock", Vector3(0.0, -11.0, 0.0))
	# Closed boom across the track, 3 m in front of the sandbags: pivot post,
	# striped arm, counterweight and the rest post on the far shoulder.
	_cyl(r, 0.13, 1.42, Vector3(o3.x - 1.5, 0.71, o3.z + 5.0), Vector3.ZERO, dark)
	_box(r, Vector3(7.0, 0.17, 0.17), Vector3(o3.x - 0.05, 1.10, o3.z + 5.0), _mm["hazard"], Vector3(0.0, 0.0, -3.0))
	_box(r, Vector3(0.52, 0.44, 0.40), Vector3(o3.x - 1.85, 0.82, o3.z + 4.9), dark)
	_cyl(r, 0.10, 1.16, Vector3(o3.x + 2.85, 0.58, o3.z + 5.0), Vector3.ZERO, dark)
	# Guard booth on a plinth, window band on the road side, door and a lamp.
	_base_box(r, Vector3(2.7, 0.22, 2.7), Vector3(o3.x - 9.4, 0.11, o3.z - 2.4), concrete_dk, true, "rock")
	_base_box(r, Vector3(2.3, 2.45, 2.3), Vector3(o3.x - 9.4, 1.44, o3.z - 2.4), _mm["wall"], true, "rock")
	_box(r, Vector3(3.0, 0.14, 3.0), Vector3(o3.x - 9.4, 2.74, o3.z - 2.4), roof_m)
	_box(r, Vector3(1.5, 0.62, 0.10), Vector3(o3.x - 9.4, 1.85, o3.z - 1.24), _mm["glass"])
	_box(r, Vector3(0.10, 0.62, 1.3), Vector3(o3.x - 8.24, 1.85, o3.z - 2.4), _mm["glass"])
	_box(r, Vector3(0.86, 1.85, 0.10), Vector3(o3.x - 10.2, 1.14, o3.z - 1.24), dark)
	var booth_lamp := StandardMaterial3D.new()
	booth_lamp.albedo_color = Color(0.25, 0.24, 0.20)
	booth_lamp.emission_enabled = true
	booth_lamp.emission = Color(1.0, 0.86, 0.60)
	booth_lamp.emission_energy_multiplier = 0.9
	_box(r, Vector3(0.3, 0.14, 0.3), Vector3(o3.x - 9.4, 2.52, o3.z - 1.12), booth_lamp)
	# Container strongpoint behind the right-hand emplacements.
	_base_container(r, Vector3(o3.x + 7.0, 0.0, o3.z - 5.5), 12.0, _mm["olive"])
	# Vehicles, tent and poles.
	_base_truck(r, Vector3(o3.x + 1.4, 0.0, o3.z - 11.0), 194.0, _mm["olive"])
	_base_jeep(r, Vector3(o3.x - 6.6, 0.0, o3.z + 8.6), 168.0, _mm["olive_dk"])
	_base_tent(r, Vector3(o3.x - 10.2, 0.0, o3.z - 13.0), 8.0)
	_base_light_pole(r, Vector3(o3.x - 4.6, 0.0, o3.z + 2.6), 0.0)
	_base_light_pole(r, Vector3(o3.x + 4.4, 0.0, o3.z - 17.0), 180.0)
	_base_flagpole(r, Vector3(o3.x - 3.4, 0.0, o3.z + 6.6))
	_base_drums(r, Vector3(o3.x + 9.6, 0.0, o3.z - 9.6))
	_base_crates(r, Vector3(o3.x - 8.6, 0.0, o3.z - 8.4), 15.0)


func _nearest_site_dist() -> float:
	var best := 1.0e9
	for st in MISSION_SITES:
		var sd: Dictionary = st
		var d: float = Vector2(player.position.x, player.position.z).distance_to(Vector2(float(sd["x"]), float(sd["z"])))
		best = minf(best, d)
	return best


func _yard_clear(x: float, z: float, half: float) -> bool:
	# Every hostile must stay readable from the pad (0, 46, 3): a footprint of
	# radius `half` at (x, z) is rejected when it comes within 4 m of the
	# straight line to any mark in MISSION_ENEMIES.
	for e in MISSION_ENEMIES:
		var ed: Dictionary = e
		var hz: float = -float(ed["dist"])
		var t: float = (3.0 - z) / (3.0 - hz)
		var lx: float = float(ed["x"]) * t
		if absf(x - lx) < half + 4.0:
			return false
	return true


func _base_sandbags(r: Node3D, centre: Vector3) -> void:
	# Sentry-post cover: the four 3.0 x 1.45 m concrete blast walls that used
	# to stand alone in the yard read as random walls through the scope. Same
	# footprint and height here (six courses, stretcher bond, two bags deep),
	# but it reads as a dug-in sandbag emplacement next to the sentry's booth
	# or crates, and the cover logic in MISSION_ENEMIES is untouched.
	var bag: Material = _mm["sand"]
	for row in 6:
		var y: float = 0.115 + float(row) * 0.212
		var shift: float = 0.0 if (row % 2) == 0 else 0.14
		for i in 5:
			for iz in [-0.145, 0.145]:
				_add_bag(r, Vector3(centre.x - 1.12 + shift + float(i) * 0.56, y + (0.0 if iz > 0.0 else 0.0), centre.z + float(iz)), 0.0, bag, 1.0)
	_base_solid(r, Vector3(3.05, 1.42, 0.58), Vector3(centre.x, 0.71, centre.z), "dirt")


func _base_jeep(r: Node3D, pos: Vector3, yaw: float, mat: Material) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	root.rotation_degrees.y = yaw
	r.add_child(root)
	var dark: Material = _mm["olive_dk"]
	_box(root, Vector3(1.9, 0.72, 4.2), Vector3(0.0, 0.95, 0.0), mat)
	_box(root, Vector3(1.74, 0.62, 1.5), Vector3(0.0, 1.55, 0.15), mat)
	_box(root, Vector3(1.6, 0.46, 0.10), Vector3(0.0, 1.62, 0.92), _mm["glass"])
	_box(root, Vector3(1.8, 0.5, 1.9), Vector3(0.0, 1.42, -1.15), dark)
	for wz in [-1.3, 1.3]:
		for wx in [-0.95, 0.95]:
			_cyl(root, 0.42, 0.28, Vector3(wx, 0.42, wz), Vector3(0.0, 0.0, 90.0), _mm["rubber"])
	return root


func _base_tent(r: Node3D, pos: Vector3, yaw: float) -> void:
	var root := Node3D.new()
	root.position = pos
	root.rotation_degrees.y = yaw
	r.add_child(root)
	_base_box(root, Vector3(5.2, 1.9, 3.6), Vector3(0.0, 0.95, 0.0), _mm["olive"], true, "wood")
	_base_prism(root, 3.7, 1.25, 5.3, Vector3(0.0, 2.52, 0.0), _mm["olive_dk"])
	_box(root, Vector3(1.0, 1.5, 0.12), Vector3(2.62, 0.78, 0.0), _mm["olive_dk"], Vector3(0.0, 90.0, 0.0))


func _base_crates(r: Node3D, pos: Vector3, yaw: float) -> void:
	var root := Node3D.new()
	root.position = pos
	root.rotation_degrees.y = yaw
	r.add_child(root)
	var wood: Material = _mm["crate"]
	for layer in 2:
		for i in (3 - layer):
			_box(root, Vector3(1.3, 0.95, 1.2), Vector3(-1.4 + float(i + layer) * 1.4, 0.5 + float(layer) * 0.95, 0.0), wood)


func _base_drums(r: Node3D, pos: Vector3) -> void:
	# Fuel drums: the small red/olive clutter that makes a yard look used.
	var mats: Array = [_mm["red"], _mm["olive"], _mm["blue"]]
	var offs: Array = [Vector2(0.0, 0.0), Vector2(0.66, 0.12), Vector2(0.30, 0.70)]
	for i in 3:
		var o: Vector2 = offs[i]
		_cyl(r, 0.29, 0.88, Vector3(pos.x + o.x, 0.44, pos.z + o.y), Vector3.ZERO, mats[i])


func _base_light_pole(r: Node3D, pos: Vector3, yaw: float) -> void:
	var root := Node3D.new()
	root.position = pos
	root.rotation_degrees.y = yaw
	r.add_child(root)
	_cyl(root, 0.11, 6.6, Vector3(0.0, 3.3, 0.0), Vector3.ZERO, _mm["metal"])
	_box(root, Vector3(0.10, 0.10, 1.1), Vector3(0.0, 6.6, -0.5), _mm["metal"])
	var lamp := StandardMaterial3D.new()
	lamp.albedo_color = Color(0.25, 0.24, 0.20)
	lamp.emission_enabled = true
	lamp.emission = Color(1.0, 0.86, 0.60)
	lamp.emission_energy_multiplier = 0.9
	_box(root, Vector3(0.42, 0.16, 0.62), Vector3(0.0, 6.50, -1.05), lamp)


func _base_flagpole(r: Node3D, pos: Vector3) -> void:
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	_cyl(root, 0.09, 13.0, Vector3(0.0, 6.5, 0.0), Vector3.ZERO, _mm["white"])
	_ball(root, 0.16, Vector3(0.0, 13.05, 0.0), _mm["hazard"])
	var pm := PlaneMesh.new()
	pm.size = Vector2(2.2, 1.35)
	pm.subdivide_width = 8
	pm.subdivide_depth = 2
	var mi := MeshInstance3D.new()
	mi.mesh = pm
	var fm := ShaderMaterial.new()
	var fsh := Shader.new()
	fsh.code = Shaders.FLAG_SHADER
	fm.shader = fsh
	mi.material_override = fm
	mi.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	mi.position = Vector3(1.15, 12.2, 0.0)
	root.add_child(mi)
	_flags.append(fm)


func _base_beacon(parent: Node, pos: Vector3) -> void:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.55, 0.10, 0.07)
	m.emission_enabled = true
	m.emission = Color(1.0, 0.16, 0.08)
	m.emission_energy_multiplier = 1.0
	_ball(parent, 0.26, pos, m)
	_beacons.append(m)


func _base_mast(r: Node3D, pos: Vector3, height: float) -> void:
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	_cyl(root, 0.14, height, Vector3(0.0, height * 0.5, 0.0), Vector3.ZERO, _mm["metal"])
	for gy in [0.55, 0.8, 1.0]:
		var g: float = gy
		_box(root, Vector3(1.6 - (g - 0.55) * 2.2, 0.08, 0.08), Vector3(0.0, height * g, 0.0), _mm["metal"])
	_base_beacon(root, Vector3(0.0, height + 0.1, 0.0))


func _build_mission_vegetation(r: Node3D) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 905321
	var trunk_mat := _bark_mat()
	var leaf_sh := Shader.new()
	leaf_sh.code = Shaders.LEAF_SHADER
	var leaf_mats := []
	var leaf_pairs := [
		[Color(0.036, 0.070, 0.040), Color(0.095, 0.160, 0.080)],
		[Color(0.050, 0.090, 0.048), Color(0.135, 0.195, 0.092)],
		[Color(0.062, 0.105, 0.050), Color(0.165, 0.215, 0.098)],
	]
	for pair in leaf_pairs:
		var lsm := ShaderMaterial.new()
		lsm.shader = leaf_sh
		lsm.set_shader_parameter("leaf_dark", pair[0])
		lsm.set_shader_parameter("leaf_light", pair[1])
		leaf_mats.append(lsm)
	var rsh := Shader.new()
	rsh.code = Shaders.ROCK_SHADER
	var stone := []
	for pair in [[Color(0.150, 0.140, 0.128), Color(0.360, 0.335, 0.295)], [Color(0.110, 0.105, 0.098), Color(0.285, 0.265, 0.235)]]:
		var rsm := ShaderMaterial.new()
		rsm.shader = rsh
		Shaders.bind(rsm, "rock", "rock", true)
		rsm.set_shader_parameter("rock_dark", pair[0])
		rsm.set_shader_parameter("rock_light", pair[1])
		stone.append(rsm)
	# Valley trees ring the compound (never inside it) and stay out of the
	# corridor between the cliff foot and the gate where the sightline runs low.
	var placed := 0
	var guard := 0
	while placed < 170 and guard < 3000:
		guard += 1
		var tx := rng.randf_range(-250.0, 250.0)
		var tz := rng.randf_range(-800.0, -170.0)
		if absf(tx) < 188.0 and tz < -288.0 and tz > -712.0:
			continue
		if tz > -300.0 and absf(tx) < 80.0:
			continue
		# Valley walls now start at |x| = 240, so trees there climb the slope.
		var kind := 0 if rng.randf() < 0.82 else 1
		_add_tree(r, kind, Vector3(tx, _mission_height(tx, tz), tz), rng.randf_range(1.0, 2.1), trunk_mat, leaf_mats, rng, _base_solids)
		placed += 1
	# Scrub along the spur flanks.
	for i in 70:
		var rx := rng.randf_range(14.0, 120.0) * (-1.0 if (i % 2 == 0) else 1.0)
		var rz := rng.randf_range(-150.0, 30.0)
		_add_tree(r, 1, Vector3(rx, _mission_height(rx, rz), rz), rng.randf_range(0.22, 0.42), trunk_mat, leaf_mats, rng)
	# Scrub on the rear flank, kept clear of the rear trail (|x| <= 3) so the
	# stake line reads cleanly. With the climb on the back slope this is the
	# view straight ahead, so the scrub is fuller (0.32..0.72) and 36 young
	# conifers stand on the far flanks of the same slope.
	for i in 130:
		var qx := rng.randf_range(7.0, 110.0) * (-1.0 if (i % 2 == 0) else 1.0)
		var qz := rng.randf_range(14.0, 160.0)
		_add_tree(r, 1, Vector3(qx, _mission_height(qx, qz), qz), rng.randf_range(0.32, 0.72), trunk_mat, leaf_mats, rng)
	for i in 36:
		var cx := rng.randf_range(24.0, 108.0) * (-1.0 if (i % 2 == 0) else 1.0)
		var cz := rng.randf_range(16.0, 156.0)
		_add_tree(r, 0, Vector3(cx, _mission_height(cx, cz), cz), rng.randf_range(0.60, 1.25), trunk_mat, leaf_mats, rng, _base_solids)
	# Conifers climbing the valley walls, under the shader's forest belt (the
	# shader stops painting forest above ~140 m, so nothing stands on the snow).
	for i in 90:
		var fx := rng.randf_range(248.0, 420.0) * (-1.0 if (i % 2 == 0) else 1.0)
		var fz := rng.randf_range(-760.0, 110.0)
		var fy := _mission_height(fx, fz)
		if fy > 128.0 or fy < 2.0:
			continue
		_add_tree(r, 0, Vector3(fx, fy, fz), rng.randf_range(1.5, 2.6), trunk_mat, leaf_mats, rng, _base_solids)
	for i in 30:
		var gx2 := rng.randf_range(-250.0, 250.0)
		var gz2 := rng.randf_range(-970.0, -840.0)
		var gy2 := _mission_height(gx2, gz2)
		if gy2 > 128.0:
			continue
		_add_tree(r, 0, Vector3(gx2, gy2, gz2), rng.randf_range(1.5, 2.6), trunk_mat, leaf_mats, rng, _base_solids)
	# Boulders on the cliff and spur shoulders: never within 9 m of the lane,
	# so they cannot sit in the 6-degree cone of fire from the perch.
	for i in 34:
		var bx := rng.randf_range(9.0, 46.0) * (-1.0 if (i % 2 == 0) else 1.0)
		var bz := rng.randf_range(-120.0, 4.0)
		var sz := Vector3(rng.randf_range(1.0, 3.2), rng.randf_range(0.8, 2.4), rng.randf_range(1.0, 3.2))
		_add_rock(r, Vector3(bx, _mission_height(bx, bz) + sz.y * 0.25, bz), sz, stone[i % 2], rng.randf() * TAU, _base_solids)
	# A few boulders on the valley floor outside the wall.
	for i in 30:
		var gx := rng.randf_range(-240.0, 240.0)
		var gz := rng.randf_range(-790.0, -180.0)
		if absf(gx) < 190.0 and gz < -285.0 and gz > -715.0:
			continue
		if gz > -300.0 and absf(gx) < 80.0:
			continue
		var gs := Vector3(rng.randf_range(1.2, 3.6), rng.randf_range(0.7, 2.0), rng.randf_range(1.2, 3.6))
		_add_rock(r, Vector3(gx, gs.y * 0.3, gz), gs, stone[(i + 1) % 2], rng.randf() * TAU, _base_solids)


func _build_mission_grass(r: Node3D) -> void:
	# 11,000 grass tufts (the same 14-blade mesh as the range) on the rear flank
	# and the pad shoulder: the player now walks 140 m up this slope, so the
	# ground needs foreground detail instead of one flat shader tone. Root/tip
	# colours are tuned to the mission scrub palette, and cast shadows stay off
	# like the range tufts.
	var rng := RandomNumberGenerator.new()
	rng.seed = 447021
	var mesh := _make_tuft_mesh(rng)
	var gsh := Shader.new()
	gsh.code = Shaders.GRASS_SHADER
	var gmat := ShaderMaterial.new()
	gmat.shader = gsh
	gmat.set_shader_parameter("root_color", Color(0.060, 0.078, 0.036))
	gmat.set_shader_parameter("tip_color", Color(0.240, 0.255, 0.125))
	gmat.set_shader_parameter("dry_color", Color(0.350, 0.295, 0.155))
	_foliage_mats.append(gmat)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	# 15,000 (was 11,000) to match the range's denser, finer tufts.
	var count := 15000
	mm.instance_count = count
	for i in count:
		var x := 0.0
		var z := 0.0
		if i < 11000:
			# Rear flank corridor, 24 m wide around the trail (about 4.5 tufts
			# per square metre); the trail itself stays thinned so the stakes
			# line stays readable.
			var t := rng.randf_range(0.0, 1.0)
			z = 3.0 + t * 147.0
			x = rng.randf_range(-12.0, 12.0)
			if absf(x) < 2.2 and rng.randf() < 0.72:
				x = 3.2 + rng.randf_range(0.0, 4.0) * (1.0 if rng.randf() < 0.5 else -1.0)
		else:
			# Pad shoulder and the top of the front spur near the perch.
			z = rng.randf_range(-34.0, 4.0)
			x = 3.6 + absf(rng.randf_range(0.0, 16.0))
			x *= 1.0 if rng.randf() < 0.5 else -1.0
		var gy: float = _mission_height(x, z)
		var gx: float = _mission_height(x + 0.6, z)
		var gz: float = _mission_height(x, z + 0.6)
		var ny: float = 0.6 / sqrt(0.36 + (gx - gy) * (gx - gy) + (gz - gy) * (gz - gy))
		if ny < 0.80:
			continue
		var sc := rng.randf_range(0.55, 1.10)
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc * rng.randf_range(0.80, 1.25), sc))
		mm.set_instance_transform(i, Transform3D(basis, Vector3(x, gy + 0.01, z)))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = gmat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	r.add_child(mmi)


func _build_climb_rig(r: Node3D) -> void:
	# Trail stakes on alternating sides every ~16 m along the climb so the route
	# reads from the back valley (the flank is already a walkable slope, no path
	# mesh needed). Alternating yellow flags, 2.4 m off the line.
	var hazard: Material = _mm["hazard"]
	var metal: Material = _mm["metal"]
	var count := 0
	for i in CLIMB_PATH.size() - 1:
		var a: Vector2 = CLIMB_PATH[i]
		var b: Vector2 = CLIMB_PATH[i + 1]
		var dir := (b - a).normalized()
		var perp := Vector2(-dir.y, dir.x)
		var n := int(maxf(1.0, roundf(a.distance_to(b) / 16.0)))
		for k in n:
			var p: Vector2 = a.lerp(b, float(k) / float(n)) + perp * (2.4 if (count % 2 == 0) else -2.4)
			count += 1
			var gy: float = _mission_height(p.x, p.y)
			_cyl(r, 0.07, 2.0, Vector3(p.x, gy + 1.0, p.y), Vector3.ZERO, metal)
			_box(r, Vector3(0.46, 0.30, 0.05), Vector3(p.x, gy + 1.85, p.y), hazard)


func _set_mission_map(on: bool) -> void:
	# One switch swaps the flat range for the mountain map: visibility, the
	# range ground collider (its 5000 m plane sits at y = 0 under the whole
	# valley and would swallow every downhill shot), the base colliders, and
	# the player's feet. The terrain has to exist first (built at _ready).
	if range_root == null or base_root == null or _mission_map_on == on:
		return
	_mission_map_on = on
	# The valley needs real aerial perspective to layer the ridges (a ridge at
	# 1500 m is ~40% haze); the flat range keeps thin 0.00011 haze so the
	# 2200 m boards stay crisp (the old 0.00024 put 41% fog on the far lanes).
	if _env != null:
		_env.fog_density = 0.00034 if on else 0.00011
	range_root.visible = not on
	base_root.visible = on
	if _range_ground_body != null:
		_range_ground_body.collision_layer = 0 if on else 1
	for b in _base_solids:
		if is_instance_valid(b):
			b.collision_layer = 1 if on else 0
	for b in _range_solids:
		if is_instance_valid(b):
			b.collision_layer = 0 if on else 1
	# Props: mark which map they belong to is live, then put back anything
	# broken/knocked so a hidden prop never keeps an invisible collider.
	for p in props:
		if is_instance_valid(p):
			p.set_meta("on", p.collision_layer != 0)
			Props.reset(p)
	if player != null:
		if on:
			# The pad lip: the mesh under the capsule settles at y ~ 46.3, so the
			# eye ends up ~ 47.9 m up, looking down 4.6 degrees at the 455 m
			# walker on the parade ground.
			player.position = Vector3(0.0, _mission_height(0.0, 0.6) + 0.25, 0.6)
			player.velocity = Vector3.ZERO
			yaw = 0.0
			pitch = -0.10
		else:
			player.position = Vector3(0.0, 0.05, 1.2)
			player.velocity = Vector3.ZERO
			yaw = -0.0593
			pitch = -0.0045


func _spawn_targets() -> void:
	for d in TARGET_DISTS:
		var t := _make_target(d)
		t.position.x = float(TARGET_X[d])
		targets.append(t)
		if int(d) == 500:
			moving_target = t


func _make_target(dist: float) -> Node3D:
	var t := Node3D.new()
	t.position = Vector3(0.0, 0.0, -dist)
	t.set_meta("distance", dist)
	# Long-range lanes carry larger boards (standard 2 km range practice): at
	# 2x a 2 km silhouette is ~13 px tall at 16x instead of a 6 px speck. The
	# scale carries the hit boxes and berm with it; mass/topple stay per kind.
	var grow: float = clampf(dist / 1000.0, 1.0, 2.0)
	if grow > 1.0:
		t.scale = Vector3(grow, grow, grow)
	add_child(t)
	# The fall animation rotates only the silhouette and its hit boxes; the
	# earth backstop stays fixed. Rotating the old root t buried the berm
	# underground (and broke its collider) on the very first hit.
	var pivot := Node3D.new()
	pivot.name = "Pivot"
	t.add_child(pivot)
	t.set_meta("pivot", pivot)
	var bodies: Array = []
	t.set_meta("hit_bodies", bodies)
	var kind: String = str(TARGET_KINDS.get(dist, "armor"))
	var kdef: Dictionary = TARGET_KIND_DEFS[kind]
	t.set_meta("kind", kind)
	t.set_meta("mass", float(kdef["mass"]))
	var pk: float = float(kdef["thick"])
	var plate := _mat(kdef["color"], float(kdef["rough"]), float(kdef["metal"]))
	var metal := _mat_metal

	# The base plate stays upright; post and silhouette tip from the pivot.
	_box(t, Vector3(0.95, 0.08, 0.55), Vector3(0.0, 0.04, 0.0), metal)
	bodies.append(_add_target_collider(t, t, Vector3(0.95, 0.08, 0.55), Vector3(0.0, 0.04, 0.0), dist, "LEGS"))
	_box(pivot, Vector3(0.08, 0.86, 0.08), Vector3(0.0, 0.48, 0.0), metal)
	var edge := _mat(Color(0.07, 0.075, 0.08), 0.68, 0.35)
	# Torn-through material at the hole wall: raw pale plywood, bright sheared
	# steel, grey aggregate concrete.
	var core_col := Color(0.86, 0.73, 0.50)
	if str(kdef["surface"]) == "steel":
		core_col = Color(0.66, 0.68, 0.72)
	elif str(kdef["surface"]) == "rock":
		core_col = Color(0.62, 0.61, 0.57)
	var core := _flat_mat(core_col, 0.72, 0.4 if str(kdef["surface"]) == "steel" else 0.0)
	_plate_box(pivot, Vector3(0.20, 0.84, pk), Vector3(-0.16, 0.50, 0.02), plate, edge, core)
	_plate_box(pivot, Vector3(0.20, 0.84, pk), Vector3(0.16, 0.50, 0.02), plate, edge, core)
	_plate_box(pivot, Vector3(0.64, 0.70, pk), Vector3(0.0, 1.24, 0.02), plate, edge, core)
	_plate_box(pivot, Vector3(0.80, 0.20, pk), Vector3(0.0, 1.48, 0.02), plate, edge, core)
	_plate_box(pivot, Vector3(0.14, 0.52, pk), Vector3(-0.44, 1.22, 0.02), plate, edge, core)
	_plate_box(pivot, Vector3(0.14, 0.52, pk), Vector3(0.44, 1.22, 0.02), plate, edge, core)
	_plate_box(pivot, Vector3(0.27, 0.30, pk), Vector3(0.0, 1.71, 0.02), plate, edge, core)

	# Layered scoring rings on the chest, facing the shooter (+Z): alternating
	# white/black rings with a red centre and a dark bullseye, instead of one
	# white disc and one red disc with a step between them.
	var white := _mat(Color(0.83, 0.82, 0.77), 0.80)
	var black := _mat(Color(0.065, 0.07, 0.075), 0.72)
	var red := _mat(Color(0.64, 0.085, 0.065), 0.68)
	var layers := [
		[0.178, 0.008, 0.084, white],
		[0.150, 0.008, 0.088, black],
		[0.122, 0.008, 0.092, white],
		[0.092, 0.008, 0.096, red],
		[0.024, 0.008, 0.100, black],
	]
	# Ring layers are Pierce discs too, so a hole punched through the chest also
	# removes the painted rings around it (real torn paper/board, not a decal).
	for layer in layers:
		var rr: float = layer[0]
		var th: float = layer[1]
		var zz: float = layer[2]
		var rm := MeshInstance3D.new()
		rm.material_override = layer[3]
		rm.position = Vector3(0.0, TARGET_Y, zz)
		rm.set_meta("pk", "disc")
		rm.set_meta("radius", rr)
		rm.set_meta("thick", th)
		rm.set_meta("holes", [])
		pivot.add_child(rm)
		Pierce.rebuild(rm)

	# Earth backstop behind the silhouette: gives the plate contrast and
	# catches misses instead of letting them vanish into the grass.
	var berm_mat := _mat(Color(0.22, 0.17, 0.12), 1.0)
	var berm_mesh := SphereMesh.new()
	berm_mesh.radius = 1.0
	berm_mesh.height = 2.0
	berm_mesh.radial_segments = 18
	berm_mesh.rings = 8
	var bm := MeshInstance3D.new()
	bm.mesh = berm_mesh
	bm.material_override = berm_mat
	bm.position = Vector3(0.0, 0.02, -2.5)
	bm.scale = Vector3(3.1, 0.72, 1.35)
	t.add_child(bm)
	# Two lower shoulder lobes break up the single-squashed-sphere silhouette so
	# the backstop reads as a dug earth bank when scoped, not a brown egg.
	var lobes := [
		[Vector3(1.65, 0.02, -2.55), Vector3(1.55, 0.50, 1.15), Color(0.235, 0.185, 0.132)],
		[Vector3(-1.45, 0.02, -2.45), Vector3(1.35, 0.42, 1.05), Color(0.205, 0.160, 0.118)],
	]
	for lobe in lobes:
		var lm := MeshInstance3D.new()
		var lmesh := SphereMesh.new()
		lmesh.radius = 1.0
		lmesh.height = 2.0
		lmesh.radial_segments = 16
		lmesh.rings = 7
		lm.mesh = lmesh
		lm.material_override = _mat(lobe[2], 1.0)
		lm.position = lobe[0]
		lm.scale = lobe[1]
		t.add_child(lm)
	# A few rocks and scrub clumps at the foot of the bank (kept outside the
	# silhouette's x span so they never block a hitbox).
	var rock_mat := _mat(Color(0.23, 0.21, 0.18), 0.95, 0.0)
	var scrub_mat := _mat(Color(0.115, 0.155, 0.075), 0.96, 0.0)
	for rk in [[-1.95, 0.10, -1.55, 0.17], [1.78, 0.08, -1.62, 0.14], [2.38, 0.07, -2.02, 0.12], [-2.32, 0.07, -2.00, 0.11]]:
		_ball(t, rk[3], Vector3(rk[0], rk[1], rk[2]), rock_mat, Vector3(1.35, 0.80, 1.05))
		if float(rk[2]) > -1.70:
			# Only the two front rocks stand proud of the berm box (front face at
			# local z -1.60), so only they can be the first thing a round meets.
			var rb := StaticBody3D.new()
			rb.collision_layer = 1
			rb.collision_mask = 0
			rb.set_meta("surface", "rock")
			var rcs := CollisionShape3D.new()
			var rs := SphereShape3D.new()
			rs.radius = maxf(0.16, float(rk[3]) * 1.25)
			rcs.shape = rs
			rcs.position = Vector3(rk[0], rk[1], rk[2])
			rb.add_child(rcs)
			t.add_child(rb)
	for sb in [[-1.55, 0.12, -1.72], [1.42, 0.11, -1.78], [-2.15, 0.10, -1.35]]:
		_ball(t, 0.16, Vector3(sb[0], sb[1], sb[2]), scrub_mat, Vector3(1.25, 0.72, 1.10))
	var berm_body := StaticBody3D.new()
	berm_body.collision_layer = 1
	berm_body.collision_mask = 0
	berm_body.set_meta("surface", "dirt")
	var bcs := CollisionShape3D.new()
	var bshape := BoxShape3D.new()
	bshape.size = Vector3(6.2, 1.05, 1.4)
	bcs.shape = bshape
	bcs.position = Vector3(0.0, 0.52, -2.3)
	berm_body.add_child(bcs)
	t.add_child(berm_body)

	# Colliders match the visible plates: the old 1.02 m chest box scored hits
	# in empty air beside the arms, and the post/base had no collider at all.
	bodies.append(_add_target_collider(pivot, t, Vector3(0.27, 0.30, 0.18), Vector3(0.0, 1.71, 0.02), dist, "HEAD"))
	bodies.append(_add_target_collider(pivot, t, Vector3(0.64, 0.70, 0.18), Vector3(0.0, 1.24, 0.02), dist, "CHEST"))
	bodies.append(_add_target_collider(pivot, t, Vector3(0.80, 0.20, 0.18), Vector3(0.0, 1.48, 0.02), dist, "CHEST"))
	bodies.append(_add_target_collider(pivot, t, Vector3(0.14, 0.52, 0.18), Vector3(-0.44, 1.22, 0.02), dist, "CHEST"))
	bodies.append(_add_target_collider(pivot, t, Vector3(0.14, 0.52, 0.18), Vector3(0.44, 1.22, 0.02), dist, "CHEST"))
	bodies.append(_add_target_collider(pivot, t, Vector3(0.22, 0.84, 0.18), Vector3(-0.16, 0.50, 0.02), dist, "LEGS"))
	bodies.append(_add_target_collider(pivot, t, Vector3(0.22, 0.84, 0.18), Vector3(0.16, 0.50, 0.02), dist, "LEGS"))
	bodies.append(_add_target_collider(pivot, t, Vector3(0.08, 0.86, 0.12), Vector3(0.0, 0.48, 0.0), dist, "LEGS"))
	return t


func _add_target_collider(parent: Node3D, root: Node3D, size: Vector3, center: Vector3, dist: float, zone: String) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.add_to_group("target")
	body.set_meta("distance", dist)
	body.set_meta("zone", zone)
	body.set_meta("target_root", root)
	# Penetration and sound come from the target kind, read off the root so the
	# four silhouettes never need a per-type collider builder.
	var kd: Dictionary = TARGET_KIND_DEFS.get(str(root.get_meta("kind", "armor")), TARGET_KIND_DEFS["armor"])
	body.set_meta("surface", str(kd["surface"]))
	body.set_meta("penetrable", bool(kd["penetrable"]))
	body.set_meta("pen_mm", float(kd["pen_mm"]))
	body.set_meta("pen_k", float(kd["pen_k"]))
	body.set_meta("pen_min", float(kd["pen_min"]))
	body.set_meta("topple", float(kd["topple"]))
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	cs.position = center
	body.add_child(cs)
	parent.add_child(body)
	return body


func _set_target_active(t: Node3D, active: bool) -> void:
	var layer := 1 if active else 0
	for b in t.get_meta("hit_bodies", []):
		if is_instance_valid(b):
			b.collision_layer = layer


func _spawn_player() -> void:
	player = CharacterBody3D.new()
	player.position = Vector3(0.0, 0.05, 1.2)
	player.collision_layer = 2
	player.collision_mask = 1
	add_child(player)
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.32
	cap.height = 1.8
	cs.shape = cap
	cs.position = Vector3(0.0, 0.9, 0.0)
	player.add_child(cs)

	cam = Camera3D.new()
	cam.position = Vector3(0.0, 1.66, 0.0)
	cam.fov = hip_fov
	cam.near = 0.05
	cam.far = 5000.0
	cam.current = true
	player.add_child(cam)

	# Chase camera for the slow-motion bullet cam. It rides behind and to the
	# side of the live round, then holds on the impact for half a second.
	bullet_cam_node = Camera3D.new()
	bullet_cam_node.fov = 55.0
	bullet_cam_node.near = 0.03
	bullet_cam_node.far = 5000.0
	bullet_cam_node.current = false
	add_child(bullet_cam_node)

	# First-person precision rifle built from primitives, hidden while scoped.
	# The original was three boxes and two tubes; this adds a wood fore-end and
	# buttstock, slotted top rail, banded handguard, muzzle brake with baffles,
	# a scope with objective/ocular bells, lenses, turrets and rings, folded
	# bipod, bolt handle and a separate pistol grip, so the silhouette reads as
	# a bolt-action sniper rifle rather than a grey pipe.
	viewmodel = Node3D.new()
	viewmodel.name = "Viewmodel"
	# Root sits at the scope, children are local to it, so scaling moves the
	# whole rifle deeper into the corner instead of pulling it toward the eye.
	viewmodel.position = Vector3(0.20, -0.135, -0.55)
	viewmodel.scale = Vector3(0.5, 0.5, 0.5)
	cam.add_child(viewmodel)
	var gun_mat := _mat(Color(0.105, 0.115, 0.115), 0.40, 0.62)
	var gun_dark := _mat(Color(0.035, 0.04, 0.042), 0.45, 0.50)
	var wood_sh := Shader.new()
	wood_sh.code = Shaders.WOOD_SHADER
	var stock_mat := ShaderMaterial.new()
	stock_mat.shader = wood_sh
	stock_mat.set_shader_parameter("wood_dark", Color(0.105, 0.060, 0.028))
	stock_mat.set_shader_parameter("wood_light", Color(0.255, 0.155, 0.080))
	var grip_mat := _mat(Color(0.10, 0.10, 0.095), 0.84, 0.0)
	var lens_mat := _mat(Color(0.04, 0.09, 0.13), 0.05, 0.85)
	lens_mat.emission_enabled = true
	lens_mat.emission = Color(0.05, 0.10, 0.15)
	lens_mat.emission_energy_multiplier = 0.35
	var brass_mat := _mat(Color(0.66, 0.50, 0.22), 0.34, 0.75)

	# Receiver, bolt shroud and slotted accessory rail.
	_box(viewmodel, Vector3(0.086, 0.108, 0.46), Vector3(0.0, -0.080, 0.0), gun_mat)
	_cyl(viewmodel, 0.030, 0.10, Vector3(0.0, -0.078, 0.235), Vector3(90, 0, 0), gun_mat)
	_box(viewmodel, Vector3(0.060, 0.026, 0.42), Vector3(0.0, -0.018, -0.02), gun_dark)
	for i in 8:
		_box(viewmodel, Vector3(0.064, 0.008, 0.024), Vector3(0.0, -0.002, -0.225 + float(i) * 0.062), gun_mat)
	# Bolt group: body, shroud, handle and knob share one pivot so the cycle
	# (lift, pull back, push forward, close) can be animated from bolt_timer.
	bolt_root = Node3D.new()
	bolt_root.name = "Bolt"
	bolt_root.position = BOLT_BASE
	viewmodel.add_child(bolt_root)
	_cyl(bolt_root, 0.0190, 0.30, Vector3(0.0, 0.0, 0.03), Vector3(90, 0, 0), gun_mat)
	_cyl(bolt_root, 0.0215, 0.035, Vector3(0.0, 0.0, 0.160), Vector3(90, 0, 0), gun_dark)
	_cyl(bolt_root, 0.0230, 0.050, Vector3(0.0, 0.0, 0.200), Vector3(90, 0, 0), gun_dark)
	# Bolt handle angled back to the right with a round knob.
	# 3.5 cm longer than before: at full 64 deg lift the shorter handle's knob
	# sat behind the near scope eyepiece and the cycling hand looked detached.
	_cyl(bolt_root, 0.0095, 0.170, Vector3(0.0875, -0.015, 0.0175), Vector3(0, -28, 90), gun_mat)
	_ball(bolt_root, 0.0185, Vector3(0.168, -0.015, 0.055), gun_mat)

	# Detachable box magazine: own pivot so it can drop clear of the well on
	# reload; two brass rounds sit on top and show once it leaves the receiver.
	mag_root = Node3D.new()
	mag_root.name = "Magazine"
	mag_root.position = MAG_BASE
	viewmodel.add_child(mag_root)
	_box(mag_root, Vector3(0.050, 0.100, 0.115), Vector3.ZERO, gun_dark)
	_box(mag_root, Vector3(0.058, 0.012, 0.125), Vector3(0.0, -0.058, 0.0), gun_mat)
	for mz in [-0.012, 0.020]:
		_cyl(mag_root, 0.0100, 0.056, Vector3(0.010, 0.060, mz), Vector3(90, 0, 0), brass_mat)
		_ball(mag_root, 0.0095, Vector3(0.010, 0.060, mz - 0.034), brass_mat)

	# Wood fore-end with two barrel bands and a capped tip.
	_box(viewmodel, Vector3(0.086, 0.078, 0.50), Vector3(0.0, -0.096, -0.44), stock_mat)
	_box(viewmodel, Vector3(0.092, 0.084, 0.032), Vector3(0.0, -0.096, -0.70), gun_dark)
	_box(viewmodel, Vector3(0.096, 0.088, 0.030), Vector3(0.0, -0.096, -0.33), gun_dark)
	_box(viewmodel, Vector3(0.094, 0.086, 0.030), Vector3(0.0, -0.096, -0.61), gun_dark)

	# Barrel and muzzle brake: dark body with three lighter baffle rings and a
	# brass muzzle crown.
	_cyl(viewmodel, 0.0165, 0.86, Vector3(0.0, -0.082, -0.70), Vector3(90, 0, 0), gun_mat)
	_cyl(viewmodel, 0.0285, 0.16, Vector3(0.0, -0.082, -1.09), Vector3(90, 0, 0), gun_dark)
	for bz in [-1.035, -1.090, -1.145]:
		_cyl(viewmodel, 0.0330, 0.016, Vector3(0.0, -0.082, bz), Vector3(90, 0, 0), gun_mat)
	_cyl(viewmodel, 0.0210, 0.014, Vector3(0.0, -0.082, -1.178), Vector3(90, 0, 0), brass_mat)

	# Walnut buttstock, raised cheek piece, butt pad and sling swivel.
	_box(viewmodel, Vector3(0.078, 0.122, 0.40), Vector3(0.0, -0.112, 0.50), stock_mat)
	_box(viewmodel, Vector3(0.068, 0.046, 0.29), Vector3(0.0, -0.046, 0.40), stock_mat)
	_box(viewmodel, Vector3(0.090, 0.148, 0.036), Vector3(0.0, -0.118, 0.715), gun_dark)
	_box(viewmodel, Vector3(0.030, 0.036, 0.045), Vector3(0.0, -0.188, 0.62), gun_mat)
	_cyl(viewmodel, 0.012, 0.02, Vector3(0.0, -0.178, -0.70), Vector3(0, 0, 90), gun_mat)

	# Pistol grip, trigger guard and trigger.
	_box(viewmodel, Vector3(0.058, 0.175, 0.090), Vector3(0.0, -0.188, 0.215), grip_mat, Vector3(-13, 0, 0))
	_box(viewmodel, Vector3(0.050, 0.012, 0.14), Vector3(0.0, -0.150, 0.115), gun_dark)
	_box(viewmodel, Vector3(0.012, 0.042, 0.018), Vector3(0.0, -0.128, 0.12), gun_mat, Vector3(12, 0, 0))

	# Scope: 46 cm tube, flared objective bell, ocular bell, two glass lenses,
	# elevation/windage turrets and two ring mounts on the rail.
	var sy := 0.046
	_cyl(viewmodel, 0.026, 0.50, Vector3(0.0, sy, 0.03), Vector3(90, 0, 0), gun_dark)
	_cyl(viewmodel, 0.039, 0.115, Vector3(0.0, sy, -0.268), Vector3(90, 0, 0), gun_dark)
	_cyl(viewmodel, 0.045, 0.020, Vector3(0.0, sy, -0.330), Vector3(90, 0, 0), gun_mat)
	_cyl(viewmodel, 0.034, 0.10, Vector3(0.0, sy, 0.315), Vector3(90, 0, 0), gun_dark)
	_cyl(viewmodel, 0.037, 0.016, Vector3(0.0, sy, 0.368), Vector3(90, 0, 0), gun_mat)
	_cyl(viewmodel, 0.0345, 0.010, Vector3(0.0, sy, -0.334), Vector3(90, 0, 0), lens_mat)
	_cyl(viewmodel, 0.0285, 0.010, Vector3(0.0, sy, 0.370), Vector3(90, 0, 0), lens_mat)
	_cyl(viewmodel, 0.0125, 0.036, Vector3(0.0, sy + 0.040, 0.03), Vector3.ZERO, gun_mat)
	_cyl(viewmodel, 0.0125, 0.038, Vector3(sy + 0.034, sy, 0.03), Vector3(0, 0, 90), gun_mat)
	for rz in [-0.155, 0.175]:
		_cyl(viewmodel, 0.0315, 0.040, Vector3(0.0, sy, rz), Vector3(90, 0, 0), gun_mat)
		_box(viewmodel, Vector3(0.032, 0.062, 0.046), Vector3(0.0, sy - 0.050, rz), gun_mat)
		_box(viewmodel, Vector3(0.064, 0.020, 0.050), Vector3(0.0, sy - 0.078, rz), gun_dark)

	# Folded bipod tucked under the fore-end.
	_box(viewmodel, Vector3(0.092, 0.030, 0.050), Vector3(0.0, -0.140, -0.31), gun_dark)
	for bpx in [-0.034, 0.034]:
		_cyl(viewmodel, 0.0075, 0.30, Vector3(bpx, -0.148, -0.44), Vector3(90, 0, 0), gun_mat)
		_cyl(viewmodel, 0.0110, 0.030, Vector3(bpx, -0.148, -0.60), Vector3(90, 0, 0), gun_dark)

	# Hands and sleeves: gloved left hand cradling the fore-end, right hand on
	# the pistol grip, both arms running off the lower corners. Without these
	# the whole rifle hung in space under the HUD.
	var glove_mat := _mat(Color(0.048, 0.040, 0.032), 0.88, 0.0)
	var sleeve_mat := _mat(Color(0.072, 0.086, 0.056), 0.95, 0.0)
	var cuff_mat := _mat(Color(0.045, 0.052, 0.034), 0.92, 0.0)
	var arm_n0 := viewmodel.get_child_count()
	# Left palm under the fore-end, fingers curled up its camera-side face.
	_ball(viewmodel, 0.060, Vector3(-0.010, -0.176, -0.475), glove_mat, Vector3(0.95, 0.70, 1.12))
	for i in 4:
		var lf := _ball(viewmodel, 0.0155, Vector3(-0.051, -0.108, -0.535 + float(i) * 0.037), glove_mat, Vector3(0.95, 2.5, 0.95))
		lf.rotation_degrees = Vector3(4.0, 0.0, -5.0 + float(i) * 2.0)
	_limb(viewmodel, Vector3(-0.012, -0.200, -0.405), Vector3(-0.420, -1.000, 0.020), 0.088, 0.135, sleeve_mat)
	_limb(viewmodel, Vector3(-0.018, -0.215, -0.385), Vector3(-0.055, -0.285, -0.330), 0.096, 0.104, cuff_mat)
	# Tag the left hand/arm so the menu's loadout preview copies only the
	# rifle (v120 capture showed the sleeve hanging under the Kestrel).
	for ai in range(arm_n0, viewmodel.get_child_count()):
		viewmodel.get_child(ai).set_meta("arm", true)
	# Right palm wrapped on the grip, fingers on its camera side. The whole
	# hand lives under one pivot so it can travel to the bolt knob and to the
	# magazine during their animations.
	hand_r_root = Node3D.new()
	hand_r_root.name = "RightHand"
	hand_r_root.position = Vector3(-0.004, -0.214, 0.250)
	viewmodel.add_child(hand_r_root)
	_ball(hand_r_root, 0.052, Vector3.ZERO, glove_mat, Vector3(0.88, 0.86, 1.00))
	# A sleeve stub trails back from the palm: without it the cycling fist read as
	# a grey ball floating beside the scope with nothing attached behind it.
	_limb(hand_r_root, Vector3(0.006, 0.012, 0.030), Vector3(0.36, -0.50, 0.72), 0.058, 0.094, sleeve_mat)
	_limb(hand_r_root, Vector3(0.004, 0.008, 0.010), Vector3(0.030, 0.040, 0.075), 0.062, 0.070, cuff_mat)
	for i in 4:
		var rf := _ball(hand_r_root, 0.0155, Vector3(-0.045, 0.002, -0.072 + float(i) * 0.028), glove_mat, Vector3(0.95, 2.4, 0.95))
		rf.rotation_degrees = Vector3(10.0, 0.0, 8.0)

	# Muzzle flash: additive unshaded spikes plus a brief omni light, hidden
	# until a shot. Kept in its own pivot so it never inherits the bolt pose.
	flash_root = Node3D.new()
	flash_root.name = "MuzzleFlash"
	flash_root.position = Vector3(0.0, -0.082, -1.20)
	flash_root.visible = false
	viewmodel.add_child(flash_root)
	var flash_mat := StandardMaterial3D.new()
	flash_mat.albedo_color = Color(1.0, 0.72, 0.30, 0.95)
	flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	flash_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	flash_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_ball(flash_root, 0.070, Vector3(0.0, 0.0, -0.01), flash_mat, Vector3(1.0, 1.0, 1.6))
	_ball(flash_root, 0.042, Vector3(0.0, 0.0, -0.10), flash_mat, Vector3(0.55, 0.55, 3.4))
	_ball(flash_root, 0.036, Vector3(0.0, 0.0, -0.03), flash_mat, Vector3(3.0, 0.55, 0.75))
	_ball(flash_root, 0.034, Vector3(0.0, 0.02, -0.03), flash_mat, Vector3(0.55, 2.4, 0.75))
	for fm in flash_root.get_children():
		if fm is MeshInstance3D:
			fm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flash_light = OmniLight3D.new()
	flash_light.name = "FlashLight"
	flash_light.position = Vector3(0.0, -0.082, -1.25)
	flash_light.light_color = Color(1.0, 0.72, 0.36)
	flash_light.light_energy = 0.0
	flash_light.omni_range = 2.2
	flash_light.omni_attenuation = 1.6
	flash_light.shadow_enabled = false
	viewmodel.add_child(flash_light)

	for mi in viewmodel.get_children():
		if mi is MeshInstance3D:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Imported GLB guns hide every procedural rifle part and keep only the
	# right hand, so _show_gun() swaps visibility instead of rebuilding.
	for mi in viewmodel.get_children():
		if mi != hand_r_root and mi != flash_root and mi != flash_light:
			mi.set_meta("proc_only", true)
	_build_sidearms()


# ---------------------------------------------------------------------------
# Sidearms: a 1911 and a .357 revolver, drawn on F on the camera like the
# rifle viewmodel. Both held models are the credited GLBs (see
# _build_sidearms); short-range weapons: flat trajectory, no scope, no zero,
# no bullet-follow camera.
# ---------------------------------------------------------------------------

func _side_reset() -> void:
	side_ammo = side_mag
	side_reserve = int(side_def.get("spare", 0))
	side_timer = 0.0
	_side_reanim_reset()
	side_reloading = false
	side_reload_n = 0
	side_out = false
	side_aim = 0.0
	if side_vm != null:
		side_vm.visible = false
	if side_flash != null:
		side_flash.visible = false
	if viewmodel != null:
		viewmodel.visible = true


func _side_reanim_reset() -> void:
	side_anim_t = 0.0
	if side_slide != null:
		side_slide.position = side_slide_rest
	if side_cyl != null:
		side_cyl.rotation = side_cyl_rest


func _toggle_sidearm() -> void:
	if test_mode:
		return
	if bolt_timer > 0.0 or reload_timer > 0.0 or side_timer > 0.0:
		return
	side_out = not side_out
	aiming = false
	side_aim = 0.0
	if side_out:
		last_report = "SIDEARM  |  %s  |  %d / %d" % [str(side_def["name"]), side_ammo, side_mag]
	else:
		last_report = "RIFLE  |  %s  |  %d / %d" % [str(gun_def["name"]), ammo, gun_mag]
	if side_flash != null:
		side_flash.visible = false
	if viewmodel != null:
		viewmodel.visible = not side_out
	if side_vm != null:
		side_vm.visible = side_out
	_update_hud()


func _side_reload() -> void:
	if side_timer > 0.0 or side_ammo >= side_mag:
		return
	var want: int = side_mag - side_ammo
	if mission_active and not test_mode:
		want = mini(want, side_reserve)
	if want <= 0:
		last_report = "SIDEARM EMPTY  |  NO SPARE ROUNDS"
		_update_hud()
		return
	side_reload_n = want
	side_reloading = true
	side_timer = float(side_def["reload"])
	if not test_mode:
		var rp: AudioStreamPlayer = sfx_reload_1911 if str(side_def["id"]) == "1911" else sfx_reload_rev
		if rp != null:
			rp.pitch_scale = 0.98 + randf() * 0.04
			rp.play()
	last_report = "RELOADING  |  %s" % str(side_def["name"])
	_update_hud()


func _fire_sidearm() -> void:
	if side_timer > 0.0 or side_reloading:
		return
	if side_ammo <= 0:
		last_report = "SIDEARM EMPTY  |  press R to reload"
		_update_hud()
		return
	side_ammo -= 1
	side_timer = side_kick_time
	side_anim_t = side_kick_time
	shot_power = side_power
	shot_mass = float(side_def.get("mass_g", 9.7)) * 0.001
	shot_frag = float(Loadout.SIDE_AMMO["frag"])
	_recoil_age = 0.0
	_flash_t = 0.06
	shots_fired += 1
	if mission_active:
		_mission_shot_pending = true
		mission_shots += 1
		# No suppressor path on a sidearm: every shot is a full loud report.
		_mission_alert("shot_loud", player.position, null)
	if not test_mode:
		# Own recording per sidearm: the 1911 crack and the .357 boom are
		# different files, not the rifle shot pitched.
		var sp: AudioStreamPlayer = sfx_side_1911 if str(side_def["id"]) == "1911" else sfx_side_rev
		if sp != null:
			sp.pitch_scale = 0.97 + randf() * 0.06
			sp.play()
		if side_flash != null:
			side_flash.rotation.z = randf_range(0.0, TAU)
			side_flash.scale = Vector3.ONE * randf_range(0.78, 1.0)
			side_flash.visible = true
	var fwd := -cam.global_transform.basis.z
	var origin := cam.global_position + fwd * 0.05
	if not test_mode and side_vm != null:
		var mz: Vector3 = side_vm.global_transform * side_muzzle
		Fx.muzzle_smoke(self, mz, fwd, cam.global_transform.basis.y, cam.global_transform.basis.x)
	var b := BulletScript.new()
	add_child(b)
	b.setup(origin, fwd, side_speed, wind, -1.0 if test_mode else _wind_time, side_drag)
	b.max_life = float(Loadout.SIDE_AMMO["life"])
	b.struck.connect(_on_bullet_struck.bind(b))
	b.expired.connect(_on_bullet_expired.bind(b))
	b.near_miss.connect(_on_bullet_near_miss)
	_shot_close_call = false
	_shot_close_set.clear()
	if mission_active:
		for en in mission_enemies:
			if is_instance_valid(en) and not en.down:
				b.watchers.append({"enemy": en, "r": NEAR_PASS_R, "hit": false})
	projectiles.append(b)
	active_bullet = b
	last_report = "SIDEARM  |  %s  |  %d left" % [str(side_def["name"]), side_ammo]
	_update_hud()


func _side_hand(parent: Node, glove: Material, sleeve: Material, gy: float, gz: float = 0.0) -> void:
	# Right hand wrapped round the grip: palm behind, fingers across the front
	# strap, thumb along the frame, sleeve running back to the lower right.
	# gz shifts the hand to the GLB grip (the credited models sit ~3.5 cm
	# further forward than the old procedural grips).
	_ball(parent, 0.044, Vector3(0.012, gy - 0.040, 0.052 + gz), glove, Vector3(0.82, 1.25, 0.98))
	for i in 4:
		_ball(parent, 0.0125, Vector3(-0.004, gy - 0.005 - float(i) * 0.019, -0.002 + gz), glove, Vector3(1.0, 1.0, 1.45))
	_ball(parent, 0.013, Vector3(0.020, gy - 0.004, 0.020 + gz), glove, Vector3(0.8, 0.9, 1.8))
	_ball(parent, 0.011, Vector3(-0.023, gy + 0.024, 0.022 + gz), glove, Vector3(0.85, 0.9, 2.0))
	_limb(parent, Vector3(0.020, gy - 0.060, 0.085 + gz), Vector3(0.075, gy - 0.155, 0.240 + gz), 0.038, 0.050, sleeve)


# Path of a credited sidearm GLB by its Loadout id.
func _side_model_path(id: String) -> String:
	for sd in Loadout.SIDEARMS:
		if str(sd.get("id", "")) == id:
			return str(sd.get("model", ""))
	return ""


func _build_sidearms() -> void:
	if cam == null or side_vm != null:
		return
	var glove := _mat(Color(0.078, 0.064, 0.050), 0.88, 0.0)
	var sleeve := _mat(Color(0.105, 0.118, 0.098), 0.92, 0.0)
	var flash_mat := StandardMaterial3D.new()
	flash_mat.albedo_color = Color(1.0, 0.72, 0.30, 0.95)
	flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	flash_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	flash_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	side_vm = Node3D.new()
	side_vm.name = "SideViewmodel"
	side_vm.position = SIDE_BASE
	side_vm.visible = false
	cam.add_child(side_vm)

	# Held sidearms use the same credited GLBs as the loadout preview, fitted
	# through GunSkin (measured AABB fit, yaw 180 puts the +Z muzzle down -Z,
	# textures/shadow-off applied). Native lengths are 0.265 m (1911) and
	# 0.247 m (revolver); 0.26 / 0.29 m fits put the muzzle on the existing
	# side_muzzle and the grip inside the same hand, so no asset edit needed.
	# --- 1911 .45: GLB with named "slide" node, hand -------------------------
	side_model_1911 = Node3D.new()
	side_model_1911.name = "Pistol1911"
	side_vm.add_child(side_model_1911)
	var gs1911 := GunSkin.new()
	gs1911.name = "GunSkin1911"
	side_model_1911.add_child(gs1911)
	gs1911.build(_side_model_path("1911"), 0.26, Vector3(0.0, -0.0245, -0.050))
	_side_hand(side_model_1911, glove, sleeve, -0.010, -0.035)
	var sl := gs1911.find_child("slide", true, false) as Node3D
	if sl != null:
		side_slide = sl
		side_slide_rest = sl.position
		# The GLB's slide is unrotated under the yaw-180 root: its local -Z is
		# the rearward blowback direction; 0.030 m viewmodel travel / scale.
		var sx: Node3D = gs1911.get_child(0) as Node3D
		var sscale: float = sx.scale.z if sx != null else 1.0
		side_slide_dir = Vector3(0.0, 0.0, -0.030 / maxf(sscale, 0.001))

	# --- .357 revolver: GLB with named "cylinder" node, hand -----------------
	side_model_rev = Node3D.new()
	side_model_rev.name = "Revolver"
	side_vm.add_child(side_model_rev)
	var gsrev := GunSkin.new()
	gsrev.name = "GunSkinRevolver"
	side_model_rev.add_child(gsrev)
	gsrev.build(_side_model_path("revolver"), 0.29, Vector3(0.0, -0.026, -0.079))
	_side_hand(side_model_rev, glove, sleeve, -0.012, -0.038)
	var cy := gsrev.find_child("cylinder", true, false) as Node3D
	if cy != null:
		side_cyl = cy
		side_cyl_rest = cy.rotation

	# One shared flash burst + light, moved to each weapon's muzzle.
	side_flash = Node3D.new()
	side_flash.name = "SideFlash"
	side_flash.position = side_muzzle
	side_flash.visible = false
	side_vm.add_child(side_flash)
	_ball(side_flash, 0.036, Vector3(0.0, 0.0, -0.006), flash_mat, Vector3(1.0, 1.0, 1.6))
	_ball(side_flash, 0.022, Vector3(0.0, 0.0, -0.050), flash_mat, Vector3(0.55, 0.55, 3.0))
	_ball(side_flash, 0.019, Vector3(0.0, 0.0, -0.015), flash_mat, Vector3(2.6, 0.55, 0.75))
	_ball(side_flash, 0.018, Vector3(0.0, 0.010, -0.015), flash_mat, Vector3(0.55, 2.1, 0.75))
	side_flash_light = OmniLight3D.new()
	side_flash_light.name = "SideFlashLight"
	side_flash_light.light_color = Color(1.0, 0.72, 0.36)
	side_flash_light.light_energy = 0.0
	side_flash_light.omni_range = 2.0
	side_flash_light.omni_attenuation = 1.6
	side_flash_light.shadow_enabled = false
	side_flash_light.position = side_muzzle + Vector3(0.0, 0.0, -0.05)
	side_vm.add_child(side_flash_light)
	for nd in side_vm.find_children("*", "MeshInstance3D", true, false):
		(nd as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	side_model_rev.visible = false
	side_model_1911.visible = str(side_def.get("id", "1911")) == "1911"


func _setup_hud() -> void:
	hud = HudScript.new()
	add_child(hud)
	hud.bullet_button.pressed.connect(toggle_bullet_cam)
	hud.reset_button.pressed.connect(func(): reset_range(true))


func _setup_menu() -> void:
	menu = MenuScript.new()
	add_child(menu)
	menu.start_pressed.connect(_on_menu_start)
	menu.course_pressed.connect(_on_menu_course)
	menu.mission_pressed.connect(_on_menu_mission)
	menu.retry_pressed.connect(_on_menu_retry)
	menu.resume_pressed.connect(_on_menu_resume)
	menu.restart_pressed.connect(_on_menu_restart)
	menu.main_menu_pressed.connect(_on_menu_to_main)
	menu.setting_changed.connect(_on_menu_setting_changed)
	hud.menu_button.pressed.connect(open_pause)
	# The menu owns the live settings object; take it over so both sides read
	# and write the same instance.
	settings = menu.settings
	_apply_menu_settings()
	_open_main_menu()


func _apply_menu_settings() -> void:
	# WIND sets Wind.scale, which the flags, the HUD and the projectile all read
	# from wind.gd; the frozen physics constants are untouched (scale 1 = the
	# validated default). Bullet follow here only sets the starting state.
	if menu == null:
		return
	Wind.scale = menu.wind_scale()
	bullet_cam = bool(menu.values["bullet_cam"])
	hit_cam = bool(menu.values.get("hit_cam", true))
	# Sensitivity, FOV, quality and keybinds now come from scripts/settings.gd.
	_apply_settings()


func _apply_settings() -> void:
	# scripts/settings.gd (issue #9) owns the persisted look/quality/keybind
	# values. Apply them to the live camera, environment, sun, viewport and
	# InputMap so a Settings-screen change takes effect at once and the boot
	# values are live before the first mission.
	if settings == null:
		return
	sens_scale = float(settings.sens)
	hip_fov = float(settings.fov)
	if cam != null:
		cam.fov = hip_fov
	if _env != null:
		settings.apply_quality(_env, _sun, get_viewport())
	settings.apply_keys()


func _on_menu_setting_changed(key: String, _value) -> void:
	_apply_menu_settings()
	if key == "gun" or key == "ammo" or key == "supp":
		_loadout_changed()
		return
	if key == "sidearm":
		# Swap the holstered sidearm only; the rifle and its magazine stay put.
		_loadout_apply(true)
		last_report = "SIDEARM  |  %s  |  %s" % [str(side_def["name"]), str(side_def.get("note", ""))]
		_update_hud()
		return
	if key == "scope":
		# Picked from the pause menu: change the optic without refilling.
		_select_scope(int(_value))
		return
	_update_hud()


## Push a menu loadout choice (rifle / ammo / suppressor) into the live gun:
## cancels any cycle in flight and refills so the new capacity takes effect.
## Mid-mission it must NOT refill: toggling the suppressor used to hand out a
## free full magazine and bypass the MISSION_ROUNDS cap; it only clamps ammo to
## the new capacity instead, and the rifle itself is locked for the mission.
func _loadout_changed() -> void:
	bolt_timer = 0.0
	reload_timer = 0.0
	reload_pending = false
	_loadout_apply(true)
	if mission_active:
		ammo = mini(ammo, gun_mag)
	else:
		ammo = gun_mag
	last_report = "LOADOUT  |  %s  |  %s%s  |  %d m/s" % [
		str(gun_def["name"]), str(ammo_def["name"]),
		"  |  SUPPRESSOR" if supp_on else "", int(round(gun_speed)),
	]
	_update_hud()


func _select_gun(idx: int) -> void:
	if idx == gun_index or idx >= Loadout.GUNS.size():
		return
	if mission_active:
		# The mission's spare-round pool is set from the entry rifle's magazine,
		# so swapping rifles mid-mission would silently change the round budget.
		last_report = "RIFLE LOCKED  |  %s selected for this mission" % str(gun_def["name"])
		_update_hud()
		return
	gun_index = idx
	_swap_loadout()


func _select_ammo(idx: int) -> void:
	ammo_index = posmod(idx, Loadout.AMMOS.size())
	_swap_loadout()


func _select_supp(on: bool) -> void:
	supp_on = on
	_swap_loadout()


# Scope changes never touch the magazine: _swap_loadout() would refill in
# free practice and cancel a bolt cycle, so cycle the optic in place.
func _select_scope(idx: int) -> void:
	scope_index = posmod(idx, Loadout.SCOPES.size())
	if menu != null:
		menu.set_loadout(gun_index, ammo_index, supp_on, scope_index)
	last_report = "SCOPE  |  %s  (%.1f deg field)" % [str(Loadout.scope(scope_index)["name"]), _scope_fov()]
	_update_hud()


## Scope field of view: true field of a real-scope eyepiece (Loadout.scope_fov).
## The first pass used tan(hip/2)/mag, which made 16x a 4.3 deg field and read
## on screen as ~8x; 36 deg apparent gives 8x = 4.5, 12x = 3.0, 16x = 2.3 deg.
func _scope_fov() -> float:
	return Loadout.scope_fov(float(Loadout.scope(scope_index)["mag"]))


func _swap_loadout() -> void:
	if menu != null:
		menu.set_loadout(gun_index, ammo_index, supp_on, scope_index)
	_loadout_changed()


## Resolve the active gun + ammunition into the runtime numbers the firing
## path reads, and swap the viewmodel between the procedural Kestrel, an
## imported GLB rifle, and the optional suppressor can on the muzzle.
func _loadout_apply(sync_from_menu: bool) -> void:
	if sync_from_menu and menu != null:
		gun_index = posmod(int(menu.values.get("gun", 0)), Loadout.GUNS.size())
		ammo_index = posmod(int(menu.values.get("ammo", 0)), Loadout.AMMOS.size())
		supp_on = bool(menu.values.get("supp", false))
		scope_index = posmod(int(menu.values.get("scope", 1)), Loadout.SCOPES.size())
		side_index = posmod(int(menu.values.get("sidearm", 0)), Loadout.SIDEARMS.size())
	side_def = Loadout.sidearm(side_index)
	side_mag = int(side_def["mag"])
	side_speed = float(side_def["muzzle"])
	side_drag = float(side_def["drag_k"])
	side_power = int(side_def["power"])
	side_kick_time = float(side_def["bolt"])
	side_muzzle = Vector3(0.0, 0.030, -0.180) if str(side_def["id"]) == "1911" else Vector3(0.0, 0.028, -0.224)
	if not side_reloading:
		side_ammo = side_mag
	side_reserve = int(side_def.get("spare", 0))
	if side_model_1911 != null:
		side_model_1911.visible = str(side_def["id"]) == "1911"
		side_model_rev.visible = str(side_def["id"]) != "1911"
		if side_slide != null:
			side_slide.position = side_slide_rest
		if side_cyl != null:
			side_cyl.rotation = side_cyl_rest
	gun_def = Loadout.gun(gun_index)
	ammo_def = Loadout.ammo(ammo_index)
	gun_mag = int(gun_def["mag"])
	gun_bolt_time = float(gun_def["bolt"])
	gun_reload_time = float(gun_def["reload"])
	gun_anim = str(gun_def.get("anim", "mag"))
	gun_power = Loadout.power(gun_def, ammo_def)
	gun_speed = Loadout.speed(gun_def, ammo_def)
	gun_drag = Loadout.drag_k(gun_def, ammo_def)
	gun_muzzle = Vector3(0.0, float(gun_def["my"]), float(gun_def["mz"]))
	zero_cache.clear()
	if viewmodel != null:
		var proc: bool = str(gun_def["model"]) == ""
		for c in viewmodel.get_children():
			if c.has_meta("proc_only"):
				c.visible = proc
		if gun_skin == null:
			gun_skin = GunSkin.new()
			gun_skin.name = "GunSkin"
			viewmodel.add_child(gun_skin)
		gun_skin.visible = not proc
		if not proc:
			gun_skin.build(str(gun_def["model"]), float(gun_def["len"]), Vector3(0.0, float(gun_def["cy"]), float(gun_def["cz"])))
		if suppressor == null:
			suppressor = Node3D.new()
			suppressor.name = "Suppressor"
			viewmodel.add_child(suppressor)
			# Matte near-black, low metallic: metal 0.35 read as a white
			# highlight on the bright sky env (01:05 screenshot).
			mat_supp = _mat(Color(0.03, 0.032, 0.036), 0.9, 0.08)
			# Cylinder axis is Y; X 90 deg lays it along the barrel (-Z).
			var can := _cyl(suppressor, 0.034, 0.30, Vector3.ZERO, Vector3(90.0, 0.0, 0.0), mat_supp)
			can.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		suppressor.visible = supp_on
		suppressor.position = gun_muzzle + Vector3(0.0, 0.0, -0.13)
		if flash_root != null:
			flash_root.position = gun_muzzle
		if flash_light != null:
			flash_light.position = gun_muzzle + Vector3(0.0, 0.0, -0.06)


func _open_main_menu() -> void:
	if test_mode:
		return
	get_tree().paused = true
	Engine.time_scale = 1.0
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	aiming = false
	_was_captured = false
	if hud != null:
		hud.visible = false
	menu.open_main()


func open_pause() -> void:
	if test_mode or menu == null or menu.is_open():
		return
	get_tree().paused = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	aiming = false
	_was_captured = false
	menu.open_pause()


func _close_menu() -> void:
	get_tree().paused = false
	menu.close()
	if hud != null:
		hud.visible = true


func _on_menu_start() -> void:
	_close_menu()
	reset_range()
	last_report = "RANGE HOT  |  100 to 2200 m"
	_update_hud()
	_grab_mouse()


func _on_menu_resume() -> void:
	_close_menu()
	_grab_mouse()


func _on_menu_restart() -> void:
	var was_mission := mission_active
	_close_menu()
	if was_mission:
		reset_range(false)
		_mission_begin()
	else:
		reset_range(true)
	_grab_mouse()


func _on_menu_course() -> void:
	# Also the RETRY handler on the result card.
	_close_menu()
	reset_range(false)
	_course_begin()
	_grab_mouse()


func _on_menu_mission() -> void:
	_close_menu()
	reset_range(false)
	_mission_begin()
	_grab_mouse()


func _on_menu_retry() -> void:
	# The result card is shared by the qualification course and the mission;
	# the menu remembers which mode opened it.
	if menu != null and menu.retry_mode() == "mission":
		_on_menu_mission()
	else:
		_on_menu_course()


func _on_menu_to_main() -> void:
	Engine.time_scale = 1.0
	reset_range(false)
	_open_main_menu()


# ---------------------------------------------------------------------------
# Qualification course
# ---------------------------------------------------------------------------

func _course_begin() -> void:
	if test_mode:
		return
	course_active = true
	course_index = 0
	course_score = 0
	course_hits = 0
	course_rows.clear()
	_course_wait = 0.0
	_course_shot_pending = false
	_course_done = false
	course_targets.clear()
	for d in COURSE_DISTS:
		for t in targets:
			if is_equal_approx(float(t.get_meta("distance", -1.0)), float(d)):
				course_targets.append(t)
	_course_show_current()


func _course_show_current() -> void:
	if course_targets.is_empty():
		course_active = false
		return
	var cur: Node3D = course_targets[course_index]
	for t in targets:
		var on := t == cur
		t.visible = on
		_set_target_active(t, on)
	last_report = "QUALIFICATION  |  TARGET %d/%d  |  %.0f m  |  ZERO %d m" % [
		course_index + 1, course_targets.size(), float(cur.get_meta("distance")), int(zero_range),
	]
	_update_hud()


func _course_resolve(hit: bool, zone: String, dist: float) -> void:
	_course_shot_pending = false
	var pts := 0
	if hit:
		pts = int(COURSE_POINTS.get(zone, 30))
		course_hits += 1
		course_rows.append("%.0f m   %-6s   +%d" % [dist, zone, pts])
	else:
		course_rows.append("%.0f m   MISS      +0" % dist)
	course_score += pts
	course_index += 1
	_course_done = course_index >= course_targets.size()
	_course_wait = COURSE_NEXT_DELAY


func _course_finish() -> void:
	course_active = false
	_course_shot_pending = false
	course_index = course_targets.size()
	var max_score := 100 * course_targets.size()
	var rating := "UNQUALIFIED"
	if course_score >= int(max_score * 0.84):
		rating = "EXPERT"
	elif course_score >= int(max_score * 0.60):
		rating = "QUALIFIED"
	var body := "%d rounds   |   %d hits   |   plates 200-600 m\n\n%s" % [
		course_rows.size(), course_hits, "\n".join(course_rows),
	]
	last_report = "QUALIFICATION COMPLETE  |  SCORE %d / %d  |  %s" % [course_score, max_score, rating]
	_update_hud()
	if menu != null:
		get_tree().paused = true
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		_was_captured = false
		menu.open_result(rating, course_score, max_score, body)


# ---------------------------------------------------------------------------
# Sniper mission "OVERWATCH"
# ---------------------------------------------------------------------------

func _mission_begin() -> void:
	if test_mode:
		return
	course_active = false
	mission_active = true
	_set_mission_map(true)
	# Open world: no forced climb. The player drops on the perch above Kestrel
	# Valley with the whole 1 km x 1.5 km map walkable (the terrain collider
	# already covers it) - snipe from the lip or walk down the spur and into
	# the compound. yaw 0 looks downrange at the base, pitch -0.10 drops the
	# view onto the valley floor 46 m below.
	mission_phase = "overwatch"
	mission_climb_time = 0.0
	if cam != null:
		cam.position.y = 1.66
	if player != null:
		player.position = Vector3(0.0, _mission_height(0.0, 0.6) + 0.25, 0.6)
		player.velocity = Vector3.ZERO
		yaw = 0.0
		pitch = -0.10
		if _has_dev_start:
			player.position = Vector3(_dev_start.x, _mission_height(_dev_start.x, _dev_start.y) + 0.25, _dev_start.y)
			yaw = deg_to_rad(_dev_start.z)
			pitch = deg_to_rad(_dev_start.w)
	mission_reserve = MISSION_ROUNDS - gun_mag
	_side_reset()
	mission_kills = 0
	mission_score = 0
	mission_misses = 0
	mission_headshots = 0
	mission_shots = 0
	mission_close = 0
	mission_rows.clear()
	_mission_wait = 0.0
	_mission_done = false
	_mission_shot_pending = false
	_reload_take = 0
	# The steel plates all come off the range for this mode.
	for t in targets:
		t.visible = false
		_set_target_active(t, false)
	for e in mission_enemies:
		if is_instance_valid(e):
			e.queue_free()
	mission_enemies.clear()
	for cfg in MISSION_ENEMIES:
		var en = EnemyScript.new()
		# Properties must be set before add_child: _ready() builds the figure
		# and stamps the collider metadata from `distance`.
		en.distance = float(cfg["dist"])
		en.patrol_center = float(cfg["x"])
		en.patrol_span = float(cfg["span"])
		en.patrol_speed = float(cfg["speed"])
		en.patrol_phase = float(cfg["phase"])
		en.cover_pos = cfg["cover"]
		en.cover_alt = cfg.get("cover2", Vector3.ZERO)
		add_child(en)
		en.position = Vector3(float(cfg["x"]), 0.0, -float(cfg["dist"]))
		en.home = en.position
		mission_enemies.append(en)
	last_report = "KESTREL VALLEY  |  FREE ROAM  |  %d HOSTILES ACROSS %d OUTPOSTS  |  %d ROUNDS" % [mission_enemies.size(), MISSION_SITES.size(), ammo + mission_reserve]
	_update_hud()

func _mission_hit(col, pos: Vector3, shot_time: float, drop_cm: float, drift_cm: float, vel: float) -> void:
	_mission_shot_pending = false
	var d := float(col.get_meta("distance"))
	var zone := str(col.get_meta("zone", "CHEST"))
	var en = col.get_meta("target_root", null)
	if en == null or not is_instance_valid(en):
		return
	# The round struck the soldier the watcher flagged a sub-step earlier:
	# that was a hit, not a near miss, unless a different soldier was passed.
	if _shot_close_set.size() == 1 and _shot_close_set[0] == en:
		if _shot_close_call:
			mission_close -= 1
		_shot_close_call = false
		en.flinch_t = 0.0
		_shot_close_set.clear()
	# Power 2 (BRUIN .50 or HOLLOW POINT) drops a hostile with a body hit.
	var res: Dictionary = en.hit(zone, shot_power)
	var killed := bool(res.get("killed", false))
	var pts := int(res.get("points", 0))
	mission_score += pts
	if killed:
		mission_kills += 1
		if zone == "HEAD":
			mission_headshots += 1
	mission_rows.append("%.0f m   %-5s   %s  +%d" % [d, zone, "KILL" if killed else "HIT ", pts])
	last_hit = {
		"hit": true, "zone": zone, "distance": d, "time": shot_time,
		"drop_cm": drop_cm, "drift_cm": drift_cm, "velocity": vel,
	}
	last_report = "HOSTILE %s  |  %.0f m  |  %s  |  TOF %.2f s  |  +%d" % [
		"DOWN" if killed else "HIT", d, zone, shot_time, pts,
	]
	shots_hit += 1
	last_hit_summary = "%s %.0f m" % [zone, d]
	# A wounded survivor goes to ground. The others react by distance via
	# _mission_alert (was: every hostile in the base alerted and ran for cover
	# on one hit - user: "the entire base is alerted").
	if not killed:
		en.go_cover()
	_mission_alert("hit", en.global_position, en)
	if not test_mode and hud != null and hud.reticle != null:
		hud.reticle.hit_t = 0.34
		if zone == "HEAD":
			hud.reticle.hit_col = Color(1.0, 0.84, 0.34, 1.0)
		elif zone == "CHEST":
			hud.reticle.hit_col = Color(1.0, 0.97, 0.88, 1.0)
		else:
			hud.reticle.hit_col = Color(0.96, 0.70, 0.38, 1.0)
	_spawn_blood(pos, killed)
	if mission_kills >= mission_enemies.size() and not _mission_done:
		_mission_done = true
		_mission_wait = 1.3


func _mission_finish(success: bool) -> void:
	if not mission_active:
		return
	mission_active = false
	_mission_shot_pending = false
	_mission_wait = 0.0
	for e in mission_enemies:
		if is_instance_valid(e):
			e.set_active(false)
	Engine.time_scale = 1.0
	if bullet_cam_node != null:
		bullet_cam_node.current = false
	var title := "MISSION COMPLETE" if success else "MISSION FAILED"
	var sub := "All hostiles down." if success else "Out of ammunition with a hostile still standing."
	var climb_txt := ""
	if mission_climb_time > 0.0:
		# Climb telemetry on the card: seconds from the rear trailhead to the pad.
		climb_txt = "\nClimb %d:%02d" % [int(mission_climb_time) / 60, int(mission_climb_time) % 60]
	var body := "%s%s\n%d rounds fired  |  %d kills  |  %d headshots  |  %d misses  |  %d near misses\n\n%s" % [
		sub, climb_txt, mission_shots, mission_kills, mission_headshots, mission_misses, mission_close, "\n".join(mission_rows),
	]
	last_report = "%s  |  SCORE %d / %d" % [title, mission_score, mission_enemies.size() * 100]
	_update_hud()
	if menu != null:
		get_tree().paused = true
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		_was_captured = false
		menu.open_result(title, mission_score, mission_enemies.size() * 100, body,
			"OVERWATCH  //  KESTREL VALLEY  //  244-645 m  //  4 SITES",
			"RETRY MISSION", "mission")


func _clear_mission() -> void:
	mission_active = false
	mission_phase = "overwatch"
	mission_climb_time = 0.0
	if cam != null:
		cam.position.y = 1.66
	_mission_wait = 0.0
	_mission_done = false
	_mission_shot_pending = false
	_reload_take = 0
	_set_mission_map(false)
	for e in mission_enemies:
		if is_instance_valid(e):
			e.queue_free()
	mission_enemies.clear()


func _grab_mouse() -> void:
	# Called from a button press, which is a user gesture, so the browser is
	# allowed to grant pointer lock here. If it refuses, the HUD prompt tells
	# the player to click the range and the next click captures.
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	_was_captured = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED


func _setup_audio() -> void:
	sfx_shot = _audio_player("res://assets/audio/sniper_shot.wav", -1.0)
	# Suppressed / subsonic report: the shot recording low-passed at 700 Hz and
	# trimmed 9 dB (assets/audio/shot_suppressed.wav), its own player so it
	# never cuts the full-power shot.
	sfx_supp = _audio_player("res://assets/audio/shot_suppressed.wav", -1.0)
	# Return fire from the compound: same rifle recording, pitched down to 0.80
	# and trimmed 12 dB so it reads as a shot 380-625 m away (a low-pass would
	# need a bus; the pitch drop and the 12 dB cut carry the distance). It has
	# its own player so a hostile shot never cuts off the player's own.
	sfx_enemy_shot = _audio_player("res://assets/audio/sniper_shot.wav", -13.0)
	# Real Mosin Nagant bolt cycle (Freesound #370345 by Zott820, CC0), one full
	# 1.44 s cycle. RMS 0.124 vs the synth's 0.082, so -11 dB keeps the level.
	sfx_bolt = _audio_player("res://assets/audio/bolt_cycle.wav", -11.0)
	# Real CC0 clip (Freesound #508747, AugustSandberg): five bright 5-6 kHz
	# cartridge-seat clicks over 1.28 s, peak-normalised to 0.85. Sits a little
	# hotter than the bolt (-7 dB) so the magazine swap is heard at all.
	sfx_reload = _audio_player("res://assets/audio/reload_cycle.wav", -7.0)
	# Material-specific impacts: steel ring, dull dirt puff, woody crack, and
	# brittle rock crack. Trim here, before the per-hit pitch jitter.
	sfx_impact_steel = _audio_player("res://assets/audio/impact_steel.wav", -6.0)
	sfx_impact_dirt = _audio_player("res://assets/audio/impact_dirt.wav", -10.0)
	sfx_impact_wood = _audio_player("res://assets/audio/impact_wood.wav", -9.0)
	sfx_impact_rock = _audio_player("res://assets/audio/impact_rock.wav", -8.0)
	# Single .45 ACP shot cut from a real Kimber 1911 range recording (Freesound
	# #112073, cheesepuff, CC0); 0.90 s incl. tail. RMS 0.096 vs the rifle's
	# 0.062, so -3 dB lands the pistol slightly under the rifle boom.
	sfx_side_1911 = _audio_player("res://assets/audio/shot_1911.wav", -3.0)
	# Single shot from a real .357 magnum revolver (Freesound #683186,
	# Shark_Anthony, CC0), 0.60 s. Heavier report than the 1911, so -2 dB.
	sfx_side_rev = _audio_player("res://assets/audio/shot_revolver.wav", -2.0)
	# Magazine seat + slide drop, cut from a pistol reloaded while empty
	# (Freesound #674569, CC0), 1.39 s against the 1.5 s reload timer.
	sfx_reload_1911 = _audio_player("res://assets/audio/reload_1911.wav", -8.0)
	# Cylinder-out, brass, cylinder-shut from a prop revolver (Freesound
	# #177863, Dredile, CC0), 2.40 s against the 2.4 s reload timer.
	sfx_reload_rev = _audio_player("res://assets/audio/reload_revolver.wav", -5.0)
	# Procedural (props.gd), no new asset files: ricochet whine, glass break.
	sfx_ricochet = AudioStreamPlayer.new()
	sfx_ricochet.stream = Props.make_whine()
	sfx_ricochet.volume_db = -9.0
	sfx_ricochet.set_meta("base_db", -9.0)
	add_child(sfx_ricochet)
	sfx_glass = AudioStreamPlayer.new()
	sfx_glass.stream = Props.make_shatter()
	sfx_glass.volume_db = -7.0
	sfx_glass.set_meta("base_db", -7.0)
	add_child(sfx_glass)
	# Valley bed: 90 s seamless loop cut from a CC0 spring meadow (Freesound
	# #847380, rubindaniel), peak 0.85, RMS 0.113 vs the shot's 0.062, so
	# -23 dB puts it ~17 dB under the rifle and well below the reports.
	sfx_amb = _audio_player("res://assets/audio/amb_valley.wav", -23.0)
	var amb := sfx_amb.stream as AudioStreamWAV
	if amb != null:
		amb.loop_mode = AudioStreamWAV.LOOP_FORWARD
		amb.loop_begin = 0
		amb.loop_end = int(round(amb.get_length() * amb.mix_rate))
	sfx_amb.play()
	# Boot steps: three single steps each on grass/dirt and gravel/rock
	# (Freesound #521587 / #521588, Fission9, CC0). Levels trimmed by RMS
	# against the rifle shot; played with pitch jitter in _play_step().
	sfx_step = _audio_player("res://assets/audio/step_dirt_1.wav", -18.0)
	for i in range(1, 4):
		_step_dirt.append(load("res://assets/audio/step_dirt_%d.wav" % i))
		_step_rock.append(load("res://assets/audio/step_rock_%d.wav" % i))


func _play_step(surface: String, sprinting: bool) -> void:
	# Gravel/rock steps are crunchier; everything else (terrain dirt, wood)
	# falls back to the softer grass/dirt bank.
	var hard := surface == "rock" or surface == "steel"
	var bank: Array = _step_rock if hard else _step_dirt
	if bank.is_empty():
		return
	# Round-robin with a 1..n-1 skip so the same variant never repeats twice.
	_step_idx = (_step_idx + 1 + randi() % maxi(1, bank.size() - 1)) % bank.size()
	sfx_step.stream = bank[_step_idx]
	sfx_step.volume_db = (-15.0 if hard else -18.0) + (-1.0 if sprinting else 0.0)
	sfx_step.pitch_scale = (1.04 if sprinting else 1.0) + randf_range(-0.06, 0.06)
	sfx_step.play()


func _foot_surface() -> String:
	# The terrain collider and boulders carry a "surface" meta ("dirt", "rock",
	# "wood", "steel"); a downward ray finds the one under the player's boots.
	var from := player.global_position + Vector3(0.0, 0.15, 0.0)
	var to := player.global_position + Vector3(0.0, -0.65, 0.0)
	var q := PhysicsRayQueryParameters3D.create(from, to, 1)
	q.exclude = [player.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return "dirt"
	var c: Object = hit.get("collider")
	if c != null and c.has_meta("surface"):
		return str(c.get_meta("surface"))
	return "dirt"


func _audio_player(path: String, db: float) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = load(path)
	p.volume_db = db
	# Impacts get a distance trim on top of this base; the shot and bolt keep it.
	p.set_meta("base_db", db)
	add_child(p)
	return p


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


func _sstep(t: float) -> float:
	t = clampf(t, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


func _recoil_kick() -> float:
	if _recoil_age < 0.0:
		return 0.0
	# 22 ms attack / 75 ms decay: a sharp shove that has settled by the time
	# the bolt starts so it never disturbs the next shot.
	return 2.05 * (1.0 - exp(-_recoil_age / 0.022)) * exp(-_recoil_age / 0.075)


func _camera_recoil_pitch() -> float:
	return 0.011 * _recoil_kick()


func _camera_recoil_yaw() -> float:
	return -0.0035 * _recoil_kick()


func _camera_recoil_roll() -> float:
	return -0.010 * _recoil_kick()


func _vm_update(delta: float) -> void:
	if viewmodel == null:
		return
	if _recoil_age >= 0.0:
		_recoil_age += delta
		if _recoil_age > 0.7:
			_recoil_age = -1.0
	Fx.update_muzzle_flash(self, delta)
	var kick := _recoil_kick()
	# Rifle kick: back, up and muzzle rise, applied on top of the base pose.
	var vm_pos := VM_BASE + Vector3(0.0, 0.011 * kick, 0.058 * kick)
	var vm_rot := Vector3(deg_to_rad(2.4) * kick, 0.0, deg_to_rad(-1.25) * kick)
	var hand_pos := Vector3(-0.004, -0.214, 0.250)
	var hand_rot := Vector3.ZERO
	var bolt_lift := 0.0
	var bolt_pull := 0.0
	if reload_timer > 0.0:
		var ru: float = clampf(1.0 - reload_timer / gun_reload_time, 0.0, 1.0)
		var work: float = _sstep((ru - 0.05) / 0.12) * (1.0 - _sstep((ru - 0.84) / 0.12))
		# GLB rifles: animate the model's own magazine node (the procedural
		# Kestrel magazine is hidden on them) and aim the glove at it.
		var skin_on: bool = gun_skin != null and gun_skin.visible
		var mb: Vector3 = MAG_BASE
		if skin_on and gun_skin.mag_node != null:
			mb = gun_skin.mag_center
		var mag_off := Vector3.ZERO
		var mag_rot := Vector3.ZERO
		match gun_anim:
			"quick":
				# JACKAL: tight fast swap, rifle barely dips and stays on target.
				var qwork: float = _sstep((ru - 0.06) / 0.10) * (1.0 - _sstep((ru - 0.80) / 0.12))
				vm_pos += Vector3(0.035 * qwork, 0.030 * qwork, 0.020 * qwork)
				vm_rot += Vector3(deg_to_rad(-2.0) * qwork, 0.0, deg_to_rad(6.0) * qwork)
				var drop := _sstep((ru - 0.12) / 0.16)
				var rise := _sstep((ru - 0.46) / 0.18)
				var carried := drop * (1.0 - rise)
				var seat := _sstep((ru - 0.66) / 0.04) * (1.0 - _sstep((ru - 0.71) / 0.05))
				mag_off = Vector3(-0.030 * carried, -0.070 * carried + 0.008 * seat, 0.0)
				mag_rot = Vector3(deg_to_rad(10.0) * carried, 0.0, deg_to_rad(-4.0) * carried)
				var gw: float = _sstep((ru - 0.06) / 0.07) * (1.0 - _sstep((ru - 0.74) / 0.16))
				hand_pos = hand_pos.lerp(mb + mag_off + Vector3(0.055, 0.010, 0.055), gw)
				hand_rot = Vector3(deg_to_rad(-14.0), 0.0, deg_to_rad(10.0)) * gw
			_:
				# KESTREL / BADGER / TRAPPER ("mag") and BRUIN ("heavy"): box-magazine
				# drop / off-screen beat / fresh mag up / seat / hand back to grip.
				# All four models have a detachable box magazine; the old stripper
				# clip, side-load and lever-tube moves matched none of them.
				var heavy: bool = gun_anim == "heavy"
				var drop := _sstep((ru - 0.09) / 0.20)
				var rise := _sstep((ru - 0.48) / 0.20)
				var carried := drop * (1.0 - rise)
				var seat := _sstep((ru - 0.70) / 0.045) * (1.0 - _sstep((ru - 0.745) / 0.055))
				# 0.48 local dropped the magazine 24 cm below the well, clear off the
				# bottom edge where the whole swap happened unseen; 0.16 keeps the drop
				# and the fresh magazine rise in frame. The .50 mag is heavier: it
				# falls further, tips less and needs a harder seat.
				var depth: float = 0.15 if heavy else 0.12
				mag_off = Vector3(-0.045 * carried, -depth * carried + (0.018 if heavy else 0.012) * seat, 0.0)
				mag_rot = Vector3(deg_to_rad(10.0 if heavy else 16.0) * carried, 0.0, deg_to_rad(-4.0 if heavy else -7.0) * carried)
				var grip_w: float = _sstep((ru - 0.015) / 0.075) * (1.0 - _sstep((ru - 0.75) / 0.20))
				# Palm sits on the right face of the magazine with the fingers wrapping
				# around its camera side; a left offset hid it behind the left sleeve.
				# Well right of the magazine and nearer the camera than the stock, or the
				# swapping glove disappeared into the dark receiver behind the magazine.
				var hand_target := mb + mag_off + Vector3(0.070, 0.010, 0.070)
				hand_pos = hand_pos.lerp(hand_target, grip_w)
				hand_rot = Vector3(deg_to_rad(-18.0), 0.0, deg_to_rad(14.0)) * grip_w
				var kwork: float = _sstep((ru - 0.05) / 0.12) * (1.0 - _sstep((ru - 0.84) / 0.12))
				# Shifted right, lifted and canted: at rest the well sits behind the left
				# sleeve and low in frame, and dropping it hid the magazine behind the HUD.
				# The 21 kg .50 stays lower and cants less (it rides its bipod).
				if heavy:
					vm_pos += Vector3(0.060 * kwork, 0.050 * kwork, 0.040 * kwork)
					vm_rot += Vector3(deg_to_rad(-3.0) * kwork, 0.0, deg_to_rad(9.0) * kwork)
				else:
					vm_pos += Vector3(0.085 * kwork, 0.085 * kwork, 0.050 * kwork)
					vm_rot += Vector3(deg_to_rad(-5.0) * kwork, 0.0, deg_to_rad(14.0) * kwork)
		if mag_root != null:
			mag_root.position = MAG_BASE + mag_off
			mag_root.rotation = mag_rot
		if skin_on:
			# Chamber a round once the fresh magazine seats: glove to the model's
			# bolt / charging handle, rack it back and forward, then back to grip.
			var cham: float = _sstep((ru - 0.78) / 0.06) * (1.0 - _sstep((ru - 0.86) / 0.07))
			var cw: float = _sstep((ru - 0.74) / 0.05) * (1.0 - _sstep((ru - 0.90) / 0.07))
			hand_pos = hand_pos.lerp(gun_skin.act_center + Vector3(0.090, -0.035, 0.045 + BOLT_TRAVEL * cham), cw)
			hand_rot = hand_rot.lerp(Vector3(deg_to_rad(-26.0), deg_to_rad(-18.0), deg_to_rad(-32.0)), cw)
			gun_skin.pose(mag_off, mag_rot, BOLT_TRAVEL * cham)
	else:
		if bolt_timer > 0.0:
			var bu: float = clampf(1.0 - bolt_timer / gun_bolt_time, 0.0, 1.0)
			bolt_lift = _sstep((bu - 0.01) / 0.14) * (1.0 - _sstep((bu - 0.78) / 0.13))
			bolt_pull = _sstep((bu - 0.15) / 0.24) * (1.0 - _sstep((bu - 0.50) / 0.24))
			# Eject the spent case as the bolt reaches the back of its travel.
			if not _eject_done and bu >= 0.34 and viewmodel.visible:
				_eject_done = true
				_spawn_casing()
			var grab: float = _sstep((bu - 0.02) / 0.16) * (1.0 - _sstep((bu - 0.84) / 0.15))
			var lift_r: float = deg_to_rad(64.0) * bolt_lift
			var rot_basis := Basis(Vector3(0, 0, 1), lift_r)
			var knob_now: Vector3 = BOLT_BASE + rot_basis * Vector3(0.168, -0.015, 0.055) + Vector3(0, 0, BOLT_TRAVEL * bolt_pull)
			if gun_skin != null and gun_skin.visible and gun_skin.act_node != null:
				# GLB rifle: reach for the model's own bolt, not the hidden procedural knob.
				knob_now = gun_skin.act_center + Vector3(0, 0, BOLT_TRAVEL * bolt_pull)
			# Right of the knob and a touch below: offsets toward -X put the glove
			# inside the scope eyepiece and cheek piece where it never showed.
			var hand_target := knob_now + Vector3(0.090, -0.035, 0.045)
			hand_pos = hand_pos.lerp(hand_target, grab)
			hand_rot = Vector3(deg_to_rad(-26.0), deg_to_rad(-18.0), deg_to_rad(-32.0)) * grab
			# A slight cant helps the glove clear the eyepiece; 18 deg looked like
			# the rifle was falling over, so the handle length does most of the work.
			vm_pos += Vector3(0.012 * bolt_lift, 0.003 * bolt_lift, 0.0)
			vm_rot.z += deg_to_rad(10.0) * bolt_lift
	if bolt_root != null:
		bolt_root.position = BOLT_BASE + Vector3(0.0, 0.0, BOLT_TRAVEL * bolt_pull)
		bolt_root.rotation = Vector3(0.0, 0.0, deg_to_rad(64.0) * bolt_lift)
	if reload_timer <= 0.0:
		if mag_root != null:
			mag_root.position = MAG_BASE
			mag_root.rotation = Vector3.ZERO
		if gun_skin != null and gun_skin.visible:
			gun_skin.pose(Vector3.ZERO, Vector3.ZERO, BOLT_TRAVEL * bolt_pull)
	if hand_r_root != null:
		hand_r_root.position = hand_pos
		hand_r_root.rotation = hand_rot
	viewmodel.position = vm_pos
	# Sidearm pose: same kick curve scaled to a handgun; SIDE_AIM_BASE pulls
	# it to the centre when the iron sights are up, reload dips it out of view.
	if side_vm != null:
		var in_bullet: bool = bullet_cam_node != null and bullet_cam_node.current
		side_aim = move_toward(side_aim, 1.0 if (aiming and side_out and not in_bullet) else 0.0, delta * 9.0)
		var sm: float = _sstep(side_aim)
		var sp: Vector3 = SIDE_BASE.lerp(SIDE_AIM_BASE, sm) + Vector3(0.0, 0.008 * kick, 0.030 * kick)
		var sr: Vector3 = Vector3(deg_to_rad(6.5) * kick, 0.0, deg_to_rad(-1.5) * kick) * (1.0 - sm)
		if side_reloading:
			var stu: float = clampf(1.0 - side_timer / maxf(float(side_def["reload"]), 0.1), 0.0, 1.0)
			var dip: float = _sstep((stu - 0.04) / 0.14) * (1.0 - _sstep((stu - 0.80) / 0.16))
			sp += Vector3(0.018 * dip, -0.115 * dip, 0.030 * dip)
			sr += Vector3(deg_to_rad(-34.0) * dip, 0.0, deg_to_rad(9.0) * dip)
		side_vm.position = sp
		side_vm.rotation = sr
		var sback: float = 1.0 - clampf(side_anim_t / maxf(side_kick_time, 0.05), 0.0, 1.0)
		if side_slide != null:
			side_slide.position = side_slide_rest + side_slide_dir * sin(sback * PI)
		if side_cyl != null:
			side_cyl.rotation = Vector3(side_cyl_rest.x, side_cyl_rest.y, side_cyl_rest.z + sback * TAU / 6.0)
		if side_flash != null:
			var fk2: float = clampf(_flash_t / 0.06, 0.0, 1.0)
			side_flash.visible = fk2 > 0.0 and side_out
			if side_flash_light != null:
				side_flash_light.light_energy = 2.6 * fk2 * fk2
	viewmodel.rotation = vm_rot


func _spawn_casing() -> void:
	if cam == null or viewmodel == null or test_mode:
		return
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.0065
	mesh.bottom_radius = 0.0065
	mesh.height = 0.052
	mesh.radial_segments = 10
	mesh.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _mat(Color(0.74, 0.57, 0.22), 0.30, 0.82)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = viewmodel.global_transform * Vector3(0.075, -0.062, 0.055)
	mi.rotation = Vector3(randf() * TAU, randf() * TAU, randf() * TAU)
	var b := cam.global_transform.basis
	var pv := Vector3.ZERO
	if player != null:
		pv = player.velocity
	var vel := b.x * randf_range(2.1, 2.7) + b.y * randf_range(1.3, 1.8) + b.z * randf_range(0.6, 1.1) + pv
	casings.append({
		"node": mi, "vel": vel,
		"spin": Vector3(randf_range(-18.0, 18.0), randf_range(-24.0, 24.0), randf_range(-10.0, 10.0)),
		"age": 0.0, "life": 1.6,
		"floor": (player.global_position.y + 0.02) if player != null else -100.0,
	})


func _update_casings(delta: float) -> void:
	if casings.is_empty():
		return
	var keep: Array = []
	for c in casings:
		var n: MeshInstance3D = c["node"]
		if not is_instance_valid(n):
			continue
		var age: float = float(c["age"]) + delta
		c["age"] = age
		if age >= float(c["life"]):
			n.queue_free()
			continue
		var vel: Vector3 = c["vel"]
		vel.y -= 9.8 * delta
		var np: Vector3 = n.global_position + vel * delta
		if np.y < float(c["floor"]) and vel.y < 0.0:
			np.y = float(c["floor"])
			vel.y = -vel.y * 0.34
			vel.x *= 0.55
			vel.z *= 0.55
			c["spin"] = Vector3(c["spin"]) * 0.45
		c["vel"] = vel
		n.global_position = np
		var spin: Vector3 = c["spin"]
		n.rotate_x(spin.x * delta)
		n.rotate_y(spin.y * delta)
		n.rotate_z(spin.z * delta)
		keep.append(c)
	casings = keep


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


func _on_bullet_struck(result: Dictionary, b) -> void:
	# A round that punched through a thin target is still flying; only a round
	# that stopped here leaves the projectile list. The chase camera still ends
	# on the first strike either way.
	var penet := bool(result.get("penetrated", false))
	# A ricochet keeps flying too (impact.gd); it just never scores again.
	var skip := bool(result.get("ricochet", false))
	if not penet and not skip:
		projectiles.erase(b)
	Engine.time_scale = 1.0
	_bullet_cam_delay_until = 0
	if b == active_bullet:
		active_bullet = null
		bullet_cam_hold_until = Time.get_ticks_msec() + 1000
	var pos: Vector3 = result["position"]
	var shot_time: float = result["time"]
	var drop_cm: float = float(result["drop"]) * 100.0
	var drift_cm: float = float(result["drift"]) * 100.0
	var vel: float = result["velocity"]
	var col = result["collider"]
	var surf: String = "dirt"
	if not test_mode:
		if col != null and col.has_meta("enemy"):
			# A body hit is a dull thud, not the steel ring of a plate.
			surf = "dirt"
		else:
			# bullet.gd resolves every collider (targets, trees, rocks, props,
			# walls, bare ground = dirt) with the same rule.
			surf = str(result.get("surface", BulletScript.surface_of(col)))
		var ip: AudioStreamPlayer = sfx_impact_steel
		var pitch := 1.0
		# Physics-based fragmentation: the round's mass and kinetic energy drive
		# how many shards, how big and how fast they fly (see fragments.gd).
		Fragments.spawn(self, pos, result["normal"], result.get("velocity_vec", Vector3.ZERO), shot_mass, surf, shot_frag)
		if surf == "dirt":
			ip = sfx_impact_dirt
		elif surf == "wood":
			ip = sfx_impact_wood
		elif surf == "rock":
			ip = sfx_impact_rock
		elif surf == "glass":
			ip = sfx_glass
		elif surf == "water" or surf == "body":
			# Wet slap: the dirt thud pitched up reads as a burst jug / melon.
			ip = sfx_impact_dirt
			pitch = 1.35
		if col != null and col.has_meta("prop"):
			var pk := str(col.get_meta("prop"))
			pitch *= 1.7 if pk == "can" else (0.55 if pk == "gong" else 1.0)
		if skip and sfx_ricochet != null:
			# The whine is what sells a skip: pitch follows the speed kept.
			sfx_ricochet.pitch_scale = clampf(float(result.get("exit_velocity", 400.0)) / 500.0, 0.7, 1.3)
			sfx_ricochet.volume_db = float(sfx_ricochet.get_meta("base_db")) + linear_to_db(clampf(120.0 / maxf(pos.distance_to(cam.global_position), 120.0), 0.22, 1.0))
			sfx_ricochet.play()
		if ip != null:
			# Reuse pitch jitter so repeated hits on the same plate/mound do not
			# sound identical.
			ip.pitch_scale = (0.94 + randf() * 0.12) * pitch
			# Scale loudness with range: an 800 m plate strike was as loud as a
			# 100 m one. Flat for the first 120 m, then -1/r to 0.22 at 800 m
			# (-13 dB), keeping far hits audible without matching a close clang.
			var hit_dist: float = pos.distance_to(cam.global_position)
			var atten: float = linear_to_db(clampf(120.0 / maxf(hit_dist, 120.0), 0.22, 1.0))
			ip.volume_db = float(ip.get_meta("base_db")) + atten
			ip.play()
	if col != null and col.has_meta("prop") and is_instance_valid(col):
		Props.hit(self, col, pos, result.get("velocity_vec", Vector3.ZERO), result.get("exit_velocity_vec", Vector3.ZERO), shot_mass)
	# A penetrating round reports the strike, flies on and reports whatever it
	# hits next. Only its first strike may score, count a miss, or resolve a
	# course shot; later strikes are just the exit spray / backstop thump.
	if b.has_meta("scored"):
		_update_hud()
		return
	b.set_meta("scored", true)
	if col != null and col.has_meta("enemy"):
		_mission_hit(col, pos, shot_time, drop_cm, drift_cm, vel)
	elif col != null and col.has_meta("distance"):
		var d: float = col.get_meta("distance")
		var y: float = pos.y
		var zone := str(col.get_meta("zone", "")) if col.has_meta("zone") else ""
		if zone == "":
			zone = "LEGS"
			if y > 1.55:
				zone = "HEAD"
			elif y > 0.82:
				zone = "CHEST"
		var hit_root = col.get_meta("target_root", col.get_parent())
		# A heavy target is only knocked over if the round carries enough
		# energy; a light round into an armour plate or concrete block rings it
		# and spalls but leaves it standing. Topple time grows with sqrt(mass),
		# so a 5 kg plywood silhouette drops about twice as fast as a 40 kg plate.
		var topple: float = float(col.get_meta("topple", 0.0))
		var energy: float = 0.5 * float(gun_def.get("mass_g", 9.7)) * 0.001 * vel * vel
		var holds: bool = energy < topple
		if hit_root is Node3D and not hit_root.has_meta("fall_t") and not holds:
			hit_root.set_meta("fall_t", 0.0)
			var fm: float = clampf(0.42 * sqrt(maxf(float(hit_root.get_meta("mass", 9.0)), 1.0) / 9.0), 0.16, 1.6)
			hit_root.set_meta("fall_time", fm)
		last_hit = {
			"hit": true, "zone": zone, "distance": d, "time": shot_time,
			"drop_cm": drop_cm, "drift_cm": drift_cm, "velocity": vel,
		}
		last_report = "%s  |  %.0f m  |  TOF %.2f s  |  DROP %.0f cm  |  DRIFT %+.0f cm  |  %.0f m/s" % [
			zone, d, shot_time, drop_cm, drift_cm, vel,
		]
		if penet:
			last_report += "  |  PASSED THROUGH"
		if holds:
			var kl: String = str(TARGET_KIND_DEFS.get(str(hit_root.get_meta("kind", "armor")), {}).get("label", "PLATE"))
			last_report += "  |  %s HOLDS" % kl
		shots_hit += 1
		last_hit_summary = "%s  %.0f m" % [zone, d]
		if course_active and _course_shot_pending:
			_course_resolve(true, zone, d)
		if not test_mode and hud != null and hud.reticle != null:
			# Hit-confirm ticks at the reticle centre, coloured by zone; the
			# score readout is gone with the mission, so this is the only
			# instant "you struck it" cue in the scope.
			hud.reticle.hit_t = 0.34
			if zone == "HEAD":
				hud.reticle.hit_col = Color(1.0, 0.84, 0.34, 1.0)
			elif zone == "CHEST":
				hud.reticle.hit_col = Color(1.0, 0.97, 0.88, 1.0)
			else:
				hud.reticle.hit_col = Color(0.96, 0.70, 0.38, 1.0)
		# Issue #5: pass the surface normal too so the dust/clods leave along
		# the struck face (wall vs ground) instead of always straight up.
		_spawn_marker(pos, surf, result.get("normal", Vector3.UP))
		if not test_mode:
			_apply_target_damage(hit_root, pos, surf, gun_def, result.get("velocity_vec", Vector3.ZERO))
	else:
		var gd := Vector2(pos.x, pos.z).length()
		last_hit = {"hit": false, "distance": gd, "time": shot_time, "drop_cm": drop_cm, "drift_cm": drift_cm}
		last_report = "MISS  |  backstop at %.0f m  |  TOF %.2f s  |  DROP %.0f cm  |  DRIFT %+.0f cm" % [
			gd, shot_time, drop_cm, drift_cm,
		]
		last_hit_summary = "MISS"
		if col != null and col.has_meta("prop"):
			# Plinking a prop is not a plate hit, but say what was hit.
			var pl: String = str(Props.KINDS.get(str(col.get_meta("prop")), {}).get("label", "PROP"))
			last_report = "%s  |  %.0f m  |  TOF %.2f s  |  DROP %.0f cm  |  DRIFT %+.0f cm" % [pl, gd, shot_time, drop_cm, drift_cm]
			last_hit_summary = pl
		else:
			# Mark the real material now that trees/rocks/walls are solid.
			# Issue #5: Fx knows dirt, rock, wood, glass, water and steel
			# (metal) and falls back to dirt for anything else, so hand it the
			# raw surface + normal instead of collapsing everything to dirt.
			_spawn_marker(pos, surf, result.get("normal", Vector3.UP))
		if skip:
			last_report += "  |  RICOCHET"
		if mission_active and _mission_shot_pending:
			mission_misses += 1
			_mission_shot_pending = false
			# Soldiers near the strike react by distance (_mission_alert);
			# one inside NEAR_LAND_R flinches and counts as a close call.
			_mission_alert("impact", pos, null)
			for other in mission_enemies:
				if is_instance_valid(other) and not other.down:
					if pos.distance_to(other.global_position) <= NEAR_LAND_R:
						if not _shot_close_call:
							_shot_close_call = true
							mission_close += 1
			if _shot_close_call:
				last_report += "  |  NEAR MISS"
		if course_active and _course_shot_pending and not course_targets.is_empty():
			# Record the plate the shot was aimed at, not where the round
			# landed on the dirt behind it.
			var plate_d: float = float(course_targets[mini(course_index, course_targets.size() - 1)].get_meta("distance"))
			_course_resolve(false, "", plate_d)
	_update_hud()


func _on_bullet_expired(b) -> void:
	projectiles.erase(b)
	Engine.time_scale = 1.0
	_bullet_cam_delay_until = 0
	if b == active_bullet:
		active_bullet = null
		bullet_cam_hold_until = 0
		if bullet_cam_node != null:
			bullet_cam_node.current = false
	if b.has_meta("scored"):
		# A round that already struck its target and flew on out of range must
		# not be reported as a miss.
		_update_hud()
		return
	last_hit = {"hit": false}
	last_report = "MISS  |  out of range"
	last_hit_summary = "MISS"
	if mission_active and _mission_shot_pending:
		mission_misses += 1
		_mission_shot_pending = false
	if course_active and _course_shot_pending and not course_targets.is_empty():
		# A round that leaves the world without striking anything still burns
		# a course shot, otherwise the course would wait forever.
		_course_resolve(false, "", float(course_targets[mini(course_index, course_targets.size() - 1)].get_meta("distance")))
	_update_hud()


func _fx_ball(pos: Vector3, radius: float, col: Color, life: float, grow: float, alpha: float, vel: Vector3, grav: bool, gs: float, glow: float) -> void:
	Fx.fx_ball(self, pos, radius, col, life, grow, alpha, vel, grav, gs, glow)


func _spawn_blood(pos: Vector3, killed: bool) -> void:
	Fx.spawn_blood(self, pos, killed)


func _on_bullet_near_miss(en, pos: Vector3, dist: float) -> void:
	if not mission_active or en == null or not is_instance_valid(en) or bool(en.down):
		return
	# A round aimed at a soldier's chest trips this watcher on the way in (one
	# sub-step out, still inside NEAR_PASS_R); _mission_hit() undoes it when
	# the round actually strikes them, so a hit is never counted as a close call.
	if not _shot_close_set.has(en):
		_shot_close_set.append(en)
	# The crack of a supersonic round inside NEAR_PASS_R: dive now, then hold
	# the alert crouch so the silhouette stays small for the next shot.
	en.flinch(1.1)
	en.go_cover()
	_mission_alert("crack", en.global_position, en)
	if not _shot_close_call:
		_shot_close_call = true
		mission_close += 1


## Per-soldier reaction to an event at `pos` (AI rewrite 2026-12-18). Sounds
## travel at 343 m/s; reaction time is added in enemy.stimulus(). Shot reports
## are capped at "suspicious" (0.6 < 0.7 combat): only close evidence starts a
## firefight. Enemy spacing is ~80-90 m, so one kill makes the neighbours stop
## and look around (heads up, often stepping out), not dive for cover.
func _mission_alert(kind: String, pos: Vector3, src = null) -> void:
	for en in mission_enemies:
		if not is_instance_valid(en) or bool(en.down) or en == src:
			continue
		var d: float = Vector2(en.global_position.x - pos.x, en.global_position.z - pos.z).length()
		var snd: float = d / BulletScript.SOUND_SPEED
		match kind:
			"shot_loud":
				en.stimulus(0.35, 0.6, pos, snd)
				# Already looking around: 25 % chance to spot the flash/dust.
				if float(en.awareness) >= 0.3 and randf() < 0.25:
					en.stimulus(0.5, 1.0, pos, snd + 0.6)
			"shot_muffled":
				en.stimulus(0.12, 0.45, pos, snd)
			"shot_quiet":
				en.stimulus(0.03, 0.2, pos, snd)
			"impact":
				if d <= NEAR_LAND_R:
					en.flinch(1.2)
					en.stimulus(1.0, 1.5, player.position, 0.0)
				elif d <= 25.0:
					en.stimulus(0.5, 1.0, pos, snd, true)
				elif d <= 60.0:
					en.stimulus(0.2, 0.6, pos, snd, true)
			"hit":
				if d <= 30.0:
					en.stimulus(1.0, 1.5, pos, 0.2)
				elif d <= 110.0:
					en.stimulus(0.45, 0.9, pos, 0.3, true)
				else:
					en.stimulus(0.15, 0.5, pos, snd)
			"crack":
				if d <= 25.0:
					en.stimulus(0.5, 1.0, pos, snd)
			"shout":
				if d <= 40.0:
					en.stimulus(0.8, 1.0, pos, snd)
				elif d <= 130.0:
					en.stimulus(0.3, 0.65, pos, snd)


func _enemy_shot(en) -> void:
	# Return fire from cover. Muzzle flash at the hostile's rifle (0.55 m ball
	# glows ~8-9 px across for 0.13 s at 455 m, a visible wink in the scope),
	# then after dist / 343 m/s the report and a rock-dust puff on the spur
	# beside the shooter. No damage model: this is suppression, not a hit.
	var ep: Vector3 = en.global_position
	var d: float = ep.distance_to(player.position)
	var dir: Vector3 = (player.position + Vector3(0.0, 1.6, 0.0) - ep).normalized()
	var mz: Vector3 = ep + Vector3(0.0, 1.0, 0.0) + Vector3(dir.x, 0.0, dir.z).normalized() * 0.45
	_fx_ball(mz, 0.55, Color(1.0, 0.82, 0.42), 0.13, 1.8, 0.95, Vector3.ZERO, false, 0.0, 2.5)
	await get_tree().create_timer(d / BulletScript.SOUND_SPEED).timeout
	if not mission_active or not is_instance_valid(en):
		return
	if sfx_enemy_shot != null and not test_mode:
		sfx_enemy_shot.pitch_scale = randf_range(0.78, 0.86)
		sfx_enemy_shot.volume_db = randf_range(-15.0, -11.0)
		sfx_enemy_shot.play()
	# Dust kicked up on the rock a metre or two in front of the shooter.
	var pp: Vector3 = player.position + Vector3(randf_range(-2.4, 2.4), 0.12, randf_range(-4.4, -0.9))
	_fx_ball(pp, 0.16, Color(0.56, 0.51, 0.45), 0.55, 2.6, 0.40, Vector3(0.0, 0.30, -0.30), false, 0.5, 0.0)
	if sfx_impact_rock != null and not test_mode:
		sfx_impact_rock.pitch_scale = randf_range(0.90, 1.05)
		sfx_impact_rock.volume_db = -11.0
		sfx_impact_rock.play()


func _apply_target_damage(hit_root: Node3D, pos: Vector3, surface: String, gun_def: Dictionary, vel: Vector3 = Vector3.ZERO) -> void:
	# Real impact geometry via Pierce: cells of the struck plate, its backing
	# plate and the painted rings are deleted inside an irregular torn outline
	# and a wall of raw material is built through the plate thickness, so the
	# backdrop or sky is genuinely visible through the opening. Penetrable
	# plates get a through-hole; armour and concrete get a recessed jagged
	# crater. Radius is exaggerated from the 8 mm bullet so it still reads at
	# 100-800 m (chest ~34 px in the scope) and scales with cuberoot bullet mass.
	if hit_root == null or not is_instance_valid(hit_root):
		return
	var piv: Node3D = hit_root
	if hit_root.has_meta("pivot") and is_instance_valid(hit_root.get_meta("pivot")):
		piv = hit_root.get_meta("pivot")
	var kind: String = str(hit_root.get_meta("kind", "armor"))
	var kdef: Dictionary = TARGET_KIND_DEFS.get(kind, TARGET_KIND_DEFS["armor"])
	var r: float = 0.080 * pow(maxf(float(gun_def.get("mass_g", 9.7)), 1.0) / 9.7, 1.0 / 3.0)
	# Impact energy matters too: a subsonic round at 320 m/s cuts a visibly
	# tighter hole than the full-power 820 m/s load of the same bullet.
	var spd: float = vel.length()
	if spd > 1.0:
		r *= clampf(spd / 820.0, 0.70, 1.25)
	var lp: Vector3 = piv.to_local(pos)
	var thick: float = float(kdef["thick"])
	var blind: bool = not bool(kdef["penetrable"])
	var depth: float = minf(thick * 0.55, r * 1.1) if blind else 0.0
	var spall: float = 1.55 if surface == "wood" else (1.10 if surface == "steel" else 1.25)
	# Tear direction: the bullet's travel projected into the plate plane (drop,
	# drift); fall back to straight down for a perfectly square shot.
	var dir_ang: float = -PI * 0.5
	if spd > 1.0 and piv.is_inside_tree():
		var lv: Vector3 = piv.global_transform.basis.inverse() * vel
		if Vector2(lv.x, lv.y).length() > spd * 0.01:
			dir_ang = atan2(lv.y, lv.x)
	var cracks: int = 8 if surface == "wood" else 0
	var rows: int = 4 if surface == "wood" else 2
	# Wood splinters into deep lobes; steel tears almost round, concrete chips
	# in between.
	var jag: float = 1.45 if surface == "wood" else (0.6 if surface == "steel" else 0.9)
	# Spread over frames (one part per frame, front-most first): rebuilding the
	# whole target inside the impact frame froze the game on every hit.
	var cut: int = Pierce.add_hit_spread(piv, lp, r, blind, depth, spall, dir_ang, cracks, rows, jag)
	# Loose splinters still hinged on the rim: the hole itself is geometry, but
	# torn strips hanging off the edge sell the break at close range.
	if cut > 0 and surface == "wood":
		var pale2 := _flat_mat(Color(0.92, 0.81, 0.60), 0.88, 0.0)
		var shade2 := _flat_mat(Color(0.27, 0.19, 0.11), 0.92, 0.0)
		var c0 := Vector3(lp.x, lp.y, 0.02 + thick * 0.5)
		for i in 6:
			var a3: float = TAU * float(i) / 6.0 + randf_range(-0.35, 0.35)
			var col := pale2 if i % 2 == 0 else shade2
			_petal(piv, c0, r * randf_range(1.15, 1.45), a3, r * randf_range(0.55, 1.15), r * randf_range(0.14, 0.26), randf_range(0.15, 0.8), col, 0.0)

func _flat_mat(color: Color, roughness: float = 0.92, metallic: float = 0.0) -> StandardMaterial3D:
	# Flat mark material: double-sided because petals tilt and the jagged discs
	# are single fans with no back faces.
	var m := _mat(color, roughness, metallic)
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


func _petal(piv: Node3D, center: Vector3, hinge: float, ang: float, length: float, width: float, tilt: float, mat: Material, z: float) -> void:
	# Tapered splinter (triangular prism, apex outward) hinged at radius `hinge`
	# on the hole rim and bent out toward +Z by `tilt` (rad), pointing along
	# `ang` in the plate plane. Tapered instead of a strip so it reads as a
	# torn wood shard rather than a cut plank.
	var mesh := PrismMesh.new()
	mesh.size = Vector3(width, length, 0.006)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	var b := Basis(Vector3(sin(ang), -cos(ang), 0.0), tilt) * Basis(Vector3(0, 0, 1), ang - PI * 0.5)
	var dir := Vector3(cos(ang), sin(ang), 0.0)
	mi.transform = Transform3D(b, center + dir * (hinge + length * 0.5 * cos(tilt)) + Vector3(0, 0, z + length * 0.5 * sin(tilt)))
	piv.add_child(mi)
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
			hud.stats_label.text = "FREE ROAM  |  HOSTILES %d/%d  |  OUTPOST %d m  |  ROUNDS %d  |  SCORE %d  |  T RESTARTS" % [
				mission_kills, mission_enemies.size(), int(round(comp_d)), ammo + mission_reserve + side_ammo + side_reserve, mission_score,
			]
		elif course_active:
			hud.stats_label.text = "QUALIFICATION  |  TARGET %d/%d  |  SCORE %d / %d  |  T RESTARTS" % [
				mini(course_index + 1, course_targets.size()), course_targets.size(),
				course_score, 100 * course_targets.size(),
			]
		elif alive == 0:
			hud.stats_label.text = "RANGE CLEAR  |  PRESS T TO RESET TARGETS"
		elif shots_fired == 0:
			hud.stats_label.text = "FREE PRACTICE  |  %d TARGETS UP  |  T RESETS RANGE" % alive
		elif ammo <= 0 and reload_timer <= 0.0:
			hud.stats_label.text = "SHOTS %d  |  HITS %d  |  EMPTY  |  R TO RELOAD" % [shots_fired, shots_hit]
		else:
			hud.stats_label.text = "SHOTS %d  |  HITS %d  |  LAST  %s" % [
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
