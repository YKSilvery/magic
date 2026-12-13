// RG comes from the generated polygon map. Zero owner means this exact
// ground sample belongs to the meadow (also between detached islets).
uniform sampler2DArray stone_pages : filter_nearest, repeat_disable;
uniform sampler2D stone_index : filter_nearest, repeat_disable;
uniform float stone_page_span = 0.0;
uniform float stone_index_cell = 8.0;

// RG is the centre in world metres, B is a one-based array layer, A is yaw.
vec4 court_page(vec2 p, float diameter) {
	if (stone_page_span <= 0.0) { return vec4(0.0); }
	ivec2 cell = ivec2(floor((p + diameter * 0.5) / stone_index_cell));
	if (any(lessThan(cell, ivec2(0))) || any(greaterThanEqual(cell, textureSize(stone_index, 0)))) { return vec4(0.0); }
	return texelFetch(stone_index, cell, 0);
}

vec3 court_uv(vec2 p, vec4 page) {
	return vec3((p - page.xy) / max(stone_page_span, 1.0) + 0.5, page.z - 1.0);
}

// Old limestone shifts from cool grey to pale buff along the geological
// field. Its value remains constant on the entire hand-broken slab.
vec3 court_limestone(float value) {
	vec3 middle = vec3(0.367, 0.383, 0.352);
	return value < 0.50
		? mix(vec3(0.279, 0.309, 0.307), middle, value * 2.0)
		: mix(middle, vec3(0.478, 0.461, 0.397), value * 2.0 - 1.0);
}

vec3 court_paving(vec2 world_xz, vec3 uv, vec4 page, vec3 sample_data) {
	vec3 stone = court_limestone(sample_data.r);
	vec2 texel = vec2(1.0) / vec2(textureSize(stone_pages, 0).xy);
	// The joint takes exactly one atlas texel, on one side only, and never
	// lays a dark outline outside the flag. Broad faces keep their pure tone.
	float left = texture(stone_pages, uv - vec3(texel.x, 0.0, 0.0)).g;
	float above = texture(stone_pages, uv - vec3(0.0, texel.y, 0.0)).g;
	bool joint = ((left > 0.0 && left != sample_data.g) || (above > 0.0 && above != sample_data.g));
	if (joint) { stone *= 0.925; }
	if (sample_data.b > 0.1) {
		// Low limestone cushions are greyer than the grass rooting in open joints.
		bool grass = sample_data.b > 0.65;
		bool tip = grass ? sample_data.b > 0.90 : sample_data.b > 0.36;
		vec3 root = grass ? vec3(0.194, 0.286, 0.132) : vec3(0.238, 0.280, 0.175);
		vec3 lit = grass ? vec3(0.302, 0.405, 0.188) : vec3(0.323, 0.364, 0.224);
		stone = mix(stone, tip ? lit : root, grass ? 0.89 : 0.80);
	}

	// Four surviving lengths of an inset mineral ring, close to the courtyard altar.
	if (abs(page.w) < 10.0) {
		vec2 relative = world_xz - page.xy;
		vec2 courtyard_axis_x = vec2(cos(page.w), sin(page.w));
		vec2 local = vec2(dot(relative, courtyard_axis_x), dot(relative, vec2(-courtyard_axis_x.y, courtyard_axis_x.x)));
		vec2 p = abs(local - vec2(0.0, -1.5));
		float radius = max(max(p.x, p.y), (p.x + p.y) * 0.707107);
		if (!joint && min(p.x, p.y) > 0.60 && abs(radius - 3.08) < 0.069) {
			stone = mix(stone, vec3(0.253, 0.315, 0.294), 0.72);
		}
	}
	return stone;
}

float court_ledge_distance(int edges, vec2 uv) {
	float d = 2.0;
	if ((edges & 1) != 0) { d = min(d, uv.y); }
	if ((edges & 2) != 0) { d = min(d, 1.0 - uv.x); }
	if ((edges & 4) != 0) { d = min(d, 1.0 - uv.y); }
	if ((edges & 8) != 0) { d = min(d, uv.x); }
	return d;
}

// One half-tile face owns these UVs. Mark only edges where the adjacent
// physical column really changes level, regardless of camera direction.
vec3 court_ledge(vec3 surface, vec3 pos, bool wall, vec2 uv, vec2 flags) {
	float broken = tn_hash21(floor(pos.xz * 7.0));
	if (wall) {
		float toe = 0.105 + 0.07 * broken;
		if (uv.y < toe) { return surface * 0.71; }
		if (uv.y < toe + 0.12) { return surface * 0.83; }
		if (uv.y > 0.925 && broken > 0.29) { return surface * 1.06; }
		return surface * 0.92;
	}
	int lip = int(round(flags.x));
	int foot = int(round(flags.y));
	float edge = court_ledge_distance(lip, uv);
	if (edge < 0.068 + 0.07 * broken && broken > 0.13) {
		return mix(surface, vec3(0.565, 0.539, 0.437), 0.35);
	}
	float toe = court_ledge_distance(foot, uv);
	if (toe < 0.10 + 0.07 * broken) { return surface * 0.70; }
	if (toe < 0.25 + 0.08 * broken) { return surface * 0.87; }
	return surface;
}
