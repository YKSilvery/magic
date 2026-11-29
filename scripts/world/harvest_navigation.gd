extends Node3D

# The initial bake and runtime replacements share the same walkable terrain proxy.
var generator: BiomeWorldGenerator
var _dirty: Dictionary[Vector2i, bool] = {}
var _worker: Thread
var _active_chunk: Vector2i

func _ready() -> void:
	set_physics_process(false)

func setup(world_generator: BiomeWorldGenerator) -> void:
	generator = world_generator
	add_to_group(&"harvest_navigation")

func obstacle_changed(fixture: StaticBody3D) -> void:
	if not get_parent().is_ancestor_of(fixture):
		return
	for owner_id in fixture.get_shape_owners():
		var transform_in_world := fixture.global_transform * fixture.shape_owner_get_transform(owner_id)
		for i in fixture.shape_owner_get_shape_count(owner_id):
			var shape := fixture.shape_owner_get_shape(owner_id, i)
			var bounds := (transform_in_world * shape.get_debug_mesh().get_aabb()).grow(generator.NAV_BORDER_SIZE)
			var first := _chunk_at(bounds.position)
			var last := _chunk_at(bounds.end)
			for z in range(first.y, last.y + 1):
				for x in range(first.x, last.x + 1):
					_dirty[Vector2i(x, z)] = true
	if not _dirty.is_empty():
		set_physics_process(true)

func _chunk_at(point: Vector3) -> Vector2i:
	var coord := (Vector2(point.x, point.z) + Vector2.ONE * generator.radius) / generator.chunk_size
	return Vector2i(coord.floor()).clampi(0, generator.chunk_grid - 1)

func _physics_process(_delta: float) -> void:
	if _worker != null:
		if _worker.is_alive():
			return
		var result := _worker.wait_to_finish() as NavigationMesh
		_worker = null
		if result != null and not _dirty.has(_active_chunk):
			generator._add_nav_region(self, _active_chunk.x, _active_chunk.y, result)
	if _dirty.is_empty():
		set_physics_process(false)
		return
	_active_chunk = _dirty.keys()[0]
	_dirty.erase(_active_chunk)
	var x := _active_chunk.x
	var z := _active_chunk.y
	var bounds := generator._make_chunk_nav_mesh(x, z).filter_baking_aabb
	var geometry := generator._nav_chunk_geometry(x, z, _local_obstacles(bounds))
	if geometry == null:
		return
	# Only the detached geometry goes to the worker. Physics queries and region
	# replacement belong to the main thread. Join on world changes and game exit.
	_worker = Thread.new()
	if _worker.start(generator._bake_prepared_chunk.bind(x, z, geometry)) != OK:
		_worker = null
		generator._add_nav_region(self, x, z, generator._bake_prepared_chunk(x, z, geometry))

func _exit_tree() -> void:
	if _worker != null:
		_worker.wait_to_finish()
		_worker = null

func _local_obstacles(bounds: AABB) -> NavigationMeshSourceGeometryData3D:
	var shape := BoxShape3D.new()
	shape.size = bounds.size
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.transform.origin = bounds.get_center()
	query.collision_mask = 2
	var limit := 128
	var space := get_world_3d().direct_space_state
	var hits := space.intersect_shape(query, limit)
	while hits.size() == limit:
		limit *= 2
		hits = space.intersect_shape(query, limit)
	var group := StringName("nav_bake_%d" % get_instance_id())
	var members: Array[StaticBody3D] = []
	for hit in hits:
		var body := hit.collider as StaticBody3D
		if body == null or body.is_queued_for_deletion() or body.is_in_group(group):
			continue
		if not get_parent().is_ancestor_of(body) or not body.get_collision_layer_value(2):
			continue
		if body.is_in_group("ruin_mechanisms") and body.get("kind") == "gate":
			continue
		body.add_to_group(group)
		members.append(body)
	var filter := NavigationMesh.new()
	filter.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	filter.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_GROUPS_EXPLICIT
	filter.geometry_source_group_name = group
	filter.geometry_collision_mask = 2
	var source := NavigationMeshSourceGeometryData3D.new()
	NavigationServer3D.parse_source_geometry_data(filter, source, get_parent())
	for body in members:
		body.remove_from_group(group)
	source.merge(generator._base_obstacles)
	return source
