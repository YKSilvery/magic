extends RefCounted

# Only the hanging model owns these meshes. The loose satchel uses its original canvas.
static var _ribbon: ArrayMesh
static var _glint: QuadMesh

static func attach(parent: Node3D) -> void:
	if _ribbon == null:
		_ribbon = _build_ribbon()
		_glint = QuadMesh.new()
		_glint.size = Vector2.ONE * 0.68
		var shine := ShaderMaterial.new()
		shine.shader = preload("res://shaders/pack_glint.gdshader")
		_glint.material = shine
	_add_mesh(parent, _ribbon, "StrapRibbon", Vector3(-0.16, 0.61, 0.0))
	_add_mesh(parent, _glint, "ClaspGlint", Vector3(0.23, 0.41, 0.12))

static func _add_mesh(parent: Node3D, mesh: Mesh, label: String, offset: Vector3) -> void:
	var visual := MeshInstance3D.new()
	visual.name = label
	visual.mesh = mesh
	visual.position = offset
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visual.extra_cull_margin = 0.4
	# Hover masks must not clone the full billboard or the undeformed cloth.
	parent.add_child(visual, false, Node.INTERNAL_MODE_BACK)

static func _build_ribbon() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Fold two tails around the strap. Each pair runs from the lit hem to the underside.
	_tail(st, [
		Vector3(0.06, 0.06, 0.05), Vector3(0.02, -0.07, 0.04),
		Vector3(-0.09, 0.10, 0.08), Vector3(-0.11, -0.07, 0.10),
		Vector3(-0.26, 0.04, 0.13), Vector3(-0.23, -0.14, 0.18),
		Vector3(-0.41, 0.02, 0.22), Vector3(-0.39, -0.15, 0.29),
		Vector3(-0.60, 0.06, 0.33), Vector3(-0.57, -0.13, 0.39),
	])
	_tail(st, [
		Vector3(0.06, 0.06, 0.05), Vector3(0.02, -0.07, 0.04),
		Vector3(0.02, 0.08, -0.06), Vector3(-0.02, -0.05, -0.07),
		Vector3(-0.13, 0.03, -0.08), Vector3(-0.09, -0.12, -0.09),
		Vector3(-0.26, -0.13, -0.05), Vector3(-0.17, -0.24, -0.03),
		Vector3(-0.37, -0.28, 0.03), Vector3(-0.25, -0.36, 0.09),
	])
	var cloth := ShaderMaterial.new()
	cloth.shader = preload("res://shaders/pack_ribbon.gdshader")
	st.set_material(cloth)
	return st.commit()

static func _tail(st: SurfaceTool, edges: PackedVector3Array) -> void:
	var segments := (edges.size() >> 1) - 1
	for i in segments:
		for corner in [0, 1, 2, 2, 1, 3]:
			var index: int = 2 * i + corner
			st.set_uv(Vector2(float(index >> 1) / segments, index % 2))
			st.add_vertex(edges[index])
