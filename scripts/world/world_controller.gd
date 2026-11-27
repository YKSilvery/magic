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

func get_water_depth_at(world_pos: Vector3) -> float:
	return _generator.water_depth(world_pos.x, world_pos.z) if _generator != null else 0.0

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
	var height := _generator.sample_height(world_pos.x, world_pos.z)
	var biome := _generator.sample_biome(world_pos.x, world_pos.z)
	var color := _generator.get_biome_color(biome)
	if get_turf_at(world_pos) == TurfMap.TurfType.DIRT:
		color = color.lerp(Color("#b39b6d"), 0.68)
	var value := _generator.turf_map.get_tile_value_at(world_pos.x, world_pos.z)
	return color.lightened(clampf(0.05 + value * 0.20 + height * 0.055, 0.0, 0.44))

func get_turf_map() -> TurfMap:
	return _generator.turf_map if _generator != null else null

func get_grass_step_height() -> float:
	if art_style != null:
		return maxf(art_style.grass_step_height, 0.0)
	return 0.06

func get_generator_stats() -> Dictionary:
	return _generator.stats if _generator != null else {}

func is_on_final_world() -> bool:
	return _current_def != null and _current_def.is_final_mvp_world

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
