shader_type spatial;
render_mode unshaded, cull_front, blend_add, depth_draw_never, shadows_disabled;

uniform float strength : hint_range(0.0, 1.0) = 1.0;

void vertex() {
	// Expand in view space so all item sizes get the same silhouette width.
	vec3 view_pos = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 outward = (MODELVIEW_NORMAL_MATRIX * NORMAL).xy;
	view_pos.xy += outward / max(length(outward), 0.001) * 0.095;
	POSITION = PROJECTION_MATRIX * vec4(view_pos, 1.0);
}

void fragment() {
	ALBEDO = vec3(1.0, 0.92, 0.64);
	ALPHA = 0.88 * strength;
}
