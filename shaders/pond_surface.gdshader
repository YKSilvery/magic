shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

#include "res://shaders/collapse_ring.gdshaderinc"
global uniform float sim_time;
uniform sampler2D scene_color : hint_screen_texture, repeat_disable, filter_nearest;
uniform sampler2D scene_depth : hint_depth_texture, repeat_disable, filter_nearest;
uniform vec4 shoal : source_color = vec4(0.10, 0.77, 0.78, 1.0);
uniform vec4 pool : source_color = vec4(0.015, 0.39, 0.56, 1.0);
uniform vec4 glint : source_color = vec4(0.72, 0.93, 0.85, 1.0);
// Each disturbance starts at one point on the pond. Age moves its crest outwards.
uniform vec4 wake_events[12]; // world XZ, birth time, strength
uniform vec2 wake_directions[12]; // stroke heading, zero for a splash
uniform float wake_clock;
varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// XY perturb the refracted view. Z brightens just the travelling crests.
vec3 swim_waves(vec2 p) {
	vec3 waves = vec3(0.0);
	for (int i = 0; i < 12; i++) {
		vec4 event = wake_events[i];
		float age = wake_clock - event.z;
		if (event.w <= 0.0 || age < 0.0 || age >= 2.0) { continue; }
		vec2 displacement = p - event.xy;
		float range = length(displacement);
		float radius = 0.12 + age * 1.45;
		float offset = range - radius;
		if (abs(offset) > 0.47) { continue; }
		vec2 direction = displacement / max(range, 0.001);
		vec2 heading = wake_directions[i];
		float forward = dot(direction, heading);
		// A travelling stroke pushes most water out to either side. As
		// successive strokes overlap, their outward arcs form the wake.
		float sides = (1.0 - smoothstep(0.15, 0.82, forward))
				* smoothstep(-1.0, -0.60, forward);
		float stroke = mix(1.0, sides, dot(heading, heading));
		float chop = sin(p.x * 3.1 + sin(p.y * 2.0)) * sin(p.y * 2.3 - wake_clock * 0.55);
		offset += age * 0.038 * chop;
		float width = 0.058 + 0.038 * age;
		float crest = 1.0 - smoothstep(0.0, width, abs(offset));
		float echo = 1.0 - smoothstep(0.0, width * 0.87, abs(offset + 0.22));
		float strength = event.w * smoothstep(0.0, 0.12, age)
				* (1.0 - smoothstep(0.35, 2.0, age)) / (1.0 + 0.5 * range);
		float sunward = 0.50 + 0.50 * abs(dot(direction, vec2(-0.48, 0.88)));
		strength *= stroke * (0.84 + 0.16 * chop);
		waves.xy += direction * (crest - echo * 0.35) * strength;
		waves.z += (crest + echo * 0.12) * sunward * strength;
	}
	return waves;
}

float water_column(vec2 uv, mat4 inv_projection, mat4 inv_view, float surface_y) {
	float depth = texture(scene_depth, uv).r;
	vec4 view = inv_projection * vec4(uv * 2.0 - 1.0, mix(CLIP_SPACE_FAR, 1.0, depth), 1.0);
	vec3 behind = (inv_view * vec4(view.xyz / view.w, 1.0)).xyz;
	return surface_y - behind.y;
}

void fragment() {
	vec2 p = world_pos.xz;
	float t = sim_time;
	float a = sin(dot(p, vec2(1.3, 2.8)) + t * 1.25 + 1.3 * sin(p.x * 0.63 - t * 0.4));
	float b = sin(dot(p, vec2(-2.2, 1.6)) - t * 0.92 + sin(p.y * 0.87 + t * 0.32));
	vec3 wake = swim_waves(p);
	vec2 ripple = vec2(a + 0.42 * b, b - 0.38 * a) + wake.xy;
	vec2 refracted = clamp(SCREEN_UV + ripple * vec2(0.0018, 0.0024), vec2(0.001), vec2(0.999));
	// Sample depth and colour at the same texel. At a silhouette reject the
	// displaced pair together, so a foreground slime cannot un-tint the sand.
	float original = water_column(SCREEN_UV, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX, world_pos.y);
	float shifted = water_column(refracted, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX, world_pos.y);
	if (shifted <= 0.0 || abs(original - shifted) > 0.17) {
		refracted = SCREEN_UV;
		shifted = original;
	}
	// At an oblique view a ray may meet the riser of a neighbouring
	// terrace. Use the visible bed or object to determine the water colour.
	float optical = max(shifted, 0.0);
	vec3 incident = texture(scene_color, refracted).rgb;
	vec3 transmission = exp(-vec3(2.65, 0.73, 0.48) * optical);
	vec3 scattered = mix(shoal.rgb, pool.rgb, smoothstep(0.35, 2.95, optical));
	vec3 color = mix(scattered, incident, transmission);

	float crest = abs(a + 0.54 * b + sin(1.8 * p.x - 1.4 * p.y + 0.55 * t));
	float caustic = 1.0 - smoothstep(0.02, 0.15, crest);
	color += vec3(0.025, 0.12, 0.13) * caustic * exp(-optical * 0.9) * smoothstep(0.02, 0.30, optical);
	float sparkle = smoothstep(1.33, 1.41, a + b * 0.41)
			* smoothstep(0.36, 0.80, sin(p.x * 1.07 - p.y + t * 0.3));
	color = mix(color, glint.rgb, clamp(sparkle * 0.17 + wake.z * 0.53, 0.0, 0.68));
	ALBEDO = cr_surface_color(color, p, sim_time);
	ALPHA = 1.0;
}
