shader_type spatial;
render_mode unshaded, blend_mix, depth_test_disabled, depth_draw_never, cull_disabled;

// Fullscreen color-buffer clear quad rendered in outline_mask_viewport (Layer 20, render_priority = 50)
// AFTER opaque/world geometry has populated the hardware depth buffer, and BEFORE HoverOutlineMesh
// clones (render_priority = 60) render with hardware depth testing enabled.
void vertex() {
	POSITION = vec4(VERTEX.xy, 0.5, 1.0);
}

void fragment() {
	ALBEDO = vec3(0.0);
	ALPHA = 1.0;
}
