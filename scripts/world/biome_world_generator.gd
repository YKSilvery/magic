class_name BiomeWorldGenerator
extends RefCounted

# ==============================================================================
# Seeded Whittaker-Style Biome Procedural Big-World Generator
# - Multi-noise (Elevation + Moisture + Temperature + Cluster) biome map
# - Circular terrain and navigation chunks with seeded, walkable pond basins
# - Non-uniform biome-clustered resource veins, ecological props, and hazards
# - Supports both async (with preloading progress) and sync (headless tests)
# ==============================================================================

const ORE_DISTRICT_NAME := "菌林 · 金属矿带"
const THORN_DISTRICT_NAME := "菌林 · 魔法荆棘丛"
const RouteCoverage = preload("res://scripts/world/route_coverage.gd")
const ExplorationCatalog = preload("res://scripts/world/exploration_catalog.gd")
const ExplorationPlanner = preload("res://scripts/world/exploration_planner.gd")
const PondField = preload("res://scripts/world/pond_field.gd")
const AncientCourtyard = preload("res://scripts/world/ancient_courtyard.gd")
const RuinRelief = preload("res://scripts/world/ruin_relief.gd")
const PondReeds = preload("res://scripts/world/pond_reeds.gd")
const TreasureChest = preload("res://scripts/world/treasure_chest.gd")
const RhinoScript := preload("res://scripts/world/rhino_beetle.gd")
const FireFlowerScript := preload("res://scripts/world/giant_flame_flower.gd")
const TigerBeetleScript = preload("res://scripts/world/tiger_beetle.gd")
const GiantBeetleScript = preload("res://scripts/world/giant_beetle.gd")
const BubbleFlowerScript = preload("res://scripts/world/bubble_flower.gd")
const GuideBugScript = preload("res://scripts/world/guide_bug.gd")
const GiantFrogScript = preload("res://scripts/world/giant_frog.gd")
const GiantSporeFlowerScript = preload("res://scripts/world/giant_spore_flower.gd")
const AncientLaserPillarScript = preload("res://scripts/world/ancient_laser_pillar.gd")
const WAYSTONE_LANTERN_SCRIPT_PATH := "res://scripts/world/waystone_lantern.gd"
const LANTERN_START_MIN_DIST := 16.0
const LANTERN_START_MAX_DIST := 26.0
const LANTERN_START_FALLBACK_MAX_DIST := 30.0
const LANTERN_START_MIN_SPACING := 16.0
const LANTERN_EDGE_MIN_LEN := 30.0
const LANTERN_EDGE_MAX_LEN := 40.0
const LANTERN_HOLE_EDGE_MIN_LEN := 26.0
const LANTERN_HOLE_EDGE_MAX_LEN := 44.0
const LANTERN_MIN_SPACING := 27.0
const LANTERN_BFS_BRANCH_SPACING := 44.0
const LANTERN_HOLE_GRID_STEP := 34.0
const LANTERN_HOLE_TRIGGER_DIST := 42.0
const LANTERN_LANDMARK_BRANCH_DIST := 50.0
const LANTERN_LANDMARK_SNAP_DIST := 55.0
const LANTERN_BUCKET_SIZE := 32.0
const LANTERN_CORE_BAND_HALF_WIDTH := 5.5
const LANTERN_BODY_CLEARANCE := 2.5
const LANTERN_VISIBLE_BAND_MIN := 8.0
const LANTERN_VISIBLE_BAND_MAX := 18.0
const LANTERN_DETOUR_BAND_MIN := 15.0
const LANTERN_DETOUR_BAND_MAX := 22.0
const LANTERN_LEAF_SITE_MIN_DIST := 7.0
const LANTERN_LEAF_SITE_MAX_DIST := 15.0
const LANTERN_LEAF_LANTERN_CLEARANCE := 6.0
const LANTERN_LEAF_CHEST_MIN_ORIGIN_DIST := 140.0
const LANTERN_LEAF_CHEST_MIN_SPACING := 55.0
const DryThornCageScript = preload("res://scripts/world/dry_thorn_cage.gd")
const SmallRuinPOI = preload("res://scripts/world/small_ruin_poi.gd")
const OceanDecorFieldScript = preload("res://scripts/world/ocean_decor_field.gd")
const EnergyTrenchScript = preload("res://scripts/world/energy_trench.gd")
const TreasureChestScene = preload("res://scenes/world/treasure_chest.tscn")
const OldTentScene := preload("res://scenes/world/old_tent.tscn")
const TentSupplies := preload("res://scripts/world/tent_supplies.gd")
const TREE_BACKPACK_CHANCE := 0.06
# Layer-1 "ancient pillar guards a chest" objective.
const GUARDED_PILLAR_SHARE := 0.8
const GUARDED_GOLDEN_SHARE := 0.35
const GUARDED_NORMAL_THORN_CHANCE := 0.6
const GUARD_CHEST_MIN_DIST := 3.0
const GUARD_CHEST_MAX_DIST := 6.0
const GUARD_SPOT_TRIES := 16
const GUARD_STAND_DISTANCES := [1.7, 2.4, 3.1, 3.8]
const GUARD_CAGE_HALF := Vector3(0.94, 0.66, 0.69) # DryThornCage collision box (1.88 x 1.32 x 1.38) / 2
const GUARD_BEAM_BOX_MARGIN := 0.12
const GUARD_AIM_HEIGHT := 0.08 # pillar aims at the ground under ground targets (GROUND_AIM_HEIGHT)
const WATER_LEVEL := PondField.LEVEL
const WORLD_SIZE: float = WorldDefinition.WORLD_DIAMETER
const HALF_WORLD: float = WorldDefinition.WORLD_RADIUS
const CHUNK_GRID: int = 8
const CHUNK_SIZE: float = WORLD_SIZE / CHUNK_GRID
const NAV_CELL_SIZE: float = 0.25
const NAV_BORDER_SIZE: float = 1.0 # 4 * NAV_CELL_SIZE (binary-exact)
const NAV_CONCURRENCY: int = 8

static func _terrain_worker_count() -> int:
	# Cap GDScript worker threads to avoid RefCounted/allocator lock contention on high-core CPUs.
	return clampi(OS.get_processor_count() / 2, 1, 4)

enum BiomeId {
	POND = 5,
	CLEARING = 0,
	GROVE = 1,      # World A: 荧光菌林 / World B: 星晶平原
	THICKET = 2,    # World A: 琥珀树脂林 / World B: 苔藓废墟
	HIGHLAND = 3,   # World A: 晶簇高地 / World B: 古代祭坛高地
	HAZARD_BOG = 4, # World A: 腐蚀孢子沼 / World B: 晶能裂隙盆地
}

var radius := HALF_WORLD
var chunk_grid := CHUNK_GRID
var chunk_size := CHUNK_SIZE
var courtyards: Array[AncientCourtyard] = []
var small_ruin_sites: Array = []
var trap_pit_sites: Array = []
var _portal_positions: Array[Vector3] = []
var lantern_graph_nodes: Array[Dictionary] = []
var lantern_graph_edges: Array[Dictionary] = []
var _lantern_hook_primaries: Array[Dictionary] = []
var _lantern_node_buckets: Dictionary[Vector2i, Array] = {}
var _lantern_edge_buckets: Dictionary[Vector2i, Array] = {}
var reliefs: Array[RuinRelief] = []
var _relief_faces: Dictionary[Vector2i, PackedVector3Array] = {}
var _base_obstacles: NavigationMeshSourceGeometryData3D
var _nav_floor_faces: Dictionary[Vector2i, PackedVector3Array] = {}
var _field_area := 0.0

var world_def: WorldDefinition
var world_seed: int = 0
var is_world_a: bool = true

var _elev_noise: FastNoiseLite
var _moist_noise: FastNoiseLite
var _temp_noise: FastNoiseLite
var _cluster_noise: FastNoiseLite
var _rng: RandomNumberGenerator

var _collapse_shader: Shader
var _hazard_scene: PackedScene
const PLACEMENT_BUCKET_SIZE := 16.0
var _placed_positions: Dictionary[Vector2i, Array] = {} # (x, radius, z)
var _max_placed_radius := 0.0
const RUIN_FLOOR := Rect2(-1.75, -0.55, 3.50, 1.85)
const CHEST_FLOOR := Rect2(-0.86, -0.60, 1.72, 1.20)
var _site_ground_to_local: Array[Transform2D] = []
var _poi_floor_rects: Array = []
var _extra_gates: Array[CollisionObject3D] = []
var _ground_heights := PackedFloat32Array()
var ponds := PondField.new()
var courtyard: AncientCourtyard
var ruin_relief: RuinRelief
var _forest_districts: Dictionary[Vector2, String] = {}
var turf_map: TurfMap
var _grass_gradient: Gradient
var art_style: ArtStyleController
var terrain_material: ShaderMaterial
var stats: Dictionary = {}
var outer_site_names: Array[String] = []
# Replicas reserve the same placements and consume the same RNG draws.
var spawn_ground_pickup_bodies := true
# One entry per pillar-guarded chest: pillar, chest, trench nodes plus grid cells, stand point, tier.
var guarded_chest_sites: Array[Dictionary] = []
var _trench_cells: Dictionary = {} # Vector2i turf grid cell -> true

func configure(def: WorldDefinition, p_seed: int = 0) -> void:
	world_def = def if def != null else WorldDefinition.create_world_a(p_seed)
	radius = world_def.size_m * 0.5
	chunk_grid = maxi(1, ceili(world_def.size_m / CHUNK_SIZE))
	chunk_size = world_def.size_m / chunk_grid
	is_world_a = (def == null or def.id == "world_a")
	if p_seed != 0:
		world_seed = p_seed
	elif def != null and def.world_seed != 0:
		world_seed = def.world_seed
	else:
		var tmp_rng := RandomNumberGenerator.new()
		tmp_rng.randomize()
		world_seed = tmp_rng.randi_range(100000, 999999)
	if def != null:
		def.world_seed = world_seed

	_rng = RandomNumberGenerator.new()
	_rng.seed = world_seed

	_elev_noise = FastNoiseLite.new()
	_elev_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_elev_noise.seed = world_seed + 101
	_elev_noise.frequency = 0.017
	_elev_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_elev_noise.fractal_octaves = 4
	_elev_noise.fractal_lacunarity = 2.0
	_elev_noise.fractal_gain = 0.45

	_moist_noise = FastNoiseLite.new()
	_moist_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_moist_noise.seed = world_seed + 202
	_moist_noise.frequency = 0.015
	_moist_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_moist_noise.fractal_octaves = 3

	_temp_noise = FastNoiseLite.new()
	_temp_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_temp_noise.seed = world_seed + 303
	_temp_noise.frequency = 0.014
	_temp_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_temp_noise.fractal_octaves = 3

	_cluster_noise = FastNoiseLite.new()
	_cluster_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_cluster_noise.seed = world_seed + 404
	_cluster_noise.frequency = 0.065
	_cluster_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_cluster_noise.fractal_octaves = 2

	_collapse_shader = load("res://shaders/collapse_world.gdshader") as Shader
	if ResourceLoader.exists("res://scenes/world/hazard_zone.tscn"):
		_hazard_scene = load("res://scenes/world/hazard_zone.tscn") as PackedScene
	turf_map = TurfMap.new()
	turf_map.radius = radius
	turf_map.diameter = world_def.size_m
	var tile := art_style.tile_size if art_style != null else turf_map.tile_size
	var cells := maxi(16, roundi(world_def.size_m / clampf(tile, 0.4, 4.0)))
	turf_map.rim.generate(radius, cells, world_seed)
	if world_def.is_archipelago:
		ponds.generate_archipelago(world_seed, radius, turf_map.rim)
	else:
		ponds.begin(world_seed, radius, turf_map.rim.area_m2 * world_def.pond_area_share)
	courtyards.clear()
	guarded_chest_sites.clear()
	_trench_cells.clear()
	small_ruin_sites.clear()
	trap_pit_sites.clear()
	_portal_positions.clear()
	lantern_graph_nodes.clear()
	lantern_graph_edges.clear()
	_lantern_hook_primaries.clear()
	_lantern_node_buckets.clear()
	_lantern_edge_buckets.clear()
	reliefs.clear()
	_relief_faces.clear()
	_nav_floor_faces.clear()
	_forest_districts.clear()
	_site_ground_to_local.clear()
	_poi_floor_rects.clear()
	_extra_gates.clear()
	var island_area := turf_map.rim.area_m2
	var court_area := 0.0
	if is_world_a:
		var budget := world_def.courtyard_area_budget(island_area, world_seed)
		for i in range(ceili(budget / 1400.0) + 1):
			var site := AncientCourtyard.new()
			if budget <= 0.0 or not site.plan(world_seed + i * 7919, ponds, radius, courtyards):
				break
			var area := site.footprint_area()
			if not courtyards.is_empty() and absf(budget - court_area - area) > absf(budget - court_area):
				break
			courtyards.append(site)
			court_area += area
	courtyard = courtyards.front() if not courtyards.is_empty() else null
	if not world_def.is_archipelago:
		ponds.fill_area(world_seed, radius, island_area * world_def.pond_area_share, courtyards)
	if is_world_a:
		_plan_springs(2.0 * radius / cells)
	turf_map.ponds = ponds
	if art_style != null:
		turf_map.edge_noise_scale = art_style.edge_noise_scale
		turf_map.edge_breakup_strength = art_style.edge_breakup_strength
		turf_map.hf_breakup_scale = art_style.hf_breakup_scale
		turf_map.hf_island_strength = art_style.hf_island_strength
		turf_map.grass_edge_fringe = art_style.grass_edge_fringe
		turf_map.generate(world_seed, is_world_a, art_style.tile_size, art_style.field_scale, art_style.dirt_threshold, true)
	else:
		turf_map.generate(world_seed, is_world_a, tile, turf_map.field_scale, turf_map.dirt_threshold, true)
	_bake_ground_heights()
	for i in courtyards.size():
		var relief := RuinRelief.new()
		relief.generate_for(courtyards[i], world_seed + i * 7919, radius, turf_map.grid_res, _land_height)
		reliefs.append(relief)
		_relief_faces.merge(relief.cell_faces)
	ruin_relief = reliefs.front() if not reliefs.is_empty() else null
	var water_area := ponds.blocks.levels.size() * pow(ponds.blocks.spacing, 2)
	_field_area = maxf(0.0, island_area - court_area - water_area - PI * 8.0 * 8.0)
	_grass_gradient = TurfMap.create_default_grass_gradient(is_world_a)
	_placed_positions.clear()
	outer_site_names.clear()
	_max_placed_radius = 0.0
	for basin in ponds.basins:
		if not basin.spring_effects.is_empty():
			_record_placed(basin.center.x, basin.center.y, ponds.blocks.spacing + 1.4)
	_plan_small_ruins()
	_plan_trap_pits()
	var stone_sites: Array = []
	stone_sites.append_array(courtyards)
	stone_sites.append_array(small_ruin_sites)
	stone_sites.append_array(trap_pit_sites)
	turf_map.set_stone_floors(stone_sites)
	stats = {
		"seed": world_seed,
		"island_area_m2": island_area, "field_area_m2": _field_area,
		"water_area_m2": water_area, "springs": ponds.blocks.spring_cells.size(), "ponds": ponds.basins.size() - ponds.blocks.spring_cells.size(), "islands": ponds.islands.size(),
		"courtyard_area_m2": court_area, "courtyards": courtyards.size(),
		"chunks": chunk_grid * chunk_grid,
		"resources": 0,
		"props": 0,
		"old_backpacks": 0,
		"rocks": 0,
		"pebbles": 0,
		"hazards": 0,
		"small_ruins": 0,
		"trap_pits": 0,
		"floatstones": 0,
		"waystone_lanterns": 0,
		"lantern_graph_nodes": 0,
		"lantern_graph_edges": 0,
		"lantern_primary_hooks": 0,
		"lantern_secondary_hooks": 0,
		"biomes": {},
	}

# --- Public Sampling API (for HUD, terrain, & gameplay queries) ---

func _bake_ground_heights() -> void:
	var stride := turf_map.grid_res + 1
	_ground_heights.resize(stride * stride)
	for z in range(stride):
		for x in range(stride):
			var p := ponds.blocks.corner(Vector2i(x, z))
			_ground_heights[z * stride + x] = 0.0 if ponds.blocks.is_wet_corner(Vector2i(x, z)) else _vertex_height(p.x, p.y)

func sample_height(x: float, z: float) -> float:
	var logical := ponds.blocks.logical_at(Vector2(x, z))
	var level := int(ponds.blocks.levels.get(Vector2i(logical.floor()), 0))
	if level > 0:
		return WATER_LEVEL - ponds.blocks.cell_depth(Vector2i(logical.floor()))
	var height := _interpolate_land(logical)
	if _relief_faces.has(Vector2i(logical.floor())):
		for relief in reliefs:
			height += relief.surface_level(Vector2(x,z)) * RuinRelief.STEP_HEIGHT
	return height

func _land_height(x: float, z: float) -> float:
	return _interpolate_land(ponds.blocks.logical_at(Vector2(x, z)))

func _interpolate_land(logical: Vector2) -> float:
	var gx := clampf(logical.x, 0.0, turf_map.grid_res)
	var gz := clampf(logical.y, 0.0, turf_map.grid_res)
	var ix := mini(floori(gx), turf_map.grid_res - 1)
	var iz := mini(floori(gz), turf_map.grid_res - 1)
	var u := gx - ix
	var v := gz - iz
	var stride := turf_map.grid_res + 1
	var a := iz * stride + ix
	var h := _ground_heights[a]
	var opposite := _ground_heights[a + stride + 1]
	if u >= v:
		return h * (1.0 - u) + _ground_heights[a + 1] * (u - v) + opposite * v
	return h * (1.0 - v) + _ground_heights[a + stride] * (v - u) + opposite * u

func _vertex_height(x: float, z: float) -> float:
	var r := Vector2(x, z).length()
	if r <= 9.5:
		return 0.0
	var clearing_blend := smoothstep(9.5, 17.0, r)
	var edge_damp := 1.0 - smoothstep(radius - 8.0, radius, r)

	var e := (_elev_noise.get_noise_2d(x, z) + 1.0) * 0.5 # 0..1
	var h := 0.0
	if e > 0.56:
		# Smooth terraced highland plateaus (max ~2.4m, gentle climbable slopes)
		var t := clampf((e - 0.56) / 0.44, 0.0, 1.0)
		h = smoothstep(0.0, 1.0, t) * 2.35
	elif e < 0.25:
		# Slight shallow basin depression
		var b := clampf((0.25 - e) / 0.25, 0.0, 1.0)
		h = -b * 0.35
	var land := h * clearing_blend * edge_damp
	for site in courtyards:
		if site.origin.distance_squared_to(Vector2(x, z)) < 4096.0:
			land = site.terrain_height(Vector2(x, z), land)
			break
	var fraction := ponds.fraction_at(x, z)
	# The dry apron meets the vertical first face at y=0.
	return land * smoothstep(1.30, 1.60, fraction)

func water_depth(x: float, z: float) -> float:
	return ponds.blocks.depth_at(Vector2(x,z))

func sample_biome(x: float, z: float) -> int:
	var r := Vector2(x, z).length()
	if water_depth(x, z) > 0.0:
		return BiomeId.POND
	if r < 11.0:
		return BiomeId.CLEARING
	var h := sample_height(x, z)
	var m := (_moist_noise.get_noise_2d(x, z) + 1.0) * 0.5
	var t := (_temp_noise.get_noise_2d(x, z) + 1.0) * 0.5

	if h >= 0.65:
		return BiomeId.HIGHLAND
	if r > 18.0 and m > 0.64 and t > 0.48:
		return BiomeId.HAZARD_BOG
	if m >= 0.48:
		return BiomeId.GROVE
	return BiomeId.THICKET

func get_biome_name(biome_id: int) -> String:
	if biome_id == BiomeId.POND:
		return "浅海海域" if (world_def != null and world_def.is_archipelago) else "水洼"
	if is_world_a:
		match biome_id:
			BiomeId.CLEARING: return "着陆林间空地"
			BiomeId.GROVE: return "荧光菌林"
			BiomeId.THICKET: return "琥珀树脂林"
			BiomeId.HIGHLAND: return "晶簇高地"
			BiomeId.HAZARD_BOG: return "腐蚀孢子沼"
	elif world_def != null and world_def.is_archipelago:
		match biome_id:
			BiomeId.CLEARING: return "启航浅湾"
			BiomeId.GROVE: return "苍海椰林"
			BiomeId.THICKET: return "礁苔灌丛"
			BiomeId.HIGHLAND: return "海蚀高地"
			BiomeId.HAZARD_BOG: return "潮汐裂隙"
	else:
		match biome_id:
			BiomeId.CLEARING: return "遗迹中庭"
			BiomeId.GROVE: return "星晶平原"
			BiomeId.THICKET: return "苔藓废墟"
			BiomeId.HIGHLAND: return "古代祭坛高地"
			BiomeId.HAZARD_BOG: return "晶能裂隙盆地"
	return "未知区域"

func get_biome_name_at(world_pos: Vector3) -> String:
	var p := Vector2(world_pos.x, world_pos.z)
	for site in courtyards:
		if site.contains(p):
			return "菌林 · 古代庭院"
	for center in _forest_districts:
		if p.distance_squared_to(center) < 49.0:
			return _forest_districts[center]
	return get_biome_name(sample_biome(world_pos.x, world_pos.z))

func get_debug_landmarks(kind: String) -> PackedVector2Array:
	var points := PackedVector2Array()
	match kind:
		"pond", "spring":
			for basin in ponds.basins:
				if (kind == "spring") != (not basin.spring_effects.is_empty()):
					continue
				if water_depth(basin.center.x, basin.center.y) > 0.0:
					points.append(basin.center)
		"ore", "thicket":
			var district := ORE_DISTRICT_NAME if kind == "ore" else THORN_DISTRICT_NAME
			for center: Vector2 in _forest_districts:
				if _forest_districts[center] == district:
					points.append(center)
		"lantern", "waystone":
			for node: Dictionary in lantern_graph_nodes:
				var p2: Vector2 = node.get("pos2d", Vector2.ZERO)
				points.append(p2)
	return points

func build_world_sync(parent_container: Node3D, persistent_base: Node3D = null, bake_nav: bool = true) -> Node3D:
	var root := _create_world_scaffold()
	parent_container.add_child(root)

	var terrain_grp := root.get_node("TerrainChunks") as Node3D
	var terrain_mat := _make_terrain_mat()
	_build_ponds_and_relief(root, terrain_mat)

	var total_chunks := chunk_grid * chunk_grid
	var step_h := art_style.grass_step_height if art_style != null else 0.06
	var chunk_data: Array = []
	chunk_data.resize(total_chunks)
	var worker := func(idx: int) -> void:
		var cx := idx % chunk_grid
		var cz := idx / chunk_grid
		chunk_data[idx] = _build_terrain_chunk_data(cx, cz, step_h)
	var task_id := WorkerThreadPool.add_group_task(worker, total_chunks, _terrain_worker_count(), true, "BuildTerrainChunksSync")
	WorkerThreadPool.wait_for_group_task_completion(task_id)
	for idx in range(total_chunks):
		terrain_grp.add_child(_commit_terrain_chunk(chunk_data[idx], terrain_mat))

	_populate_biomes(root)
	_build_grass_field(root)
	_build_grass_fringes(root)

	if bake_nav and parent_container.is_inside_tree():
		var source_geo := _parse_nav_obstacles(root, persistent_base)
		_precompute_nav_floor_faces_sync()
		var nav_grp := root.get_node("NavChunks")
		nav_grp.setup(self)
		for cz in range(chunk_grid):
			for cx in range(chunk_grid):
				_bake_nav_chunk(nav_grp, cx, cz, source_geo)
	return root

# --- Asynchronous World Build (with live preloading screen progress!) ---

func build_world_async(
	tree: SceneTree,
	parent_container: Node3D,
	persistent_base: Node3D,
	progress_cb: Callable
) -> Node3D:
	_emit_progress(progress_cb, 0.05, "正在初始化生物群系噪声场（种子 #%d）..." % world_seed)
	await tree.process_frame

	var root := _create_world_scaffold()
	parent_container.add_child(root)

	var terrain_grp := root.get_node("TerrainChunks") as Node3D
	var terrain_mat := _make_terrain_mat()
	_build_ponds_and_relief(root, terrain_mat)
	var total_chunks := chunk_grid * chunk_grid
	var step_h := art_style.grass_step_height if art_style != null else 0.06
	var chunk_data: Array = []
	chunk_data.resize(total_chunks)
	var completed := [0]
	var progress_mutex := Mutex.new()

	var worker := func(idx: int) -> void:
		var cx := idx % chunk_grid
		var cz := idx / chunk_grid
		chunk_data[idx] = _build_terrain_chunk_data(cx, cz, step_h)
		progress_mutex.lock()
		completed[0] += 1
		progress_mutex.unlock()

	var task_id := WorkerThreadPool.add_group_task(worker, total_chunks, _terrain_worker_count(), true, "BuildTerrainChunksAsync")
	var last_reported := -1
	while not WorkerThreadPool.is_group_task_completed(task_id):
		progress_mutex.lock()
		var done_now: int = completed[0]
		progress_mutex.unlock()
		if done_now != last_reported:
			last_reported = done_now
			var p := 0.08 + 0.24 * (float(done_now) / float(total_chunks))
			_emit_progress(progress_cb, p, "正在生成大世界地形与群系地表 (%d/%d)..." % [done_now, total_chunks])
		await tree.process_frame
	WorkerThreadPool.wait_for_group_task_completion(task_id)

	for idx in range(total_chunks):
		terrain_grp.add_child(_commit_terrain_chunk(chunk_data[idx], terrain_mat))
		if (idx + 1) % 8 == 0 or (idx + 1) == total_chunks:
			var p := 0.32 + 0.03 * (float(idx + 1) / float(total_chunks))
			_emit_progress(progress_cb, p, "正在提交地形网格与碰撞体 (%d/%d)..." % [idx + 1, total_chunks])
			await tree.process_frame

	_emit_progress(progress_cb, 0.40, "正在按生物群系分布资源脉、树木与危险区...")
	await tree.process_frame
	_populate_biomes(root)

	_emit_progress(progress_cb, 0.48, "正在生成可见范围植被草叶...")
	await tree.process_frame
	_build_grass_field(root)
	_build_grass_fringes(root)

	_emit_progress(progress_cb, 0.54, "正在解析大世界静态碰撞几何...")
	await tree.process_frame
	var source_geo := _parse_nav_obstacles(root, persistent_base)

	var nav_grp := root.get_node("NavChunks")
	nav_grp.setup(self)
	await _bake_all_nav_chunks_concurrent_async(tree, nav_grp, source_geo, progress_cb)

	_emit_progress(progress_cb, 1.0, "世界生成完成！共 %d 处资源点，%d 处生态地标" % [stats["resources"], stats["props"]])
	await tree.process_frame
	return root

func _emit_progress(cb: Callable, ratio: float, status_text: String) -> void:
	if cb.is_valid():
		cb.call(clampf(ratio, 0.0, 1.0), status_text)

func _build_ponds_and_relief(root: Node3D, terrain_mat: Material) -> void:
	var particles := preload("res://scripts/visual/world_particles.gd").new()
	particles.name = "WorldParticles"
	particles.setup(terrain_mat as ShaderMaterial, water_depth, WATER_LEVEL, sample_height, get_turf_at)
	root.add_child(particles)
	ponds.build(root.get_node("Ponds"), water_depth, terrain_mat)
	for relief in reliefs:
		var relief_mesh := MeshInstance3D.new()
		relief_mesh.name = "RuinTerraces"
		relief_mesh.mesh = relief.mesh
		relief_mesh.material_override = terrain_mat
		root.add_child(relief_mesh)

func _create_world_scaffold() -> Node3D:
	var root := Node3D.new()
	root.name = "WorldA_FungalForest" if is_world_a else "WorldB_CrystalRuins"

	for nm in ["Ponds", "TerrainChunks", "Props", "Resources", "Hazards", "WorldItems", "GroundPickups"]:
		var g := Node3D.new()
		g.name = nm
		root.add_child(g)
	var navigation := preload("res://scripts/world/harvest_navigation.gd").new()
	navigation.name = "NavChunks"
	root.add_child(navigation)
	_add_boundary_wall(root)
	return root

func _add_boundary_wall(root: Node3D) -> void:
	var rock := _make_collapse_mat(Color.WHITE)
	rock.set_shader_parameter("use_vertex_color", true)
	turf_map.rim.build(root, _land_height, rock)

func get_turf_at(world_pos: Vector3) -> int:
	if turf_map != null:
		if water_depth(world_pos.x, world_pos.z) > 0.0:
			return TurfMap.TurfType.WATER
		var turf := turf_map.get_turf_at(world_pos.x, world_pos.z)
		return TurfMap.TurfType.DIRT if turf == TurfMap.TurfType.WATER else turf
	return TurfMap.TurfType.GRASS

func _make_terrain_mat() -> ShaderMaterial:
	terrain_material = TurfMap.build_terrain_material(turf_map, is_world_a)
	if art_style != null and is_world_a:
		art_style.bind_runtime_terrain_material(terrain_material)
	return terrain_material

func _make_collapse_mat(col: Color) -> ShaderMaterial:
	var sm := ShaderMaterial.new()
	sm.shader = _collapse_shader
	sm.set_shader_parameter("albedo_color", col)
	sm.set_shader_parameter("use_vertex_color", false)
	return sm

func _build_terrain_chunk_data(cx: int, cz: int, step_h: float) -> Dictionary:
	var x0 := -radius + float(cx) * chunk_size
	var z0 := -radius + float(cz) * chunk_size
	var faces := _ground_faces(cx, cz, false)
	var origin := Vector3(x0, 0.0, z0)
	for i in range(faces.size()):
		faces[i] -= origin
	var arrays := turf_map.build_stepped_terrain_arrays(x0, z0, chunk_size, chunk_size, step_h, Callable(), _relief_faces, _ground_heights)
	return {
		"cx": cx,
		"cz": cz,
		"x0": x0,
		"z0": z0,
		"faces": faces,
		"arrays": arrays,
	}

func _commit_terrain_chunk(data: Dictionary, terrain_mat: Material) -> StaticBody3D:
	var cx: int = data["cx"]
	var cz: int = data["cz"]
	var x0: float = data["x0"]
	var z0: float = data["z0"]
	var faces: PackedVector3Array = data["faces"]
	var arrays: Array = data["arrays"]

	var visual_mesh := ArrayMesh.new()
	if not arrays.is_empty():
		visual_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var body := StaticBody3D.new()
	body.name = "TerrainChunk_%d_%d" % [cx, cz]
	body.position = Vector3(x0, 0.0, z0)
	body.collision_layer = (1 << 0)
	body.collision_mask = 0

	var mi := MeshInstance3D.new()
	mi.name = "MeshInstance3D"
	mi.mesh = visual_mesh
	mi.material_override = terrain_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	body.add_child(mi)

	# Keep physics collider on the smooth base terrain surface so the player glides
	# across grass/dirt height differences effortlessly without snagging or bumping.
	var col := CollisionShape3D.new()
	col.name = "CollisionShape3D"
	var trimesh := ConcavePolygonShape3D.new()
	trimesh.set_faces(faces)
	col.shape = trimesh
	body.add_child(col)
	return body

func _build_terrain_chunk(cx: int, cz: int, terrain_mat: Material) -> StaticBody3D:
	var step_h := art_style.grass_step_height if art_style != null else 0.06
	return _commit_terrain_chunk(_build_terrain_chunk_data(cx, cz, step_h), terrain_mat)

# Navigation uses a continuous proxy through water. Gameplay still collides
# with the actual bed and vertical faces, and obstacles remain in the bake.
func _ground_faces(cx: int, cz: int, nav_proxy: bool) -> PackedVector3Array:
	var faces := PackedVector3Array()
	var count := turf_map.grid_res
	var stride := count + 1
	var start := Vector2i(floori(float(cx) * count / chunk_grid), floori(float(cz) * count / chunk_grid))
	var end := Vector2i(floori(float(cx + 1) * count / chunk_grid), floori(float(cz + 1) * count / chunk_grid))
	# Recast needs adjacent terrain beyond the cut, including displaced tile corners.
	if nav_proxy:
		var margin := Vector2i.ONE * (ceili(NAV_BORDER_SIZE / (2.0 * radius / count)) + 2)
		start = (start - margin).max(Vector2i.ZERO)
		end = (end + margin).min(Vector2i.ONE * count)
	for z in range(start.y, end.y):
		for x in range(start.x, end.x):
			var key := Vector2i(x, z)
			if _relief_faces.has(key):
				faces.append_array(_relief_faces[key])
				continue
			if not nav_proxy and ponds.blocks.levels.has(key):
				continue
			if not turf_map.rim.has_cell(key):
				continue
			if turf_map.rim.blocks.has_patch(key):
				for patch in turf_map.rim.blocks.pieces(key):
					var rim_corners := PackedVector3Array()
					for p in patch:
						rim_corners.append(Vector3(p.x, _land_height(p.x, p.y), p.y))
					faces.append_array(PondField.PondBlocks.vertices(rim_corners[0], rim_corners[1], rim_corners[2], rim_corners[3]))
				continue
			if ponds.blocks.has_patch(key):
				for patch in ponds.blocks.pieces(key):
					var corners := PackedVector3Array()
					for p in patch:
						var h := _land_height(p.x, p.y)
						if nav_proxy:
							h -= ponds.navigation_drop(p)
						corners.append(Vector3(p.x, h, p.y))
					faces.append_array(PondField.PondBlocks.vertices(corners[0], corners[1], corners[2], corners[3]))
				continue
			var corners := PackedVector3Array()
			for delta: Vector2i in PondField.PondBlocks.CORNERS:
				var k := key + delta
				var p := ponds.blocks.corner(k)
				var h := _ground_heights[k.y * stride + k.x]
				if nav_proxy:
					h -= ponds.navigation_drop(p)
				corners.append(Vector3(p.x, h, p.y))
			faces.append_array(PondField.PondBlocks.vertices(corners[0], corners[1], corners[2], corners[3]))
	return faces

# --- Biome-Clustered Resource, Prop, and Hazard Placement ---

func _populate_biomes(root: Node3D) -> void:
	var res_grp := root.get_node("Resources") as Node3D
	var props_grp := root.get_node("Props") as Node3D
	var haz_grp := root.get_node("Hazards") as Node3D

	var res_idx := 0
	var hazards := 0
	for i in courtyards.size():
		var site := courtyards[i]
		site.build(props_grp, sample_height)
		res_idx += _populate_courtyard(site, i)
		hazards += 2 + site.trap_sockets.size()
	if is_world_a:
		res_idx += _populate_forest_districts(root)
	var site_props := _place_ruin_site(props_grp)
	_place_small_ruins(props_grp)
	var trap_pit_res := _place_trap_pits(props_grp)
	hazards += int(trap_pit_res.get("hazards", 0))
	# Plan and spawn the branching lantern graph before field resources/props so it acts as a spatial backbone.
	_plan_lantern_graph()
	# Reserve footprints before terrain dressing. Choose cache variants only
	# after the encounters are known; lamp positions and IDs stay unchanged.
	if is_world_a:
		_reserve_lanterns()
	else:
		stats["waystone_lanterns"] = _spawn_waystone_lanterns(props_grp)
	stats["lantern_graph_nodes"] = lantern_graph_nodes.size()
	stats["lantern_graph_edges"] = lantern_graph_edges.size()
	var prop_idx := 0
	var starter_counts := {"mat_crystal": 0, "mat_resin": 0, "mat_gel": 0, "mat_moss": 0, "mat_wood": 0}

	# Give the common field its own stream so changing rare sites does not reroll every tree.
	_rng.seed = world_seed ^ 0x4649454c
	# A 16 m cell halves populated sites after clearance checks; veins keep their local clusters.
	var cell := sqrt(10000.0 / (WorldDefinition.BIOME_SITES_PER_HA * maxf(0.001, world_def.resource_richness)))
	if world_def.is_archipelago:
		cell *= 0.72
	# Full-cell jitter cancels the 16 m lattice harmonic at normal richness.
	# Avoid moving a site across the entire map at extremely low richness.
	var jitter := minf(cell * 0.5, 16.0) if is_world_a else 3.8
	var min_coord := -radius + 8.0
	var max_coord := radius - 8.0
	var gy := min_coord
	while gy <= max_coord and world_def.resource_richness > 0.0:
		var gx := min_coord
		while gx <= max_coord:
			var cx := gx + _rng.randf_range(-jitter, jitter)
			var cz := gy + _rng.randf_range(-jitter, jitter)
			var r := Vector2(cx, cz).length()
			if r >= 9.5 and r <= radius - 6.0:
				var biome := sample_biome(cx, cz)
				var b_name := get_biome_name(biome)
				stats["biomes"][b_name] = int(stats["biomes"].get(b_name, 0)) + 1

				var cluster_val := (_cluster_noise.get_noise_2d(cx, cz) + 1.0) * 0.5
				# Non-uniform biome clustering: only spawn a resource vein where cluster noise peaks.
				# Boost visibility along the 8..18m sightline band beside lantern corridors.
				var threshold := 0.44 if biome == BiomeId.HIGHLAND or biome == BiomeId.HAZARD_BOG else 0.48
				var edge_dist := _distance_to_lantern_edges(Vector2(cx, cz))
				if edge_dist >= LANTERN_VISIBLE_BAND_MIN and edge_dist <= LANTERN_VISIBLE_BAND_MAX:
					threshold -= 0.08
				if cluster_val >= threshold:
					var item_id := _pick_biome_resource(biome)
					var cluster_size := _rng.randi_range(2, 4)
					var cluster_spread := 2.6 if world_def.is_archipelago else 3.2
					var member_attempts := 3 if world_def.is_archipelago else 1
					for _k in range(cluster_size):
						for _try in range(member_attempts):
							var ox := cx + _rng.randf_range(-cluster_spread, cluster_spread)
							var oz := cz + _rng.randf_range(-cluster_spread, cluster_spread)
							if _can_place(ox, oz, 1.65):
								var oy := sample_height(ox, oz)
								var yld := _rng.randi_range(3, 5)
								var pull := _random_pull_dir()
								res_idx += 1
								_spawn_resource_node(res_grp, "%s_%d" % [item_id, res_idx], item_id, yld, Vector3(ox, oy, oz), pull)
								_record_placed(ox, oz, 1.35)
								if Vector2(ox, oz).length() <= 28.0 and starter_counts.has(item_id):
									starter_counts[item_id] = int(starter_counts[item_id]) + 1
								break

				# Red hazard zones disabled in generated worlds

				# Biome ecological props (giant mushrooms, resin trees, ruin pillars/spires)
				var prop_chance := 0.72 if biome == BiomeId.GROVE else (0.58 if biome == BiomeId.THICKET else 0.50)
				if _rng.randf() < prop_chance:
					var prop_count := 2 if biome == BiomeId.GROVE else 1
					for _p in range(prop_count):
						var px := cx + _rng.randf_range(-4.2, 4.2)
						var pz := cz + _rng.randf_range(-4.2, 4.2)
						if Vector2(px, pz).length() >= 10.5 and not _is_in_lantern_core_band(px, pz, LANTERN_CORE_BAND_HALF_WIDTH) and _can_place(px, pz, 2.2):
							prop_idx += 1
							_spawn_biome_prop(props_grp, prop_idx, biome, Vector3(px, sample_height(px, pz), pz))
							_record_placed(px, pz, 1.6)
			gx += cell
		gy += cell

	# 2. Playability Guarantee: ensure starter resources exist within r = 10..26m of base
	if is_world_a:
		for iid in ["mat_wood", "mat_resin", "mat_crystal"]:
			starter_counts[iid] += 1
	var min_starter := {"mat_crystal": 2, "mat_resin": 2, "mat_gel": 2, "mat_moss": 2, "mat_wood": 2}
	for iid in min_starter.keys():
		var needed: int = int(min_starter[iid]) - int(starter_counts[iid])
		for _n in range(maxi(needed, 0)):
			for _attempt in range(24):
				var ang := _rng.randf_range(0.0, TAU)
				var dist := _rng.randf_range(10.0, 24.0)
				var sx := cos(ang) * dist
				var sz := sin(ang) * dist
				if _can_place(sx, sz, 1.8):
					res_idx += 1
					_spawn_resource_node(res_grp, "%s_starter_%d" % [iid, res_idx], iid, 4, Vector3(sx, sample_height(sx, sz), sz), _random_pull_dir())
					_record_placed(sx, sz, 1.35)
					break

	res_idx = _populate_sector_scatter(res_grp, res_idx)
	res_idx = _populate_flame_flowers(res_grp, res_idx)
	res_idx = _populate_night_frost_fruits(res_grp, res_idx)
	res_idx = _populate_lantern_corridor_hooks(res_grp, props_grp, res_idx)

	_populate_pond_edges(props_grp)

	# 3. Scattered pickable ground pebbles/gravel outside the ship radius
	_spawn_ground_pebbles(root)

	stats["bubble_fruit"] = _spawn_bubble_fruit(res_grp)
	stats["ink_sacs"] = _spawn_archipelago_ink_sacs(res_grp)
	stats["reef_shells"] = _spawn_archipelago_reef_shells(res_grp)
	stats["guide_bugs"] = _spawn_guide_bug_flocks(props_grp)
	stats["giant_spore_flowers"] = _spawn_giant_spore_flowers(props_grp)
	stats["ancient_laser_pillars"] = _spawn_ancient_laser_pillars(props_grp)
	stats["thorn_caged_chests"] = _wrap_dry_thorn_chests(root)
	var encounters: ExplorationPlanner
	if is_world_a:
		encounters = ExplorationPlanner.new(world_seed, turf_map.rim.inner_radius, lantern_graph_nodes, lantern_graph_edges, props_grp)
	stats["bubble_flowers"] = _spawn_shore_group(props_grp, encounters, false)
	stats["giant_frogs"] = _spawn_shore_group(props_grp, encounters, true)
	var elite_positions: Array[Vector3] = []
	stats["tiger_beetles"] = _spawn_grassland_group(props_grp, TigerBeetleScript, "TigerBeetle", 0x54494752, TigerBeetleScript.DETECT, encounters, elite_positions)
	stats["giant_flame_flowers"] = _spawn_grassland_group(props_grp, FireFlowerScript, "GiantFlameFlower", 0x46495245, GiantSporeFlower.VOLLEY_MAX_RANGE, encounters, elite_positions)
	stats["rhino_beetles"] = _spawn_grassland_group(props_grp, RhinoScript, "RhinoBeetle", 0x5248494e, GiantBeetleScript.SIGHT, encounters, elite_positions)
	stats["giant_beetles"] = _spawn_grassland_group(props_grp, GiantBeetleScript, "GiantBeetle", 0x42454554, GiantBeetleScript.SIGHT, encounters, elite_positions)
	if encounters != null:
		for basin in ponds.basins:
			if not basin.spring_effects.is_empty():
				encounters.register_reward(basin.center)
		encounters.distribute_caches(lantern_graph_nodes, world_seed)
		stats["waystone_lanterns"] = _spawn_waystone_lanterns(props_grp, false)
	# Fit camps into the remaining clearings without rerolling existing sites or loot.
	stats["old_tents"] = _place_old_tents(props_grp)
	# Independent streams and stable names keep the original sites and save keys intact.
	stats["gravity_ores"] = _populate_outer_resource(res_grp, ResourceNode.GRAVITY_STONE, 0x47524156)
	stats["purification_herbs"] = _populate_outer_resource(res_grp, ResourceNode.PURIFICATION_LEAF, 0x50555249)
	res_idx += stats.gravity_ores + stats.purification_herbs
	stats["resources"] = res_idx
	stats["props"] = prop_idx + site_props + stats["old_tents"]
	stats["hazards"] = hazards

func _spawn_grassland_group(parent: Node3D, actor: Script, prefix: String, salt: int,
		sight: float, planner: ExplorationPlanner, elites: Array[Vector3]) -> int:
	if planner == null:
		return 0
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ salt
	var elite := actor != GiantBeetleScript
	var target := clampi(roundi(_field_area / 28000.0), 5, 15) if elite else clampi(roundi(_field_area / 5000.0), 14, 78)
	var spots: Array[Vector3] = []
	# Elites stay out of attack range of the centreline. Common beetles
	# can approach the verge after the first stretch out of camp.
	var best := Vector3.INF
	var best_key := INF
	var valid := 0
	for attempt in range(target * 72):
		var pos := find_grassland_beetle_spawn(rng, Vector3.ZERO, 46.0 if elite else 32.0)
		if not pos.is_finite():
			break
		var point := Vector2(pos.x, pos.z)
		var clearance := sight + 0.5 if elite or point.length() < 48.0 else 7.0
		if _distance_to_lantern_edges(point, clearance) < clearance:
			continue
		if not elite and not _can_place(pos.x, pos.z, 1.8):
			continue
		if elite and spots.any(func(other: Vector3): return pos.distance_to(other) < 34.0):
			continue
		if elites.any(func(other: Vector3): return pos.distance_to(other) < 22.0):
			continue
		var key := planner.draw_key(point, rng)
		if not is_finite(key):
			continue
		if key < best_key:
			best_key = key
			best = pos
		valid += 1
		if valid < 14 and attempt < target * 60:
			continue
		var enemy: Node3D = actor.new()
		enemy.name = "%s_%d" % [prefix, spots.size() + 1]
		enemy.position = best
		enemy.rotation.y = rng.randf_range(0.0, TAU)
		parent.add_child(enemy)
		enemy.setup()
		if elite:
			elites.append(best)
		spots.append(best)
		planner.register(Vector2(best.x, best.z))
		_record_placed(best.x, best.z, 2.5)
		if spots.size() == target:
			break
		best_key = INF
		valid = 0
	return spots.size()


func find_grassland_beetle_spawn(rng: RandomNumberGenerator, avoid_pos: Vector3 = Vector3.INF, min_avoid_dist: float = 20.0) -> Vector3:
	if not is_world_a:
		return Vector3.INF
	var min_r := 20.0
	var max_r := maxf(min_r + 2.0, radius - 10.0)
	var avoid_sq := min_avoid_dist * min_avoid_dist
	for _attempt in range(96):
		var ang := rng.randf_range(0.0, TAU)
		var dist := sqrt(rng.randf_range(min_r * min_r, max_r * max_r))
		var bx := cos(ang) * dist
		var bz := sin(ang) * dist
		if avoid_pos.is_finite():
			var d2 := Vector2(bx - avoid_pos.x, bz - avoid_pos.z).length_squared()
			if d2 < avoid_sq:
				continue
		if water_depth(bx, bz) > 0.0:
			continue
		if is_under_ruin_or_chest(Vector2(bx, bz)):
			continue
		var biome := sample_biome(bx, bz)
		if biome != BiomeId.CLEARING and biome != BiomeId.GROVE:
			continue
		if not _can_place(bx, bz, 1.6):
			continue
		return Vector3(bx, sample_height(bx, bz) + 0.02, bz)
	return Vector3.INF

func _spawn_shore_group(parent: Node3D, planner: ExplorationPlanner, frog: bool) -> int:
	if planner == null or ponds == null:
		return 0
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ (0x46524F47 if frog else 0x42464C57)
	var sites := RandomNumberGenerator.new()
	sites.seed = rng.seed ^ 0x53495445
	var spawned := 0
	for basin in ponds.basins:
		if not basin.spring_effects.is_empty():
			continue
		var chance := minf(1.0, (0.68 if frog else 0.42) * ExplorationPlanner.depth_weight(basin.center.length(), turf_map.rim.inner_radius))
		if rng.randf() > chance:
			continue
		var large := basin.axes.x >= (8.0 if frog else 7.5)
		var want := 2 if large and rng.randf() < (0.35 if frog else 0.45) else 1
		for slot in want:
			var best := Vector2.INF
			var best_key := INF
			for attempt in 20:
				var radial := sites.randf_range(1.04, 1.20) if frog else sites.randf_range(1.06, 1.18)
				var p := basin.point(sites.randf() * TAU, radial)
				if p.length() < 27.0 or p.length() > turf_map.rim.inner_radius - 6.0:
					continue
				if water_depth(p.x, p.y) > (0.14 if frog else 0.12) or is_under_ruin_or_chest(p):
					continue
				var h := sample_height(p.x, p.y)
				if absf(sample_height(p.x + 1.0, p.y) - h) > 0.48 or absf(sample_height(p.x, p.y + 1.0) - h) > 0.48:
					continue
				var key := planner.shore_key(p, sites)
				if key < best_key:
					best = p
					best_key = key
			if not best.is_finite():
				break
			var pos := Vector3(best.x, sample_height(best.x, best.y), best.y)
			spawned += 1
			if frog:
				var actor := GiantFrogScript.new()
				actor.name = "GiantFrog_%d" % spawned
				actor.position = pos + Vector3.UP * 0.02
				parent.add_child(actor)
				actor.setup(actor.position, Vector3(basin.center.x, WATER_LEVEL, basin.center.y))
			else:
				var flower := BubbleFlowerScript.new()
				flower.name = "BubbleFlower_%d" % spawned
				flower.position = pos
				parent.add_child(flower)
				flower.setup(pos)
			planner.register(best)
			_record_placed(best.x, best.y, 1.45 if frog else 1.35)
	return spawned


func _spawn_guide_bug_flocks(parent: Node3D) -> int:
	if not is_world_a:
		return 0
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0x47554944
	var target_flocks := clampi(roundi(_field_area / 22000.0), 6, 14)
	var min_r := 14.0
	var max_r := maxf(min_r + 2.0, radius - 10.0)
	var spawned_bugs := 0
	var spawned_flocks := 0

	# First pass: place up to half of the guide bug flocks in the 8..18m visible band along lantern paths.
	var lantern_flock_quota := ceili(float(target_flocks) * 0.5)
	if not lantern_graph_edges.is_empty():
		var edge_indices: Array[int] = []
		for idx in range(lantern_graph_edges.size()):
			var edge: Dictionary = lantern_graph_edges[idx]
			if not bool(edge.get("is_landmark_link", false)) and float(edge.get("length", 0.0)) >= 18.0:
				edge_indices.append(idx)
		for i in range(edge_indices.size() - 1, 0, -1):
			var j := rng.randi_range(0, i)
			var tmp := edge_indices[i]
			edge_indices[i] = edge_indices[j]
			edge_indices[j] = tmp
		for idx in edge_indices:
			if spawned_flocks >= lantern_flock_quota:
				break
			var edge: Dictionary = lantern_graph_edges[idx]
			var a: Vector2 = edge["from"]
			var b: Vector2 = edge["to"]
			var dir := (b - a).normalized()
			var perp := Vector2(-dir.y, dir.x)
			for _try in range(10):
				var t := rng.randf_range(0.22, 0.78)
				var side := -1.0 if rng.randf() < 0.5 else 1.0
				var lateral := rng.randf_range(LANTERN_VISIBLE_BAND_MIN, LANTERN_VISIBLE_BAND_MAX)
				var p := a.lerp(b, t) + perp * (side * lateral)
				var dist_o := p.length()
				if dist_o < min_r or dist_o > max_r:
					continue
				if water_depth(p.x, p.y) > 0.0 or is_under_ruin_or_chest(p):
					continue
				if _is_in_lantern_core_band(p.x, p.y, LANTERN_CORE_BAND_HALF_WIDTH):
					continue
				var biome := sample_biome(p.x, p.y)
				if biome != BiomeId.CLEARING and biome != BiomeId.GROVE and biome != BiomeId.THICKET:
					continue
				if not _can_place(p.x, p.y, 1.6):
					continue
				var center := Vector3(p.x, sample_height(p.x, p.y) + 0.02, p.y)
				var count := rng.randi_range(3, 5)
				var flock: Array = GuideBugScript.spawn_flock(parent, center, count, rng)
				for bug in flock:
					if bug is Node3D:
						var bn := bug as Node3D
						bn.position.y = sample_height(bn.position.x, bn.position.z) + 0.02
				_record_placed(p.x, p.y, 2.2)
				spawned_flocks += 1
				spawned_bugs += flock.size()
				break

	for _attempt in range(target_flocks * 36):
		if spawned_flocks >= target_flocks:
			break
		var ang := rng.randf_range(0.0, TAU)
		var dist := sqrt(rng.randf_range(min_r * min_r, max_r * max_r))
		var gx := cos(ang) * dist
		var gz := sin(ang) * dist
		if water_depth(gx, gz) > 0.0:
			continue
		if is_under_ruin_or_chest(Vector2(gx, gz)):
			continue
		var biome := sample_biome(gx, gz)
		if biome != BiomeId.CLEARING and biome != BiomeId.GROVE:
			continue
		if not _can_place(gx, gz, 1.6):
			continue
		var center := Vector3(gx, sample_height(gx, gz) + 0.02, gz)
		var count := rng.randi_range(3, 5)
		var flock: Array = GuideBugScript.spawn_flock(parent, center, count, rng)
		for b in flock:
			if b is Node3D:
				var bn := b as Node3D
				bn.position.y = sample_height(bn.position.x, bn.position.z) + 0.02
		_record_placed(gx, gz, 2.2)
		spawned_flocks += 1
		spawned_bugs += flock.size()
	return spawned_bugs

func _spawn_giant_spore_flowers(parent: Node3D) -> int:
	if not is_world_a:
		return 0
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0x53504F52
	var area_ratio := clampf(_field_area / 350000.0, 0.2, 1.25)
	var target_count := clampi(roundi(11.0 * area_ratio), 3, 14)
	var min_r := 34.0
	var max_r := maxf(min_r + 2.0, radius - 10.0)
	var min_spacing_sq := 28.0 * 28.0
	var spawned := 0
	var placed: Array[Vector2] = []
	var primary_attempts := target_count * 40
	var max_attempts := target_count * 64
	for attempt in range(max_attempts):
		if spawned >= target_count:
			break
		var ang := rng.randf_range(0.0, TAU)
		var dist := sqrt(rng.randf_range(min_r * min_r, max_r * max_r))
		var sx := cos(ang) * dist
		var sz := sin(ang) * dist
		if water_depth(sx, sz) > 0.0:
			continue
		var p2 := Vector2(sx, sz)
		if is_under_ruin_or_chest(p2):
			continue
		var biome := sample_biome(sx, sz)
		var allow_grove := attempt >= primary_attempts
		if biome != BiomeId.THICKET and biome != BiomeId.HAZARD_BOG and not (allow_grove and biome == BiomeId.GROVE):
			continue
		if not _can_place(sx, sz, 2.2):
			continue
		var too_close := false
		for prev in placed:
			if prev.distance_squared_to(p2) < min_spacing_sq:
				too_close = true
				break
		if too_close:
			continue
		var flower := GiantSporeFlowerScript.new()
		spawned += 1
		flower.name = "GiantSporeFlower_%d" % spawned
		flower.position = Vector3(sx, sample_height(sx, sz), sz)
		flower.rotation.y = rng.randf_range(0.0, TAU)
		parent.add_child(flower)
		flower.setup(flower.position)
		_record_placed(sx, sz, 1.4)
		placed.append(p2)
	return spawned

# Water has to be carved before the terrain mesh and lamp graph are built.
# Give springs their own RNG stream, then let the graph discover the sites.
func _plan_springs(step: float) -> void:
	var limit := turf_map.rim.inner_radius - 14.0
	if limit < 42.0 or world_def.resource_richness <= 0.0:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0x53505247
	var target := clampi(roundi(turf_map.rim.area_m2 / 21000.0), 1, 24)
	var selected := PackedVector2Array()
	for attempt in target * 48:
		if selected.size() == target:
			break
		var far := minf(limit, 80.0) if selected.is_empty() and attempt < 32 else limit
		var distance := sqrt(rng.randf_range(32.0 ** 2, far ** 2))
		var raw := Vector2.from_angle(rng.randf() * TAU) * distance
		var cell := ((raw + Vector2.ONE * radius) / step).floor()
		var p := (cell + Vector2.ONE * 0.5) * step - Vector2.ONE * radius
		if ponds.fraction_at(p.x, p.y) < 1.85 or absf(_vertex_height(p.x, p.y)) > 0.14:
			continue
		var blocked := false
		for site in courtyards:
			if site.contains(p, 7.0) or site.overlaps_masonry(p, 5.0):
				blocked = true
				break
		for other in selected:
			if p.distance_squared_to(other) < 52.0 ** 2:
				blocked = true
				break
		if blocked:
			continue
		var depth := smoothstep(15.0, turf_map.rim.inner_radius, p.length())
		ponds.add_spring(p, step, PondField.Spring.roll(rng, depth))
		selected.append(p)


func _collect_lantern_landmarks() -> Array[Dictionary]:
	var landmarks: Array[Dictionary] = []
	for basin in ponds.basins:
		if not basin.spring_effects.is_empty():
			var p := basin.center
			landmarks.append({"kind": "spring", "priority": 1, "pos2d": p,
				"pos3d": Vector3(p.x, WATER_LEVEL, p.y), "claimed": false})
	for pp in _portal_positions:
		var p2 := Vector2(pp.x, pp.z)
		# Skip doorway anchor portal right outside camp so starter lanterns grow outward.
		if p2.length() < 28.0:
			continue
		landmarks.append({
			"kind": "portal",
			"priority": 3,
			"pos2d": p2,
			"pos3d": pp,
			"claimed": false,
		})
	for site in courtyards:
		var front_2d: Vector2 = site.frame * AncientCourtyard.FRONT
		var target_2d := front_2d if front_2d.length() < site.origin.length() else site.origin
		var target_3d := Vector3(target_2d.x, sample_height(target_2d.x, target_2d.y), target_2d.y)
		landmarks.append({
			"kind": "courtyard",
			"priority": 2,
			"pos2d": target_2d,
			"pos3d": target_3d,
			"claimed": false,
		})
	for plan in small_ruin_sites:
		var p2: Vector2 = plan.origin
		landmarks.append({
			"kind": "small_ruin",
			"priority": 1,
			"pos2d": p2,
			"pos3d": Vector3(p2.x, sample_height(p2.x, p2.y), p2.y),
			"claimed": false,
		})
	return landmarks


func _lantern_bucket_of(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / LANTERN_BUCKET_SIZE), floori(p.y / LANTERN_BUCKET_SIZE))


func _register_lantern_node_bucket(node_id: int, p: Vector2) -> void:
	var key := _lantern_bucket_of(p)
	if not _lantern_node_buckets.has(key):
		_lantern_node_buckets[key] = []
	_lantern_node_buckets[key].append(node_id)


func _register_lantern_edge_bucket(edge_idx: int, a: Vector2, b: Vector2) -> void:
	var min_bx := floori(minf(a.x, b.x) / LANTERN_BUCKET_SIZE)
	var max_bx := floori(maxf(a.x, b.x) / LANTERN_BUCKET_SIZE)
	var min_bz := floori(minf(a.y, b.y) / LANTERN_BUCKET_SIZE)
	var max_bz := floori(maxf(a.y, b.y) / LANTERN_BUCKET_SIZE)
	for bx in range(min_bx, max_bx + 1):
		for bz in range(min_bz, max_bz + 1):
			var key := Vector2i(bx, bz)
			if not _lantern_edge_buckets.has(key):
				_lantern_edge_buckets[key] = []
			_lantern_edge_buckets[key].append(edge_idx)


func _has_lantern_node_within(p: Vector2, min_dist: float, exclude_node_id: int = -1) -> bool:
	if lantern_graph_nodes.is_empty():
		return false
	var min_sq := min_dist * min_dist
	var min_bx := floori((p.x - min_dist) / LANTERN_BUCKET_SIZE)
	var max_bx := floori((p.x + min_dist) / LANTERN_BUCKET_SIZE)
	var min_bz := floori((p.y - min_dist) / LANTERN_BUCKET_SIZE)
	var max_bz := floori((p.y + min_dist) / LANTERN_BUCKET_SIZE)
	for bx in range(min_bx, max_bx + 1):
		for bz in range(min_bz, max_bz + 1):
			var bucket: Array = _lantern_node_buckets.get(Vector2i(bx, bz), [])
			for node_id in bucket:
				var nid := int(node_id)
				if nid == exclude_node_id:
					continue
				var ep: Vector2 = lantern_graph_nodes[nid]["pos2d"]
				if ep.distance_squared_to(p) < min_sq:
					return true
	return false


func _add_lantern_node(p2: Vector2, depth: int, parent_id: int, branch_angle: float) -> int:
	var node_id := lantern_graph_nodes.size()
	var pos3d := Vector3(p2.x, sample_height(p2.x, p2.y), p2.y)
	lantern_graph_nodes.append({
		"id": node_id,
		"pos": pos3d,
		"pos2d": p2,
		"depth": depth,
		"parent_id": parent_id,
		"children": [],
		"child_targets": [],
		"variant": "normal",
		"terminal_landmark": "",
		"branch_angle": branch_angle,
	})
	_register_lantern_node_bucket(node_id, p2)
	if parent_id >= 0:
		var parent_node: Dictionary = lantern_graph_nodes[parent_id]
		var parent_p2: Vector2 = parent_node["pos2d"]
		var parent_p3: Vector3 = parent_node["pos"]
		parent_node["children"].append(node_id)
		parent_node["child_targets"].append(pos3d)
		var edge_idx := lantern_graph_edges.size()
		lantern_graph_edges.append({
			"from_id": parent_id,
			"to_id": node_id,
			"from": parent_p2,
			"to": p2,
			"from_3d": parent_p3,
			"to_3d": pos3d,
			"depth": depth,
			"length": parent_p2.distance_to(p2),
			"is_landmark_link": false,
		})
		_register_lantern_edge_bucket(edge_idx, parent_p2, p2)
	return node_id


func _attach_lantern_landmark_link(node_id: int, lm: Dictionary) -> void:
	var node: Dictionary = lantern_graph_nodes[node_id]
	var lm_pos3: Vector3 = lm["pos3d"]
	var lm_pos2: Vector2 = lm["pos2d"]
	var p2: Vector2 = node["pos2d"]
	var p3: Vector3 = node["pos"]
	lm["claimed"] = true
	node["child_targets"].append(lm_pos3)
	if str(node["terminal_landmark"]).is_empty():
		node["terminal_landmark"] = str(lm["kind"])
	lantern_graph_edges.append({
		"from_id": node_id,
		"to_id": -1,
		"from": p2,
		"to": lm_pos2,
		"from_3d": p3,
		"to_3d": lm_pos3,
		"depth": int(node["depth"]) + 1,
		"length": p2.distance_to(lm_pos2),
		"is_landmark_link": true,
	})


func _is_valid_lantern_spot(p: Vector2, max_r: float, landmarks: Array[Dictionary], parent_pos: Vector2 = Vector2.INF, min_spacing: float = LANTERN_MIN_SPACING) -> bool:
	var dist_origin := p.length()
	if dist_origin < 14.5 or dist_origin > max_r:
		return false
	if water_depth(p.x, p.y) > 0.0 or ponds.fraction_at(p.x, p.y) < 1.18:
		return false
	if is_under_ruin_or_chest(p):
		return false
	for site in courtyards:
		if site.contains(p, 3.0) or site.overlaps_masonry(p, 2.5):
			return false
	if not _can_place(p.x, p.y, 1.8):
		return false
	# Keep a clean setback from portals and small ruin centers so lanterns stand at their threshold.
	for pp in _portal_positions:
		if p.distance_squared_to(Vector2(pp.x, pp.z)) < 8.0 * 8.0:
			return false
	for lm in landmarks:
		var lm_p: Vector2 = lm["pos2d"]
		var min_lm_dist := 9.0 if str(lm["kind"]) == "small_ruin" else 8.0
		if p.distance_squared_to(lm_p) < min_lm_dist * min_lm_dist:
			return false
	if _has_lantern_node_within(p, min_spacing):
		return false
	# Avoid edges that cut directly across deep water or courtyard walls.
	if parent_pos.is_finite():
		for step in range(1, 4):
			var mid := parent_pos.lerp(p, float(step) * 0.25)
			if water_depth(mid.x, mid.y) > 0.35:
				return false
			for site in courtyards:
				if site.overlaps_masonry(mid, 1.0):
					return false
	return true


func _find_nearest_lantern_landmark(p: Vector2, landmarks: Array[Dictionary], max_dist: float, prefer_unclaimed: bool) -> int:
	var best_idx := -1
	var best_score := INF
	var max_sq := max_dist * max_dist
	for i in range(landmarks.size()):
		var lm: Dictionary = landmarks[i]
		if prefer_unclaimed and bool(lm["claimed"]):
			continue
		var lp: Vector2 = lm["pos2d"]
		var dsq := p.distance_squared_to(lp)
		if dsq > max_sq or dsq < 8.0 * 8.0:
			continue
		var dist := sqrt(dsq)
		# Prefer higher-priority landmarks (portal > courtyard > small_ruin) when distances are comparable.
		var prio_bonus := float(int(lm["priority"])) * 7.5
		var score := dist - prio_bonus
		if score < best_score:
			best_score = score
			best_idx = i
	return best_idx


func _assign_lantern_variants(rng: RandomNumberGenerator) -> void:
	if lantern_graph_nodes.is_empty():
		return
	var variant_pool := ["swift", "vital", "cache"]
	var variant_cursor := rng.randi_range(0, variant_pool.size() - 1)
	var inner_variant_count := 0
	var inner_candidates: Array[int] = []
	for i in range(lantern_graph_nodes.size()):
		var node: Dictionary = lantern_graph_nodes[i]
		var depth := int(node["depth"])
		if depth == 0 or depth == 1:
			inner_candidates.append(i)
		if rng.randf() < 0.20:
			var v: String = variant_pool[variant_cursor % variant_pool.size()]
			variant_cursor += 1
			node["variant"] = v
			if depth == 0 or depth == 1:
				inner_variant_count += 1
		else:
			node["variant"] = "normal"
	# Guarantee at least 1 variant lantern in the opening ring (depth 0 or 1).
	if inner_variant_count == 0 and not inner_candidates.is_empty():
		var depth1_candidates: Array[int] = []
		for idx in inner_candidates:
			if int(lantern_graph_nodes[idx]["depth"]) == 1:
				depth1_candidates.append(idx)
		var pick_pool := depth1_candidates if not depth1_candidates.is_empty() else inner_candidates
		var chosen_idx: int = pick_pool[rng.randi_range(0, pick_pool.size() - 1)]
		lantern_graph_nodes[chosen_idx]["variant"] = variant_pool[variant_cursor % variant_pool.size()]


func _fill_lantern_graph_holes(max_r: float, max_nodes: int, max_depth: int, landmarks: Array[Dictionary]) -> void:
	if lantern_graph_nodes.is_empty() or lantern_graph_nodes.size() >= max_nodes:
		return
	var hole_max_r := maxf(LANTERN_START_MAX_DIST + 8.0, turf_map.rim.inner_radius - 16.0)
	if hole_max_r <= LANTERN_START_MIN_DIST + 2.0:
		return

	# Scan walkable land on a ~34m grid plus a perimeter ring near the rim (avoiding camp, water, ruins, courtyards, and outer 16m rim).
	var land_cells: Array[Vector2] = []
	var cell_min_sq := PackedFloat32Array()
	var cell_blocked: Array[bool] = []
	var step := LANTERN_HOLE_GRID_STEP
	var half_span := ceilf(hole_max_r / step) * step
	var sample_points: Array[Vector2] = []
	var gz := -half_span
	while gz <= half_span:
		var gx := -half_span
		while gx <= half_span:
			sample_points.append(Vector2(gx, gz))
			gx += step
		gz += step
	var rim_ring_r := hole_max_r - 2.0
	var rim_ring_count := maxi(16, ceili(TAU * rim_ring_r / step))
	for k in range(rim_ring_count):
		var ang := TAU * float(k) / float(rim_ring_count)
		sample_points.append(Vector2(cos(ang) * rim_ring_r, sin(ang) * rim_ring_r))

	for p: Vector2 in sample_points:
		var r := p.length()
		if r >= 16.0 and r <= hole_max_r:
			if water_depth(p.x, p.y) <= 0.0 and ponds.fraction_at(p.x, p.y) >= 1.18 and not is_under_ruin_or_chest(p):
				var in_court := false
				for site in courtyards:
					if site.contains(p, 3.0) or site.overlaps_masonry(p, 2.5):
						in_court = true
						break
				if not in_court:
					var best_sq := INF
					for node: Dictionary in lantern_graph_nodes:
						var dsq := p.distance_squared_to(node["pos2d"] as Vector2)
						if dsq < best_sq:
							best_sq = dsq
					land_cells.append(p)
					cell_min_sq.append(best_sq)
					cell_blocked.append(false)

	if land_cells.is_empty():
		return

	var trigger_sq := LANTERN_HOLE_TRIGGER_DIST * LANTERN_HOLE_TRIGGER_DIST
	var angle_offsets: Array[float] = [0.0, 0.22, -0.22, 0.44, -0.44, 0.68, -0.68]
	var max_iters := maxi(0, max_nodes - lantern_graph_nodes.size()) * 2 + land_cells.size()
	var iter := 0

	while lantern_graph_nodes.size() < max_nodes and iter < max_iters:
		iter += 1
		# Pick the uncovered land cell (> 44m) closest to the existing tree so branches march outward cleanly.
		var target_idx := -1
		var target_dist_sq := INF
		for i in range(land_cells.size()):
			if cell_blocked[i]:
				continue
			var dsq := cell_min_sq[i]
			if dsq > trigger_sq and dsq < target_dist_sq:
				target_dist_sq = dsq
				target_idx = i
		if target_idx < 0:
			break

		var hole_pos := land_cells[target_idx]
		# Collect up to 6 nearest existing nodes with depth < max_depth as candidate parents.
		var candidates: Array[Dictionary] = []
		for i in range(lantern_graph_nodes.size()):
			var node: Dictionary = lantern_graph_nodes[i]
			if int(node["depth"]) >= max_depth:
				continue
			var np: Vector2 = node["pos2d"]
			var dsq := np.distance_squared_to(hole_pos)
			if dsq > 140.0 * 140.0:
				continue
			candidates.append({"id": i, "dsq": dsq})
		candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["dsq"]) < float(b["dsq"]))

		var placed := false
		var max_parents := mini(6, candidates.size())
		for p_i in range(max_parents):
			var parent_id := int(candidates[p_i]["id"])
			var parent_node: Dictionary = lantern_graph_nodes[parent_id]
			var p2: Vector2 = parent_node["pos2d"]
			var to_hole := hole_pos - p2
			var dist := to_hole.length()
			if dist < LANTERN_HOLE_EDGE_MIN_LEN:
				continue
			var base_ang := to_hole.angle()
			var step_lengths: Array[float] = []
			if dist <= LANTERN_HOLE_EDGE_MAX_LEN:
				step_lengths = [dist, clampf(dist, 30.0, 40.0), 34.0, 29.0]
			else:
				step_lengths = [38.0, 34.0, 42.0, 30.0]

			for seg_len in step_lengths:
				for off in angle_offsets:
					var ang := base_ang + off
					var cand := p2 + Vector2.from_angle(ang) * seg_len
					if not _is_valid_lantern_spot(cand, max_r, landmarks, p2, LANTERN_MIN_SPACING):
						continue
					var child_id := _add_lantern_node(cand, int(parent_node["depth"]) + 1, parent_id, ang)
					# Attach an unclaimed nearby landmark as a side branch without stopping expansion.
					var close_lm_idx := _find_nearest_lantern_landmark(cand, landmarks, LANTERN_LANDMARK_BRANCH_DIST, true)
					if close_lm_idx >= 0:
						_attach_lantern_landmark_link(child_id, landmarks[close_lm_idx])
					for c_i in range(land_cells.size()):
						var ndsq := land_cells[c_i].distance_squared_to(cand)
						if ndsq < cell_min_sq[c_i]:
							cell_min_sq[c_i] = ndsq
					placed = true
					break
				if placed:
					break
			if placed:
				break

		if not placed:
			cell_blocked[target_idx] = true


func _island_lantern_spot(island: PondField.Island, max_r: float, landmarks: Array[Dictionary]) -> Vector2:
	# Only the endpoints of a sea crossing need to be walkable. Try inland
	# rings when a portal, ruin or steep slope occupies the island center.
	if _is_valid_lantern_spot(island.center, max_r, landmarks):
		return island.center
	for fraction: float in [0.4, 0.65, 0.8]:
		for step in 12:
			var p := island.point(TAU * step / 12.0, fraction)
			if _is_valid_lantern_spot(p, max_r, landmarks):
				return p
	return Vector2.INF


func _grow_island_lantern_branches(max_r: float, landmarks: Array[Dictionary]) -> void:
	if lantern_graph_nodes.is_empty():
		return
	var islands := ponds.islands.filter(func(island: PondField.Island) -> bool: return island.kind != "start")
	# Give every starter an outward route before nearer stepping stones can
	# claim all the islands in its sector.
	for root_id in lantern_graph_nodes.size():
		var origin: Vector2 = lantern_graph_nodes[root_id]["pos2d"]
		var ahead := origin + origin.normalized() * LANTERN_EDGE_MAX_LEN
		islands.sort_custom(func(a: PondField.Island, b: PondField.Island) -> bool:
			return a.center.distance_squared_to(ahead) < b.center.distance_squared_to(ahead))
		for i in islands.size():
			var p := _island_lantern_spot(islands[i], max_r, landmarks)
			if p.is_finite():
				_add_lantern_node(p, 1, root_id, (p - origin).angle())
				islands.remove_at(i)
				break

	# Connect the remaining islands from the inside out, limiting each fork
	# to three child streams. The last node is always an available parent.
	islands.sort_custom(func(a: PondField.Island, b: PondField.Island) -> bool:
		return a.center.length_squared() < b.center.length_squared())
	for island: PondField.Island in islands:
		var p := _island_lantern_spot(island, max_r, landmarks)
		if not p.is_finite():
			continue
		var nearest_sq := INF
		var parent: Dictionary
		for node in lantern_graph_nodes:
			if node["children"].size() >= 3:
				continue
			var dsq := p.distance_squared_to(node["pos2d"])
			if dsq < nearest_sq:
				nearest_sq = dsq
				parent = node
		var heading := (p - (parent["pos2d"] as Vector2)).angle()
		_add_lantern_node(p, parent["depth"] + 1, parent["id"], heading)


func _plan_lantern_graph() -> void:
	lantern_graph_nodes.clear()
	lantern_graph_edges.clear()
	_lantern_hook_primaries.clear()
	_lantern_node_buckets.clear()
	_lantern_edge_buckets.clear()
	if world_def == null or turf_map == null or ponds == null:
		return

	var is_arch := world_def.is_archipelago
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ (0x4C414E54 if is_world_a else 0x4C414E55)

	var max_r := maxf(LANTERN_START_MAX_DIST + 8.0, turf_map.rim.inner_radius - 14.0)
	if max_r <= LANTERN_START_MIN_DIST + 2.0:
		return

	var landmarks := _collect_lantern_landmarks()

	# 1. Starter trunk lanterns (depth 0): 6 evenly divided 60-degree sectors at 16..26m outside camp
	# (3 sectors for archipelago). Sector 0 faces +Z (ship doorway) so the player spots a lantern immediately.
	var starter_sectors := 3 if is_arch else 6
	var base_sector_angle := PI * 0.5
	var queue: Array[int] = []
	for s in range(starter_sectors):
		var sector_center := base_sector_angle + TAU * float(s) / float(starter_sectors)
		for attempt in range(42):
			var spread := 0.22 if s == 0 else 0.32
			var min_d := 18.5 if s == 0 else LANTERN_START_MIN_DIST
			var max_d := LANTERN_START_MAX_DIST
			var door_clearance := 14.0
			if attempt >= 18 and attempt < 30:
				spread = 0.42 if s == 0 else 0.52
				min_d = LANTERN_START_MIN_DIST
				max_d = 28.0
			elif attempt >= 30:
				spread = 0.68
				min_d = LANTERN_START_MIN_DIST
				max_d = LANTERN_START_FALLBACK_MAX_DIST
				door_clearance = 11.5
			var ang := sector_center + rng.randf_range(-spread, spread)
			var dist := rng.randf_range(min_d, minf(max_d, max_r))
			var p2 := Vector2(cos(ang) * dist, sin(ang) * dist)
			if s == 0 and p2.distance_to(TurfMap.DOOR_STEP) < door_clearance:
				continue
			if not _is_valid_lantern_spot(p2, max_r, landmarks, Vector2.INF, LANTERN_START_MIN_SPACING):
				continue
			var node_id := _add_lantern_node(p2, 0, -1, p2.angle())
			queue.append(node_id)
			break

	if is_arch:
		_grow_island_lantern_branches(max_r, landmarks)
	else:
		_grow_land_lantern_branches(queue, rng, max_r, landmarks)
	_snap_lantern_landmarks(landmarks)

	# Assign deterministic variants (~80% normal, ~20% swift/vital/cache, >= 1 in opening ring).
	var variant_rng := RandomNumberGenerator.new()
	variant_rng.seed = world_seed ^ 0x4C564152
	_assign_lantern_variants(variant_rng)


func _grow_land_lantern_branches(queue: Array[int], rng: RandomNumberGenerator, max_r: float, landmarks: Array[Dictionary]) -> void:
	var max_nodes := clampi(roundi(_field_area / 2050.0), 32, 180)
	var bfs_max_nodes := clampi(roundi(float(max_nodes) * 0.72), 24, max_nodes)
	var max_depth := clampi(ceili(max_r / 28.0), 4, 12)

	# 2. Outward tree-fork expansion (BFS): branching increases with depth & radius.
	var q_head := 0
	while q_head < queue.size() and lantern_graph_nodes.size() < bfs_max_nodes:
		var parent_id := queue[q_head]
		q_head += 1
		var parent_node: Dictionary = lantern_graph_nodes[parent_id]
		var depth := int(parent_node["depth"])
		if depth >= max_depth:
			continue
		var p2: Vector2 = parent_node["pos2d"]
		var p_dist := p2.length()

		# Attach a nearby unclaimed landmark (<= 50m) as a side branch WITHOUT halting further tree growth.
		if depth >= 1:
			var close_lm_idx := _find_nearest_lantern_landmark(p2, landmarks, LANTERN_LANDMARK_BRANCH_DIST, true)
			if close_lm_idx >= 0:
				_attach_lantern_landmark_link(parent_id, landmarks[close_lm_idx])

		var r_norm := clampf(p_dist / maxf(1.0, max_r), 0.0, 1.0)
		var desired_branches := 1
		var roll := rng.randf()
		if depth == 0:
			desired_branches = 1
		elif depth == 1:
			desired_branches = 2
		elif depth == 2:
			desired_branches = 2 if roll < 0.75 else 1
		else:
			if r_norm >= 0.55 and roll < 0.35:
				desired_branches = 3
			elif roll < 0.85:
				desired_branches = 2
			else:
				desired_branches = 1

		# Outward heading blended with parent's growth angle so branches fan outward smoothly.
		var radial_angle := p2.angle()
		var parent_heading := float(parent_node["branch_angle"])
		var base_heading := lerp_angle(parent_heading, radial_angle, 0.45)

		var angle_offsets: Array[float] = []
		if desired_branches == 1:
			angle_offsets = [rng.randf_range(-0.30, 0.30)]
		elif desired_branches == 2:
			angle_offsets = [rng.randf_range(-0.62, -0.34), rng.randf_range(0.34, 0.62)]
		else:
			angle_offsets = [rng.randf_range(-0.82, -0.52), rng.randf_range(-0.16, 0.16), rng.randf_range(0.52, 0.82)]

		for raw_off in angle_offsets:
			if lantern_graph_nodes.size() >= bfs_max_nodes:
				break
			var target_heading := base_heading + raw_off
			# Gently steer toward a nearby unclaimed landmark ahead within 30..80m.
			var ahead_lm := _find_nearest_lantern_landmark(p2 + Vector2.from_angle(target_heading) * 40.0, landmarks, 45.0, true)
			if ahead_lm >= 0:
				var lm_dir := ((landmarks[ahead_lm]["pos2d"] as Vector2) - p2).angle()
				if absf(angle_difference(target_heading, lm_dir)) <= 0.55:
					target_heading = lerp_angle(target_heading, lm_dir, 0.40)

			for attempt in range(18):
				var jitter := 0.0 if attempt == 0 else rng.randf_range(-0.30, 0.30)
				var ang := target_heading + jitter
				var seg_len := rng.randf_range(LANTERN_EDGE_MIN_LEN, LANTERN_EDGE_MAX_LEN)
				var cand := p2 + Vector2.from_angle(ang) * seg_len
				# Ensure outward progression in inner rings; allow tangential wrapping in outer rings.
				if depth < 4 and cand.length() < p_dist + 8.0:
					continue
				if depth >= 4 and cand.length() < p_dist - 12.0:
					continue
				var branch_sep := LANTERN_BFS_BRANCH_SPACING if attempt < 11 else 36.0
				if _has_lantern_node_within(cand, branch_sep, parent_id):
					continue
				if not _is_valid_lantern_spot(cand, max_r, landmarks, p2, LANTERN_MIN_SPACING):
					continue
				var child_id := _add_lantern_node(cand, depth + 1, parent_id, ang)
				queue.append(child_id)
				break

	# 3. Hole-detection branch-fill pass: eliminate large uncovered land gaps while preserving a single tree.
	_fill_lantern_graph_holes(max_r, max_nodes, max_depth, landmarks)


func _snap_lantern_landmarks(landmarks: Array[Dictionary]) -> void:
	# 4. Terminal convergence pass: point leaf lanterns toward nearby portals/courtyards/small ruins (<= 55m).
	var leaf_before_snap := 0
	for node: Dictionary in lantern_graph_nodes:
		if (node["child_targets"] as Array).is_empty():
			leaf_before_snap += 1

	var leaf_snapped_unclaimed := 0
	var leaf_snapped_total := 0

	# 4a. Prioritize snapping leaf lanterns to unclaimed real landmarks within 55m (best leaf-landmark pair first).
	var snap_pairs: Array[Dictionary] = []
	var snap_max_sq := LANTERN_LANDMARK_SNAP_DIST * LANTERN_LANDMARK_SNAP_DIST
	for i in range(lantern_graph_nodes.size()):
		var node: Dictionary = lantern_graph_nodes[i]
		if not (node["child_targets"] as Array).is_empty():
			continue
		var p2: Vector2 = node["pos2d"]
		for lm_idx in range(landmarks.size()):
			var lm: Dictionary = landmarks[lm_idx]
			if bool(lm["claimed"]):
				continue
			var dsq := p2.distance_squared_to(lm["pos2d"] as Vector2)
			if dsq > snap_max_sq or dsq < 8.0 * 8.0:
				continue
			var score := sqrt(dsq) - float(int(lm["priority"])) * 7.5
			snap_pairs.append({"node_id": i, "lm_idx": lm_idx, "score": score})
	snap_pairs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["score"]) < float(b["score"]))
	for pair: Dictionary in snap_pairs:
		var nid := int(pair["node_id"])
		var lmi := int(pair["lm_idx"])
		if not (lantern_graph_nodes[nid]["child_targets"] as Array).is_empty():
			continue
		if bool(landmarks[lmi]["claimed"]):
			continue
		_attach_lantern_landmark_link(nid, landmarks[lmi])
		leaf_snapped_unclaimed += 1
		leaf_snapped_total += 1

	# 4b. Fallback: remaining leaf lanterns right next to an already-claimed landmark (<= 55m) still converge to it.
	for i in range(lantern_graph_nodes.size()):
		var node: Dictionary = lantern_graph_nodes[i]
		if not (node["child_targets"] as Array).is_empty():
			continue
		var p2: Vector2 = node["pos2d"]
		var lm_idx := _find_nearest_lantern_landmark(p2, landmarks, LANTERN_LANDMARK_SNAP_DIST, false)
		if lm_idx >= 0:
			_attach_lantern_landmark_link(int(node["id"]), landmarks[lm_idx])
			leaf_snapped_total += 1

	# 4c. Also attach any still-unclaimed landmark to its nearest lantern within 55m.
	for lm: Dictionary in landmarks:
		if bool(lm["claimed"]):
			continue
		var lm_pos2: Vector2 = lm["pos2d"]
		var best_node_id := -1
		var best_dsq := LANTERN_LANDMARK_SNAP_DIST * LANTERN_LANDMARK_SNAP_DIST
		for i in range(lantern_graph_nodes.size()):
			var node: Dictionary = lantern_graph_nodes[i]
			if int(node["depth"]) < 1:
				continue
			var dsq := (node["pos2d"] as Vector2).distance_squared_to(lm_pos2)
			if dsq < best_dsq and dsq >= 8.0 * 8.0:
				best_dsq = dsq
				best_node_id = i
		if best_node_id >= 0:
			_attach_lantern_landmark_link(best_node_id, lm)

	var leaf_remaining := 0
	for node: Dictionary in lantern_graph_nodes:
		if (node["child_targets"] as Array).is_empty():
			leaf_remaining += 1
	stats["lantern_leaf_before_snap"] = leaf_before_snap
	stats["lantern_leaf_snapped_unclaimed"] = leaf_snapped_unclaimed
	stats["lantern_leaf_snapped_landmarks"] = leaf_snapped_total
	stats["lantern_leaf_remaining"] = leaf_remaining


func _reserve_lanterns() -> void:
	for node: Dictionary in lantern_graph_nodes:
		var p2: Vector2 = node["pos2d"]
		_record_placed(p2.x, p2.y, LANTERN_BODY_CLEARANCE)

func _spawn_waystone_lanterns(parent: Node3D, reserve := true) -> int:
	if lantern_graph_nodes.is_empty():
		return 0
	# Always reserve lantern footprints even if the script is not yet present on disk.
	if reserve:
		_reserve_lanterns()
	if not ResourceLoader.exists(WAYSTONE_LANTERN_SCRIPT_PATH):
		push_warning("WaystoneLantern script not found at %s; skipped instantiation (%d planned nodes)." % [WAYSTONE_LANTERN_SCRIPT_PATH, lantern_graph_nodes.size()])
		return 0
	var lantern_script := load(WAYSTONE_LANTERN_SCRIPT_PATH) as Script
	if lantern_script == null or not lantern_script.can_instantiate():
		return 0
	var ground_tint := _grass_gradient.sample(0.45)
	var spawned := 0
	for node: Dictionary in lantern_graph_nodes:
		var lantern := lantern_script.new() as Node3D
		if lantern == null:
			continue
		var node_id := int(node["id"])
		var depth := int(node["depth"])
		var variant := str(node.get("variant", "normal"))
		var pos3d: Vector3 = node["pos"]
		var targets: Array[Vector3] = []
		for t in node["child_targets"]:
			targets.append(t as Vector3)
		lantern.name = "WaystoneLantern_%d" % node_id
		lantern.position = pos3d
		lantern.call("setup_lantern", targets, variant, ground_tint, node_id, depth)
		parent.add_child(lantern)
		spawned += 1
	return spawned


func _distance_to_segment_sq(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var len_sq := ab.length_squared()
	if len_sq <= 0.0001:
		return p.distance_squared_to(a)
	var t := clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)
	var proj := a + ab * t
	return p.distance_squared_to(proj)


func _distance_to_lantern_edges(p: Vector2, max_query_dist: float = 24.0) -> float:
	if lantern_graph_edges.is_empty():
		return INF
	var best_sq := INF
	if is_finite(max_query_dist) and not _lantern_edge_buckets.is_empty():
		var max_sq := max_query_dist * max_query_dist
		var min_bx := floori((p.x - max_query_dist) / LANTERN_BUCKET_SIZE)
		var max_bx := floori((p.x + max_query_dist) / LANTERN_BUCKET_SIZE)
		var min_bz := floori((p.y - max_query_dist) / LANTERN_BUCKET_SIZE)
		var max_bz := floori((p.y + max_query_dist) / LANTERN_BUCKET_SIZE)
		for bx in range(min_bx, max_bx + 1):
			for bz in range(min_bz, max_bz + 1):
				var bucket: Array = _lantern_edge_buckets.get(Vector2i(bx, bz), [])
				for edge_idx in bucket:
					var edge: Dictionary = lantern_graph_edges[int(edge_idx)]
					var a: Vector2 = edge["from"]
					var b: Vector2 = edge["to"]
					if p.x < minf(a.x, b.x) - max_query_dist or p.x > maxf(a.x, b.x) + max_query_dist:
						continue
					if p.y < minf(a.y, b.y) - max_query_dist or p.y > maxf(a.y, b.y) + max_query_dist:
						continue
					var dsq := _distance_to_segment_sq(p, a, b)
					if dsq < best_sq and dsq <= max_sq:
						best_sq = dsq
		return sqrt(best_sq) if best_sq < INF else INF

	for edge: Dictionary in lantern_graph_edges:
		if bool(edge.get("is_landmark_link", false)):
			continue
		var dsq := _distance_to_segment_sq(p, edge["from"], edge["to"])
		if dsq < best_sq:
			best_sq = dsq
	return sqrt(best_sq) if best_sq < INF else INF


func _is_in_lantern_core_band(x: float, z: float, half_width: float = LANTERN_CORE_BAND_HALF_WIDTH) -> bool:
	if lantern_graph_edges.is_empty() and lantern_graph_nodes.is_empty():
		return false
	var p := Vector2(x, z)
	var hw_sq := half_width * half_width
	if not _lantern_edge_buckets.is_empty():
		var min_bx := floori((x - half_width) / LANTERN_BUCKET_SIZE)
		var max_bx := floori((x + half_width) / LANTERN_BUCKET_SIZE)
		var min_bz := floori((z - half_width) / LANTERN_BUCKET_SIZE)
		var max_bz := floori((z + half_width) / LANTERN_BUCKET_SIZE)
		for bx in range(min_bx, max_bx + 1):
			for bz in range(min_bz, max_bz + 1):
				var bucket: Array = _lantern_edge_buckets.get(Vector2i(bx, bz), [])
				for edge_idx in bucket:
					var edge: Dictionary = lantern_graph_edges[int(edge_idx)]
					var a: Vector2 = edge["from"]
					var b: Vector2 = edge["to"]
					if x < minf(a.x, b.x) - half_width or x > maxf(a.x, b.x) + half_width:
						continue
					if z < minf(a.y, b.y) - half_width or z > maxf(a.y, b.y) + half_width:
						continue
					if _distance_to_segment_sq(p, a, b) <= hw_sq:
						return true
	if _has_lantern_node_within(p, LANTERN_BODY_CLEARANCE):
		return true
	return false


func _pick_archipelago_resource(secondary: bool, rng: RandomNumberGenerator) -> String:
	var roll := rng.randf()
	if secondary:
		if roll < 0.42:
			return "mat_crystal"
		if roll < 0.70:
			return "mat_parts"
		if roll < 0.85:
			return ResourceNode.EXTENSION_LEAF
		return ResourceNode.ADHESIVE_FRUIT
	if roll < 0.55:
		return "mat_crystal"
	if roll < 0.80:
		return "mat_parts"
	return ResourceNode.EXTENSION_LEAF


func _spawn_lantern_hook_chest(parent: Node3D, chest_name: String, pos2d: Vector2, face_target: Vector2, existing_chests: Array[Vector2], min_chest_dist: float) -> bool:
	var min_sq := min_chest_dist * min_chest_dist
	for prev in existing_chests:
		if prev.distance_squared_to(pos2d) < min_sq:
			return false
	if water_depth(pos2d.x, pos2d.y) > 0.0 or is_under_ruin_or_chest(pos2d):
		return false
	if not _can_place(pos2d.x, pos2d.y, 1.8):
		return false
	var grass := _grass_gradient
	if terrain_material != null:
		var ramp := terrain_material.get_shader_parameter("grass_color_ramp") as GradientTexture1D
		if ramp != null and ramp.gradient != null:
			grass = ramp.gradient
	var theme_id := "archipelago" if (world_def != null and world_def.is_archipelago) or not is_world_a else "fungal_forest"
	var chest := TreasureChestScene.instantiate() as TreasureChest
	if chest == null:
		return false
	chest.name = chest_name
	chest.is_starter_chest = false
	chest.ground_tint = grass.sample(0.5)
	chest.set_world_theme(theme_id)
	chest.rotation.y = atan2(face_target.x - pos2d.x, face_target.y - pos2d.y)
	chest.position = Vector3(pos2d.x, sample_height(pos2d.x, pos2d.y), pos2d.y)
	parent.add_child(chest)
	_record_placed(pos2d.x, pos2d.y, 1.45)
	_poi_floor_rects.append({"inv": Transform2D(-chest.rotation.y, pos2d).affine_inverse(), "rect": CHEST_FLOOR})
	existing_chests.append(pos2d)
	return true


func _dry_approach(a: Vector2, b: Vector2) -> bool:
	for i in range(1, 6):
		var p := a.lerp(b, float(i) / 6.0)
		if water_depth(p.x, p.y) > 0.0 or is_under_ruin_or_chest(p):
			return false
	return true


func _route_material(biome: int, depth: float, detour: bool, rng: RandomNumberGenerator) -> String:
	var local_crop := ""
	if biome == BiomeId.HAZARD_BOG:
		local_crop = ResourceNode.ADHESIVE_FRUIT
	elif biome == BiomeId.THICKET:
		local_crop = ResourceNode.EXTENSION_LEAF
	return ExplorationCatalog.choose(depth, detour, local_crop, rng)


func _place_route_sites(field: RouteCoverage, res_grp: Node3D, props_grp: Node3D,
		placed_chests: Array[Vector2], res_idx: int, budget: int, chest_limit: int) -> int:
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0x524F4144
	var loot := RandomNumberGenerator.new()
	loot.seed = world_seed ^ 0x53555050
	# Bounded even when every edge is obstructed. Retry both sides independently.
	for _trial in budget * 5:
		if _lantern_hook_primaries.size() >= budget:
			break
		var anchor := field.next_anchor()
		if anchor.is_empty():
			break
		var edge := lantern_graph_edges[anchor.edge_idx]
		var a: Vector2 = edge.from
		var b: Vector2 = edge.to
		var direction := a.direction_to(b)
		for attempt in 6:
			var side := direction.orthogonal() * (-1.0 if rng.randf() < 0.5 else 1.0)
			var spine := Geometry2D.get_closest_point_to_segment(
				anchor.point + direction * rng.randf_range(-4.0, 4.0), a, b)
			var p := spine + side * lerpf(LANTERN_CORE_BAND_HALF_WIDTH, 14.5, pow(rng.randf(), 1.45))
			if p.length() < 12.0 or p.length() > turf_map.rim.inner_radius - 6.0:
				continue
			if _is_in_lantern_core_band(p.x, p.y) or not _can_place(p.x, p.y, 1.8):
				continue
			if water_depth(p.x, p.y) > 0.0 or is_under_ruin_or_chest(p) or not _dry_approach(spine, p):
				continue

			var path_m: float = anchor.path + (spine - Vector2(anchor.point)).dot(direction) + spine.distance_to(p)
			var depth := field.depth(p, path_m)
			var chest := false
			if placed_chests.size() < chest_limit and loot.randf() < 0.16:
				var title := "LanternRoadChest_%d" % (placed_chests.size() + 1)
				chest = _spawn_lantern_hook_chest(props_grp, title, p, spine, placed_chests, 34.0)
			if chest:
				field.cover(p)
			else:
				var kind := _route_material(sample_biome(p.x, p.y), depth, false, loot)
				# The first member occupies the checked location. A vein gets an
				# optional second member, subject to the same physical constraints.
				for member in (2 if loot.randf() < 0.54 else 1):
					var q := p
					if member > 0:
						q += Vector2.from_angle(loot.randf() * TAU) * loot.randf_range(2.85, 4.3)
						if not _can_place(q.x, q.y, 1.45) or _is_in_lantern_core_band(q.x, q.y):
							continue
						if is_under_ruin_or_chest(q) or water_depth(q.x, q.y) > 0.0:
							continue
					res_idx += 1
					_spawn_resource_node(res_grp, "lantern_hook_%s_%d" % [kind, res_idx], kind,
						loot.randi_range(3, 5), Vector3(q.x, sample_height(q.x, q.y), q.y), _random_pull_dir(loot), loot)
					_record_placed(q.x, q.y, 1.35)
					if ExplorationCatalog.is_site(kind):
						field.cover(q)
			_lantern_hook_primaries.append({"pos": p, "side_dir": side, "edge_idx": anchor.edge_idx,
				"kind": "chest" if chest else "resource", "path": path_m})
			break
	return res_idx


func _populate_lantern_corridor_hooks(res_grp: Node3D, props_grp: Node3D, res_idx: int) -> int:
	stats["lantern_primary_hooks"] = 0
	stats["lantern_secondary_hooks"] = 0
	if lantern_graph_edges.is_empty() or world_def == null or world_def.resource_richness <= 0.0:
		return res_idx

	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0x4C484F4B
	var secondary_count := 0
	var placed_chests: Array[Vector2] = []
	var max_primary_chests := 7 if is_world_a else 3
	var max_secondary_chests := 5 if is_world_a else 2
	var max_primary_hooks := 68 if is_world_a else 18
	var max_secondary_hooks := 36 if is_world_a else 10
	var secondary_chests := 0

	# Skip very short landmark links before allocating the shared site budget.
	var eligible_edges: Array[int] = []
	for edge_idx in range(lantern_graph_edges.size()):
		var edge: Dictionary = lantern_graph_edges[edge_idx]
		var seg_len := float(edge.get("length", 0.0))
		if bool(edge.get("is_landmark_link", false)) and seg_len < 20.0:
			continue
		if seg_len < 12.0:
			continue
		eligible_edges.append(edge_idx)
	var field: RouteCoverage
	if is_world_a:
		field = RouteCoverage.new(world_seed, turf_map.rim.inner_radius, lantern_graph_nodes,
			lantern_graph_edges, eligible_edges, res_grp, props_grp)
		res_idx = _place_route_sites(field, res_grp, props_grp, placed_chests, res_idx, max_primary_hooks, max_primary_chests)
	else:
		res_idx = _place_archipelago_route_sites(eligible_edges, res_grp, props_grp, placed_chests, res_idx,
			rng, max_primary_hooks, max_primary_chests)

	# Give forest detours their own stream.
	if field != null:
		rng.seed = world_seed ^ 0x44455452
	for p_hook: Dictionary in _lantern_hook_primaries:
		if secondary_count >= max_secondary_hooks:
			break
		if rng.randf() > (0.43 if is_world_a else 0.68):
			continue
		var origin: Vector2 = p_hook["pos"]
		var outward: Vector2 = (p_hook["side_dir"] as Vector2).normalized()
		for _attempt in range(10):
			var arc := 1.32 if is_world_a else 0.52
			var spread := rng.randf_range(-arc, arc)
			var detour_dist := rng.randf_range(10.0, 27.0) if is_world_a else rng.randf_range(LANTERN_DETOUR_BAND_MIN, LANTERN_DETOUR_BAND_MAX)
			var cand := origin + outward.rotated(spread) * detour_dist
			if cand.length() < 16.0 or cand.length() > turf_map.rim.inner_radius - 6.0:
				continue
			if water_depth(cand.x, cand.y) > 0.0 or is_under_ruin_or_chest(cand):
				continue
			var clearance := LANTERN_VISIBLE_BAND_MAX + 2.0
			if is_world_a:
				clearance = rng.randf_range(12.0, 20.0)
				if not _dry_approach(origin, cand):
					continue
			if _distance_to_lantern_edges(cand, LANTERN_VISIBLE_BAND_MAX + 3.0) < clearance:
				continue
			if not _can_place(cand.x, cand.y, 1.8):
				continue

			var spawned_secondary := false
			if secondary_chests < max_secondary_chests and rng.randf() < 0.22:
				if _spawn_lantern_hook_chest(props_grp, "LanternDetourChest_%d" % (secondary_chests + 1), cand, origin, placed_chests, 38.0):
					secondary_chests += 1
					spawned_secondary = true

			if not spawned_secondary:
				var biome := sample_biome(cand.x, cand.y)
				var item_id: String
				if field != null:
					var depth := field.depth(cand, p_hook.path + detour_dist)
					item_id = _route_material(biome, depth, true, rng)
				else:
					item_id = _pick_archipelago_resource(true, rng)
				var cluster_n := rng.randi_range(2, 3)
				var cluster_placed := 0
				for _m in range(cluster_n):
					var ox := cand.x + rng.randf_range(-2.4, 2.4)
					var oz := cand.y + rng.randf_range(-2.4, 2.4)
					if _can_place(ox, oz, 1.45):
						res_idx += 1
						var yld := rng.randi_range(4, 6)
						_spawn_resource_node(res_grp, "lantern_detour_%s_%d" % [item_id, res_idx], item_id, yld, Vector3(ox, sample_height(ox, oz), oz), _random_pull_dir(rng), rng)
						_record_placed(ox, oz, 1.35)
						cluster_placed += 1
				spawned_secondary = cluster_placed > 0

			if spawned_secondary:
				secondary_count += 1
				break

	stats["lantern_primary_hooks"] = _lantern_hook_primaries.size()
	stats["lantern_secondary_hooks"] = secondary_count
	res_idx = _populate_lantern_leaf_terminals(res_grp, props_grp, placed_chests, res_idx)
	if is_world_a:
		res_idx = _populate_off_lantern_pockets(res_grp, props_grp, placed_chests, res_idx, field)
	return res_idx


# Island routes use the archipelago resource table and shorter land corridors.
func _place_archipelago_route_sites(eligible_edges: Array[int], res_grp: Node3D, props_grp: Node3D,
		placed_chests: Array[Vector2], res_idx: int, rng: RandomNumberGenerator,
		max_primary_hooks: int, max_primary_chests: int) -> int:
	var primary_count := 0
	var primary_chests := 0
	for i in range(eligible_edges.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := eligible_edges[i]
		eligible_edges[i] = eligible_edges[j]
		eligible_edges[j] = tmp

	# Primary sites keep the road clear and share a global budget.
	var allow_two_per_edge := eligible_edges.size() < max_primary_hooks
	for edge_idx in eligible_edges:
		if primary_count >= max_primary_hooks:
			break
		var edge: Dictionary = lantern_graph_edges[edge_idx]
		var a: Vector2 = edge["from"]
		var b: Vector2 = edge["to"]
		var seg := b - a
		var seg_len := seg.length()
		if seg_len < 12.0:
			continue
		var dir := seg / seg_len
		var perp := Vector2(-dir.y, dir.x)
		var hooks_for_edge := 2 if (allow_two_per_edge and seg_len >= 34.0 and rng.randf() < 0.50) else 1
		var start_side := -1.0 if rng.randf() < 0.5 else 1.0

		for h_i in range(hooks_for_edge):
			if primary_count >= max_primary_hooks:
				break
			var side := start_side if h_i == 0 else -start_side
			var t_lo := 0.24 if hooks_for_edge == 1 else (0.20 if h_i == 0 else 0.58)
			var t_hi := 0.76 if hooks_for_edge == 1 else (0.46 if h_i == 0 else 0.84)
			for _attempt in range(10):
				var t := rng.randf_range(t_lo, t_hi)
				var lateral := rng.randf_range(LANTERN_VISIBLE_BAND_MIN, LANTERN_VISIBLE_BAND_MAX)
				var spine_pt := a.lerp(b, t)
				var cand := spine_pt + perp * (side * lateral)
				if cand.length() < 12.0 or cand.length() > turf_map.rim.inner_radius - 6.0:
					continue
				if water_depth(cand.x, cand.y) > 0.0 or is_under_ruin_or_chest(cand):
					continue
				if _is_in_lantern_core_band(cand.x, cand.y, LANTERN_CORE_BAND_HALF_WIDTH):
					continue
				if not _can_place(cand.x, cand.y, 1.8):
					continue

				var spawned_primary := false
				var hook_kind := "resource"
				var chest_chance := 0.16
				if primary_chests < max_primary_chests and rng.randf() < chest_chance:
					if _spawn_lantern_hook_chest(props_grp, "LanternRoadChest_%d" % (primary_chests + 1), cand, spine_pt, placed_chests, 34.0):
						primary_chests += 1
						spawned_primary = true
						hook_kind = "chest"

				if not spawned_primary:
					var item_id := _pick_archipelago_resource(false, rng)
					var cluster_n := rng.randi_range(2, 3)
					var cluster_placed := 0
					for _m in range(cluster_n):
						var ox := cand.x + rng.randf_range(-2.2, 2.2)
						var oz := cand.y + rng.randf_range(-2.2, 2.2)
						if _can_place(ox, oz, 1.45) and not _is_in_lantern_core_band(ox, oz, LANTERN_CORE_BAND_HALF_WIDTH):
							res_idx += 1
							var yld := rng.randi_range(3, 5)
							_spawn_resource_node(res_grp, "lantern_hook_%s_%d" % [item_id, res_idx], item_id, yld, Vector3(ox, sample_height(ox, oz), oz), _random_pull_dir(rng), rng)
							_record_placed(ox, oz, 1.35)
							cluster_placed += 1
					spawned_primary = cluster_placed > 0

				if spawned_primary:
					primary_count += 1
					_lantern_hook_primaries.append({
						"pos": cand,
						"side_dir": perp * side,
						"edge_idx": edge_idx,
						"kind": hook_kind,
					})
					break

	return res_idx


func _pick_leaf_terminal_resource(biome: int, is_high_value: bool, rng: RandomNumberGenerator) -> String:
	var roll := rng.randf()
	if is_world_a:
		if is_high_value:
			match biome:
				BiomeId.HIGHLAND:
					if roll < 0.42: return "mat_crystal"
					if roll < 0.76: return "mat_metal"
					return ResourceNode.FLAME_PETAL
				BiomeId.THICKET:
					if roll < 0.40: return ResourceNode.EXTENSION_LEAF
					if roll < 0.70: return "mat_parts"
					if roll < 0.88: return ResourceNode.NIGHT_FROST_FRUIT
					return "mat_fiber"
				BiomeId.HAZARD_BOG:
					if roll < 0.45: return ResourceNode.ADHESIVE_FRUIT
					if roll < 0.76: return "mat_crystal"
					return ResourceNode.NIGHT_FROST_FRUIT
				BiomeId.GROVE:
					if roll < 0.34: return ResourceNode.NIGHT_FROST_FRUIT
					if roll < 0.62: return ResourceNode.EXTENSION_LEAF
					if roll < 0.84: return "mat_crystal"
					return "mat_parts"
				_:
					if roll < 0.36: return "mat_crystal"
					if roll < 0.68: return "mat_metal"
					if roll < 0.86: return "mat_parts"
					return ResourceNode.FLAME_PETAL
		else:
			match biome:
				BiomeId.HIGHLAND:
					if roll < 0.46: return "mat_crystal"
					if roll < 0.80: return "mat_metal"
					return "mat_parts"
				BiomeId.THICKET:
					if roll < 0.40: return "mat_resin"
					if roll < 0.74: return "mat_fiber"
					return "mat_wood"
				BiomeId.HAZARD_BOG:
					if roll < 0.44: return "mat_moss"
					if roll < 0.78: return "mat_crystal"
					return ResourceNode.ADHESIVE_FRUIT
				BiomeId.GROVE:
					if roll < 0.38: return "mat_gel"
					if roll < 0.72: return "mat_moss"
					return "mat_resin"
				_:
					if roll < 0.36: return "mat_crystal"
					if roll < 0.68: return "mat_resin"
					return "mat_wood"
	else:
		if is_high_value:
			if roll < 0.40: return "mat_crystal"
			if roll < 0.68: return "mat_parts"
			if roll < 0.84: return ResourceNode.EXTENSION_LEAF
			return ResourceNode.ADHESIVE_FRUIT
		else:
			if roll < 0.45: return "mat_crystal"
			if roll < 0.75: return "mat_parts"
			return "mat_moss"


func _populate_lantern_leaf_terminals(
		res_grp: Node3D,
		props_grp: Node3D,
		placed_chests: Array[Vector2],
		res_idx: int) -> int:
	stats["lantern_leaf_terminals"] = 0
	stats["lantern_leaf_resource_groves"] = 0
	stats["lantern_leaf_chests"] = 0
	stats["lantern_leaf_accent_props"] = 0
	if lantern_graph_nodes.is_empty() or turf_map == null or world_def == null or world_def.resource_richness <= 0.0:
		return res_idx

	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ (0x4C454146 if is_world_a else 0x4C454147)

	var leaf_ids: Array[int] = []
	for i in range(lantern_graph_nodes.size()):
		var node: Dictionary = lantern_graph_nodes[i]
		if (node["child_targets"] as Array).is_empty():
			leaf_ids.append(i)
	if leaf_ids.is_empty():
		return res_idx

	# Deterministically shuffle leaves so outer-ring guardian chests spread evenly across sectors.
	for i in range(leaf_ids.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := leaf_ids[i]
		leaf_ids[i] = leaf_ids[j]
		leaf_ids[j] = tmp

	var max_r := turf_map.rim.inner_radius - 6.0
	var max_leaf_chests := 5 if is_world_a else 1
	var leaf_chest_min_sq := LANTERN_LEAF_CHEST_MIN_SPACING * LANTERN_LEAF_CHEST_MIN_SPACING
	var leaf_chest_positions: Array[Vector2] = []
	var leaf_chests := 0
	var leaf_groves := 0
	var leaf_terminals := 0
	var accent_props := 0

	var grad := _grass_gradient if _grass_gradient != null else TurfMap.create_default_grass_gradient(is_world_a)

	for node_id in leaf_ids:
		var node: Dictionary = lantern_graph_nodes[node_id]
		var leaf_pos: Vector2 = node["pos2d"]
		var base_angle: float = float(node.get("branch_angle", leaf_pos.angle()))

		var cand := Vector2.INF
		for attempt in range(18):
			var ang := base_angle + rng.randf_range(-0.95, 0.95) if attempt < 10 else rng.randf_range(0.0, TAU)
			var dist := rng.randf_range(LANTERN_LEAF_SITE_MIN_DIST, LANTERN_LEAF_SITE_MAX_DIST)
			var p := leaf_pos + Vector2.from_angle(ang) * dist
			var pr := p.length()
			if pr < 14.0 or pr > max_r:
				continue
			if water_depth(p.x, p.y) > 0.0 or ponds.fraction_at(p.x, p.y) < 1.16:
				continue
			if is_under_ruin_or_chest(p):
				continue
			if _has_lantern_node_within(p, LANTERN_LEAF_LANTERN_CLEARANCE):
				continue
			if not _can_place(p.x, p.y, 1.8):
				continue
			cand = p
			break
		if not cand.is_finite():
			continue

		var biome := sample_biome(cand.x, cand.y)
		var spawned_chest := false

		# Outer-ring leaves (> 140m from camp, capped & spaced >= 55m apart) may host a terminal guardian chest.
		if leaf_chests < max_leaf_chests and leaf_pos.length() > LANTERN_LEAF_CHEST_MIN_ORIGIN_DIST:
			var chest_far_enough := true
			for prev_c in leaf_chest_positions:
				if cand.distance_squared_to(prev_c) < leaf_chest_min_sq:
					chest_far_enough = false
					break
			if chest_far_enough:
				if _spawn_lantern_hook_chest(props_grp, "LanternLeafChest_%d" % (leaf_chests + 1), cand, leaf_pos, placed_chests, 42.0):
					leaf_chests += 1
					leaf_chest_positions.append(cand)
					spawned_chest = true

		# Rich biome resource cluster (3..4 nodes for groves with 1..2 high-value nodes; 2 flanking nodes for chest sites).
		var cluster_n := 2 if spawned_chest else rng.randi_range(3, 4)
		var high_value_n := 1 if spawned_chest else rng.randi_range(1, 2)
		var ring_start := rng.randf_range(0.0, TAU)
		var cluster_placed := 0
		for m in range(cluster_n):
			var is_hv := m < high_value_n
			var item_id := _pick_leaf_terminal_resource(biome, is_hv, rng)
			for _retry in range(4):
				var a := ring_start + TAU * float(m) / float(cluster_n) + rng.randf_range(-0.38, 0.38)
				var rad := rng.randf_range(2.2, 3.6) if spawned_chest else rng.randf_range(1.4, 3.2)
				var ox := cand.x + cos(a) * rad
				var oz := cand.y + sin(a) * rad
				var op := Vector2(ox, oz)
				if op.length() < 12.0 or op.length() > turf_map.rim.inner_radius - 5.0:
					continue
				if water_depth(ox, oz) > 0.0 or ponds.fraction_at(ox, oz) < 1.16:
					continue
				if is_under_ruin_or_chest(op):
					continue
				if _has_lantern_node_within(op, LANTERN_LEAF_LANTERN_CLEARANCE):
					continue
				if not _can_place(ox, oz, 1.35):
					continue
				res_idx += 1
				var yld := rng.randi_range(4, 6) if is_hv else rng.randi_range(3, 5)
				_spawn_resource_node(res_grp, "lantern_leaf_%s_%d" % [item_id, res_idx], item_id, yld, Vector3(ox, sample_height(ox, oz), oz), _random_pull_dir(rng), rng)
				_record_placed(ox, oz, 1.30)
				cluster_placed += 1
				break

		if spawned_chest or cluster_placed > 0:
			# Accent with 1..2 small harvestable mossy rocks framing the terminal micro-site.
			var accent_n := rng.randi_range(1, 2)
			var moss_mid := grad.sample(rng.randf_range(0.40, 0.52))
			var moss_tip := grad.sample(rng.randf_range(0.78, 0.90))
			moss_mid.a = 1.0
			moss_tip.a = 1.0
			var rock_tint := Color(0.72, 0.74, 0.72, 1.0)
			if biome == BiomeId.HAZARD_BOG:
				rock_tint = Color(0.62, 0.64, 0.68, 1.0)
			elif biome == BiomeId.THICKET:
				rock_tint = Color(0.76, 0.73, 0.66, 1.0)
			for p_i in range(accent_n):
				for _retry in range(4):
					var pa := ring_start + PI * 0.5 + TAU * float(p_i) / float(maxi(1, accent_n)) + rng.randf_range(-0.45, 0.45)
					var prad := rng.randf_range(2.6, 4.2)
					var px := cand.x + cos(pa) * prad
					var pz := cand.y + sin(pa) * prad
					var pp := Vector2(px, pz)
					if pp.length() < 12.0 or pp.length() > turf_map.rim.inner_radius - 5.0:
						continue
					if water_depth(px, pz) > 0.0 or ponds.fraction_at(px, pz) < 1.16:
						continue
					if is_under_ruin_or_chest(pp):
						continue
					if _has_lantern_node_within(pp, LANTERN_LEAF_LANTERN_CLEARANCE):
						continue
					if not _can_place(px, pz, 1.35):
						continue
					accent_props += 1
					var rock_scale := rng.randf_range(0.70, 1.35)
					_add_ghibli_rock_prop(
						props_grp,
						"LanternLeafAccent_%d_%d" % [node_id, accent_props],
						Vector3(px, sample_height(px, pz), pz),
						rock_scale,
						true,
						rock_tint,
						moss_mid,
						moss_tip,
						rng.randf_range(0.48, 0.76),
						rng)
					_record_placed(px, pz, 1.15)
					break

			leaf_terminals += 1
			if not spawned_chest and cluster_placed > 0:
				leaf_groves += 1

	stats["lantern_leaf_terminals"] = leaf_terminals
	stats["lantern_leaf_resource_groves"] = leaf_groves
	stats["lantern_leaf_chests"] = leaf_chests
	stats["lantern_leaf_accent_props"] = accent_props
	return res_idx


func _populate_off_lantern_pockets(
		res_grp: Node3D,
		props_grp: Node3D,
		placed_chests: Array[Vector2],
		res_idx: int, field: RouteCoverage) -> int:
	stats["off_lantern_pockets"] = 0
	if not is_world_a or turf_map == null or world_def == null or world_def.resource_richness <= 0.0:
		return res_idx

	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0x4F464650

	# Collect existing resource positions in a coarse 20m spatial grid for fast barren-pocket checks.
	var res_buckets := {}
	for child in res_grp.get_children():
		if child is Node3D:
			var p := (child as Node3D).position
			var key := Vector2i(int(floor(p.x / 20.0)), int(floor(p.z / 20.0)))
			if not res_buckets.has(key):
				res_buckets[key] = []
			(res_buckets[key] as Array).append(Vector2(p.x, p.z))

	var max_r := turf_map.rim.inner_radius - 10.0
	var scan_step := 24.0
	var spread := scan_step * 0.5
	var barren_candidates: Array[Vector2] = []
	var gx := -max_r + 12.0
	while gx <= max_r - 12.0:
		var gz := -max_r + 12.0
		while gz <= max_r - 12.0:
			var cand := Vector2(gx + rng.randf_range(-spread, spread), gz + rng.randf_range(-spread, spread))
			if cand.length() >= 22.0 and cand.length() <= max_r:
				if water_depth(cand.x, cand.y) <= 0.0 and not is_under_ruin_or_chest(cand):
					if _distance_to_lantern_edges(cand, 28.0) >= 26.0:
						# Count existing resources within 16m
						var nearby := 0
						var cx := int(floor(cand.x / 20.0))
						var cz := int(floor(cand.y / 20.0))
						for dx in range(-1, 2):
							for dz in range(-1, 2):
								var bucket = res_buckets.get(Vector2i(cx + dx, cz + dz), null)
								if bucket == null:
									continue
								for rp: Vector2 in bucket:
									if cand.distance_squared_to(rp) <= 16.0 * 16.0:
										nearby += 1
						if nearby <= 2:
							barren_candidates.append(cand)
			gz += scan_step
		gx += scan_step

	for i in range(barren_candidates.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := barren_candidates[i]
		barren_candidates[i] = barren_candidates[j]
		barren_candidates[j] = tmp

	var max_pockets := 26
	var max_hidden_chests := 3
	var pockets_spawned := 0
	var hidden_chests := 0
	var pocket_centers: Array[Vector2] = []

	for cand in barren_candidates:
		if pockets_spawned >= max_pockets:
			break
		var too_close := false
		for prev in pocket_centers:
			if cand.distance_squared_to(prev) < 22.0 * 22.0:
				too_close = true
				break
		if too_close:
			continue
		if not _can_place(cand.x, cand.y, 1.8):
			continue

		var biome := sample_biome(cand.x, cand.y)
		var spawned_any := false

		# Small chance for a hidden wild surprise chest in deep off-lantern corners.
		if hidden_chests < max_hidden_chests and rng.randf() < 0.16:
			if _spawn_lantern_hook_chest(props_grp, "WildSurpriseChest_%d" % (hidden_chests + 1), cand, Vector2.ZERO, placed_chests, 44.0):
				hidden_chests += 1
				spawned_any = true

		# Always accompany with a small 2..3 node resource pocket (mix of rare + useful biome material).
		var distance := _distance_to_lantern_edges(cand, 60.0)
		var depth := field.depth(cand, cand.length() + minf(distance, 60.0))
		var rare_id := _route_material(biome, depth, true, rng)
		var cluster_n := rng.randi_range(2, 3)
		for m in range(cluster_n):
			var ox := cand.x + rng.randf_range(-3.2, 3.2)
			var oz := cand.y + rng.randf_range(-3.2, 3.2)
			if water_depth(ox, oz) > 0.0 or is_under_ruin_or_chest(Vector2(ox, oz)):
				continue
			if not _can_place(ox, oz, 1.45):
				continue
			var item_id := rare_id
			if m > 0:
				item_id = _route_material(biome, depth, false, rng)
			res_idx += 1
			var yld := rng.randi_range(3, 5)
			_spawn_resource_node(res_grp, "off_lantern_%s_%d" % [item_id, res_idx], item_id, yld, Vector3(ox, sample_height(ox, oz), oz), _random_pull_dir(rng), rng)
			_record_placed(ox, oz, 1.35)
			spawned_any = true

		if spawned_any:
			pocket_centers.append(cand)
			pockets_spawned += 1

	stats["off_lantern_pockets"] = pockets_spawned
	return res_idx

func _wrap_dry_thorn_chests(root: Node3D) -> int:
	if not is_world_a:
		return 0
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0x54484347
	var wrapped := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		for child in cur.get_children():
			stack.append(child)
			if child is TreasureChest and not (child as TreasureChest).is_starter_chest:
				# Pillar-guarded chests decide their thorns at creation; skip without consuming a roll.
				if child.has_meta("pillar_guarded"):
					continue
				if rng.randf() < (1.0 / 3.0):
					DryThornCageScript.wrap_chest(child as TreasureChest)
					wrapped += 1
	return wrapped

func _spawn_bubble_fruit(parent: Node3D) -> int:
	# Use the actual deformed wet columns so roots meet the collision floor.
	var rng := RandomNumberGenerator.new()
	if world_def.resource_richness <= 0.0:
		return 0
	var step := ponds.blocks.spacing
	var count := 0
	if ponds.is_archipelago:
		rng.seed = world_seed ^ 0x4255424C
		if ponds.blocks.by_pond.is_empty():
			return 0
		var cells: Array = ponds.blocks.by_pond[0]
		var shallows: Array[Vector2i] = []
		for cell: Vector2i in cells:
			if int(ponds.blocks.levels.get(cell, 0)) == 1:
				shallows.append(cell)
		var area_scale := clampf((radius * radius) / (WorldDefinition.WORLD_RADIUS * WorldDefinition.WORLD_RADIUS), 0.15, 1.0)
		var target := clampi(roundi(24.0 * area_scale * world_def.resource_richness), 0, mini(48, shallows.size()))
		var positions: Array[Vector2] = []
		for _i in range(target):
			var placed := false
			for _attempt in range(24):
				if shallows.is_empty():
					break
				var idx := rng.randi_range(0, shallows.size() - 1)
				var cell: Vector2i = shallows[idx]
				shallows[idx] = shallows.back()
				shallows.pop_back()
				var point := ponds.blocks.map_point((Vector2(cell) + Vector2.ONE * 0.5) * step - Vector2.ONE * radius)
				if water_depth(point.x, point.y) < 1.0 or positions.any(func(at): return at.distance_squared_to(point) < 36.0):
					continue
				var fruit := ResourceNode.new()
				count += 1
				fruit.name = "BubbleFruit_%d" % count
				fruit.item_id = "mat_bubble_fruit"
				fruit.max_yield = 2
				fruit.position = Vector3(point.x, sample_height(point.x, point.y), point.y)
				fruit.set_visual_yaw(rng.randf_range(0.0, TAU))
				parent.add_child(fruit)
				positions.append(point)
				placed = true
				break
			if not placed:
				break
		return count
	for pond_index in ponds.blocks.by_pond.size():
		if not ponds.basins[pond_index].spring_effects.is_empty():
			continue
		var cells: Array = ponds.blocks.by_pond[pond_index]
		# Each basin retains its sites when richness is raised on the same seed.
		rng.seed = world_seed ^ (0x4255424C + pond_index * 7919)
		var area: float = cells.size() * step * step
		var expected := world_def.bubble_fruit_expectation(area)
		var target := floori(expected) + int(rng.randf() < fmod(expected, 1.0))
		var start_shallow := rng.randf() < 0.5
		if target == 0:
			continue
		var shallows: Array[Vector2i] = []
		var depths: Array[Vector2i] = []
		for cell: Vector2i in cells:
			if ponds.blocks.levels[cell] == 1:
				shallows.append(cell)
			else:
				depths.append(cell)
		var positions: Array[Vector2] = []
		for i in target:
			var shallow := (i % 2 == 0) == start_shallow
			var candidates := shallows if shallow else depths
			if candidates.is_empty():
				candidates = depths if shallow else shallows
			while not candidates.is_empty():
				var index := rng.randi_range(0, candidates.size() - 1)
				var cell: Vector2i = candidates[index]
				candidates[index] = candidates.back()
				candidates.pop_back()
				var point := ponds.blocks.map_point((Vector2(cell) + Vector2.ONE * 0.5) * step - Vector2.ONE * radius)
				if water_depth(point.x, point.y) < 1.0 or positions.any(func(at): return at.distance_squared_to(point) < 4.0):
					continue
				var fruit := ResourceNode.new()
				count += 1
				fruit.name = "BubbleFruit_%d" % count
				fruit.item_id = "mat_bubble_fruit"
				fruit.max_yield = 2
				fruit.position = Vector3(point.x, sample_height(point.x, point.y), point.y)
				fruit.set_visual_yaw(rng.randf_range(0.0, TAU))
				parent.add_child(fruit)
				positions.append(point)
				break
	return count

func _spawn_archipelago_ink_sacs(parent: Node3D) -> int:
	if not ponds.is_archipelago or world_def.resource_richness <= 0.0:
		return 0
	if ponds.blocks.by_pond.is_empty():
		return 0
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0x494E4B53
	var step := ponds.blocks.spacing
	var cells: Array = ponds.blocks.by_pond[0]
	var shallows: Array[Vector2i] = []
	for cell: Vector2i in cells:
		var lvl := int(ponds.blocks.levels.get(cell, 0))
		if lvl == 1 or lvl == 2:
			shallows.append(cell)
	var area_scale := clampf((radius * radius) / (WorldDefinition.WORLD_RADIUS * WorldDefinition.WORLD_RADIUS), 0.15, 1.0)
	var target := clampi(roundi(18.0 * area_scale * world_def.resource_richness), 0, mini(36, shallows.size()))
	var positions: Array[Vector2] = []
	var count := 0
	for _i in range(target):
		var placed := false
		for _attempt in range(28):
			if shallows.is_empty():
				break
			var idx := rng.randi_range(0, shallows.size() - 1)
			var cell: Vector2i = shallows[idx]
			shallows[idx] = shallows.back()
			shallows.pop_back()
			var point := ponds.blocks.map_point((Vector2(cell) + Vector2.ONE * 0.5) * step - Vector2.ONE * radius)
			if water_depth(point.x, point.y) < 1.0 or positions.any(func(at): return at.distance_squared_to(point) < 49.0):
				continue
			var node := ResourceNode.new()
			count += 1
			node.name = "InkSac_%d" % count
			node.item_id = ResourceNode.INK_SAC
			node.max_yield = rng.randi_range(2, 3)
			node.position = Vector3(point.x, sample_height(point.x, point.y), point.y)
			node.set_visual_yaw(rng.randf_range(0.0, TAU))
			parent.add_child(node)
			positions.append(point)
			placed = true
			break
		if not placed:
			break
	return count

func _spawn_archipelago_reef_shells(parent: Node3D) -> int:
	if not ponds.is_archipelago or world_def.resource_richness <= 0.0:
		return 0
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0x52454546
	var positions: Array[Vector2] = []
	var count := 0
	for index in range(ponds.islands.size()):
		var isl: PondField.Island = ponds.islands[index]
		var target_on_island := 1 if isl.kind == "small" else (2 if isl.kind == "medium" else 3)
		for _k in range(target_on_island):
			for _attempt in range(18):
				var angle := rng.randf_range(0.0, TAU)
				var shore_pt := isl.point(angle, rng.randf_range(0.84, 0.96))
				if shore_pt.length() > turf_map.rim.inner_radius - 3.5 or shore_pt.length() < 9.0:
					continue
				if water_depth(shore_pt.x, shore_pt.y) > 0.0 or is_under_ruin_or_chest(shore_pt):
					continue
				if positions.any(func(at): return at.distance_squared_to(shore_pt) < 25.0):
					continue
				if not _can_place(shore_pt.x, shore_pt.y, 1.5):
					continue
				var node := ResourceNode.new()
				count += 1
				node.name = "ReefShell_%d" % count
				node.item_id = ResourceNode.REEF_SHELL
				node.max_yield = rng.randi_range(2, 4)
				node.position = Vector3(shore_pt.x, sample_height(shore_pt.x, shore_pt.y), shore_pt.y)
				node.set_visual_yaw(rng.randf_range(0.0, TAU))
				parent.add_child(node)
				_record_placed(shore_pt.x, shore_pt.y, 1.35)
				positions.append(shore_pt)
				break
	return count

func _populate_courtyard(site: AncientCourtyard, courtyard_idx: int = 0) -> int:
	var court := site.root
	var altar := preload("res://scripts/world/cognition_altar.gd").new()
	altar.name = "CognitionAltar"
	altar.position = site.local_ground(AncientCourtyard.ALTAR, sample_height)
	court.add_child(altar)
	var theme_id := "archipelago" if (world_def != null and world_def.is_archipelago) or not is_world_a else "fungal_forest"
	var chest := preload("res://scenes/world/treasure_chest.tscn").instantiate() as TreasureChest
	chest.name = "GalleryChest"
	chest.position = site.local_ground(AncientCourtyard.CHEST, sample_height)
	chest.ground_tint = _grass_gradient.sample(0.42)
	chest.set_world_theme(theme_id)
	court.add_child(chest)
	for i in site.chest_sockets.size():
		var annex_chest := preload("res://scenes/world/treasure_chest.tscn").instantiate() as TreasureChest
		annex_chest.name = "OutlyingChest%d" % i
		annex_chest.position = site.local_ground(site.chest_sockets[i], sample_height)
		annex_chest.ground_tint = chest.ground_tint
		annex_chest.set_world_theme(theme_id)
		court.add_child(annex_chest)
	_spawn_resource_node(court, "GalleryWreck", "mat_parts", 3, site.local_ground(AncientCourtyard.BACK, sample_height), Vector2.DOWN)
	var mechanisms := {}
	var sockets := {"spikes": AncientCourtyard.SPIKES, "spring": AncientCourtyard.SPRING, "plate": AncientCourtyard.PLATE, "gate": AncientCourtyard.GATE}
	for kind in sockets:
		var node := preload("res://scripts/world/ruin_mechanism.gd").new()
		node.name = String(kind).capitalize()
		node.position = site.local_ground(sockets[kind], sample_height)
		court.add_child(node)
		node.setup(kind)
		mechanisms[kind] = node
	for i in site.trap_sockets.size():
		var trap := preload("res://scripts/world/ruin_mechanism.gd").new()
		trap.name = "OutlyingTrap%d" % i
		trap.position = site.local_ground(site.trap_sockets[i], sample_height)
		court.add_child(trap)
		trap.setup("spikes" if i % 2 == 0 else "spring")
	mechanisms.plate.link(mechanisms.gate)
	mechanisms.plate.link(mechanisms.spikes)
	var enemy := preload("res://scripts/world/ancient_patroller.gd").new()
	enemy.name = "AncientPatroller"
	enemy.precinct = site
	enemy.position = site.local_ground(AncientCourtyard.PATROLLER,sample_height)
	court.add_child(enemy)
	enemy.setup()
	# Spawn 1-2 CrystalFloatstones on clear courtyard flanks away from ALTAR, PATROLLER, and CHEST.
	var fs_rng := RandomNumberGenerator.new()
	fs_rng.seed = world_seed ^ (0x464c5354 + courtyard_idx * 3571)
	var fs_target := fs_rng.randi_range(1, 2)
	var fs_candidates: Array[Vector2] = [
		Vector2(-15.0, -7.0),
		Vector2(13.0, 9.0),
		Vector2(-11.0, 5.0),
		Vector2(-6.3, -0.6),
	]
	for i in range(fs_candidates.size() - 1, 0, -1):
		var j := fs_rng.randi_range(0, i)
		var tmp := fs_candidates[i]
		fs_candidates[i] = fs_candidates[j]
		fs_candidates[j] = tmp
	var fs_spawned := 0
	for local_pt: Vector2 in fs_candidates:
		if fs_spawned >= fs_target:
			break
		var world_pt := site.frame * local_pt
		if site.overlaps_masonry(world_pt, 0.9):
			continue
		var local_pos := site.local_ground(local_pt, sample_height)
		if SmallRuinPOI.spawn_floatstone(court, fs_spawned, local_pos) != null:
			fs_spawned += 1
	stats["floatstones"] = int(stats.get("floatstones", 0)) + fs_spawned
	stats["courtyard_center"] = courtyard.origin
	return 1

func _populate_forest_districts(root: Node3D) -> int:
	var resources := root.get_node("Resources") as Node3D
	var found := 0
	# Starter materials are available before obtaining a tool or entering a trap.
	# Tiny variations keep these reachable within the flat inner clearing.
	var side := -1.0 if _rng.randf() < 0.5 else 1.0
	for entry in [["mat_wood", 4, Vector2(-6.2,4.2)], ["mat_resin", 4, Vector2(8.4,-4.7)], ["mat_crystal", 4, Vector2(-6.4,-7.5)]]:
		var p: Vector2 = entry[2]
		p.x *= side
		_spawn_resource_node(resources, "Starter" + String(entry[0]).capitalize().replace(" ", ""), entry[0], entry[1], Vector3(p.x,sample_height(p.x,p.y),p.y), _random_pull_dir())
		_record_placed(p.x,p.y,1.3)
		found += 1
	var ores := world_def.field_count(_field_area, WorldDefinition.ORE_DISTRICTS_PER_HA)
	var thorns := world_def.field_count(_field_area, WorldDefinition.THORN_DISTRICTS_PER_HA)
	# Stratify ore and thorn districts across angular sectors so rich motherlodes
	# spread around the island instead of clumping in a single quadrant.
	var ore_sectors: Array = range(ores)
	var thorn_sectors: Array = range(thorns)
	var ore_rot := _rng.randf_range(0.0, TAU)
	var thorn_rot := _rng.randf_range(0.0, TAU)
	for patch in range(ores + thorns):
		var is_ore := patch < ores
		var group_count := ores if is_ore else thorns
		var sector_pool := ore_sectors if is_ore else thorn_sectors
		var rot_offset := ore_rot if is_ore else thorn_rot
		var sector_idx := 0
		if not sector_pool.is_empty():
			sector_idx = int(sector_pool.pop_at(_rng.randi_range(0, sector_pool.size() - 1)))
		var ang_lo := rot_offset + TAU * float(sector_idx) / float(maxi(1, group_count))
		var ang_hi := rot_offset + TAU * float(sector_idx + 1) / float(maxi(1, group_count))
		var center := Vector2.INF
		for attempt in 120:
			var outer := minf(64.0, radius - 10.0) if patch == 0 or patch == ores else radius - 10.0
			var distance := sqrt(_rng.randf_range(minf(28.0, outer)**2, outer**2))
			var ang := _rng.randf_range(ang_lo, ang_hi) if attempt < 72 else _rng.randf_range(-PI, PI)
			var candidate := Vector2.from_angle(ang) * distance
			if _can_place(candidate.x,candidate.y,6.5) and ponds.fraction_at(candidate.x,candidate.y)>1.7:
				center = candidate
				break
		if not center.is_finite(): continue
		var ids := ["mat_metal", "mat_metal", "mat_crystal", "mat_metal"] if is_ore else ["mat_fiber","mat_fiber"]
		var start := _rng.randf_range(-PI,PI)
		for i in ids.size():
			var p := center+Vector2.from_angle(start + i*TAU/ids.size())*(2.4 if is_ore else 1.8)
			_spawn_resource_node(resources, "ForestPatch%d_%d"%[patch,i], ids[i], _rng.randi_range(2,4), Vector3(p.x,sample_height(p.x,p.y),p.y), _random_pull_dir())
			found += 1
		_forest_districts[center] = ORE_DISTRICT_NAME if is_ore else THORN_DISTRICT_NAME
		_record_placed(center.x,center.y,5.7)
	return found


# Tier 2: Sector-Guaranteed Sparse Scatter.
# Rich clusters (biome veins & forest districts) remain the primary motherlodes,
# while this pass guarantees small 1-2 node pockets of core harvestables across
# mid-ring angular sectors so heading out in any direction avoids resource starvation.
func _populate_sector_scatter(res_grp: Node3D, res_idx: int) -> int:
	stats["sector_scatter"] = 0
	if world_def.resource_richness <= 0.0:
		return res_idx
	var mid_outer := minf(175.0, radius - 10.0)
	if mid_outer <= 30.0:
		return res_idx

	var scatter_rng := RandomNumberGenerator.new()
	scatter_rng.seed = world_seed ^ (0x53454354 if is_world_a else 0x53454355)

	# Scale sector count with field area so small test islands keep consistent density.
	var sector_area := turf_map.rim.area_m2 if world_def.is_archipelago else _field_area
	var area_ratio := clampf(sector_area / 350000.0, 0.125, 1.0)
	var sector_count := clampi(roundi(8.0 * area_ratio), 1, 8)
	var sector_arc := TAU / float(sector_count)

	# Core resource specs: [item_id, min_mid_nodes_per_sector, min_r, max_r, pocket_min, pocket_max, preferred_biomes]
	var specs: Array = []
	if is_world_a:
		specs = [
			["mat_fiber", 2, 26.0, minf(155.0, mid_outer), 1, 2, [BiomeId.THICKET, BiomeId.GROVE]],
			["mat_metal", 1, 34.0, mid_outer, 1, 2, [BiomeId.HIGHLAND, BiomeId.THICKET]],
			[ResourceNode.ADHESIVE_FRUIT, 1, 32.0, mid_outer, 1, 2, [BiomeId.HAZARD_BOG, BiomeId.GROVE]],
			[ResourceNode.EXTENSION_LEAF, 1, 28.0, minf(165.0, mid_outer), 1, 2, [BiomeId.THICKET, BiomeId.GROVE]],
			["mat_crystal", 2, 26.0, minf(160.0, mid_outer), 1, 2, [BiomeId.HIGHLAND, BiomeId.THICKET]],
			["mat_resin", 2, 24.0, minf(150.0, mid_outer), 1, 2, [BiomeId.THICKET, BiomeId.GROVE]],
			["mat_wood", 2, 24.0, minf(150.0, mid_outer), 1, 2, [BiomeId.GROVE, BiomeId.THICKET]],
			["mat_gel", 2, 24.0, minf(150.0, mid_outer), 1, 2, [BiomeId.GROVE]],
			["mat_moss", 2, 24.0, minf(150.0, mid_outer), 1, 2, [BiomeId.GROVE, BiomeId.HAZARD_BOG]],
		]
	else:
		specs = [
			[ResourceNode.ADHESIVE_FRUIT, 1, 32.0, mid_outer, 1, 2, [BiomeId.HAZARD_BOG, BiomeId.GROVE]],
			[ResourceNode.EXTENSION_LEAF, 1, 28.0, minf(165.0, mid_outer), 1, 2, [BiomeId.THICKET, BiomeId.GROVE]],
			["mat_crystal", 2, 26.0, minf(160.0, mid_outer), 1, 2, [BiomeId.HIGHLAND, BiomeId.GROVE]],
			["mat_resin", 2, 24.0, minf(155.0, mid_outer), 1, 2, [BiomeId.THICKET, BiomeId.HIGHLAND]],
			["mat_wood", 2, 24.0, minf(155.0, mid_outer), 1, 2, [BiomeId.THICKET, BiomeId.GROVE]],
			["mat_gel", 2, 24.0, minf(155.0, mid_outer), 1, 2, [BiomeId.THICKET, BiomeId.GROVE]],
			["mat_moss", 2, 24.0, minf(155.0, mid_outer), 1, 2, [BiomeId.GROVE, BiomeId.HAZARD_BOG]],
		]

	# Count existing mid-ring nodes per (item_id, sector) so we only fill genuine gaps.
	var mid_counts: Dictionary = {}
	for spec in specs:
		var arr: Array[int] = []
		arr.resize(sector_count)
		arr.fill(0)
		mid_counts[String(spec[0])] = arr

	for child in res_grp.get_children():
		if not (child is ResourceNode):
			continue
		var iid: String = child.item_id
		if not mid_counts.has(iid):
			continue
		var p := Vector2(child.position.x, child.position.z)
		var d := p.length()
		if d < 20.0 or d > mid_outer:
			continue
		var ang := fposmod(atan2(p.y, p.x), TAU)
		var sec := mini(sector_count - 1, int(floor(ang / sector_arc)))
		mid_counts[iid][sec] += 1

	var added := 0
	for spec in specs:
		var iid: String = String(spec[0])
		var min_nodes: int = int(spec[1])
		var min_r: float = float(spec[2])
		var max_r: float = float(spec[3])
		var pocket_min: int = int(spec[4])
		var pocket_max: int = int(spec[5])
		var pref_biomes: Array = spec[6]
		if max_r <= min_r + 2.0:
			continue
		var sec_arr: Array[int] = mid_counts[iid]
		for sec in range(sector_count):
			if sec_arr[sec] >= min_nodes:
				continue
			# Keep a small angular margin from sector seams so pockets sit cleanly inside their sector.
			var ang_lo := float(sec) * sector_arc + 0.04
			var ang_hi := float(sec + 1) * sector_arc - 0.04
			if ang_hi <= ang_lo:
				ang_lo = float(sec) * sector_arc
				ang_hi = float(sec + 1) * sector_arc
			var anchor := Vector2.INF
			for attempt in range(96):
				var ang := scatter_rng.randf_range(ang_lo, ang_hi)
				var dist := sqrt(scatter_rng.randf_range(min_r * min_r, max_r * max_r))
				var px := cos(ang) * dist
				var pz := sin(ang) * dist
				var p2 := Vector2(px, pz)
				if water_depth(px, pz) > 0.0 or is_under_ruin_or_chest(p2):
					continue
				if attempt < 48 and not pref_biomes.is_empty():
					if not pref_biomes.has(sample_biome(px, pz)):
						continue
				if not _can_place(px, pz, 1.85):
					continue
				anchor = p2
				break
			if not anchor.is_finite():
				continue
			var deficit := min_nodes - sec_arr[sec]
			var pocket_count := clampi(scatter_rng.randi_range(pocket_min, pocket_max), 1, maxi(deficit, pocket_max))
			var placed_in_pocket := 0
			for k in range(pocket_count):
				var pt := anchor
				if k > 0:
					pt = Vector2.INF
					for sub_attempt in range(16):
						var sub_ang := scatter_rng.randf_range(0.0, TAU)
						var sub_r := scatter_rng.randf_range(2.0, 3.1)
						var cand := anchor + Vector2.from_angle(sub_ang) * sub_r
						if water_depth(cand.x, cand.y) > 0.0 or is_under_ruin_or_chest(cand):
							continue
						if not _can_place(cand.x, cand.y, 1.65):
							continue
						pt = cand
						break
					if not pt.is_finite():
						continue
				res_idx += 1
				var yld := scatter_rng.randi_range(2, 4)
				_spawn_resource_node(
					res_grp,
					"%s_scatter_%d" % [iid, res_idx],
					iid,
					yld,
					Vector3(pt.x, sample_height(pt.x, pt.y), pt.y),
					_random_pull_dir(scatter_rng),
					scatter_rng
				)
				_record_placed(pt.x, pt.y, 1.35)
				added += 1
				placed_in_pocket += 1
			sec_arr[sec] += placed_in_pocket

	stats["sector_scatter"] = added
	return res_idx

func _populate_flame_flowers(res_grp: Node3D, res_idx: int) -> int:
	stats["flame_flowers"] = 0
	if world_def.resource_richness <= 0.0:
		return res_idx
	var outer_r := minf(280.0, radius - 14.0)
	var inner_r := 34.0
	if outer_r <= inner_r + 6.0:
		return res_idx

	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ (0x464C414D if is_world_a else 0x464C414E)

	# Moderately rare across the island (~12–22 plants on a full 352 m world, scaled for smaller islands).
	var sector_area := turf_map.rim.area_m2 if world_def.is_archipelago else _field_area
	var area_ratio := clampf(sector_area / 350000.0, 0.15, 1.0)
	var pocket_target := clampi(roundi(8.0 * area_ratio * clampf(world_def.resource_richness, 0.25, 2.0)), 2, 12)
	var sector_arc := TAU / float(pocket_target)
	var pref_biomes := [BiomeId.HIGHLAND, BiomeId.GROVE, BiomeId.THICKET]
	var added := 0

	for sec in range(pocket_target):
		var ang_lo := float(sec) * sector_arc + 0.05
		var ang_hi := float(sec + 1) * sector_arc - 0.05
		if ang_hi <= ang_lo:
			ang_lo = float(sec) * sector_arc
			ang_hi = float(sec + 1) * sector_arc
		var anchor := Vector2.INF
		for attempt in range(112):
			var ang := rng.randf_range(ang_lo, ang_hi)
			var dist := sqrt(rng.randf_range(inner_r * inner_r, outer_r * outer_r))
			var px := cos(ang) * dist
			var pz := sin(ang) * dist
			var p2 := Vector2(px, pz)
			if water_depth(px, pz) > 0.0 or is_under_ruin_or_chest(p2):
				continue
			if attempt < 56 and not pref_biomes.has(sample_biome(px, pz)):
				continue
			if not _can_place(px, pz, 1.85):
				continue
			anchor = p2
			break
		if not anchor.is_finite():
			continue

		# Rare pockets of 1–3 plants (mostly 2) → ~14–20 total on a 352 m island.
		var pocket_count := 1 if rng.randf() < 0.25 else (2 if rng.randf() < 0.72 else 3)
		for k in range(pocket_count):
			var pt := anchor
			if k > 0:
				pt = Vector2.INF
				for sub_attempt in range(20):
					var sub_ang := rng.randf_range(0.0, TAU)
					var sub_r := rng.randf_range(2.0, 3.2)
					var cand := anchor + Vector2.from_angle(sub_ang) * sub_r
					if water_depth(cand.x, cand.y) > 0.0 or is_under_ruin_or_chest(cand):
						continue
					if not _can_place(cand.x, cand.y, 1.65):
						continue
					pt = cand
					break
				if not pt.is_finite():
					continue
			res_idx += 1
			var yld := rng.randi_range(2, 3)
			_spawn_resource_node(
				res_grp,
				"mat_flame_petal_wild_%d" % res_idx,
				ResourceNode.FLAME_PETAL,
				yld,
				Vector3(pt.x, sample_height(pt.x, pt.y), pt.y),
				_random_pull_dir(rng),
				rng
			)
			_record_placed(pt.x, pt.y, 1.35)
			added += 1

	stats["flame_flowers"] = added
	return res_idx

func _populate_outer_resource(parent: Node3D, id: String, salt: int) -> int:
	var limit := turf_map.rim.inner_radius - 5.0
	if limit <= 32.0 or world_def.resource_richness <= 0.0:
		return 0
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ salt
	var target := maxi(1, world_def.field_count(_field_area, WorldDefinition.OUTER_RESOURCE_PER_HA))
	var rotation_offset := rng.randf_range(0.0, TAU)
	var added := 0
	for sector in target:
		var inner := maxf(28.0, limit * (0.48 if sector % 5 == 4 else 0.69))
		for attempt in 96:
			var angle := rotation_offset + TAU * (sector + rng.randf()) / target if attempt < 64 else rng.randf_range(0.0, TAU)
			var p := Vector2.from_angle(angle) * sqrt(rng.randf_range(inner * inner, limit * limit))
			if not _can_place(p.x, p.y, 1.8) or water_depth(p.x, p.y) > 0.0 or is_under_ruin_or_chest(p):
				continue
			var at := Vector3(p.x, sample_height(p.x, p.y), p.y)
			if attempt < 32 and id == ResourceNode.PURIFICATION_LEAF and get_turf_at(at) != TurfMap.TurfType.GRASS:
				continue
			var site_name := "%s_outer_%d" % [id, sector]
			_spawn_resource_node(parent, site_name, id, 3, at, _random_pull_dir(rng), rng)
			outer_site_names.append(site_name)
			_record_placed(p.x, p.y, 1.8)
			added += 1
			break
	return added

func _populate_night_frost_fruits(res_grp: Node3D, res_idx: int) -> int:
	stats["night_frost_fruits"] = 0
	if world_def.resource_richness <= 0.0:
		return res_idx
	var outer_r := minf(280.0, radius - 14.0)
	var inner_r := 32.0
	if outer_r <= inner_r + 6.0:
		return res_idx

	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ (0x46525354 if is_world_a else 0x46525355)

	var sector_area := turf_map.rim.area_m2 if world_def.is_archipelago else _field_area
	var area_ratio := clampf(sector_area / 350000.0, 0.15, 1.0)
	var pocket_target := clampi(roundi(8.0 * area_ratio * clampf(world_def.resource_richness, 0.25, 2.0)), 2, 12)
	var sector_arc := TAU / float(pocket_target)
	var pref_biomes := [BiomeId.THICKET, BiomeId.GROVE, BiomeId.CLEARING]
	var added := 0

	for sec in range(pocket_target):
		var ang_lo := float(sec) * sector_arc + 0.05
		var ang_hi := float(sec + 1) * sector_arc - 0.05
		if ang_hi <= ang_lo:
			ang_lo = float(sec) * sector_arc
			ang_hi = float(sec + 1) * sector_arc
		var anchor := Vector2.INF
		for attempt in range(112):
			var ang := rng.randf_range(ang_lo, ang_hi)
			var dist := sqrt(rng.randf_range(inner_r * inner_r, outer_r * outer_r))
			var px := cos(ang) * dist
			var pz := sin(ang) * dist
			var p2 := Vector2(px, pz)
			if water_depth(px, pz) > 0.0 or is_under_ruin_or_chest(p2):
				continue
			if attempt < 56 and not pref_biomes.has(sample_biome(px, pz)):
				continue
			if not _can_place(px, pz, 1.85):
				continue
			anchor = p2
			break
		if not anchor.is_finite():
			continue

		var pocket_count := 1 if rng.randf() < 0.25 else (2 if rng.randf() < 0.72 else 3)
		for k in range(pocket_count):
			var pt := anchor
			if k > 0:
				pt = Vector2.INF
				for sub_attempt in range(20):
					var sub_ang := rng.randf_range(0.0, TAU)
					var sub_r := rng.randf_range(2.0, 3.2)
					var cand := anchor + Vector2.from_angle(sub_ang) * sub_r
					if water_depth(cand.x, cand.y) > 0.0 or is_under_ruin_or_chest(cand):
						continue
					if not _can_place(cand.x, cand.y, 1.65):
						continue
					pt = cand
					break
				if not pt.is_finite():
					continue
			res_idx += 1
			var yld := rng.randi_range(2, 3)
			_spawn_resource_node(
				res_grp,
				"mat_night_frost_fruit_wild_%d" % res_idx,
				ResourceNode.NIGHT_FROST_FRUIT,
				yld,
				Vector3(pt.x, sample_height(pt.x, pt.y), pt.y),
				_random_pull_dir(rng),
				rng
			)
			_record_placed(pt.x, pt.y, 1.35)
			added += 1

	stats["night_frost_fruits"] = added
	return res_idx

func _spawn_ancient_laser_pillars(parent: Node3D) -> int:
	var outer_r := minf(265.0, radius - 16.0)
	var inner_r := 38.0
	if outer_r <= inner_r + 8.0:
		return 0

	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ (0x4C415352 if is_world_a else 0x4C415353)

	var sector_area := turf_map.rim.area_m2 if world_def.is_archipelago else _field_area
	var area_ratio := clampf(sector_area / 350000.0, 0.2, 1.0)
	var target_count := clampi(roundi(8.0 * area_ratio), 2, 10)
	var sector_arc := TAU / float(target_count)
	var spawned := 0
	var plans := _plan_pillar_guards(target_count)
	var guarded := 0
	var golden := 0

	for sec in range(target_count):
		var ang_lo := float(sec) * sector_arc + 0.08
		var ang_hi := float(sec + 1) * sector_arc - 0.08
		if ang_hi <= ang_lo:
			ang_lo = float(sec) * sector_arc
			ang_hi = float(sec + 1) * sector_arc
		var plan: Dictionary = plans[sec]
		var spot_rng := RandomNumberGenerator.new()
		spot_rng.seed = int(plan["seed"])
		var spot := Vector2.INF
		var fit := {}
		var guard_tries := 0
		for _attempt in range(96):
			var ang := rng.randf_range(ang_lo, ang_hi)
			var dist := sqrt(rng.randf_range(inner_r * inner_r, outer_r * outer_r))
			var px := cos(ang) * dist
			var pz := sin(ang) * dist
			var p2 := Vector2(px, pz)
			if water_depth(px, pz) > 0.0 or is_under_ruin_or_chest(p2):
				continue
			if not _can_place(px, pz, 3.2):
				continue
			if not spot.is_finite():
				spot = p2
			if not bool(plan["guarded"]):
				break
			guard_tries += 1
			fit = _fit_guarded_chest(p2, spot_rng)
			if not fit.is_empty() or guard_tries >= GUARD_SPOT_TRIES:
				break
		if not spot.is_finite():
			continue
		# No guarded layout fits this sector: fall back to a plain pillar on the first valid spot.
		var pillar_p: Vector2 = fit["pillar"] if not fit.is_empty() else spot
		var pillar := AncientLaserPillarScript.new()
		pillar.name = "AncientLaserPillar_%d" % (spawned + 1)
		pillar.position = Vector3(pillar_p.x, sample_height(pillar_p.x, pillar_p.y), pillar_p.y)
		pillar.rotation.y = float(rng.randi_range(0, 3)) * (PI * 0.5)
		parent.add_child(pillar)
		pillar.setup()
		_record_placed(pillar_p.x, pillar_p.y, 2.8)
		spawned += 1
		if not fit.is_empty():
			_spawn_guarded_chest(parent, pillar, fit, plan, spawned)
			guarded += 1
			golden += int(bool(plan["golden"]))
	stats["guarded_pillars"] = guarded
	stats["guarded_golden_chests"] = golden
	return spawned

func guarded_chests_enabled() -> bool:
	return is_world_a and world_def != null and world_def.layer == 1

# Dedicated stream: which sectors are guarded, their tier and thorns never shift other rolls.
func _plan_pillar_guards(count: int) -> Array[Dictionary]:
	var plans: Array[Dictionary] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0x47524443
	for i in count:
		plans.append({"guarded": false, "golden": false, "caged": false, "seed": rng.randi()})
	if not guarded_chests_enabled() or count <= 0:
		return plans
	var order: Array[int] = []
	for i in count:
		order.append(i)
	for i in range(order.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := order[i]
		order[i] = order[j]
		order[j] = tmp
	var guarded_n := clampi(roundi(count * GUARDED_PILLAR_SHARE), 1, count)
	var golden_n := clampi(roundi(guarded_n * GUARDED_GOLDEN_SHARE), 1, guarded_n)
	for k in guarded_n:
		var plan := plans[order[k]]
		plan["guarded"] = true
		plan["golden"] = k < golden_n
		plan["caged"] = k < golden_n or rng.randf() < GUARDED_NORMAL_THORN_CHANCE
	return plans

# --- Turf grid helpers (axis-aligned cells of diameter / grid_res metres) ---

func grid_spacing() -> float:
	return turf_map.diameter / float(turf_map.grid_res)

func grid_cell_at(point: Vector2) -> Vector2i:
	return Vector2i(((point + Vector2.ONE * radius) / grid_spacing()).floor())

func grid_cell_center(cell: Vector2i) -> Vector2:
	return (Vector2(cell) + Vector2(0.5, 0.5)) * grid_spacing() - Vector2.ONE * radius

func is_on_energy_trench(point: Vector2) -> bool:
	return not _trench_cells.is_empty() and _trench_cells.has(grid_cell_at(point))

static func _grid_walk(from: Vector2i, to: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = [from]
	var cur := from
	while cur != to:
		cur += Vector2i(signi(to.x - cur.x), signi(to.y - cur.y))
		out.append(cur)
	return out

func _fit_guarded_chest(candidate: Vector2, rng: RandomNumberGenerator) -> Dictionary:
	var pc := grid_cell_at(candidate)
	var pp := grid_cell_center(pc)
	if water_depth(pp.x, pp.y) > 0.0 or is_under_ruin_or_chest(pp) or not _can_place(pp.x, pp.y, 3.2):
		return {}
	var s := grid_spacing()
	var max_cells := ceili(GUARD_CHEST_MAX_DIST / s)
	var offsets: Array[Vector2i] = []
	for dz in range(-max_cells, max_cells + 1):
		for dx in range(-max_cells, max_cells + 1):
			var l := Vector2(dx, dz).length() * s
			if l >= GUARD_CHEST_MIN_DIST and l <= GUARD_CHEST_MAX_DIST:
				offsets.append(Vector2i(dx, dz))
	for i in range(offsets.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := offsets[i]
		offsets[i] = offsets[j]
		offsets[j] = tmp
	var best := {}
	var best_score := INF
	var found := 0
	for off in offsets:
		var fit := _evaluate_guard_spot(pc, pc + off)
		if fit.is_empty():
			continue
		# Prefer the flattest trench so terrain never hides it.
		var score := float(fit["unevenness"]) + rng.randf() * 0.04
		if score < best_score:
			best = fit
			best_score = score
		found += 1
		if found >= 6:
			break
	return best

func _evaluate_guard_spot(pc: Vector2i, cc: Vector2i) -> Dictionary:
	var pp := grid_cell_center(pc)
	var cp := grid_cell_center(cc)
	if not turf_map.rim.contains(cp) or water_depth(cp.x, cp.y) > 0.0 or is_under_ruin_or_chest(cp):
		return {}
	if not _site_fits_relaxed(cp, 1.3, 0.12):
		return {}
	var d := cc - pc
	var x_major := absi(d.x) >= absi(d.y)
	# The chest front (+Z) faces away from the pillar along the dominant grid axis.
	var axis := Vector2(signf(d.x), 0.0) if x_major else Vector2(0.0, signf(d.y))
	var chest_yaw := atan2(axis.x, axis.y)
	# Trench leaves the chest's back along the dominant axis, then turns once toward the pillar.
	var corner := Vector2i(pc.x, cc.y) if x_major else Vector2i(cc.x, pc.y)
	var cells := _grid_walk(cc, corner)
	for cell in _grid_walk(corner, pc):
		if not cells.has(cell):
			cells.append(cell)
	var unevenness := 0.0
	var prev_h := NAN
	for cell in cells:
		var c := grid_cell_center(cell)
		if not turf_map.rim.contains(c) or water_depth(c.x, c.y) > 0.0 or ponds.fraction_at(c.x, c.y) < 1.16:
			return {}
		if cell != cc and cell != pc and (is_under_ruin_or_chest(c) or not _can_place(c.x, c.y, 0.45)):
			return {}
		var h := _site_ground(c)
		if not is_nan(prev_h):
			var dh := absf(h - prev_h)
			if dh > 0.22:
				return {}
			unevenness += dh
		prev_h = h
	var corners := PackedVector2Array([cp - axis * 0.55])
	if corner != pc:
		corners.append(grid_cell_center(corner))
	var last_from: Vector2 = corners[corners.size() - 1]
	corners.append(pp - (pp - last_from).normalized() * 0.62)

	# Solution c: a retreat spot behind the chest where the pillar's beam (aimed at the player's
	# feet) is blocked by, and therefore ignites, the thorn cage.
	var u := (cp - pp).normalized()
	var perp := Vector2(-u.y, u.x)
	var muzzle := Vector3(pp.x, sample_height(pp.x, pp.y) + AncientLaserPillarScript.EMITTER_HEIGHT, pp.y)
	var chest_y := _site_ground(cp)
	var stand := Vector2.INF
	for dist in GUARD_STAND_DISTANCES:
		for lat in [0.0, 0.45, -0.45]:
			var sp: Vector2 = cp + u * float(dist) + perp * float(lat)
			if _guard_stand_ok(sp) and guard_beam_hits_cage(muzzle, sp, cp, chest_y, chest_yaw):
				stand = sp
				break
		if stand.is_finite():
			break
	if not stand.is_finite():
		return {}
	return {
		"pillar": pp, "pillar_cell": pc, "chest": cp, "chest_cell": cc, "chest_yaw": chest_yaw,
		"cells": cells, "corners": corners, "stand": stand, "unevenness": unevenness,
	}

func _guard_stand_ok(sp: Vector2) -> bool:
	if not turf_map.rim.contains(sp) or water_depth(sp.x, sp.y) > 0.0 or ponds.fraction_at(sp.x, sp.y) < 1.16:
		return false
	if is_under_ruin_or_chest(sp) or is_on_energy_trench(sp):
		return false
	return _can_place(sp.x, sp.y, 0.55)

# True when the ray muzzle -> player's feet at stand_p enters the cage box (with margin) and nothing
# (terrain, masonry, recorded props) blocks it before the cage.
func guard_beam_hits_cage(muzzle: Vector3, stand_p: Vector2, chest_p: Vector2, chest_y: float, chest_yaw: float, check_props := true) -> bool:
	var aim := Vector3(stand_p.x, _site_ground(stand_p) + 0.015 + GUARD_AIM_HEIGHT, stand_p.y)
	var center := Vector3(chest_p.x, chest_y + GUARD_CAGE_HALF.y, chest_p.y)
	var inv := Basis(Vector3.UP, chest_yaw).inverse()
	var t_enter := _segment_box_entry(inv * (muzzle - center), inv * (aim - center), GUARD_CAGE_HALF - Vector3.ONE * GUARD_BEAM_BOX_MARGIN)
	if t_enter <= 0.0:
		return false
	var entry := muzzle.lerp(aim, t_enter)
	var foot := Vector2(muzzle.x, muzzle.z)
	var flat_len := foot.distance_to(Vector2(entry.x, entry.z))
	var steps := maxi(2, ceili(flat_len / 0.35))
	for k in range(1, steps):
		var q := muzzle.lerp(entry, float(k) / float(steps))
		var q2 := Vector2(q.x, q.z)
		if q2.distance_to(foot) < 0.75:
			continue
		if q.y < sample_height(q.x, q.z) + 0.12:
			return false
		if is_under_ruin_or_chest(q2) or (check_props and not _placed_clear(q2, 0.25)):
			return false
	return true

static func _segment_box_entry(a: Vector3, b: Vector3, half: Vector3) -> float:
	var dir := b - a
	var t0 := 0.0
	var t1 := 1.0
	for i in 3:
		if absf(dir[i]) < 0.000001:
			if absf(a[i]) > half[i]:
				return -1.0
			continue
		var ta := (-half[i] - a[i]) / dir[i]
		var tb := (half[i] - a[i]) / dir[i]
		if ta > tb:
			var tmp := ta
			ta = tb
			tb = tmp
		t0 = maxf(t0, ta)
		t1 = minf(t1, tb)
		if t0 > t1:
			return -1.0
	return t0

func _placed_clear(point: Vector2, margin: float) -> bool:
	var reach := Vector2.ONE * (_max_placed_radius + margin)
	var lo := _placement_bucket(point - reach)
	var hi := _placement_bucket(point + reach)
	for bucket_z in range(lo.y, hi.y + 1):
		for bucket_x in range(lo.x, hi.x + 1):
			for p: Vector3 in _placed_positions.get(Vector2i(bucket_x, bucket_z), []):
				var req := p.y * 0.8 + margin
				if point.distance_squared_to(Vector2(p.x, p.z)) < req * req:
					return false
	return true

func _spawn_guarded_chest(parent: Node3D, pillar: Node3D, fit: Dictionary, plan: Dictionary, index: int) -> void:
	var cp: Vector2 = fit["chest"]
	var grass := _grass_gradient
	if terrain_material != null:
		var ramp := terrain_material.get_shader_parameter("grass_color_ramp") as GradientTexture1D
		if ramp != null and ramp.gradient != null:
			grass = ramp.gradient
	var is_golden := bool(plan["golden"])
	var tier := "golden" if is_golden else "normal"
	var chest := TreasureChestScene.instantiate() as TreasureChest
	chest.name = "GuardedChest_%d" % index
	chest.ground_tint = grass.sample(0.5)
	chest.set_world_theme("fungal_forest")
	chest.set_meta("pillar_guarded", true)
	chest.set_meta("guard_tier", tier)
	if chest.has_method("set_chest_tier"):
		chest.call("set_chest_tier", tier)
	chest.rotation.y = float(fit["chest_yaw"])
	chest.position = Vector3(cp.x, _site_ground(cp), cp.y)
	parent.add_child(chest)
	var caged := is_golden or bool(plan["caged"])
	if caged:
		var cage := DryThornCageScript.wrap_chest(chest)
		if cage != null:
			cage.configure_guarded()
	var trench := EnergyTrenchScript.new()
	trench.name = "EnergyTrench_%d" % index
	parent.add_child(trench)
	trench.setup(EnergyTrenchScript.build_runs(fit["corners"], func(p: Vector2) -> float: return _site_ground(p) + 0.015))
	pillar.link_guarded_chest(chest, trench)

	# Keep props and foliage off the chest, the groove and the solution-c retreat line.
	_record_placed(cp.x, cp.y, 1.30)
	_poi_floor_rects.append({"inv": Transform2D(-chest.rotation.y, cp).affine_inverse(), "rect": CHEST_FLOOR})
	var cells: Array = fit["cells"]
	for cell: Vector2i in cells:
		_trench_cells[cell] = true
		var c := grid_cell_center(cell)
		_record_placed(c.x, c.y, 0.5)
	var stand: Vector2 = fit["stand"]
	_record_placed(stand.x, stand.y, 0.9)
	var mid := cp.lerp(stand, 0.5)
	_record_placed(mid.x, mid.y, 0.6)
	guarded_chest_sites.append({
		"pillar": pillar, "chest": chest, "trench": trench, "golden": is_golden, "caged": caged,
		"cells": cells, "stand": stand, "chest_yaw": float(fit["chest_yaw"]),
		"pillar_cell": fit["pillar_cell"], "chest_cell": fit["chest_cell"],
	})

func _place_ruin_site(parent: Node3D) -> int:
	_site_ground_to_local.clear()
	var doorway_placed := _place_doorway_poi(parent)
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ (0x7255494e if is_world_a else 0x7355494e)
	var footprint := RUIN_FLOOR.get_area() + CHEST_FLOOR.get_area()
	var count := roundi(turf_map.rim.area_m2 * world_def.portal_area_share / footprint)
	# Stratify squared radius and bearing independently. Each gate gets an
	# equal-area radial band and a randomly paired angular sector.
	var sectors := range(count)
	var rotation := rng.randf_range(0.0, TAU)
	var placed := 0
	for index in count:
		var sector: int = sectors.pop_at(rng.randi_range(0, sectors.size() - 1))
		var area_band := Vector2(float(index) / count, float(index + 1) / count)
		var angles := Vector2(rotation + TAU * sector / count, rotation + TAU * (sector + 1) / count)
		placed += _place_portal_pair(parent, rng, index, area_band, angles)
	stats["portal_sites"] = floori(placed * 0.5)
	return placed + doorway_placed

func _place_doorway_poi(parent: Node3D) -> int:
	stats["doorway_anchor_portal"] = 0
	stats["doorway_starter_chest"] = 0
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ (0x444F4F52 if is_world_a else 0x444F4F53)
	var site := _find_doorway_poi_site(rng)
	if site.is_empty():
		push_warning("No dry doorway POI site for world seed %d" % world_seed)
		return 0
	var portal_pos: Vector2 = site["portal"]
	var portal_yaw: float = float(site["portal_yaw"])
	var chest_pos: Vector2 = site["chest"]
	var chest_yaw: float = float(site["chest_yaw"])

	var grass := _grass_gradient
	if terrain_material != null:
		var ramp := terrain_material.get_shader_parameter("grass_color_ramp") as GradientTexture1D
		if ramp != null and ramp.gradient != null:
			grass = ramp.gradient
	var theme_id := "archipelago" if (world_def != null and world_def.is_archipelago) or not is_world_a else "fungal_forest"

	var ruin := preload("res://scenes/world/portal_ruin.tscn").instantiate() as Node3D
	ruin.name = "DoorwayAnchorPortal"
	ruin.set("is_anchor_portal", true)
	if theme_id == "archipelago":
		ruin.call("set_world_theme", theme_id)
	else:
		var fieldstone := world_def.rock_color.lerp(Color("#c0bba6"), 0.52) if world_def != null else Color(-1.0, 0.0, 0.0, 1.0)
		ruin.call("set_world_theme", theme_id, fieldstone, grass.sample(0.21), grass.sample(0.87))
	ruin.rotation.y = portal_yaw
	ruin.position = Vector3(portal_pos.x, _site_ground(portal_pos), portal_pos.y)
	parent.add_child(ruin)
	ruin.call("apply_repaired", false)
	_portal_positions.append(ruin.position)

	var chest := preload("res://scenes/world/treasure_chest.tscn").instantiate() as TreasureChest
	chest.name = "DoorwayStarterChest"
	chest.is_starter_chest = true
	chest.ground_tint = grass.sample(0.5)
	chest.set_world_theme(theme_id)
	chest.rotation.y = chest_yaw
	chest.position = Vector3(chest_pos.x, _site_ground(chest_pos), chest_pos.y)
	parent.add_child(chest)

	_record_placed(portal_pos.x, portal_pos.y, 2.75)
	_record_placed(chest_pos.x, chest_pos.y, 1.30)
	_poi_floor_rects.append({"inv": Transform2D(-portal_yaw, portal_pos).affine_inverse(), "rect": RUIN_FLOOR})
	_poi_floor_rects.append({"inv": Transform2D(-chest.rotation.y, chest_pos).affine_inverse(), "rect": CHEST_FLOOR})
	stats["doorway_anchor_portal"] = 1
	stats["doorway_starter_chest"] = 1
	return 2

func _find_doorway_poi_site(rng: RandomNumberGenerator) -> Dictionary:
	# Target ~14..22 m in front of the ship doorway (+Z), offset from the doorway axis (x != 0).
	# Prefer the -X side on World A since the starter pond sits around (+18, +9).
	var preferred_side := -1.0 if is_world_a else (-1.0 if rng.randf() < 0.5 else 1.0)
	var sides: Array[float] = [preferred_side, -preferred_side]
	var door_pos := TurfMap.DOOR_STEP

	# Pass 1: strict flat/dry check; Pass 2: relaxed slope check.
	for pass_idx in range(2):
		var max_dh := 0.08 if pass_idx == 0 else 0.24
		for side in sides:
			for _attempt in range(48):
				var x := side * rng.randf_range(4.2, 10.5)
				var z := rng.randf_range(13.0, 21.0)
				var portal_pos := Vector2(x, z)
				var dist_origin := portal_pos.length()
				if dist_origin < 13.0 or dist_origin > 23.5:
					continue
				if not _site_fits_relaxed(portal_pos, 2.55, max_dh):
					continue
				var portal_yaw := atan2(door_pos.x - portal_pos.x, door_pos.y - portal_pos.y)
				var chest_offsets: Array[Vector2] = [
					Vector2(3.15, 1.80).rotated(-portal_yaw),
					Vector2(-3.15, 1.80).rotated(-portal_yaw),
					Vector2(3.25, -1.20).rotated(-portal_yaw),
					Vector2(-3.25, -1.20).rotated(-portal_yaw),
				]
				for off in chest_offsets:
					var chest_pos := portal_pos + off
					if _site_fits_relaxed(chest_pos, 1.3, max_dh):
						var chest_yaw := atan2(door_pos.x - chest_pos.x, door_pos.y - chest_pos.y)
						return {
							"portal": portal_pos,
							"portal_yaw": portal_yaw,
							"chest": chest_pos,
							"chest_yaw": chest_yaw,
						}

	# Deterministic dry fallback scanning the doorway arc.
	for side in sides:
		for iz in range(14, 22):
			for ix in range(5, 11):
				var portal_pos := Vector2(side * float(ix), float(iz))
				if portal_pos.length() < 13.0 or portal_pos.length() > 23.5:
					continue
				if water_depth(portal_pos.x, portal_pos.y) > 0.0 or ponds.fraction_at(portal_pos.x, portal_pos.y) < 1.16:
					continue
				var portal_yaw := atan2(door_pos.x - portal_pos.x, door_pos.y - portal_pos.y)
				var chest_pos := portal_pos + Vector2(3.15 * side, 1.40)
				if water_depth(chest_pos.x, chest_pos.y) == 0.0 and ponds.fraction_at(chest_pos.x, chest_pos.y) >= 1.16:
					var chest_yaw := atan2(door_pos.x - chest_pos.x, door_pos.y - chest_pos.y)
					return {
						"portal": portal_pos,
						"portal_yaw": portal_yaw,
						"chest": chest_pos,
						"chest_yaw": chest_yaw,
					}
	return {}

func _place_portal_pair(parent: Node3D, rng: RandomNumberGenerator, index: int, area_band: Vector2, angles: Vector2) -> int:
	var yaw := rng.randf_range(-PI, PI)
	var chest_offset := Vector2(3.15, 1.80).rotated(-yaw)
	var origin := _find_ruin_site(rng, chest_offset, area_band, angles)
	if not origin.is_finite():
		push_warning("No dry, level ruin site for world seed %d" % world_seed)
		return 0
	var chest_pos := origin + chest_offset
	var grass := _grass_gradient
	if terrain_material != null:
		var ramp := terrain_material.get_shader_parameter("grass_color_ramp") as GradientTexture1D
		if ramp != null and ramp.gradient != null:
			grass = ramp.gradient
	var theme_id := "archipelago" if (world_def != null and world_def.is_archipelago) or not is_world_a else "fungal_forest"
	var ruin := preload("res://scenes/world/portal_ruin.tscn").instantiate() as Node3D
	ruin.name = "PortalRuin" if index == 0 else "PortalRuin%d" % index
	if theme_id == "archipelago":
		ruin.call("set_world_theme", theme_id)
	else:
		var fieldstone := world_def.rock_color.lerp(Color("#c0bba6"), 0.52) if world_def != null else Color(-1.0, 0.0, 0.0, 1.0)
		ruin.call("set_world_theme", theme_id, fieldstone, grass.sample(0.21), grass.sample(0.87))
	ruin.rotation.y = yaw
	ruin.position = Vector3(origin.x, _site_ground(origin), origin.y)
	parent.add_child(ruin)
	_portal_positions.append(ruin.position)
	var chest := preload("res://scenes/world/treasure_chest.tscn").instantiate() as TreasureChest
	chest.name = "TreasureChest" if index == 0 else "TreasureChest%d" % index
	chest.ground_tint = grass.sample(0.5)
	chest.set_world_theme(theme_id)
	chest.rotation.y = yaw + 0.24
	chest.position = Vector3(chest_pos.x, _site_ground(chest_pos), chest_pos.y)
	parent.add_child(chest)
	_record_placed(origin.x, origin.y, 2.75)
	_record_placed(chest_pos.x, chest_pos.y, 1.30)
	# Suppress world foliage on the steps and inside the hollow chest.
	_site_ground_to_local.append(Transform2D(-yaw, origin).affine_inverse())
	_site_ground_to_local.append(Transform2D(-chest.rotation.y, chest_pos).affine_inverse())
	return 2

func _find_ruin_site(rng: RandomNumberGenerator, chest_offset: Vector2, area_band: Vector2, angles: Vector2) -> Vector2:
	var limit := turf_map.rim.inner_radius
	for attempt in 128:
		# A pond, cliff or courtyard may occupy the entire assigned patch.
		if attempt == 64:
			area_band = Vector2(0.0, 1.0)
			angles = Vector2(0.0, TAU)
		var angle := rng.randf_range(angles.x, angles.y)
		var distance := limit * sqrt(rng.randf_range(area_band.x, area_band.y))
		var origin := Vector2.from_angle(angle) * distance
		if _site_fits(origin, 2.65) and _site_fits(origin + chest_offset, 1.3):
			return origin
	# Last resort for unusually crowded maps: scan potential sites in random order.
	var cells: Array[Vector2] = []
	const CELL := 6.0
	var extent := ceili(limit / CELL)
	for z in range(-extent, extent):
		for x in range(-extent, extent):
			var p := (Vector2(x, z) + Vector2(rng.randf(), rng.randf())) * CELL
			if p.length_squared() <= limit * limit:
				cells.append(p)
	while not cells.is_empty():
		var index := rng.randi_range(0, cells.size() - 1)
		var origin := cells[index]
		cells[index] = cells.back()
		cells.pop_back()
		if _site_fits(origin, 2.65) and _site_fits(origin + chest_offset, 1.3):
			return origin
	return Vector2.INF

func _site_ground(point: Vector2) -> float:
	var h := sample_height(point.x, point.y)
	if turf_map.get_turf_at(point.x, point.y) == TurfMap.TurfType.DIRT:
		h -= art_style.grass_step_height if art_style != null else 0.06
	return h - 0.015

func _site_fits(point: Vector2, radius: float) -> bool:
	if not _can_place(point.x, point.y, radius):
		return false
	var h := _site_ground(point)
	for side in 8:
		var edge := point + Vector2.from_angle(TAU * side / 8.0) * radius
		if ponds.fraction_at(edge.x, edge.y) < 1.32 or absf(_site_ground(edge) - h) > 0.07:
			return false
	return true

func is_under_ruin_or_chest(point: Vector2) -> bool:
	for site in courtyards:
		if site.overlaps_masonry(point, 0.25):
			return true
	for i in range(0, _site_ground_to_local.size(), 2):
		if RUIN_FLOOR.has_point(_site_ground_to_local[i] * point) or CHEST_FLOOR.has_point(_site_ground_to_local[i+1] * point):
			return true
	for entry: Dictionary in _poi_floor_rects:
		var inv: Transform2D = entry["inv"]
		var rect: Rect2 = entry["rect"]
		if rect.has_point(inv * point):
			return true
	return false

func _plan_small_ruins() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ (0x534d5255 if is_world_a else 0x534d5256)
	var portal_footprint := RUIN_FLOOR.get_area() + CHEST_FLOOR.get_area()
	var portal_count := roundi(turf_map.rim.area_m2 * world_def.portal_area_share / portal_footprint)
	var std_area := PI * HALF_WORLD * HALF_WORLD * 0.82
	var area_scale := clampf(_field_area / maxf(1.0, std_area), 0.25, 2.5)
	var target := roundi(float(rng.randi_range(5, 6)) * area_scale)
	var min_count := courtyards.size() + 1
	var max_count := maxi(min_count, portal_count - 1)
	target = clampi(target, min_count, max_count)
	var rot_offset := rng.randf_range(0.0, TAU)
	for index in target:
		var angles := Vector2(rot_offset + TAU * float(index) / float(target), rot_offset + TAU * float(index + 1) / float(target))
		var origin := _find_poi_site(rng, 6.0, 22.0, angles)
		if not origin.is_finite():
			continue
		var yaw := rng.randf_range(-PI, PI)
		var plan := SmallRuinPOI.SitePlan.new(origin, yaw, "small_ruin", world_seed ^ (index * 4999 + 0x5352))
		small_ruin_sites.append(plan)
		_record_placed(origin.x, origin.y, 7.0)
		_poi_floor_rects.append({"inv": plan.inverse, "rect": plan.floor_rect})


func _plan_trap_pits() -> void:
	if not is_world_a:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0x54525050
	var std_area := PI * HALF_WORLD * HALF_WORLD * 0.82
	var area_scale := clampf(_field_area / maxf(1.0, std_area), 0.25, 2.5)
	var target := maxi(1, roundi(float(rng.randi_range(2, 3)) * area_scale))
	var rot_offset := rng.randf_range(0.0, TAU)
	for index in target:
		var angles := Vector2(rot_offset + TAU * float(index) / float(target), rot_offset + TAU * float(index + 1) / float(target))
		var origin := _find_poi_site(rng, 5.6, 24.0, angles)
		if not origin.is_finite():
			continue
		var yaw := rng.randf_range(-PI, PI)
		var plan := SmallRuinPOI.SitePlan.new(origin, yaw, "trap_pit", world_seed ^ (index * 5381 + 0x5450))
		trap_pit_sites.append(plan)
		_record_placed(origin.x, origin.y, 6.4)
		_poi_floor_rects.append({"inv": plan.inverse, "rect": plan.floor_rect})


func _place_old_tents(parent: Node3D) -> int:
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0x54454e54
	var target := rng.randi_range(7, 11)
	var sector := TAU / target
	var start := rng.randf_range(0.0, TAU)
	var limit := turf_map.rim.inner_radius - OldTent.CLEARANCE
	if limit <= 18.0:
		return 0
	var tents: Array[OldTent] = []
	for i in target:
		# A sector may be mostly sea. Widen the search instead of relaxing the footprint.
		for attempt in 1024:
			var angle := start + sector * (i + rng.randf()) if attempt < 128 else rng.randf_range(0.0, TAU)
			var p := Vector2.from_angle(angle) * sqrt(rng.randf_range(18.0 ** 2, limit * limit))
			if not _can_place(p.x, p.y, OldTent.CLEARANCE) or _is_in_lantern_core_band(p.x, p.y, LANTERN_CORE_BAND_HALF_WIDTH + OldTent.CLEARANCE):
				continue
			var yaw := rng.randf_range(-PI, PI)
			var footprint := Transform2D(-yaw, p)
			var height := sample_height(p.x, p.y)
			if not _tent_ground_fits(footprint, height):
				continue
			var tent := OldTentScene.instantiate() as OldTent
			tent.name = "OldTent_%d" % (tents.size() + 1)
			tent.position = Vector3(p.x, height, p.y)
			tent.rotation.y = yaw
			parent.add_child(tent)
			_record_placed(p.x, p.y, OldTent.CLEARANCE)
			_poi_floor_rects.append({"inv": footprint.affine_inverse(), "rect": OldTent.FLOOR})
			tents.append(tent)
			break
	var sites := TentSupplies.deal(tents.size(), world_seed)
	var items := parent.get_node("../WorldItems") as Node3D if spawn_ground_pickup_bodies else null
	for i in tents.size():
		var tent := tents[i]
		TentSupplies.furnish(tent, sites[i], world_def, _grass_gradient.sample(0.5), items, world_seed ^ (i * 7919))
		if sites[i] == TentSupplies.Site.GOLD:
			var pos := tent.transform * TentSupplies.CHEST
			var frame := Transform2D(-tent.rotation.y, Vector2(pos.x, pos.z))
			_poi_floor_rects.append({"inv": frame.affine_inverse(), "rect": CHEST_FLOOR})
	return tents.size()


func _tent_ground_fits(footprint: Transform2D, height: float) -> bool:
	# The groundsheet sits only 1.5 cm above the terrain. Check the interior as
	# well as the perimeter so a bank or shallow water cannot cut through it.
	for z in range(-3, 5):
		for x in range(-3, 4):
			var p := footprint * Vector2(x, z)
			if water_depth(p.x, p.y) > 0.0 or absf(sample_height(p.x, p.y) - height) > 0.014:
				return false
	return true


func _place_small_ruins(parent: Node3D) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ (0x534d5255 if is_world_a else 0x534d5256) ^ 0x1A2B
	var grass := _grass_gradient
	if terrain_material != null:
		var ramp := terrain_material.get_shader_parameter("grass_color_ramp") as GradientTexture1D
		if ramp != null and ramp.gradient != null:
			grass = ramp.gradient
	var ground_tint := grass.sample(0.48)
	var placed := 0
	var wrecks := 0
	var floatstones := 0
	for index in small_ruin_sites.size():
		var plan: SmallRuinPOI.SitePlan = small_ruin_sites[index]
		var res := SmallRuinPOI.build_small_ruin(parent, index, plan.origin, plan.yaw, ground_tint, sample_height, rng)
		placed += 1
		floatstones += int(res.get("floatstones", 0))
		if bool(res.get("has_wreck", false)):
			wrecks += 1
	stats["small_ruins"] = placed
	stats["floatstones"] = int(stats.get("floatstones", 0)) + floatstones
	return {"sites": placed, "wrecks": wrecks}

func _place_trap_pits(parent: Node3D) -> Dictionary:
	if not is_world_a:
		stats["trap_pits"] = 0
		return {"sites": 0, "hazards": 0}
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0x54525050 ^ 0x3C4D
	var grass := _grass_gradient
	if terrain_material != null:
		var ramp := terrain_material.get_shader_parameter("grass_color_ramp") as GradientTexture1D
		if ramp != null and ramp.gradient != null:
			grass = ramp.gradient
	var ground_tint := grass.sample(0.46)
	var placed := 0
	var total_hazards := 0
	for index in trap_pit_sites.size():
		var plan: SmallRuinPOI.SitePlan = trap_pit_sites[index]
		var res := SmallRuinPOI.build_trap_pit(parent, index, plan.origin, plan.yaw, ground_tint, sample_height, rng, spawn_ground_pickup_bodies)
		var gate_node := res.get("gate") as CollisionObject3D
		if gate_node != null:
			_extra_gates.append(gate_node)
		placed += 1
		total_hazards += int(res.get("hazards", 0))
	stats["trap_pits"] = placed
	return {"sites": placed, "hazards": total_hazards}

func _find_poi_site(rng: RandomNumberGenerator, site_radius: float, min_dist: float, angles: Vector2) -> Vector2:
	var limit := turf_map.rim.inner_radius - site_radius - 2.0
	if limit <= min_dist:
		return Vector2.INF
	var cur_angles := angles
	for attempt in 200:
		if attempt == 80:
			cur_angles = Vector2(0.0, TAU)
		var ang := rng.randf_range(cur_angles.x, cur_angles.y)
		var dist := sqrt(rng.randf_range(min_dist * min_dist, limit * limit))
		var origin := Vector2.from_angle(ang) * dist
		if attempt < 110:
			if _site_fits(origin, site_radius):
				return origin
		elif attempt < 160:
			if _site_fits_relaxed(origin, site_radius, 0.16):
				return origin
		else:
			if _site_fits_relaxed(origin, site_radius, 0.22):
				return origin
	return Vector2.INF

func _site_fits_relaxed(point: Vector2, site_radius: float, max_dh: float) -> bool:
	if not _can_place(point.x, point.y, site_radius):
		return false
	var h := _site_ground(point)
	for side in 8:
		var edge := point + Vector2.from_angle(TAU * side / 8.0) * site_radius
		if ponds.fraction_at(edge.x, edge.y) < 1.32 or absf(_site_ground(edge) - h) > max_dh:
			return false
	return true

func _populate_pond_edges(props_grp: Node3D) -> void:
	if ponds.is_archipelago:
		_populate_archipelago_shores(props_grp)
		if world_def != null and world_def.is_archipelago:
			var ocean_decor := OceanDecorFieldScript.new()
			ocean_decor.name = "OceanDecorField"
			props_grp.add_child(ocean_decor)
			ocean_decor.populate(ponds, world_seed, radius, turf_map.rim)
			stats["ocean_decor"] = ocean_decor.stats.duplicate()
		return
	# Tuck clusters of stone into the beds and shallows so their silhouettes
	# remain visible through the refracting surface.
	var reed_material := ShaderMaterial.new()
	reed_material.shader = preload("res://shaders/pond_reeds.gdshader")
	for index in range(ponds.basins.size()):
		if not ponds.basins[index].spring_effects.is_empty():
			continue
		var reeds := SurfaceTool.new()
		reeds.begin(Mesh.PRIMITIVE_TRIANGLES)
		var reed_rng := RandomNumberGenerator.new()
		reed_rng.seed = world_seed ^ (index * 517 + 0xBED)
		var basin := ponds.basins[index]
		var wet_area: float = ponds.blocks.by_pond[index].size() * ponds.blocks.spacing ** 2
		var expected_clusters := wet_area / 40.0
		var clusters := floori(expected_clusters) + int(reed_rng.randf() < fmod(expected_clusters, 1.0))
		# Very small pools can have a reed clump even when they draw no stones.
		for cluster in maxi(1, clusters):
			var angle := _rng.randf_range(0.0, TAU)
			var radius := _rng.randf_range(0.40, 0.99)
			if cluster % 3 == 0 or (cluster == 2 and index % 2 == 0):
				radius = maxf(radius, 0.90)
				var clump := basin.point(angle - 0.10, radius + 0.045)
				PondReeds.add_stand(reeds, clump, reed_rng, Callable(self, "sample_height"))
			if cluster >= clusters:
				continue
			var expected := _rng.randi_range(1, 2) * world_def.resource_richness
			var count := floori(expected)
			if expected > count and _rng.randf() < expected - count:
				count += 1
			for pebble in count:
				var p := basin.point(angle + pebble * 0.16, radius + _rng.randf_range(-0.08, 0.08))
				var scale_m := _rng.randf_range(0.54, 1.35) if pebble == 0 else _rng.randf_range(0.38, 0.72)
				_add_ghibli_rock_prop(props_grp, "PondStone_%d_%d_%d" % [index, cluster, pebble],
					Vector3(p.x, sample_height(p.x, p.y) - scale_m * 0.15, p.y), scale_m, false,
					Color(0.62, 0.67, 0.60), Color.WHITE, Color.WHITE)
				_record_placed(p.x, p.y, scale_m * 0.42)

		var stand := MeshInstance3D.new()
		stand.name = "ShoreReeds_%d" % index
		stand.mesh = reeds.commit()
		stand.material_override = reed_material
		stand.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		props_grp.add_child(stand)

func _populate_archipelago_shores(props_grp: Node3D) -> void:
	var reed_material := ShaderMaterial.new()
	reed_material.shader = preload("res://shaders/pond_reeds.gdshader")
	var reeds := SurfaceTool.new()
	reeds.begin(Mesh.PRIMITIVE_TRIANGLES)
	var shore_rng := RandomNumberGenerator.new()
	shore_rng.seed = world_seed ^ 0xA2C4BED
	var stone_idx := 0
	for index in range(ponds.islands.size()):
		var isl: PondField.Island = ponds.islands[index]
		var clumps := 2 if isl.kind == "small" else (4 if isl.kind == "medium" else 6)
		for c in range(clumps):
			var angle := shore_rng.randf_range(0.0, TAU)
			var shore_pt := isl.point(angle, 1.02)
			if shore_pt.length() > turf_map.rim.inner_radius - 3.0:
				continue
			if c % 2 == 0:
				PondReeds.add_stand(reeds, shore_pt, shore_rng, Callable(self, "sample_height"))
			if world_def.resource_richness > 0.0 and shore_rng.randf() < 0.55 * minf(1.5, world_def.resource_richness):
				var rock_pt := isl.point(angle + 0.08, 0.96)
				if water_depth(rock_pt.x, rock_pt.y) == 0.0 and _can_place(rock_pt.x, rock_pt.y, 1.2):
					var scale_m := shore_rng.randf_range(0.55, 1.25)
					stone_idx += 1
					_add_ghibli_rock_prop(props_grp, "CoastStone_%d" % stone_idx,
						Vector3(rock_pt.x, sample_height(rock_pt.x, rock_pt.y) - scale_m * 0.14, rock_pt.y), scale_m, false,
						Color(0.58, 0.64, 0.62), Color.WHITE, Color.WHITE)
					_record_placed(rock_pt.x, rock_pt.y, scale_m * 0.45)
	var stand := MeshInstance3D.new()
	stand.name = "ArchipelagoShoreReeds"
	stand.mesh = reeds.commit()
	stand.material_override = reed_material
	stand.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	props_grp.add_child(stand)

func _pick_biome_resource(biome: int) -> String:
	var roll := _rng.randf()
	# Reserve part of each biome's slots while preserving its other resources' relative odds.
	if biome == BiomeId.THICKET:
		if roll >= 0.88:
			return ResourceNode.EXTENSION_LEAF
		roll /= 0.88
	elif biome == BiomeId.HAZARD_BOG:
		if roll >= 0.82:
			return ResourceNode.ADHESIVE_FRUIT
		roll /= 0.82
	if is_world_a:
		match biome:
			BiomeId.GROVE:
				if roll < 0.34: return "mat_gel"
				if roll < 0.64: return "mat_moss"
				if roll < 0.88: return "mat_wood"
				return "mat_resin"
			BiomeId.THICKET:
				if roll < 0.45: return "mat_resin"
				if roll < 0.78: return "mat_wood"
				if roll < 0.90: return "mat_gel"
				return "mat_crystal"
			BiomeId.HIGHLAND:
				if roll < 0.68: return "mat_crystal"
				if roll < 0.86: return "mat_resin"
				return "mat_wood"
			BiomeId.HAZARD_BOG:
				if roll < 0.42: return "mat_moss"
				if roll < 0.72: return "mat_crystal"
				if roll < 0.88: return "mat_wood"
				return "mat_gel"
	else:
		match biome:
			BiomeId.GROVE:
				if roll < 0.54: return "mat_crystal"
				if roll < 0.76: return "mat_moss"
				if roll < 0.90: return "mat_wood"
				return "mat_gel"
			BiomeId.THICKET:
				if roll < 0.34: return "mat_resin"
				if roll < 0.62: return "mat_wood"
				if roll < 0.84: return "mat_gel"
				return "mat_moss"
			BiomeId.HIGHLAND:
				if roll < 0.72: return "mat_crystal"
				if roll < 0.88: return "mat_resin"
				return "mat_wood"
			BiomeId.HAZARD_BOG:
				if roll < 0.55: return "mat_crystal"
				if roll < 0.82: return "mat_moss"
				return "mat_wood"
	return "mat_crystal"

func _random_pull_dir(rng: RandomNumberGenerator = null) -> Vector2:
	var r := rng if rng != null else _rng
	var dirs := [Vector2(0, -1), Vector2(1, 0), Vector2(-1, 0), Vector2(0.7, -0.7), Vector2(-0.7, -0.7)]
	return dirs[r.randi_range(0, dirs.size() - 1)]

func _can_place(x: float, z: float, min_clearance: float) -> bool:
	for site in courtyards:
		if site.contains(Vector2(x,z), min_clearance + 0.6) or site.overlaps_masonry(Vector2(x,z), min_clearance):
			return false
	if Vector2(x, z).length() > turf_map.rim.inner_radius - min_clearance or ponds.fraction_at(x, z) < 1.16:
		return false
	if Vector2(x, z).length() < 8.0:
		return false
	# Keep ship doorway corridor clear
	if absf(x) < 3.6 and z >= 0.0 and z <= 9.5:
		return false
	# Reject steep slopes
	var h0 := sample_height(x, z)
	var hx := sample_height(x + 1.0, z)
	var hz := sample_height(x, z + 1.0)
	if absf(hx - h0) > 0.42 or absf(hz - h0) > 0.42:
		return false
	var point := Vector2(x, z)
	var reach := Vector2.ONE * (_max_placed_radius + min_clearance)
	var lo := _placement_bucket(point - reach)
	var hi := _placement_bucket(point + reach)
	for bucket_z in range(lo.y, hi.y + 1):
		for bucket_x in range(lo.x, hi.x + 1):
			for p: Vector3 in _placed_positions.get(Vector2i(bucket_x, bucket_z), []):
				var req := p.y + min_clearance
				if point.distance_squared_to(Vector2(p.x, p.z)) < req * req:
					return false
	return true

func _placement_bucket(point: Vector2) -> Vector2i:
	return Vector2i((point / PLACEMENT_BUCKET_SIZE).floor())

func _record_placed(x: float, z: float, radius: float) -> void:
	var bucket := _placement_bucket(Vector2(x, z))
	if not _placed_positions.has(bucket):
		_placed_positions[bucket] = []
	_placed_positions[bucket].append(Vector3(x, radius, z))
	_max_placed_radius = maxf(_max_placed_radius, radius)

func _spawn_resource_node(parent: Node3D, node_name: String, item_id: String, yld: int, pos: Vector3, pull_dir: Vector2, rng: RandomNumberGenerator = null) -> void:
	var r := rng if rng != null else _rng
	var rn := ResourceNode.new()
	rn.name = node_name
	rn.item_id = item_id
	rn.max_yield = yld
	rn.pull_direction = pull_dir
	rn.position = pos
	rn.set_visual_yaw(r.randf_range(0.0, TAU))
	parent.add_child(rn)

func _spawn_hazard(parent: Node3D, hname: String, pos: Vector3) -> void:
	var hz: HazardZone
	if _hazard_scene != null:
		hz = _hazard_scene.instantiate() as HazardZone
	else:
		hz = HazardZone.new()
	hz.name = hname
	hz.zone_name = "腐蚀孢子区" if is_world_a else "晶能裂隙"
	hz.position = pos
	parent.add_child(hz)

func _build_grass_field(root: Node3D) -> void:
	var grass := GrassField.new()
	grass.name = "GrassField"
	root.add_child(grass)
	grass.build_for_world(self, is_world_a, world_seed, 115)
	stats["grass_tufts"] = grass.total_instances

const GrassFringeEmbedderScript := preload("res://scripts/world/grass_fringe_embedder.gd")
const StylizedRockLibraryScript := preload("res://scripts/world/stylized_rock_library.gd")
const HarvestablePropScript := preload("res://scripts/world/harvestable_prop.gd")

func _build_grass_fringes(root: Node3D) -> void:
	if turf_map == null:
		return
	var embedder: Node3D = GrassFringeEmbedderScript.new()
	embedder.name = "GrassFringeEmbedder"
	root.add_child(embedder)
	embedder.call("build_for_world", root, turf_map, Callable(self, "sample_height"), terrain_material, is_world_a, art_style)
	stats["grass_fringes"] = embedder.get("total_collar_count")

func _sample_ground_moss_palette() -> Array[Color]:
	if _grass_gradient == null:
		_grass_gradient = TurfMap.create_default_grass_gradient(is_world_a)
	var mid_c := _grass_gradient.sample(_rng.randf_range(0.40, 0.52))
	var tip_c := _grass_gradient.sample(_rng.randf_range(0.78, 0.90))
	mid_c.a = 1.0
	tip_c.a = 1.0
	return [mid_c, tip_c]

func _spawn_ground_pebbles(root: Node3D) -> void:
	var pickups_grp: Node3D
	if spawn_ground_pickup_bodies:
		pickups_grp = root.get_node_or_null("GroundPickups") as Node3D
		if pickups_grp == null:
			pickups_grp = Node3D.new()
			pickups_grp.name = "GroundPickups"
			root.add_child(pickups_grp)

	var target_count := world_def.field_count(_field_area, WorldDefinition.LOOSE_PEBBLES_PER_HA)
	var spawned := 0
	var starter_outer := minf(24.0, radius - 7.0)
	if starter_outer > 10.5:
		var starter_target := mini(target_count, _rng.randi_range(3, 4))
		var starter_max_attempts := starter_target * 24
		for _attempt in range(starter_max_attempts):
			if spawned >= starter_target:
				break
			var ang := _rng.randf_range(0.0, TAU)
			var dist := _rng.randf_range(10.0, starter_outer)
			var px := cos(ang) * dist
			var pz := sin(ang) * dist
			if not _can_place(px, pz, 0.65):
				continue
			var quality := _rng.randf_range(75.0, 100.0)
			var yaw := _rng.randf_range(0.0, TAU)
			if pickups_grp != null:
				var pi := PhysicalItem.new()
				pi.name = "GroundPebble_%d" % (spawned + 1)
				pickups_grp.add_child(pi)
				pi.setup_from_instance(ItemInstance.new("mat_pebble", 1, quality))
				var py := sample_height(px, pz) + pi._base_half_extents.y + 0.02
				pi.position = Vector3(px, py, pz)
				pi.rotation = Vector3(0.0, yaw, 0.0)
			_record_placed(px, pz, 0.55)
			spawned += 1

	var max_attempts := target_count * 12
	for _attempt in range(max_attempts):
		if spawned >= target_count:
			break
		var ang := _rng.randf_range(0.0, TAU)
		# Distribute pebbles across inner-to-outer world rings outside ship radius (r >= 8.5)
		var dist := sqrt(_rng.randf_range(8.5 ** 2, (radius - 7.0) ** 2))
		var px := cos(ang) * dist
		var pz := sin(ang) * dist
		if Vector2(px, pz).length() < 8.5:
			continue
		if not _can_place(px, pz, 0.65):
			continue
		var quality := _rng.randf_range(75.0, 100.0)
		var yaw := _rng.randf_range(0.0, TAU)
		if pickups_grp != null:
			var pi := PhysicalItem.new()
			pi.name = "GroundPebble_%d" % (spawned + 1)
			pickups_grp.add_child(pi)
			pi.setup_from_instance(ItemInstance.new("mat_pebble", 1, quality))
			var py := sample_height(px, pz) + pi._base_half_extents.y + 0.02
			pi.position = Vector3(px, py, pz)
			pi.rotation = Vector3(0.0, yaw, 0.0)
		_record_placed(px, pz, 0.55)
		spawned += 1
	stats["pebbles"] = spawned

func _spawn_biome_prop(parent: Node3D, idx: int, biome: int, pos: Vector3) -> void:
	var moss_pal := _sample_ground_moss_palette()
	var moss_mid: Color = moss_pal[0]
	var moss_tip: Color = moss_pal[1]
	if is_world_a:
		match biome:
			BiomeId.CLEARING:
				if _rng.randf() < 0.38:
					var mossy := _rng.randf() < 0.55
					var m_amt := _rng.randf_range(0.48, 0.78) if mossy else 0.0
					_add_ghibli_rock_cluster(parent, "MossRock_%d" % idx, pos, _rng.randf_range(0.95, 2.25),
						mossy, Color(0.75, 0.77, 0.72, 1.0), moss_mid, moss_tip, m_amt)
				else:
					_add_stylized_tree_prop(parent, "ClearingTree_%d" % idx, pos, _rng.randf_range(5.2, 7.4),
						Color(0.32, 0.72, 0.40, 1.0), Color(0.62, 0.88, 0.42, 1.0), Color(0.84, 0.70, 0.56, 1.0))
			BiomeId.GROVE:
				if _rng.randf() < 0.32:
					var mossy := _rng.randf() < 0.60
					var m_amt := _rng.randf_range(0.55, 0.82) if mossy else 0.0
					_add_ghibli_rock_cluster(parent, "GroveMossRock_%d" % idx, pos, _rng.randf_range(1.05, 2.65),
						mossy, Color(0.72, 0.76, 0.72, 1.0), moss_mid, moss_tip, m_amt)
				else:
					_add_stylized_tree_prop(parent, "GroveTree_%d" % idx, pos, _rng.randf_range(5.6, 8.0),
						Color(0.24, 0.68, 0.48, 1.0), Color(0.50, 0.86, 0.56, 1.0), Color(0.76, 0.66, 0.54, 1.0))
			BiomeId.HAZARD_BOG:
				if _rng.randf() < 0.42:
					var mossy := _rng.randf() < 0.55
					var m_amt := _rng.randf_range(0.45, 0.72) if mossy else 0.0
					_add_ghibli_rock_cluster(parent, "BogMossRock_%d" % idx, pos, _rng.randf_range(1.10, 2.75),
						mossy, Color(0.62, 0.64, 0.68, 1.0), moss_mid, moss_tip, m_amt)
				else:
					_add_stylized_tree_prop(parent, "BogTree_%d" % idx, pos, _rng.randf_range(5.0, 7.2),
						Color(0.44, 0.34, 0.60, 1.0), Color(0.66, 0.50, 0.78, 1.0), Color(0.68, 0.58, 0.54, 1.0))
			BiomeId.THICKET:
				if _rng.randf() < 0.32:
					var mossy := _rng.randf() < 0.55
					var m_amt := _rng.randf_range(0.48, 0.76) if mossy else 0.0
					_add_ghibli_rock_cluster(parent, "ThicketMossRock_%d" % idx, pos, _rng.randf_range(1.00, 2.45),
						mossy, Color(0.76, 0.73, 0.66, 1.0), moss_mid, moss_tip, m_amt)
				else:
					_add_stylized_tree_prop(parent, "ResinTree_%d" % idx, pos, _rng.randf_range(5.2, 7.4),
						Color(0.66, 0.60, 0.24, 1.0), Color(0.90, 0.78, 0.34, 1.0), Color(0.78, 0.60, 0.44, 1.0))
			_:
				if _rng.randf() < 0.34:
					_add_stylized_tree_prop(parent, "HighlandTree_%d" % idx, pos, _rng.randf_range(4.8, 6.8),
						Color(0.46, 0.66, 0.44, 1.0), Color(0.74, 0.84, 0.52, 1.0), Color(0.80, 0.68, 0.58, 1.0))
				else:
					var mossy := _rng.randf() < 0.45
					var m_amt := _rng.randf_range(0.36, 0.62) if mossy else 0.0
					_add_ghibli_rock_cluster(parent, "HighlandRock_%d" % idx, pos, _rng.randf_range(1.25, 3.20),
						mossy, Color(0.70, 0.72, 0.75, 1.0), moss_mid, moss_tip, m_amt)
	else:
		match biome:
			BiomeId.CLEARING, BiomeId.GROVE:
				var r_pick := _rng.randf()
				if r_pick < 0.45:
					_add_stylized_tree_prop(parent, "CrystalTree_%d" % idx, pos, _rng.randf_range(5.4, 7.6),
						Color(0.16, 0.34, 0.48, 1.0), Color(0.32, 0.56, 0.68, 1.0), Color(0.42, 0.45, 0.58, 1.0))
				elif r_pick < 0.78:
					var mossy := _rng.randf() < 0.55
					var m_amt := _rng.randf_range(0.46, 0.74) if mossy else 0.0
					_add_ghibli_rock_cluster(parent, "CrystalMossRock_%d" % idx, pos, _rng.randf_range(1.00, 2.60),
						mossy, Color(0.64, 0.69, 0.78, 1.0), moss_mid, moss_tip, m_amt)
				else:
					_add_ruin_pillar_prop(parent, "RuinPillar_%d" % idx, pos, _rng.randf_range(2.6, 4.6))
			BiomeId.THICKET:
				if _rng.randf() < 0.38:
					var mossy := _rng.randf() < 0.58
					var m_amt := _rng.randf_range(0.52, 0.78) if mossy else 0.0
					_add_ghibli_rock_cluster(parent, "TealMossRock_%d" % idx, pos, _rng.randf_range(0.95, 2.50),
						mossy, Color(0.66, 0.70, 0.74, 1.0), moss_mid, moss_tip, m_amt)
				else:
					_add_stylized_tree_prop(parent, "MossTree_%d" % idx, pos, _rng.randf_range(5.0, 7.2),
						Color(0.15, 0.38, 0.42, 1.0), Color(0.30, 0.58, 0.56, 1.0), Color(0.44, 0.44, 0.52, 1.0))
			_:
				if _rng.randf() < 0.45:
					_add_ruin_pillar_prop(parent, "RuinPillar_%d" % idx, pos, _rng.randf_range(2.6, 4.6))
				else:
					var mossy_b := _rng.randf() < 0.45
					var m_amt := _rng.randf_range(0.36, 0.60) if mossy_b else 0.0
					_add_ghibli_rock_cluster(parent, "RuinRock_%d" % idx, pos, _rng.randf_range(1.20, 3.15),
						mossy_b, Color(0.62, 0.66, 0.76, 1.0), moss_mid, moss_tip, m_amt)

func grow_planted_tree(parent: Node3D, pos: Vector3, planted := true) -> HarvestableProp:
	var world_rng := _rng
	_rng = RandomNumberGenerator.new()
	_rng.seed = hash(Vector3i((pos * 100.0).round())) ^ world_rng.seed
	var leaf_c := Color("#72ae64") if is_world_a else Color(0.18, 0.40, 0.46, 1.0)
	var tip_c := Color("#a2c770") if is_world_a else Color(0.34, 0.60, 0.62, 1.0)
	var bark_c := Color("#967354") if is_world_a else Color(0.44, 0.46, 0.56, 1.0)
	var tree := _add_stylized_tree_prop(parent, "PlantedTree", pos, _rng.randf_range(5.2, 7.4),
		leaf_c, tip_c, bark_c, planted, false)
	_rng = world_rng
	return tree

func _add_stylized_tree_prop(parent: Node3D, pname: String, pos: Vector3, height: float, leaf_tint: Color, leaf_tip_tint: Color, bark_tint: Color, planted := false, natural := true) -> HarvestableProp:
	if StylizedTreeLibrary.get_variant_count() <= 0:
		return null

	var body: HarvestableProp = HarvestablePropScript.new()
	body.name = pname
	body.position = pos
	body.collision_layer = (1 << 1) | (1 << 4) | (1 << 5)
	body.collision_mask = 0
	body.setup_prop("tree", height, 0.45, leaf_tint, leaf_tip_tint)

	var col := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = 0.55
	cyl.height = height * 0.75
	col.shape = cyl
	col.position = Vector3(0.0, height * 0.375, 0.0)
	body.add_child(col)

	var variant := _rng.randi_range(0, StylizedTreeLibrary.get_variant_count() - 1)
	var tree_mi := StylizedTreeLibrary.create_tree_mesh_instance(variant, height, leaf_tint, leaf_tip_tint, bark_tint)
	tree_mi.rotation_degrees = Vector3(0.0, _rng.randf_range(0.0, 360.0), 0.0)
	body.attach_visual_mesh(tree_mi)
	body.guaranteed_branch = planted
	parent.add_child(body)
	if natural and not planted and is_world_a and Vector2(pos.x,pos.z).length() > 20.0 and (_rng.randf() < 0.07 or int(stats.get("unstable_trees", 0)) == 0):
		body.make_unstable()
		stats["unstable_trees"] = int(stats.get("unstable_trees", 0)) + 1
	# A separate stream keeps the tree layout (and other shared world objects) stable.
	if natural and not planted:
		var bag_rng := RandomNumberGenerator.new()
		bag_rng.seed = hash(Vector3i((pos * 100.0).round())) ^ world_seed ^ 0x424147
		if bag_rng.randf() < TREE_BACKPACK_CHANCE:
			body.hang_backpack(bag_rng.randf_range(-PI, PI))
			stats["old_backpacks"] += 1

	return body

func _add_ghibli_rock_cluster(
		parent: Node3D,
		pname: String,
		pos: Vector3,
		target_scale: float,
		is_mossy: bool,
		rock_tint: Color,
		moss_tint: Color,
		moss_tip_tint: Color,
		moss_amount: float = -1.0) -> void:
	_add_ghibli_rock_prop(parent, pname, pos, target_scale, is_mossy, rock_tint, moss_tint, moss_tip_tint, moss_amount)
	# Frequently tuck a smaller companion boulder beside larger rocks for organic Ghibli clusters
	if target_scale >= 1.45 and _rng.randf() < 0.58:
		var ang := _rng.randf_range(0.0, TAU)
		var sub_scale := target_scale * _rng.randf_range(0.46, 0.68)
		var dist := (target_scale + sub_scale) * 0.36
		var sx := pos.x + cos(ang) * dist
		var sz := pos.z + sin(ang) * dist
		if Vector2(sx, sz).length() >= 9.5 and _can_place(sx, sz, 0.35):
			var spos := Vector3(sx, sample_height(sx, sz), sz)
			_add_ghibli_rock_prop(parent, "%s_Sub" % pname, spos, sub_scale, is_mossy, rock_tint, moss_tint, moss_tip_tint, moss_amount)

func _add_ghibli_rock_prop(
		parent: Node3D,
		pname: String,
		pos: Vector3,
		target_scale: float,
		is_mossy: bool,
		rock_tint: Color,
		moss_tint: Color,
		moss_tip_tint: Color,
		moss_amount: float = -1.0, variation_rng: RandomNumberGenerator = null) -> void:
	var vcount: int = StylizedRockLibraryScript.get_variant_count()
	if vcount <= 0:
		return
	var rng := variation_rng if variation_rng != null else _rng
	var variant := rng.randi_range(0, vcount - 1)
	var rock_mi: MeshInstance3D = StylizedRockLibraryScript.create_rock_mesh_instance(
		variant, target_scale, is_mossy, rock_tint, moss_tint, moss_tip_tint, moss_amount)
	var yaw_deg := rng.randf_range(0.0, 360.0)
	rock_mi.rotation_degrees = Vector3(0.0, yaw_deg, 0.0)

	var raw_aabb: AABB = StylizedRockLibraryScript.get_variant_aabb(variant)
	var world_sz: Vector3 = raw_aabb.size * rock_mi.scale
	var col_r := clampf(maxf(world_sz.x, world_sz.z) * 0.42, 0.32, 2.2)
	var col_h := maxf(world_sz.y * 0.88, 0.45)

	var body: HarvestableProp = HarvestablePropScript.new()
	body.name = pname
	# Embed rock slightly (-0.05m) so sloped terrain never reveals a bottom gap
	body.position = Vector3(pos.x, pos.y - 0.05, pos.z)
	body.collision_layer = ((1 << 1) | (1 << 4) | (1 << 5)) if rock_mi.name == "OccluderMesh" else ((1 << 1) | (1 << 4))
	body.collision_mask = 0
	body.setup_prop("rock", world_sz.y, maxf(0.0, col_r - 0.35))

	var col := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = col_r
	cyl.height = col_h
	col.shape = cyl
	col.position = Vector3(0.0, col_h * 0.5, 0.0)
	body.add_child(col)

	body.attach_visual_mesh(rock_mi)
	parent.add_child(body)
	stats["rocks"] = int(stats.get("rocks", 0)) + 1

func _add_ruin_pillar_prop(parent: Node3D, pname: String, pos: Vector3, height: float) -> void:
	var body := StaticBody3D.new()
	body.name = pname
	body.position = pos
	body.collision_layer = (1 << 1) | (1 << 5)
	body.collision_mask = 0

	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(1.1, height, 1.1)
	col.shape = bs
	col.position = Vector3(0, height * 0.5, 0)
	body.add_child(col)

	var mi := MeshInstance3D.new()
	mi.name = "OccluderMesh"
	var bm := BoxMesh.new()
	bm.size = Vector3(1.1, height, 1.1)
	mi.mesh = bm
	mi.position = Vector3(0, height * 0.5, 0)
	mi.material_override = _make_collapse_mat(Color(0.46, 0.44, 0.58))
	body.add_child(mi)
	parent.add_child(body)

# --- Chunked NavigationMesh Parsing & Baking ---

func _make_chunk_nav_mesh(cx: int, cz: int) -> NavigationMesh:
	var nav_mesh := NavigationMesh.new()
	nav_mesh.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nav_mesh.geometry_collision_mask = (1 << 0) | (1 << 1)
	nav_mesh.cell_size = NAV_CELL_SIZE
	nav_mesh.cell_height = 0.25
	# Sample interior heights every two metres, retaining the finer walkable contour.
	nav_mesh.detail_sample_distance = 8.0
	nav_mesh.agent_radius = NAV_CELL_SIZE * 2.0
	nav_mesh.agent_height = 1.25
	nav_mesh.agent_max_climb = 0.5
	nav_mesh.agent_max_slope = 45.0
	nav_mesh.border_size = NAV_BORDER_SIZE

	var x0 := -radius + float(cx) * chunk_size
	var z0 := -radius + float(cz) * chunk_size
	nav_mesh.filter_baking_aabb = AABB(
		Vector3(x0 - NAV_BORDER_SIZE, -4.0, z0 - NAV_BORDER_SIZE),
		Vector3(chunk_size + NAV_BORDER_SIZE * 2.0, 14.0, chunk_size + NAV_BORDER_SIZE * 2.0)
	)
	return nav_mesh

func _parse_nav_obstacles(world_root: Node3D, persistent_base: Node3D) -> NavigationMeshSourceGeometryData3D:
	var dummy_mesh := NavigationMesh.new()
	dummy_mesh.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	dummy_mesh.geometry_collision_mask = (1 << 1)

	var source_geo := NavigationMeshSourceGeometryData3D.new()
	# Bake the route through the pressure gate. Its live collision controls access.
	var gate_layers := {}
	for site in courtyards:
		var gate := site.root.get_node("Gate") as CollisionObject3D
		gate_layers[gate] = gate.collision_layer
		gate.collision_layer = 0
	for gate: CollisionObject3D in _extra_gates:
		if is_instance_valid(gate):
			gate_layers[gate] = gate.collision_layer
			gate.collision_layer = 0
	NavigationServer3D.parse_source_geometry_data(dummy_mesh, source_geo, world_root)
	for gate: CollisionObject3D in gate_layers:
		gate.collision_layer = gate_layers[gate]

	_base_obstacles = _parse_base_obstacles(persistent_base)
	source_geo.merge(_base_obstacles)
	return source_geo

func _parse_base_obstacles(persistent_base: Node3D) -> NavigationMeshSourceGeometryData3D:
	var source := NavigationMeshSourceGeometryData3D.new()
	if not is_instance_valid(persistent_base):
		return source
	var filter := NavigationMesh.new()
	filter.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	filter.geometry_collision_mask = 3
	var door := persistent_base.get_node_or_null("DoorBarrier") as CollisionObject3D
	var layer := door.collision_layer if door != null else 0
	if door != null:
		door.collision_layer = 0
	NavigationServer3D.parse_source_geometry_data(filter, source, persistent_base)
	if door != null:
		door.collision_layer = layer
	return source

func _nav_chunk_geometry(cx: int, cz: int, obstacles: NavigationMeshSourceGeometryData3D) -> NavigationMeshSourceGeometryData3D:
	var key := Vector2i(cx, cz)
	if not _nav_floor_faces.has(key):
		_nav_floor_faces[key] = _ground_faces(cx, cz, true)
	var faces := _nav_floor_faces[key]
	if faces.is_empty():
		return null
	var source := NavigationMeshSourceGeometryData3D.new()
	source.add_faces(faces, Transform3D.IDENTITY)
	source.merge(obstacles)
	return source

# Recast can emit overlapping detail triangles, even within a single chunk.
# Check exact coincident edges before registering the mesh with the map.
func _has_overlapping_nav_edges(nav_mesh: NavigationMesh) -> bool:
	var vertices := nav_mesh.vertices
	var vertex_ids := {}
	var keys := PackedInt32Array()
	keys.resize(vertices.size())
	for i in vertices.size():
		var vertex := vertices[i]
		if not vertex_ids.has(vertex):
			vertex_ids[vertex] = i
		keys[i] = vertex_ids[vertex]
	var edge_counts := {}
	for i in nav_mesh.get_polygon_count():
		var polygon := nav_mesh.get_polygon(i)
		for j in polygon.size():
			var a := keys[polygon[j]]
			var b := keys[polygon[(j + 1) % polygon.size()]]
			var edge := Vector2i(mini(a, b), maxi(a, b))
			var count: int = edge_counts.get(edge, 0) + 1
			if count > 2:
				return true
			edge_counts[edge] = count
	return false

func _bake_nav_chunk(nav_grp: Node3D, cx: int, cz: int, source_geo: NavigationMeshSourceGeometryData3D) -> void:
	var geometry := _nav_chunk_geometry(cx, cz, source_geo)
	if geometry == null:
		return
	_add_nav_region(nav_grp, cx, cz, _bake_prepared_chunk(cx, cz, geometry))

func _bake_prepared_chunk(cx: int, cz: int, geometry: NavigationMeshSourceGeometryData3D) -> NavigationMesh:
	var nav_mesh := _make_chunk_nav_mesh(cx, cz)
	NavigationServer3D.bake_from_source_geometry_data(nav_mesh, geometry)
	if _has_overlapping_nav_edges(nav_mesh):
		var retry := _make_chunk_nav_mesh(cx, cz)
		retry.detail_sample_max_error = 2.0
		NavigationServer3D.bake_from_source_geometry_data(retry, geometry)
		if retry.get_polygon_count() > 0 and not _has_overlapping_nav_edges(retry):
			nav_mesh = retry
	return nav_mesh

func _bake_nav_mesh_async(tree: SceneTree, nav_mesh: NavigationMesh, geometry: NavigationMeshSourceGeometryData3D) -> void:
	var done := [false]
	NavigationServer3D.bake_from_source_geometry_data_async(nav_mesh, geometry, func(): done[0] = true)
	while not done[0]:
		await tree.process_frame

func _precompute_nav_floor_faces_sync() -> void:
	var total_chunks := chunk_grid * chunk_grid
	var computed: Array = []
	computed.resize(total_chunks)
	var worker := func(idx: int) -> void:
		var cx := idx % chunk_grid
		var cz := idx / chunk_grid
		computed[idx] = _ground_faces(cx, cz, true)
	var task_id := WorkerThreadPool.add_group_task(worker, total_chunks, _terrain_worker_count(), true, "PrecomputeNavFacesSync")
	WorkerThreadPool.wait_for_group_task_completion(task_id)
	for idx in range(total_chunks):
		var cx := idx % chunk_grid
		var cz := idx / chunk_grid
		_nav_floor_faces[Vector2i(cx, cz)] = computed[idx]

func _bake_all_nav_chunks_concurrent_async(
	tree: SceneTree,
	nav_grp: Node3D,
	source_geo: NavigationMeshSourceGeometryData3D,
	progress_cb: Callable
) -> void:
	var total_chunks := chunk_grid * chunk_grid
	var computed: Array = []
	computed.resize(total_chunks)
	var worker := func(idx: int) -> void:
		var cx := idx % chunk_grid
		var cz := idx / chunk_grid
		computed[idx] = _ground_faces(cx, cz, true)
	var faces_task := WorkerThreadPool.add_group_task(worker, total_chunks, _terrain_worker_count(), true, "PrecomputeNavFacesAsync")
	while not WorkerThreadPool.is_group_task_completed(faces_task):
		await tree.process_frame
	WorkerThreadPool.wait_for_group_task_completion(faces_task)
	for idx in range(total_chunks):
		var cx := idx % chunk_grid
		var cz := idx / chunk_grid
		_nav_floor_faces[Vector2i(cx, cz)] = computed[idx]

	var baked_meshes: Array = []
	baked_meshes.resize(total_chunks)
	var active: Array[Dictionary] = []
	var next_idx := 0
	var baked := 0

	while next_idx < total_chunks or not active.is_empty():
		while next_idx < total_chunks and active.size() < NAV_CONCURRENCY:
			var idx := next_idx
			next_idx += 1
			var cx := idx % chunk_grid
			var cz := idx / chunk_grid
			var geometry := _nav_chunk_geometry(cx, cz, source_geo)
			if geometry == null:
				baked += 1
				continue
			var nav_mesh := _make_chunk_nav_mesh(cx, cz)
			var done_flag := [false]
			NavigationServer3D.bake_from_source_geometry_data_async(nav_mesh, geometry, func(): done_flag[0] = true)
			active.append({
				"idx": idx,
				"cx": cx,
				"cz": cz,
				"geometry": geometry,
				"nav_mesh": nav_mesh,
				"done": done_flag,
				"is_retry": false,
			})

		if active.is_empty():
			break

		await tree.process_frame

		var finished_this_frame := false
		var still_active: Array[Dictionary] = []
		for job in active:
			if not job["done"][0]:
				still_active.append(job)
				continue
			if not job["is_retry"] and _has_overlapping_nav_edges(job["nav_mesh"]):
				var retry := _make_chunk_nav_mesh(job["cx"], job["cz"])
				retry.detail_sample_max_error = 2.0
				var retry_done := [false]
				job["retry_mesh"] = retry
				job["done"] = retry_done
				job["is_retry"] = true
				NavigationServer3D.bake_from_source_geometry_data_async(retry, job["geometry"], func(): retry_done[0] = true)
				still_active.append(job)
				continue
			var final_mesh: NavigationMesh = job["nav_mesh"]
			if job["is_retry"]:
				var retry: NavigationMesh = job["retry_mesh"]
				if retry.get_polygon_count() > 0 and not _has_overlapping_nav_edges(retry):
					final_mesh = retry
			baked_meshes[job["idx"]] = final_mesh
			baked += 1
			finished_this_frame = true
		active = still_active

		if finished_this_frame:
			var p := 0.56 + 0.40 * (float(baked) / float(total_chunks))
			_emit_progress(progress_cb, p, "正在烘焙分块导航网格 (%d/%d)..." % [baked, total_chunks])

	for idx in range(total_chunks):
		var mesh: NavigationMesh = baked_meshes[idx]
		if mesh != null:
			var cx := idx % chunk_grid
			var cz := idx / chunk_grid
			_add_nav_region(nav_grp, cx, cz, mesh)

func _bake_nav_chunk_async(tree: SceneTree, cx: int, cz: int, source_geo: NavigationMeshSourceGeometryData3D) -> NavigationMesh:
	var geometry := _nav_chunk_geometry(cx, cz, source_geo)
	if geometry == null:
		return null
	var nav_mesh := _make_chunk_nav_mesh(cx, cz)
	await _bake_nav_mesh_async(tree, nav_mesh, geometry)
	if _has_overlapping_nav_edges(nav_mesh):
		var retry := _make_chunk_nav_mesh(cx, cz)
		retry.detail_sample_max_error = 2.0
		await _bake_nav_mesh_async(tree, retry, geometry)
		if retry.get_polygon_count() > 0 and not _has_overlapping_nav_edges(retry):
			nav_mesh = retry
	return nav_mesh

func _add_nav_region(nav_grp: Node3D, cx: int, cz: int, nav_mesh: NavigationMesh) -> void:
	var region_name := "NavChunk_%d_%d" % [cx, cz]
	var region := nav_grp.get_node_or_null(NodePath(region_name)) as NavigationRegion3D
	if region != null:
		region.navigation_mesh = nav_mesh
		return
	region = NavigationRegion3D.new()
	region.name = region_name
	region.navigation_mesh = nav_mesh
	nav_grp.add_child(region)
