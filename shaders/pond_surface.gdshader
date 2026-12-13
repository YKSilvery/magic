shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

#include "res://shaders/collapse_ring.gdshaderinc"
global uniform float sim_time;
global uniform vec4 world_env_tint : source_color;
global uniform float world_daylight;
global uniform vec3 world_sun_dir;
uniform sampler2D scene_color : hint_screen_texture, repeat_disable, filter_nearest;
uniform sampler2D scene_depth : hint_depth_texture, repeat_disable, filter_nearest;
uniform vec4 shoal : source_color = vec4(0.10, 0.77, 0.78, 1.0);
uniform vec4 pool : source_color = vec4(0.015, 0.39, 0.56, 1.0);
uniform vec4 glint : source_color = vec4(0.72, 0.93, 0.85, 1.0);
uniform vec4 caustic_color : source_color = vec4(0.025, 0.12, 0.13, 1.0);
uniform vec3 absorption = vec3(2.65, 0.73, 0.48);

// 2D wave-equation simulation atlas: 4 horizontal slots of 48x48 each.
// RG = encoded wave gradient (dh/dx, dh/dz), B = encoded height, A = water_mask * patch_alpha.
uniform sampler2D wave_tex : filter_linear, repeat_disable;
uniform vec4 wave_bounds[4]; // (min_x, min_z, inv_size, alpha)
uniform int wave_active_count = 0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

vec2 sample_wave_grad(vec2 p) {
	int count = clamp(wave_active_count, 0, 4);
	if (count <= 0) {
		return vec2(0.0);
	}
	vec2 total = vec2(0.0);
	const float HALF_TEXEL = 0.5 / 48.0;
	for (int i = 0; i < 4; i++) {
		if (i >= count) {
			break;
		}
		vec4 b = wave_bounds[i];
		if (b.z <= 0.0 || b.w <= 0.001) {
			continue;
		}
		vec2 uv = (p - b.xy) * b.z;
		if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
			continue;
		}
		float edge = smoothstep(0.0, 0.08, uv.x) * smoothstep(0.0, 0.08, 1.0 - uv.x)
				* smoothstep(0.0, 0.08, uv.y) * smoothstep(0.0, 0.08, 1.0 - uv.y);
		vec2 clamped_uv = clamp(uv, vec2(HALF_TEXEL), vec2(1.0 - HALF_TEXEL));
		vec2 atlas_uv = vec2((float(i) + clamped_uv.x) * 0.25, clamped_uv.y);
		vec4 s = texture(wave_tex, atlas_uv);
		vec2 grad = (s.rg - 0.5) * 2.0;
		total += grad * (s.a * edge);
	}
	return total;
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
	vec2 wave_grad = sample_wave_grad(p);

	// Communicate ripples through refraction distortion of underwater geometry & objects.
	vec2 ambient_offset = vec2(a + 0.42 * b, b - 0.38 * a) * vec2(0.0016, 0.0020);
	vec2 wave_offset = clamp(wave_grad * vec2(0.018, 0.024), vec2(-0.028), vec2(0.028));
	vec2 refracted = clamp(SCREEN_UV + ambient_offset + wave_offset, vec2(0.001), vec2(0.999));

	// Reject refraction only when the displaced ray hits something above the water surface,
	// so submerged items, fish, stones, and pond steps visibly bend with passing waves.
	float original = water_column(SCREEN_UV, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX, world_pos.y);
	float shifted = water_column(refracted, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX, world_pos.y);
	if (shifted <= 0.0) {
		refracted = SCREEN_UV;
		shifted = original;
	}

	float optical = max(shifted, 0.0);
	float day = clamp(world_daylight, 0.0, 1.0);
	vec3 env_rgb = world_env_tint.rgb;
	vec3 water_tint = mix(vec3(0.45, 0.54, 0.68), vec3(1.0), day) * env_rgb;
	vec3 incident = texture(scene_color, refracted).rgb;
	vec3 transmission = exp(-absorption * optical);
	vec3 scattered = mix(shoal.rgb, pool.rgb, smoothstep(0.35, 2.95, optical)) * water_tint;
	vec3 color = mix(scattered, incident, transmission);

	vec2 cp = p + wave_grad * 0.22;
	float crest = abs(a + 0.54 * b + sin(1.8 * cp.x - 1.4 * cp.y + 0.55 * t));
	float caustic = 1.0 - smoothstep(0.02, 0.15, crest);
	vec3 caustic_tint = caustic_color.rgb * mix(0.20, 1.0, day) * env_rgb;
	color += caustic_tint * caustic * exp(-optical * 0.9) * smoothstep(0.02, 0.30, optical);

	ALBEDO = cr_surface_color(color, p, sim_time);
	ALPHA = 1.0;
}
