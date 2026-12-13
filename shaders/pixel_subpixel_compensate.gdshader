shader_type canvas_item;
render_mode unshaded;

// Subpixel residual (rx, ry) in SubViewport texel units from CameraRig:
//   rx = (unsnapped_x - snapped_x) / texel_world_size  in [-0.5, 0.5]
//   ry = (unsnapped_y - snapped_y) / texel_world_size  in [-0.5, 0.5]
// Compensates the snapped orthographic camera by shifting UV sampling in the
// inverse direction (+rx in X, -ry in Y) with strict nearest-neighbor texel lookup.
uniform vec2 visible_size = vec2(480.0, 270.0);
uniform vec2 overscan_px = vec2(16.0, 9.0);
uniform float hurt_pulse : hint_range(0.0, 1.0) = 0.0;
uniform float low_health : hint_range(0.0, 1.0) = 0.0;
uniform vec2 subpixel_offset = vec2(0.0, 0.0);

// Exact 1px pixel-pipeline outer silhouette highlight (Layer 20 mask SubViewport)
uniform sampler2D outline_mask_tex : filter_nearest;
uniform bool outline_mask_enabled = false;
uniform vec4 outline_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);

// Post-pixel-pipeline radial periphery blur (center stays 100% razor-sharp pixel art)
uniform bool edge_blur_enabled = true;
uniform float edge_blur_strength : hint_range(0.0, 1.0) = 0.85;
uniform float edge_blur_radius_px : hint_range(0.0, 12.0) = 2.6;
uniform float edge_blur_start : hint_range(0.0, 1.5) = 0.46;
uniform float edge_blur_end : hint_range(0.1, 2.0) = 1.0;

vec2 screen_uv_to_clamped_px(vec2 screen_uv, vec2 max_px) {
	vec2 vp_px = overscan_px + clamp(screen_uv, vec2(0.0), vec2(1.0)) * visible_size + vec2(subpixel_offset.x, -subpixel_offset.y);
	return clamp(floor(vp_px), vec2(0.0), max_px);
}

vec2 sample_pixelated_world_uv(vec2 screen_uv, vec2 tex_size, vec2 max_px) {
	vec2 px = screen_uv_to_clamped_px(screen_uv, max_px);
	return (px + vec2(0.5)) / tex_size;
}

void fragment() {
	vec2 tex_size = vec2(textureSize(TEXTURE, 0));
	vec2 max_px = tex_size - vec2(1.0);
	vec2 scene_uv = UV;
	// Measure in half-heights so the clear opening is circular at any aspect ratio.
	vec2 from_center = (scene_uv - vec2(0.5)) * visible_size;
	float radius = length(from_center) * 2.0 / visible_size.y;
	float clear_radius = mix(0.98, 0.28, low_health);
	float blur_mask = smoothstep(clear_radius, clear_radius + 0.55, radius) * low_health;
	vec2 clamped_px = screen_uv_to_clamped_px(scene_uv, max_px);
	vec2 sample_uv = (clamped_px + vec2(0.5)) / tex_size;
	vec4 col = texture(TEXTURE, sample_uv);
	vec3 sharp = col.rgb;
	float streak_mix = smoothstep(0.0, 0.65, blur_mask);

	if (streak_mix < 1.0 && edge_blur_enabled && edge_blur_strength > 0.001 && edge_blur_radius_px > 0.01) {
		float aspect = visible_size.x / max(visible_size.y, 1.0);
		vec2 centered = (UV - vec2(0.5)) * 2.0;
		vec2 aspect_vec = vec2(centered.x * aspect, centered.y);
		float corner_dist = length(vec2(aspect, 1.0));
		float radial = length(aspect_vec) / max(corner_dist, 0.001);
		float blur_t = pow(smoothstep(edge_blur_start, max(edge_blur_end, edge_blur_start + 0.001), radial), 1.4) * edge_blur_strength;

		if (blur_t > 0.001) {
			vec2 radius_uv = vec2(blur_t * edge_blur_radius_px) / max(visible_size, vec2(1.0));
			vec2 r_in = radius_uv * 0.5;
			vec2 r_diag = radius_uv * 0.70710678;

			// 13-tap 2-ring Gaussian blur over the already-pixelated world buffer
			vec3 acc = col.rgb * 0.24;
			acc += texture(TEXTURE, sample_pixelated_world_uv(scene_uv + vec2(r_in.x, 0.0), tex_size, max_px)).rgb * 0.09;
			acc += texture(TEXTURE, sample_pixelated_world_uv(scene_uv + vec2(-r_in.x, 0.0), tex_size, max_px)).rgb * 0.09;
			acc += texture(TEXTURE, sample_pixelated_world_uv(scene_uv + vec2(0.0, r_in.y), tex_size, max_px)).rgb * 0.09;
			acc += texture(TEXTURE, sample_pixelated_world_uv(scene_uv + vec2(0.0, -r_in.y), tex_size, max_px)).rgb * 0.09;

			acc += texture(TEXTURE, sample_pixelated_world_uv(scene_uv + vec2(radius_uv.x, 0.0), tex_size, max_px)).rgb * 0.05;
			acc += texture(TEXTURE, sample_pixelated_world_uv(scene_uv + vec2(-radius_uv.x, 0.0), tex_size, max_px)).rgb * 0.05;
			acc += texture(TEXTURE, sample_pixelated_world_uv(scene_uv + vec2(0.0, radius_uv.y), tex_size, max_px)).rgb * 0.05;
			acc += texture(TEXTURE, sample_pixelated_world_uv(scene_uv + vec2(0.0, -radius_uv.y), tex_size, max_px)).rgb * 0.05;
			acc += texture(TEXTURE, sample_pixelated_world_uv(scene_uv + vec2(r_diag.x, r_diag.y), tex_size, max_px)).rgb * 0.05;
			acc += texture(TEXTURE, sample_pixelated_world_uv(scene_uv + vec2(-r_diag.x, r_diag.y), tex_size, max_px)).rgb * 0.05;
			acc += texture(TEXTURE, sample_pixelated_world_uv(scene_uv + vec2(r_diag.x, -r_diag.y), tex_size, max_px)).rgb * 0.05;
			acc += texture(TEXTURE, sample_pixelated_world_uv(scene_uv + vec2(-r_diag.x, -r_diag.y), tex_size, max_px)).rgb * 0.05;

			col.rgb = acc;
		}
	}

	if (blur_mask > 0.001) {
		// Sample along the line back toward the player. The texel step grows
		// with eccentricity, giving peripheral objects a directional streak.
		vec2 trail = normalize(from_center) * min(radius, 1.7) * (18.0 * blur_mask) / visible_size;
		vec3 streak = sharp;
		float weight_sum = 1.0;
		for (int i = 1; i <= 12; i++) {
			float t = float(i) / 12.0;
			float weight = 1.0 - t * 0.45;
			streak += texture(TEXTURE, sample_pixelated_world_uv(scene_uv - trail * t, tex_size, max_px)).rgb * weight;
			weight_sum += weight;
		}
		col.rgb = mix(col.rgb, streak / weight_sum, streak_mix);
	}
	// Exact 1-pixel outer silhouette ring via 4-neighbor edge detection on depth-tested mask SubViewport
	if (outline_mask_enabled) {
		float mask_c = texture(outline_mask_tex, sample_uv).r;
		if (mask_c < 0.5) {
			float m_r = texture(outline_mask_tex, (clamp(clamped_px + vec2(1.0, 0.0), vec2(0.0), max_px) + vec2(0.5)) / tex_size).r;
			float m_l = texture(outline_mask_tex, (clamp(clamped_px + vec2(-1.0, 0.0), vec2(0.0), max_px) + vec2(0.5)) / tex_size).r;
			float m_u = texture(outline_mask_tex, (clamp(clamped_px + vec2(0.0, 1.0), vec2(0.0), max_px) + vec2(0.5)) / tex_size).r;
			float m_d = texture(outline_mask_tex, (clamp(clamped_px + vec2(0.0, -1.0), vec2(0.0), max_px) + vec2(0.5)) / tex_size).r;
			if (max(max(m_r, m_l), max(m_u, m_d)) > 0.5) {
				col.rgb = mix(col.rgb, outline_color.rgb, 1.0 - blur_mask);
			}
		}
	}

	float low_ring = low_health * 0.50 * smoothstep(clear_radius, clear_radius + 0.95, radius);
	float hit_ring = hurt_pulse * 0.74 * smoothstep(min(clear_radius, 0.68), 1.4, radius);
	float redness = 1.0 - (1.0 - low_ring) * (1.0 - hit_ring);
	col.rgb = mix(col.rgb, vec3(0.61, 0.035, 0.055), redness);
	COLOR = col;
}
