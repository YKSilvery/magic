shader_type spatial;
render_mode unshaded, cull_disabled;

global uniform float sim_time;

void vertex() {
	float phase = sim_time * 3.6 + dot(MODEL_MATRIX[3].xz, vec2(1.3, 0.7));
	float wave = phase - 5.6 * UV.x;
	VERTEX.y += UV.x * (0.084 * sin(wave) + 0.045 * sin(phase * 0.6));
	VERTEX.z += UV.x * 0.06 * cos(wave);
}

void fragment() {
	// Swallowtail cut, lacquer-red folds and a narrow gold band before the tips.
	if (UV.x > 0.83 + abs(UV.y - 0.5) * 0.34) {
		discard;
	}
	vec3 cloth = UV.y < 0.22 ? vec3(1.0, 0.21, 0.10) : vec3(1.0, 0.025, 0.052);
	if (UV.y > 0.77) {
		cloth = vec3(0.52, 0.007, 0.048);
	}
	if (UV.x < 0.13 || (UV.x > 0.66 && UV.x < 0.77)) {
		cloth = UV.y < 0.6 ? vec3(1.0, 0.86, 0.32) : vec3(1.0, 0.41, 0.04);
	}
	ALBEDO = cloth;
}
