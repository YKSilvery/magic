shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never;

uniform vec4 core_color : source_color = vec4(1.0, 0.96, 0.92, 1.0);
uniform vec4 glow_color : source_color = vec4(1.0, 0.14, 0.18, 1.0);
uniform float intensity : hint_range(0.0, 6.0) = 1.8;
uniform float falloff_power : hint_range(0.5, 6.0) = 2.0;
uniform float core_bias : hint_range(0.0, 1.0) = 0.45;
uniform float scroll_speed : hint_range(-40.0, 40.0) = 16.0;
uniform float beam_length : hint_range(0.1, 60.0) = 8.0;
uniform float alpha_scale : hint_range(0.0, 1.0) = 1.0;

void fragment() {
	float view_dot = clamp(abs(dot(normalize(NORMAL), normalize(VIEW))), 0.0, 1.0);
	float radial = pow(view_dot, falloff_power);

	// Fast scrolling plasma bands along the beam length
	float along = UV.y * max(beam_length, 0.5);
	float wave_a = 0.5 + 0.5 * sin(along * 6.5 - TIME * scroll_speed);
	float wave_b = 0.5 + 0.5 * sin(along * 15.0 - TIME * (scroll_speed * 1.65) + UV.x * 12.566);
	float energy = 0.80 + 0.14 * wave_a + 0.10 * wave_b;

	// High-frequency electric shimmer
	float flicker = 0.94 + 0.06 * sin(TIME * 52.0);

	float core_mask = smoothstep(1.0 - core_bias, 1.0, radial);
	vec3 col = mix(glow_color.rgb, core_color.rgb, core_mask);

	ALBEDO = col * intensity * energy * flicker * radial * alpha_scale;
	ALPHA = clamp(radial * alpha_scale, 0.0, 1.0);
}
