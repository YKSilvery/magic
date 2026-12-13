shader_type spatial;
render_mode unshaded, cull_disabled;

#include "res://shaders/collapse_ring.gdshaderinc"

global uniform float sim_time;
global uniform vec4 world_env_tint : source_color;
global uniform float world_daylight;
global uniform vec3 world_sun_dir;

uniform vec4 bubble_core_color : source_color = vec4(0.24, 0.56, 0.68, 1.0);
uniform vec4 bubble_rim_color : source_color = vec4(0.68, 0.86, 0.92, 1.0);

varying vec2 v_world_xz;
varying vec3 v_inst_color;
varying float v_cycle;

void vertex() {
	// INSTANCE_CUSTOM: x = phase (0..1), y = rise_speed (m/s), z = rise_height (m), w = wobble_amp (m)
	float phase = INSTANCE_CUSTOM.x;
	float rise_speed = max(INSTANCE_CUSTOM.y, 0.03);
	float rise_height = max(INSTANCE_CUSTOM.z, 0.20);
	float wobble_amp = INSTANCE_CUSTOM.w;

	float cycle = fract(phase + (sim_time * rise_speed) / rise_height);
	v_cycle = cycle;
	v_inst_color = COLOR.rgb;

	// Grow cleanly off the seabed and shrink away just beneath PondField.LEVEL
	float scale_env = smoothstep(0.0, 0.11, cycle) * (1.0 - smoothstep(0.80, 1.0, cycle));
	float w_ang = cycle * 6.2831853 + phase * 18.8495559;
	vec2 wobble = vec2(sin(w_ang), cos(w_ang * 0.78 + phase * 6.2831853))
			* wobble_amp * smoothstep(0.0, 0.18, cycle);

	vec3 local_pos = VERTEX * scale_env + vec3(wobble.x, cycle * rise_height, wobble.y);
	VERTEX = local_pos;

	vec4 world_pos = MODEL_MATRIX * vec4(VERTEX, 1.0);
	v_world_xz = world_pos.xz;
}

void fragment() {
	if (v_cycle > 0.992 || v_cycle < 0.004) {
		discard;
	}
	vec3 n = normalize(NORMAL);
	vec3 v = normalize(VIEW);
	float ndv = clamp(abs(dot(n, v)), 0.0, 1.0);
	float fresnel = pow(1.0 - ndv, 2.0);
	vec3 sun_dir = normalize(length(world_sun_dir) > 0.01 ? world_sun_dir : vec3(-0.38, 0.82, 0.42));
	float spec = pow(max(dot(n, sun_dir), 0.0), 12.0);

	vec3 core = bubble_core_color.rgb * mix(vec3(1.0), v_inst_color, 0.45);
	float highlight = clamp(fresnel * 0.52 + spec * 0.45, 0.0, 0.72);
	vec3 col = mix(core, bubble_rim_color.rgb, highlight);
	col *= world_env_tint.rgb * mix(0.70, 1.0, clamp(world_daylight, 0.0, 1.0));
	ALBEDO = cr_surface_color(col, v_world_xz, sim_time);
}
