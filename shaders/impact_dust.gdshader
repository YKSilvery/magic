shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;

global uniform vec4 world_env_tint : source_color;

// Billboard a small cluster of soft lobes, quantized in particle space so
// the silhouette stays attached to each mote as the camera turns.
varying flat float age;
varying flat float seed;
void vertex() {
	age = INSTANCE_CUSTOM.r;
	seed = INSTANCE_CUSTOM.g;
	mat4 facing = mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	facing[0].xyz *= length(MODEL_MATRIX[0].xyz);
	facing[1].xyz *= length(MODEL_MATRIX[1].xyz);
	MODELVIEW_MATRIX = VIEW_MATRIX * facing;
}
void fragment() {
	vec2 p = (floor(UV * 16.0) + 0.5) / 8.0 - 1.0;
	p.x *= seed > 0.5 ? 1.0 : -1.0;
	float edge = min(length(p - vec2(0.30, 0.08)) - 0.51,
		min(length(p + vec2(0.25, -0.14)) - 0.59, length(p + vec2(0.03, 0.29)) - 0.55));
	float grain = fract(sin(dot(floor(UV * 16.0), vec2(17.17, 71.13)) + seed) * 4113.7);
	if (edge > 0.0 || grain < smoothstep(0.43, 1.0, age) * (edge > -0.16 ? 1.0 : 0.75)) { discard; }
	ALBEDO = COLOR.rgb * (p.y > 0.24 ? 0.86 : 1.0) * world_env_tint.rgb;
}
