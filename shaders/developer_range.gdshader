shader_type spatial;

varying vec2 point;

void vertex() {
	point = VERTEX.xz;
}

void fragment() {
	vec2 meter = abs(fract(point + 0.5) - 0.5);
	vec2 major = abs(fract(point / 5.0 + 0.5) - 0.5) * 5.0;
	float tile = mod(floor(point.x) + floor(point.y), 2.0);
	vec3 base = mix(vec3(0.115, 0.165, 0.195), vec3(0.128, 0.18, 0.21), tile);
	base *= 0.8 + 0.2 * smoothstep(0.0, 0.06, min(meter.x, meter.y));
	base += vec3(0.035, 0.055, 0.06) * (1.0 - smoothstep(0.01, 0.07, min(major.x, major.y)));
	float radius = length(point);
	float ring = abs(mod(radius + 2.5, 5.0) - 2.5);
	float mark = 1.0 - smoothstep(0.015, 0.08, ring);
	mark = max(mark, 1.0 - smoothstep(0.025, 0.09, abs(radius - 1.3)));
	vec3 ink = max(abs(point.x), abs(point.y)) > 79.0 ? vec3(0.85, 0.39, 0.11) : vec3(0.16, 0.52, 0.48);
	ALBEDO = mix(base, ink, mark * 0.7);
	ROUGHNESS = 0.95;
	EMISSION = ink * mark * 0.22;
}
