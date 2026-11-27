shader_type spatial;
render_mode cull_disabled, ambient_light_disabled, specular_disabled;

#include "res://shaders/stylized_light.gdshaderinc"
#include "res://shaders/collapse_ring.gdshaderinc"

global uniform float warp_phase;
global uniform float sim_time;

uniform sampler2D albedo_tex : source_color, filter_nearest_mipmap, repeat_disable;
uniform bool use_albedo_tex = true;
uniform vec4 leaf_tint : source_color = vec4(0.42, 0.74, 0.40, 1.0);
uniform vec4 leaf_tip_tint : source_color = vec4(0.66, 0.88, 0.46, 1.0);
uniform float alpha_scissor : hint_range(0.0, 1.0) = 0.45;
uniform float alpha_override : hint_range(0.0, 1.0) = 1.0;

// Canopy normal transfer: blends raw leaf-card normals toward a smooth spherical dome
// centered at canopy_center so foliage lighting is cohesive and painterly, never noisy.
uniform vec3 canopy_center = vec3(0.0, 2.8, 0.0);
uniform float normal_sphere_blend : hint_range(0.0, 1.0) = 0.92;
uniform float upward_normal_bias : hint_range(0.0, 1.0) = 0.35;
uniform float sway_strength : hint_range(0.0, 0.5) = 0.09;
uniform float sway_speed : hint_range(0.0, 4.0) = 1.35;

uniform vec4 lit_base_color : source_color = vec4(0.96, 1.0, 0.90, 1.0);
uniform vec4 lit_highlight_color : source_color = vec4(1.0, 1.0, 0.84, 1.0);
uniform float terminator : hint_range(-0.5, 0.5) = 0.02;
uniform float softness : hint_range(0.005, 0.35) = 0.08;
uniform float shadow_saturation : hint_range(0.8, 1.8) = 1.28;
uniform float shadow_hue_shift : hint_range(0.0, 1.0) = 0.48;

varying vec3 world_pos;
varying float crown_height_t;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void vertex() {
	// Smooth spherical/dome normal from canopy center to prevent chaotic leaf-card lighting
	vec3 radial = VERTEX - canopy_center;
	vec3 dome_n = normalize(radial + vec3(0.0, upward_normal_bias * max(length(radial), 0.35), 0.0));
	NORMAL = normalize(mix(NORMAL, dome_n, normal_sphere_blend));

	crown_height_t = clamp((VERTEX.y - (canopy_center.y - 1.2)) / 2.6, 0.0, 1.0);

	// Gentle organic canopy sway
	vec3 anchor = MODEL_MATRIX[3].xyz;
	float t = TIME * sway_speed + anchor.x * 0.37 + anchor.z * 0.29;
	float gust = sin(t + VERTEX.x * 0.8) * 0.65 + cos(t * 0.73 + VERTEX.z * 0.7) * 0.35;
	float edge_weight = clamp(length(radial) * 0.55, 0.2, 1.25);
	VERTEX.x += gust * sway_strength * edge_weight;
	VERTEX.z += cos(t * 0.88 + VERTEX.y * 0.6) * sway_strength * 0.6 * edge_weight;

	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	world_pos = wp.xyz;

	if (warp_phase > 0.001) {
		float w = warp_phase <= 1.0 ? warp_phase : (2.0 - warp_phase);
		float angle = atan(wp.z - collapse_center.z, wp.x - collapse_center.x);
		float dist = length(wp.xz - collapse_center.xz);
		VERTEX.y += sin(dist * 0.7 - sim_time * 6.0 + angle * 3.0) * w * 0.65;
	}
}

void fragment() {
	vec4 tex = use_albedo_tex ? texture(albedo_tex, UV) : vec4(1.0);
	if (use_albedo_tex && tex.a < alpha_scissor) {
		discard;
	}

	// Retro pixel-dither fade when camera occluder sets alpha_override < 1.0
	if (alpha_override < 0.99) {
		vec2 px = floor(FRAGCOORD.xy);
		float checker = mod(px.x + px.y, 2.0);
		if (checker > 0.5 || alpha_override < 0.15) {
			discard;
		}
	}

	vec3 tinted = mix(leaf_tint.rgb, leaf_tip_tint.rgb, crown_height_t);
	// Preserve texture value/leaf detail without muddying the fresh stylized palette
	float tex_luma = clamp(dot(tex.rgb, vec3(0.299, 0.587, 0.114)), 0.45, 1.15);
	vec3 base_col = use_albedo_tex ? mix(tinted * tex_luma * 1.15, tex.rgb * tinted * 1.45, 0.45) : tinted;
	vec3 emit_col = vec3(0.0);

	vec2 delta = world_pos.xz - collapse_center.xz;
	float dist = length(delta);

	if (collapse_active > 0.5) {
		vec2 cr = cr_eval_collapse(world_pos.xz, collapse_center.xz, collapse_radius, sim_time);
		if (cr.x > 0.5) {
			float luma = dot(base_col, vec3(0.299, 0.587, 0.114));
			base_col = mix(vec3(luma * 0.32), vec3(0.16, 0.15, 0.24), 0.70);
		} else if (cr.y > 0.5) {
			base_col = CR_SOLID_RED;
			emit_col = CR_SOLID_RED * 0.9;
		}
	}

	if (warp_phase > 0.001) {
		float w = warp_phase <= 1.0 ? warp_phase : (2.0 - warp_phase);
		float n = hash21(floor(world_pos.xz * 1.5));
		if (n < w * 0.92) {
			discard;
		}
	}

	ALBEDO = base_col;
	EMISSION = emit_col;
	ROUGHNESS = 0.9;
}

void light() {
	sl_light(
		ALBEDO, dot(NORMAL, LIGHT), LIGHT_COLOR, ATTENUATION, LIGHT_IS_DIRECTIONAL,
		terminator, softness,
		world_shadow_dark.rgb, world_shadow_light.rgb,
		lit_base_color.rgb, lit_highlight_color.rgb,
		1.6, 1.4, shadow_saturation, shadow_hue_shift, 0.32, 0.0,
		DIFFUSE_LIGHT
	);
}
