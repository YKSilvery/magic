shader_type spatial;
render_mode cull_back, blend_mix, ambient_light_disabled, specular_disabled;

#include "res://shaders/stylized_light.gdshaderinc"
#include "res://shaders/frost_overlay.gdshaderinc"

// Transparent binary 2-tone cel shader for glass bottles & brewing liquid.
uniform vec4 albedo_color : source_color = vec4(0.75, 0.92, 1.0, 0.45);
uniform vec4 emission_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float emission_strength : hint_range(0.0, 4.0) = 0.0;
uniform float terminator : hint_range(-0.5, 0.5) = 0.08;
uniform float softness : hint_range(0.001, 0.1) = 0.008;
uniform float shadow_hue_shift : hint_range(0.0, 1.0) = 0.45;
uniform float shadow_saturation : hint_range(0.8, 1.6) = 1.18;
uniform float spec_strength : hint_range(0.0, 1.0) = 0.55;
uniform float rim_strength : hint_range(0.0, 1.0) = 0.35;
uniform float frost_amount : hint_range(0.0, 1.0) = 0.0;

varying vec3 v_local_pos;
varying vec3 v_local_normal;

void vertex() {
	vec3 obj_scale = vec3(
		length(MODEL_MATRIX[0].xyz),
		length(MODEL_MATRIX[1].xyz),
		length(MODEL_MATRIX[2].xyz)
	);
	v_local_pos = VERTEX * obj_scale;
	v_local_normal = NORMAL;
}

void fragment() {
	ALBEDO = albedo_color.rgb;
	ALPHA = albedo_color.a;
	ROUGHNESS = 0.2;
	if (emission_strength > 0.001) {
		EMISSION = emission_color.rgb * emission_strength;
	}
	float frost_mask = apply_frost_overlay(ALBEDO, EMISSION, ROUGHNESS, v_local_pos, v_local_normal, frost_amount);
	ALPHA = mix(ALPHA, max(ALPHA, 0.94), frost_mask);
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
		vec3 lit_irr = vec3(1.04)
			* mix(vec3(1.0), sun_hue, sun_tint_w)
			* world_env_tint.rgb
			* clamp(energy, 0.24, 1.22);

		vec3 shadow_tone = mix(ws_dark, ws_light, 0.45);
		vec3 shade_col = sl_shade(ALBEDO, shadow_tone, shadow_hue_shift, shadow_saturation)
			* mix(vec3(1.0), world_env_tint.rgb, mix(0.88, 0.35, daylight));
		vec3 shade_irr = shade_col / safe_albedo;

		DIFFUSE_LIGHT += mix(shade_irr, lit_irr, lit);

		vec3 half_v = normalize(LIGHT + VIEW);
		float ndh = max(dot(NORMAL, half_v), 0.0);
		float spec_band = smoothstep(0.90, 0.925, ndh) * lit;

		float fresnel = pow(1.0 - max(dot(NORMAL, VIEW), 0.0), 2.5);
		float rim_band = smoothstep(0.32, 0.42, fresnel) * lit;

		vec3 hi_tint = clamp(energy, 0.25, 1.2) * mix(vec3(1.0), sun_hue, 0.6) * world_env_tint.rgb;
		vec3 accents = vec3(1.0, 1.0, 1.0) * (spec_band * spec_strength * 0.55 + rim_band * rim_strength * 0.35) * hi_tint;
		DIFFUSE_LIGHT += accents / safe_albedo;
	} else {
		sl_point_light(ALBEDO, ndl, LIGHT_COLOR, ATTENUATION, DIFFUSE_LIGHT);
	}
}
