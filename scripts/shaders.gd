extends RefCounted
## Shader source constants extracted from main.gd (issue #9).
## All are plain Godot shading-language shaders, the only kind that works
## through the Web (gl_compatibility) export.
##
## The range is drawn entirely with primitives, so these GLES3 shaders
## carry the surface detail that would otherwise need texture files: a procedural
## sky with layered clouds, a mottled grass / mown-lane ground, wind-swayed
## grass tufts, and the mission terrain.

const SKY_SHADER := """
// Photographic skybox: a Poly Haven CC0 360-degree equirectangular HDR
// panorama (Citrus Orchard Pure Sky, 4k) sampled as a real sky dome, so the
// clouds are one continuous sphere around the player instead of layered 2D
// noise that read like overlapping PNG skies. yaw rotates the panorama so
// the photographed sun lands on the DirectionalLight; energy tunes sky
// brightness without re-exporting the HDR.
shader_type sky;
uniform sampler2D panorama : filter_linear, repeat_enable;
uniform float yaw = 3.0369;
uniform float energy = 1.0;
uniform vec3 tint : source_color = vec3(1.0, 1.0, 1.0);
void sky() {
	vec3 d = normalize(EYEDIR);
	float theta = atan(d.x, -d.z) + yaw;
	float phi = asin(clamp(d.y, -1.0, 1.0));
	vec2 uv = vec2(0.5 + theta / (2.0 * PI), 0.5 - phi / PI);
	COLOR = texture(panorama, uv).rgb * tint * energy;
}
"""

const GROUND_SHADER := """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
uniform vec3 grass_dark : source_color = vec3(0.092, 0.123, 0.060);
uniform vec3 grass_light : source_color = vec3(0.205, 0.245, 0.120);
uniform vec3 grass_dry : source_color = vec3(0.34, 0.29, 0.16);
uniform vec3 dirt_dark : source_color = vec3(0.165, 0.135, 0.095);
uniform vec3 dirt_light : source_color = vec3(0.285, 0.235, 0.165);
varying vec3 wp;
uniform sampler2D grass_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grass_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D trail_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D trail_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float tex_on = 0.0;
// Real CC0 photo textures (Poly Haven, 2k) layered over the procedural
// palette as detail = texel / texture mean: the calibrated colours stay, and
// the mips converge to 1.0 (pure procedural) at range, so no visible tiling.
vec3 tri_w(vec3 n) {
	vec3 w = pow(abs(n), vec3(6.0));
	return w / (w.x + w.y + w.z);
}
vec4 tri_s(sampler2D t, vec3 p, vec3 w) {
	return texture(t, p.zy) * w.x + texture(t, p.xz) * w.y + texture(t, p.xy) * w.z;
}
vec3 tri_n(sampler2D t, vec3 p, vec3 n, vec3 w, float s) {
	vec2 ax = (texture(t, p.zy).xy * 2.0 - 1.0) * s;
	vec2 ay = (texture(t, p.xz).xy * 2.0 - 1.0) * s;
	vec2 az = (texture(t, p.xy).xy * 2.0 - 1.0) * s;
	return normalize(n + w.x * vec3(0.0, ax.y, ax.x) + w.y * vec3(ay.x, 0.0, ay.y) + w.z * vec3(az.x, az.y, 0.0));
}
vec3 detail(sampler2D t, vec3 texel) {
	vec3 avg = textureLod(t, vec2(0.5), 12.0).rgb;
	return clamp(texel / max(avg, vec3(0.03)), vec3(0.0), vec3(2.6));
}

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}
float fbm3(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * vnoise(p);
		p = p * 2.07 + vec2(11.7, 5.1);
		a *= 0.5;
	}
	return v;
}
void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	vec2 p = wp.xz;
	float big = fbm3(p * 0.045);
	float mid = fbm3(p * 0.37 + 7.0);
	float fine = vnoise(p * 3.4);
	vec3 g = mix(grass_dark, grass_light, smoothstep(0.30, 0.72, big * 0.62 + mid * 0.38));
	float dry = smoothstep(0.54, 0.82, fbm3(p * 0.085 + 19.0));
	g = mix(g, grass_dry, dry * 0.48);
	g *= 0.84 + 0.30 * fine;
	// Extra detail octaves, faded by view distance so the far field does not
	// shimmer: a clump scale and a blade-scale speckle near the firing line.
	float dist = length(VERTEX);
	float dnear = clamp(1.0 - dist / 45.0, 0.0, 1.0);
	g *= 1.0 + (vnoise(p * 9.0 + 3.1) - 0.5) * 0.26 * dnear;
	g *= 1.0 + (vnoise(p * 0.9 + 2.0) - 0.5) * 0.14 * clamp(1.0 - dist / 300.0, 0.0, 1.0);
	// Mown firing lane (about 8 m wide) with subtle mowing stripes.
	float edge = abs(wp.x) + (mid - 0.5) * 1.1;
	float lane = (1.0 - smoothstep(3.5, 4.6, edge)) * smoothstep(2.2, -0.6, wp.z);
	float stripe = 0.5 + 0.5 * sin(wp.z * 2.4 + big * 1.5);
	g = mix(g, g * vec3(1.08, 1.05, 0.94), lane * 0.50);
	g *= mix(1.0, 0.91 + 0.15 * stripe, lane);
	// Worn footpath down the centre of the lane.
	float pc = 0.08 + sin(wp.z * 0.055) * 0.50;
	float rag = vnoise(p * 1.9) * 0.55 + fine * 0.45;
	float path = 1.0 - smoothstep(0.22, 0.72, abs(wp.x - pc) + (mid - 0.5) * 0.40 + (rag - 0.5) * 0.26);
	path *= smoothstep(1.2, -0.8, wp.z);
	vec3 d = mix(dirt_dark, dirt_light, fine * 0.58 + mid * 0.42);
	float peb = smoothstep(0.92, 1.0, vnoise(p * 11.0)) * path;
	d = mix(d, vec3(0.46, 0.41, 0.34), peb * 0.55);
	g = mix(g, d, path * 0.72);
	float cs = vnoise(p * 0.0021 + vec2(TIME * 0.004, TIME * 0.0017)) * 0.66 + vnoise(p * 0.0052 + vec2(TIME * 0.006, 0.0)) * 0.34;
	g *= 1.0 - 0.14 * smoothstep(0.56, 0.80, cs);
	// Photo detail: turf everywhere (two scales break the repeat), the rocky
	// trail texture under the worn footpath.
	vec2 tu = p * 0.42;
	vec3 gd = detail(grass_a, texture(grass_a, tu).rgb) * mix(vec3(1.0), detail(grass_a, texture(grass_a, p * 0.11 + vec2(0.37, 0.71)).rgb), 0.45);
	vec3 td = detail(trail_a, texture(trail_a, p * 0.55).rgb);
	g *= mix(vec3(1.0), mix(gd, td, path), tex_on);
	vec2 nn = mix(texture(grass_n, tu).xy * 2.0 - 1.0, texture(trail_n, p * 0.55).xy * 2.0 - 1.0, path) * tex_on;
	// Perturb (not replace) the mesh normal so the lane's real slopes keep their shading.
	NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(nn.x, 0.0, nn.y, 0.0)).xyz);
	ALBEDO = g;
	ROUGHNESS = 0.96;
	SPECULAR = 0.06;
}
"""

const GRASS_SHADER := """
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;
uniform vec3 root_color : source_color = vec3(0.072, 0.096, 0.042);
uniform vec3 tip_color : source_color = vec3(0.258, 0.292, 0.128);
uniform vec3 dry_color : source_color = vec3(0.33, 0.275, 0.15);
// wind_t < 0 falls back to the TIME built-in; main.gd feeds wind_t and
// wind_strength every frame so the sway also animates on the Compatibility
// renderer, where TIME in spatial vertex shaders is unreliable (same reason
// as FLAG_SHADER). wind_strength follows the deck wind speed, default 1.0.
uniform float wind_t = -1.0;
uniform float wind_strength = 1.0;
varying float vh;
varying float vphase;
varying float vdry;
varying float vvar;

void vertex() {
	vh = clamp(VERTEX.y / 0.44, 0.0, 1.0);
	// Per-blade colour seed from the tuft mesh, so blades in one tuft differ.
	vvar = COLOR.r;
	vec3 origin = MODEL_MATRIX[3].xyz;
	// World-space per-tuft phase: every tuft has its own world x/z, so
	// neighbours are out of phase; the extra origin terms move the gust front
	// across the field instead of a uniform wobble.
	vphase = origin.x * 0.7 + origin.z * 0.9;
	vdry = fract(sin(dot(origin.xz, vec2(12.9898, 78.233))) * 43758.5453);
	float t = wind_t >= 0.0 ? wind_t : TIME;
	float gust = sin(t * 1.6 + vphase + origin.z * 0.13)
		+ 0.35 * sin(t * 3.1 + vphase * 1.7 + origin.x * 0.17);
	// Amplitude in metres: vh*vh pins the sway to 0 at the blade base (y = 0)
	// so no tuft lifts off the ground, and reaches a few cm at the tip.
	float sway = gust * wind_strength * vh * vh;
	VERTEX.x += sway * 0.035;
	VERTEX.z += sway * 0.022;
}
void fragment() {
	vec3 col = mix(root_color, tip_color, smoothstep(0.0, 0.85, vh));
	col = mix(col, dry_color, smoothstep(0.78, 0.99, vdry) * 0.45);
	// Blade-to-blade brightness/hue spread plus a few straw blades, and a dark
	// base (self-shadow inside the tuft): the old tufts were one flat gradient.
	col *= mix(0.78, 1.18, vvar);
	col = mix(col, dry_color, step(0.90, vvar) * 0.55);
	col *= mix(0.55, 1.0, smoothstep(0.0, 0.45, vh));
	ALBEDO = col;
	BACKLIGHT = col * 0.6;
	ROUGHNESS = 0.95;
	SPECULAR = 0.05;
}
"""

const LEAF_SHADER := """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
uniform vec3 leaf_dark : source_color = vec3(0.050, 0.090, 0.042);
uniform vec3 leaf_light : source_color = vec3(0.150, 0.225, 0.100);
varying vec3 wp;
varying vec3 wn;
float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}
float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}
float vnoise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float n000 = hash31(i);
	float n100 = hash31(i + vec3(1.0, 0.0, 0.0));
	float n010 = hash31(i + vec3(0.0, 1.0, 0.0));
	float n110 = hash31(i + vec3(1.0, 1.0, 0.0));
	float n001 = hash31(i + vec3(0.0, 0.0, 1.0));
	float n101 = hash31(i + vec3(1.0, 0.0, 1.0));
	float n011 = hash31(i + vec3(0.0, 1.0, 1.0));
	float n111 = hash31(i + vec3(1.0, 1.0, 1.0));
	return mix(mix(mix(n000, n100, f.x), mix(n010, n110, f.x), f.y),
		mix(mix(n001, n101, f.x), mix(n011, n111, f.x), f.y), f.z);
}
void vertex() {
	// Lumpy crowns: push vertices along the normal with 3D noise so each
	// canopy clump has an irregular silhouette instead of a clean sphere.
	float rr = length(VERTEX);
	float lump = vnoise3(VERTEX * 2.3) - 0.5;
	VERTEX += NORMAL * lump * (0.16 + rr * 0.20);
	// Leaf flutter: a small high-frequency push along the normal so the crown
	// shimmers in the wind (per tier, so no shear between crown clumps).
	VERTEX += NORMAL * (vnoise3(VERTEX * 3.1 + vec3(TIME * 0.8, TIME * 0.5, 0.0)) - 0.5) * 0.05;
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	// Two scales of leaf clumping in world space break up the smooth spheres,
	// and the upward-facing sides read lighter than the shaded underside.
	float n1 = vnoise(vec2(wp.x + wp.z, wp.y * 1.4) * 2.1);
	float n2 = vnoise(vec2(wp.z - wp.x, wp.y * 1.9) * 6.3);
	float m = clamp(0.18 + n1 * 0.52 + n2 * 0.30 + wn.y * 0.14, 0.0, 1.0);
	vec3 col = mix(leaf_dark, leaf_light, m);
	// Per-tree tint from the instance origin: breaks the uniform green wall
	// into olive, blue-green and younger yellow-green crowns.
	float h = fract(sin(dot(MODEL_MATRIX[3].xz, vec2(12.9898, 78.233))) * 43758.5453);
	col *= mix(vec3(1.10, 0.98, 0.84), vec3(0.86, 1.00, 1.04), h) * mix(0.86, 1.12, fract(h * 7.13));
	// Same cloud-shadow field as the terrain.
	float cs = vnoise((wp.xz) * 0.0021 + vec2(TIME * 0.004, TIME * 0.0017)) * 0.66 + vnoise((wp.xz) * 0.0052 + vec2(TIME * 0.006, 0.0)) * 0.34;
	col *= 1.0 - 0.18 * smoothstep(0.56, 0.80, cs);
	ALBEDO = col * mix(0.50, 1.0, clamp(wn.y * 0.55 + 0.52, 0.0, 1.0));
	ROUGHNESS = 0.95;
	SPECULAR = 0.05;
}
"""

const LEAF_CARD_SHADER := """
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;
// Alpha-scissored leaf cards. Replaces the StandardMaterial3D card material
// (same atlas + vertex-colour shade + x3.4 tint, 0.45 alpha scissor, cull
// disabled double-sided lighting, warm backlight, matte roughness) so the
// cards can sway in the same wind field as the grass.
uniform sampler2D card_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 tint_color : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 backlight_color : source_color = vec3(0.18, 0.24, 0.09);
// Same clock contract as GRASS_SHADER: wind_t < 0 uses TIME, main.gd feeds a
// uniform so the sway also works on the Compatibility renderer.
uniform float wind_t = -1.0;
uniform float wind_strength = 1.0;
void vertex() {
	// Gentle crown sway: weight 0 at the trunk base (local y = 0) rising to
	// ~2 cm at the crown top, so the cards drift as a soft shell and stay
	// seated on the solid core and limbs (no detaching, no flicker).
	vec3 origin = MODEL_MATRIX[3].xyz;
	float t = wind_t >= 0.0 ? wind_t : TIME;
	float w = smoothstep(0.0, 6.0, VERTEX.y);
	float phase = origin.x * 0.37 + origin.z * 0.29;
	float gust = sin(t * 1.6 + phase - origin.x * 0.11)
		+ 0.35 * sin(t * 3.1 + phase * 1.7 + origin.z * 0.13);
	vec3 off_w = vec3(0.022, 0.0, 0.015) * (gust * wind_strength * w);
	// Tree roots are uniform scale * yaw (_add_tree), so the transposed basis
	// divided by scale^2 maps the world offset back into card-local space.
	vec3 b0 = MODEL_MATRIX[0].xyz;
	vec3 b1 = MODEL_MATRIX[1].xyz;
	vec3 b2 = MODEL_MATRIX[2].xyz;
	float s2 = max(dot(b0, b0), 0.0001);
	VERTEX += vec3(dot(b0, off_w), dot(b1, off_w), dot(b2, off_w)) / s2;
}
void fragment() {
	vec4 tex = texture(card_tex, UV);
	ALBEDO = tex.rgb * COLOR.rgb * tint_color;
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = 0.45;
	BACKLIGHT = backlight_color;
	ROUGHNESS = 0.95;
}
"""

const WEATHER_SHADER := """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
// World-space weathering for the built-up compound. Mode 0 concrete (drip
// streaks, formwork joints, grime at the base), 1 corrugated roof (ribs plus
// rust blotches), 2 gravel apron (pebbles), 3 tarmac (speckle and wear).
// Base colours stay the same as the flat _mat materials they replace.
uniform vec3 base_color : source_color = vec3(0.37, 0.355, 0.32);
uniform vec3 stain_color : source_color = vec3(0.20, 0.19, 0.17);
uniform vec3 rust_color : source_color = vec3(0.30, 0.17, 0.09);
uniform int mode = 0;
uniform float roughness = 0.93;
uniform float cloud_shadow = 0.18;
varying vec3 wp;
varying vec3 wn;
uniform sampler2D w_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D w_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D w_r : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float tex_on = 0.0;
uniform float tex_scale = 0.5;
// Real CC0 photo textures (Poly Haven, 2k) layered over the procedural
// palette as detail = texel / texture mean: the calibrated colours stay, and
// the mips converge to 1.0 (pure procedural) at range, so no visible tiling.
vec3 tri_w(vec3 n) {
	vec3 w = pow(abs(n), vec3(6.0));
	return w / (w.x + w.y + w.z);
}
vec4 tri_s(sampler2D t, vec3 p, vec3 w) {
	return texture(t, p.zy) * w.x + texture(t, p.xz) * w.y + texture(t, p.xy) * w.z;
}
vec3 tri_n(sampler2D t, vec3 p, vec3 n, vec3 w, float s) {
	vec2 ax = (texture(t, p.zy).xy * 2.0 - 1.0) * s;
	vec2 ay = (texture(t, p.xz).xy * 2.0 - 1.0) * s;
	vec2 az = (texture(t, p.xy).xy * 2.0 - 1.0) * s;
	return normalize(n + w.x * vec3(0.0, ax.y, ax.x) + w.y * vec3(ay.x, 0.0, ay.y) + w.z * vec3(az.x, az.y, 0.0));
}
vec3 detail(sampler2D t, vec3 texel) {
	vec3 avg = textureLod(t, vec2(0.5), 12.0).rgb;
	return clamp(texel / max(avg, vec3(0.03)), vec3(0.0), vec3(2.6));
}
float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}
float fbm3(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * vnoise(p);
		p = p * 2.07 + vec2(9.3, 4.7);
		a *= 0.5;
	}
	return v;
}
void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	vec3 col = base_color;
	float dist = length(VERTEX);
	float dnear = clamp(1.0 - dist / 700.0, 0.0, 1.0);
	if (mode == 0) {
		float blot = fbm3(vec2(wp.x + wp.z * 0.7, wp.y) * 0.55);
		col *= 0.86 + 0.26 * blot;
		// Vertical faces only: rain streaks running down from the top edge.
		float vert = 1.0 - clamp(wn.y * wn.y * 4.0, 0.0, 1.0);
		float drip = vnoise(vec2((wp.x - wp.z) * 3.2, wp.y * 0.22 + 9.0));
		col = mix(col, stain_color, smoothstep(0.60, 0.88, drip) * 0.40 * vert * dnear);
		// Grime gradient at the foot of the wall.
		col *= 0.80 + 0.20 * smoothstep(0.0, 2.4, wp.y);
		// Formwork joints every 2.4 m.
		float jl = abs(fract((wp.y + 0.2) / 2.4) - 0.5);
		col *= 1.0 - 0.14 * smoothstep(0.455, 0.50, jl) * vert;
	} else if (mode == 1) {
		// Ribs run along the sheet; rust blooms in patches and along the ribs.
		float ribs = 0.5 + 0.5 * sin((wp.x - wp.z) * 5.5);
		col *= 0.86 + 0.22 * ribs;
		float rust = smoothstep(0.50, 0.82, fbm3(wp.xz * 0.35 + vec2(wp.y * 2.0, 3.0)));
		col = mix(col, rust_color, rust * 0.50);
		col *= 0.92 + 0.14 * vnoise(wp.xz * 3.0);
	} else if (mode == 2) {
		float peb = vnoise(wp.xz * 4.5) * 0.6 + vnoise(wp.xz * 11.0) * 0.4;
		col *= 0.78 + 0.46 * mix(0.5, peb, dnear);
		float patches = fbm3(wp.xz * 0.06);
		col *= 0.88 + 0.22 * patches;
	} else {
		float sp = vnoise(wp.xz * 6.0) * 0.5 + vnoise(wp.xz * 15.0) * 0.5;
		col *= 0.84 + 0.30 * mix(0.5, sp, dnear);
		col *= 0.90 + 0.18 * fbm3(wp.xz * 0.05 + 3.0);
	}
	float cs = vnoise(wp.xz * 0.0021 + vec2(TIME * 0.004, TIME * 0.0017)) * 0.66 + vnoise(wp.xz * 0.0052 + vec2(TIME * 0.006, 0.0)) * 0.34;
	col *= 1.0 - cloud_shadow * smoothstep(0.56, 0.80, cs);
	vec3 n0 = normalize(wn);
	vec3 tw = tri_w(n0);
	vec3 tp = wp * tex_scale;
	col *= mix(vec3(1.0), detail(w_a, tri_s(w_a, tp, tw).rgb), tex_on);
	NORMAL = normalize((VIEW_MATRIX * vec4(tri_n(w_n, tp, n0, tw, tex_on), 0.0)).xyz);
	ALBEDO = col;
	ROUGHNESS = mix(roughness, tri_s(w_r, tp, tw).r, 0.6 * tex_on);
	SPECULAR = 0.04;
}
"""


const ROCK_SHADER := """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
// Boulders: stratified stone with moss creeping over the upward faces. The
// mesh stays a lumpy sphere; the shading carries the rock read.
uniform vec3 rock_dark : source_color = vec3(0.150, 0.140, 0.128);
uniform vec3 rock_light : source_color = vec3(0.360, 0.335, 0.295);
uniform vec3 moss_col : source_color = vec3(0.095, 0.130, 0.062);
uniform float cloud_shadow = 0.18;
varying vec3 wp;
varying vec3 wn;
uniform sampler2D rock_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_r : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float tex_on = 0.0;
// Real CC0 photo textures (Poly Haven, 2k) layered over the procedural
// palette as detail = texel / texture mean: the calibrated colours stay, and
// the mips converge to 1.0 (pure procedural) at range, so no visible tiling.
vec3 tri_w(vec3 n) {
	vec3 w = pow(abs(n), vec3(6.0));
	return w / (w.x + w.y + w.z);
}
vec4 tri_s(sampler2D t, vec3 p, vec3 w) {
	return texture(t, p.zy) * w.x + texture(t, p.xz) * w.y + texture(t, p.xy) * w.z;
}
vec3 tri_n(sampler2D t, vec3 p, vec3 n, vec3 w, float s) {
	vec2 ax = (texture(t, p.zy).xy * 2.0 - 1.0) * s;
	vec2 ay = (texture(t, p.xz).xy * 2.0 - 1.0) * s;
	vec2 az = (texture(t, p.xy).xy * 2.0 - 1.0) * s;
	return normalize(n + w.x * vec3(0.0, ax.y, ax.x) + w.y * vec3(ay.x, 0.0, ay.y) + w.z * vec3(az.x, az.y, 0.0));
}
vec3 detail(sampler2D t, vec3 texel) {
	vec3 avg = textureLod(t, vec2(0.5), 12.0).rgb;
	return clamp(texel / max(avg, vec3(0.03)), vec3(0.0), vec3(2.6));
}
float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}
float fbm3(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * vnoise(p);
		p = p * 2.07 + vec2(9.3, 4.7);
		a *= 0.5;
	}
	return v;
}
void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	float n = fbm3(vec2(wp.x + wp.z, wp.y * 1.7) * 1.3);
	vec3 col = mix(rock_dark, rock_light, smoothstep(0.28, 0.76, n));
	col *= 0.82 + 0.34 * vnoise(vec2(wp.x - wp.z, wp.y) * 5.0);
	col = mix(col, moss_col, smoothstep(0.42, 0.86, wn.y) * (0.35 + 0.40 * fbm3(wp.xz * 0.9)));
	float cs = vnoise(wp.xz * 0.0021 + vec2(TIME * 0.004, TIME * 0.0017)) * 0.66 + vnoise(wp.xz * 0.0052 + vec2(TIME * 0.006, 0.0)) * 0.34;
	col *= 1.0 - cloud_shadow * smoothstep(0.56, 0.80, cs);
	vec3 n0 = normalize(wn);
	vec3 tw = tri_w(n0);
	vec3 tp = wp * 0.6;
	col *= mix(vec3(1.0), detail(rock_a, tri_s(rock_a, tp, tw).rgb), tex_on);
	NORMAL = normalize((VIEW_MATRIX * vec4(tri_n(rock_n, tp, n0, tw, tex_on), 0.0)).xyz);
	ALBEDO = col;
	ROUGHNESS = mix(0.94, tri_s(rock_r, tp, tw).r, 0.7 * tex_on);
	SPECULAR = 0.04;
}
"""


const WOOD_SHADER := """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
uniform vec3 wood_dark : source_color = vec3(0.105, 0.060, 0.028);
uniform vec3 wood_light : source_color = vec3(0.255, 0.155, 0.080);
varying vec3 lpos;
void vertex() {
	lpos = VERTEX;
}
void fragment() {
	// Local-space grain: warp the stripes along the length of the part and
	// add a fine second frequency so the stock reads as walnut, not flat brown.
	float warp = sin(lpos.z * 16.0 + sin(lpos.x * 30.0) * 1.3);
	float g = sin(lpos.y * 230.0 + warp * 3.0 + lpos.x * 55.0);
	float fine = sin(lpos.y * 520.0 + warp * 5.0);
	ALBEDO = mix(wood_dark, wood_light, clamp(0.42 + 0.30 * g + 0.12 * fine, 0.0, 1.0));
	ROUGHNESS = 0.58;
	SPECULAR = 0.35;
}
"""


const HUD_GRADE_SHADER := """
shader_type canvas_item;
uniform float vignette = 0.34;
uniform float grain = 0.025;
float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}
void fragment() {
	vec2 uv = UV;
	float v = smoothstep(0.36, 0.90, length((uv - 0.5) * vec2(1.02, 1.08)));
	float top = smoothstep(0.16, 0.0, uv.y) * 0.30;
	float bot = smoothstep(0.82, 1.0, uv.y) * 0.46;
	float a = clamp(v * vignette + top + bot, 0.0, 0.86);
	float n = hash21(uv * vec2(1920.0, 1080.0) + floor(TIME * 24.0) * 17.0) - 0.5;
	vec3 col = vec3(0.012, 0.018, 0.024) + vec3(n * grain);
	COLOR = vec4(col, a);
}
"""

const FLAG_SHADER := """
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;
// Waving flag for the base flagpoles. wave_t is fed from _process every frame
// (a plain uniform rather than TIME, which is not reliable in spatial vertex
// shaders on the compatibility renderer). UV.x is the distance from the hoist
// so the pole edge stays pinned.
uniform vec3 color_a : source_color = vec3(0.20, 0.24, 0.16);
uniform vec3 color_b : source_color = vec3(0.72, 0.62, 0.34);
uniform float wave_t = 0.0;
void vertex() {
	float w = UV.x;
	float ph = wave_t * 5.0 + VERTEX.y * 2.2 - w * 5.0;
	VERTEX.y += sin(ph) * 0.18 * w + sin(ph * 2.1 + 1.3) * 0.06 * w;
}
void fragment() {
	float band = step(0.50, fract(UV.y * 1.0 + UV.x * 0.35));
	ALBEDO = mix(color_a, color_b, band * 0.55);
	ROUGHNESS = 0.92;
	SPECULAR = 0.05;
}
"""


const MISSION_TERRAIN_SHADER := """
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;
uniform vec3 rock_dark : source_color = vec3(0.098, 0.094, 0.092);
uniform vec3 rock_light : source_color = vec3(0.300, 0.278, 0.250);
uniform vec3 scree_col : source_color = vec3(0.250, 0.230, 0.196);
uniform vec3 forest_col : source_color = vec3(0.028, 0.050, 0.026);
uniform vec3 scrub_dark : source_color = vec3(0.055, 0.078, 0.040);
uniform vec3 scrub_light : source_color = vec3(0.225, 0.238, 0.115);
uniform vec3 scrub_dry : source_color = vec3(0.330, 0.285, 0.145);
uniform vec3 floor_dark : source_color = vec3(0.105, 0.125, 0.070);
uniform vec3 floor_light : source_color = vec3(0.225, 0.230, 0.125);
uniform vec3 snow : source_color = vec3(0.78, 0.81, 0.87);
uniform float cloud_shadow = 0.18;
varying vec3 wp;
varying float vslope;
varying vec3 wn;
uniform sampler2D grass_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grass_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float tex_on = 0.0;
// Real CC0 photo textures (Poly Haven, 2k) layered over the procedural
// palette as detail = texel / texture mean: the calibrated colours stay, and
// the mips converge to 1.0 (pure procedural) at range, so no visible tiling.
vec3 tri_w(vec3 n) {
	vec3 w = pow(abs(n), vec3(6.0));
	return w / (w.x + w.y + w.z);
}
vec4 tri_s(sampler2D t, vec3 p, vec3 w) {
	return texture(t, p.zy) * w.x + texture(t, p.xz) * w.y + texture(t, p.xy) * w.z;
}
vec3 tri_n(sampler2D t, vec3 p, vec3 n, vec3 w, float s) {
	vec2 ax = (texture(t, p.zy).xy * 2.0 - 1.0) * s;
	vec2 ay = (texture(t, p.xz).xy * 2.0 - 1.0) * s;
	vec2 az = (texture(t, p.xy).xy * 2.0 - 1.0) * s;
	return normalize(n + w.x * vec3(0.0, ax.y, ax.x) + w.y * vec3(ay.x, 0.0, ay.y) + w.z * vec3(az.x, az.y, 0.0));
}
vec3 detail(sampler2D t, vec3 texel) {
	vec3 avg = textureLod(t, vec2(0.5), 12.0).rgb;
	return clamp(texel / max(avg, vec3(0.03)), vec3(0.0), vec3(2.6));
}
float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}
float fbm3(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * vnoise(p);
		p = p * 2.07 + vec2(9.3, 4.7);
		a *= 0.5;
	}
	return v;
}
void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vslope = 1.0 - clamp(NORMAL.y, 0.0, 1.0);
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	vec2 p = wp.xz;
	// Detail fades with view distance so the fine octaves do not shimmer at
	// 500 m; near the player they carry the surface.
	float dist = length(VERTEX);
	float dfar = clamp(1.0 - dist / 420.0, 0.0, 1.0);
	float dnear = clamp(1.0 - dist / 70.0, 0.0, 1.0);
	float big = fbm3(p * 0.014);
	float mid = fbm3(p * 0.13 + 7.0);
	float fine = vnoise(p * 0.85) * 0.62 + vnoise(p * 2.2 + 3.0) * 0.38;
	float grain = vnoise(p * 6.5 + 1.7);
	// Scrub / alpine turf: big patches of green and straw-brown, clumped by
	// the mid and fine octaves instead of one flat tone.
	float dry = smoothstep(0.52, 0.82, big * 0.55 + mid * 0.45);
	vec3 veg = mix(scrub_dark, scrub_light, smoothstep(0.24, 0.78, big * 0.5 + mid * 0.34 + fine * 0.16 * dfar));
	veg = mix(veg, scrub_dry, dry * 0.42);
	veg *= 0.80 + 0.36 * mix(0.5, fine, dfar);
	// Clump shadows (tufts darken the turf between them) and a crisp near-field
	// speckle: the 0.85/m octave alone read as soft blotches at arm's length.
	veg *= 0.74 + 0.44 * smoothstep(0.22, 0.80, vnoise(p * 1.6 + 11.0) * 0.55 + vnoise(p * 0.55 + 5.0) * 0.45);
	veg *= 1.0 + (hash21(floor(p * 14.0)) - 0.5) * 0.30 * dnear;
	veg *= 1.0 + (grain - 0.5) * 0.22 * dnear;
	// Exposed rock with horizontal strata warped by the mid noise.
	// Gullies: a second, vertically stretched noise so the big valley faces
	// read as eroded rock instead of flat sand-coloured sheets.
	float band = fbm3(vec2(wp.y * 0.42 + mid * 2.2, p.x * 0.045 + p.y * 0.02));
	// Domain-warped by its own low-frequency field: the plain stretched noise
	// read as regular corduroy stripes on the big faces.
	float gw = fbm3(p * 0.021 + 17.0);
	float gully = fbm3(vec2(p.x * 0.17 + p.y * 0.12 + gw * 1.45, wp.y * 0.028 + gw * 0.20));
	vec3 rock = mix(rock_dark, rock_light, smoothstep(0.14, 0.86, band * 0.70 + gully * 0.30));
	rock *= 0.60 + 0.70 * smoothstep(0.24, 0.76, gully);
	rock *= 0.82 + 0.36 * fine;
	rock *= 1.0 + (grain - 0.5) * 0.18 * dnear;
	// Rock takes over on steep ground; the edge is broken by noise so grass
	// tongues run down the scree instead of a clean contour line.
	float rk = smoothstep(0.040, 0.155, vslope + (mid - 0.5) * 0.075 + (fine - 0.5) * 0.045);
	// Boulder fields: noise-chosen patches of bare stone even on gentle ground
	// (the rear flank averages 14 deg, so slope alone never reaches the rock
	// threshold there).
	float outc = smoothstep(0.60, 0.78, fbm3(p * 0.045 + 31.0)) * (0.55 + 0.45 * smoothstep(0.15, 0.8, fine));
	vec3 col = mix(veg, rock, max(rk, outc * 0.85));
	// Conifer belt below the treeline: dark green patches where the slope is
	// not bare rock, so the valley walls carry a second tone under the stone.
	float forest = smoothstep(0.50, 0.68, fbm3(p * 0.012 + 83.0)) * (1.0 - smoothstep(60.0, 140.0, wp.y));
	forest *= 1.0 - max(rk, outc * 0.85) * 0.8;
	col = mix(col, forest_col * (0.70 + 0.65 * fine), forest * 0.72);
	// Scree fans on moderate slopes.
	float scree = smoothstep(0.50, 0.74, mid * 0.6 + big * 0.4) * smoothstep(0.03, 0.11, vslope + (fine - 0.5) * 0.03);
	col = mix(col, scree_col * (0.86 + 0.26 * fine), scree * 0.55);
	// Valley floor.
	float low = 1.0 - smoothstep(0.6, 5.0, wp.y);
	vec3 flr = mix(floor_dark, floor_light, smoothstep(0.25, 0.75, mid * 0.62 + fine * 0.38));
	flr *= 0.86 + 0.28 * mix(0.5, fine, dfar);
	col = mix(col, flr, low * 0.9);
	// Snow on the top of the rim only, thinned on steep faces and broken up so
	// rock pokes through the cap edge.
	float cap = smoothstep(140.0, 240.0, wp.y + (big - 0.5) * 70.0);
	cap *= 1.0 - 0.55 * smoothstep(0.25, 0.60, vslope);
	cap *= 0.55 + 0.45 * smoothstep(0.28, 0.70, fine * 0.6 + mid * 0.4);
	col = mix(col, snow * (0.93 + 0.10 * grain), cap * 0.84);
	// Photo detail: turf on the vegetated ground, triplanar rock (6 m tile)
	// on cliffs, outcrops and scree, snow on the rim cap.
	float rkw = max(max(rk, outc * 0.85), scree * 0.55);
	vec3 n0 = normalize(wn);
	vec3 tw = tri_w(n0);
	vec3 rp = wp * 0.16;
	vec3 gdt = detail(grass_a, texture(grass_a, p * 0.35).rgb) * mix(vec3(1.0), detail(grass_a, texture(grass_a, p * 0.07 + 0.3).rgb), 0.45);
	vec3 dt = mix(gdt, detail(rock_a, tri_s(rock_a, rp, tw).rgb), rkw);
	dt = mix(dt, detail(snow_a, texture(snow_a, p * 0.25).rgb), cap * 0.84);
	col *= mix(vec3(1.0), dt, tex_on);
	vec2 ga = texture(grass_n, p * 0.35).xy * 2.0 - 1.0;
	vec2 sa = texture(snow_n, p * 0.25).xy * 2.0 - 1.0;
	vec3 nw = mix(normalize(n0 + vec3(ga.x, 0.0, ga.y) * 0.8), tri_n(rock_n, rp, n0, tw, 1.0), rkw);
	nw = normalize(mix(nw, normalize(n0 + vec3(sa.x, 0.0, sa.y) * 0.6), cap * 0.84));
	NORMAL = normalize((VIEW_MATRIX * vec4(mix(n0, nw, tex_on), 0.0)).xyz);
	// Slow cloud shadows drifting over the valley (same field in the leaf,
	// ground and base shaders so everything darkens together).
	float cs = vnoise(p * 0.0021 + vec2(TIME * 0.004, TIME * 0.0017)) * 0.66 + vnoise(p * 0.0052 + vec2(TIME * 0.006, 0.0)) * 0.34;
	col *= 1.0 - cloud_shadow * smoothstep(0.56, 0.80, cs);
	ALBEDO = col;
	ROUGHNESS = 0.95;
	SPECULAR = 0.05;
}
"""


# Bind a Poly Haven texture set (assets/textures/<set>_albedo/_normal[/_rough].jpg)
# to the <slot>_a/_n/_r samplers of one of the shaders above and switch it on.
static func bind(mat: ShaderMaterial, slot: String, set_name: String, rough: bool = false) -> void:
	mat.set_shader_parameter(slot + "_a", load("res://assets/textures/%s_albedo.jpg" % set_name))
	mat.set_shader_parameter(slot + "_n", load("res://assets/textures/%s_normal.jpg" % set_name))
	if rough:
		mat.set_shader_parameter(slot + "_r", load("res://assets/textures/%s_rough.jpg" % set_name))
	mat.set_shader_parameter("tex_on", 1.0)
