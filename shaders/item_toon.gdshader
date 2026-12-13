shader_type spatial;
render_mode cull_back, ambient_light_disabled, specular_disabled;

#include "res://shaders/stylized_light.gdshaderinc"
#include "res://shaders/collapse_ring.gdshaderinc"
#include "res://shaders/frost_overlay.gdshaderinc"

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
uniform float hit_flash : hint_range(0.0, 1.0) = 0.0;
uniform float frost_amount : hint_range(0.0, 1.0) = 0.0;

instance uniform bool world_fixture = false;
global uniform float sim_time;
varying vec2 world_xz;
varying vec3 v_local_pos;
varying vec3 v_local_normal;

void vertex() {
	world_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
	vec3 obj_scale = vec3(
		length(MODEL_MATRIX[0].xyz),
		length(MODEL_MATRIX[1].xyz),
		length(MODEL_MATRIX[2].xyz)
	);
	v_local_pos = VERTEX * clamp(obj_scale, vec3(0.25), vec3(4.0));
	v_local_normal = normalize(NORMAL);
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
		// Strict binary 2-tone lit / shadow split (both form shadow and cast shadow)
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

		// Crisp binary specular highlight & subtle rim on lit side only
		float frosted = clamp((0.5 - ROUGHNESS) / 0.40, 0.0, 1.0);
		vec3 half_v = normalize(LIGHT + VIEW);
		float ndh = max(dot(NORMAL, half_v), 0.0);
		float spec_band = smoothstep(mix(0.915, 0.895, frosted), mix(0.935, 0.912, frosted), ndh) * lit;

		float fresnel = pow(1.0 - max(dot(NORMAL, VIEW), 0.0), 3.0);
		float rim_band = smoothstep(0.36, 0.46, fresnel) * lit;

		vec3 hi_tint = clamp(energy, 0.25, 1.2) * mix(vec3(1.0), sun_hue, 0.6) * world_env_tint.rgb;
		vec3 accent_col = mix(vec3(1.0, 0.99, 0.95), vec3(0.82, 0.96, 1.0), frosted);
		float eff_spec = mix(spec_strength, max(spec_strength, 0.68), frosted);
		float eff_rim = mix(rim_strength, max(rim_strength, 0.44), frosted);
		vec3 accents = accent_col * (spec_band * eff_spec * 0.42 + rim_band * eff_rim * 0.28) * hi_tint;
		DIFFUSE_LIGHT += accents / safe_albedo;
	} else {
		sl_point_light(ALBEDO, ndl, LIGHT_COLOR, ATTENUATION, DIFFUSE_LIGHT);
	}
}
