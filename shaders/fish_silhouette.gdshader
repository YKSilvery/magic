shader_type spatial;
render_mode unshaded, cull_disabled;

#include "res://shaders/collapse_ring.gdshaderinc"

global uniform float sim_time;
global uniform vec4 world_env_tint : source_color;
global uniform float world_daylight;

uniform vec3 silhouette_dark : source_color = vec3(0.20, 0.34, 0.46);
uniform vec3 silhouette_mid : source_color = vec3(0.30, 0.46, 0.58);
uniform vec3 silhouette_rim : source_color = vec3(0.46, 0.64, 0.75);

varying vec2 v_world_xz;
varying float v_body_u;
varying float v_fin_mask;
varying float v_shade_var;
varying vec3 v_inst_color;

void vertex() {
	float u = clamp(UV.x, 0.0, 1.0);
	float phase = INSTANCE_CUSTOM.x;
	float wag_speed = max(INSTANCE_CUSTOM.y, 1.0);
	float shade_var = INSTANCE_CUSTOM.z;
	float amp_scale = clamp(INSTANCE_CUSTOM.w, 0.5, 2.2);

	// Traveling sinusoidal wave from head (u=0) to tail tip (u=1).
	float wave = sin(sim_time * wag_speed + phase - u * 4.4);
	float env = smoothstep(0.10, 1.0, u);
	float tail_bend = env * env;
	float head_counter = sin(sim_time * wag_speed + phase) * 0.008 * (1.0 - u);

	VERTEX.x += wave * (0.072 * tail_bend * amp_scale) + head_counter;

	vec3 world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_xz = world_pos.xz;
	v_body_u = u;
	v_fin_mask = clamp(UV.y, 0.0, 1.0);
	v_shade_var = shade_var;
	v_inst_color = COLOR.rgb;
}

void fragment() {
	vec3 base = mix(silhouette_dark, silhouette_mid, clamp(v_shade_var, 0.0, 1.0));
	// Subtle moonlit silver-cyan hint on dorsal/fin edges and tail tips for crisp silhouette contrast.
	float rim_factor = clamp(v_fin_mask * 0.30 + smoothstep(0.72, 1.0, v_body_u) * 0.16, 0.0, 0.42);
	vec3 col = mix(base, silhouette_rim, rim_factor) * v_inst_color;
	col *= world_env_tint.rgb * mix(0.68, 1.0, clamp(world_daylight, 0.0, 1.0));
	ALBEDO = cr_surface_color(col, v_world_xz, sim_time);
}
