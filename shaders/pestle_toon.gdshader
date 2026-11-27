shader_type spatial;
render_mode cull_back, ambient_light_disabled, specular_disabled;

// Clean 2-tone cel shader for the brewing minigame pestle (handle & grinding head)
uniform vec4 base_color : source_color = vec4(0.76, 0.56, 0.36, 1.0);
uniform vec4 top_tint : source_color = vec4(0.88, 0.70, 0.48, 1.0);
uniform vec4 bottom_tint : source_color = vec4(0.56, 0.38, 0.24, 1.0);
uniform vec4 shadow_tint : source_color = vec4(0.42, 0.32, 0.36, 1.0);
uniform float terminator : hint_range(-0.4, 0.5) = 0.08;
uniform float softness : hint_range(0.002, 0.25) = 0.010;
uniform vec4 rim_color : source_color = vec4(1.0, 0.93, 0.80, 1.0);
uniform float rim_strength : hint_range(0.0, 1.0) = 0.34;
uniform float spec_strength : hint_range(0.0, 1.0) = 0.38;

varying float v_uv_y;

void vertex() {
	v_uv_y = clamp(1.0 - UV.y, 0.0, 1.0);
}

void fragment() {
	// Subtle vertical material tone gradient (warmer/brighter upper grip -> deeper lower end)
	float low_w = 1.0 - smoothstep(0.0, 0.50, v_uv_y);
	float top_w = smoothstep(0.48, 1.0, v_uv_y);
	vec3 col = mix(base_color.rgb, bottom_tint.rgb, low_w * 0.42);
	col = mix(col, top_tint.rgb, top_w * 0.32);

	ALBEDO = clamp(col, vec3(0.0), vec3(1.0));
	ROUGHNESS = 0.45;
}

void light() {
	vec3 safe_albedo = max(ALBEDO, vec3(0.004));
	float ndl = dot(NORMAL, LIGHT);
	float energy = max(max(LIGHT_COLOR.r, LIGHT_COLOR.g), LIGHT_COLOR.b);

	if (LIGHT_IS_DIRECTIONAL) {
		// Crisp 2-tone cel split
		float lit = smoothstep(terminator - softness, terminator + softness, ndl)
			* smoothstep(0.48, 0.52, ATTENUATION);

		vec3 lit_irr = vec3(1.04 + smoothstep(terminator, 0.95, ndl) * 0.08) * clamp(energy, 0.78, 1.25);
		vec3 shade_col = ALBEDO * shadow_tint.rgb * 1.12;
		vec3 shade_irr = shade_col / safe_albedo;

		DIFFUSE_LIGHT += mix(shade_irr, lit_irr, lit);

		// Crisp stepped toon highlight + warm rim on the lit side
		vec3 half_v = normalize(LIGHT + VIEW);
		float ndh = max(dot(NORMAL, half_v), 0.0);
		float spec_band = smoothstep(0.89, 0.93, ndh) * lit;

		float fresnel = pow(1.0 - max(dot(NORMAL, VIEW), 0.0), 3.0);
		float rim_band = smoothstep(0.32, 0.56, fresnel) * lit;

		vec3 accents = rim_color.rgb * rim_band * rim_strength * 0.45
			+ rim_color.rgb * spec_band * spec_strength * 0.42;
		DIFFUSE_LIGHT += accents / safe_albedo;
	} else if (ATTENUATION > 0.0 && energy > 0.0) {
		float lit = smoothstep(-softness * 2.0, softness * 2.0, ndl);
		float reach = pow(smoothstep(0.0, 1.0, ATTENUATION), 1.35);
		DIFFUSE_LIGHT += LIGHT_COLOR * lit * reach * 0.40;
	}
}
