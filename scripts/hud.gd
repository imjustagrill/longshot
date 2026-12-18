extends CanvasLayer

## 2D layer: scope mask (shader ring with a circular hole), reticle control,
## and the text readouts. All labels sit on top of the mask so they stay
## readable while scoped.

const SCOPE_SHADER := """
shader_type canvas_item;
uniform float radius = 0.462;
uniform float aspect = 1.7778;
void fragment() {
	vec2 p = UV - vec2(0.5);
	p.x *= aspect;
	float r = length(p);
	float outside = smoothstep(radius - 0.002, radius + 0.006, r);
	// Soft inner falloff + a darker rim: the old mask was a hard black disc
	// edge with a single 55% band, which looked like a pasted-on circle.
	float rim = smoothstep(radius - 0.055, radius, r) * 0.80;
	float inner = smoothstep(radius - 0.20, radius - 0.02, r) * 0.34;
	float alpha = clamp(max(outside, max(rim, inner)), 0.0, 1.0);
	COLOR = vec4(0.0, 0.0, 0.0, alpha);
}
"""

const GRADE_SHADER := """
shader_type canvas_item;
uniform float vignette = 0.36;
uniform float grain = 0.024;
float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}
void fragment() {
	vec2 uv = UV;
	float v = smoothstep(0.36, 0.92, length((uv - 0.5) * vec2(1.02, 1.10)));
	float top = smoothstep(0.16, 0.0, uv.y) * 0.34;
	float bot = smoothstep(0.80, 1.0, uv.y) * 0.52;
	float a = clamp(v * vignette + top + bot, 0.0, 0.88);
	float n = hash21(uv * vec2(1920.0, 1080.0) + floor(TIME * 24.0) * 17.0) - 0.5;
	vec3 col = vec3(0.010, 0.016, 0.022) + vec3(n * grain);
	COLOR = vec4(col, a);
}
"""

var scope_mask: ColorRect
var reticle: Control
var title_label: Label
var info_label: Label
var report_label: Label
var hint_label: Label
var prompt_label: Label
var range_label: Label
var stats_label: Label
var bullet_button: Button
var reset_button: Button
var menu_button: Button


func _ready() -> void:
	layer = 10
	# Gentle full-screen vignette + dark top/bottom fades with fine film grain.
	# It sits behind the scope mask, reticle and text so readouts stay bright.
	var grade := ColorRect.new()
	grade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	grade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var gsh := Shader.new()
	gsh.code = GRADE_SHADER
	var gmat := ShaderMaterial.new()
	gmat.shader = gsh
	grade.material = gmat
	add_child(grade)
	scope_mask = ColorRect.new()
	scope_mask.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scope_mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = SCOPE_SHADER
	var sm := ShaderMaterial.new()
	sm.shader = sh
	scope_mask.material = sm
	scope_mask.visible = false
	add_child(scope_mask)

	reticle = Control.new()
	reticle.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	reticle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	reticle.set_script(load("res://scripts/reticle.gd"))
	add_child(reticle)

	# Soft dark plate behind the top-right readouts so the sky does not wash
	# out the numbers; title gets a thin brass rule underneath.
	var info_panel := Panel.new()
	info_panel.position = Vector2(828, 8)
	# One line taller for the GUN readout (7 lines at 18 pt = 168 px).
	info_panel.size = Vector2(440, 188)
	info_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info_panel.add_theme_stylebox_override("panel", _flat_style(Color(0.025, 0.04, 0.05, 0.34), Color(0.72, 0.65, 0.46, 0.24)))
	add_child(info_panel)
	var title_rule := ColorRect.new()
	title_rule.position = Vector2(24, 41)
	title_rule.size = Vector2(272, 2)
	title_rule.color = Color(0.92, 0.72, 0.38, 0.85)
	title_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(title_rule)
	title_label = _label(Vector2(24, 16), "LONGSHOT  //  RANGE", 20, Color(0.95, 0.92, 0.82))
	hint_label = _label(Vector2(24, 678), "WASD move  |  Arrows look  |  RMB scope  |  Q/E zoom  |  LMB/Space fire  |  Wheel zero  |  R reload  |  T reset range  |  B bullet follow  |  Shift steady  |  Esc pause", 14, Color(0.80, 0.84, 0.83, 0.88))
	info_label = _label(Vector2(820, 12), "", 18, Color(0.96, 0.94, 0.86))
	info_label.size = Vector2(436, 172)
	info_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	report_label = _label(Vector2(240, 648), "", 18, Color(1.0, 0.86, 0.52))
	report_label.size = Vector2(800, 30)
	report_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	prompt_label = _label(Vector2(0, 150), "", 22, Color(1, 1, 1, 0.95))
	prompt_label.size = Vector2(1280, 50)
	prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	prompt_label.text = ""
	range_label = _label(Vector2(440, 500), "", 22, Color(0.98, 0.92, 0.62))
	range_label.size = Vector2(400, 30)
	range_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	stats_label = _label(Vector2(340, 48), "", 18, Color(0.98, 0.94, 0.80))
	stats_label.size = Vector2(600, 28)
	stats_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# On-screen toggle for the bullet-follow camera. Keyboard B still works
	# while the mouse is captured; this button is for when the cursor is free.
	bullet_button = Button.new()
	bullet_button.position = Vector2(24, 46)
	bullet_button.size = Vector2(272, 34)
	bullet_button.focus_mode = Control.FOCUS_NONE
	bullet_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	bullet_button.text = "BULLET FOLLOW   ON   [B]"
	bullet_button.add_theme_font_size_override("font_size", 15)
	bullet_button.add_theme_color_override("font_color", Color(0.96, 0.92, 0.80))
	bullet_button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	bullet_button.add_theme_color_override("font_pressed_color", Color(1.0, 0.86, 0.52))
	bullet_button.add_theme_stylebox_override("normal", _flat_style(Color(0.05, 0.07, 0.08, 0.72), Color(0.72, 0.67, 0.52, 0.65)))
	bullet_button.add_theme_stylebox_override("hover", _flat_style(Color(0.10, 0.13, 0.14, 0.85), Color(0.95, 0.86, 0.62, 0.9)))
	bullet_button.add_theme_stylebox_override("pressed", _flat_style(Color(0.22, 0.17, 0.08, 0.9), Color(1.0, 0.82, 0.42, 0.95)))
	bullet_button.add_theme_stylebox_override("focus", _flat_style(Color(0, 0, 0, 0), Color(0, 0, 0, 0)))
	bullet_button.add_theme_stylebox_override("disabled", _flat_style(Color(0.05, 0.07, 0.08, 0.4), Color(0.4, 0.4, 0.4, 0.4)))
	add_child(bullet_button)
	# Second toggle under it: stands every fallen target back up and refills
	# the magazine for pointer-free use (keyboard T does the same in-session).
	reset_button = Button.new()
	reset_button.position = Vector2(24, 86)
	reset_button.size = Vector2(272, 34)
	reset_button.focus_mode = Control.FOCUS_NONE
	reset_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	reset_button.text = "RESET TARGETS   [T]"
	reset_button.add_theme_font_size_override("font_size", 15)
	reset_button.add_theme_color_override("font_color", Color(0.96, 0.92, 0.80))
	reset_button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	reset_button.add_theme_color_override("font_pressed_color", Color(1.0, 0.86, 0.52))
	reset_button.add_theme_stylebox_override("normal", _flat_style(Color(0.05, 0.07, 0.08, 0.72), Color(0.72, 0.67, 0.52, 0.65)))
	reset_button.add_theme_stylebox_override("hover", _flat_style(Color(0.10, 0.13, 0.14, 0.85), Color(0.95, 0.86, 0.62, 0.9)))
	reset_button.add_theme_stylebox_override("pressed", _flat_style(Color(0.22, 0.17, 0.08, 0.9), Color(1.0, 0.82, 0.42, 0.95)))
	reset_button.add_theme_stylebox_override("focus", _flat_style(Color(0, 0, 0, 0), Color(0, 0, 0, 0)))
	reset_button.add_theme_stylebox_override("disabled", _flat_style(Color(0.05, 0.07, 0.08, 0.4), Color(0.4, 0.4, 0.4, 0.4)))
	add_child(reset_button)
	# Pause / menu. In browsers Esc exits pointer lock and is not delivered as
	# a key, so losing capture opens the pause card too; this button is for the
	# mouse-only path once the cursor is free.
	menu_button = Button.new()
	menu_button.position = Vector2(24, 126)
	menu_button.size = Vector2(272, 34)
	menu_button.focus_mode = Control.FOCUS_NONE
	menu_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	menu_button.text = "PAUSE / MENU   [ESC]"
	menu_button.add_theme_font_size_override("font_size", 15)
	menu_button.add_theme_color_override("font_color", Color(0.96, 0.92, 0.80))
	menu_button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	menu_button.add_theme_color_override("font_pressed_color", Color(1.0, 0.86, 0.52))
	menu_button.add_theme_stylebox_override("normal", _flat_style(Color(0.05, 0.07, 0.08, 0.72), Color(0.72, 0.67, 0.52, 0.65)))
	menu_button.add_theme_stylebox_override("hover", _flat_style(Color(0.10, 0.13, 0.14, 0.85), Color(0.95, 0.86, 0.62, 0.9)))
	menu_button.add_theme_stylebox_override("pressed", _flat_style(Color(0.22, 0.17, 0.08, 0.9), Color(1.0, 0.82, 0.42, 0.95)))
	menu_button.add_theme_stylebox_override("focus", _flat_style(Color(0, 0, 0, 0), Color(0, 0, 0, 0)))
	add_child(menu_button)


func _flat_style(bg: Color, border: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 12.0
	sb.content_margin_right = 12.0
	return sb


func set_bullet_cam(on: bool) -> void:
	if bullet_button != null:
		bullet_button.text = "BULLET FOLLOW   %s   [B]" % ("ON" if on else "OFF")


func _label(pos: Vector2, text: String, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.position = pos
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("outline_size", 5)
	add_child(l)
	return l


func set_scope_active(on: bool) -> void:
	scope_mask.visible = on
	reticle.scoped = on
	reticle.queue_redraw()


func _process(_delta: float) -> void:
	if scope_mask.visible and scope_mask.material is ShaderMaterial:
		var vs := get_viewport().get_visible_rect().size
		(scope_mask.material as ShaderMaterial).set_shader_parameter("aspect", vs.x / max(vs.y, 1.0))
