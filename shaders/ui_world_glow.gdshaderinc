// Camera-only subtle white glow for world-space UI indicators (no scene light emission, no shadows).
// shape_mode: 0 = radial dot + soft halo, 1 = ring + inner/outer soft halo, 2 = 3D core / soft edge aura
uniform int shape_mode : hint_range(0, 2) = 0;
uniform vec4 glow_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float core_radius : hint_range(0.05, 0.95) = 0.34;
uniform float ring_radius : hint_range(0.15, 0.85) = 0.56;
uniform float ring_thickness : hint_range(0.02, 0.25) = 0.085;
uniform float edge_softness : hint_range(0.005, 0.15) = 0.035;
uniform float core_alpha : hint_range(0.0, 1.0) = 0.95;
uniform float glow_strength : hint_range(0.0, 1.0) = 0.42;
uniform float glow_falloff : hint_range(1.0, 12.0) = 5.2;
uniform float pulse_alpha : hint_range(0.0, 1.5) = 1.0;

void fragment() {
	float alpha = 0.0;
	if (shape_mode == 0) {
		// Soft-glowing circular dot on a PlaneMesh/QuadMesh
		vec2 p = UV * 2.0 - 1.0;
		float d = length(p);
		float core = 1.0 - smoothstep(core_radius - edge_softness, core_radius + edge_softness, d);
		float t = clamp(1.0 - max(d - core_radius, 0.0) / max(1.0 - core_radius, 0.05), 0.0, 1.0);
		float glow = pow(t, 2.3) * glow_strength * (1.0 - smoothstep(0.90, 1.0, d));
		alpha = max(core * core_alpha, glow);
	} else if (shape_mode == 1) {
		// Crisp white ring with subtle soft inner/outer camera-only glow
		vec2 p = UV * 2.0 - 1.0;
		float d = length(p);
		float ring_d = abs(d - ring_radius);
		float core = 1.0 - smoothstep(ring_thickness - edge_softness, ring_thickness + edge_softness, ring_d);
		float outer_fade = 1.0 - smoothstep(0.86, 1.0, d);
		float glow = exp(-ring_d * glow_falloff) * glow_strength * outer_fade;
		alpha = max(core * core_alpha, glow);
	} else {
		// 3D arrow core or expanded translucent glow shell
		float ndv = abs(dot(normalize(NORMAL), normalize(VIEW)));
		float edge = pow(1.0 - clamp(ndv, 0.0, 1.0), 1.5);
		alpha = mix(core_alpha, max(core_alpha, glow_strength), edge);
	}

	ALBEDO = glow_color.rgb;
	ALPHA = clamp(alpha * pulse_alpha, 0.0, 1.0);
}
