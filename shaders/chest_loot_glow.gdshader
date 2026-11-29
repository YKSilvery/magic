shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, shadows_disabled;
uniform float strength = 1.0;

void fragment() {
	float edge = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), 2.0);
	ALBEDO = vec3(1.0, 0.96, 0.80);
	ALPHA = (0.06 + edge * 0.60) * strength;
}
