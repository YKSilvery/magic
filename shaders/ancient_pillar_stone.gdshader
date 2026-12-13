shader_type spatial;
render_mode cull_back, ambient_light_disabled, specular_disabled;

#include "res://shaders/stylized_light.gdshaderinc"
#include "res://shaders/collapse_ring.gdshaderinc"
#include "res://shaders/frost_overlay.gdshaderinc"

// Stylized weathered ancient stone shader for AncientLaserPillar.
// Quiet mineral variation, subtle carved masonry courses, crisp pitted grain,
// bevel edge wear, base grime, and upward-facing moss — with full cel + frost + hit_flash support.
uniform vec4 stone_light : source_color = vec4(0.74, 0.72, 0.63, 1.0);
uniform vec4 stone_dark : source_color = vec4(0.52, 0.50, 0.44, 1.0);
uniform vec4 crevice_color : source_color = vec4(0.29, 0.27, 0.24, 1.0);
uniform vec4 moss_root : source_color = vec4(0.38, 0.51, 0.32, 1.0);
uniform vec4 moss_tip : source_color = vec4(0.56, 0.66, 0.37, 1.0);
uniform float moss_amount : hint_range(0.0, 1.0) = 0.50;
uniform float crack_strength : hint_range(0.0, 1.0) = 0.45;
uniform float grime_height : hint_range(0.0, 1.2) = 0.50;

uniform float terminator : hint_range(-0.5, 0.5) = 0.08;
uniform float softness : hint_range(0.001, 0.1) = 0.010;
uniform float shadow_hue_shift : hint_range(0.0, 1.0) = 0.46;
uniform float shadow_saturation : hint_range(0.8, 1.6) = 1.18;
uniform float spec_strength : hint_range(0.0, 1.0) = 0.06;
uniform float rim_strength : hint_range(0.0, 1.0) = 0.14;

uniform float collapse_decay : hint_range(0.0, 1.0) = 0.0;
uniform float hit_flash : hint_range(0.0, 1.0) = 0.0;
uniform float frost_amount : hint_range(0.0, 1.0) = 0.0;

instance uniform bool world_fixture = false;
global uniform float sim_time;
varying vec2 world_xz;
varying vec3 v_local_pos;
varying vec3 v_local_normal;

float aps_hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float aps_vnoise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	vec3 u = f * f * (3.0 - 2.0 * f);

	float n000 = aps_hash31(i + vec3(0.0, 0.0, 0.0));
	float n100 = aps_hash31(i + vec3(1.0, 0.0, 0.0));
	float n010 = aps_hash31(i + vec3(0.0, 1.0, 0.0));
	float n110 = aps_hash31(i + vec3(1.0, 1.0, 0.0));
	float n001 = aps_hash31(i + vec3(0.0, 0.0, 1.0));
	float n101 = aps_hash31(i + vec3(1.0, 0.0, 1.0));
	float n011 = aps_hash31(i + vec3(0.0, 1.0, 1.0));
	float n111 = aps_hash31(i + vec3(1.0, 1.0, 1.0));

	float nx00 = mix(n000, n100, u.x);
	float nx10 = mix(n010, n110, u.x);
	float nx01 = mix(n001, n101, u.x);
	float nx11 = mix(n011, n111, u.x);
	return mix(mix(nx00, nx10, u.y), mix(nx01, nx11, u.y), u.z);
}

void vertex() {
	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	world_xz = wp.xz;
	v_local_pos = VERTEX;
	v_local_normal = normalize(NORMAL);
}

void fragment() {
	vec3 p = v_local_pos;
	vec3 n = normalize(v_local_normal);

	// 1. Quiet painterly mineral patches (broad cel-friendly stepping, no zebra rings)
	float broad = aps_vnoise3(p * 1.9 + vec3(1.3, 0.6, 2.7));
	float mid = aps_vnoise3(p * 5.2 + vec3(4.1, 2.2, 1.8));
	float fine = aps_vnoise3(p * 16.0 + vec3(0.9, 3.1, 5.4));

	float tone = smoothstep(0.32, 0.68, broad * 0.70 + mid * 0.30);
	vec3 col = mix(stone_dark.rgb, stone_light.rgb, 0.35 + 0.65 * tone);

	// Subtle horizontal carved stone masonry bands (gives architectural scale)
	float course_y = fract(p.y * 1.85 + (broad - 0.5) * 0.05);
	float mortar = 1.0 - smoothstep(0.0, 0.038, min(course_y, 1.0 - course_y));
	float vertical_face = 1.0 - smoothstep(0.65, 0.85, abs(n.y));
	col = mix(col, crevice_color.rgb, mortar * vertical_face * 0.24 * crack_strength);

	// Fine stone pores & dusty light flecks
	float pit = smoothstep(0.79, 0.88, fine) * smoothstep(0.35, 0.70, mid);
	float fleck = smoothstep(0.20, 0.12, fine);
	col = mix(col, crevice_color.rgb, pit * 0.32);
	col = mix(col, stone_light.rgb * 1.08, fleck * 0.16);

	// 2. Chipped/beveled facet edge highlight (slanted broken planes read crisply lighter)
	float bevel_angle = 1.0 - max(max(abs(n.x), abs(n.y)), abs(n.z));
	float bevel_wear = smoothstep(0.12, 0.30, bevel_angle);
	col = mix(col, stone_light.rgb * 1.13, bevel_wear * 0.36);

	// 3. Damp earth grime creeping up from plinth base
	float grime_n = aps_vnoise3(p * 3.8 + vec3(0.0, 1.1, 0.0));
	float grime = 1.0 - smoothstep(0.04, max(grime_height, 0.06), p.y + (grime_n - 0.5) * 0.22);
	col = mix(col, crevice_color.rgb * vec3(0.94, 1.01, 0.86), clamp(grime, 0.0, 1.0) * 0.36);

	// 4. Upward-facing stylized moss patches on ledges, crown, and chipped shelves
	if (moss_amount > 0.01) {
		float moss_n = aps_vnoise3(p * 3.6 + vec3(3.7, 0.0, 6.1)) * 0.65 + mid * 0.35;
		float up_mask = smoothstep(0.58, 0.84, n.y);
		float thresh = 1.0 - moss_amount * 0.72;
		float moss_edge = smoothstep(thresh, thresh + 0.10, moss_n * up_mask + up_mask * 0.32);
		vec3 moss_col = mix(moss_root.rgb, moss_tip.rgb, smoothstep(0.35, 0.75, fine));
		col = mix(col, moss_col, moss_edge * 0.88);
	}

	ALBEDO = mix(col, cr_collapsed_color(col), collapse_decay);
	if (world_fixture && collapse_active > 0.5) {
		vec2 frontier = cr_eval_collapse(world_xz, collapse_center.xz, collapse_radius, sim_time);
		if (frontier.x > 0.5) {
			ALBEDO = cr_collapsed_color(ALBEDO);
		} else if (frontier.y > 0.5) {
			ALBEDO = CR_SOLID_RED;
		}
	}
	ROUGHNESS = 0.84;

	apply_frost_overlay(ALBEDO, EMISSION, ROUGHNESS, v_local_pos, v_local_normal, frost_amount);
	if (hit_flash > 0.001) {
		ALBEDO = mix(ALBEDO, vec3(1.0), hit_flash);
		EMISSION = max(EMISSION, vec3(0.85 * hit_flash));
	}
}

void light() {
	vec3 safe_albedo = max(ALBEDO, vec3(0.004));
	float ndl = dot(NORMAL, LIGHT);
	float energy = max(max(LIGHT_COLOR.r, LIGHT_COLOR.g), LIGHT_COLOR.b);
	float daylight = clamp(world_daylight, 0.0, 1.0);

	vec3 ws_dark = length(world_shadow_dark.rgb) > 0.0001 ? world_shadow_dark.rgb : vec3(0.28, 0.38, 0.56);
	vec3 ws_light = length(world_shadow_light.rgb) > 0.0001 ? world_shadow_light.rgb : vec3(0.42, 0.54, 0.70);

	if (LIGHT_IS_DIRECTIONAL) {
		float lit = smoothstep(terminator - softness, terminator + softness, ndl)
			* smoothstep(0.36, 0.64, ATTENUATION);

		vec3 sun_hue = LIGHT_COLOR / max(energy, 1e-4);
		float sun_tint_w = mix(0.48, 0.18, daylight);
		vec3 lit_irr = vec3(1.03)
			* mix(vec3(1.0), sun_hue, sun_tint_w)
			* world_env_tint.rgb
			* clamp(energy, 0.24, 1.22);

		vec3 shadow_tone = mix(ws_dark, ws_light, 0.45);
		vec3 shade_col = sl_shade(ALBEDO, shadow_tone, shadow_hue_shift, shadow_saturation)
			* mix(vec3(1.0), world_env_tint.rgb, mix(0.88, 0.35, daylight));
		vec3 shade_irr = shade_col / safe_albedo;

		DIFFUSE_LIGHT += mix(shade_irr, lit_irr, lit);

		float frosted = clamp((0.84 - ROUGHNESS) / 0.74, 0.0, 1.0);
		vec3 half_v = normalize(LIGHT + VIEW);
		float ndh = max(dot(NORMAL, half_v), 0.0);
		float spec_band = smoothstep(mix(0.92, 0.895, frosted), mix(0.94, 0.912, frosted), ndh) * lit;

		float fresnel = pow(1.0 - max(dot(NORMAL, VIEW), 0.0), 3.0);
		float rim_band = smoothstep(0.38, 0.48, fresnel) * lit;

		vec3 hi_tint = clamp(energy, 0.25, 1.2) * mix(vec3(1.0), sun_hue, 0.6) * world_env_tint.rgb;
		vec3 accent_col = mix(vec3(1.0, 0.99, 0.95), vec3(0.82, 0.96, 1.0), frosted);
		float eff_spec = mix(spec_strength, max(spec_strength, 0.65), frosted);
		float eff_rim = mix(rim_strength, max(rim_strength, 0.42), frosted);
		vec3 accents = accent_col * (spec_band * eff_spec * 0.38 + rim_band * eff_rim * 0.25) * hi_tint;
		DIFFUSE_LIGHT += accents / safe_albedo;
	} else {
		sl_point_light(ALBEDO, ndl, LIGHT_COLOR, ATTENUATION, DIFFUSE_LIGHT);
	}
}
