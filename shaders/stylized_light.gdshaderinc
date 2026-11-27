// Stylized illustrated two-tone + fresh-hue shadow lighting model.
// Inspired by tgj-26's decorations_light.gdshaderinc:
// 1. Crisp two-tone form split (sun NdotL + cast shadow attenuation).
// 2. Curved per-side gradients (dark_shadow -> light_shadow, lit_base -> lit_highlight).
// 3. Hue-shifted, saturation-lifted shadows (HSV) so shadows stay fresh & vibrant
//    (cool sky-blue / cyan / periwinkle) instead of muddy desaturated grey.
// 4. Soft-light sun hue tint so lit surfaces never blow out to chalky white.

global uniform vec4 world_shadow_dark : source_color;
global uniform vec4 world_shadow_light : source_color;

vec3 sl_tone(vec3 c) {
	return pow(max(c, vec3(0.0)), vec3(1.0 / 2.2));
}

float sl_luma(vec3 c) {
	return dot(c, vec3(0.299, 0.587, 0.114));
}

vec3 sl_rgb2hsv(vec3 c) {
	vec4 k = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
	vec4 p = mix(vec4(c.bg, k.wz), vec4(c.gb, k.xy), step(c.b, c.g));
	vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
	float d = q.x - min(q.w, q.y);
	return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + 1e-10)), d / (q.x + 1e-10), q.x);
}

vec3 sl_hsv2rgb(vec3 c) {
	vec3 p = abs(fract(c.xxx + vec3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
	return c.z * mix(vec3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
}

// Fresh cool shadow without purple/magenta HSV wrap artifacts:
// Tints the shaded albedo with the world's cool sky shadow tone while keeping
// warm browns earthy and greens cool blue-green.
vec3 sl_shade(vec3 albedo, vec3 tone, float hue_shift, float saturation) {
	vec3 tone_lin = pow(clamp(tone, 0.0, 1.0), vec3(2.2));
	// Normalize shadow tone brightness into a clean multiplicative tint (~0.48..0.72)
	float t_luma = max(sl_luma(tone_lin), 0.08);
	vec3 cool_tint = clamp(tone_lin / max(t_luma, 0.35), vec3(0.45), vec3(1.15));
	float shadow_val = mix(0.46, 0.70, clamp(sl_luma(tone), 0.0, 1.0));
	vec3 mult_shadow = albedo * mix(vec3(1.0), cool_tint, clamp(hue_shift, 0.0, 0.85)) * shadow_val;
	// Albedo-scaled sky-bounce fill: keeps shadows fresh on grass/metal while ensuring
	// dark albedos (e.g. tree bark) NEVER become brighter in shadow than on the lit side.
	float a_luma = sl_luma(albedo);
	vec3 sky_fill = tone_lin * min(a_luma * 0.16, 0.028) * clamp(saturation, 0.6, 1.35);
	vec3 out_col = mult_shadow + sky_fill;
	float out_luma = sl_luma(out_col);
	float max_luma = a_luma * 0.72;
	if (out_luma > max_luma && out_luma > 1e-5) {
		out_col *= max_luma / out_luma;
	}
	return clamp(out_col, vec3(0.0), vec3(1.0));
}

vec3 sl_soft_light(vec3 base, vec3 blend) {
	base = clamp(base, 0.0, 1.0);
	return (1.0 - 2.0 * blend) * base * base + 2.0 * blend * base;
}

vec3 sl_hue_blend(vec3 light_color, float strength) {
	float peak = max(max(light_color.r, light_color.g), max(light_color.b, 1e-4));
	vec3 hue = light_color / peak;
	hue /= max(dot(hue, vec3(1.0 / 3.0)), 1e-4);
	return clamp(vec3(0.5) + (hue - 1.0) * 0.5 * strength, 0.0, 1.0);
}

float sl_lit_gradient(float t, float power) {
	return pow(smoothstep(0.0, 1.0, clamp(t, 0.0, 1.0)), power);
}

float sl_shadow_gradient(float t, float power) {
	return 1.0 - pow(1.0 - smoothstep(0.0, 1.0, clamp(t, 0.0, 1.0)), power);
}

void sl_light(
		vec3 albedo, float ndl, vec3 light_color, float attenuation, bool directional,
		float terminator, float softness,
		vec3 dark_shadow_srgb, vec3 light_shadow_srgb,
		vec3 lit_base_srgb, vec3 lit_highlight_srgb,
		float lit_power, float shadow_power,
		float shadow_saturation, float shadow_hue_shift, float light_tint, float glint,
		inout vec3 diffuse) {
	// NOTE: In Godot 4 spatial shaders, DIFFUSE_LIGHT is automatically multiplied by ALBEDO
	// by the engine at the end of the lighting pass (final = ALBEDO * DIFFUSE_LIGHT + ...).
	// Therefore, DIFFUSE_LIGHT must store pure irradiance (NOT pre-multiplied by albedo),
	// so lit colors match Color Ramps / albedo 1:1 without squaring albedo!
	float energy = max(max(light_color.r, light_color.g), light_color.b);
	if (!directional && (attenuation <= 0.0 || energy <= 0.0)) {
		return;
	}
	vec3 dark_shadow = sl_tone(dark_shadow_srgb);
	vec3 light_shadow = sl_tone(light_shadow_srgb);
	vec3 lit_base = sl_tone(lit_base_srgb);
	vec3 lit_highlight = sl_tone(lit_highlight_srgb);
	vec3 safe_albedo = max(albedo, vec3(0.004));
	vec3 sun_hue = light_color / max(energy, 1e-4);

	if (directional) {
		float lit = smoothstep(terminator - softness, terminator + softness, ndl)
			* smoothstep(0.48, 0.52, attenuation);
		float g_lit = sl_lit_gradient((ndl - terminator) / max(1.0 - terminator, 1e-3), lit_power);
		float g_shadow = sl_shadow_gradient((ndl + 1.0) / max(terminator + 1.0, 1e-3), shadow_power);
		g_lit = max(min(g_lit * (1.0 + max(energy - 1.0, 0.0) * 0.35), 1.0), glint);

		vec3 tint = mix(vec3(1.0), sun_hue, clamp(light_tint, 0.0, 1.0));
		vec3 lit_irr = mix(lit_base, lit_highlight, g_lit) * tint * clamp(energy, 0.70, 1.35);
		vec3 shade_col = sl_shade(albedo, mix(dark_shadow, light_shadow, g_shadow), shadow_hue_shift, shadow_saturation);
		vec3 shade_irr = shade_col / safe_albedo;
		diffuse += mix(shade_irr, lit_irr, lit);
	} else {
		float lit = smoothstep(-softness * 2.0, softness * 2.0, ndl);
		float reach = pow(smoothstep(0.0, 1.0, attenuation), 1.4);
		float strength = clamp(reach * energy * 0.45, 0.0, 1.0);
		float g_lit = sl_lit_gradient(ndl, lit_power) * reach;
		float g_shadow = sl_shadow_gradient(ndl + 1.0, shadow_power);

		vec3 tint = mix(vec3(1.0), sun_hue, 0.55);
		vec3 lit_irr = mix(lit_base, lit_highlight, g_lit) * tint;
		vec3 shade_col = sl_shade(albedo, mix(dark_shadow, light_shadow, g_shadow), shadow_hue_shift, shadow_saturation);
		vec3 shade_irr = shade_col / safe_albedo;
		vec3 target = mix(shade_irr, lit_irr, lit);
		float weight = strength * mix(0.35, 1.0, lit);
		diffuse = mix(diffuse, max(diffuse, target), weight);
	}
}
