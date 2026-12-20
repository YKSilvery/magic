extends RefCounted

const DURATION := 1.45
const WARM_RIM := Color(1.0, 0.86, 0.52)

var progress := 0.0
var _meshes: Array[MeshInstance3D]
var _origin: Vector3
var _chips: Color

func _init(meshes: Array[MeshInstance3D], origin: Vector3, chips: Color) -> void:
	_meshes = meshes
	_origin = origin
	_chips = chips

func advance(value: float) -> void:
	var previous := progress
	progress = clampf(value, 0.0, 1.0)
	for mesh in _meshes:
		mesh.set_instance_shader_parameter("dissolve_progress", progress)
		# Camera occlusion fade adds a shadow-only twin; erode its shadow too.
		if mesh.has_meta("_shadow_proxy"):
			var proxy: Variant = mesh.get_meta("_shadow_proxy")
			if is_instance_valid(proxy) and proxy is MeshInstance3D:
				for param in ["dissolve_frame", "dissolve_rim_color", "dissolve_progress"]:
					proxy.set_instance_shader_parameter(param, mesh.get_instance_shader_parameter(param))
	var tree := _meshes[0].get_tree()
	if previous < 0.55 and progress >= 0.55:
		tree.call_group(&"world_particles", &"dust", _origin, 0.4)
	if previous < 1.0 and progress >= 1.0:
		tree.call_group(&"world_particles", &"dust", _origin, 0.8)
		# harvest_chips lifts its origin by 0.65 m.
		tree.call_group(&"world_particles", &"harvest_chips", _origin + Vector3.DOWN * 0.55, _chips, 2)

# Only the surface survives consumption. No physics, loot beacons or save entry.
static func play(source: MeshInstance3D, parent: Node3D, rim: Color, chips: Color) -> void:
	var remnant := MeshInstance3D.new()
	remnant.mesh = source.mesh
	remnant.material_override = surface(source)
	parent.add_child(remnant, false, Node.INTERNAL_MODE_BACK)
	remnant.global_transform = source.global_transform
	source.hide()
	remnant.set_instance_shader_parameter("dissolve_rim_color", rim)
	var center := remnant.to_global(remnant.get_aabb().get_center())
	var effect := new([remnant], center, chips)
	var tween := remnant.create_tween()
	tween.tween_method(effect.advance, 0.0, 1.0, DURATION)
	tween.tween_callback(remnant.queue_free)

static func surface(source: MeshInstance3D) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = preload("res://shaders/chest_surface.gdshader")
	var bounds := source.get_aabb()
	material.set_shader_parameter("local_dissolve", true)
	material.set_shader_parameter("dissolve_center", bounds.get_center())
	material.set_shader_parameter("dissolve_half", bounds.size * 0.5)
	material.set_shader_parameter("dissolve_block", bounds.size[bounds.size.max_axis_index()] / 20.0)
	material.set_shader_parameter("ground_tint", Color.WHITE)
	var cloth := source.get_active_material(0) as BaseMaterial3D
	if cloth != null:
		material.set_shader_parameter("albedo_tint", cloth.albedo_color)
		material.set_shader_parameter("albedo_map", cloth.albedo_texture)
	else:
		material.set_shader_parameter("use_vertex_color", true)
		material.set_shader_parameter("lit_base_tint", Color(0.97, 0.98, 0.94))
	return material
