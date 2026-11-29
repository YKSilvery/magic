class_name WorldController
extends Node

const WATER_LEVEL := BiomeWorldGenerator.WATER_LEVEL

signal world_loaded(world_def: WorldDefinition)

var world_container: Node3D
var sun_light: DirectionalLight3D
var world_env: WorldEnvironment
var persistent_base: Node3D
var art_style: ArtStyleController

var _current_def: WorldDefinition
var _current_world_node: Node3D
var _generator: BiomeWorldGenerator

func _ready() -> void:
	add_to_group("world_controller")

func setup(p_container: Node3D, p_sun: DirectionalLight3D, p_env: WorldEnvironment, p_base: Node3D = null, p_art_style: ArtStyleController = null) -> void:
	add_to_group("world_controller")
	world_container = p_container
	sun_light = p_sun
	world_env = p_env
	persistent_base = p_base
	art_style = p_art_style

func pick_random_seed() -> int:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	return rng.randi_range(100000, 999999)

# --- Synchronous World Loading (used by headless tests & mid-warp swap) ---

func load_world_a(_reuse_existing: bool = false, p_seed: int = 0) -> void:
	var def := WorldDefinition.create_world_a(p_seed if p_seed != 0 else pick_random_seed())
	_generate_sync(def)

func load_world_b(p_seed: int = 0) -> void:
	var next_seed := p_seed
	if next_seed == 0:
		next_seed = (_current_def.world_seed + 7919) if (_current_def != null and _current_def.world_seed != 0) else pick_random_seed()
	var def := WorldDefinition.create_world_b(next_seed)
	_generate_sync(def)

# --- Asynchronous World Loading (used with startup/new-run preloading screen) ---

func load_world_a_async(p_seed: int = 0, progress_cb: Callable = Callable()) -> void:
	var def := WorldDefinition.create_world_a(p_seed if p_seed != 0 else pick_random_seed())
	await _generate_async(def, progress_cb)

func load_world_b_async(p_seed: int = 0, progress_cb: Callable = Callable()) -> void:
	var next_seed := p_seed if p_seed != 0 else pick_random_seed()
	var def := WorldDefinition.create_world_b(next_seed)
	await _generate_async(def, progress_cb)

func get_current_world_def() -> WorldDefinition:
	return _current_def

func get_current_world_id() -> String:
	return _current_def.id if _current_def != null else ""

func get_world_seed() -> int:
	return _current_def.world_seed if _current_def != null else 0

func contains_point(point: Vector2) -> bool:
	var world := get_current_world_def()
	if world == null or not point.is_finite() or point.length() > world.size_m * 0.5:
		return false
	var turf := get_turf_map()
	return turf == null or turf.rim.contains(point)

func get_water_depth_at(world_pos: Vector3) -> float:
	return _generator.water_depth(world_pos.x, world_pos.z) if _generator != null else 0.0

func is_touching_water(feet: Vector3, footprint: float) -> bool:
	if feet.y > WATER_LEVEL or _generator == null:
		return false
	if get_water_depth_at(feet) > 0.0:
		return true
	for direction in [Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]:
		if get_water_depth_at(feet + direction * footprint) > 0.0:
			return true
	return false

func get_ground_height_at(world_pos: Vector3) -> float:
	return _generator.sample_height(world_pos.x, world_pos.z) if _generator != null else 0.0

func get_biome_name_at(world_pos: Vector3) -> String:
	if _generator != null:
		return _generator.get_biome_name_at(world_pos)
	return ""

func get_turf_at(world_pos: Vector3) -> int:
	if _generator != null:
		return _generator.get_turf_at(world_pos)
	return TurfMap.TurfType.GRASS

func get_map_color_at(world_pos: Vector3) -> Color:
	if _generator == null:
		return Color.BLACK
	var depth := get_water_depth_at(world_pos)
	if depth > 0.0:
		return Color("#69cfc0").lerp(Color("#24678c"), smoothstep(0.0, 2.0, depth))
	match get_turf_at(world_pos):
		TurfMap.TurfType.STONE:
			var height := _generator.sample_height(world_pos.x, world_pos.z)
			return Color("#888e89").lightened(clampf(height * 0.045, -0.09, 0.10))
		TurfMap.TurfType.DIRT:
			return Color("#b39b6d")
		_:
			return Color("#699564")

func get_turf_map() -> TurfMap:
	return _generator.turf_map if _generator != null else null

func get_grass_step_height() -> float:
	if art_style != null:
		return maxf(art_style.grass_step_height, 0.0)
	return 0.06

func get_generator_stats() -> Dictionary:
	return _generator.stats if _generator != null else {}

func get_debug_landmarks(kind: String) -> PackedVector2Array:
	if not OS.is_debug_build() or _generator == null:
		return PackedVector2Array()
	return _generator.get_debug_landmarks(kind)

func is_on_final_world() -> bool:
	return _current_def != null and _current_def.is_final_mvp_world

func can_place_fixture(ground_hit: Dictionary, from: Vector3) -> bool:
	if _current_world_node == null or ground_hit.is_empty():
		return false
	var soil := _current_world_node.get_node_or_null("TerrainChunks")
	var surface := ground_hit.get("collider") as Node
	if soil == null or surface == null or not soil.is_ancestor_of(surface):
		return false
	var point: Vector3 = ground_hit.position
	if not contains_point(Vector2(point.x, point.z)) or point.distance_to(from) > GameConfig.INTERACT_DISTANCE + 0.75:
		return false
	if get_water_depth_at(point) > 0.0 or get_turf_at(point) not in [TurfMap.TurfType.GRASS, TurfMap.TurfType.DIRT]:
		return false
	if (ground_hit.normal as Vector3).dot(Vector3.UP) < 0.8:
		return false
	var shape := CylinderShape3D.new()
	shape.radius = 0.60
	shape.height = 1.2
	var clearance := PhysicsShapeQueryParameters3D.new()
	clearance.shape = shape
	clearance.transform.origin = point + Vector3.UP * 0.62
	clearance.collision_mask = 2 | 4 | 8 | 16
	if not _current_world_node.get_world_3d().direct_space_state.intersect_shape(clearance, 1).is_empty():
		return false
	return true

func place_fixture(scene: PackedScene, ground_hit: Dictionary, from: Vector3) -> bool:
	if scene == null or not can_place_fixture(ground_hit, from):
		return false
	return spawn_placed_fixture(scene, ground_hit.position) != null

func spawn_placed_fixture(scene: PackedScene, point: Vector3) -> StaticBody3D:
	if _current_world_node == null:
		return null
	var instance := scene.instantiate()
	if not instance is StaticBody3D:
		instance.free()
		return null
	var fixture := instance as StaticBody3D
	var parent := _current_world_node.get_node("Props") as Node3D
	fixture.position = parent.to_local(point)
	parent.add_child(fixture)
	get_tree().call_group("harvest_navigation", "obstacle_changed", fixture)
	return fixture

func grow_planted_resource(sapling: StaticBody3D) -> Node3D:
	if sapling.get("seed_id") != "thorn_seed":
		return grow_planted_tree(sapling)
	var thorns := ResourceNode.new()
	thorns.name = "PlantedThorns"
	thorns.item_id = "mat_fiber"
	thorns.position = sapling.position
	thorns.set_visual_yaw(float(posmod(hash(sapling.position), 360)) * TAU / 360.0)
	sapling.get_parent().add_child(thorns, true)
	thorns.notify_navigation_changed()
	get_tree().call_group("shared_fixtures", "on_tree_matured", sapling, thorns)
	sapling.queue_free()
	return thorns

func grow_planted_tree(sapling: StaticBody3D) -> HarvestableProp:
	var tree := _generator.grow_planted_tree(sapling.get_parent(), sapling.position)
	if tree != null:
		tree.notify_navigation_changed()
		get_tree().call_group("shared_fixtures", "on_tree_matured", sapling, tree)
		sapling.queue_free()
	return tree

func spawn_debug_harvestable(kind: String, point: Vector3) -> bool:
	if _generator == null:
		return false
	var parent := get_world_items_parent()
	var local := parent.to_local(point)
	if kind in ["tree", "fallen_tree", "unstable_tree"]:
		var tree := _generator.grow_planted_tree(parent, local, false)
		if tree == null:
			return false
		if kind != "tree":
			tree.make_unstable()
		tree.notify_navigation_changed()
		return true
	var count := parent.get_child_count()
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector3i((point * 100.0).round())) ^ get_world_seed()
	_generator._add_ghibli_rock_prop(parent, "DebugRock", local, 1.4, kind == "moss_rock",
		Color("#acb3ac"), Color("#71845d"), Color("#96a46c"), -1.0, rng)
	if parent.get_child_count() == count:
		return false
	parent.get_child(count).notify_navigation_changed()
	return true

func get_world_items_parent() -> Node3D:
	if _current_world_node != null:
		var wi := _current_world_node.get_node_or_null("WorldItems")
		if wi is Node3D:
			return wi as Node3D
	return world_container

func _clear_current_world() -> void:
	if world_container != null:
		for child in world_container.get_children():
			world_container.remove_child(child)
			child.queue_free()
	_current_world_node = null

func _generate_sync(def: WorldDefinition) -> void:
	_current_def = def
	_clear_current_world()

	_generator = BiomeWorldGenerator.new()
	_generator.art_style = art_style
	var peer := multiplayer.multiplayer_peer
	var connected_guest := peer != null and not peer is OfflineMultiplayerPeer \
			and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED and not multiplayer.is_server()
	_generator.spawn_ground_pickup_bodies = not connected_guest
	_generator.configure(def, def.world_seed)
	# Headless unit tests don't need slow NavMesh baking when DisplayServer is headless
	var should_bake := DisplayServer.get_name() != "headless"
	_current_world_node = _generator.build_world_sync(world_container, persistent_base, should_bake)

	_bind_world_occluders(_current_world_node)
	_apply_atmosphere(def)
	world_loaded.emit(def)

func _generate_async(def: WorldDefinition, progress_cb: Callable) -> void:
	_current_def = def
	_clear_current_world()

	_generator = BiomeWorldGenerator.new()
	_generator.art_style = art_style
	var peer := multiplayer.multiplayer_peer
	var connected_guest := peer != null and not peer is OfflineMultiplayerPeer \
			and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED and not multiplayer.is_server()
	_generator.spawn_ground_pickup_bodies = not connected_guest
	_generator.configure(def, def.world_seed)
	_current_world_node = await _generator.build_world_async(get_tree(), world_container, persistent_base, progress_cb)

	_bind_world_occluders(_current_world_node)
	_apply_atmosphere(def)
	world_loaded.emit(def)

func _apply_atmosphere(def: WorldDefinition) -> void:
	if art_style != null and def.id == "world_a":
		art_style.apply_lighting_to(sun_light, world_env)
		if sun_light != null:
			sun_light.shadow_bias = 0.02
			sun_light.shadow_normal_bias = 0.35
			sun_light.directional_shadow_max_distance = 45.0
		if world_env != null and world_env.environment != null:
			world_env.environment.background_color = def.sky_color
		return
	if sun_light != null:
		sun_light.rotation_degrees = Vector3(-34.0, -48.0, 0.0)
		sun_light.light_color = def.sun_color
		sun_light.light_energy = def.sun_energy
		sun_light.shadow_enabled = true
		sun_light.shadow_bias = 0.02
		sun_light.shadow_normal_bias = 0.35
		sun_light.directional_shadow_max_distance = 45.0
	if world_env != null and world_env.environment != null:
		world_env.environment.background_color = def.sky_color
		world_env.environment.ambient_light_color = def.shadow_light_color
		world_env.environment.ambient_light_energy = 0.45
	RenderingServer.global_shader_parameter_set("world_shadow_dark", def.shadow_dark_color)
	RenderingServer.global_shader_parameter_set("world_shadow_light", def.shadow_light_color)

func _bind_world_occluders(node: Node) -> void:
	for child in node.get_children():
		if child is StaticBody3D and ((child as StaticBody3D).collision_layer & (1 << 5)) != 0:
			var mi := child.get_node_or_null("OccluderMesh") as MeshInstance3D
			if mi == null:
				mi = child.get_node_or_null("MeshInstance3D") as MeshInstance3D
			if mi != null:
				if mi.material_override != null:
					mi.material_override = mi.material_override.duplicate()
				elif mi.mesh != null:
					for s in range(mi.mesh.get_surface_count()):
						var smat := mi.get_surface_override_material(s)
						if smat != null:
							mi.set_surface_override_material(s, smat.duplicate())
				child.add_to_group("occluders")
				child.set_meta("occluder_mesh", mi)
		_bind_world_occluders(child)
