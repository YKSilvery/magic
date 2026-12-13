shader_type spatial;
render_mode cull_back, ambient_light_disabled, specular_disabled;

#include "res://shaders/stylized_light.gdshaderinc"
#include "res://shaders/terrain_noise.gdshaderinc"
#include "res://shaders/courtyard_stone.gdshaderinc"
#include "res://shaders/collapse_ring.gdshaderinc"

uniform vec4 wake_bands[4];
uniform bool wake_active = false;

// Each stamp stores the impact world position and the maximum burn radius.
uniform vec4 scorch_stamps[32];
uniform float scorch_times[32];
uniform int scorch_count = 0;
uniform float scorch_elapsed = 0.0;
uniform float scorch_duration = 2.0;

global uniform float warp_phase;
global uniform float sim_time;

group_uniforms TilemapTurf;
// R and B are fetched by tile index. Only the vertex deformation mask (A)
// is interpolated to keep neighbouring ground meshes joined at the banks.
uniform sampler2D tile_value_tex : filter_linear, repeat_disable;
uniform sampler2D sand_value_tex : filter_nearest, repeat_disable;
uniform float world_size : hint_range(16.0, 1024.0) = 128.0;
uniform float tile_size : hint_range(0.4, 4.0) = 1.25;
uniform float dirt_threshold : hint_range(0.05, 0.75) = 0.28;
uniform vec2 noise_seed_offset = vec2(13.7, 29.4);
group_uniforms;

group_uniforms ColorRamps;
// Independent Color Ramps: each tile's single value maps directly into its category's ramp
uniform sampler2D grass_color_ramp : source_color, filter_linear, repeat_disable;
uniform sampler2D dirt_color_ramp : source_color, filter_linear, repeat_disable;
uniform vec4 sand_dark_color : source_color = vec4(0.32, 0.23, 0.13, 1.0);
uniform vec4 sand_light_color : source_color = vec4(0.72, 0.61, 0.42, 1.0);
group_uniforms;

group_uniforms PixelGridAndBreakup;
// World-space pixel density (texels per meter), locked to world XZ (zero camera-rotation slide)
uniform float world_pixel_density : hint_range(2.0, 20.0) = 8.0;
uniform float edge_noise_scale : hint_range(0.05, 2.0) = 0.62;
uniform float edge_breakup_strength : hint_range(0.0, 1.5) = 0.68;
// High-frequency detached islands ("破形小岛") between grass-grass & dirt-dirt tones
uniform float hf_breakup_scale : hint_range(0.5, 8.0) = 3.8;
uniform float hf_island_strength : hint_range(0.0, 1.0) = 0.48;
group_uniforms;

group_uniforms MicroTexture;
uniform float micro_noise_scale : hint_range(2.0, 20.0) = 8.0;
uniform float micro_noise_strength : hint_range(0.0, 0.20) = 0.032;
uniform float micro_mask_scale : hint_range(0.02, 0.8) = 0.16;
uniform float micro_mask_threshold : hint_range(0.0, 0.95) = 0.48;
group_uniforms;

group_uniforms GrassElevationStep;
// Vertical side-wall shading for real 3D height difference between grass and dirt
uniform float side_wall_shade : hint_range(0.2, 1.0) = 0.84;
uniform vec4 side_wall_tint : source_color = vec4(0.88, 0.90, 0.80, 1.0);
uniform float side_wall_dirt_blend : hint_range(0.0, 1.0) = 0.52;
uniform float side_wall_light_wrap : hint_range(0.0, 1.0) = 0.68;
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
varying vec3 world_normal;
varying flat float v_tile_val;
varying float v_is_grass;
varying float v_has_step_mesh;
varying flat float pond_block;
varying flat float rock_face;
varying flat float ruin_deck;
varying float v_wall_ao;

// Samples the discretized tile value at a world-space snapped XZ coordinate,
// with subtle pixel-art breakup for internal tile color transitions.
vec2 turf_sample_xz(vec2 snapped_xz) {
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
		// Domain-warped 2-scale irregular islands so internal flecks & peninsulas aren't uniform dots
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
	return warped_xz;
}

vec3 sand_color(ivec2 cell) {
	float value = texelFetch(sand_value_tex, cell, 0).r;
	return mix(sand_dark_color.rgb, sand_light_color.rgb, value);
}

vec3 terrain_scorch(vec3 base_col, vec2 snapped_xz, vec3 surface) {
	float char_depth = 0.0;
	float toasted_edge = 0.0;
	for (int i = 0; i < scorch_count; i++) {
		vec4 stamp = scorch_stamps[i];
		vec3 offset = vec3(snapped_xz.x, surface.y, snapped_xz.y) - stamp.xyz;
		float distance_squared = dot(offset, offset);
		if (distance_squared > stamp.w * stamp.w) {
			continue;
		}
		float distance_ratio = sqrt(distance_squared) / stamp.w;
		float t = clamp((scorch_elapsed - scorch_times[i]) / scorch_duration, 0.0, 1.0);
		float spread = 1.0 - 0.90 * (1.0 - t) * (1.0 - t);
		float angle = dot(offset.xz, offset.xz) > 0.000001 ? atan(offset.z, offset.x) : 0.0;
		float phase = dot(stamp.xz, vec2(0.47, 0.31));
		float contour = 0.84 + 0.085 * sin(3.0 * angle + phase) + 0.05 * sin(7.0 * angle - phase) + 0.025 * cos(11.0 * angle + phase);
		float edge = spread * contour + 0.025 * (tn_hash21(floor(snapped_xz * 9.0)) - 0.5);
		char_depth = max(char_depth, 1.0 - smoothstep(edge - 0.14, edge - 0.055, distance_ratio));
		toasted_edge = max(toasted_edge, 1.0 - smoothstep(edge - 0.065, edge + 0.055, distance_ratio));
	}
	float ash_noise = tn_hash21(floor(snapped_xz * 8.0) + vec2(9.0, 19.0));
	vec3 ash = mix(vec3(0.020, 0.012, 0.009), vec3(0.077, 0.045, 0.028), ash_noise);
	base_col = mix(base_col, vec3(0.22, 0.116, 0.035), toasted_edge * 0.72);
	return mix(base_col, ash, char_depth * 0.91);
}

void vertex() {
	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	vec2 map_uv = wp.xz / world_size + vec2(0.5);
	pond_block = float(COLOR.b > 0.82 && COLOR.b < 0.98);
	rock_face = float(COLOR.b > 0.67 && COLOR.b < 0.74);
	ruin_deck = float(COLOR.b > 0.58 && COLOR.b < 0.67);
	// The pond mesh already carries the same deformed corners as its collider.
	float bank_lock = max(pond_block, textureLod(tile_value_tex, map_uv, 0.0).a);
	// A shared lock at both sides of replacement terrain keeps its real
	// step edges joined even when an adjacent top happens to be bare turf.
	vec4 page = court_page(wp.xz, world_size);
	if (page.z > 0.0 && abs(page.w) < 10.0) { bank_lock = max(bank_lock, 1.0 - smoothstep(23.0, 27.0, length(wp.xz - page.xy))); }
	if ((COLOR.b > 0.58 && COLOR.b < 0.74) ||
			(page.z > 0.0 && textureLod(stone_pages, court_uv(wp.xz, page), 0.0).g > 0.0)) {
		bank_lock = 1.0;
	}
	// A shared corner offset shears each logical block. Bilinear interpolation
	// keeps fine grass-edge subdivisions joined to their coarse neighbours.
	float grid_count = floor(world_size / tile_size + 0.5);
	vec2 grid = map_uv * grid_count;
	vec2 cell = floor(grid);
	vec2 f = fract(grid);
	vec2 id = cell + floor(noise_seed_offset);
	vec2 dxz = mix(mix(tn_hash22(id), tn_hash22(id + vec2(1,0)), f.x),
			mix(tn_hash22(id + vec2(0,1)), tn_hash22(id + vec2(1,1)), f.x), f.y);
	vec2 offset = dxz * tile_size * 0.20 * (1.0 - bank_lock) * (1.0 - smoothstep(world_size * 0.5 - 9.0 * tile_size, world_size * 0.5 - 6.0 * tile_size, length(wp.xz)));
	VERTEX.xz += offset;
	wp.xz += offset;
	world_pos = wp.xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);

	// Stepped terrain mesh encodes:
	// COLOR.r = tile_val, COLOR.g = is_grass (1/0), COLOR.b = 0.5 (marker), COLOR.a = wall AO
	v_tile_val = COLOR.r;
	v_is_grass = COLOR.g;
	v_has_step_mesh = (COLOR.b > 0.25 && COLOR.b < 0.55) ? 1.0 : 0.0;
	v_wall_ao = COLOR.a;

	if (warp_phase > 0.001) {
		float w = warp_phase <= 1.0 ? warp_phase : (2.0 - warp_phase);
		float angle = atan(wp.z - collapse_center.z, wp.x - collapse_center.x);
		float dist = length(wp.xz - collapse_center.xz);
		VERTEX.y += sin(dist * 0.7 - sim_time * 6.0 + angle * 3.0) * w * 0.65;
	}
}

void fragment() {
	// The deformed outer tile faces define the silhouette.
	// 1. Lock sampling to world-space pixel grid (cross-chunk continuous, zero rotation slide)
	vec2 snapped_xz = tn_snap_world_xz(world_pos.xz, world_pixel_density);
	bool is_side_wall = abs(world_normal.y) < 0.5;

	vec3 base_col;
	vec4 page = court_page(world_pos.xz, world_size);
	vec3 stone_uv = court_uv(world_pos.xz, page);
	vec3 stone = vec3(0.0);
	if (page.z > 0.0 && pond_block < 0.5) {
		stone = texture(stone_pages, stone_uv).rgb;
	}
	if (rock_face > 0.5) {
		base_col = mix(vec3(0.103, 0.134, 0.141), vec3(0.442, 0.442, 0.373), v_tile_val);
	} else if (stone.g > 0.0) {
		base_col = court_paving(world_pos.xz, stone_uv, page, stone);
	} else {
		ivec2 cell = tn_tile_cell(textureSize(tile_value_tex, 0), turf_sample_xz(snapped_xz), world_size);
		if (pond_block > 0.5) {
			base_col = sand_color(cell);
			if (is_side_wall) {
				base_col *= vec3(0.69, 0.77, 0.81);
			}
		} else if (is_side_wall) {
			// Vertical turf-step face: soft vertical gradient from raised grass top
			// down into a warm mossy/earthy blend toward the adjacent dirt bottom.
			float t_val = (v_has_step_mesh > 0.5) ? v_tile_val : tn_grass_value(texelFetch(tile_value_tex, cell, 0));
			float grass_t = clamp((t_val - dirt_threshold) / max(1.0 - dirt_threshold, 0.001), 0.0, 1.0);
			vec3 grass_col = texture(grass_color_ramp, vec2(grass_t, 0.5)).rgb;
			vec3 dirt_col = texture(dirt_color_ramp, vec2(0.55, 0.5)).rgb;
			// v_wall_ao carries vertical height along the step face (1.0 = top grass edge, 0.0 = bottom dirt edge)
			float wall_h = clamp(v_wall_ao, 0.0, 1.0);
			float dirt_mix = (1.0 - wall_h) * side_wall_dirt_blend;
			vec3 blended = mix(grass_col, dirt_col, dirt_mix);
			vec3 tint_mix = mix(side_wall_tint.rgb, vec3(1.0), wall_h * 0.65);
			float shade_mix = mix(side_wall_shade, mix(side_wall_shade, 1.0, 0.55), wall_h);
			base_col = blended * tint_mix * shade_mix;
		} else {
			// Top face: category strictly matches 3D stepped geometry when present
			vec4 tile = texelFetch(tile_value_tex, cell, 0);
			float sampled_val = tile.r;
			bool is_grass = (v_has_step_mesh > 0.5) ? v_is_grass > 0.5 : sampled_val >= dirt_threshold;
			// R follows cover and dirt. G stores the meadow colour at that same cell,
			// including underneath worn-off turf. The cut never darkens surviving tips.
			float soil_value = sampled_val < dirt_threshold ? sampled_val : v_tile_val;
			float tile_val = is_grass ? tn_grass_value(tile) : soil_value;

			if (is_grass) {
				float grass_t = clamp((tile_val - dirt_threshold) / max(1.0 - dirt_threshold, 0.001), 0.0, 1.0);
				base_col = texture(grass_color_ramp, vec2(grass_t, 0.5)).rgb;
				if (ruin_deck < 0.5 && scorch_count > 0) {
					base_col = terrain_scorch(base_col, snapped_xz, world_pos);
				}
			} else {
				float dirt_t = clamp(tile_val / max(dirt_threshold, 0.001), 0.0, 1.0);
				base_col = texture(dirt_color_ramp, vec2(dirt_t, 0.5)).rgb;
				if (tile.b > 0.0) {
					base_col = mix(base_col, sand_color(cell), smoothstep(0.04, 0.87, tile.b));
				}
			}
		}

		// Overlay the same sparse, world-locked flecks after choosing the tile colour.
		if ((!is_side_wall || pond_block > 0.5) && micro_noise_strength > 0.0001) {
			float mask_n = tn_perlin_01(snapped_xz * micro_mask_scale + noise_seed_offset * 1.9 + vec2(61.4, 23.8));
			float micro_mask = smoothstep(micro_mask_threshold, min(micro_mask_threshold + 0.22, 0.99), mask_n);
			vec2 grain_pos = world_pos.xz;
			if (is_side_wall) {
				grain_pos = vec2(abs(world_normal.x) > abs(world_normal.z) ? world_pos.z : world_pos.x, world_pos.y);
			}
			float h = tn_hash21(floor(grain_pos * micro_noise_scale) + floor(noise_seed_offset)) * 2.0 - 1.0;
			base_col *= 1.0 + sign(h) * step(0.40, abs(h)) * micro_noise_strength * micro_mask;
		}
	}

	if (rock_face > 0.5 || ruin_deck > 0.5) {
		base_col = court_ledge(base_col, world_pos, is_side_wall, UV, UV2);
	}

	// Space-collapse & warp-dissolve gameplay effects
	vec3 emit_col = vec3(0.0);
	vec2 delta = world_pos.xz - collapse_center.xz;
	float dist = length(delta);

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

	// Project waking shock fronts onto the real stairs and fractured ground.
	if (wake_active) {
		for (int i = 0; i < 4; i++) {
			vec4 wave = wake_bands[i];
			if (wave.w <= 0.0 || abs(distance(world_pos.xz, wave.xy) - wave.z) > 1.0) { continue; }
			float chips = (cr_voronoi_f1(snapped_xz * 1.7) - 0.45) * 0.65;
			float stripe = abs(distance(snapped_xz, wave.xy) - wave.z + chips);
			float glow = (1.0 - smoothstep(0.06, 0.18, stripe)) * wave.w;
			base_col = mix(base_col, vec3(1.0), glow);
			emit_col += vec3(glow * 0.65);
		}
	}

	ALBEDO = clamp(base_col, vec3(0.0), vec3(1.0));
	EMISSION = emit_col;
	ROUGHNESS = 0.92;
}

void light() {
	bool is_side_wall = abs(world_normal.y) < 0.5;
	float ndl = dot(NORMAL, LIGHT);
	float eff_softness = softness;
	if (is_side_wall && pond_block < 0.5) {
		// Wrap lighting toward ground-up normal so tiny step faces don't snap to a dark black trench.
		// Pond bank walls (pond_block > 0.5) are tall vertical banks and keep true directional NdotL
		// so grazing / back-facing banks transition cleanly into form shadow without shadow-edge moire.
		vec3 up_view = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
		ndl = mix(ndl, dot(up_view, LIGHT), side_wall_light_wrap);
		eff_softness = max(softness, 0.14);
	}
	sl_light(
		ALBEDO, ndl, LIGHT_COLOR, ATTENUATION, LIGHT_IS_DIRECTIONAL,
		terminator, eff_softness,
		world_shadow_dark.rgb, world_shadow_light.rgb,
		lit_base_color.rgb, lit_highlight_color.rgb,
		1.35, 1.35, shadow_saturation, shadow_hue_shift, 0.12, 0.0,
		DIFFUSE_LIGHT
	);
}
