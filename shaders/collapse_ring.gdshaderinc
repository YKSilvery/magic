// Shared fractured, hard-edged solid red collapse ring + detached floating islands.
// Returns vec2(is_collapsed, is_red_ring) with strict binary (0.0 / 1.0) transitions.

global uniform float collapse_radius;
global uniform vec3 collapse_center;
global uniform float collapse_active;

const vec3 CR_SOLID_RED = vec3(0.95, 0.14, 0.22);
const float CR_RING_WIDTH = 0.18;

// Integer cell hashing gives the CPU damage probes and all GPU backends the
// same Voronoi sites, including cells on the negative axes.
uint cr_cell_bits(vec2 p) {
	ivec2 cell = ivec2(floor(p * 32.0 + 0.5));
	uint h = (uint(cell.x) * 1597334673u) ^ (uint(cell.y) * 3812015801u);
	h = (h ^ (h >> 16u)) * 2246822519u;
	return h ^ (h >> 13u);
}

float cr_hash21(vec2 p) {
	return float(cr_cell_bits(p) & 65535u) / 65536.0;
}

vec2 cr_hash22(vec2 p) {
	uint h = cr_cell_bits(p);
	return vec2(float(h & 65535u), float(h >> 16u)) / 65536.0;
}

// Sharp faceted Voronoi F1 distance (creates angular/shattered creases instead of smooth waves)
float cr_voronoi_f1(vec2 p) {
	vec2 n = floor(p);
	vec2 f = fract(p);
	float md = 8.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = vec2(float(i), float(j));
			vec2 o = cr_hash22(n + g) * 0.78 + 0.11;
			vec2 r = g + o - f;
			// Mix Euclidean + Chebyshev for crisp polygonal/crystalline shard facets
			float d_euc = length(r);
			float d_cheb = max(abs(r.x), abs(r.y));
			float d = mix(d_euc, d_cheb, 0.42);
			md = min(md, d);
		}
	}
	return md;
}

// Evaluates detached collapsed island SDF in world meters for a Voronoi cell grid.
// Returns positive distance outside island, negative inside collapsed island core,
// or 99.0 when no island spawns in the cell.
float cr_island_layer_sdf(
	vec2 world_xz,
	float grid_scale,
	float main_sdf,
	float band_start,
	float band_end,
	float spawn_prob,
	float min_r,
	float max_r,
	vec2 seed_offset
) {
	if (main_sdf < band_start - 0.5 || main_sdf > band_end) {
		return 99.0;
	}
	vec2 p = world_xz * grid_scale + seed_offset;
	vec2 n = floor(p);
	vec2 f = fract(p);
	float best_sdf = 99.0;

	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 cell = n + vec2(float(i), float(j));
			float h_spawn = cr_hash21(cell + seed_offset * 1.7);
			if (h_spawn > spawn_prob) {
				continue;
			}
			vec2 jitter = cr_hash22(cell + seed_offset * 3.1) * 0.64 + 0.18;
			vec2 rel = vec2(float(i), float(j)) + jitter - f;

			// Angular faceted shard distance (broken polygon look, not soft circle)
			float ang = atan(rel.y, rel.x);
			float h_rot = cr_hash21(cell + vec2(19.3, 47.1)) * 6.2831853;
			float facet = 0.84 + 0.24 * abs(fract((ang + h_rot) * 0.7957747) - 0.5) * 2.0;
			float d_cell = mix(length(rel), max(abs(rel.x), abs(rel.y)), 0.35) * facet;
			float d_world = d_cell / grid_scale;

			// Island grows as the main collapse frontier approaches and merges into it
			float band_t = 1.0 - clamp((main_sdf - band_start) / max(band_end - band_start, 0.01), 0.0, 1.0);
			float h_size = cr_hash21(cell + vec2(71.9, 13.7));
			float isl_r = mix(min_r, max_r, h_size) * band_t;

			// Require a real collapsed core so vanishing islands never leave stray red dots
			if (isl_r >= 0.11) {
				best_sdf = min(best_sdf, d_world - isl_r);
			}
		}
	}
	return best_sdf;
}

// Main entry point: returns vec2(is_collapsed, is_red_ring), both strictly 0.0 or 1.0.
vec2 cr_eval_collapse(vec2 world_xz, vec2 center_xz, float radius, float sim_t) {
	vec2 delta = world_xz - center_xz;
	float dist = length(delta);

	if (radius <= 0.05) {
		return vec2(step(radius, dist), 0.0);
	}

	// All detached shards and the red stripe fit in this band. Avoid evaluating
	// the multi-scale field across the rest of the world.
	if (radius - dist > 4.5) { return vec2(0.0, 0.0); }
	if (dist - radius > 2.0) { return vec2(1.0, 0.0); }

	// Slow crystalline drift so the fractured frontier feels alive without wavy wobble
	vec2 drift = vec2(sim_t * 0.035, -sim_t * 0.025);

	// Multi-scale faceted Voronoi breakup for jagged, broken frontier edges
	float v_coarse = cr_voronoi_f1(world_xz * 0.42 + vec2(3.1, 7.4) + drift * 0.5);
	float v_med = cr_voronoi_f1(world_xz * 1.15 - vec2(11.2, 5.8) - drift);
	float v_fine = cr_voronoi_f1(world_xz * 2.45 + vec2(27.3, 19.6));

	float fracture_disp = (v_coarse - 0.44) * 1.35 + (v_med - 0.44) * 0.50 + (v_fine - 0.44) * 0.22;
	float main_sdf = (radius - dist) + fracture_disp;

	// Detached floating collapsed islands & small splinters ahead of the main frontier
	float combined_sdf = main_sdf;
	if (radius > 0.9) {
		float isl_med = cr_island_layer_sdf(
			world_xz, 0.36, main_sdf,
			0.22, 3.35, 0.56, 0.28, 0.62,
			vec2(5.7, 13.2)
		);
		float isl_small = cr_island_layer_sdf(
			world_xz, 0.68, main_sdf,
			0.14, 2.05, 0.48, 0.16, 0.34,
			vec2(31.4, 9.8)
		);
		combined_sdf = min(combined_sdf, min(isl_med, isl_small));
	}

	float is_collapsed = step(combined_sdf, 0.0);
	float is_red_ring = step(0.0, combined_sdf) * step(combined_sdf, CR_RING_WIDTH);
	return vec2(is_collapsed, is_red_ring);
}

vec3 cr_collapsed_color(vec3 color) {
	float luma = dot(color, vec3(0.299, 0.587, 0.114));
	return mix(vec3(luma * 0.35), vec3(0.14, 0.13, 0.19), 0.65);
}

// The pond and emergent reeds share the fractured frontier with the ground.
vec3 cr_surface_color(vec3 color, vec2 xz, float time) {
	if (collapse_active > 0.5) {
		vec2 mask = cr_eval_collapse(xz, collapse_center.xz, collapse_radius, time);
		if (mask.x > 0.5) {
			return cr_collapsed_color(color);
		}
		if (mask.y > 0.5) { return CR_SOLID_RED; }
	}
	return color;
}
