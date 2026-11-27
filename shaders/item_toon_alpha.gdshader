shader_type spatial;
render_mode cull_back, blend_mix, ambient_light_disabled, specular_disabled;

#include "res://shaders/stylized_light.gdshaderinc"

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

void fragment() {
	ALBEDO = albedo_color.rgb;
	ALPHA = albedo_color.a;
	ROUGHNESS = 0.2;
	if (emission_strength > 0.001) {
		EMISSION = emission_color.rgb * emission_strength;
	}
}

void light() {
	vec3 safe_albedo = max(ALBEDO, vec3(0.004));
	float ndl = dot(NORMAL, LIGHT);
	float energy = max(max(LIGHT_COLOR.r, LIGHT_COLOR.g), LIGHT_COLOR.b);

	vec3 ws_dark = length(world_shadow_dark.rgb) > 0.01 ? world_shadow_dark.rgb : vec3(0.28, 0.38, 0.56);
	vec3 ws_light = length(world_shadow_light.rgb) > 0.01 ? world_shadow_light.rgb : vec3(0.42, 0.54, 0.70);

	if (LIGHT_IS_DIRECTIONAL) {
		float lit = smoothstep(terminator - softness, terminator + softness, ndl)
			* smoothstep(0.48, 0.52, ATTENUATION);

		vec3 sun_hue = LIGHT_COLOR / max(energy, 1e-4);
		vec3 lit_irr = vec3(1.04) * mix(vec3(1.0), sun_hue, 0.18) * clamp(energy, 0.80, 1.22);

		vec3 shadow_tone = mix(ws_dark, ws_light, 0.45);
		vec3 shade_col = sl_shade(ALBEDO, shadow_tone, shadow_hue_shift, shadow_saturation);
		vec3 shade_irr = shade_col / safe_albedo;

		DIFFUSE_LIGHT += mix(shade_irr, lit_irr, lit);

		vec3 half_v = normalize(LIGHT + VIEW);
		float ndh = max(dot(NORMAL, half_v), 0.0);
		float spec_band = smoothstep(0.90, 0.925, ndh) * lit;

		float fresnel = pow(1.0 - max(dot(NORMAL, VIEW), 0.0), 2.5);
		float rim_band = smoothstep(0.32, 0.42, fresnel);

		vec3 accents = vec3(1.0, 1.0, 1.0) * (spec_band * spec_strength * 0.55 + rim_band * rim_strength * 0.35);
		DIFFUSE_LIGHT += accents / safe_albedo;
	}
}
