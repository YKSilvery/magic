shader_type spatial;
render_mode ambient_light_disabled;

#include "res://shaders/collapse_ring.gdshaderinc"
#include "res://shaders/stylized_light.gdshaderinc"

global uniform float sim_time;
uniform vec4 albedo_tint : source_color = vec4(1.0);
uniform sampler2D albedo_map : source_color, hint_default_white, repeat_enable, filter_linear_mipmap;
uniform vec4 ground_tint : source_color = vec4(0.48, 0.66, 0.43, 1.0);
uniform float metallic = 0.0;
uniform float roughness = 1.0;
uniform float specular = 0.5;

varying vec2 world_xz;
varying float ground_facing;

void vertex() {
	world_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
	ground_facing = 1.0 - smoothstep(-0.45, 0.85, (MODEL_NORMAL_MATRIX * NORMAL).y);
}

void fragment() {
	vec3 base = albedo_tint.rgb * texture(albedo_map, UV).rgb;
	vec3 bounce = clamp(ground_tint.rgb / max(sl_luma(ground_tint.rgb), 0.08), vec3(0.45), vec3(1.55));
	base *= mix(vec3(1.0), bounce, ground_facing * (0.12 + metallic * 1.3));
	if (collapse_active > 0.5) {
		vec2 mask = cr_eval_collapse(world_xz, collapse_center.xz, collapse_radius, sim_time);
		if (mask.x > 0.5) {
			float luma = dot(base, vec3(0.299, 0.587, 0.114));
			base = mix(vec3(luma * 0.35), vec3(0.14, 0.13, 0.19), 0.65);
		} else if (mask.y > 0.5) {
			base = CR_SOLID_RED;
			EMISSION = CR_SOLID_RED * 0.9;
		}
	}
	ALBEDO = base;
	METALLIC = metallic;
	ROUGHNESS = roughness;
	SPECULAR = specular;
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	sl_light(ALBEDO, ndl, LIGHT_COLOR, ATTENUATION, LIGHT_IS_DIRECTIONAL,
		0.08, 0.02, world_shadow_dark.rgb, world_shadow_light.rgb,
		vec3(0.48, 0.54, 0.58), vec3(1.0, 0.99, 0.91),
		1.7, 1.5, 1.18, 0.44, 0.34, 0.0, DIFFUSE_LIGHT);
	// A small reflection on the bevels keeps iron and brass distinct from the oak.
	float ndh = max(dot(NORMAL, normalize(LIGHT + VIEW)), 0.0);
	float glint = smoothstep(0.92, 0.995, ndh) * max(ndl, 0.0) * ATTENUATION;
	SPECULAR_LIGHT += LIGHT_COLOR * glint * metallic * (1.0 - roughness) * specular * 0.36;
}
