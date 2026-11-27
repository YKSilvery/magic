shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;
#include "res://shaders/collapse_ring.gdshaderinc"
global uniform float sim_time;
varying vec2 world_xz;

void vertex() {
	world_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
	float wind = sin(dot(world_xz, vec2(0.78, 0.45)) + sim_time * 1.35);
	VERTEX.xz += vec2(0.045, 0.024) * wind * UV.y * UV.y;
}

void fragment() {
	ALBEDO = cr_surface_color(COLOR.rgb, world_xz, sim_time);
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	ROUGHNESS = 1.0;
}
