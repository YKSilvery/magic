shader_type spatial;
render_mode cull_disabled, ambient_light_disabled, specular_disabled;

#include "res://shaders/stylized_light.gdshaderinc"
#include "res://shaders/terrain_noise.gdshaderinc"
#include "res://shaders/collapse_ring.gdshaderinc"

global uniform float warp_phase;
global uniform float sim_time;

group_uniforms TilemapTurf;
uniform sampler2D tile_value_tex : filter_nearest, repeat_disable;
uniform float world_size : hint_range(16.0, 1024.0) = 128.0;
uniform float tile_size : hint_range(0.4, 4.0) = 1.25;
uniform float dirt_threshold : hint_range(0.05, 0.75) = 0.28;
uniform vec2 noise_seed_offset = vec2(13.7, 29.4);
group_uniforms;

group_uniforms ColorRamps;
uniform sampler2D grass_color_ramp : source_color, filter_linear, repeat_disable;
group_uniforms;

group_uniforms PixelGridAndBreakup;
uniform float world_pixel_density : hint_range(2.0, 20.0) = 8.0;
uniform float edge_noise_scale : hint_range(0.05, 2.0) = 0.62;
uniform float edge_breakup_strength : hint_range(0.0, 1.5) = 0.68;
uniform float hf_breakup_scale : hint_range(0.5, 8.0) = 3.8;
uniform float hf_island_strength : hint_range(0.0, 1.0) = 0.48;
group_uniforms;

group_uniforms GrassFringe;
uniform float blade_density : hint_range(6.0, 24.0) = 14.0;
uniform float height_scale : hint_range(0.25, 2.5) = 1.0;
uniform float wind_strength : hint_range(0.0, 0.06) = 0.012;
uniform float tip_brighten : hint_range(0.0, 0.25) = 0.06;
group_uniforms;

group_uniforms LightingAndCollapse;
uniform vec4 lit_base_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 lit_highlight_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float terminator : hint_range(-0.5, 0.5) = 0.05;
uniform float softness : hint_range(0.005, 0.3) = 0.04;
uniform float shadow_saturation : hint_range(0.8, 1.8) = 1.15;
uniform float shadow_hue_shift : hint_range(0.0, 1.0) = 0.45;
uniform vec4 collapsed_tint : source_color = vec4(0.14, 0.13, 0.19, 1.0);
uniform vec4 edge_glow_color : source_color = vec4(0.95, 0.32, 0.65, 1.0);
uniform vec4 wireframe_color : source_color = vec4(0.45, 0.42, 0.62, 1.0);
group_uniforms;

varying vec3 world_pos;
varying float v_seed;

// Exact same tile-value sampler as terrain_turf.gdshader so the grass fringe
// matches the underlying grass tile color 1:1 with zero seam.
vec4 sample_tile(vec2 snapped_xz) {
	vec2 warp = vec2(0.0);
	if (edge_breakup_strength > 0.001) {
		float wx_m = tn_fbm3(snapped_xz * edge_noise_scale + noise_seed_offset + vec2(11.3, 47.9)) * 2.0 - 1.0;
		float wz_m = tn_fbm3(snapped_xz * edge_noise_scale + noise_seed_offset + vec2(83.7, 19.1)) * 2.0 - 1.0;
		float wx_f = tn_perlin_01(snapped_xz * (edge_noise_scale * 2.4) + noise_seed_offset + vec2(31.1, 71.3)) * 2.0 - 1.0;
		float wz_f = tn_perlin_01(snapped_xz * (edge_noise_scale * 2.4) + noise_seed_offset + vec2(59.9, 13.7)) * 2.0 - 1.0;
		warp = vec2(wx_m * 0.72 + wx_f * 0.28, wz_m * 0.72 + wz_f * 0.28) * edge_breakup_strength;
	}
	vec2 warped_xz = snapped_xz + warp;
	if (hf_island_strength > 0.001) {
		vec2 isl_pos = snapped_xz + warp * 0.35;
		float hf_n1 = tn_fbm3(isl_pos * (hf_breakup_scale * 0.72) + noise_seed_offset * 2.3 + vec2(17.1, 91.7));
		float hf_n2 = tn_perlin_01(snapped_xz * (hf_breakup_scale * 1.55) + noise_seed_offset * 3.1 + vec2(63.4, 29.2));
		float isl_field = hf_n1 * 0.68 + hf_n2 * 0.32;
		float island_thresh = mix(0.88, 0.56, clamp(hf_island_strength, 0.0, 1.0));
		if (isl_field > island_thresh) {
			float ang = tn_perlin_01(snapped_xz * (hf_breakup_scale * 0.45) + vec2(41.0, 19.0)) * 6.2831853;
			warped_xz += vec2(cos(ang), sin(ang)) * (tile_size * 0.90);
		} else if (isl_field < (1.0 - island_thresh)) {
			float ang = tn_perlin_01(snapped_xz * (hf_breakup_scale * 0.45) + vec2(13.0, 77.0)) * 6.2831853;
			warped_xz += vec2(cos(ang), sin(ang)) * (tile_size * 0.75);
		}
	}
	return tn_fetch_tile(tile_value_tex, warped_xz, world_size);
}

void vertex() {
	// COLOR.r = per-object phase seed, COLOR.g = nominal blade height (meters)
	v_seed = COLOR.r;
	float base_h = max(COLOR.g, 0.08);
	VERTEX.y += (height_scale - 1.0) * base_h * UV.y;

	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	if (UV.y > 0.05 && wind_strength > 0.0001) {
		float phase = wp.x * 1.35 + wp.z * 1.15 + v_seed * 6.2831853;
		float sway = sin(sim_time * 2.1 + phase) * wind_strength * UV.y * UV.y;
		VERTEX.x += sway;
		VERTEX.z += sway * 0.55;
		wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	}

	if (warp_phase > 0.001) {
		float w = warp_phase <= 1.0 ? warp_phase : (2.0 - warp_phase);
		float angle = atan(wp.z - collapse_center.z, wp.x - collapse_center.x);
		float dist = length(wp.xz - collapse_center.xz);
		VERTEX.y += sin(dist * 0.7 - sim_time * 6.0 + angle * 3.0) * w * 0.65;
		wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	}

	world_pos = wp.xyz;
}

void fragment() {
	// 1. Sample exact underlying turf tile value (locked to world pixel grid)
	vec2 snapped_xz = tn_snap_world_xz(world_pos.xz, world_pixel_density);
	vec4 tile = sample_tile(snapped_xz);

	// Only render grass fringe over grass tiles; discard completely on dirt
	if (tile.r < dirt_threshold) {
		discard;
	}

	// 2. Crisp pixel-art serrated grass-blade silhouette ("毛边")
	float seed_row = floor(v_seed * 97.0);
	float u1 = UV.x * blade_density;
	float c1 = floor(u1);
	float fx1 = fract(u1);
	float r1 = tn_hash21(vec2(c1, seed_row + 3.1));
	float r1_w = tn_hash21(vec2(c1 + 19.0, seed_row + 7.7));
	float peak1 = mix(0.28, 0.96, r1);
	float tooth1 = peak1 - abs(fx1 - 0.5) * mix(0.76, 1.24, r1_w);

	// Secondary staggered tuft layer for organic irregular blade heights
	float u2 = UV.x * (blade_density * 1.45) + 0.37;
	float c2 = floor(u2);
	float fx2 = fract(u2);
	float r2 = tn_hash21(vec2(c2 + 41.0, seed_row + 13.3));
	float peak2 = mix(0.18, 0.78, r2);
	float tooth2 = peak2 - abs(fx2 - 0.5) * 1.15;

	float blade_h = clamp(max(max(tooth1, tooth2), 0.14), 0.14, 1.0);
	// Quantize blade top into crisp pixel-art steps
	float quant_h = floor(blade_h * 6.0 + 0.5) / 6.0;
	float alpha_mask = step(UV.y, quant_h);
	if (alpha_mask < 0.5) {
		discard;
	}

	// 3. Exact grass color from TurfMap grass_color_ramp + subtle tip lift
	float grass_t = clamp((tn_grass_value(tile) - dirt_threshold) / max(1.0 - dirt_threshold, 0.001), 0.0, 1.0);
	vec3 base_col = texture(grass_color_ramp, vec2(grass_t, 0.5)).rgb;
	base_col *= mix(1.0, 1.0 + tip_brighten, smoothstep(0.38, 1.0, UV.y));

	// 4. Space-collapse & warp-dissolve gameplay effects (identical to terrain_turf.gdshader)
	vec3 emit_col = vec3(0.0);
	vec2 delta = world_pos.xz - collapse_center.xz;
	float dist = length(delta);

	if (collapse_active > 0.5) {
		vec2 cr = cr_eval_collapse(world_pos.xz, collapse_center.xz, collapse_radius, sim_time);
		if (cr.x > 0.5) {
			float luma = dot(base_col, vec3(0.299, 0.587, 0.114));
			vec3 gray = mix(vec3(luma * 0.35), collapsed_tint.rgb, 0.65);
			base_col = gray;
		} else if (cr.y > 0.5) {
			base_col = CR_SOLID_RED;
			emit_col = CR_SOLID_RED * 0.9;
		}
	}

	if (warp_phase > 0.001) {
		float w = warp_phase <= 1.0 ? warp_phase : (2.0 - warp_phase);
		float n = tn_hash21(floor(world_pos.xz * 1.5));
		float shimmer = sin(dist * 1.2 - sim_time * 10.0) * 0.5 + 0.5;
		vec3 refract_col = mix(vec3(0.25, 0.75, 1.0), vec3(0.85, 0.45, 1.0), shimmer);
		base_col = mix(base_col, refract_col, w * 0.65);
		emit_col += refract_col * w * 0.85;
		if (n < w * 0.92) {
			discard;
		}
	}

	ALBEDO = clamp(base_col, vec3(0.0), vec3(1.0));
	EMISSION = emit_col;
	ALPHA = alpha_mask;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	ROUGHNESS = 0.92;
}

void light() {
	sl_light(
		ALBEDO, dot(NORMAL, LIGHT), LIGHT_COLOR, ATTENUATION, LIGHT_IS_DIRECTIONAL,
		terminator, softness,
		world_shadow_dark.rgb, world_shadow_light.rgb,
		lit_base_color.rgb, lit_highlight_color.rgb,
		1.35, 1.35, shadow_saturation, shadow_hue_shift, 0.12, 0.0,
		DIFFUSE_LIGHT
	);
}
