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


# --- Visual pass shaders -----------------------------------------------------
# The range is drawn entirely with primitives, so these three GLES3 shaders
# carry the surface detail that would otherwise need texture files: a procedural
# sky with layered clouds, a mottled grass / mown-lane ground, and wind-swayed
# grass tufts. All are plain Godot shading-language shaders, which is the
# only kind that works through the Web (gl_compatibility) export.
const SKY_SHADER := """
shader_type sky;
uniform vec3 top_color : source_color = vec3(0.10, 0.26, 0.54);
uniform vec3 horizon_color : source_color = vec3(0.72, 0.80, 0.85);
uniform vec3 ground_color : source_color = vec3(0.20, 0.24, 0.18);
uniform vec3 sun_color : source_color = vec3(1.0, 0.88, 0.68);
uniform vec3 cloud_lit : source_color = vec3(0.97, 0.95, 0.90);
uniform vec3 cloud_shade : source_color = vec3(0.48, 0.55, 0.64);
uniform float cloud_cover = 0.44;
uniform float cloud_scale = 0.72;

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
float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		v += a * vnoise(p);
		p = p * 2.03 + vec2(17.1, 9.3);
		a *= 0.5;
	}
	return v;
}
void sky() {
	vec3 dir = normalize(EYEDIR);
	float y = dir.y;
	vec3 col = mix(horizon_color, top_color, pow(clamp(y, 0.0, 1.0), 0.55));
	vec3 sun_dir = normalize(LIGHT0_DIRECTION);
	float sun_dot = max(dot(dir, sun_dir), 0.0);
	col += sun_color * (pow(sun_dot, 900.0) * 8.0 + pow(sun_dot, 24.0) * 0.20 + pow(sun_dot, 4.0) * 0.05);
	if (y > 0.0) {
		vec2 uv = dir.xz / (y + 0.16);
		uv = uv * 0.65 + vec2(TIME * 0.004, TIME * 0.0015);
		float n = fbm(uv * cloud_scale);
		float detail = fbm(uv * cloud_scale * 4.1 + 4.0);
		float c = smoothstep(1.0 - cloud_cover, 1.0 - cloud_cover + 0.17, n + (detail - 0.5) * 0.34);
		vec3 cc = mix(cloud_shade, cloud_lit, clamp(0.30 + (n - 0.5) * 1.8 + detail * 0.42, 0.0, 1.0));
		cc += sun_color * pow(sun_dot, 8.0) * 0.20;
		col = mix(col, cc, c * smoothstep(0.0, 0.16, y) * 0.95);
	} else {
		col = mix(horizon_color, ground_color, clamp(-y * 4.0, 0.0, 1.0));
	}
	col = mix(col, horizon_color, pow(1.0 - clamp(abs(y), 0.0, 1.0), 8.0) * 0.35);
	COLOR = col * (0.94 + 0.10 * LIGHT0_ENERGY * clamp(sun_dot + 0.2, 0.0, 1.0));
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
varying float vh;
varying float vphase;
varying float vdry;

void vertex() {
	vh = clamp(VERTEX.y / 0.44, 0.0, 1.0);
	vec3 origin = MODEL_MATRIX[3].xyz;
	vphase = origin.x * 0.7 + origin.z * 0.9;
	vdry = fract(sin(dot(origin.xz, vec2(12.9898, 78.233))) * 43758.5453);
	float gust = sin(TIME * 1.6 + vphase) + 0.35 * sin(TIME * 3.1 + vphase * 1.7);
	VERTEX.x += gust * 0.035 * vh * vh;
	VERTEX.z += gust * 0.022 * vh * vh;
}
void fragment() {
	vec3 col = mix(root_color, tip_color, smoothstep(0.0, 0.85, vh));
	col = mix(col, dry_color, smoothstep(0.78, 0.99, vdry) * 0.45);
	ALBEDO = col;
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
	ALBEDO = col;
	ROUGHNESS = roughness;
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
	ALBEDO = col;
	ROUGHNESS = 0.94;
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

const TARGET_DISTS := [100.0, 200.0, 300.0, 400.0, 500.0, 600.0, 700.0, 800.0]
# Lateral offsets so nearer silhouettes never sit exactly on a farther target's
# line of sight from the firing point (the old straight lane blocked 200 m at 100 m).
const TARGET_X := {
	100.0: 6.0, 200.0: -6.0, 300.0: 4.0, 400.0: -4.0,
	500.0: 2.5, 600.0: -2.5, 700.0: 5.5, 800.0: -5.5,
}
# 62 deg instead of 75: at 75 the 100 m silhouette was only 10 px tall at
# 720p and the opening frame read as empty grass and sky.
const HIP_FOV := 62.0
const SCOPE_FOV := 6.2
const SCOPE_FOV_TIGHT := 4.2
const BOLT_TIME := 1.15
# 2.0 s gives the magazine drop, off-screen reach, fresh-mag lift and seat
# beat room to read in first person (was 1.0 s, which was too quick to see).
const RELOAD_TIME := 2.0
const BOLT_TRAVEL := 0.108
const BOLT_BASE := Vector3(0.0, -0.085, 0.095)
const VM_BASE := Vector3(0.20, -0.135, -0.55)
const MAG_BASE := Vector3(0.0, -0.168, 0.025)
const MAG_SIZE := 5
const ZERO_STEP := 100.0
const ZERO_MIN := 100.0
const ZERO_MAX := 800.0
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

var wind := Vector3(Wind.BASE_SPEED, 0.0, 0.0)
var _wind_time := 0.0
var zero_range := 200.0
var ammo := MAG_SIZE
var bolt_timer := 0.0
var reload_timer := 0.0
var reload_pending := false
var sway_t := 0.0
var aiming := false
var bullet_cam := true
# Mouse look multiplier from the Settings panel (0.5x/0.75x/1x/1.5x). BASE_SENS
# itself is frozen; this starts at 1.0 so the selftest baseline is unchanged.
var sens_scale := 1.0
var scope_tight := false
var _was_captured := false
var _bolt_sfx_done := false
var sfx_shot: AudioStreamPlayer
var sfx_enemy_shot: AudioStreamPlayer
var sfx_bolt: AudioStreamPlayer
var sfx_reload: AudioStreamPlayer
var sfx_impact_steel: AudioStreamPlayer
var sfx_impact_dirt: AudioStreamPlayer
var sfx_impact_wood: AudioStreamPlayer
var sfx_impact_rock: AudioStreamPlayer
# Start looking a touch to the right so the 100 m lane is in frame on load.
var yaw := -0.0593
var pitch := -0.0045  # start with the 100 m aiming disc, not its head, on the crosshair
var last_report := "RANGE HOT  |  100 to 800 m"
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
	{"dist": 380.0, "x": -16.0, "span": 0.0, "speed": 0.0, "phase": 0.0, "cover": Vector3(-12.5, 0.0, -379.15)},
	{"dist": 455.0, "x": 18.0, "span": 3.6, "speed": 0.30, "phase": 0.4, "cover": Vector3(21.5, 0.0, -454.15)},
	{"dist": 540.0, "x": -26.0, "span": 3.2, "speed": 0.26, "phase": 1.9, "cover": Vector3(-22.5, 0.0, -539.15)},
	{"dist": 625.0, "x": 14.0, "span": 4.0, "speed": 0.34, "phase": 3.1, "cover": Vector3(17.5, 0.0, -624.15)},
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
]
# Mountain map for the mission: the shooter lies on a rock pad at the lip of
# a spur MISSION_PERCH_H above the valley floor and fires down into a walled
# base (|x| <= 175, z -295..-705) that sits on the flat floor at y = 0.
# Downhill fire is NOT compensated in the solver: gravity and drag stay the
# frozen values, so at 380-625 m the 3-5 degree angle of fall only changes
# drop along the line of sight by cos(angle) (under 0.4 %), i.e. a few cm.
const MISSION_PERCH_H := 46.0
const MISSION_ROUNDS := 15
# Blood + near-miss tuning. Through the scope (FOV 6.2, 720 p) 1 m at 455 m is
# ~15 px, so a life-size 5 cm blood drop is under one pixel: the mist sphere
# is drawn 0.30 m (grown 3.2x) and droplets 0.055-0.10 m, the same licence the
# 0.50 m bullet mesh takes. A close pass is a chest-line miss inside
# NEAR_PASS_R; a round striking within NEAR_LAND_R of a soldier's feet is a
# round that landed on them.
const BLOOD_MIST_R := 0.30
const NEAR_PASS_R := 2.5
const NEAR_LAND_R := 8.0
# INFILTRATION. The mission no longer starts on the perch: the player lands at
# the foot of the REAR flank, on the far side of the mountain from the compound
# (x 6, z 140: 10.5 m up the back valley, 140 m from the pad), and climbs the
# back slope to the pad. The rear flank is dead ground: the whole climb sits
# behind the ridge from every tower and window, so there is nothing to detect
# and no searchlights - the walk is the stealth.
# Route (3, 140) -> (1, 60) -> (0, 6) -> pad (0, 0.6): 140 m straight (134 m of
# stake trail to the pad edge), rise 35.5 m,
# max slope 20.4 deg at (2.9, 77) measured on 1 m samples, inside the 45 degree
# floor limit of the character. The back valley floor is 10.5 m at z 140-150
# and the rear rim climbs from z 150 to a 138 m crest at z 300.
# The walk itself: 3.4 m/s walk, 5.4 m/s sprint with SHIFT (the same key is the
# scoped steady hold, so the sprint only applies in the climb phase), arrival
# within 6 m of the pad once the feet are within 4 m of the cliff height.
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
# "climb" = walking up the rear flank from the back valley, "overwatch" = on the
# pad with the rifle. Set by _mission_begin and cleared to overwatch on arrival.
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
var _mission_map_on := false
var _radar_spinner: Node3D
var _rotor_spinner: Node3D
var _patrol_truck: Node3D
# Yard life (2026-12-17): a jeep on the central avenue, one on the front road,
# pulsing obstruction lights and the flag cloths (their wave_t uniform).
var _skip_climb := false
var _jeep_avenue: Node3D
var _jeep_front: Node3D
var _beacons: Array = []
var _flags: Array = []
var _mm: Dictionary = {}

var _mat_plate: StandardMaterial3D
var _mat_metal: StandardMaterial3D
var _mat_wood: StandardMaterial3D


func _ready() -> void:
	# Run after the projectile nodes (default priority 0) so the chase camera
	# reads the bullet's position for this frame instead of guessing it from
	# velocity * delta. At 0.3x slow motion that guess is ~4 m, which put the
	# camera in front of the round and left only a clipped blob at the edge.
	process_priority = 10
	test_mode = "--selftest" in OS.get_cmdline_user_args()
	Engine.time_scale = 1.0
	_setup_input()
	_setup_environment()
	_build_range()
	_build_mission_map()
	_spawn_targets()
	_spawn_player()
	_setup_hud()
	if not test_mode:
		_setup_audio()
		_setup_menu()
	if test_mode:
		bullet_cam = false
		Wind.scale = 1.0
	elif OS.has_feature("web"):
		# Screenshot harness shortcut: ?start=pad drops straight onto the perch
		# so the compound can be inspected without the 140 m climb.
		var q := str(JavaScriptBridge.eval("window.location.search"))
		if "start=pad" in q:
			_skip_climb = true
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


func _add_key(action: String, keycode: int) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	var ev := InputEventKey.new()
	ev.physical_keycode = keycode
	InputMap.action_add_event(action, ev)


func _setup_environment() -> void:
	# Shader sky with layered clouds replaces the flat two-colour procedural
	# gradient. The same sky feeds ambient light and reflections, so the
	# metallic rifle/scope surfaces pick up sky tint instead of going black.
	var env := Environment.new()
	_env = env
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_sh := Shader.new()
	sky_sh.code = SKY_SHADER
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = sky_sh
	sky_mat.set_shader_parameter("top_color", Color(0.095, 0.26, 0.56))
	sky_mat.set_shader_parameter("horizon_color", Color(0.80, 0.83, 0.84))
	sky_mat.set_shader_parameter("ground_color", Color(0.22, 0.24, 0.20))
	sky_mat.set_shader_parameter("sun_color", Color(1.0, 0.86, 0.66))
	sky_mat.set_shader_parameter("cloud_lit", Color(1.0, 0.96, 0.90))
	sky_mat.set_shader_parameter("cloud_shade", Color(0.40, 0.46, 0.60))
	sky_mat.set_shader_parameter("cloud_cover", 0.52)
	sky_mat.set_shader_parameter("cloud_scale", 3.2)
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
	env.fog_density = 0.00024
	env.fog_aerial_perspective = 0.46
	env.fog_sky_affect = 0.20
	# Compatibility/Web ignores some of these, but where glow runs it gives
	# the sun, muzzle flash and markers a soft HDR bloom instead of hard discs.
	env.glow_enabled = true
	env.glow_intensity = 0.30
	env.glow_strength = 0.9
	env.glow_bloom = 0.06
	env.glow_hdr_threshold = 1.05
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


func _plate_box(parent: Node, size: Vector3, pos: Vector3, mat: Material, edge: Material) -> void:
	# A slightly larger dark plate 5 cm behind the steel silhouette acts as a
	# painted border, so the beige target separates from the pale sky even at
	# 800 m where it is only a few pixels wide.
	_box(parent, Vector3(size.x + 0.055, size.y + 0.055, 0.07), Vector3(pos.x, pos.y, pos.z - 0.052), edge)
	_box(parent, size, pos, mat)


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
	var trunk_mat := _mat(Color(0.21, 0.15, 0.095), 0.98)
	var leaf_sh := Shader.new()
	leaf_sh.code = LEAF_SHADER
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
	var stone_mats := [
		_mat(Color(0.30, 0.29, 0.265), 0.94),
		_mat(Color(0.22, 0.215, 0.20), 0.94),
	]

	# Ground uses a world-space shader instead of a flat green colour: large
	# mottled patches, dry golden areas, fine noise, an 8 m mown firing lane
	# with mowing stripes, and a worn dirt footpath down its centre.
	var ground_mesh := PlaneMesh.new()
	ground_mesh.size = Vector2(5000.0, 5000.0)
	var ground_mat := ShaderMaterial.new()
	var ground_sh := Shader.new()
	ground_sh.code = GROUND_SHADER
	ground_mat.shader = ground_sh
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
	for i in 108:
		var side := -1.0 if (i % 2 == 0) else 1.0
		var tx := side * rng.randf_range(22.0, 165.0)
		var tz := -rng.randf_range(20.0, 980.0)
		var kind := 0 if (i % 5 != 0) else 1
		_add_tree(rw, kind, Vector3(tx, 0.0, tz), rng.randf_range(1.0, 1.85), trunk_mat, leaf_mats, rng)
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
		_add_rock(rw, Vector3(rx, size.y * 0.32, rz), size, stone_mats[i % 2], rng.randf() * TAU)

	# Two layered ridge lines around the horizon. Fog and distance turn the far
	# one blue-grey; the near one stays dark green, replacing the old pyramids.
	var ridge_near := _mat(Color(0.16, 0.215, 0.165), 1.0)
	ridge_near.cull_mode = BaseMaterial3D.CULL_DISABLED
	ridge_near.rim_enabled = false
	var ridge_far := _mat(Color(0.32, 0.40, 0.455), 1.0)
	ridge_far.cull_mode = BaseMaterial3D.CULL_DISABLED
	ridge_far.rim_enabled = false
	_build_ridge(rw, 1080.0, 1320.0, 1580.0, 52.0, 72.0, 1.7, ridge_near)
	_build_ridge(rw, 1600.0, 1950.0, 2400.0, 115.0, 120.0, 4.3, ridge_far)

	# Grass tufts around the deck and down the lane shoulders.
	if not test_mode:
		var grass_mat := ShaderMaterial.new()
		var grass_sh := Shader.new()
		grass_sh.code = GRASS_SHADER
		grass_mat.shader = grass_sh
		_build_grass_tufts(grass_mat)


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
	var n := 128
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	if broad:
		for k in 56:
			var cx := rng.randf_range(9.0, 119.0)
			var cy := rng.randf_range(9.0, 119.0)
			var rx := rng.randf_range(7.5, 16.0)
			var ry := rx * rng.randf_range(0.42, 0.64)
			var g := rng.randf_range(0.28, 0.54)
			_draw_ellipse(img, cx, cy, rx, ry, rng.randf() * PI, Color(g * 0.74, g, g * 0.50, 1.0))
	else:
		# Fir spray: brown stem along +x, needles swept forward from it.
		_draw_ellipse(img, 64.0, 64.0, 56.0, 2.4, 0.0, Color(0.24, 0.18, 0.11, 1.0))
		for k in 150:
			var t := rng.randf_range(0.03, 0.80)
			var sx := 6.0 + t * 114.0
			var sy := 64.0 + rng.randf_range(-1.5, 1.5)
			var side := 1.0 if rng.randf() < 0.5 else -1.0
			var a := side * rng.randf_range(0.60, 1.05) + rng.randf_range(-0.12, 0.12)
			var ln := rng.randf_range(13.0, 21.0) * (1.0 - 0.35 * t)
			var g := rng.randf_range(0.26, 0.47)
			_draw_ellipse(img, sx + cos(a) * ln * 0.5, sy + sin(a) * ln * 0.5, ln * 0.5, 1.6, a, Color(g * 0.70, g, g * 0.48, 1.0))
	var tex := ImageTexture.create_from_image(img)
	_leaf_card_tex[key] = tex
	return tex


func _leaf_card_mat(leaf_mat: Material, variant: int, broad: bool) -> StandardMaterial3D:
	var key := "%d:%d:%s" % [leaf_mat.get_instance_id(), variant, str(broad)]
	if _leaf_card_mats.has(key):
		return _leaf_card_mats[key]
	var d: Color = leaf_mat.get_shader_parameter("leaf_dark")
	var l: Color = leaf_mat.get_shader_parameter("leaf_light")
	var base := Color((d.r + l.r) * 0.5, (d.g + l.g) * 0.5, (d.b + l.b) * 0.5) * 3.4
	if variant == 1:
		base = Color(base.r * 1.20, base.g * 1.02, base.b * 0.82)
	elif variant == 2:
		base = Color(base.r * 0.84, base.g * 1.04, base.b * 1.04)
	var m := StandardMaterial3D.new()
	m.albedo_texture = _leaf_card_texture(broad)
	m.albedo_color = base
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	m.alpha_scissor_threshold = 0.45
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.vertex_color_use_as_albedo = true
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	m.roughness = 0.95
	m.backlight_enabled = true
	m.backlight = Color(0.18, 0.24, 0.09)
	_leaf_card_mats[key] = m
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
	else:
		# Broadleaf: 26 tilted leaf cards on a shell outside the clump spheres
		# (clumps reach ~3.0 m from the trunk, so the shell sits at 2.6 m).
		for j in 34:
			var a2 := rng.randf() * TAU
			var up := rng.randf_range(-0.72, 0.86)
			var dirv := Vector3(cos(a2), up, sin(a2)).normalized()
			var c := Vector3(dirv.x * 2.45, 4.90 + dirv.y * 2.05, dirv.z * 2.20) + Vector3(rng.randf_range(-0.25, 0.25), rng.randf_range(-0.25, 0.25), rng.randf_range(-0.25, 0.25))
			var nrm := (dirv + Vector3(rng.randf_range(-0.25, 0.25), rng.randf_range(0.05, 0.30), rng.randf_range(-0.25, 0.25))).normalized()
			var sz := rng.randf_range(0.85, 1.25)
			var bright := clampf(0.50 + 0.50 * clampf(dirv.y * 0.7 + 0.55, 0.0, 1.0) + rng.randf_range(-0.08, 0.08), 0.4, 1.0)
			_card_quad(st, c, nrm, Vector3.UP, sz * 0.72, sz * 0.72, Color(bright, bright, bright, 1.0))
	return st.commit()


func _add_tree(parent: Node, kind: int, pos: Vector3, scale_f: float, trunk_mat: Material, leaf_mats: Array, rng: RandomNumberGenerator) -> void:
	var root := Node3D.new()
	root.position = pos
	root.scale = Vector3.ONE * scale_f
	root.rotation.y = rng.randf() * TAU
	parent.add_child(root)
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


func _add_rock(parent: Node, pos: Vector3, size: Vector3, mat: Material, yaw: float) -> void:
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


func _make_tuft_mesh(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var up := Vector3.UP
	for b in 14:
		var ang := TAU * float(b) / 14.0 + rng.randf_range(-0.35, 0.35)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var side := Vector3(-sin(ang), 0.0, cos(ang))
		var h := rng.randf_range(0.15, 0.30)
		var lean := rng.randf_range(-0.14, 0.14)
		var w0 := rng.randf_range(0.032, 0.058)
		var base := dir * 0.045
		var mid := Vector3(0.0, h * 0.55, 0.0) + dir * (0.045 + lean * 0.5)
		var tip := Vector3(0.0, h, 0.0) + dir * (0.045 + lean)
		var bl := base - side * w0 * 0.5
		var br := base + side * w0 * 0.5
		var ml := mid - side * w0 * 0.34
		var mr := mid + side * w0 * 0.34
		for tri in [[bl, br, mr], [bl, mr, ml], [ml, mr, tip]]:
			for v in tri:
				st.set_normal(up)
				st.add_vertex(v)
	return st.commit()


func _build_grass_tufts(grass_mat: Material) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 881107
	var mesh := _make_tuft_mesh(rng)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	var count := 10800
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
	// Slow cloud shadows drifting over the valley (same field in the leaf,
	// ground and base shaders so everything darkens together).
	float cs = vnoise(p * 0.0021 + vec2(TIME * 0.004, TIME * 0.0017)) * 0.66 + vnoise(p * 0.0052 + vec2(TIME * 0.006, 0.0)) * 0.34;
	col *= 1.0 - cloud_shadow * smoothstep(0.56, 0.80, cs);
	ALBEDO = col;
	ROUGHNESS = 0.95;
	SPECULAR = 0.05;
}
"""


func _mission_height(x: float, z: float) -> float:
	# Analytic terrain for the mission map. The shooter stands on a rock pad at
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


func _build_mission_terrain(parent: Node3D) -> void:
	# 12 m grid, 83 x 126 vertices (x -492..492, z -1020..480, extended south to
	# carry the back valley and the rear rim; 12 m is the
	# coarsest cell that still gives a clean cliff lip at the perch pad and a
	# dead-flat floor (vertices at z = -300, -312 ... are all y = 0 between the
	# walls). Per-vertex normals come from the analytic gradient.
	var x0 := -492.0
	var z0 := -1020.0
	var step := 12.0
	var nx := 83
	var nz := 126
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
			var y := _mission_height(x, z)
			verts[j * nx + i] = Vector3(x, y, z)
			var e := 3.0
			var hx := _mission_height(x + e, z) - _mission_height(x - e, z)
			var hz := _mission_height(x, z + e) - _mission_height(x, z - e)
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
	tsh.code = MISSION_TERRAIN_SHADER
	var tmat := ShaderMaterial.new()
	tmat.shader = tsh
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
	wsh.code = WEATHER_SHADER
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
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	_base_box(root, Vector3(30.0, 4.0, 8.0), Vector3(0.0, 2.0, 0.0), _mm["wall"], true, "wood")
	_base_prism(root, 8.2, 1.9, 30.3, Vector3(0.0, 4.95, 0.0), roof)
	for i in 5:
		_box(root, Vector3(1.7, 1.2, 0.12), Vector3(-12.0 + float(i) * 6.0, 2.7, 4.03), _mm["glass"])
	_box(root, Vector3(1.1, 2.1, 0.14), Vector3(0.0, 1.05, 4.03), _mm["olive_dk"])
	_box(root, Vector3(3.2, 0.25, 1.6), Vector3(0.0, 0.12, 4.9), _mm["concrete"])


func _base_hangar(r: Node3D, pos: Vector3, roof: Material) -> void:
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	_base_box(root, Vector3(36.0, 8.0, 24.0), Vector3(0.0, 4.0, 0.0), _mm["concrete"], true, "rock")
	_base_prism(root, 24.0, 4.6, 36.4, Vector3(0.0, 10.3, 0.0), roof)
	# Dark hangar mouth with a yellow hazard frame on the face toward the shooter.
	_box(root, Vector3(24.0, 6.2, 0.2), Vector3(0.0, 3.2, 12.05), _mm["glass"])
	_box(root, Vector3(28.0, 0.4, 0.36), Vector3(0.0, 6.55, 12.15), _mm["hazard"])
	for sx in [-13.6, 13.6]:
		_box(root, Vector3(0.4, 6.6, 0.36), Vector3(sx, 3.3, 12.15), _mm["hazard"])


func _base_tower(r: Node3D, pos: Vector3) -> void:
	var root := Node3D.new()
	root.position = pos
	r.add_child(root)
	for lx in [-1.5, 1.5]:
		for lz in [-1.5, 1.5]:
			_cyl(root, 0.16, 7.4, Vector3(lx, 3.7, lz), Vector3.ZERO, _mm["olive_dk"])
	for lv in 2:
		_limb(root, Vector3(-1.5, 1.0 + lv * 2.8, 1.5), Vector3(1.5, 3.2 + lv * 2.8, 1.5), 0.07, 0.07, _mm["olive_dk"])
	_box(root, Vector3(4.2, 0.28, 4.2), Vector3(0.0, 7.5, 0.0), _mm["concrete_dk"])
	_cyl(root, 2.0, 2.2, Vector3(0.0, 8.8, 0.0), Vector3.ZERO, _mm["olive"])
	_cyl(root, 2.4, 0.35, Vector3(0.0, 10.05, 0.0), Vector3.ZERO, _mm["olive_dk"])
	_box(root, Vector3(2.6, 0.9, 0.14), Vector3(0.0, 9.05, 1.95), _mm["glass"])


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

	# Checkpoint across the avenue at z = -408: bollards, a striped boom and a
	# sign board - a fixed reference on the road the jeep drives through.
	_cyl(r, 0.34, 1.05, Vector3(-5.3, 0.52, -408.0), Vector3.ZERO, _mm["concrete_dk"])
	_cyl(r, 0.34, 1.05, Vector3(5.3, 0.52, -408.0), Vector3.ZERO, _mm["concrete_dk"])
	_box(r, Vector3(9.6, 0.15, 0.15), Vector3(0.0, 1.02, -408.0), _mm["hazard"])
	_box(r, Vector3(1.5, 0.55, 0.08), Vector3(0.0, 1.75, -408.0), _mm["white"], Vector3(0.0, 0.0, 0.0))
	_cyl(r, 0.07, 2.1, Vector3(0.0, 1.05, -408.0), Vector3.ZERO, _mm["metal"])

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
	fsh.code = FLAG_SHADER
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
	var trunk_mat := _mat(Color(0.20, 0.145, 0.09), 0.98)
	var leaf_sh := Shader.new()
	leaf_sh.code = LEAF_SHADER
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
	rsh.code = ROCK_SHADER
	var stone := []
	for pair in [[Color(0.150, 0.140, 0.128), Color(0.360, 0.335, 0.295)], [Color(0.110, 0.105, 0.098), Color(0.285, 0.265, 0.235)]]:
		var rsm := ShaderMaterial.new()
		rsm.shader = rsh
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
		_add_tree(r, kind, Vector3(tx, _mission_height(tx, tz), tz), rng.randf_range(1.0, 2.1), trunk_mat, leaf_mats, rng)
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
		_add_tree(r, 0, Vector3(cx, _mission_height(cx, cz), cz), rng.randf_range(0.60, 1.25), trunk_mat, leaf_mats, rng)
	# Conifers climbing the valley walls, under the shader's forest belt (the
	# shader stops painting forest above ~140 m, so nothing stands on the snow).
	for i in 90:
		var fx := rng.randf_range(248.0, 420.0) * (-1.0 if (i % 2 == 0) else 1.0)
		var fz := rng.randf_range(-760.0, 110.0)
		var fy := _mission_height(fx, fz)
		if fy > 128.0 or fy < 2.0:
			continue
		_add_tree(r, 0, Vector3(fx, fy, fz), rng.randf_range(1.5, 2.6), trunk_mat, leaf_mats, rng)
	for i in 30:
		var gx2 := rng.randf_range(-250.0, 250.0)
		var gz2 := rng.randf_range(-970.0, -840.0)
		var gy2 := _mission_height(gx2, gz2)
		if gy2 > 128.0:
			continue
		_add_tree(r, 0, Vector3(gx2, gy2, gz2), rng.randf_range(1.5, 2.6), trunk_mat, leaf_mats, rng)
	# Boulders on the cliff and spur shoulders: never within 9 m of the lane,
	# so they cannot sit in the 6-degree cone of fire from the perch.
	for i in 34:
		var bx := rng.randf_range(9.0, 46.0) * (-1.0 if (i % 2 == 0) else 1.0)
		var bz := rng.randf_range(-120.0, 4.0)
		var sz := Vector3(rng.randf_range(1.0, 3.2), rng.randf_range(0.8, 2.4), rng.randf_range(1.0, 3.2))
		_add_rock(r, Vector3(bx, _mission_height(bx, bz) + sz.y * 0.25, bz), sz, stone[i % 2], rng.randf() * TAU)
	# A few boulders on the valley floor outside the wall.
	for i in 30:
		var gx := rng.randf_range(-240.0, 240.0)
		var gz := rng.randf_range(-790.0, -180.0)
		if absf(gx) < 190.0 and gz < -285.0 and gz > -715.0:
			continue
		if gz > -300.0 and absf(gx) < 80.0:
			continue
		var gs := Vector3(rng.randf_range(1.2, 3.6), rng.randf_range(0.7, 2.0), rng.randf_range(1.2, 3.6))
		_add_rock(r, Vector3(gx, gs.y * 0.3, gz), gs, stone[(i + 1) % 2], rng.randf() * TAU)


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
	gsh.code = GRASS_SHADER
	var gmat := ShaderMaterial.new()
	gmat.shader = gsh
	gmat.set_shader_parameter("root_color", Color(0.060, 0.078, 0.036))
	gmat.set_shader_parameter("tip_color", Color(0.240, 0.255, 0.125))
	gmat.set_shader_parameter("dry_color", Color(0.350, 0.295, 0.155))
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	var count := 11000
	mm.instance_count = count
	for i in count:
		var x := 0.0
		var z := 0.0
		if i < 8000:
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


func _climb_tick(delta: float) -> void:
	# One pass per frame while mission_phase == "climb": run the clock and test
	# for the pad. The rear flank is dead ground (the whole climb sits behind
	# the ridge from the compound), so there is no meter here - the walk is the
	# stealth, and the only thing that ends it is reaching the pad.
	mission_climb_time += delta
	if Vector2(player.position.x, player.position.z).distance_to(Vector2(0.0, 0.6)) <= CLIMB_ARRIVE_R and player.position.y > MISSION_PERCH_H - 4.0:
		_climb_arrived()


func _climb_arrived() -> void:
	mission_phase = "overwatch"
	# The arrival circle reaches 6 m out while the pad clamp only allows
	# x -4.5..4.5, z -0.9..3.2, so place the player on the pad here instead of
	# letting the clamp jolt them in on the next physics frame.
	player.position = Vector3(clampf(player.position.x, -4.5, 4.5), _mission_height(0.0, 0.6) + 0.25, clampf(player.position.z, -0.9, 3.2))
	player.velocity = Vector3.ZERO
	# Snap the view downrange: the player has just taken the position.
	yaw = 0.0
	pitch = -0.10
	last_report = "IN POSITION  |  CLIMB %d:%02d  |  OVERWATCH BEGINS  |  %d ROUNDS" % [int(mission_climb_time) / 60, int(mission_climb_time) % 60, ammo + mission_reserve]
	_update_hud()


func _set_mission_map(on: bool) -> void:
	# One switch swaps the flat range for the mountain map: visibility, the
	# range ground collider (its 5000 m plane sits at y = 0 under the whole
	# valley and would swallow every downhill shot), the base colliders, and
	# the player's feet. The terrain has to exist first (built at _ready).
	if range_root == null or base_root == null or _mission_map_on == on:
		return
	_mission_map_on = on
	# The valley needs real aerial perspective to layer the ridges (a ridge at
	# 1500 m is ~40% haze); the flat range keeps the thin 0.00024 haze so the
	# 800 m boards stay crisp.
	if _env != null:
		_env.fog_density = 0.00034 if on else 0.00024
	range_root.visible = not on
	base_root.visible = on
	if _range_ground_body != null:
		_range_ground_body.collision_layer = 0 if on else 1
	for b in _base_solids:
		if is_instance_valid(b):
			b.collision_layer = 1 if on else 0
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
	var plate := _mat_plate
	var metal := _mat_metal

	# The base plate stays upright; post and silhouette tip from the pivot.
	_box(t, Vector3(0.95, 0.08, 0.55), Vector3(0.0, 0.04, 0.0), metal)
	bodies.append(_add_target_collider(t, t, Vector3(0.95, 0.08, 0.55), Vector3(0.0, 0.04, 0.0), dist, "LEGS"))
	_box(pivot, Vector3(0.08, 0.86, 0.08), Vector3(0.0, 0.48, 0.0), metal)
	var edge := _mat(Color(0.07, 0.075, 0.08), 0.68, 0.35)
	_plate_box(pivot, Vector3(0.20, 0.84, 0.11), Vector3(-0.16, 0.50, 0.02), plate, edge)
	_plate_box(pivot, Vector3(0.20, 0.84, 0.11), Vector3(0.16, 0.50, 0.02), plate, edge)
	_plate_box(pivot, Vector3(0.64, 0.70, 0.12), Vector3(0.0, 1.24, 0.02), plate, edge)
	_plate_box(pivot, Vector3(0.80, 0.20, 0.12), Vector3(0.0, 1.48, 0.02), plate, edge)
	_plate_box(pivot, Vector3(0.14, 0.52, 0.12), Vector3(-0.44, 1.22, 0.02), plate, edge)
	_plate_box(pivot, Vector3(0.14, 0.52, 0.12), Vector3(0.44, 1.22, 0.02), plate, edge)
	_plate_box(pivot, Vector3(0.27, 0.30, 0.12), Vector3(0.0, 1.71, 0.02), plate, edge)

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
	for layer in layers:
		var ring := CylinderMesh.new()
		var rr: float = layer[0]
		var th: float = layer[1]
		var zz: float = layer[2]
		ring.top_radius = rr
		ring.bottom_radius = rr
		ring.height = th
		ring.radial_segments = 28
		var rm := MeshInstance3D.new()
		rm.mesh = ring
		rm.material_override = layer[3]
		rm.rotation_degrees = Vector3(90.0, 0.0, 0.0)
		rm.position = Vector3(0.0, TARGET_Y, zz)
		pivot.add_child(rm)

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
	cam.fov = HIP_FOV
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
	wood_sh.code = WOOD_SHADER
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
	# Left palm under the fore-end, fingers curled up its camera-side face.
	_ball(viewmodel, 0.060, Vector3(-0.010, -0.176, -0.475), glove_mat, Vector3(0.95, 0.70, 1.12))
	for i in 4:
		var lf := _ball(viewmodel, 0.0155, Vector3(-0.051, -0.108, -0.535 + float(i) * 0.037), glove_mat, Vector3(0.95, 2.5, 0.95))
		lf.rotation_degrees = Vector3(4.0, 0.0, -5.0 + float(i) * 2.0)
	_limb(viewmodel, Vector3(-0.012, -0.200, -0.405), Vector3(-0.420, -1.000, 0.020), 0.088, 0.135, sleeve_mat)
	_limb(viewmodel, Vector3(-0.018, -0.215, -0.385), Vector3(-0.055, -0.285, -0.330), 0.096, 0.104, cuff_mat)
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
	sens_scale = menu.sens_scale()


func _on_menu_setting_changed(_key: String, _value) -> void:
	_apply_menu_settings()
	_update_hud()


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
	last_report = "RANGE HOT  |  100 to 800 m"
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
	# Every attempt (first run and RETRY alike) starts at the foot of the REAR
	# flank, on the far side of the mountain from the compound, not on the pad:
	# the player climbs 140 m up the back slope (y 10.5 -> 46.2, max slope
	# 20.4 deg). Forward is (-sin yaw, 0, -cos yaw), so yaw 0 looks straight up
	# the slope toward the pad; pitch 0.18 lifts the view onto the climb.
	mission_phase = "climb"
	mission_climb_time = 0.0
	if cam != null:
		cam.position.y = 1.66
	if player != null:
		player.position = Vector3(CLIMB_START.x, _mission_height(CLIMB_START.x, CLIMB_START.z) + 0.25, CLIMB_START.z)
		player.velocity = Vector3.ZERO
		yaw = 0.0
		pitch = 0.18
	if _skip_climb:
		mission_phase = "overwatch"
		player.position = Vector3(2.0, _mission_height(0.0, 0.6) + 0.25, 3.2)
		player.velocity = Vector3.ZERO
		yaw = 0.0
		pitch = -0.10
	mission_reserve = MISSION_ROUNDS - MAG_SIZE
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
		add_child(en)
		en.position = Vector3(float(cfg["x"]), 0.0, -float(cfg["dist"]))
		mission_enemies.append(en)
	last_report = "INFILTRATION  |  CLIMB THE REAR FLANK TO THE PERCH  |  %d m" % int(round(Vector2(player.position.x, player.position.z).distance_to(Vector2(0.0, 0.6))))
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
	var res: Dictionary = en.hit(zone)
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
	# Everyone still standing has heard the shot: crouch, quicken, break for
	# the wall. A wounded survivor goes to ground behind its own wall too.
	if not killed:
		en.go_cover()
	for other in mission_enemies:
		if is_instance_valid(other) and other != en and not other.down:
			other.alert(5.0)
			other.go_cover()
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
			"OVERWATCH  //  KESTREL VALLEY  //  380-625 m",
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
		if mission_phase == "climb":
			_climb_tick(delta)
		for en in mission_enemies:
			if is_instance_valid(en):
				en.tick(delta, _time)
				# A hostile in cover raises its head to fire: the muzzle flash
				# goes off here, the report and the round's dust arrive later.
				if en.shoot_now and not bool(en.down):
					en.shoot_now = false
					_enemy_shot(en)
		if _mission_wait > 0.0:
			_mission_wait = maxf(0.0, _mission_wait - delta)
			if _mission_wait <= 0.0:
				_mission_finish(true)
		elif not _mission_done and ammo <= 0 and mission_reserve <= 0 and bolt_timer <= 0.0 and reload_timer <= 0.0 and active_bullet == null:
			_mission_finish(false)
	# Hold the hit-confirm ticks until the reticle is back on screen: with
	# bullet follow on, the strike happens under the chase camera, and a flash
	# that decayed during the 1.1 s hold would never be seen.
	if hud != null and hud.reticle != null and hud.reticle.hit_t > 0.0 and hud.reticle.visible:
		hud.reticle.hit_t = maxf(0.0, hud.reticle.hit_t - delta)
	var keep_fx: Array = []
	for fx in impact_fx:
		var node: MeshInstance3D = fx["node"]
		if not is_instance_valid(node):
			continue
		var age: float = float(fx["age"]) + delta
		fx["age"] = age
		var life: float = float(fx["life"])
		if age >= life:
			node.queue_free()
			continue
		var k: float = age / life
		var vel: Vector3 = fx["vel"]
		if bool(fx["grav"]):
			vel.y -= 9.8 * float(fx["gs"]) * delta
			vel *= maxf(0.0, 1.0 - 1.7 * delta)
		fx["vel"] = vel
		node.position += vel * delta
		node.scale = Vector3.ONE * lerpf(1.0, float(fx["grow"]), k)
		var mat: StandardMaterial3D = fx["mat"]
		var col := mat.albedo_color
		col.a = lerpf(float(fx["alpha"]), 0.0, k * k)
		mat.albedo_color = col
		keep_fx.append(fx)
	impact_fx = keep_fx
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
		if not test_mode and sfx_bolt != null and not _bolt_sfx_done and bolt_timer <= BOLT_TIME - 0.02:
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
			ammo = MAG_SIZE
			last_report = "RELOADED  |  %d rounds" % MAG_SIZE
			# If the player is still holding RMB, bring the optic back up.
			if not test_mode and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
				aiming = true
			_update_hud()
	# Tip a struck target away from the shooter over 0.42 s. Only the pivot
	# (silhouette + hit boxes) tips; the berm and base stay put.
	for t in targets:
		if t.has_meta("fall_t"):
			var piv = t.get_meta("pivot", null)
			if piv != null and is_instance_valid(piv) and piv.rotation.x > -1.45:
				var ft: float = float(t.get_meta("fall_t")) + delta
				t.set_meta("fall_t", ft)
				var f: float = clampf(ft / 0.42, 0.0, 1.0)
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
			# so aiming through the 6.2-degree scope is not a twitch reflex.
			var ks := 1.1 * (cam.fov / HIP_FOV)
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
		var want := (SCOPE_FOV_TIGHT if scope_tight else SCOPE_FOV) if aiming else HIP_FOV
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
		viewmodel.visible = not scoped and not in_bullet_cam
		hud.reticle.visible = not in_bullet_cam
		if not test_mode:
			if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				hud.prompt_label.visible = not scoped and not in_bullet_cam
				hud.prompt_label.text = "HOLD RMB TO SCOPE  ·  LMB TO FIRE  ·  SHIFT STEADY"
				if mission_active and mission_phase == "climb":
					hud.prompt_label.text = "WASD CLIMB THE REAR FLANK  ·  SHIFT RUN  ·  FOLLOW THE YELLOW STAKES"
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
	# Sprint on the climb: SHIFT is the scoped "steady" hold in overwatch, so
	# the boost is limited to the walk up to the perch.
	if mission_active and mission_phase == "climb":
		speed = CLIMB_WALK
		if Input.is_physical_key_pressed(KEY_SHIFT):
			speed = CLIMB_RUN
	v.x = wish.x * speed
	v.z = wish.z * speed
	if player.is_on_floor():
		v.y = 0.0
	else:
		v.y -= 9.81 * delta
	player.velocity = v
	player.move_and_slide()
	if mission_active and _mission_map_on and mission_phase != "climb":
		# The perch is a 9 m-wide rock pad; clamp to the pad and snap back up
		# if the capsule ever drops below it (no falling down the mountain).
		player.position.x = clampf(player.position.x, -4.5, 4.5)
		player.position.z = clampf(player.position.z, -0.9, 3.2)
		if player.position.y < MISSION_PERCH_H - 2.0:
			player.position = Vector3(0.0, _mission_height(0.0, 0.6) + 0.25, 0.6)
			player.velocity = Vector3.ZERO


func _unhandled_input(event: InputEvent) -> void:
	if test_mode:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var sens := BASE_SENS * sens_scale * (cam.fov / HIP_FOV)
		yaw -= event.relative.x * sens
		pitch -= event.relative.y * sens
		pitch = clamp(pitch, -1.35, 1.35)
		# Do not write the rotations here: _process re-applies them with sway,
		# and writing the bare yaw/pitch erased sway on any frame with mouse input.
	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
				Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
			else:
				fire()
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			aiming = event.pressed
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			adjust_zero(1)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			adjust_zero(-1)
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_ESCAPE:
			# Esc is also the browser's pointer-lock exit; if the browser eats
			# the key, losing capture in _process opens the same pause card.
			open_pause()
		elif event.physical_keycode == KEY_B:
			toggle_bullet_cam()
		elif event.physical_keycode == KEY_R:
			reload()
		elif event.physical_keycode == KEY_T:
			if mission_active:
				reset_range(false)
				_mission_begin()
			else:
				reset_range(true)
		elif event.physical_keycode == KEY_Q:
			scope_tight = false
			last_report = "SCOPE ZOOM  |  WIDE (6.2 deg)"
			_update_hud()
		elif event.physical_keycode == KEY_E:
			scope_tight = true
			last_report = "SCOPE ZOOM  |  TIGHT (4.2 deg)"
			_update_hud()
		elif event.physical_keycode == KEY_SPACE:
			fire()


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


func _zero_angle(range_m: float) -> float:
	if not zero_cache.has(range_m):
		zero_cache[range_m] = Ballistics.zero_angle(Ballistics.MUZZLE_SPEED, range_m)
	return zero_cache[range_m]


func adjust_zero(step: int) -> void:
	zero_range = clampf(zero_range + ZERO_STEP * step, ZERO_MIN, ZERO_MAX)
	last_report = "ZERO SET  |  %d m" % int(zero_range)
	_update_hud()


func fire() -> void:
	# No firing position until the player has walked up to the pad.
	if mission_active and mission_phase == "climb":
		last_report = "CLIMBING  |  NO FIRING POSITION YET"
		_update_hud()
		return
	if bolt_timer > 0.0 or reload_timer > 0.0:
		return
	if ammo <= 0:
		last_report = "EMPTY  |  press R to reload"
		_update_hud()
		return
	ammo -= 1
	bolt_timer = BOLT_TIME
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
	if not test_mode:
		if sfx_shot != null:
			sfx_shot.play()
		_bolt_sfx_done = false
		if flash_root != null:
			flash_root.rotation.z = randf_range(0.0, TAU)
			flash_root.scale = Vector3.ONE * randf_range(0.88, 1.15)
			flash_root.visible = true
	var fwd := -cam.global_transform.basis.z
	var up := cam.global_transform.basis.y
	var ang := _zero_angle(zero_range)
	var dir := (fwd * cos(ang) + up * sin(ang)).normalized()
	var origin := cam.global_position + fwd * 0.05
	if not test_mode and not aiming and viewmodel != null:
		# Muzzle smoke in the world when firing from the shoulder (the scope
		# view has no visible muzzle).
		var mz: Vector3 = viewmodel.global_transform * Vector3(0.0, -0.082, -1.20)
		var right := cam.global_transform.basis.x
		_fx_ball(mz, 0.022, Color(0.68, 0.66, 0.62), 0.26, 3.6, 0.22, fwd * 1.4 + up * 0.35 + right * randf_range(-0.25, 0.25), false, 0.0, 0.0)
		_fx_ball(mz + fwd * 0.06, 0.016, Color(0.56, 0.55, 0.53), 0.20, 3.0, 0.16, fwd * 2.0 + up * 0.22, false, 0.0, 0.0)
	var b := BulletScript.new()
	add_child(b)
	# Snapshot the wind clock at firing; test_mode keeps the fixed-wind path.
	b.setup(origin, dir, Ballistics.MUZZLE_SPEED, wind, -1.0 if test_mode else _wind_time)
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
	if bullet_cam:
		Engine.time_scale = SLOWMO_SCALE
		bullet_cam_hold_until = 0
		# Delay the cut so the first-person flash and kick are visible; the
		# switch happens in _process after 190 ms.
		_bullet_cam_delay_until = Time.get_ticks_msec() + 190
	last_report = "ROUND AWAY  |  ZERO %d m  |  WIND %.1f m/s" % [int(zero_range), wind.length()]
	_update_hud()


func reload() -> void:
	if ammo >= MAG_SIZE or reload_timer > 0.0:
		return
	if mission_active:
		if mission_reserve <= 0:
			last_report = "NO SPARE AMMO  |  %d ROUNDS LEFT" % ammo
			_update_hud()
			return
		# Only the rounds actually needed are drawn from the reserve.
		_reload_take = mini(mission_reserve, MAG_SIZE - ammo)
	reload_pending = true
	reload_timer = RELOAD_TIME
	bolt_timer = max(bolt_timer, RELOAD_TIME)
	_bolt_sfx_done = true
	_bolt_wait_cam = false
	_eject_done = true
	# Lower the optic for the swap so the magazine animation is actually seen.
	# If RMB is still down when the swap finishes, _process re-scopes.
	aiming = false
	if not test_mode and sfx_reload != null:
		sfx_reload.pitch_scale = 0.96 + randf() * 0.08
		sfx_reload.play()
	last_report = "RELOADING  |  %d rounds" % MAG_SIZE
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
	if _flash_t > 0.0:
		_flash_t = maxf(0.0, _flash_t - delta)
	var fk: float = clampf(_flash_t / 0.06, 0.0, 1.0)
	if flash_root != null:
		flash_root.visible = fk > 0.0
		if fk > 0.0:
			flash_root.scale = flash_root.scale.lerp(Vector3.ONE * (0.80 + 0.35 * fk), 0.5)
	if flash_light != null:
		flash_light.light_energy = 3.2 * fk * fk
	var kick := _recoil_kick()
	# Rifle kick: back, up and muzzle rise, applied on top of the base pose.
	var vm_pos := VM_BASE + Vector3(0.0, 0.011 * kick, 0.058 * kick)
	var vm_rot := Vector3(deg_to_rad(2.4) * kick, 0.0, deg_to_rad(-1.25) * kick)
	var hand_pos := Vector3(-0.004, -0.214, 0.250)
	var hand_rot := Vector3.ZERO
	var bolt_lift := 0.0
	var bolt_pull := 0.0
	if reload_timer > 0.0:
		var ru: float = clampf(1.0 - reload_timer / RELOAD_TIME, 0.0, 1.0)
		# Mag drop / off-screen beat / fresh mag up / seat / hand back to grip.
		var drop := _sstep((ru - 0.09) / 0.20)
		var rise := _sstep((ru - 0.48) / 0.20)
		var carried := drop * (1.0 - rise)
		var seat := _sstep((ru - 0.70) / 0.045) * (1.0 - _sstep((ru - 0.745) / 0.055))
		# 0.48 local dropped the magazine 24 cm below the well, clear off the
		# bottom edge where the whole swap happened unseen; 0.16 keeps the drop
		# and the fresh magazine rise in frame.
		var mag_pos := MAG_BASE + Vector3(-0.045 * carried, -0.12 * carried + 0.012 * seat, 0.0)
		var mag_rot := Vector3(deg_to_rad(16.0) * carried, 0.0, deg_to_rad(-7.0) * carried)
		if mag_root != null:
			mag_root.position = mag_pos
			mag_root.rotation = mag_rot
		var grip_w: float = _sstep((ru - 0.015) / 0.075) * (1.0 - _sstep((ru - 0.75) / 0.20))
		# Palm sits on the right face of the magazine with the fingers wrapping
		# around its camera side; a left offset hid it behind the left sleeve.
		# Well right of the magazine and nearer the camera than the stock, or the
		# swapping glove disappeared into the dark receiver behind the magazine.
		var hand_target := mag_pos + Vector3(0.070, 0.010, 0.070)
		hand_pos = hand_pos.lerp(hand_target, grip_w)
		hand_rot = Vector3(deg_to_rad(-18.0), 0.0, deg_to_rad(14.0)) * grip_w
		# Lower the rifle a touch while working the magazine.
		var work: float = _sstep((ru - 0.05) / 0.12) * (1.0 - _sstep((ru - 0.84) / 0.12))
		# Shifted right, lifted and canted: at rest the well sits behind the left
		# sleeve and low in frame, and dropping it hid the magazine behind the HUD.
		vm_pos += Vector3(0.085 * work, 0.085 * work, 0.050 * work)
		vm_rot += Vector3(deg_to_rad(-5.0) * work, 0.0, deg_to_rad(14.0) * work)
	else:
		if bolt_timer > 0.0:
			var bu: float = clampf(1.0 - bolt_timer / BOLT_TIME, 0.0, 1.0)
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
	if hand_r_root != null:
		hand_r_root.position = hand_pos
		hand_r_root.rotation = hand_rot
	viewmodel.position = vm_pos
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
	projectiles.erase(b)
	Engine.time_scale = 1.0
	_bullet_cam_delay_until = 0
	if b == active_bullet:
		active_bullet = null
		bullet_cam_hold_until = Time.get_ticks_msec() + 1100
	var pos: Vector3 = result["position"]
	var shot_time: float = result["time"]
	var drop_cm: float = float(result["drop"]) * 100.0
	var drift_cm: float = float(result["drift"]) * 100.0
	var vel: float = result["velocity"]
	var col = result["collider"]
	if not test_mode:
		var surf := "dirt"
		if col != null and col.has_meta("enemy"):
			# A body hit is a dull thud, not the steel ring of a plate.
			surf = "dirt"
		elif col != null and col.has_meta("distance"):
			surf = "steel"
		elif col != null and col.has_meta("surface"):
			surf = str(col.get_meta("surface"))
		var ip: AudioStreamPlayer = sfx_impact_steel
		if surf == "dirt":
			ip = sfx_impact_dirt
		elif surf == "wood":
			ip = sfx_impact_wood
		elif surf == "rock":
			ip = sfx_impact_rock
		if ip != null:
			# Reuse pitch jitter so repeated hits on the same plate/mound do not
			# sound identical.
			ip.pitch_scale = 0.94 + randf() * 0.12
			# Scale loudness with range: an 800 m plate strike was as loud as a
			# 100 m one. Flat for the first 120 m, then -1/r to 0.22 at 800 m
			# (-13 dB), keeping far hits audible without matching a close clang.
			var hit_dist: float = pos.distance_to(cam.global_position)
			var atten: float = linear_to_db(clampf(120.0 / maxf(hit_dist, 120.0), 0.22, 1.0))
			ip.volume_db = float(ip.get_meta("base_db")) + atten
			ip.play()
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
		if hit_root is Node3D and not hit_root.has_meta("fall_t"):
			hit_root.set_meta("fall_t", 0.0)
		last_hit = {
			"hit": true, "zone": zone, "distance": d, "time": shot_time,
			"drop_cm": drop_cm, "drift_cm": drift_cm, "velocity": vel,
		}
		last_report = "%s  |  %.0f m  |  TOF %.2f s  |  DROP %.0f cm  |  DRIFT %+.0f cm  |  %.0f m/s" % [
			zone, d, shot_time, drop_cm, drift_cm, vel,
		]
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
		_spawn_marker(pos)
	else:
		var gd := Vector2(pos.x, pos.z).length()
		last_hit = {"hit": false, "distance": gd, "time": shot_time, "drop_cm": drop_cm, "drift_cm": drift_cm}
		last_report = "MISS  |  backstop at %.0f m  |  TOF %.2f s  |  DROP %.0f cm  |  DRIFT %+.0f cm" % [
			gd, shot_time, drop_cm, drift_cm,
		]
		last_hit_summary = "MISS"
		_spawn_marker(pos, false)
		if mission_active and _mission_shot_pending:
			mission_misses += 1
			_mission_shot_pending = false
			# A round into the dirt still carries a crack: survivors duck.
			for other in mission_enemies:
				if is_instance_valid(other) and not other.down:
					other.alert(5.0)
			# A round that lands within NEAR_LAND_R of a soldier's feet is
			# detected as well, even when it never passed within NEAR_PASS_R.
			for other in mission_enemies:
				if is_instance_valid(other) and not other.down:
					if pos.distance_to(other.global_position) <= NEAR_LAND_R:
						other.flinch(1.2)
						other.go_cover()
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
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 8
	mesh.rings = 4
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(col.r, col.g, col.b, alpha)
	if glow > 0.0:
		mat.emission_enabled = true
		mat.emission = col
		mat.emission_energy_multiplier = glow
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	add_child(mi)
	impact_fx.append({
		"node": mi, "mat": mat, "vel": vel, "age": 0.0, "life": life,
		"grow": grow, "alpha": alpha, "grav": grav, "gs": gs,
	})


func _spawn_blood(pos: Vector3, killed: bool) -> void:
	# Code-built blood (no imported art): three overlapping mist puffs with
	# staggered growth (a single unshaded sphere read as a solid red ball in
	# the chase cam), a darker core, then a cone of droplets thrown along the
	# bullet's path and up under real gravity. dir = shooter -> wound, so the
	# spray leaves away from the player. Radii are ~5x life size: 1 m at 455 m
	# is only ~15 px in the scope, so a 5 cm drop would be sub-pixel.
	var dir: Vector3 = (pos - cam.global_position).normalized()
	var right: Vector3 = dir.cross(Vector3.UP)
	if right.length() < 0.01:
		right = Vector3.RIGHT
	right = right.normalized()
	var upv: Vector3 = right.cross(dir).normalized()
	var t_big: float = 0.62 if killed else 0.48
	_fx_ball(pos, 0.24, Color(0.520, 0.050, 0.040), t_big, 4.0, 0.34, dir * 0.30 + Vector3(0.0, 0.16, 0.0), false, 0.0, 0.0)
	for i in 3:
		var off: Vector3 = right * randf_range(-0.14, 0.14) + upv * randf_range(-0.10, 0.22) + dir * randf_range(0.0, 0.16)
		_fx_ball(pos + off, randf_range(0.15, 0.21), Color(0.400, 0.032, 0.026), t_big * randf_range(0.75, 1.0), 3.4, 0.36, dir * 0.45 + Vector3(0.0, 0.22, 0.0), false, 0.0, 0.0)
	_fx_ball(pos, 0.10, Color(0.300, 0.020, 0.018), 0.22, 1.8, 0.70, dir * 0.4, false, 0.0, 0.0)
	var n := 20 if killed else 14
	for i in n:
		var spread := Vector3(randf_range(-1.0, 1.0), randf_range(0.0, 1.1), randf_range(-1.0, 1.0))
		var v: Vector3 = dir * randf_range(1.0, 4.0) + spread * randf_range(0.6, 2.0) + Vector3(0.0, randf_range(0.3, 1.7), 0.0)
		_fx_ball(pos + dir * 0.05, randf_range(0.045, 0.085), Color(0.44, 0.030, 0.024), randf_range(0.60, 1.05), 0.5, 0.92, v, true, 1.0, 0.0)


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
	en.alert(5.0)
	en.go_cover()
	if not _shot_close_call:
		_shot_close_call = true
		mission_close += 1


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


func _spawn_marker(pos: Vector3, metal: bool = true) -> void:
	# Old marker was one yellow glowing ball that sat on the plate for 1.5 s;
	# from the 1 m chase camera that read as a floating orb. Burst instead:
	# a quick flash, metal sparks on steel, or a soft tan dust puff on the
	# earth backstop, all of which age/fade in _process under slow motion.
	if metal:
		_fx_ball(pos, 0.045, Color(1.0, 0.88, 0.50), 0.16, 3.6, 0.85, Vector3.ZERO, false, 0.0, 3.5)
		for i in 16:
			var d := Vector3(randf_range(-1.0, 1.0), randf_range(0.0, 1.5), randf_range(-1.0, 1.0)).normalized()
			_fx_ball(pos, 0.012, Color(1.0, 0.76, 0.32), randf_range(0.28, 0.55), 0.55, 1.0, d * randf_range(2.5, 7.5), true, 0.55, 3.0)
	else:
		_fx_ball(pos, 0.065, Color(0.60, 0.53, 0.40), 0.22, 3.0, 0.55, Vector3.ZERO, false, 0.0, 0.0)
		for i in 12:
			var d := Vector3(randf_range(-1.0, 1.0), randf_range(0.1, 1.4), randf_range(-1.0, 1.0)).normalized()
			_fx_ball(pos, 0.030, Color(0.46, 0.40, 0.30), randf_range(0.45, 0.80), 2.3, 0.50, d * randf_range(0.8, 2.4), true, 0.18, 0.0)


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
	var zoom_txt := "TIGHT" if scope_tight else "WIDE "
	var ammo_txt := "%d / %d" % [ammo, MAG_SIZE]
	if mission_active:
		ammo_txt += "  (+%d spare)" % mission_reserve
	# Crosswind on its own line: one merged WIND line ran into the centre banner.
	hud.info_label.text = "ZERO   %d m\nWIND   %.1f m/s %s  %s %+.1f\nCROSS  %+.1f m/s\nZOOM   %s [Q/E]\nAMMO   %s\nBULLET FOLLOW  %s [B]" % [
		int(zero_range), wind.length(), wind_dir, trend, gust, wind.x,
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
		if mission_active and mission_phase == "climb":
			var perch_d: float = Vector2(player.position.x, player.position.z).distance_to(Vector2(0.0, 0.6))
			# Climb strip: clock and remaining distance only (the exposure meter
			# is gone with the searchlights).
			hud.stats_label.text = "CLIMB %d:%02d  |  PERCH %d m" % [int(mission_climb_time) / 60, int(mission_climb_time) % 60, int(round(perch_d))]
		elif mission_active:
			hud.stats_label.text = "OVERWATCH  |  HOSTILES %d/%d  |  ROUNDS %d  |  SCORE %d  |  T RESTARTS" % [
				mission_kills, mission_enemies.size(), ammo + mission_reserve, mission_score,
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
	ammo = MAG_SIZE
	bolt_timer = 0.0
	reload_timer = 0.0
	reload_pending = false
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
	print("SELFTEST start  build=Longshot  engine=%s" % Engine.get_version_info()["string"])
	var fails := 0
	for zr in [100.0, 300.0, 600.0]:
		var ang := Ballistics.zero_angle(Ballistics.MUZZLE_SPEED, zr)
		var r := Ballistics.simulate(Ballistics.MUZZLE_SPEED, ang, Vector3.ZERO, zr, 0.0005)
		print("zero %.0f m: pitch %.6f rad  y@range %.4f m  tof %.3f s" % [zr, ang, r["y"], r["t"]])
		if abs(float(r["y"])) > 0.02:
			fails += 1

	var ang300 := Ballistics.zero_angle(Ballistics.MUZZLE_SPEED, 300.0)
	var r600 := Ballistics.simulate(Ballistics.MUZZLE_SPEED, ang300, Vector3.ZERO, 600.0, 0.0005)
	print("zero 300 m at 600 m: y %.3f m (must be below line of sight)" % r600["y"])
	if float(r600["y"]) > -0.5:
		fails += 1

	var ang200 := Ballistics.zero_angle(Ballistics.MUZZLE_SPEED, 200.0)
	var r200w := Ballistics.simulate(Ballistics.MUZZLE_SPEED, ang200, Vector3(4.0, 0.0, 0.0), 200.0, 0.0005)
	print("wind +4 m/s at 200 m: drift x %+.4f m, tof %.3f s" % [r200w["x"], r200w["t"]])
	if float(r200w["x"]) <= 0.0:
		fails += 1

	await get_tree().physics_frame
	await get_tree().process_frame
	var tgt: Node3D = null
	for t in targets:
		if int(t.get_meta("distance")) == 200:
			tgt = t
	if tgt == null:
		print("SELFTEST FAIL: 200 m target missing")
		fails += 1
	else:
		zero_range = 200.0
		aiming = false
		var center := tgt.global_position + Vector3(0.0, TARGET_Y, 0.0)
		var aim_dir := (center - cam.global_position).normalized()
		yaw = atan2(-aim_dir.x, -aim_dir.z)
		pitch = asin(clampf(aim_dir.y, -1.0, 1.0))
		player.rotation.y = yaw
		cam.rotation.x = pitch
		await get_tree().process_frame
		last_hit = {}
		fire()
		await get_tree().create_timer(0.9).timeout
		print("live shot: ", last_report)
		print("live hit dict: ", last_hit)
		if str(last_hit.get("zone", "")) != "CHEST":
			fails += 1
		if abs(float(last_hit.get("distance", 0.0)) - 200.0) > 1.0:
			fails += 1

	# Mission map ("Kestrel Valley"): the perch is MISSION_PERCH_H above a flat
	# valley floor, every hostile stands on that floor, and the sightline from
	# the eye down to each hostile clears the cliff lip and the spur nose by at
	# least a metre (measured at 38 samples; the pinch is the lip at z = -3.2).
	var eye_h := _mission_height(0.0, 0.6) + 1.66
	print("mission map: perch pad h %.2f, eye %.2f, floor at z -40 %.3f, -155 %.3f, -455 %.3f" % [
		_mission_height(0.0, 0.6), eye_h, _mission_height(0.0, -40.0), _mission_height(0.0, -155.0), _mission_height(0.0, -455.0),
	])
	if _mission_height(0.0, -155.0) > 0.001 or _mission_height(20.0, -170.0) > 0.001:
		print("SELFTEST FAIL: spur does not reach the valley floor by z = -155")
		fails += 1
	if _mission_height(0.0, -455.0) != 0.0 or _mission_height(-26.0, -540.0) != 0.0:
		print("SELFTEST FAIL: valley floor under the base is not flat at y = 0")
		fails += 1
	if _mission_height(0.0, 900.0) < 40.0 or absf(_mission_height(600.0, -455.0)) < 20.0:
		print("SELFTEST FAIL: mountain mass / valley walls missing")
		fails += 1
	for cfg in MISSION_ENEMIES:
		var ed := float(cfg["dist"])
		var ex := float(cfg["x"])
		if absf(_mission_height(ex, -ed)) > 0.001:
			print("SELFTEST FAIL: hostile at %.0f m is not on the valley floor" % ed)
			fails += 1
		var clear_min := 1e9
		for k in range(1, 39):
			var zz := -ed * float(k) / 38.0
			var ly := eye_h + (1.17 - eye_h) * (zz / -ed)
			var lx := ex * (zz / -ed)
			clear_min = minf(clear_min, ly - _mission_height(lx, zz))
		print("mission map: sightline to %.0f m at x %.0f clears terrain by %.2f m" % [ed, ex, clear_min])
		if clear_min < 1.0:
			print("SELFTEST FAIL: sightline to %.0f m is blocked or grazes the ground" % ed)
			fails += 1
	# The map swap must be reversible: range collider off and base colliders on
	# while the mission is up, and the shooter back at eye level on the range.
	_set_mission_map(true)
	var rl_on := _range_ground_body.collision_layer
	var bl_on := -1
	var py_on := player.position.y
	if _base_solids.size() > 0:
		bl_on = _base_solids[0].collision_layer
	_set_mission_map(false)
	var rl_off := _range_ground_body.collision_layer
	var bl_off := -1
	if _base_solids.size() > 0:
		bl_off = _base_solids[0].collision_layer
	print("mission map: swap range layer %d->%d, base layer %d->%d, player y %.2f->%.2f, range visible %s, base visible %s" % [
		rl_on, rl_off, bl_on, bl_off, py_on, player.position.y, str(range_root.visible), str(base_root.visible),
	])
	if rl_on != 0 or rl_off != 1 or bl_on != 1 or bl_off != 0:
		print("SELFTEST FAIL: mission map collision layers not swapped")
		fails += 1
	if py_on < MISSION_PERCH_H or absf(player.position.y - 0.05) > 0.01:
		print("SELFTEST FAIL: mission map did not place and then restore the player")
		fails += 1
	if not range_root.visible or base_root.visible:
		print("SELFTEST FAIL: mission map visibility not restored")
		fails += 1

	# Live shot from the perch: _mission_begin() bails under test_mode, so it is
	# called with the flag briefly off. Wind is zeroed (test_mode freezes it) so
	# the 380 m hostile's chest is the only variable; zero 400 is the nearest
	# step and lands ~7 cm high at 380 m, still inside the chest box.
	var ws_save: float = Wind.scale
	var wind_save: Vector3 = wind
	Wind.scale = 0.0
	test_mode = false
	reset_range(false)
	_mission_begin()
	test_mode = true
	await get_tree().physics_frame
	await get_tree().process_frame
	await get_tree().process_frame
	# --- Infiltration: rear approach, walkable route, arrival ----------------
	if mission_phase != "climb":
		print("SELFTEST FAIL: mission did not open in the climb phase (%s)" % mission_phase)
		fails += 1
	var climb_d: float = Vector2(player.position.x, player.position.z).distance_to(Vector2(0.0, 0.6))
	print("mission climb: start (%.1f, %.2f, %.1f) phase %s, %.0f m to the perch, rear flank z %.0f" % [
		player.position.x, player.position.y, player.position.z, mission_phase, climb_d, player.position.z,
	])
	if climb_d < 100.0 or player.position.z < 40.0 or player.position.y > 20.0:
		print("SELFTEST FAIL: climb start is not at the foot of the rear flank")
		fails += 1
	# Walking due north with no steering from the start must pass inside the
	# arrival circle by a margin: the nearest the line gets to the pad centre is
	# |CLIMB_START.x|, so it has to be well under CLIMB_ARRIVE_R.
	if absf(CLIMB_START.x) > CLIMB_ARRIVE_R - 3.0:
		print("SELFTEST FAIL: straight walk from the start grazes the arrival circle (min %.1f m vs r %.1f)" % [absf(CLIMB_START.x), CLIMB_ARRIVE_R])
		fails += 1
	# The route must be walkable: sample the stake trail every 1 m and take the
	# steepest ground slope along or across it (the character's floor limit is
	# 45 deg, so anything over 40 is a route that would stall or slide).
	var max_slope := 0.0
	var route_len := 0.0
	for pi in CLIMB_PATH.size() - 1:
		var pa: Vector2 = CLIMB_PATH[pi]
		var pb: Vector2 = CLIMB_PATH[pi + 1]
		var seg: float = pa.distance_to(pb)
		route_len += seg
		var pd: Vector2 = (pb - pa) / seg
		var pn: Vector2 = Vector2(-pd.y, pd.x)
		var psteps := int(seg)
		for pk in psteps + 1:
			var pp: Vector2 = pa + pd * (seg * float(pk) / float(psteps))
			var sl1: float = absf(_mission_height(pp.x + pd.x * 0.5, pp.y + pd.y * 0.5) - _mission_height(pp.x - pd.x * 0.5, pp.y - pd.y * 0.5))
			var sl2: float = absf(_mission_height(pp.x + pn.x * 0.5, pp.y + pn.y * 0.5) - _mission_height(pp.x - pn.x * 0.5, pp.y - pn.y * 0.5))
			max_slope = maxf(max_slope, maxf(sl1, sl2))
	var climb_rise: float = _mission_height(0.0, 0.6) - _mission_height(CLIMB_START.x, CLIMB_START.z)
	print("mission route: %.0f m, rise %.1f m, max slope %.1f deg" % [route_len, climb_rise, rad_to_deg(atan(max_slope))])
	if route_len < 100.0 or climb_rise < 25.0 or rad_to_deg(atan(max_slope)) > 40.0:
		print("SELFTEST FAIL: rear climb route is too short, too flat or too steep")
		fails += 1
	# Arrival still flips to overwatch and snaps the view downrange, and puts the
	# player on the pad itself so the pad clamp has nothing to do afterwards.
	mission_climb_time = 83.0
	player.position = Vector3(2.0, _mission_height(2.0, 6.0) + 0.25, 6.0)
	_climb_tick(0.05)
	print("mission arrive: phase %s, yaw %.2f pitch %.2f, pad (%.1f, %.2f, %.1f), climb %.0f s" % [
		mission_phase, yaw, pitch, player.position.x, player.position.y, player.position.z, mission_climb_time,
	])
	if mission_phase != "overwatch" or absf(yaw) > 0.001 or absf(pitch + 0.10) > 0.001 or absf(player.position.z - 3.2) > 0.01:
		print("SELFTEST FAIL: reaching the pad did not open the overwatch phase")
		fails += 1
	var en0 = null
	for e in mission_enemies:
		if is_instance_valid(e) and absf(float(e.distance) - 380.0) < 1.0:
			en0 = e
	if en0 == null or mission_enemies.size() != 4:
		print("SELFTEST FAIL: mission did not spawn 4 hostiles (found %d)" % mission_enemies.size())
		fails += 1
	else:
		wind = Vector3.ZERO
		zero_range = 400.0
		aiming = false
		var chest: Vector3 = en0.global_position + Vector3(0.0, 1.17, 0.0)
		var ad: Vector3 = (chest - cam.global_position).normalized()
		yaw = atan2(-ad.x, -ad.z)
		pitch = asin(clampf(ad.y, -1.0, 1.0))
		player.rotation.y = yaw
		cam.rotation.x = pitch
		await get_tree().process_frame
		last_hit = {}
		fire()
		# Poll frame by frame so the blood burst is counted while it is still
		# alive (the mist lasts 0.42 s, so a single 1.4 s wait would miss it).
		var t_shot := Time.get_ticks_msec()
		var blood_peak := 0
		while Time.get_ticks_msec() - t_shot < 1400:
			await get_tree().process_frame
			var red_now := 0
			for fx in impact_fx:
				var fmat = fx.get("mat", null)
				if fmat != null and fmat.albedo_color.r > 0.30 and fmat.albedo_color.g < 0.10:
					red_now += 1
			blood_peak = maxi(blood_peak, red_now)
		print("mission shot: ", last_report)
		print("mission hit: ", last_hit)
		if str(last_hit.get("zone", "")) != "CHEST" or absf(float(last_hit.get("distance", 0.0)) - 380.0) > 1.0:
			print("SELFTEST FAIL: live shot from the perch did not register on the 380 m hostile")
			fails += 1
		if mission_score <= 0 or mission_shots != 1:
			print("SELFTEST FAIL: mission score/shot counter did not move")
			fails += 1
		# One body hit wounds, so the figure must still be standing (hp 2).
		if bool(en0.down):
			print("SELFTEST FAIL: a single body hit killed a two-hit hostile")
			fails += 1
		print("mission blood: red fx peak %d in one frame" % blood_peak)
		if blood_peak < 10:
			print("SELFTEST FAIL: no blood burst seen for the 380 m body hit")
			fails += 1
		if mission_close != 0:
			print("SELFTEST FAIL: a direct hit was counted as a near miss (%d)" % mission_close)
			fails += 1
		# The wound sent en0 sprinting for cover (_mission_hit -> go_cover).
		# Put it back on its mark so the near-miss shots below stay deterministic.
		en0.position = Vector3(-16.0, 0.0, -380.0)
		en0.cover_going = false
		en0.in_cover = false
		en0.rotation.y = 0.0
		# Near miss 1 — close pass: aim 1.5 m above the chest; the round flies
		# over the head inside NEAR_PASS_R (2.5 m) and never touches the body.
		var close_before := mission_close
		last_hit = {}
		var over: Vector3 = en0.global_position + Vector3(0.0, 1.17 + 1.5, 0.0)
		var ao: Vector3 = (over - cam.global_position).normalized()
		yaw = atan2(-ao.x, -ao.z)
		pitch = asin(clampf(ao.y, -1.0, 1.0))
		player.rotation.y = yaw
		cam.rotation.x = pitch
		await get_tree().process_frame
		fire()
		await get_tree().create_timer(1.4).timeout
		print("mission near pass: ", last_report, "  |  close %d->%d flinch %.2f alert %.2f" % [close_before, mission_close, float(en0.flinch_t), float(en0.alert_t)])
		if mission_close <= close_before or float(en0.flinch_t) <= 0.0 or float(en0.alert_t) <= 0.0:
			print("SELFTEST FAIL: close pass over the 380 m hostile was not detected")
			fails += 1
		if bool(last_hit.get("hit", false)):
			print("SELFTEST FAIL: close-pass shot struck the hostile (should be a miss)")
			fails += 1
		# Near miss 2 — round lands beside them: aim at the dirt 3 m to the side
		# and 3 m short of the feet; wherever it strikes it is within 8 m.
		var close_before2 := mission_close
		en0.flinch_t = 0.0
		en0.alert_t = 0.0
		last_hit = {}
		var dirt: Vector3 = en0.global_position + Vector3(3.0, 0.0, 2.6)
		var ag: Vector3 = (dirt - cam.global_position).normalized()
		yaw = atan2(-ag.x, -ag.z)
		pitch = asin(clampf(ag.y, -1.0, 1.0))
		player.rotation.y = yaw
		cam.rotation.x = pitch
		await get_tree().process_frame
		fire()
		await get_tree().create_timer(1.4).timeout
		print("mission near land: ", last_report, "  |  close %d->%d flinch %.2f" % [close_before2, mission_close, float(en0.flinch_t)])
		if mission_close <= close_before2 or float(en0.flinch_t) <= 0.0:
			print("SELFTEST FAIL: round landing beside the 380 m hostile was not detected")
			fails += 1
		if bool(last_hit.get("hit", false)):
			print("SELFTEST FAIL: near-land shot struck a hostile (should be a ground strike)")
			fails += 1
		# Take cover + return fire: sprint 3.6 m behind the blast wall, hide,
		# then peek (shoot_now -> muzzle flash) and drop back down. Reset to
		# the mark first: the near-miss shots above already sent en0 to cover.
		en0.position = Vector3(-16.0, 0.0, -380.0)
		en0.cover_going = false
		en0.in_cover = false
		en0.go_cover()
		var t_cover := 0.0
		var ticks := 0
		while not bool(en0.in_cover) and ticks < 200:
			en0.tick(0.05, 0.0)
			t_cover += 0.05
			ticks += 1
		var cov_gap: float = Vector2(en0.position.x - (-12.5), en0.position.z - (-379.15)).length()
		print("mission cover: in_cover=%s after %.2f s, gap %.2f m, pos (%.2f, %.2f)" % [str(bool(en0.in_cover)), t_cover, cov_gap, float(en0.position.x), float(en0.position.z)])
		if not bool(en0.in_cover) or cov_gap > 0.15 or t_cover > 2.2:
			print("SELFTEST FAIL: hostile did not reach cover in a 3.6 m sprint")
			fails += 1
		var t_peek := 0.0
		ticks = 0
		while not bool(en0.shoot_now) and ticks < 200:
			en0.tick(0.05, 0.0)
			t_peek += 0.05
			ticks += 1
		var peeked: bool = bool(en0.peeking)
		var cd_at_peek: float = float(en0.fire_cd)
		en0.shoot_now = false
		var flash_before: int = impact_fx.size()
		if peeked:
			_enemy_shot(en0)
		var yellow := 0
		for i in range(flash_before, impact_fx.size()):
			var fm = impact_fx[i].get("mat", null)
			if fm != null and fm.albedo_color.r > 0.9 and fm.albedo_color.g > 0.7 and fm.albedo_color.b < 0.6:
				yellow += 1
		print("mission fire: peeked=%s after %.2f s, cooldown %.1f s, muzzle flash fx %d" % [str(peeked), t_peek, cd_at_peek, yellow])
		if not peeked or cd_at_peek < 2.5 or yellow < 1:
			print("SELFTEST FAIL: hostile in cover never peeked to fire")
			fails += 1
		for k in 40:
			en0.tick(0.05, 0.0)
		print("mission peek done: peeking=%s crouch %.2f" % [str(bool(en0.peeking)), float(en0._crouch)])
		if bool(en0.peeking) or float(en0._crouch) < 1.4:
			print("SELFTEST FAIL: hostile did not drop back into cover after the peek")
			fails += 1
	wind = wind_save
	Wind.scale = ws_save
	reset_range(false)

	# Dynamic wind model: smooth, positive, stronger downrange, and exactly the
	# base wind at t = 0 so the fixed-wind self-test baseline stays unchanged.
	var w_min := 1e9
	var w_max := -1e9
	var w_step := 0.0
	var wx_min := 1e9
	var wx_max := -1e9
	var wz_min := 1e9
	var wz_max := -1e9
	for i in 160:
		var wt := i * 0.5
		var wv := Wind.vector_at(wt, 0.0)
		var ws := wv.length()
		w_min = minf(w_min, ws)
		w_max = maxf(w_max, ws)
		w_step = maxf(w_step, absf(Wind.vector_at(wt + 0.1, 0.0).length() - ws))
		wx_min = minf(wx_min, wv.x)
		wx_max = maxf(wx_max, wv.x)
		wz_min = minf(wz_min, wv.z)
		wz_max = maxf(wz_max, wv.z)
	var w0 := Wind.deck_vector(0.0)
	var w_deck5 := Wind.speed_at(5.0, 0.0)
	var w_800 := Wind.speed_at(5.0, 800.0)
	print("wind model: t=0 deck %.3f m/s, deck range %.2f..%.2f m/s, max step/0.1s %.3f, 800 m gain x%.2f, cross %+.2f..%+.2f, head %+.2f..%+.2f" % [
		w0.x, w_min, w_max, w_step, w_800 / w_deck5, wx_min, wx_max, wz_min, wz_max,
	])
	if absf(w0.x - Wind.BASE_SPEED) > 0.0001 or w0.y != 0.0 or w0.z != 0.0:
		fails += 1
	# Gust range eased 2.0 -> 1.9 m/s with the calmer swell; the crosswind must
	# reach both signs and the downrange component must swing head and tail,
	# i.e. the wind no longer only pushes right.
	if w_min < 1.5 or w_max - w_min < 1.9 or w_step > 0.15:
		fails += 1
	if wx_min > -1.0 or wx_max < 1.0 or wz_min > -1.0 or wz_max < 1.0:
		fails += 1
	if w_800 <= w_deck5 * 1.3:
		fails += 1
	print("selftest wind: %.2f m/s along +X  (trend %s)" % [wind.x, Wind.trend_at(_wind_time)])
	if wind != Vector3(Wind.BASE_SPEED, 0.0, 0.0):
		fails += 1

	# Settings helpers from menu.gd: the sensitivity multiplier must be neutral
	# in test mode, BASE_SENS must stay the frozen 0.0022, and the master-bus
	# volume mapping must give 0 dB at 100 % and the -80 dB mute floor at 0 %.
	var mp = MenuScript.new()
	var db100: float = mp.volume_db_at(0)
	var db60: float = mp.volume_db_at(1)
	var db30: float = mp.volume_db_at(2)
	var db0: float = mp.volume_db_at(3)
	# Walk the four sensitivity steps through the real accessor and restore the
	# default so the orphan probe leaves no state behind.
	var sens_seen := []
	for si in 4:
		mp.values["sens"] = si
		sens_seen.append(mp.sens_scale())
	mp.values["sens"] = 2
	var sens_ok := sens_seen.size() == 4 and absf(float(sens_seen[0]) - 0.5) < 0.0001 and absf(float(sens_seen[1]) - 0.75) < 0.0001 and absf(float(sens_seen[2]) - 1.0) < 0.0001 and absf(float(sens_seen[3]) - 1.5) < 0.0001
	print("selftest settings: sens_scale %.2f steps %s, volume 100%% %.2f dB, 60%% %.2f dB, 30%% %.2f dB, 0%% %.2f dB, fullscreen_allowed %s" % [
		sens_scale, str(sens_seen), db100, db60, db30, db0, str(mp.fullscreen_allowed()),
	])
	if absf(sens_scale - 1.0) > 0.0001 or absf(BASE_SENS - 0.0022) > 0.0000001:
		fails += 1
		print("SELFTEST FAIL: sensitivity default changed (sens_scale %.3f, BASE_SENS %.5f)" % [sens_scale, BASE_SENS])
	if not sens_ok:
		fails += 1
		print("SELFTEST FAIL: sensitivity steps wrong %s" % str(sens_seen))
	if absf(db100) > 0.001 or absf(db60 + 4.43697) > 0.01 or absf(db30 + 10.45757) > 0.01 or db0 > -60.0:
		fails += 1
		print("SELFTEST FAIL: volume dB mapping wrong")
	if mp.fullscreen_allowed():
		fails += 1
		print("SELFTEST FAIL: fullscreen must be disabled in headless/web")
	mp.free()

	print("SELFTEST %s (fails=%d)" % ["PASS" if fails == 0 else "FAIL", fails])
	get_tree().quit(0 if fails == 0 else 1)
