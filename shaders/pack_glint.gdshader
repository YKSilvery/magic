shader_type spatial;
render_mode unshaded, cull_disabled;

global uniform float sim_time;
varying float flash;

void vertex() {
	// One short reflection per cycle. The normal depth test keeps it behind foliage.
	float t = mod(sim_time + dot(MODEL_MATRIX[3].xz, vec2(0.91, 0.37)), 2.6);
	flash = smoothstep(0.0, 0.18, t) * (1.0 - smoothstep(0.24, 0.68, t));
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	VERTEX.z += 0.08;
	if (flash == 0.0) {
		VERTEX.xy = vec2(0.0);
	}
}

void fragment() {
	vec2 p = abs(floor((UV - 0.5) * 11.0 + 0.5));
	float ray = p.x * 1.26 + p.y + 1.8 * min(p.x, p.y);
	if (ray > 5.4 * flash) {
		discard;
	}
	ALBEDO = ray < 3.3 * flash ? vec3(1.6, 1.55, 1.25) : vec3(1.35, 0.78, 0.18);
}
