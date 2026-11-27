// Shared world-space deterministic Perlin noise & base color-field library.
// Designed to be shared by terrain_turf.gdshader and future crossed-quad grass
// so vegetation and ground share the exact same world-space color field.

// Cross-GPU deterministic hash without sin() precision drift (Dave Hoskins).
vec2 tn_hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	vec2 h = fract((p3.xx + p3.yz) * p3.zy);
	return normalize(h * 2.0 - 1.0 + vec2(1e-4));
}

float tn_hash21(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// True C2-continuous 2D gradient Perlin noise in [-1, 1].
float tn_perlin(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);

	float a = dot(tn_hash22(i + vec2(0.0, 0.0)), f - vec2(0.0, 0.0));
	float b = dot(tn_hash22(i + vec2(1.0, 0.0)), f - vec2(1.0, 0.0));
	float c = dot(tn_hash22(i + vec2(0.0, 1.0)), f - vec2(0.0, 1.0));
	float d = dot(tn_hash22(i + vec2(1.0, 1.0)), f - vec2(1.0, 1.0));

	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y) * 1.41421356;
}

// 2D Perlin noise normalized to [0, 1].
float tn_perlin_01(vec2 p) {
	return clamp(tn_perlin(p) * 0.5 + 0.5, 0.0, 1.0);
}

// 3-octave fractional Brownian motion Perlin noise in [0, 1].
float tn_fbm3(vec2 p) {
	float v = 0.0;
	float amp = 0.55;
	float freq = 1.0;
	for (int i = 0; i < 3; i++) {
		v += tn_perlin_01(p * freq) * amp;
		p = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80)) * p;
		freq *= 2.07;
		amp *= 0.48;
	}
	return clamp(v / 0.9412, 0.0, 1.0);
}

// Snaps world XZ to a fixed world-space texel grid so pixel-art clusters
// stay locked to the world (zero sliding/swimming on camera rotation).
vec2 tn_snap_world_xz(vec2 world_xz, float pixel_density) {
	float d = max(pixel_density, 0.5);
	return (floor(world_xz * d) + 0.5) / d;
}

// Existing material presets store the cover enum in G as byte 0, 1 or 2.
// Generated palette samples are at least 0.02, outside this reserved range.
float tn_grass_value(vec4 tile) {
	return tile.g <= (2.5 / 255.0) ? tile.r : tile.g;
}

// Breakup moves the lookup point across tile boundaries. Each resulting
// patch takes the one field sample baked at the selected tile's centre.
ivec2 tn_tile_cell(ivec2 grid, vec2 world_xz, float world_size) {
	ivec2 cell = ivec2(floor((world_xz / world_size + vec2(0.5)) * vec2(grid)));
	return clamp(cell, ivec2(0), grid - ivec2(1));
}

vec4 tn_fetch_tile(sampler2D tile_map, vec2 world_xz, float world_size) {
	return texelFetch(tile_map, tn_tile_cell(textureSize(tile_map, 0), world_xz, world_size), 0);
}

// Shared base color-field evaluation:
// Low-frequency Perlin field perturbed by mid-frequency breakup noise.
float tn_sample_color_field(
		vec2 snapped_xz,
		vec2 seed_offset,
		float low_scale,
		float mid_scale,
		float breakup_strength) {
	float low_n = tn_perlin_01(snapped_xz * low_scale + seed_offset);
	float mid_n = tn_fbm3(snapped_xz * mid_scale + seed_offset * 1.73 + vec2(37.2, 91.4)) * 2.0 - 1.0;
	return clamp(low_n + mid_n * breakup_strength, 0.0, 1.0);
}

// Compresses values toward 0.5 so the middle dominant tone occupies ~60% of the
// surface area, while dark/light shades appear only as calm local accents.
float tn_shape_midtone(float value, float dominance) {
	float c = clamp(value, 0.0, 1.0) * 2.0 - 1.0;
	float p = max(dominance, 0.25);
	return clamp(0.5 + sign(c) * pow(abs(c), p) * 0.5, 0.0, 1.0);
}

// Quantizes a [0, 1] scalar into N discrete tiers (e.g. 4..8 steps).
float tn_quantize(float value, float steps) {
	float s = max(floor(steps + 0.5), 2.0);
	return floor(clamp(value, 0.0, 0.9999) * s) / max(s - 1.0, 1.0);
}
