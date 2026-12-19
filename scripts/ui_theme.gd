extends RefCounted
# Shared UI look for the HUD and the boot/pause menus (2026-12-19).
# One palette, one type scale: Barlow Condensed for titles and buttons,
# Barlow for prose, IBM Plex Mono for the live readouts. Fonts are SIL OFL 1.1
# (assets/fonts/, credited in README.md). Every style is built in code so the
# project keeps its no-scene-files build.

# Palette (brass on cold slate, same family the HUD has always used).
const INK := Color(0.97, 0.94, 0.85)
const INK_DIM := Color(0.78, 0.83, 0.82)
const INK_FAINT := Color(0.60, 0.66, 0.66)
const BRASS := Color(0.93, 0.73, 0.38)
const BRASS_HI := Color(1.0, 0.86, 0.54)
const PANEL := Color(0.030, 0.044, 0.055, 0.86)
const PANEL_HI := Color(0.065, 0.090, 0.104, 0.93)
const HAIRLINE := Color(0.72, 0.65, 0.46, 0.42)
const HAIRLINE_HI := Color(0.95, 0.82, 0.52, 0.80)

# No static cache: a static var holding a Font keeps it alive past quit and
# Godot logs "1 resources still in use at exit". load() is already cached by
# the resource loader while the UI that uses the font is in the tree.
static func _load_font(path: String) -> Font:
	return load(path)


# Titles: condensed semibold. Buttons: condensed medium. Prose: Barlow.
# Readouts: IBM Plex Mono so digits keep their column.
static func display() -> Font:
	return _load_font("res://assets/fonts/BarlowCondensed-SemiBold.ttf")


static func ui() -> Font:
	return _load_font("res://assets/fonts/BarlowCondensed-Medium.ttf")


static func body() -> Font:
	return _load_font("res://assets/fonts/Barlow-Regular.ttf")


static func mono() -> Font:
	return _load_font("res://assets/fonts/IBMPlexMono-Medium.ttf")


static func flat(bg: Color, border: Color, radius: int = 6, pad: float = 14.0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad
	sb.content_margin_right = pad
	return sb


# Card / panel body: slate fill, hairline, soft drop shadow so cards lift off
# the dimmed 3D scene instead of dissolving into it.
static func card() -> StyleBoxFlat:
	var sb := flat(PANEL, HAIRLINE, 6, 16.0)
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.35)
	sb.shadow_size = 10
	sb.shadow_offset = Vector2(0, 3)
	return sb


# Letter-spaced copy of a font for the small caps subtitles and footers.
static func tracked(f: Font, spacing: int) -> FontVariation:
	var fv := FontVariation.new()
	fv.base_font = f
	fv.spacing_glyph = spacing
	return fv


# Apply the shared look to a Label in one call.
static func style_label(l: Label, f: Font, size: int, color: Color) -> void:
	l.add_theme_font_override("font", f)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.80))
	l.add_theme_constant_override("outline_size", 4)


# Theme for a Control subtree: sets the default font for anything that does
# not get an explicit override (e.g. engine-drawn OptionButton popups).
static func build() -> Theme:
	var t := Theme.new()
	t.default_font = body()
	t.default_font_size = 16
	return t


# Brass disc grabber for HSliders, drawn once per slider into an ImageTexture
# (no static cache: a static Texture would outlive the scene tree at quit).
static func _disc(size: int, inner: Color, ring: Color) -> ImageTexture:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := (size - 1) * 0.5
	for y in size:
		for x in size:
			var d := Vector2(x - c, y - c).length()
			var a := clampf(c + 0.5 - d, 0.0, 1.0)
			var col := ring if d > c - 2.0 else inner
			img.set_pixel(x, y, Color(col.r, col.g, col.b, col.a * a))
	return ImageTexture.create_from_image(img)


# One call restyles an HSlider: 4 px slate track, brass fill, brass disc.
static func style_slider(s: HSlider) -> void:
	var track := flat(Color(0.16, 0.20, 0.22, 0.95), Color(0.0, 0.0, 0.0, 0.0), 2, 0.0)
	track.content_margin_top = 2.0
	track.content_margin_bottom = 2.0
	s.add_theme_stylebox_override("slider", track)
	var fill := flat(BRASS, Color(0.0, 0.0, 0.0, 0.0), 2, 0.0)
	fill.content_margin_top = 2.0
	fill.content_margin_bottom = 2.0
	s.add_theme_stylebox_override("grabber_area", fill)
	s.add_theme_stylebox_override("grabber_area_highlight", fill)
	s.add_theme_icon_override("grabber", _disc(16, BRASS_HI, Color(0.18, 0.13, 0.05)))
	s.add_theme_icon_override("grabber_highlight", _disc(16, Color(1.0, 0.94, 0.72), Color(0.30, 0.22, 0.08)))
	s.add_theme_icon_override("grabber_disabled", _disc(16, INK_FAINT, Color(0.1, 0.1, 0.1)))
