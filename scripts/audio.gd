extends RefCounted
# Longshot Range audio helper (issue #13 split from main.gd).
# Audio players, footstep surface lookup and one-shot sound helpers.
# Same host pattern as scripts/fx.gd / scripts/props.gd: this module
# borrows main.gd's state via `host` and never changes behavior.

var host

const Props := preload("res://scripts/props.gd")

func _init(main_ref) -> void:
	host = main_ref

func _setup_audio() -> void:
	host.sfx_shot = _audio_player("res://assets/audio/sniper_shot.wav", -1.0)
	# Suppressed / subsonic report: the shot recording low-passed at 700 Hz and
	# trimmed 9 dB (assets/audio/shot_suppressed.wav), its own player so it
	# never cuts the full-power shot.
	host.sfx_supp = _audio_player("res://assets/audio/shot_suppressed.wav", -1.0)
	# Return fire from the compound: same rifle recording, pitched down to 0.80
	# and trimmed 12 dB so it reads as a shot 380-625 m away (a low-pass would
	# need a bus; the pitch drop and the 12 dB cut carry the distance). It has
	# its own player so a hostile shot never cuts off the player's own.
	host.sfx_enemy_shot = _audio_player("res://assets/audio/sniper_shot.wav", -13.0)
	# Real Mosin Nagant bolt cycle (Freesound #370345 by Zott820, CC0), one full
	# 1.44 s cycle. RMS 0.124 vs the synth's 0.082, so -11 dB keeps the level.
	host.sfx_bolt = _audio_player("res://assets/audio/bolt_cycle.wav", -11.0)
	# Real CC0 clip (Freesound #508747, AugustSandberg): five bright 5-6 kHz
	# cartridge-seat clicks over 1.28 s, peak-normalised to 0.85. Sits a little
	# hotter than the bolt (-7 dB) so the magazine swap is heard at all.
	host.sfx_reload = _audio_player("res://assets/audio/reload_cycle.wav", -7.0)
	# Material-specific impacts: steel ring, dull dirt puff, woody crack, and
	# brittle rock crack. Trim here, before the per-hit pitch jitter.
	host.sfx_impact_steel = _audio_player("res://assets/audio/impact_steel.wav", -6.0)
	host.sfx_impact_dirt = _audio_player("res://assets/audio/impact_dirt.wav", -10.0)
	host.sfx_impact_wood = _audio_player("res://assets/audio/impact_wood.wav", -9.0)
	host.sfx_impact_rock = _audio_player("res://assets/audio/impact_rock.wav", -8.0)
	# Single .45 ACP shot cut from a real Kimber 1911 range recording (Freesound
	# #112073, cheesepuff, CC0); 0.90 s incl. tail. RMS 0.096 vs the rifle's
	# 0.062, so -3 dB lands the pistol slightly under the rifle boom.
	host.sfx_side_1911 = _audio_player("res://assets/audio/shot_1911.wav", -3.0)
	# Single shot from a real .357 magnum revolver (Freesound #683186,
	# Shark_Anthony, CC0), 0.60 s. Heavier report than the 1911, so -2 dB.
	host.sfx_side_rev = _audio_player("res://assets/audio/shot_revolver.wav", -2.0)
	# Magazine seat + slide drop, cut from a pistol reloaded while empty
	# (Freesound #674569, CC0), 1.39 s against the 1.5 s reload timer.
	host.sfx_reload_1911 = _audio_player("res://assets/audio/reload_1911.wav", -8.0)
	# Cylinder-out, brass, cylinder-shut from a prop revolver (Freesound
	# #177863, Dredile, CC0), 2.40 s against the 2.4 s reload timer.
	host.sfx_reload_rev = _audio_player("res://assets/audio/reload_revolver.wav", -5.0)
	# Procedural (props.gd), no new asset files: ricochet whine, glass break.
	host.sfx_ricochet = AudioStreamPlayer.new()
	host.sfx_ricochet.stream = Props.make_whine()
	host.sfx_ricochet.volume_db = -9.0
	host.sfx_ricochet.set_meta("base_db", -9.0)
	host.add_child(host.sfx_ricochet)
	host.sfx_glass = AudioStreamPlayer.new()
	host.sfx_glass.stream = Props.make_shatter()
	host.sfx_glass.volume_db = -7.0
	host.sfx_glass.set_meta("base_db", -7.0)
	host.add_child(host.sfx_glass)
	# Valley bed: 90 s seamless loop cut from a CC0 spring meadow (Freesound
	# #847380, rubindaniel), peak 0.85, RMS 0.113 vs the shot's 0.062, so
	# -23 dB puts it ~17 dB under the rifle and well below the reports.
	host.sfx_amb = _audio_player("res://assets/audio/amb_valley.wav", -23.0)
	var amb := host.sfx_amb.stream as AudioStreamWAV
	if amb != null:
		amb.loop_mode = AudioStreamWAV.LOOP_FORWARD
		amb.loop_begin = 0
		amb.loop_end = int(round(amb.get_length() * amb.mix_rate))
	host.sfx_amb.play()
	# Boot steps: three single steps each on grass/dirt and gravel/rock
	# (Freesound #521587 / #521588, Fission9, CC0). Levels trimmed by RMS
	# against the rifle shot; played with pitch jitter in _play_step().
	host.sfx_step = _audio_player("res://assets/audio/step_dirt_1.wav", -18.0)
	for i in range(1, 4):
		host._step_dirt.append(load("res://assets/audio/step_dirt_%d.wav" % i))
		host._step_rock.append(load("res://assets/audio/step_rock_%d.wav" % i))


func _play_step(surface: String, sprinting: bool) -> void:
	# Gravel/rock steps are crunchier; everything else (terrain dirt, wood)
	# falls back to the softer grass/dirt bank.
	var hard := surface == "rock" or surface == "steel"
	var bank: Array = host._step_rock if hard else host._step_dirt
	if bank.is_empty():
		return
	# Round-robin with a 1..n-1 skip so the same variant never repeats twice.
	host._step_idx = (host._step_idx + 1 + randi() % maxi(1, bank.size() - 1)) % bank.size()
	host.sfx_step.stream = bank[host._step_idx]
	host.sfx_step.volume_db = (-15.0 if hard else -18.0) + (-1.0 if sprinting else 0.0)
	host.sfx_step.pitch_scale = (1.04 if sprinting else 1.0) + randf_range(-0.06, 0.06)
	host.sfx_step.play()


func _foot_surface() -> String:
	# The terrain collider and boulders carry a "surface" meta ("dirt", "rock",
	# "wood", "steel"); a downward ray finds the one under the player's boots.
	var from = host.player.global_position + Vector3(0.0, 0.15, 0.0)
	var to = host.player.global_position + Vector3(0.0, -0.65, 0.0)
	var q := PhysicsRayQueryParameters3D.create(from, to, 1)
	q.exclude = [host.player.get_rid()]
	var hit = host.get_world_3d().direct_space_state.intersect_ray(q)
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
	host.add_child(p)
	return p
