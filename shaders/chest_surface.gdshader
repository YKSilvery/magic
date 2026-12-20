shader_type spatial;
render_mode ambient_light_disabled;

#include "res://shaders/collapse_ring.gdshaderinc"
#include "res://shaders/stylized_light.gdshaderinc"

global uniform float sim_time;
uniform vec4 albedo_tint : source_color = vec4(1.0);
uniform sampler2D albedo_map : source_color, hint_default_white, repeat_enable, filter_linear_mipmap;
uniform vec4 ground_tint : source_color = vec4(0.48, 0.66, 0.43, 1.0);
uniform float metallic = 0.0;
uniform float roughness = 1.0;
uniform float specular = 0.5;
uniform float desaturate : hint_range(0.0, 1.0) = 0.0;
uniform vec4 lit_base_tint : source_color = vec4(0.48, 0.54, 0.58, 1.0);
uniform vec4 lit_highlight_tint : source_color = vec4(1.0, 0.99, 0.91, 1.0);
// Golden chest trim glows faintly so it still reads through a thorn cage.
uniform vec4 emission_tint : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float emission_energy = 0.0;

// Post-open dissolve. Per instance so camera fade material copies keep it.
// dissolve_frame: xyz = chest origin in world space, w = chest yaw.
instance uniform float dissolve_progress = 0.0;
instance uniform vec4 dissolve_frame = vec4(0.0);
instance uniform vec4 dissolve_rim_color : source_color = vec4(1.0, 0.86, 0.52, 1.0);
// Multi-part chests share the open lid's frame. Single meshes can erode in
// their own coordinates, including a satchel lying on its side.
uniform bool local_dissolve = false;
uniform bool use_vertex_color = false;
uniform float dissolve_block = 0.085;
uniform vec3 dissolve_center = vec3(0.0, 0.62, -0.18);
uniform vec3 dissolve_half = vec3(0.86, 0.66, 0.74);
const float DISSOLVE_RIM = 0.075;

varying vec2 world_xz;
varying vec3 dissolve_pos;
varying float ground_facing;

float dissolve_hash(vec3 cell) {
	ivec3 c = ivec3(cell);
	uint h = (uint(c.x) * 1597334673u) ^ (uint(c.y) * 3812015801u) ^ (uint(c.z) * 2798796415u);
	h = (h ^ (h >> 16u)) * 2246822519u;
	h = h ^ (h >> 13u);
	return float(h & 65535u) / 65536.0;
}

// Returns < 0 for eroded blocks, otherwise the distance to the erosion front.
// Blocks near the chest edges go first; noise punches scattered holes inward.
float dissolve_margin(vec3 wp, vec4 frame, float progress) {
	vec3 rel = wp - frame.xyz;
	float c = cos(frame.w);
	float s = sin(frame.w);
	vec3 local_pos = vec3(c * rel.x - s * rel.z, rel.y, s * rel.x + c * rel.z);
	vec3 cell = floor(local_pos / dissolve_block);
	vec3 centre = (cell + 0.5) * dissolve_block;
	vec3 edge = abs(centre - dissolve_center) / dissolve_half;
	float edge_dist = clamp(max(edge.x, max(edge.y, edge.z)), 0.0, 1.0);
	float threshold = (1.0 - edge_dist) * 0.62 + dissolve_hash(cell) * 0.38;
	return threshold - progress * 1.08;
}

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_xz = wp.xz;
	dissolve_pos = local_dissolve ? VERTEX : wp;
	ground_facing = 1.0 - smoothstep(-0.45, 0.85, (MODEL_NORMAL_MATRIX * NORMAL).y);
}

void fragment() {
	float dissolve_edge = 1.0;
	if (dissolve_progress > 0.0001) {
		dissolve_edge = dissolve_margin(dissolve_pos, dissolve_frame, dissolve_progress);
		if (dissolve_edge < 0.0) {
			discard;
		}
	}
	vec3 tex_col = use_vertex_color ? COLOR.rgb : texture(albedo_map, UV).rgb;
	if (desaturate > 0.001) {
		float tl = sl_luma(tex_col);
		vec3 mono = vec3(clamp(tl * 1.18 + 0.04, 0.0, 1.0));
		tex_col = mix(tex_col, mono, desaturate);
	}
	vec3 base = albedo_tint.rgb * tex_col;
	vec3 bounce = clamp(ground_tint.rgb / max(sl_luma(ground_tint.rgb), 0.08), vec3(0.45), vec3(1.55));
	base *= mix(vec3(1.0), bounce, ground_facing * (0.12 + metallic * 1.3));
	if (collapse_active > 0.5) {
		vec2 mask = cr_eval_collapse(world_xz, collapse_center.xz, collapse_radius, sim_time);
		if (mask.x > 0.5) {
			float luma = dot(base, vec3(0.299, 0.587, 0.114));
			base = mix(vec3(luma * 0.35), vec3(0.14, 0.13, 0.19), 0.65);
		} else if (mask.y > 0.5) {
			base = CR_SOLID_RED;
			EMISSION = CR_SOLID_RED * 0.9;
		}
	}
	EMISSION += emission_tint.rgb * emission_energy;
	if (dissolve_edge < DISSOLVE_RIM) {
		// Hard-edged glowing blocks at the erosion front.
		base = mix(base, dissolve_rim_color.rgb, 0.7);
		EMISSION += dissolve_rim_color.rgb * 1.4;
	}
	ALBEDO = base;
	METALLIC = metallic;
	ROUGHNESS = roughness;
	SPECULAR = specular;
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	sl_light(ALBEDO, ndl, LIGHT_COLOR, ATTENUATION, LIGHT_IS_DIRECTIONAL,
		0.08, 0.02, world_shadow_dark.rgb, world_shadow_light.rgb,
		lit_base_tint.rgb, lit_highlight_tint.rgb,
		1.7, 1.5, 1.18, 0.44, 0.34, 0.0, DIFFUSE_LIGHT);
	// A small reflection on the bevels keeps iron and brass distinct from the oak.
	float ndh = max(dot(NORMAL, normalize(LIGHT + VIEW)), 0.0);
	float glint = smoothstep(0.92, 0.995, ndh) * max(ndl, 0.0) * ATTENUATION;
	SPECULAR_LIGHT += LIGHT_COLOR * glint * metallic * (1.0 - roughness) * specular * 0.36;
}
