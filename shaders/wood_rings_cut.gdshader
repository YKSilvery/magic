shader_type spatial;
render_mode cull_back, ambient_light_disabled, specular_disabled;

#include "res://shaders/stylized_light.gdshaderinc"
#include "res://shaders/collapse_ring.gdshaderinc"

global uniform float warp_phase;
global uniform float sim_time;

uniform vec4 wood_light_color : source_color = vec4(0.84, 0.75, 0.60, 1.0);
uniform vec4 wood_ring_color : source_color = vec4(0.74, 0.63, 0.48, 1.0);
uniform vec4 bark_rim_color : source_color = vec4(0.46, 0.35, 0.24, 1.0);
uniform float ring_count : hint_range(1.0, 20.0) = 6.5;

uniform vec4 collapsed_tint : source_color = vec4(0.14, 0.13, 0.19, 1.0);
uniform vec4 wireframe_color : source_color = vec4(0.45, 0.42, 0.62, 1.0);
uniform float roughness_val : hint_range(0.0, 1.0) = 0.88;
uniform float alpha_override : hint_range(0.0, 1.0) = 1.0;
uniform bool immune_to_warp_dissolve = false;

uniform vec4 lit_base_color : source_color = vec4(0.97, 0.98, 0.94, 1.0);
uniform vec4 lit_highlight_color : source_color = vec4(1.0, 0.99, 0.90, 1.0);
uniform float terminator : hint_range(-0.5, 0.5) = 0.08;
uniform float softness : hint_range(0.002, 0.3) = 0.012;
uniform float shadow_saturation : hint_range(0.8, 1.8) = 1.22;
uniform float shadow_hue_shift : hint_range(0.0, 1.0) = 0.42;

varying vec3 world_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void vertex() {
	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	world_pos = wp.xyz;

	if (!immune_to_warp_dissolve && warp_phase > 0.001) {
		float w = warp_phase <= 1.0 ? warp_phase : (2.0 - warp_phase);
		float angle = atan(wp.z - collapse_center.z, wp.x - collapse_center.x);
		float dist = length(wp.xz - collapse_center.xz);
		float refract_wave = sin(dist * 0.7 - sim_time * 6.0 + angle * 3.0) * w * 0.65;
		VERTEX.y += refract_wave;
	}
}

void fragment() {
	vec2 p = (UV - vec2(0.5)) * 2.0;
	float r = length(p);
	float ang = atan(p.y, p.x);

	float wobble = sin(ang * 3.0 + 0.7) * 0.045 + sin(ang * 7.0 - 1.1) * 0.022;
	float rw = clamp(r + wobble * r, 0.0, 1.0);

	float ring_wave = 0.5 + 0.5 * sin(rw * ring_count * 6.2831853);
	float ring_band = smoothstep(0.32, 0.68, ring_wave);

	vec3 base_col = mix(wood_light_color.rgb, wood_ring_color.rgb, ring_band);
	float heartwood = 1.0 - smoothstep(0.0, 0.45, rw);
	base_col = mix(base_col, wood_ring_color.rgb * vec3(1.01, 0.96, 0.90), heartwood * 0.28);
	base_col = mix(base_col, bark_rim_color.rgb, smoothstep(0.86, 0.96, r));

	vec3 emit_col = vec3(0.0);
	float final_alpha = alpha_override;
	vec2 delta = world_pos.xz - collapse_center.xz;
	float dist = length(delta);

	if (collapse_active > 0.5) {
		vec2 cr = cr_eval_collapse(world_pos.xz, collapse_center.xz, collapse_radius, sim_time);
		if (cr.x > 0.5) {
			float luma = dot(base_col, vec3(0.299, 0.587, 0.114));
			vec3 gray = mix(vec3(luma * 0.35), collapsed_tint.rgb, 0.65);
			vec2 grid = abs(fract(world_pos.xz * 0.5 - 0.5) - 0.5) / max(fwidth(world_pos.xz * 0.5), vec2(0.001));
			float line = 1.0 - min(min(grid.x, grid.y), 1.0);
			float grid_mask = smoothstep(0.55, 0.95, line) * 0.45;
			base_col = mix(gray, wireframe_color.rgb, grid_mask);
			emit_col += wireframe_color.rgb * grid_mask * 0.35;
		} else if (cr.y > 0.5) {
			base_col = CR_SOLID_RED;
			emit_col = CR_SOLID_RED * 0.9;
		}
	}

	if (!immune_to_warp_dissolve && warp_phase > 0.001) {
		float w = warp_phase <= 1.0 ? warp_phase : (2.0 - warp_phase);
		vec2 cell = floor(world_pos.xz * 1.5);
		float n = hash21(cell);
		float shimmer = sin(dist * 1.2 - sim_time * 10.0) * 0.5 + 0.5;
		vec3 refract_col = mix(vec3(0.25, 0.75, 1.0), vec3(0.85, 0.45, 1.0), shimmer);
		base_col = mix(base_col, refract_col, w * 0.65);
		emit_col += refract_col * w * 0.85;
		if (n < w * 0.92) {
			discard;
		}
	}

	if (final_alpha < 0.99) {
		vec2 px = floor(FRAGCOORD.xy);
		float checker = mod(px.x + px.y, 2.0);
		if (checker > 0.5 || final_alpha < 0.15) {
			discard;
		}
	}

	ALBEDO = base_col;
	EMISSION = emit_col;
	ROUGHNESS = roughness_val;
}

void light() {
	sl_light(
		ALBEDO, dot(NORMAL, LIGHT), LIGHT_COLOR, ATTENUATION, LIGHT_IS_DIRECTIONAL,
		terminator, softness,
		world_shadow_dark.rgb, world_shadow_light.rgb,
		lit_base_color.rgb, lit_highlight_color.rgb,
		1.8, 1.5, shadow_saturation, shadow_hue_shift, 0.35, 0.0,
		DIFFUSE_LIGHT
	);
}
