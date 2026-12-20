shader_type spatial;
render_mode cull_disabled, ambient_light_disabled, specular_disabled;

#include "res://shaders/stylized_light.gdshaderinc"
#include "res://shaders/collapse_ring.gdshaderinc"

global uniform float sim_time;
uniform sampler2D albedo_map : source_color, filter_nearest_mipmap;
uniform float alpha_override = 1.0;
varying vec2 world_xz;

void vertex() {
	world_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	// Keep opaque depth and shadows; only the camera-facing copy fades.
	if (alpha_override < 1.0 && mod(dot(floor(FRAGCOORD.xy), vec2(1.0, 2.0)), 4.0) + 0.5 >= alpha_override * 4.0) {
		discard;
	}
	// The atlas already contains grime and the vertex colors bake in deep folds.
	vec3 canvas = texture(albedo_map, UV).rgb * mix(vec3(1.0), COLOR.rgb, 0.62);
	// Soften baked black in the groundsheet and seams with daylight through the cloth.
	float fill = (1.0 - smoothstep(0.02, 0.21, sl_luma(canvas))) * world_daylight;
	canvas += mix(vec3(1.0), world_shadow_light.rgb, 0.4) * (0.032 * fill);
	ALBEDO = cr_surface_color(canvas, world_xz, sim_time);
	ROUGHNESS = 1.0;
}

void light() {
	sl_light(ALBEDO, dot(NORMAL, LIGHT), LIGHT_COLOR, ATTENUATION, LIGHT_IS_DIRECTIONAL,
		0.08, 0.045, world_shadow_dark.rgb, world_shadow_light.rgb, vec3(0.76, 0.75, 0.70), vec3(1.0, 0.98, 0.89),
		1.6, 1.4, 1.1, 0.38, 0.25, 0.0, DIFFUSE_LIGHT);
}
