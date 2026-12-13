shader_type spatial;
render_mode unshaded, cull_disabled;

global uniform float sim_time;
uniform vec4 deep_color : source_color = vec4(0.025, 0.38, 0.78, 1.0);
uniform vec4 shimmer_color : source_color = vec4(0.12, 0.72, 0.94, 1.0);
uniform vec4 rim_color : source_color = vec4(0.55, 0.95, 1.0, 1.0);

void vertex() {
	VERTEX.z += 0.025 * sin(UV.y * 8.0 - sim_time * 1.8) * sin(UV.x * 3.14159);
}

void fragment() {
	vec2 p = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y);
	// Vertical jambs rise from the steps and taper into a round arch.
	float crown = max(p.y - 0.59, 0.0) / 0.41;
	float half_width = (0.64 + 0.32 * smoothstep(0.05, 0.55, p.y)) * sqrt(max(0.0, 1.0 - crown * crown));
	float ripple = 0.012 * sin(p.y * 19.0 - sim_time * 2.4);
	float edge = min(half_width - abs(p.x) + ripple, min(p.y, 1.0 - p.y) * 2.2);
	if (edge < 0.0) { discard; }
	float rim = 1.0 - smoothstep(0.0, 0.072, edge);
	float wave = sin(p.x * 6.0 + sin(p.y * 9.0 - sim_time) + p.y * 14.0 - sim_time * 2.0);
	float shimmer = smoothstep(0.58, 1.0, wave);
	ALBEDO = mix(deep_color.rgb, shimmer_color.rgb, shimmer * 0.55);
	ALBEDO = mix(ALBEDO, rim_color.rgb, rim);
	ALPHA = 0.54 + rim * 0.40 + shimmer * 0.06;
}
