shader_type spatial;
render_mode cull_back, ambient_light_disabled, specular_disabled;

#include "res://shaders/stylized_light.gdshaderinc"

// Core 2-tone cel shading parameters
uniform vec4 base_color : source_color = vec4(0.49, 0.91, 0.74, 1.0);
uniform vec4 shadow_tint : source_color = vec4(0.28, 0.60, 0.62, 1.0);
uniform float shadow_hue_shift : hint_range(0.0, 1.0) = 0.58;
uniform float terminator : hint_range(-0.4, 0.5) = 0.08;
uniform float softness : hint_range(0.002, 0.25) = 0.010;

// Fine-grained vertical & environment gradients layered onto the 2-tone base
uniform vec4 top_gradient_tint : source_color = vec4(0.70, 0.98, 0.82, 1.0);
uniform vec4 bottom_gradient_tint : source_color = vec4(0.32, 0.76, 0.62, 1.0);
uniform vec4 ground_bounce_color : source_color = vec4(0.56, 0.86, 0.34, 1.0);
uniform float ground_bounce_strength : hint_range(0.0, 1.0) = 0.36;
uniform vec4 sky_tint : source_color = vec4(0.76, 0.96, 1.0, 1.0);
uniform vec4 rim_color : source_color = vec4(0.84, 1.0, 0.90, 1.0);
uniform float rim_strength : hint_range(0.0, 1.0) = 0.42;
uniform float spec_strength : hint_range(0.0, 1.0) = 0.72;

varying float v_height_t;
varying vec3 v_world_normal;

void vertex() {
	v_height_t = clamp(UV.y, 0.0, 1.0);
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 wn = normalize(v_world_normal);

	// 1. Vertical body gradient: richer lower belly -> fresh mid -> brighter warm-mint crown
	float low_w = 1.0 - smoothstep(0.0, 0.46, v_height_t);
	float top_w = smoothstep(0.42, 0.96, v_height_t);
	vec3 col = mix(base_color.rgb, bottom_gradient_tint.rgb, low_w * 0.48);
	col = mix(col, top_gradient_tint.rgb, top_w * 0.38);

	// 2. Subtle upper sky/ambient tint on the crown facing upward
	float sky_w = smoothstep(0.22, 0.95, wn.y) * smoothstep(0.30, 0.92, v_height_t);
	col = mix(col, col * mix(vec3(1.0), sky_tint.rgb * 1.12, 0.55), sky_w * 0.36);

	// 3. Meadow / ground bounce tint along the resting bottom & lower curve
	float down_face = clamp(dot(wn, vec3(0.0, -1.0, 0.0)) * 0.7 + 0.3, 0.0, 1.0);
	float low_band = 1.0 - smoothstep(0.0, 0.38, v_height_t);
	float bounce_mask = low_band * down_face * ground_bounce_strength;
	col = mix(col, ground_bounce_color.rgb, bounce_mask * 0.55);

	ALBEDO = clamp(col, vec3(0.0), vec3(1.0));
	ROUGHNESS = 0.22;
	// Subtle translucent jelly bounce glow at the lower rim so it stays lively in shadow
	EMISSION = ground_bounce_color.rgb * bounce_mask * 0.14;
}

void light() {
	vec3 safe_albedo = max(ALBEDO, vec3(0.004));
	float ndl = dot(NORMAL, LIGHT);
	float energy = max(max(LIGHT_COLOR.r, LIGHT_COLOR.g), LIGHT_COLOR.b);

	if (LIGHT_IS_DIRECTIONAL) {
		// Crisp 2-tone cel split (lit vs shadow)
		float lit = smoothstep(terminator - softness, terminator + softness, ndl)
			* smoothstep(0.48, 0.52, ATTENUATION);

		// Subtle intra-band tonal lift so each cel band still reads round and plump
		float lit_curve = smoothstep(terminator, 0.95, ndl) * 0.10;
		vec3 sun_hue = LIGHT_COLOR / max(energy, 1e-4);
		vec3 lit_irr = (vec3(1.02) + vec3(lit_curve)) * mix(vec3(1.0), sun_hue, 0.22) * clamp(energy, 0.78, 1.25);

		// Vibrant stylized shadow: blend custom slime shadow_tint with world cool shadow
		vec3 world_sh = mix(world_shadow_dark.rgb, world_shadow_light.rgb, smoothstep(-0.85, terminator, ndl));
		vec3 target_shadow_tone = mix(world_sh, shadow_tint.rgb, 0.55);
		vec3 shade_col = sl_shade(ALBEDO, target_shadow_tone, shadow_hue_shift, 1.18);
		// Keep a fresh translucent teal-mint bounce inside the shadow band
		shade_col = mix(shade_col, ALBEDO * shadow_tint.rgb * 1.18, 0.28);
		vec3 shade_irr = shade_col / safe_albedo;

		DIFFUSE_LIGHT += mix(shade_irr, lit_irr, lit);

		// Crisp stepped toon specular pill on the upper lit dome
		vec3 half_v = normalize(LIGHT + VIEW);
		float ndh = max(dot(NORMAL, half_v), 0.0);
		float spec_pill = smoothstep(0.925, 0.952, ndh) * lit * smoothstep(0.30, 0.68, v_height_t);

		// Clean translucent-jelly fresnel rim along the lit upper silhouette
		float fresnel = pow(1.0 - max(dot(NORMAL, VIEW), 0.0), 3.0);
		float rim_band = smoothstep(0.28, 0.52, fresnel) * lit * smoothstep(0.16, 0.66, v_height_t);

		vec3 highlights = rim_color.rgb * rim_band * rim_strength * 0.52
			+ vec3(0.96, 1.0, 0.98) * spec_pill * spec_strength * 0.68;
		DIFFUSE_LIGHT += highlights / safe_albedo;
	} else {
		if (ATTENUATION > 0.0 && energy > 0.0) {
			float lit = smoothstep(-softness * 2.0, softness * 2.0, ndl);
			float reach = pow(smoothstep(0.0, 1.0, ATTENUATION), 1.35);
			DIFFUSE_LIGHT += LIGHT_COLOR * lit * reach * 0.45;
		}
	}
}
