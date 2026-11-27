shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never;

// Foliage-matched silhouette mask for tree canopies (foliage_canopy.gdshader).
// Mirrors exact wind sway, warp wave, alpha-scissor leaf cutout, and camera-fade dither
// so the 1px white outline hugs the real swaying leaves 1:1 and respects world occlusion.
global uniform vec3 collapse_center;
global uniform float warp_phase;
global uniform float sim_time;

uniform sampler2D albedo_tex : source_color, filter_nearest_mipmap, repeat_disable;
uniform bool use_albedo_tex = true;
uniform float alpha_scissor : hint_range(0.0, 1.0) = 0.45;
uniform float alpha_override : hint_range(0.0, 1.0) = 1.0;

uniform vec3 canopy_center = vec3(0.0, 2.8, 0.0);
uniform float sway_strength : hint_range(0.0, 0.5) = 0.09;
uniform float sway_speed : hint_range(0.0, 4.0) = 1.35;
uniform float depth_bias = 0.035;

void vertex() {
	vec3 radial = VERTEX - canopy_center;
	vec3 anchor = MODEL_MATRIX[3].xyz;
	float t = TIME * sway_speed + anchor.x * 0.37 + anchor.z * 0.29;
	float gust = sin(t + VERTEX.x * 0.8) * 0.65 + cos(t * 0.73 + VERTEX.z * 0.7) * 0.35;
	float edge_weight = clamp(length(radial) * 0.55, 0.2, 1.25);
	VERTEX.x += gust * sway_strength * edge_weight;
	VERTEX.z += cos(t * 0.88 + VERTEX.y * 0.6) * sway_strength * 0.6 * edge_weight;

	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	if (warp_phase > 0.001) {
		float w = warp_phase <= 1.0 ? warp_phase : (2.0 - warp_phase);
		float angle = atan(wp.z - collapse_center.z, wp.x - collapse_center.x);
		float dist = length(wp.xz - collapse_center.xz);
		VERTEX.y += sin(dist * 0.7 - sim_time * 6.0 + angle * 3.0) * w * 0.65;
	}

	vec3 cam_dir_world = normalize(INV_VIEW_MATRIX[2].xyz);
	VERTEX += (inverse(MODEL_MATRIX) * vec4(cam_dir_world * depth_bias, 0.0)).xyz;
}

void fragment() {
	vec4 tex = use_albedo_tex ? texture(albedo_tex, UV) : vec4(1.0);
	if (use_albedo_tex && tex.a < alpha_scissor) {
		discard;
	}

	if (alpha_override < 0.99) {
		vec2 px = floor(FRAGCOORD.xy);
		float checker = mod(px.x + px.y, 2.0);
		if (checker > 0.5 || alpha_override < 0.15) {
			discard;
		}
	}

	ALBEDO = vec3(1.0);
	ALPHA = 1.0;
}
