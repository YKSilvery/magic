shader_type spatial;
render_mode cull_back, ambient_light_disabled, specular_disabled;

#include "res://shaders/stylized_light.gdshaderinc"

uniform vec4 albedo_color : source_color = vec4(0.84, 0.89, 0.94, 1.0);
uniform vec4 seam_color : source_color = vec4(0.64, 0.73, 0.84, 1.0);
uniform vec4 sheen_color : source_color = vec4(0.96, 0.99, 1.0, 1.0);
uniform float panel_scale : hint_range(0.2, 4.0) = 1.0;
uniform float seam_strength : hint_range(0.0, 1.0) = 0.38;
uniform float bevel_strength : hint_range(0.0, 1.0) = 0.22;
uniform float rivet_strength : hint_range(0.0, 1.0) = 0.0;
uniform float metallic_sheen : hint_range(0.0, 1.0) = 0.55;
uniform float alpha_override : hint_range(0.0, 1.0) = 1.0;
uniform vec4 emission_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float emission_strength : hint_range(0.0, 4.0) = 0.0;

uniform vec4 lit_base_color : source_color = vec4(0.98, 0.99, 1.0, 1.0);
uniform vec4 lit_highlight_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);

varying vec3 local_pos;
varying vec3 local_norm;

void vertex() {
	local_pos = VERTEX;
	local_norm = abs(NORMAL);
}

void fragment() {
	// Retro pixel-dither fade for roof/wall occlusion transparency
	if (alpha_override < 0.99) {
		vec2 px = floor(FRAGCOORD.xy);
		float checker = mod(px.x + px.y, 2.0);
		if (checker > 0.5 || alpha_override < 0.15) {
			discard;
		}
	}

	// Triplanar-style modular metallic panel seams, crisp bevel highlight & optional corner rivets
	vec2 puv = local_pos.xz;
	if (local_norm.x > local_norm.y && local_norm.x > local_norm.z) {
		puv = local_pos.zy;
	} else if (local_norm.z > local_norm.y && local_norm.z > local_norm.x) {
		puv = local_pos.xy;
	}

	vec2 grid = abs(fract(puv * panel_scale) - 0.5);
	float edge = max(grid.x, grid.y);
	float seam = smoothstep(0.468, 0.494, edge);
	float bevel = smoothstep(0.435, 0.462, edge) * (1.0 - seam);
	float rivet = 0.0;
	if (rivet_strength > 0.001) {
		float rivet_d = length(grid - vec2(0.405, 0.405));
		rivet = (1.0 - smoothstep(0.018, 0.036, rivet_d)) * rivet_strength;
	}
	float brushed = sin(puv.x * 26.0 + puv.y * 4.0) * 0.014;

	vec3 col = mix(albedo_color.rgb + vec3(brushed), seam_color.rgb, clamp(seam * seam_strength + rivet * 0.65, 0.0, 1.0));
	col += vec3(0.08, 0.09, 0.10) * bevel * bevel_strength;
	ALBEDO = clamp(col, vec3(0.0), vec3(1.0));
	ROUGHNESS = 0.32;
	if (emission_strength > 0.001) {
		EMISSION = emission_color.rgb * emission_strength;
	}
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	vec3 half_v = normalize(LIGHT + VIEW);
	float ndh = max(dot(NORMAL, half_v), 0.0);
	float lit_mask = smoothstep(0.09, 0.11, ndl) * smoothstep(0.36, 0.64, ATTENUATION);
	float spec_band = smoothstep(0.91, 0.935, ndh) * lit_mask;
	float fresnel = pow(1.0 - max(dot(NORMAL, VIEW), 0.0), 3.0) * 0.18 * lit_mask;
	float glint = clamp(spec_band * metallic_sheen + fresnel * metallic_sheen * 0.5, 0.0, 1.0);

	sl_light(
		ALBEDO, ndl, LIGHT_COLOR, ATTENUATION, LIGHT_IS_DIRECTIONAL,
		0.12, 0.010,
		world_shadow_dark.rgb, world_shadow_light.rgb,
		lit_base_color.rgb, lit_highlight_color.rgb,
		1.25, 1.45, 1.25, 0.65, 0.28, glint,
		DIFFUSE_LIGHT
	);
	if (LIGHT_IS_DIRECTIONAL) {
		DIFFUSE_LIGHT += sheen_color.rgb * spec_band * metallic_sheen * 0.24
			* LIGHT_COLOR * world_env_tint.rgb * clamp(world_daylight, 0.25, 1.0);
	}
}
