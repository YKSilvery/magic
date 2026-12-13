shader_type spatial;
render_mode cull_disabled, ambient_light_disabled, specular_disabled;

#include "res://shaders/stylized_light.gdshaderinc"
#include "res://shaders/collapse_ring.gdshaderinc"

global uniform float sim_time;

uniform bool use_texture = false;
uniform sampler2D flora_tex : filter_nearest, repeat_disable;
uniform float alpha_scissor : hint_range(0.1, 0.9) = 0.48;
uniform float atlas_columns : hint_range(1.0, 4.0) = 1.0;

uniform float sway_amp : hint_range(0.0, 0.45) = 0.14;
uniform float sway_speed : hint_range(0.0, 4.0) = 1.15;
uniform vec2 current_dir = vec2(0.78, 0.62);

uniform vec4 base_color : source_color = vec4(0.16, 0.44, 0.42, 1.0);
uniform vec4 tip_color : source_color = vec4(0.26, 0.58, 0.52, 1.0);
uniform vec4 alt_tip_color : source_color = vec4(0.24, 0.52, 0.58, 1.0);
uniform float gradient_strength : hint_range(0.0, 1.0) = 0.35;
uniform float instance_color_strength : hint_range(0.0, 1.0) = 0.65;
uniform float tip_glow : hint_range(0.0, 0.6) = 0.0;
uniform bool upward_normal = false;

varying vec2 v_world_xz;
varying float v_height_t;
varying float v_variant;
varying vec3 v_inst_color;

void vertex() {
	vec3 inst_origin = MODEL_MATRIX[3].xyz;
	float phase = INSTANCE_CUSTOM.x;
	float speed_mul = INSTANCE_CUSTOM.y > 0.001 ? INSTANCE_CUSTOM.y : 1.0;
	v_variant = INSTANCE_CUSTOM.z;
	float sway_scale = INSTANCE_CUSTOM.w;
	v_inst_color = COLOR.rgb;

	float height_t = clamp(use_texture ? (1.0 - UV.y) : UV.y, 0.0, 1.0);
	v_height_t = height_t;

	if (sway_amp > 0.0005 && sway_scale > 0.0005) {
		float bend = height_t * height_t;
		float t = sim_time * sway_speed * speed_mul;
		float spatial_phase = dot(inst_origin.xz, vec2(0.22, 0.17)) + phase;
		float primary = sin(t + spatial_phase + height_t * 1.45);
		float secondary = cos(t * 0.63 - spatial_phase * 0.71 + height_t * 2.1);
		vec2 dir = normalize(current_dir);
		vec2 perp = vec2(-dir.y, dir.x);
		float amp = sway_amp * sway_scale * bend;
		vec2 offset_xz = dir * (primary * 0.78 + secondary * 0.22) * amp
				+ perp * (secondary * 0.46) * amp;
		VERTEX.xz += offset_xz;
		VERTEX.y -= length(offset_xz) * 0.14 * height_t;
	}

	if (upward_normal) {
		NORMAL = vec3(0.0, 1.0, 0.0);
	}

	vec4 world_pos = MODEL_MATRIX * vec4(VERTEX, 1.0);
	v_world_xz = world_pos.xz;
}

void fragment() {
	vec3 col;
	// Crisp 2-step cel band instead of a smooth vertical gradient.
	float band = smoothstep(0.56, 0.62, v_height_t);
	if (use_texture) {
		float cols = max(atlas_columns, 1.0);
		float col_idx = clamp(floor(v_variant + 0.5), 0.0, cols - 1.0);
		float u = (col_idx + clamp(UV.x, 0.002, 0.998)) / cols;
		float v = clamp(UV.y, 0.002, 0.998);
		vec4 tex = texture(flora_tex, vec2(u, v));
		if (tex.a < alpha_scissor) {
			discard;
		}
		vec3 step_col = mix(base_color.rgb, tip_color.rgb, band);
		vec3 tinted = tex.rgb * mix(vec3(1.0), v_inst_color, instance_color_strength);
		col = mix(tinted, tinted * step_col * 1.15, gradient_strength);
	} else {
		vec3 tip = mix(tip_color.rgb, alt_tip_color.rgb, clamp(v_variant, 0.0, 1.0));
		vec3 step_col = mix(base_color.rgb, tip, band);
		vec3 flat_col = mix(base_color.rgb, v_inst_color, instance_color_strength);
		col = mix(flat_col, step_col, gradient_strength);
	}

	ALBEDO = cr_surface_color(clamp(col, vec3(0.0), vec3(1.0)), v_world_xz, sim_time);
	EMISSION = col * tip_glow * band;
	ROUGHNESS = 0.86;
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	sl_light(
		ALBEDO, ndl, LIGHT_COLOR, ATTENUATION, LIGHT_IS_DIRECTIONAL,
		0.06, 0.010,
		world_shadow_dark.rgb, world_shadow_light.rgb,
		vec3(0.96, 0.98, 0.98), vec3(1.0, 1.0, 0.98),
		1.2, 1.2, 1.15, 0.42, 0.16, 0.0,
		DIFFUSE_LIGHT
	);
}
