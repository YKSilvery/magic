shader_type spatial;
render_mode cull_back, ambient_light_disabled, specular_disabled;

#include "res://shaders/stylized_light.gdshaderinc"
#include "res://shaders/collapse_ring.gdshaderinc"

global uniform float sim_time;
global uniform float warp_phase;
uniform sampler2D stone_weather : hint_default_white, repeat_enable, filter_linear_mipmap;
uniform float alpha_override : hint_range(0.0, 1.0) = 1.0;
uniform vec4 fieldstone : source_color = vec4(0.58, 0.63, 0.61, 1.0);
uniform vec4 moss_root : source_color = vec4(0.40, 0.59, 0.43, 1.0);
uniform vec4 moss_tip : source_color = vec4(0.61, 0.75, 0.44, 1.0);
uniform vec4 accent_tint : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 lit_base_tint : source_color = vec4(0.94, 0.96, 0.93, 1.0);
uniform vec4 lit_highlight_tint : source_color = vec4(1.0, 0.98, 0.89, 1.0);
varying vec3 model_position;
varying vec3 model_normal;
varying vec3 world_position;

void vertex() {
	model_position = VERTEX;
	model_normal = NORMAL;
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (warp_phase > 0.001) {
		float amount = 1.0 - abs(1.0 - warp_phase);
		vec2 delta = world_position.xz - collapse_center.xz;
		VERTEX.y += 0.65 * amount * sin(length(delta) * 0.7 - sim_time * 6.0 + atan(delta.y, delta.x) * 3.0);
	}
}

void fragment() {
	vec3 base = COLOR.rgb;
	float paint_value = sl_luma(base);
	// Preserve the painted folds of the leaves and the individual values of the stones.
	if (base.b < base.g * 0.68 && base.g > base.r * 0.88) {
		float leaf_tip = smoothstep(0.07, 0.40, paint_value);
		vec3 foliage = mix(moss_root.rgb, moss_tip.rgb, leaf_tip) * mix(0.63, 1.0, leaf_tip);
		base = mix(base, foliage, 0.91);
	} else if (base.r >= base.g * 0.90 && base.b > base.g * 0.68 && paint_value < 0.71) {
		float block_value = clamp(0.98 + (paint_value - 0.33) * 1.35, 0.74, 1.23);
		base = mix(fieldstone.rgb * block_value, base, 0.12);
		vec3 n = abs(model_normal);
		vec2 face = n.z > max(n.x, n.y) ? model_position.xy
				: (n.y > n.x ? model_position.xz : model_position.zy);
		vec2 broad_uv = face * 0.67 + vec2(0.13, 0.28);
		float patches = texture(stone_weather, broad_uv).r;
		float aa = max(fwidth(patches), 0.01);
		base *= 1.0 - 0.033 * smoothstep(0.67 - aa, 0.67 + aa, patches);
	} else {
		// Carved inlay/ornament highlights: untouched when accent_tint is white,
		// recolored smoothly for themed worlds (e.g. World B moonstone aqua).
		float tint_delta = length(accent_tint.rgb - vec3(1.0));
		if (tint_delta > 0.01) {
			float luma = clamp(paint_value * 1.15, 0.35, 1.0);
			base = mix(base, accent_tint.rgb * luma, 0.85);
		}
	}
	float cell = cr_hash21(floor(world_position.xz * 1.5));
	float warp = 1.0 - abs(1.0 - warp_phase);
	if (warp > 0.001 && cell < warp * 0.92) { discard; }
	if (alpha_override < 0.99 && (alpha_override < 0.15 || mod(dot(floor(FRAGCOORD.xy), vec2(1.0)), 2.0) > 0.5)) { discard; }
	ALBEDO = cr_surface_color(base, world_position.xz, sim_time);
	ROUGHNESS = 0.94;
}

void light() {
	sl_light(ALBEDO, dot(NORMAL, LIGHT), LIGHT_COLOR, ATTENUATION, LIGHT_IS_DIRECTIONAL,
		0.08, 0.018, world_shadow_dark.rgb, world_shadow_light.rgb, lit_base_tint.rgb, lit_highlight_tint.rgb,
		1.8, 1.5, 1.18, 0.38, 0.35, 0.0, DIFFUSE_LIGHT);
}
