// Stylized irregular 3D frost-crust overlay for creatures and player slime.
// Uses object-space 3D multi-octave noise + angular crystalline facets so frost
// clings to each mesh without swimming during movement or rotation.
// All colors are tuned in linear RGB so sunlit cel-shaded surfaces preserve
// crisp icy-blue / pale-cyan / snow-white crystal facets without clipping flat white.

float frost_hash31(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.x + p.y) * p.z);
}

float frost_noise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	vec3 u = f * f * (3.0 - 2.0 * f);

	float n000 = frost_hash31(i + vec3(0.0, 0.0, 0.0));
	float n100 = frost_hash31(i + vec3(1.0, 0.0, 0.0));
	float n010 = frost_hash31(i + vec3(0.0, 1.0, 0.0));
	float n110 = frost_hash31(i + vec3(1.0, 1.0, 0.0));
	float n001 = frost_hash31(i + vec3(0.0, 0.0, 1.0));
	float n101 = frost_hash31(i + vec3(1.0, 0.0, 1.0));
	float n011 = frost_hash31(i + vec3(0.0, 1.0, 1.0));
	float n111 = frost_hash31(i + vec3(1.0, 1.0, 1.0));

	float nx00 = mix(n000, n100, u.x);
	float nx10 = mix(n010, n110, u.x);
	float nx01 = mix(n001, n101, u.x);
	float nx11 = mix(n011, n111, u.x);

	float nxy0 = mix(nx00, nx10, u.y);
	float nxy1 = mix(nx01, nx11, u.y);

	return mix(nxy0, nxy1, u.z);
}

float frost_fbm3(vec3 p) {
	float v = 0.0;
	v += 0.54 * frost_noise3(p);
	p = p * 2.18 + vec3(13.7, -7.3, 5.1);
	v += 0.30 * frost_noise3(p);
	p = p * 2.11 + vec3(-9.2, 11.4, -3.8);
	v += 0.16 * frost_noise3(p);
	return v;
}

// Sharp angular crystalline ridged noise for jagged ice-crust borders & crystal facets
float frost_crystal_ridges(vec3 p) {
	float r1 = 1.0 - abs(frost_noise3(p) * 2.0 - 1.0);
	float r2 = 1.0 - abs(frost_noise3(p * 2.15 + vec3(4.3, -6.1, 8.7)) * 2.0 - 1.0);
	r1 = r1 * r1;
	r2 = r2 * r2;
	return r1 * 0.62 + r2 * 0.38;
}

// Returns frost_mask in [0, 1] and modifies albedo, emission, and roughness in-place.
float apply_frost_overlay(
		inout vec3 albedo,
		inout vec3 emission,
		inout float roughness,
		vec3 local_pos,
		vec3 local_normal,
		float frost_amount) {
	float amt = clamp(frost_amount, 0.0, 1.0);
	if (amt <= 0.001) {
		return 0.0;
	}

	vec3 n = normalize(local_normal);
	// Scale object-space coordinates for crisp jagged frost islands on creature meshes
	vec3 p = local_pos * 4.8;

	// Light angular warp so frost borders fracture like ice crystals instead of round blobs
	vec3 warp = vec3(
		frost_noise3(p * 1.9 + vec3(3.1, -2.4, 5.7)) - 0.5,
		frost_noise3(p * 1.9 + vec3(-4.6, 6.2, -1.9)) - 0.5,
		frost_noise3(p * 1.9 + vec3(7.3, 1.5, -5.2)) - 0.5
	);
	vec3 pw = p + warp * 0.42;

	float base_fbm = frost_fbm3(pw);
	float ridges = frost_crystal_ridges(pw * 1.65 + vec3(2.1, -3.4, 1.7));

	// Calibrated distribution centered near 0.50 so:
	// amt=0.25 -> ~25% patches, amt=0.55 -> ~55% islands, amt=0.90 -> ~88% crust with crevices
	float norm_fbm = clamp((base_fbm - 0.24) / 0.52, 0.0, 1.0);
	float geo_bias = (1.0 - abs(n.y)) * 0.06 + clamp(-n.y, 0.0, 1.0) * 0.05 - 0.055;
	float field = clamp(norm_fbm * 0.72 + ridges * 0.28 + geo_bias, 0.0, 1.0);

	// Continuous threshold driven by frost_amount with crisp cel transition
	// Keep 0.90 leaving ~10-12% dark crevices; 1.0 covers almost completely
	float thresh = mix(0.98, 0.12, pow(amt, 0.92));
	if (amt > 0.95) {
		thresh = mix(thresh, -0.05, (amt - 0.95) / 0.05);
	}
	float frost_mask = smoothstep(thresh - 0.028, thresh + 0.028, field);

	// Crisp icy-blue rim right along the jagged frost threshold edge
	float rim_gate = smoothstep(0.0, 0.08, amt);
	float frost_rim = smoothstep(thresh - 0.085, thresh - 0.012, field)
		* (1.0 - smoothstep(thresh + 0.012, thresh + 0.070, field))
		* rim_gate;

	// Stepped crystalline facets inside the frost crust (chunky stylized cel ice plates)
	float facet_a = frost_crystal_ridges(p * 2.2 + vec3(-5.2, 3.9, 6.4));
	float facet_b = frost_noise3(p * 3.6 + vec3(8.1, -4.7, 2.3));
	float facet_mid = smoothstep(0.32, 0.40, facet_a * 0.72 + facet_b * 0.28);
	float facet_hi = smoothstep(0.56, 0.64, facet_a * 0.76 + facet_b * 0.24);
	float sparkle = smoothstep(0.75, 0.83, facet_a) * smoothstep(0.50, 0.78, facet_b);

	// Linear-space cold palette (prevents sunlit clipping to flat white!)
	// Rim: vivid icy-blue (sRGB ~0.32, 0.70, 0.97)
	vec3 rim_col = vec3(0.085, 0.45, 0.94);
	// Glacier shadow-cyan facet (sRGB ~0.48, 0.80, 0.97)
	vec3 ice_deep = vec3(0.20, 0.60, 0.94);
	// Pale icy-cyan body (sRGB ~0.68, 0.90, 0.99)
	vec3 ice_cyan = vec3(0.42, 0.79, 0.98);
	// Frosty snow-white crystal peaks (sRGB ~0.90, 0.97, 1.0)
	vec3 ice_white = vec3(0.78, 0.93, 1.0);

	float depth_t = clamp((field - thresh) / max(1.0 - thresh, 0.25), 0.0, 1.0);
	vec3 crust_col = mix(ice_deep, ice_cyan, clamp(facet_mid * 0.75 + smoothstep(0.08, 0.42, depth_t) * 0.35, 0.0, 1.0));
	crust_col = mix(crust_col, ice_white, clamp(facet_hi * 0.78 + smoothstep(0.55, 0.90, depth_t) * 0.22, 0.0, 1.0));
	crust_col = mix(crust_col, vec3(0.95, 0.99, 1.0), sparkle * 0.55);

	// Apply crisp icy-blue edge rim first, then layered crystalline frost crust
	vec3 out_col = mix(albedo, mix(albedo * 0.22 + rim_col * 0.78, rim_col, 0.78), frost_rim * 0.95);
	out_col = mix(out_col, crust_col, frost_mask);
	albedo = clamp(out_col, vec3(0.0), vec3(1.0));

	// Subtle cold emission glint: restrained in daylight (keeps cel contrast), brighter at night
	float night_boost = mix(1.45, 0.45, clamp(world_daylight, 0.0, 1.0));
	vec3 cold_emit = vec3(0.06, 0.25, 0.48) * (frost_mask * 0.26 + frost_rim * 0.18) * night_boost
		+ vec3(0.22, 0.58, 0.88) * sparkle * frost_mask * 0.28;
	emission = max(emission, cold_emit);

	// Glossy icy roughness on frosted patches for cooled specular highlight
	roughness = mix(roughness, 0.10, frost_mask);
	return frost_mask;
}
