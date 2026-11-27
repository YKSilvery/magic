shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never;

// Depth-tested 1:1 silhouette mask rendered into outline_mask_viewport (Layer 20, render_priority = 60)
// after the world depth pass and fullscreen black color-clear quad.
// A tiny world-space bias toward the camera ensures the mask passes depth test against
// its own source mesh while remaining strictly occluded by terrain, floors, and walls in front.
uniform float depth_bias = 0.035;

void vertex() {
	vec3 cam_dir_world = normalize(INV_VIEW_MATRIX[2].xyz);
	VERTEX += (inverse(MODEL_MATRIX) * vec4(cam_dir_world * depth_bias, 0.0)).xyz;
}

void fragment() {
	ALBEDO = vec3(1.0);
	ALPHA = 1.0;
}
