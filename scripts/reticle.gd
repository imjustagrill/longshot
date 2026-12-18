extends Control

## Scope reticle and hip-fire crosshair, drawn in 2D over the rendered frame.
## Mil dots below the centre are for holdover at ranges beyond the current zero.

var scoped := false
# Pixels per milliradian at the current scope FOV; main.gd updates this each
# frame. One mil is size.y/2*0.001/tan(fov/2) px (6.65 px at 6.2 deg on 720p, 17.7 px at 16x)
# spacing (3.9 mil) put every holdover dot far too low.
var px_per_mil := 6.65
# Hit-confirm ticks: main.gd sets hit_t to 0.34 s on a target hit and picks a
# colour per zone; decays in main._process. Drawn in both scope and hip view.
var hit_t := 0.0
var hit_col := Color(1.0, 0.86, 0.45, 1.0)
# Impact marker: the predicted point of impact in this control's pixels.
# The same icon is the scoped aim marker and the hip-fire reticle; main.gd
# fills these every other frame from the look-ahead in predict.gd.
var marker_on := false
var marker_pos := Vector2.ZERO
var marker_hit := false
var marker_clamped := false


## Small ring + four ticks used both as the scope impact marker and as the
## hip-fire reticle. Amber when the shot will strike a target, pale when it
## will land on the backstop or the ground.
func _draw_marker(p: Vector2, alpha: float = 1.0) -> void:
	var dark := Color(0.0, 0.0, 0.0, 0.62 * alpha)
	var col: Color = Color(1.0, 0.80, 0.36, 0.96 * alpha) if marker_hit else Color(0.96, 0.97, 0.95, 0.90 * alpha)
	# 4.8 px ring / 7-10.4 px ticks (was 6.2 / 9-13.5): the icon read a little
	# chunky over the plate at 100 m, so it is ~22% smaller.
	draw_arc(p, 4.8, 0.0, TAU, 24, dark, 3.6, true)
	draw_arc(p, 4.8, 0.0, TAU, 24, col, 1.6, true)
	for sv in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		var s2: Vector2 = sv
		draw_line(p + s2 * 7.0, p + s2 * 10.4, dark, 3.4, true)
		draw_line(p + s2 * 7.0, p + s2 * 10.4, col, 1.6, true)
	draw_circle(p, 1.8, dark)
	draw_circle(p, 1.0, col)


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var c := size * 0.5
	var ink := Color(0.015, 0.015, 0.015, 0.95)
	if hit_t > 0.0:
		# Four short diagonal ticks opening out from the centre; a quick flash
		# that fades over its life rather than a persistent marker.
		# Full strength for the first half of the flash, then fade; a linear
		# fade from 0.34 s was already half-gone by the first frame the reticle
		# came back after a scoped bullet-cam hold.
		var a: float = clampf(hit_t / 0.17, 0.0, 1.0)
		var hc := Color(hit_col.r, hit_col.g, hit_col.b, a)
		var under := Color(0.0, 0.0, 0.0, 0.55 * a)
		for sx in [-1.0, 1.0]:
			for sy in [-1.0, 1.0]:
				var p0 := Vector2(sx * 7.0, sy * 7.0)
				var p1 := Vector2(sx * (11.0 + 5.0 * (1.0 - a)), sy * (11.0 + 5.0 * (1.0 - a)))
				draw_line(c + p0, c + p1, under, 4.0)
				draw_line(c + p0, c + p1, hc, 2.6)
	if not scoped:
		# Hip fire now uses the impact marker itself as the reticle: it sits
		# where the round will actually land (gravity drop and wind drift
		# included) instead of a fixed cross in the middle of the screen.
		if marker_on:
			_draw_marker(marker_pos, 0.55 if marker_clamped else 1.0)
		else:
			_draw_marker(c)
		return
	var r := size.y * 0.45
	# Duplex posts: thick outside, thin inside, open centre.
	draw_line(c + Vector2(-r, 0), c + Vector2(-r * 0.40, 0), ink, 3.0)
	draw_line(c + Vector2(r * 0.40, 0), c + Vector2(r, 0), ink, 3.0)
	draw_line(c + Vector2(0, -r), c + Vector2(0, -r * 0.40), ink, 3.0)
	draw_line(c + Vector2(0, r * 0.40), c + Vector2(0, r), ink, 3.0)
	var step: float = px_per_mil
	var inner := r * 0.40

	# Thin vertical stadia with a clear gap around each dot. Drawing a 1 px
	# line straight through a 1.1 px dot made every 1-mil mark disappear.
	var y0 := 7.0
	for i in range(1, 13):
		var dy := step * i
		var gap := 3.2
		if dy - gap > y0:
			draw_line(Vector2(c.x, c.y + y0), Vector2(c.x, c.y + dy - gap), ink, 1.0)
		y0 = dy + gap
	if y0 < inner:
		draw_line(Vector2(c.x, c.y + y0), Vector2(c.x, c.y + inner), ink, 1.0)

	# Thin horizontal stadia, also broken at the windage dots.
	for sf in [-1.0, 1.0]:
		var side: float = sf
		var x0 := 7.0
		for i in range(1, 6):
			var dx := step * i
			var gap := 2.8
			if dx - gap > x0:
				draw_line(Vector2(c.x + side * x0, c.y), Vector2(c.x + side * (dx - gap), c.y), ink, 1.0)
			x0 = dx + gap
		if x0 < inner:
			draw_line(Vector2(c.x + side * x0, c.y), Vector2(c.x + side * inner, c.y), ink, 1.0)

	# Holdover dots: 12 mil below centre, 5 mil each side; every fifth vertical
	# dot gets a wider tick. 12 mil covers an 800 m shot zeroed at 200 m (9.8).
	for i in range(1, 13):
		var y := c.y + step * i
		draw_circle(Vector2(c.x, y), 1.9, ink)
		if i % 5 == 0:
			draw_line(Vector2(c.x - 9, y), Vector2(c.x + 9, y), ink, 1.2)
	for sf in [-1.0, 1.0]:
		for i in range(1, 6):
			var x: float = c.x + float(sf) * step * i
			draw_circle(Vector2(x, c.y), 1.7, ink)

	# Centre dot, faint red so the eye finds it without a glowing reticle.
	draw_circle(c, 2.6, ink)
	draw_circle(c, 1.6, Color(0.85, 0.12, 0.10, 0.95))
	# Impact marker: only inside the clear scope circle, so it never floats
	# out over the black mask.
	if marker_on and not marker_clamped and marker_pos.distance_to(c) < r * 0.94:
		_draw_marker(marker_pos)
