class_name PlacementGhost
extends Node3D

const FOOTPRINT_RADIUS := 0.60
const RANGE_RING_SEGMENTS := 40
const FOOTPRINT_SEGMENTS := 24

const VALID_FILL := Color(0.32, 0.96, 0.56, 0.56)
const INVALID_FILL := Color(0.96, 0.30, 0.28, 0.54)
const VALID_RING := Color(0.45, 1.0, 0.65, 0.88)
const INVALID_RING := Color(1.0, 0.38, 0.34, 0.85)
const RANGE_RING_COLOR := Color(0.75, 0.95, 0.85, 0.42)

var _current_scene_path: String = ""
var _model_root: Node3D
var _footprint_ring: MeshInstance3D
var _range_ring: MeshInstance3D

var _ghost_mat: StandardMaterial3D
var _footprint_mat: StandardMaterial3D
var _range_mat: StandardMaterial3D
var _is_valid: bool = false
var _pulse_time: float = 0.0


func _ready() -> void:
	visible = false

	_ghost_mat = StandardMaterial3D.new()
	_ghost_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ghost_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_ghost_mat.no_depth_test = false
	_ghost_mat.albedo_color = VALID_FILL

	_footprint_mat = StandardMaterial3D.new()
	_footprint_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_footprint_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_footprint_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_footprint_mat.albedo_color = VALID_RING

	_range_mat = StandardMaterial3D.new()
	_range_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_range_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_range_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_range_mat.albedo_color = RANGE_RING_COLOR

	_model_root = Node3D.new()
	_model_root.name = "GhostModel"
	add_child(_model_root)

	_footprint_ring = MeshInstance3D.new()
	_footprint_ring.name = "FootprintRing"
	_footprint_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_footprint_ring.mesh = _build_ring_mesh(FOOTPRINT_RADIUS - 0.04, FOOTPRINT_RADIUS + 0.04, FOOTPRINT_SEGMENTS)
	_footprint_ring.material_override = _footprint_mat
	_footprint_ring.position = Vector3(0.0, 0.05, 0.0)
	add_child(_footprint_ring)

	_range_ring = MeshInstance3D.new()
	_range_ring.name = "RangeRing"
	_range_ring.top_level = true
	_range_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var max_reach := GameConfig.INTERACT_DISTANCE + 0.75
	_range_ring.mesh = _build_ring_mesh(max_reach - 0.035, max_reach + 0.035, RANGE_RING_SEGMENTS)
	_range_ring.material_override = _range_mat
	_range_ring.visible = false
	add_child(_range_ring)


func hide_ghost() -> void:
	visible = false
	if _range_ring != null:
		_range_ring.visible = false


func update_preview(scene: PackedScene, target_pos: Vector3, player_pos: Vector3, valid: bool, delta: float) -> void:
	if scene == null:
		hide_ghost()
		return
	var scene_path := scene.resource_path
	if scene_path != _current_scene_path or _model_root.get_child_count() == 0:
		_rebuild_model(scene)
		_current_scene_path = scene_path

	_is_valid = valid
	_pulse_time += delta
	var pulse := 0.5 + 0.5 * sin(_pulse_time * 5.2)

	var base_fill := VALID_FILL if valid else INVALID_FILL
	_ghost_mat.albedo_color = Color(base_fill.r, base_fill.g, base_fill.b, lerpf(base_fill.a * 0.78, base_fill.a * 1.12, pulse))
	var base_ring := VALID_RING if valid else INVALID_RING
	_footprint_mat.albedo_color = Color(base_ring.r, base_ring.g, base_ring.b, lerpf(base_ring.a * 0.72, base_ring.a, pulse))

	global_position = target_pos
	_model_root.position.y = lerpf(0.0, 0.05, pulse)
	visible = true

	if _range_ring != null:
		_range_ring.visible = true
		_range_ring.global_position = Vector3(player_pos.x, player_pos.y + 0.04, player_pos.z)


func is_valid_preview() -> bool:
	return visible and _is_valid


func _rebuild_model(scene: PackedScene) -> void:
	for child in _model_root.get_children():
		child.queue_free()
	var inst := scene.instantiate()
	if inst == null:
		return
	_copy_meshes_recursive(inst, Transform3D.IDENTITY)
	inst.free()


func _copy_meshes_recursive(node: Node, parent_xform: Transform3D) -> void:
	var xform := parent_xform
	if node is Node3D:
		xform = parent_xform * (node as Node3D).transform
	if node is MeshInstance3D:
		var src := node as MeshInstance3D
		if src.mesh != null:
			var mi := MeshInstance3D.new()
			mi.mesh = src.mesh
			mi.transform = xform
			mi.material_override = _ghost_mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_model_root.add_child(mi)
	for child in node.get_children():
		_copy_meshes_recursive(child, xform)


static func _build_ring_mesh(inner_r: float, outer_r: float, segments: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(segments):
		var a0 := TAU * float(i) / float(segments)
		var a1 := TAU * float(i + 1) / float(segments)
		var c0 := cos(a0)
		var s0 := sin(a0)
		var c1 := cos(a1)
		var s1 := sin(a1)
		var p_in0 := Vector3(c0 * inner_r, 0.0, s0 * inner_r)
		var p_out0 := Vector3(c0 * outer_r, 0.0, s0 * outer_r)
		var p_in1 := Vector3(c1 * inner_r, 0.0, s1 * inner_r)
		var p_out1 := Vector3(c1 * outer_r, 0.0, s1 * outer_r)
		st.set_normal(Vector3.UP)
		st.add_vertex(p_in0)
		st.add_vertex(p_out0)
		st.add_vertex(p_out1)
		st.add_vertex(p_in0)
		st.add_vertex(p_out1)
		st.add_vertex(p_in1)
	return st.commit()
