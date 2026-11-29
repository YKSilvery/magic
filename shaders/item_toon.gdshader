shader_type spatial;
render_mode cull_back, ambient_light_disabled, specular_disabled;

#include "res://shaders/stylized_light.gdshaderinc"
#include "res://shaders/collapse_ring.gdshaderinc"

// Universal crisp binary 2-tone cel shader for all 3D items, dropped loot,
// inventory 3D icons/previews, brewing vessels/ingredients, and crafting props.
uniform vec4 albedo_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 emission_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float emission_strength : hint_range(0.0, 4.0) = 0.0;
uniform float terminator : hint_range(-0.5, 0.5) = 0.08;
uniform float softness : hint_range(0.001, 0.1) = 0.008;
uniform float shadow_hue_shift : hint_range(0.0, 1.0) = 0.48;
uniform float shadow_saturation : hint_range(0.8, 1.6) = 1.20;
uniform float spec_strength : hint_range(0.0, 1.0) = 0.28;
uniform float rim_strength : hint_range(0.0, 1.0) = 0.20;
uniform float alpha_override : hint_range(0.0, 1.0) = 1.0;

uniform float collapse_decay : hint_range(0.0, 1.0) = 0.0;

instance uniform bool world_fixture = false;
global uniform float sim_time;
varying vec2 world_xz;

void vertex() {
	world_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	if (alpha_override < 0.99) {
		vec2 px = floor(FRAGCOORD.xy);
		float checker = mod(px.x + px.y, 2.0);
		if (checker > 0.5 || alpha_override < 0.15) {
			discard;
		}
	}
	ALBEDO = mix(albedo_color.rgb, cr_collapsed_color(albedo_color.rgb), collapse_decay);
	float glow = 1.0 - collapse_decay;
	if (world_fixture && collapse_active > 0.5) {
		vec2 frontier = cr_eval_collapse(world_xz, collapse_center.xz, collapse_radius, sim_time);
		if (frontier.x > 0.5) {
			ALBEDO = cr_collapsed_color(ALBEDO);
			glow = 0.0;
		} else if (frontier.y > 0.5) {
			ALBEDO = CR_SOLID_RED;
		}
	}
	ROUGHNESS = 0.5;
	if (emission_strength > 0.001) {
		EMISSION = emission_color.rgb * emission_strength * glow;
	}
}

void light() {
	vec3 safe_albedo = max(ALBEDO, vec3(0.004));
	float ndl = dot(NORMAL, LIGHT);
	float energy = max(max(LIGHT_COLOR.r, LIGHT_COLOR.g), LIGHT_COLOR.b);

	vec3 ws_dark = length(world_shadow_dark.rgb) > 0.01 ? world_shadow_dark.rgb : vec3(0.28, 0.38, 0.56);
	vec3 ws_light = length(world_shadow_light.rgb) > 0.01 ? world_shadow_light.rgb : vec3(0.42, 0.54, 0.70);

	if (LIGHT_IS_DIRECTIONAL) {
		// Strict binary 2-tone lit / shadow split (both form shadow and cast shadow)
		float lit = smoothstep(terminator - softness, terminator + softness, ndl)
			* smoothstep(0.48, 0.52, ATTENUATION);

		vec3 sun_hue = LIGHT_COLOR / max(energy, 1e-4);
		vec3 lit_irr = vec3(1.03) * mix(vec3(1.0), sun_hue, 0.18) * clamp(energy, 0.80, 1.22);

		vec3 shadow_tone = mix(ws_dark, ws_light, 0.45);
		vec3 shade_col = sl_shade(ALBEDO, shadow_tone, shadow_hue_shift, shadow_saturation);
		vec3 shade_irr = shade_col / safe_albedo;

		DIFFUSE_LIGHT += mix(shade_irr, lit_irr, lit);

		// Crisp binary specular highlight & subtle rim on lit side only
		vec3 half_v = normalize(LIGHT + VIEW);
		float ndh = max(dot(NORMAL, half_v), 0.0);
		float spec_band = smoothstep(0.915, 0.935, ndh) * lit;

		float fresnel = pow(1.0 - max(dot(NORMAL, VIEW), 0.0), 3.0);
		float rim_band = smoothstep(0.36, 0.46, fresnel) * lit;

		vec3 accents = vec3(1.0, 0.99, 0.95) * (spec_band * spec_strength * 0.42 + rim_band * rim_strength * 0.28);
		DIFFUSE_LIGHT += accents / safe_albedo;
	} else if (ATTENUATION > 0.0 && energy > 0.0) {
		float lit = smoothstep(-softness * 2.0, softness * 2.0, ndl);
		float reach = step(0.18, ATTENUATION);
		DIFFUSE_LIGHT += LIGHT_COLOR * lit * reach * 0.40;
	}
}
