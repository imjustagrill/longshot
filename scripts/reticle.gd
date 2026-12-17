extends Control

## Scope reticle and hip-fire crosshair, drawn in 2D over the rendered frame.
## Mil dots below the centre are for holdover at ranges beyond the current zero.

var scoped := false
# Pixels per milliradian at the current scope FOV; main.gd updates this each
# frame. At 6.2 deg and 720p one mil is 6.65 px, so the old hard-coded 26 px
# spacing (3.9 mil) put every holdover dot far too low.
var px_per_mil := 6.65
# Hit-confirm ticks: main.gd sets hit_t to 0.34 s on a target hit and picks a
# colour per zone; decays in main._process. Drawn in both scope and hip view.
var hit_t := 0.0
var hit_col := Color(1.0, 0.86, 0.45, 1.0)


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
		# Dark under-stroke then white: the old 55% white crosshair vanished
		# against bright sky and was barely visible on grass.
		var dark := Color(0.0, 0.0, 0.0, 0.55)
		var pale := Color(1.0, 1.0, 1.0, 0.92)
		for sv in [Vector2(-9, 0), Vector2(9, 0), Vector2(0, -9), Vector2(0, 9)]:
			var s: Vector2 = sv
			var a: Vector2 = c + Vector2(signf(s.x) * 4.0, signf(s.y) * 4.0)
			var b: Vector2 = c + s
			draw_line(a, b, dark, 3.0)
			draw_line(a, b, pale, 1.0)
		draw_circle(c, 2.4, dark)
		draw_circle(c, 1.5, Color(1.0, 0.95, 0.8, 0.95))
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
