shader_type spatial;
render_mode cull_disabled, ambient_light_disabled, specular_disabled;

#include "res://shaders/stylized_light.gdshaderinc"
#include "res://shaders/terrain_noise.gdshaderinc"
#include "res://shaders/collapse_ring.gdshaderinc"

global uniform vec3 player_world_pos;
global uniform float warp_phase;
global uniform float sim_time;

group_uniforms SpriteAtlas;
// 3-column palette-encoded pixel-art atlas (0: grass clump, 1: white-yellow flowers, 2: colored wildflowers)
// R = part id (0.0 base, 0.25 mid, 0.50 tip, 0.75 petal, 1.0 center), G = pixel shading, A = alpha cutout
uniform sampler2D plant_atlas : filter_nearest, repeat_disable;
uniform float alpha_scissor : hint_range(0.1, 0.9) = 0.5;
group_uniforms;

group_uniforms TurfAdaptation;
// Bound automatically from BiomeWorldGenerator.terrain_material so each plant adapts to the exact turf below it.
uniform bool use_turf_ramp = false;
uniform sampler2D tile_value_tex : filter_nearest, repeat_disable;
uniform sampler2D grass_color_ramp : source_color, filter_linear, repeat_disable;
uniform float world_size : hint_range(16.0, 1024.0) = 128.0;
uniform float tile_size : hint_range(0.4, 4.0) = 1.25;
uniform float dirt_threshold : hint_range(0.05, 0.75) = 0.28;
uniform vec2 noise_seed_offset = vec2(13.7, 29.4);
uniform float world_pixel_density : hint_range(2.0, 20.0) = 8.0;
uniform float edge_noise_scale : hint_range(0.05, 2.0) = 0.62;
uniform float edge_breakup_strength : hint_range(0.0, 1.5) = 0.68;
uniform float hf_breakup_scale : hint_range(0.5, 8.0) = 3.8;
uniform float hf_island_strength : hint_range(0.0, 1.0) = 0.48;
uniform float turf_adapt_strength : hint_range(0.0, 1.0) = 0.90;
// Per-plant-type foliage adjustments relative to local ground turf color
uniform vec4 grass_clump_foliage_tint : source_color = vec4(0.98, 1.02, 0.94, 1.0);
uniform vec4 grass_clump_tip_warmth : source_color = vec4(1.12, 1.08, 0.84, 1.0);
uniform float grass_clump_tip_lift : hint_range(0.0, 0.5) = 0.20;
uniform vec4 flower1_foliage_tint : source_color = vec4(0.84, 0.94, 0.92, 1.0);
uniform float flower1_tip_lift : hint_range(0.0, 0.5) = 0.10;
uniform vec4 flower2_foliage_tint : source_color = vec4(1.04, 1.06, 0.88, 1.0);
uniform float flower2_tip_lift : hint_range(0.0, 0.5) = 0.16;
uniform float flower_env_adapt_strength : hint_range(0.0, 0.5) = 0.12;
group_uniforms;

group_uniforms GrassColors;
// Fallback & blendable base grass palette (used when use_turf_ramp is false or turf_adapt_strength < 1.0)
uniform vec4 grass_base_color : source_color = vec4(0.32, 0.52, 0.38, 1.0);
uniform vec4 grass_mid_color : source_color = vec4(0.46, 0.68, 0.41, 1.0);
uniform vec4 grass_tip_color : source_color = vec4(0.66, 0.83, 0.44, 1.0);
uniform vec4 grass_alt_tip_color : source_color = vec4(0.54, 0.78, 0.48, 1.0);
group_uniforms;

group_uniforms FlowerColors;
uniform vec4 flower1_petal_color : source_color = vec4(0.98, 0.97, 0.91, 1.0);
uniform vec4 flower1_center_color : source_color = vec4(0.98, 0.78, 0.20, 1.0);
uniform vec4 flower2_petal_color : source_color = vec4(0.96, 0.57, 0.62, 1.0);
uniform vec4 flower2_center_color : source_color = vec4(0.99, 0.86, 0.36, 1.0);
group_uniforms;

group_uniforms GroundBlending;
uniform vec4 ground_blend_color : source_color = vec4(0.42, 0.60, 0.43, 1.0);
uniform float ground_blend_strength : hint_range(0.0, 1.0) = 0.45;
uniform float ground_blend_height : hint_range(0.05, 0.65) = 0.34;
uniform float bottom_ao_strength : hint_range(0.0, 0.65) = 0.18;
group_uniforms;

group_uniforms DistanceAndWind;
uniform float visible_radius : hint_range(4.0, 60.0) = 19.0;
uniform float fade_band : hint_range(1.0, 12.0) = 4.5;
uniform float wind_strength : hint_range(0.0, 0.15) = 0.025;
uniform float wind_speed : hint_range(0.0, 4.0) = 1.25;
group_uniforms;

group_uniforms LightingAndCollapse;
uniform vec4 lit_base_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 lit_highlight_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float terminator : hint_range(-0.5, 0.5) = 0.05;
uniform float softness : hint_range(0.005, 0.3) = 0.05;
uniform float shadow_saturation : hint_range(0.8, 1.8) = 1.15;
uniform float shadow_hue_shift : hint_range(0.0, 1.0) = 0.45;
uniform vec4 collapsed_tint : source_color = vec4(0.14, 0.13, 0.19, 1.0);
uniform vec4 edge_glow_color : source_color = vec4(0.95, 0.32, 0.65, 1.0);
group_uniforms;

varying vec3 world_pos;
varying vec2 v_root_xz;
varying float v_variant;
varying float v_tint;
varying float v_jitter;
varying float v_vis_factor;

// Mirrors terrain_turf.gdshader's sample_tile_value() so each plant cluster samples
// the exact same local grass color ramp tone directly under its root XZ.
vec3 sample_local_ground_grass(vec2 root_xz) {
	vec2 snapped_xz = tn_snap_world_xz(root_xz, world_pixel_density);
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
	float tile_val = tn_grass_value(tn_fetch_tile(tile_value_tex, warped_xz, world_size));
	float grass_t = clamp((tile_val - dirt_threshold) / max(1.0 - dirt_threshold, 0.001), 0.0, 1.0);
	return texture(grass_color_ramp, vec2(grass_t, 0.5)).rgb;
}

void vertex() {
	vec3 inst_origin = MODEL_MATRIX[3].xyz;
	v_root_xz = inst_origin.xz;

	float dist_player = length(inst_origin.xz - player_world_pos.xz);
	v_vis_factor = 1.0 - smoothstep(visible_radius - fade_band, visible_radius, dist_player);

	// Upward-unified normal so crossed cards share identical sun/shadow lighting with the turf
	NORMAL = vec3(0.0, 1.0, 0.0);

	// Per-instance attributes packed in INSTANCE_CUSTOM:
	// x = variant index (0: grass clump, 1: white-yellow flower, 2: colored wildflower)
	// y = wind phase (0..TAU)
	// z = foliage tint mix (0..1)
	// w = subtle brightness jitter (0..1)
	v_variant = INSTANCE_CUSTOM.x;
	float phase = INSTANCE_CUSTOM.y;
	v_tint = INSTANCE_CUSTOM.z;
	v_jitter = INSTANCE_CUSTOM.w;

	float height_t = clamp(1.0 - UV.y, 0.0, 1.0);

	// Smooth GPU distance shrink at horizon to eliminate pop-in and save fillrate
	VERTEX *= v_vis_factor;

	// Very subtle, optional meadow breeze anchored firmly at the base
	if (wind_strength > 0.0005 && v_vis_factor > 0.01) {
		float bend = height_t * height_t * v_vis_factor;
		float breeze = sin(sim_time * wind_speed + inst_origin.x * 0.24 + inst_origin.z * 0.19 + phase);
		float gust = cos(sim_time * (wind_speed * 0.62) - inst_origin.x * 0.13 + inst_origin.z * 0.21 + phase * 1.4);
		VERTEX.x += (breeze * 0.72 + gust * 0.28) * wind_strength * bend;
		VERTEX.z += (gust * 0.60 - breeze * 0.25) * wind_strength * 0.7 * bend;
	}

	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	world_pos = wp.xyz;
}

void fragment() {
	if (v_vis_factor < 0.04) {
		discard;
	}
	if (warp_phase > 0.001) {
		float w = warp_phase <= 1.0 ? warp_phase : (2.0 - warp_phase);
		if (w > 0.35) {
			discard;
		}
	}

	float var_idx = clamp(floor(v_variant + 0.5), 0.0, 2.0);
	float tile_w = 1.0 / 3.0;
	float local_u = clamp(UV.x, 0.002, 0.998);
	float local_v = clamp(UV.y, 0.002, 0.998);
	vec2 atlas_uv = vec2((var_idx + local_u) * tile_w, local_v);

	vec4 mask_sample = texture(plant_atlas, atlas_uv);
	if (mask_sample.a < alpha_scissor) {
		discard;
	}

	float part_id = mask_sample.r;
	float shade_mul = mix(0.86, 1.12, mask_sample.g);
	float height_t = clamp(1.0 - local_v, 0.0, 1.0);

	// Sample exact local ground grass color at the cluster's root XZ (consistent across the whole cluster)
	float adapt = use_turf_ramp ? clamp(turf_adapt_strength, 0.0, 1.0) : 0.0;
	vec3 sampled_ground = use_turf_ramp ? sample_local_ground_grass(v_root_xz) : ground_blend_color.rgb;
	vec3 effective_ground = mix(ground_blend_color.rgb, sampled_ground, adapt);

	// Derive per-plant-type foliage palette relative to sampled_ground
	vec3 adapted_base;
	vec3 adapted_mid;
	vec3 adapted_tip;
	if (var_idx < 0.5) {
		// Type 0: Grass Clump — seamless ground-matched base, rich mid, warm sunlit tips
		adapted_base = sampled_ground * 0.93;
		adapted_mid = sampled_ground * grass_clump_foliage_tint.rgb * 1.02;
		vec3 warm_tip = sampled_ground * grass_clump_tip_warmth.rgb * (1.0 + grass_clump_tip_lift);
		vec3 cool_tip = sampled_ground * grass_clump_foliage_tint.rgb * (1.0 + grass_clump_tip_lift * 0.85) * vec3(0.94, 1.04, 1.05);
		adapted_tip = mix(warm_tip, cool_tip, v_tint);
	} else if (var_idx < 1.5) {
		// Type 1: White & Yellow Flower Cluster — slightly cooler/deeper leaves so white petals pop
		vec3 f1_tint = flower1_foliage_tint.rgb;
		adapted_base = sampled_ground * mix(vec3(1.0), f1_tint, 0.55) * 0.90;
		adapted_mid = sampled_ground * f1_tint * 0.96;
		adapted_tip = sampled_ground * f1_tint * (1.0 + flower1_tip_lift) * mix(vec3(1.0), vec3(0.95, 1.04, 1.02), v_tint);
	} else {
		// Type 2: Colored Wildflower Cluster — slightly warmer, livelier leaves distinct from Type 0 & Type 1
		vec3 f2_tint = flower2_foliage_tint.rgb;
		adapted_base = sampled_ground * mix(vec3(1.0), f2_tint, 0.55) * 0.92;
		adapted_mid = sampled_ground * f2_tint * 1.03;
		adapted_tip = sampled_ground * f2_tint * (1.0 + flower2_tip_lift) * mix(vec3(1.04, 1.02, 0.92), vec3(0.98, 1.04, 0.98), v_tint);
	}

	vec3 eff_base = mix(grass_base_color.rgb, clamp(adapted_base, vec3(0.0), vec3(1.0)), adapt);
	vec3 eff_mid = mix(grass_mid_color.rgb, clamp(adapted_mid, vec3(0.0), vec3(1.0)), adapt);
	vec3 eff_tip = mix(mix(grass_tip_color.rgb, grass_alt_tip_color.rgb, v_tint), clamp(adapted_tip, vec3(0.0), vec3(1.0)), adapt);

	vec3 base_col;
	bool is_flower_part = false;
	if (part_id < 0.15) {
		base_col = eff_base;
	} else if (part_id < 0.40) {
		base_col = eff_mid;
	} else if (part_id < 0.65) {
		base_col = eff_tip;
	} else if (part_id < 0.88) {
		is_flower_part = true;
		base_col = (var_idx < 1.5) ? flower1_petal_color.rgb : flower2_petal_color.rgb;
	} else {
		is_flower_part = true;
		base_col = (var_idx < 1.5) ? flower1_center_color.rgb : flower2_center_color.rgb;
	}

	// Subtle luminance-preserving ground-hue harmonization on blossoms so flowers feel nestled in the meadow
	if (is_flower_part && adapt > 0.001 && flower_env_adapt_strength > 0.001) {
		float g_luma = max(dot(sampled_ground, vec3(0.299, 0.587, 0.114)), 0.15);
		vec3 env_hue = clamp(sampled_ground / g_luma, vec3(0.68), vec3(1.32));
		base_col = mix(base_col, base_col * env_hue, flower_env_adapt_strength * adapt);
	}

	// Pixel-art hand-shaded nuance + very subtle per-instance brightness variation
	base_col *= shade_mul * mix(0.95, 1.05, v_jitter);

	// Ground blending & contact AO on the lower foliage so cards root seamlessly into local turf
	if (!is_flower_part) {
		float ground_t = 1.0 - smoothstep(0.0, max(ground_blend_height, 0.02), height_t);
		base_col = mix(base_col, effective_ground, ground_t * ground_blend_strength);
		base_col *= (1.0 - ground_t * ground_t * bottom_ao_strength);
	}

	vec3 emit_col = vec3(0.0);
	if (collapse_active > 0.5) {
		vec2 cr = cr_eval_collapse(world_pos.xz, collapse_center.xz, collapse_radius, sim_time);
		if (cr.x > 0.5) {
			float luma = dot(base_col, vec3(0.299, 0.587, 0.114));
			base_col = mix(vec3(luma * 0.30), collapsed_tint.rgb, 0.70);
		} else if (cr.y > 0.5) {
			base_col = CR_SOLID_RED;
			emit_col = CR_SOLID_RED * 0.9;
		}
	}

	ALBEDO = clamp(base_col * COLOR.rgb, vec3(0.0), vec3(1.0));
	ALPHA = mask_sample.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_scissor;
	EMISSION = emit_col;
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
