extends RefCounted

const NODE_NAME := "HPBar3D"
# Above water (2), bolts (3), ripples/telegraphs (4), and loot beacons (10); below fullscreen overlays (50+).
const RENDER_PRIORITY := 20
const DEFAULT_SIZE := Vector2(1.12, 0.15)
const MIN_SIZE := Vector2(1.04, 0.14)

const FILL_COLOR := Color(0.98, 0.99, 1.0, 1.0)
const TRACK_COLOR := Color(0.10, 0.12, 0.16, 0.62)
const SHADOW_COLOR := Color(0.0, 0.0, 0.0, 0.68)

const SHADER_CODE := """
shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, fog_disabled;

uniform float ratio : hint_range(0.0, 1.0) = 1.0;
uniform vec4 fill_color : source_color = vec4(0.98, 0.99, 1.0, 1.0);
uniform vec4 track_color : source_color = vec4(0.10, 0.12, 0.16, 0.62);
uniform vec4 shadow_color : source_color = vec4(0.0, 0.0, 0.0, 0.68);

void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(
		MAIN_CAM_INV_VIEW_MATRIX[0],
		MAIN_CAM_INV_VIEW_MATRIX[1],
		MAIN_CAM_INV_VIEW_MATRIX[2],
		MODEL_MATRIX[3]
	);
}

void fragment() {
	vec2 uv = UV;
	vec2 bar_min = vec2(0.0, 0.0);
	vec2 bar_max = vec2(0.95, 0.68);
	vec2 sh_min = vec2(0.04, 0.28);
	vec2 sh_max = vec2(1.0, 1.0);

	bool in_bar = (uv.x >= bar_min.x && uv.x <= bar_max.x && uv.y >= bar_min.y && uv.y <= bar_max.y);
	if (in_bar) {
		float inner_x = (uv.x - bar_min.x) / (bar_max.x - bar_min.x);
		if (inner_x <= ratio) {
			ALBEDO = fill_color.rgb;
			ALPHA = fill_color.a;
		} else {
			ALBEDO = track_color.rgb;
			ALPHA = track_color.a;
		}
	} else {
		bool in_shadow = (uv.x >= sh_min.x && uv.x <= sh_max.x && uv.y >= sh_min.y && uv.y <= sh_max.y);
		if (in_shadow) {
			ALBEDO = shadow_color.rgb;
			ALPHA = shadow_color.a;
		} else {
			discard;
		}
	}
}
"""

static var _shader: Shader = null


static func get_shader() -> Shader:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER_CODE
	return _shader


static func create_material(
	ratio: float = 1.0,
	fill_color: Color = FILL_COLOR,
	track_color: Color = TRACK_COLOR,
	shadow_color: Color = SHADOW_COLOR
) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = get_shader()
	mat.render_priority = RENDER_PRIORITY
	mat.set_shader_parameter("ratio", clampf(ratio, 0.0, 1.0))
	mat.set_shader_parameter("fill_color", fill_color)
	mat.set_shader_parameter("track_color", track_color)
	mat.set_shader_parameter("shadow_color", shadow_color)
	return mat


static func attach(
	parent: Node3D,
	local_offset: Vector3,
	size: Vector2 = DEFAULT_SIZE,
	fill_color: Color = FILL_COLOR
) -> Dictionary:
	var mesh_node := parent.get_node_or_null(NODE_NAME) as MeshInstance3D
	if mesh_node == null:
		mesh_node = MeshInstance3D.new()
		mesh_node.name = NODE_NAME
		parent.add_child(mesh_node)
	mesh_node.position = local_offset
	mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh_node.extra_cull_margin = 1.0

	var clamped_size := Vector2(maxf(size.x, MIN_SIZE.x), maxf(size.y, MIN_SIZE.y))
	var quad := mesh_node.mesh as QuadMesh
	if quad == null:
		quad = QuadMesh.new()
		mesh_node.mesh = quad
	quad.size = clamped_size

	var mat := mesh_node.material_override as ShaderMaterial
	if mat == null or mat.shader != get_shader():
		mat = create_material(1.0, fill_color, TRACK_COLOR, SHADOW_COLOR)
		mesh_node.material_override = mat
	else:
		mat.render_priority = RENDER_PRIORITY
		mat.set_shader_parameter("fill_color", fill_color)
		mat.set_shader_parameter("track_color", TRACK_COLOR)
		mat.set_shader_parameter("shadow_color", SHADOW_COLOR)

	return {"mesh": mesh_node, "material": mat}
