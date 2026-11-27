class_name HoverOutlineController
extends Node

# ==============================================================================
# Pixel-Pipeline Silhouette Mask Outline Controller (Layer 20)
# - Independently tracks hovered_target (under cursor) and selected_target
#   (clicked / pending or active interaction) without duplicate mask clones.
# - Clones visible visual meshes onto Layer 20 (1 << 19) using a 1:1 unshaded
#   silhouette mask shader (no vertex extrusion, no shadows, never mutates source
#   materials). GameRoot renders Layer 20 into outline_mask_viewport, and
#   pixel_subpixel_compensate.gdshader draws the exact 1px outer white ring.
# ==============================================================================

const OUTLINE_SHADER_PATH := "res://shaders/white_outline.gdshader"
const OUTLINE_FOLIAGE_SHADER_PATH := "res://shaders/white_outline_foliage.gdshader"
const FOLIAGE_SOURCE_SHADER_PATH := "res://shaders/foliage_canopy.gdshader"
const OUTLINE_NODE_NAME := "HoverOutlineMesh"
const OUTLINE_META_KEY := "_is_hover_outline"
const OUTLINE_LAYER_BIT: int = 1 << 19 # Layer 20 (dedicated silhouette mask layer)
const OUTLINE_RENDER_PRIORITY: int = 60

const SKIP_NAME_SUBSTRINGS := [
	"HPBar3D",
	"ShadowCaster",
	"CameraFadeShadowProxy",
	"GrassFringe",
	"HoverOutlineMesh",
	"OutlineMaskClearQuad",
]

var outline_material: ShaderMaterial
var _foliage_outline_shader: Shader = null

var _hovered_target: Node3D = null
var _selected_target: Node3D = null
var _target_outlines: Dictionary = {} # Node3D -> Array[MeshInstance3D]

func _ready() -> void:
	_ensure_material()

func _ensure_material() -> ShaderMaterial:
	if outline_material == null:
		outline_material = ShaderMaterial.new()
		var sh := load(OUTLINE_SHADER_PATH) as Shader
		if sh != null:
			outline_material.shader = sh
		outline_material.render_priority = OUTLINE_RENDER_PRIORITY
	if _foliage_outline_shader == null:
		_foliage_outline_shader = load(OUTLINE_FOLIAGE_SHADER_PATH) as Shader
	return outline_material

func get_hovered_target() -> Node3D:
	if not _is_target_valid(_hovered_target):
		_hovered_target = null
	return _hovered_target

func get_selected_target() -> Node3D:
	if not _is_target_valid(_selected_target):
		_selected_target = null
	return _selected_target

func get_current_target() -> Node3D:
	var h := get_hovered_target()
	return h if h != null else get_selected_target()

func has_active_targets() -> bool:
	return get_hovered_target() != null or get_selected_target() != null

func get_active_outline_count() -> int:
	var count := 0
	for arr in _target_outlines.values():
		for mi in arr:
			if is_instance_valid(mi):
				count += 1
	return count

func set_hovered_target(target: Node3D) -> void:
	var next_t := target if _is_target_valid(target) else null
	if next_t == _hovered_target and not _any_invalid_entries():
		return
	_hovered_target = next_t
	_sync_outlines()

func set_selected_target(target: Node3D) -> void:
	var next_t := target if _is_target_valid(target) else null
	if next_t == _selected_target and not _any_invalid_entries():
		return
	_selected_target = next_t
	_sync_outlines()

func clear_hovered() -> void:
	if _hovered_target == null and not _any_invalid_entries():
		return
	_hovered_target = null
	_sync_outlines()

func clear_selected() -> void:
	if _selected_target == null and not _any_invalid_entries():
		return
	_selected_target = null
	_sync_outlines()

func clear_outline() -> void:
	_hovered_target = null
	_selected_target = null
	for target_key in _target_outlines.keys():
		_free_outline_list(_target_outlines[target_key])
	_target_outlines.clear()

func _sync_outlines() -> void:
	if not _is_target_valid(_hovered_target):
		_hovered_target = null
	if not _is_target_valid(_selected_target):
		_selected_target = null

	var desired: Array[Node3D] = []
	if _hovered_target != null:
		desired.append(_hovered_target)
	if _selected_target != null and not desired.has(_selected_target):
		desired.append(_selected_target)

	# Remove mask clones for targets no longer desired or invalid
	var to_remove: Array = []
	for key in _target_outlines.keys():
		if not is_instance_valid(key) or not desired.has(key):
			to_remove.append(key)
	for key in to_remove:
		_free_outline_list(_target_outlines[key])
		_target_outlines.erase(key)

	# Attach Layer-20 silhouette mask clones for newly desired targets
	var mat := _ensure_material()
	for tgt in desired:
		if _target_outlines.has(tgt):
			if not _outline_list_needs_rebuild(_target_outlines[tgt]):
				continue
			_free_outline_list(_target_outlines[tgt])
			_target_outlines.erase(tgt)

		var sources: Array[MeshInstance3D] = []
		_collect_eligible_meshes(tgt, sources)
		var created: Array[MeshInstance3D] = []
		for src in sources:
			var clone := MeshInstance3D.new()
			clone.name = OUTLINE_NODE_NAME
			clone.set_meta(OUTLINE_META_KEY, true)
			clone.mesh = src.mesh
			_apply_outline_materials(src, clone, mat)
			clone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			clone.layers = OUTLINE_LAYER_BIT
			src.add_child(clone)
			created.append(clone)
		_target_outlines[tgt] = created

func _apply_outline_materials(src: MeshInstance3D, clone: MeshInstance3D, default_mat: ShaderMaterial) -> void:
	var surf_count := src.mesh.get_surface_count() if src.mesh != null else 0
	var has_foliage := false
	for si in range(surf_count):
		if _is_foliage_canopy_material(src.get_active_material(si)):
			has_foliage = true
			break
	if not has_foliage:
		clone.material_override = default_mat
		return
	for si in range(surf_count):
		var active_mat := src.get_active_material(si)
		if _is_foliage_canopy_material(active_mat) and _foliage_outline_shader != null:
			var sm := active_mat as ShaderMaterial
			var fmat := ShaderMaterial.new()
			fmat.shader = _foliage_outline_shader
			fmat.render_priority = OUTLINE_RENDER_PRIORITY
			for param in ["albedo_tex", "use_albedo_tex", "alpha_scissor", "alpha_override", "canopy_center", "sway_strength", "sway_speed"]:
				var val: Variant = sm.get_shader_parameter(param)
				if val != null:
					fmat.set_shader_parameter(param, val)
			clone.set_surface_override_material(si, fmat)
		else:
			clone.set_surface_override_material(si, default_mat)

static func _is_foliage_canopy_material(mat: Material) -> bool:
	if not (mat is ShaderMaterial):
		return false
	var sm := mat as ShaderMaterial
	if sm.shader == null:
		return false
	return sm.shader.resource_path == FOLIAGE_SOURCE_SHADER_PATH

func _any_invalid_entries() -> bool:
	for key in _target_outlines.keys():
		if not _is_target_valid(key):
			return true
		if _outline_list_needs_rebuild(_target_outlines[key]):
			return true
	return false

static func _is_target_valid(target: Variant) -> bool:
	if target == null or not (target is Node3D) or not is_instance_valid(target):
		return false
	var n3 := target as Node3D
	return n3.is_inside_tree() and n3.visible and not n3.is_queued_for_deletion()

static func _outline_list_needs_rebuild(list: Array) -> bool:
	for mi in list:
		if not is_instance_valid(mi) or not (mi as Node).is_inside_tree():
			return true
	return false

static func _free_outline_list(list: Array) -> void:
	for mi in list:
		if is_instance_valid(mi):
			var p := (mi as Node).get_parent()
			if p != null:
				p.remove_child(mi)
			(mi as Node).queue_free()

func _collect_eligible_meshes(node: Node, out: Array[MeshInstance3D]) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node.has_meta(OUTLINE_META_KEY):
		return
	if _should_skip_name(node.name):
		return
	if node is Node3D and not (node as Node3D).visible:
		return

	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null and mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
			out.append(mi)

	for child in node.get_children():
		_collect_eligible_meshes(child, out)

static func _should_skip_name(node_name: String) -> bool:
	for token in SKIP_NAME_SUBSTRINGS:
		if node_name.contains(token):
			return true
	return false
