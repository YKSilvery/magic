shader_type spatial;
render_mode unshaded, depth_draw_never, cull_disabled, shadows_disabled;

varying flat float opacity;

void vertex() {
	opacity = INSTANCE_CUSTOM.r;
}

void fragment() {
	float edge = length(UV - vec2(0.5));
	// A translucent black footprint preserves the hue of the surface below.
	ALBEDO = vec3(0.0);
	ALPHA = (1.0 - smoothstep(0.40, 0.50, edge)) * opacity;
}
