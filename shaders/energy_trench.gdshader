shader_type spatial;
// Glowing conduit inlay of the ancient energy trench (古代导能沟槽).
// UV.x = metres along the trench measured from the chest end, UV.y = 0..1 across the channel.
render_mode unshaded, cull_disabled, depth_draw_opaque, shadows_disabled;

uniform vec4 base_color : source_color = vec4(0.13, 0.08, 0.07, 1.0);
uniform vec4 glow_color : source_color = vec4(1.0, 0.20, 0.16, 1.0);
uniform vec4 pulse_color : source_color = vec4(1.0, 0.88, 0.62, 1.0);
uniform float idle_strength = 0.32;
uniform float flow_speed = 0.55;
uniform float flow_spacing = 1.45;
uniform float pulse_head = -100.0;
uniform float pulse_strength = 0.0;
uniform float pulse_tail = 1.4;
uniform float energized = 0.0;

void fragment() {
	float d = UV.x;
	float across = abs(UV.y - 0.5) * 2.0;
	float core = 1.0 - smoothstep(0.30, 1.0, across);
	// Slow faint flow from the chest toward the pillar while dormant.
	float wave = 0.5 + 0.5 * sin((d - TIME * flow_speed) / flow_spacing * 6.2831853);
	float idle = idle_strength * (0.30 + 0.70 * pow(wave, 5.0));
	// Bright travelling pulse: hot head with a fading trail behind it.
	float behind = pulse_head - d;
	float head = exp(-behind * behind * 5.0);
	float tail = behind > 0.0 ? exp(-behind / max(pulse_tail, 0.05)) : 0.0;
	float pulse = pulse_strength * (head * 2.4 + tail * 0.85);
	float live = energized * (0.55 + 0.25 * sin(TIME * 5.0 - d * 2.2));
	vec3 col = base_color.rgb;
	col += glow_color.rgb * (idle + live) * core;
	col += mix(glow_color.rgb, pulse_color.rgb, clamp(head, 0.0, 1.0)) * pulse * core;
	ALBEDO = col;
}
