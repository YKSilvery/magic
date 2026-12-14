class_name LootBeaconController
extends Node3D

# ==============================================================================
# Ctrl-Held Ground Pickup Beacon Arrows
# - While Ctrl is held, renders a crisp pure-white downward-pointing arrow
#   floating & gently bobbing above every active PhysicalItem in the world.
# - Reuse a bounded pool across presses and only draw pickups near the camera.
# ==============================================================================

var arrow_base_height: float = 0.52
var bob_amplitude: float = 0.08
var bob_speed: float = 4.5
var arrow_scale: float = 0.13

const POOL_LIMIT := 48
var _pool: Array[MeshInstance3D] = []
var active: bool = false
var _elapsed: float = 0.0
var _arrow_mesh: ArrayMesh
var _shadow_mesh: ArrayMesh
var _arrow_material: StandardMaterial3D
var _shadow_material: StandardMaterial3D
var _arrows: Dictionary = {} # PhysicalItem -> MeshInstance3D
var _phases: Dictionary = {} # PhysicalItem -> float

func _ready() -> void:
	_ensure_resources()

func _ensure_resources() -> void:
	if _arrow_mesh == null:
		_arrow_mesh = _build_downward_arrow_mesh(Vector2.ZERO, 0.0)
	if _shadow_mesh == null:
		# 2D billboard-space black drop-shadow slightly behind & offset down-right
		_shadow_mesh = _build_downward_arrow_mesh(Vector2(0.055, -0.055), 0.045)
	if _arrow_material == null:
		_arrow_material = StandardMaterial3D.new()
		_arrow_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_arrow_material.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
		_arrow_material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		_arrow_material.no_depth_test = true
		_arrow_material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_arrow_material.render_priority = 10
		_arrow_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	if _shadow_material == null:
		_shadow_material = StandardMaterial3D.new()
		_shadow_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_shadow_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_shadow_material.albedo_color = Color(0.0, 0.0, 0.0, 0.76)
		_shadow_material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		_shadow_material.no_depth_test = true
		_shadow_material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_shadow_material.render_priority = 9
		_shadow_material.cull_mode = BaseMaterial3D.CULL_DISABLED

func _make_arrow() -> MeshInstance3D:
	var arrow := MeshInstance3D.new()
	arrow.name = "LootBeaconArrow"
	arrow.mesh = _arrow_mesh
	arrow.material_override = _arrow_material
	arrow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	arrow.scale = Vector3.ONE * arrow_scale
	var shadow := MeshInstance3D.new()
	shadow.name = "Shadow"
	shadow.mesh = _shadow_mesh
	shadow.material_override = _shadow_material
	shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	arrow.add_child(shadow)
	return arrow

func prewarm_visuals(parent: Node3D) -> void:
	_ensure_resources()
	parent.add_child(_make_arrow())
	while _pool.size() < POOL_LIMIT:
		var arrow := _make_arrow()
		arrow.hide()
		add_child(arrow)
		_pool.append(arrow)

func _acquire_arrow() -> MeshInstance3D:
	if _pool.is_empty():
		var fresh := _make_arrow()
		add_child(fresh)
		return fresh
	var arrow := _pool.pop_back() as MeshInstance3D
	arrow.scale = Vector3.ONE * arrow_scale
	arrow.show()
	return arrow

func _recycle_arrow(arrow: MeshInstance3D) -> void:
	arrow.hide()
	if _pool.size() < POOL_LIMIT:
		_pool.append(arrow)
	else:
		arrow.queue_free()

func set_beacons_active(enabled: bool) -> void:
	if active == enabled:
		return
	active = enabled
	if active:
		_sync_and_update_arrows()
	else:
		_clear_all_arrows()

func _process(delta: float) -> void:
	_elapsed += delta
	if active:
		_sync_and_update_arrows()

func step_animation(delta: float) -> void:
	_elapsed += delta
	if active:
		_sync_and_update_arrows()

func get_active_arrow_count() -> int:
	var count := 0
	for mi in _arrows.values():
		if is_instance_valid(mi):
			count += 1
	return count

func get_arrow_for_item(item: Node3D) -> MeshInstance3D:
	if _arrows.has(item) and is_instance_valid(_arrows[item]):
		return _arrows[item] as MeshInstance3D
	return null

func _sync_and_update_arrows() -> void:
	if not is_inside_tree():
		return
	_ensure_resources()

	var valid_items: Dictionary = {}
	for node in get_tree().get_nodes_in_group("physical_items"):
		if not (node is PhysicalItem):
			continue
		var pi := node as PhysicalItem
		if not is_instance_valid(pi) or not pi.is_inside_tree() or not pi.visible or pi.is_claimed or pi.is_queued_for_deletion():
			continue
		if ActorStatusVisuals.outside_view(pi):
			continue
		valid_items[pi] = true

	# Remove arrows for picked-up, claimed, or freed items
	var to_remove: Array = []
	for key in _arrows.keys():
		if not valid_items.has(key) or not is_instance_valid(key):
			to_remove.append(key)
	for key in to_remove:
		var mi = _arrows[key]
		if is_instance_valid(mi):
			_recycle_arrow(mi)
		_arrows.erase(key)
		_phases.erase(key)

	# Spawn and animate arrows for all valid ground pickups
	for pi in valid_items.keys():
		var item_n3 := pi as Node3D
		var arrow: MeshInstance3D
		if _arrows.has(pi) and is_instance_valid(_arrows[pi]):
			arrow = _arrows[pi] as MeshInstance3D
		else:
			arrow = _acquire_arrow()
			_arrows[pi] = arrow
			_phases[pi] = fmod(float(absi(pi.get_instance_id()) % 97) * 0.6180339, TAU)

		var phase: float = _phases.get(pi, 0.0)
		var bob := sin(_elapsed * bob_speed + phase) * bob_amplitude
		arrow.global_position = item_n3.global_position + Vector3(0.0, arrow_base_height + bob, 0.0)

func _clear_all_arrows() -> void:
	for mi in _arrows.values():
		if is_instance_valid(mi):
			_recycle_arrow(mi)
	_arrows.clear()
	_phases.clear()

static func _build_downward_arrow_mesh(offset_xy: Vector2 = Vector2.ZERO, expand: float = 0.0) -> ArrayMesh:
	# Compact, crisp downward-pointing arrow in XY plane (tip at y=0, short shaft y=0.42..0.78)
	var ox := offset_xy.x
	var oy := offset_xy.y
	var e := maxf(0.0, expand)
	var verts := PackedVector3Array([
		# Compact vertical shaft (2 triangles, length 0.36)
		Vector3(-0.09 - e + ox, 0.42 - e + oy, 0.0),
		Vector3(0.09 + e + ox, 0.42 - e + oy, 0.0),
		Vector3(0.09 + e + ox, 0.78 + e + oy, 0.0),

		Vector3(-0.09 - e + ox, 0.42 - e + oy, 0.0),
		Vector3(0.09 + e + ox, 0.78 + e + oy, 0.0),
		Vector3(-0.09 - e + ox, 0.78 + e + oy, 0.0),

		# Crisp downward arrowhead triangle
		Vector3(-0.30 - e * 1.45 + ox, 0.45 + e * 0.75 + oy, 0.0),
		Vector3(0.30 + e * 1.45 + ox, 0.45 + e * 0.75 + oy, 0.0),
		Vector3(0.0 + ox, 0.0 - e * 1.45 + oy, 0.0),
	])
	var norms := PackedVector3Array()
	norms.resize(verts.size())
	for i in range(verts.size()):
		norms[i] = Vector3(0.0, 0.0, 1.0)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
