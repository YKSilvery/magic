shader_type spatial;
render_mode cull_back, ambient_light_disabled, specular_disabled;

#include "res://shaders/stylized_light.gdshaderinc"
#include "res://shaders/collapse_ring.gdshaderinc"

global uniform float warp_phase;
global uniform float sim_time;

uniform sampler2D albedo_tex : source_color, filter_nearest_mipmap, repeat_enable;
uniform bool use_albedo_tex = true;

uniform vec4 rock_color : source_color = vec4(0.76, 0.78, 0.74, 1.0);
uniform vec4 rock_crevice_color : source_color = vec4(0.46, 0.50, 0.54, 1.0);

uniform float moss_amount : hint_range(0.0, 1.0) = 0.65;
uniform vec4 moss_color : source_color = vec4(0.47, 0.65, 0.43, 1.0);
uniform vec4 moss_tip_color : source_color = vec4(0.59, 0.74, 0.44, 1.0);
uniform float moss_edge_sharpness : hint_range(0.015, 0.35) = 0.075;

uniform vec4 collapsed_tint : source_color = vec4(0.14, 0.13, 0.19, 1.0);
uniform vec4 edge_glow_color : source_color = vec4(0.95, 0.32, 0.65, 1.0);
uniform vec4 wireframe_color : source_color = vec4(0.45, 0.42, 0.62, 1.0);
uniform float alpha_override : hint_range(0.0, 1.0) = 1.0;

uniform vec4 lit_base_color : source_color = vec4(0.97, 0.98, 0.94, 1.0);
uniform vec4 lit_highlight_color : source_color = vec4(1.0, 0.99, 0.90, 1.0);
uniform float terminator : hint_range(-0.5, 0.5) = 0.08;
uniform float softness : hint_range(0.002, 0.3) = 0.012;
uniform float shadow_saturation : hint_range(0.8, 1.8) = 1.22;
uniform float shadow_hue_shift : hint_range(0.0, 1.0) = 0.42;

varying vec3 world_pos;
varying vec3 world_normal;

float gmr_hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float gmr_hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float gmr_vnoise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	vec3 u = f * f * (3.0 - 2.0 * f);

	float n000 = gmr_hash31(i + vec3(0.0, 0.0, 0.0));
	float n100 = gmr_hash31(i + vec3(1.0, 0.0, 0.0));
	float n010 = gmr_hash31(i + vec3(0.0, 1.0, 0.0));
	float n110 = gmr_hash31(i + vec3(1.0, 1.0, 0.0));
	float n001 = gmr_hash31(i + vec3(0.0, 0.0, 1.0));
	float n101 = gmr_hash31(i + vec3(1.0, 0.0, 1.0));
	float n011 = gmr_hash31(i + vec3(0.0, 1.0, 1.0));
	float n111 = gmr_hash31(i + vec3(1.0, 1.0, 1.0));

	float nx00 = mix(n000, n100, u.x);
	float nx10 = mix(n010, n110, u.x);
	float nx01 = mix(n001, n101, u.x);
	float nx11 = mix(n011, n111, u.x);
	float nxy0 = mix(nx00, nx10, u.y);
	float nxy1 = mix(nx01, nx11, u.y);
	return mix(nxy0, nxy1, u.z);
}

float gmr_bayer4(vec2 px) {
	int x = int(mod(floor(px.x), 4.0));
	int y = int(mod(floor(px.y), 4.0));
	int idx = y * 4 + x;
	if (idx == 0) return 0.0 / 16.0;
	if (idx == 1) return 8.0 / 16.0;
	if (idx == 2) return 2.0 / 16.0;
	if (idx == 3) return 10.0 / 16.0;
	if (idx == 4) return 12.0 / 16.0;
	if (idx == 5) return 4.0 / 16.0;
	if (idx == 6) return 14.0 / 16.0;
	if (idx == 7) return 6.0 / 16.0;
	if (idx == 8) return 3.0 / 16.0;
	if (idx == 9) return 11.0 / 16.0;
	if (idx == 10) return 1.0 / 16.0;
	if (idx == 11) return 9.0 / 16.0;
	if (idx == 12) return 15.0 / 16.0;
	if (idx == 13) return 7.0 / 16.0;
	if (idx == 14) return 13.0 / 16.0;
	return 5.0 / 16.0;
}

void vertex() {
	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	world_pos = wp.xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);

	if (warp_phase > 0.001) {
		float w = warp_phase <= 1.0 ? warp_phase : (2.0 - warp_phase);
		float angle = atan(wp.z - collapse_center.z, wp.x - collapse_center.x);
		float dist = length(wp.xz - collapse_center.xz);
		float refract_wave = sin(dist * 0.7 - sim_time * 6.0 + angle * 3.0) * w * 0.65;
		VERTEX.y += refract_wave;
	}
}

void fragment() {
	vec3 wn = normalize(world_normal);

	// Keep the mineral pigment quiet. Sunlight and the mesh facets supply the form.
	float mineral = gmr_vnoise3(world_pos * 0.85);
	float aa = max(fwidth(mineral), 0.005);
	float vein = smoothstep(0.61 - aa, 0.61 + aa, mineral);
	float grain = use_albedo_tex ? sl_luma(texture(albedo_tex, UV).rgb) : 0.5;
	vec3 stone_col = mix(rock_color.rgb, rock_crevice_color.rgb, 0.32 + 0.12 * vein);
	stone_col *= vec3(0.76, 0.82, 0.88) * (0.94 + 0.095 * grain);

	// 2. Ghibli Moss Cap draped across upward-facing rock surfaces & ledges
	vec3 base_col = stone_col;
	if (moss_amount > 0.01) {
		float patch_n = gmr_vnoise3(world_pos * 1.35 + vec3(11.2, 4.7, 19.4));
		float tuft_n = gmr_vnoise3(world_pos * 4.8 + vec3(3.1, 8.9, 1.4));
		float moss_signal = wn.y + (patch_n - 0.5) * 0.42 + (tuft_n - 0.5) * 0.20;
		float thresh = mix(1.02, 0.34, clamp(moss_amount, 0.0, 1.0));
		float moss_mask = smoothstep(thresh - moss_edge_sharpness, thresh + moss_edge_sharpness, moss_signal);

		// Ground-grass-matched Ghibli moss gradient (mid grass tone -> sunlit grass tip)
		float tip_grad = clamp((wn.y - 0.45) * 1.4 + (tuft_n - 0.45) * 0.45, 0.0, 1.0);
		vec3 moss_col = mix(moss_color.rgb, moss_tip_color.rgb, smoothstep(0.15, 0.88, tip_grad));
		base_col = mix(stone_col, moss_col, moss_mask);
	}

	vec3 emit_col = vec3(0.0);
	float dist = length(world_pos.xz - collapse_center.xz);

	if (collapse_active > 0.5) {
		vec2 cr = cr_eval_collapse(world_pos.xz, collapse_center.xz, collapse_radius, sim_time);
		if (cr.x > 0.5) {
			float luma = dot(base_col, vec3(0.299, 0.587, 0.114));
			vec3 gray = mix(vec3(luma * 0.35), collapsed_tint.rgb, 0.65);
			vec2 grid = abs(fract(world_pos.xz * 0.5 - 0.5) - 0.5) / max(fwidth(world_pos.xz * 0.5), vec2(0.001));
			float line = 1.0 - min(min(grid.x, grid.y), 1.0);
			float grid_mask = smoothstep(0.55, 0.95, line) * 0.45;
			base_col = mix(gray, wireframe_color.rgb, grid_mask);
			emit_col += wireframe_color.rgb * grid_mask * 0.35;
		} else if (cr.y > 0.5) {
			base_col = CR_SOLID_RED;
			emit_col = CR_SOLID_RED * 0.9;
		}
	}

	// 4. Warp dissolve
	if (warp_phase > 0.001) {
		float w = warp_phase <= 1.0 ? warp_phase : (2.0 - warp_phase);
		vec2 cell = floor(world_pos.xz * 1.5);
		float n = gmr_hash21(cell);
		float shimmer = sin(dist * 1.2 - sim_time * 10.0) * 0.5 + 0.5;
		vec3 refract_col = mix(vec3(0.25, 0.75, 1.0), vec3(0.85, 0.45, 1.0), shimmer);
		base_col = mix(base_col, refract_col, w * 0.65);
		emit_col += refract_col * w * 0.85;
		if (n < w * 0.92) {
			discard;
		}
	}

	// 5. Camera occluder fade (smooth Bayer 4x4 dither)
	if (alpha_override < 0.99) {
		if (alpha_override <= 0.01 || alpha_override < gmr_bayer4(FRAGCOORD.xy)) {
			discard;
		}
	}

	ALBEDO = base_col;
	EMISSION = emit_col;
	ROUGHNESS = 0.88;
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float facet = LIGHT_IS_DIRECTIONAL ? mix(0.64, 1.0, smoothstep(0.18, 0.86, ndl)) : 1.0;
	sl_light(
		ALBEDO, ndl, LIGHT_COLOR, ATTENUATION, LIGHT_IS_DIRECTIONAL,
		terminator, softness,
		world_shadow_dark.rgb, world_shadow_light.rgb,
		lit_base_color.rgb * facet, lit_highlight_color.rgb * facet,
		1.7, 1.5, shadow_saturation, shadow_hue_shift, 0.32, 0.0,
		DIFFUSE_LIGHT
	);
}
