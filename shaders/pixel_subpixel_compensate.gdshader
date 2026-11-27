shader_type canvas_item;
render_mode unshaded;

// Subpixel residual (rx, ry) in SubViewport texel units from CameraRig:
//   rx = (unsnapped_x - snapped_x) / texel_world_size  in [-0.5, 0.5]
//   ry = (unsnapped_y - snapped_y) / texel_world_size  in [-0.5, 0.5]
// Compensates the snapped orthographic camera by shifting UV sampling in the
// inverse direction (+rx in X, -ry in Y) with strict nearest-neighbor texel lookup.
uniform vec2 visible_size = vec2(480.0, 270.0);
uniform float overscan_px = 2.0;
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
	vec2 vp_px = vec2(overscan_px) + clamp(screen_uv, vec2(0.0), vec2(1.0)) * visible_size + vec2(subpixel_offset.x, -subpixel_offset.y);
	return clamp(floor(vp_px), vec2(0.0), max_px);
}

vec2 sample_pixelated_world_uv(vec2 screen_uv, vec2 tex_size, vec2 max_px) {
	vec2 px = screen_uv_to_clamped_px(screen_uv, max_px);
	return (px + vec2(0.5)) / tex_size;
}

void fragment() {
	vec2 tex_size = vec2(textureSize(TEXTURE, 0));
	vec2 max_px = tex_size - vec2(1.0);
	vec2 clamped_px = screen_uv_to_clamped_px(UV, max_px);
	vec2 sample_uv = (clamped_px + vec2(0.5)) / tex_size;
	vec4 col = texture(TEXTURE, sample_uv);

	if (edge_blur_enabled && edge_blur_strength > 0.001 && edge_blur_radius_px > 0.01) {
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
			acc += texture(TEXTURE, sample_pixelated_world_uv(UV + vec2(r_in.x, 0.0), tex_size, max_px)).rgb * 0.09;
			acc += texture(TEXTURE, sample_pixelated_world_uv(UV + vec2(-r_in.x, 0.0), tex_size, max_px)).rgb * 0.09;
			acc += texture(TEXTURE, sample_pixelated_world_uv(UV + vec2(0.0, r_in.y), tex_size, max_px)).rgb * 0.09;
			acc += texture(TEXTURE, sample_pixelated_world_uv(UV + vec2(0.0, -r_in.y), tex_size, max_px)).rgb * 0.09;

			acc += texture(TEXTURE, sample_pixelated_world_uv(UV + vec2(radius_uv.x, 0.0), tex_size, max_px)).rgb * 0.05;
			acc += texture(TEXTURE, sample_pixelated_world_uv(UV + vec2(-radius_uv.x, 0.0), tex_size, max_px)).rgb * 0.05;
			acc += texture(TEXTURE, sample_pixelated_world_uv(UV + vec2(0.0, radius_uv.y), tex_size, max_px)).rgb * 0.05;
			acc += texture(TEXTURE, sample_pixelated_world_uv(UV + vec2(0.0, -radius_uv.y), tex_size, max_px)).rgb * 0.05;
			acc += texture(TEXTURE, sample_pixelated_world_uv(UV + vec2(r_diag.x, r_diag.y), tex_size, max_px)).rgb * 0.05;
			acc += texture(TEXTURE, sample_pixelated_world_uv(UV + vec2(-r_diag.x, r_diag.y), tex_size, max_px)).rgb * 0.05;
			acc += texture(TEXTURE, sample_pixelated_world_uv(UV + vec2(r_diag.x, -r_diag.y), tex_size, max_px)).rgb * 0.05;
			acc += texture(TEXTURE, sample_pixelated_world_uv(UV + vec2(-r_diag.x, -r_diag.y), tex_size, max_px)).rgb * 0.05;

			col.rgb = acc;
		}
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
				col.rgb = outline_color.rgb;
			}
		}
	}

	COLOR = col;
}
