class_name ActorStatusVisuals
extends RefCounted

const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")

const FROST_LERP_SPEED := 3.2
const FLAME_INTERVAL := 0.075


static func _supports_frost(mat: Material) -> bool:
	if not (mat is ShaderMaterial):
		return false
	var sm := mat as ShaderMaterial
	if sm.shader == null:
		return false
	var path := sm.shader.resource_path
	return path.ends_with("item_toon.gdshader") \
		or path.ends_with("item_toon_alpha.gdshader") \
		or path.ends_with("slime_toon.gdshader")


static func collect_toon_materials(root: Node, duplicate_shared: bool = false) -> Array[ShaderMaterial]:
	var result: Array[ShaderMaterial] = []
	var seen: Dictionary = {}
	var dup_map: Dictionary = {}
	_walk_collect(root, duplicate_shared, result, seen, dup_map)
	return result


static func _walk_collect(
	node: Node,
	duplicate_shared: bool,
	result: Array[ShaderMaterial],
	seen: Dictionary,
	dup_map: Dictionary
) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.name == "WorldHPBar" or mi.name.begins_with("HPBar"):
			return
		var mat: Material = mi.material_override
		if mat == null and mi.mesh != null and mi.mesh.get_surface_count() > 0:
			mat = mi.get_active_material(0)
		if _supports_frost(mat):
			var sm := mat as ShaderMaterial
			if duplicate_shared:
				if not dup_map.has(sm):
					var cloned := sm.duplicate() as ShaderMaterial
					dup_map[sm] = cloned
					result.append(cloned)
				mi.material_override = dup_map[sm]
			elif not seen.has(sm):
				seen[sm] = true
				result.append(sm)
	for child in node.get_children():
		_walk_collect(child, duplicate_shared, result, seen, dup_map)


static func step_frost(
	current: float,
	effects: StatusEffects,
	materials: Array[ShaderMaterial],
	delta: float,
	lazy_clone_cb: Callable = Callable()
) -> float:
	var target := clampf(effects.get_strength(StatusEffects.FROST), 0.0, 1.0) if effects != null else 0.0
	if absf(target - current) <= 0.0005:
		return current
	if target > 0.005 and lazy_clone_cb.is_valid():
		lazy_clone_cb.call()
	var next := move_toward(current, target, delta * FROST_LERP_SPEED)
	if absf(next - target) <= 0.001:
		next = target
	for mat in materials:
		if mat != null:
			mat.set_shader_parameter("frost_amount", next)
	return next


static func step_burning_flames(
	interval: float,
	actor: Node3D,
	effects: StatusEffects,
	dt: float,
	height_offset: float,
	width: float,
	alive: bool = true
) -> float:
	var next_interval := maxf(0.0, interval - dt)
	if not alive or effects == null or actor == null or not actor.is_inside_tree():
		return next_interval
	var burning := effects.get_strength(StatusEffects.BURNING)
	if next_interval <= 0.0 and burning > 0.0:
		actor.get_tree().call_group(
			"world_particles",
			"actor_flames",
			actor.global_position + Vector3.UP * height_offset,
			width,
			burning
		)
		return FLAME_INTERVAL
	return next_interval

# Share the camera planes across actors during each physics tick.
static var _viewport_id := 0
static var _camera_tick := -1
static var _planes: Array[Plane] = []

static func outside_view(actor: Node3D) -> bool:
	if not actor.is_inside_tree():
		return false
	var viewport := actor.get_viewport()
	var tick := Engine.get_physics_frames()
	if tick != _camera_tick or viewport.get_instance_id() != _viewport_id:
		# The world lives under Main, but its camera renders into a SubViewport.
		var camera := viewport.get_camera_3d()
		if camera == null:
			var rig := actor.get_tree().get_first_node_in_group("impact_camera")
			if rig != null:
				camera = rig.get("camera") as Camera3D
		if camera == null or not camera.is_inside_tree():
			return false
		_planes = camera.get_frustum()
		_camera_tick = tick
		_viewport_id = viewport.get_instance_id()
	var center := actor.global_position
	for plane in _planes:
		if plane.distance_to(center) > 5.0:
			return true
	return false
