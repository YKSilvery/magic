extends RefCounted

# Both nodes live in world space so a projectile's flight never tilts its footprint.
var ring := MeshInstance3D.new()
var fill := MeshInstance3D.new()
var rim := StandardMaterial3D.new()
var tint := ShaderMaterial.new()
var _baked_at := Vector3.INF
var _radius: float
var _width: float
var _segments: int

func _init(parent: Node3D, radius: float, width := 0.13, segments := 32, label := "LandingTelegraph") -> void:
	_radius = radius
	_width = width
	_segments = segments
	ring.name = label if label == "LandingTelegraph" else label + "Ring"
	fill.name = label + "Fill"
	rim.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rim.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rim.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	rim.render_priority = 4
	rim.cull_mode = BaseMaterial3D.CULL_DISABLED
	ring.material_override = rim
	tint.shader = _get_telegraph_fill_shader()
	tint.render_priority = 3
	fill.material_override = tint
	for part in [ring, fill]:
		part.top_level = true
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(part)

func paint(edge: Color, interior: Color, progress: float) -> void:
	rim.albedo_color = edge
	tint.set_shader_parameter("tint_color", interior)
	tint.set_shader_parameter("fill_progress", progress)

func place(world: Node, center: Vector3) -> void:
	# Keep drifting bubbles centered, but only resample after appreciable travel.
	if not _baked_at.is_finite() or _baked_at.distance_squared_to(center) > 0.0025:
		_baked_at = center
		center.y = sample_telegraph_surface_y(world, center.x, center.z, center.y)
		ring.mesh = build_conforming_ring_mesh(world, center, _radius, _width, 0.11, _segments)
		fill.mesh = build_conforming_disc_mesh(world, center, _radius, 0.07, _segments, 4)
	else:
		center.y = ring.global_position.y
	ring.global_position = center
	fill.global_position = center

static var _telegraph_fill_shader: Shader = null

static func _get_telegraph_fill_shader() -> Shader:
	if _telegraph_fill_shader == null:
		_telegraph_fill_shader = Shader.new()
		_telegraph_fill_shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;
uniform vec4 tint_color : source_color = vec4(0.95, 0.24, 0.14, 0.22);
uniform float fill_progress = 1.0;
void fragment() {
	if (UV.x > fill_progress) {
		discard;
	}
	ALBEDO = tint_color.rgb;
	ALPHA = tint_color.a;
}
"""
	return _telegraph_fill_shader

static func sample_telegraph_surface_y(world: Node, wx: float, wz: float, fallback_y: float) -> float:
	var y := fallback_y
	if world != null and is_instance_valid(world):
		var probe := Vector3(wx, fallback_y, wz)
		if world.has_method("get_ground_height_at"):
			y = float(world.get_ground_height_at(probe))
		if world.has_method("get_water_depth_at") and float(world.get_water_depth_at(probe)) > 0.0 and y < WorldController.WATER_LEVEL:
			y = WorldController.WATER_LEVEL
	return y

static func build_conforming_ring_mesh(
	world: Node,
	center: Vector3,
	outer_radius: float,
	band_width: float,
	y_offset: float = 0.11,
	segments: int = 36
) -> ArrayMesh:
	var inner_r := maxf(0.05, outer_radius - band_width)
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	verts.resize((segments + 1) * 2)
	uvs.resize((segments + 1) * 2)
	for i in range(segments + 1):
		var t := float(i) / float(segments)
		var angle := t * TAU
		var ca := cos(angle)
		var sa := sin(angle)
		var ix := ca * inner_r
		var iz := sa * inner_r
		var ox := ca * outer_radius
		var oz := sa * outer_radius
		var iy := sample_telegraph_surface_y(world, center.x + ix, center.z + iz, center.y) - center.y + y_offset
		var oy := sample_telegraph_surface_y(world, center.x + ox, center.z + oz, center.y) - center.y + y_offset
		verts[i * 2] = Vector3(ix, iy, iz)
		verts[i * 2 + 1] = Vector3(ox, oy, oz)
		uvs[i * 2] = Vector2(0.0, t)
		uvs[i * 2 + 1] = Vector2(1.0, t)
	indices.resize(segments * 6)
	for i in range(segments):
		var a := i * 2
		var b := a + 1
		var c := a + 2
		var d := a + 3
		indices[i * 6] = a
		indices[i * 6 + 1] = b
		indices[i * 6 + 2] = c
		indices[i * 6 + 3] = b
		indices[i * 6 + 4] = d
		indices[i * 6 + 5] = c
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

static func build_conforming_disc_mesh(
	world: Node,
	center: Vector3,
	outer_radius: float,
	y_offset: float = 0.07,
	segments: int = 36,
	rings: int = 4
) -> ArrayMesh:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	var stride := segments + 1
	verts.resize((rings + 1) * stride)
	uvs.resize((rings + 1) * stride)
	for r_idx in range(rings + 1):
		var r_norm := float(r_idx) / float(rings)
		var r := outer_radius * r_norm
		for s_idx in range(stride):
			var t := float(s_idx) / float(segments)
			var angle := t * TAU
			var dx := cos(angle) * r
			var dz := sin(angle) * r
			var dy := sample_telegraph_surface_y(world, center.x + dx, center.z + dz, center.y) - center.y + y_offset
			var idx := r_idx * stride + s_idx
			verts[idx] = Vector3(dx, dy, dz)
			uvs[idx] = Vector2(r_norm, t)
	indices.resize(rings * segments * 6)
	var out_i := 0
	for r_idx in range(rings):
		for s_idx in range(segments):
			var a := r_idx * stride + s_idx
			var b := (r_idx + 1) * stride + s_idx
			var c := a + 1
			var d := b + 1
			indices[out_i] = a
			indices[out_i + 1] = b
			indices[out_i + 2] = c
			indices[out_i + 3] = b
			indices[out_i + 4] = d
			indices[out_i + 5] = c
			out_i += 6
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
