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
const PondField = preload("res://scripts/world/pond_field.gd")
const AncientCourtyard = preload("res://scripts/world/ancient_courtyard.gd")
const RuinRelief = preload("res://scripts/world/ruin_relief.gd")
const PondReeds = preload("res://scripts/world/pond_reeds.gd")
const TreasureChest = preload("res://scripts/world/treasure_chest.gd")
const WATER_LEVEL := PondField.LEVEL
const WORLD_SIZE: float = WorldDefinition.WORLD_DIAMETER
const HALF_WORLD: float = WorldDefinition.WORLD_RADIUS
const CHUNK_GRID: int = 8
const CHUNK_SIZE: float = WORLD_SIZE / CHUNK_GRID
const NAV_CELL_SIZE: float = 0.25
const NAV_BORDER_SIZE: float = 1.0 # 4 * NAV_CELL_SIZE (binary-exact)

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
# Replicas reserve the same placements and consume the same RNG draws.
var spawn_ground_pickup_bodies := true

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
	ponds.begin(world_seed, radius, turf_map.rim.area_m2 * world_def.pond_area_share)
	courtyards.clear()
	reliefs.clear()
	_relief_faces.clear()
	_nav_floor_faces.clear()
	_forest_districts.clear()
	_site_ground_to_local.clear()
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
	ponds.fill_area(world_seed, radius, island_area * world_def.pond_area_share, courtyards)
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
	turf_map.set_stone_floors(courtyards)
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
	_max_placed_radius = 0.0
	stats = {
		"seed": world_seed,
		"island_area_m2": island_area, "field_area_m2": _field_area,
		"water_area_m2": water_area, "ponds": ponds.basins.size(),
		"courtyard_area_m2": court_area, "courtyards": courtyards.size(),
		"chunks": chunk_grid * chunk_grid,
		"resources": 0,
		"props": 0,
		"rocks": 0,
		"pebbles": 0,
		"hazards": 0,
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
		return WATER_LEVEL - level * PondField.PondBlocks.STEP_HEIGHT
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
		return "水洼"
	if is_world_a:
		match biome_id:
			BiomeId.CLEARING: return "着陆林间空地"
			BiomeId.GROVE: return "荧光菌林"
			BiomeId.THICKET: return "琥珀树脂林"
			BiomeId.HIGHLAND: return "晶簇高地"
			BiomeId.HAZARD_BOG: return "腐蚀孢子沼"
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
		"pond":
			for basin in ponds.basins:
				if water_depth(basin.center.x, basin.center.y) > 0.0:
					points.append(basin.center)
		"ore", "thicket":
			var district := ORE_DISTRICT_NAME if kind == "ore" else THORN_DISTRICT_NAME
			for center: Vector2 in _forest_districts:
				if _forest_districts[center] == district:
					points.append(center)
	return points

func build_world_sync(parent_container: Node3D, persistent_base: Node3D = null, bake_nav: bool = true) -> Node3D:
	var root := _create_world_scaffold()
	parent_container.add_child(root)

	var terrain_grp := root.get_node("TerrainChunks") as Node3D
	var terrain_mat := _make_terrain_mat()
	_build_ponds_and_relief(root, terrain_mat)
	for cz in range(chunk_grid):
		for cx in range(chunk_grid):
			terrain_grp.add_child(_build_terrain_chunk(cx, cz, terrain_mat))

	_populate_biomes(root)
	_build_grass_field(root)
	_build_grass_fringes(root)

	if bake_nav and parent_container.is_inside_tree():
		var source_geo := _parse_nav_obstacles(root, persistent_base)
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
	var done_chunks := 0

	for cz in range(chunk_grid):
		for cx in range(chunk_grid):
			terrain_grp.add_child(_build_terrain_chunk(cx, cz, terrain_mat))
			done_chunks += 1
			if done_chunks % 2 == 0 or done_chunks == total_chunks:
				var p := 0.08 + 0.27 * (float(done_chunks) / float(total_chunks))
				_emit_progress(progress_cb, p, "正在生成大世界地形与群系地表 (%d/%d)..." % [done_chunks, total_chunks])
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
	var baked := 0
	for cz in range(chunk_grid):
		for cx in range(chunk_grid):
			var mesh := await _bake_nav_chunk_async(tree, cx, cz, source_geo)
			if mesh != null:
				_add_nav_region(nav_grp, cx, cz, mesh)
			baked += 1
			var p := 0.56 + 0.40 * (float(baked) / float(total_chunks))
			_emit_progress(progress_cb, p, "正在烘焙分块导航网格 (%d/%d)..." % [baked, total_chunks])
			await tree.process_frame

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

func _build_terrain_chunk(cx: int, cz: int, terrain_mat: Material) -> StaticBody3D:
	var x0 := -radius + float(cx) * chunk_size
	var z0 := -radius + float(cz) * chunk_size
	var faces := _ground_faces(cx, cz, false)
	var origin := Vector3(x0, 0.0, z0)
	for i in range(faces.size()):
		faces[i] -= origin
	var step_h := art_style.grass_step_height if art_style != null else 0.06
	var excluded := _relief_faces
	var visual_mesh := turf_map.build_stepped_terrain_mesh(x0, z0, chunk_size, chunk_size, step_h, _land_height, excluded)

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
							h -= 2.6 * (1.0 - smoothstep(0.0, 1.15, ponds.fraction_at(p.x, p.y)))
						corners.append(Vector3(p.x, h, p.y))
					faces.append_array(PondField.PondBlocks.vertices(corners[0], corners[1], corners[2], corners[3]))
				continue
			var corners := PackedVector3Array()
			for delta: Vector2i in PondField.PondBlocks.CORNERS:
				var k := key + delta
				var p := ponds.blocks.corner(k)
				var h := _ground_heights[k.y * stride + k.x]
				if nav_proxy:
					var r := ponds.fraction_at(p.x, p.y)
					h -= 2.6 * (1.0 - smoothstep(0.0, 1.15, r))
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
	for site in courtyards:
		site.build(props_grp, sample_height)
		res_idx += _populate_courtyard(site)
		hazards += 2 + site.trap_sockets.size()
	if is_world_a:
		res_idx += _populate_forest_districts(root)
	var site_props := _place_ruin_site(props_grp)
	var prop_idx := 0
	var starter_counts := {"mat_crystal": 0, "mat_resin": 0, "mat_gel": 0, "mat_moss": 0, "mat_wood": 0}

	# Give the common field its own stream so changing rare sites does not reroll every tree.
	_rng.seed = world_seed ^ 0x4649454c
	# A 16 m cell halves populated sites after clearance checks; veins keep their local clusters.
	var cell := sqrt(10000.0 / (WorldDefinition.BIOME_SITES_PER_HA * maxf(0.001, world_def.resource_richness)))
	var min_coord := -radius + 8.0
	var max_coord := radius - 8.0
	var gy := min_coord
	while gy <= max_coord and world_def.resource_richness > 0.0:
		var gx := min_coord
		while gx <= max_coord:
			var cx := gx + _rng.randf_range(-3.8, 3.8)
			var cz := gy + _rng.randf_range(-3.8, 3.8)
			var r := Vector2(cx, cz).length()
			if r >= 9.5 and r <= radius - 6.0:
				var biome := sample_biome(cx, cz)
				var b_name := get_biome_name(biome)
				stats["biomes"][b_name] = int(stats["biomes"].get(b_name, 0)) + 1

				var cluster_val := (_cluster_noise.get_noise_2d(cx, cz) + 1.0) * 0.5
				# Non-uniform biome clustering: only spawn a resource vein where cluster noise peaks
				var threshold := 0.44 if biome == BiomeId.HIGHLAND or biome == BiomeId.HAZARD_BOG else 0.48
				if cluster_val >= threshold:
					var item_id := _pick_biome_resource(biome)
					var cluster_size := _rng.randi_range(2, 4)
					for _k in range(cluster_size):
						var ox := cx + _rng.randf_range(-3.2, 3.2)
						var oz := cz + _rng.randf_range(-3.2, 3.2)
						if _can_place(ox, oz, 1.65):
							var oy := sample_height(ox, oz)
							var yld := _rng.randi_range(3, 5)
							var pull := _random_pull_dir()
							res_idx += 1
							_spawn_resource_node(res_grp, "%s_%d" % [item_id, res_idx], item_id, yld, Vector3(ox, oy, oz), pull)
							_record_placed(ox, oz, 1.35)
							if Vector2(ox, oz).length() <= 28.0 and starter_counts.has(item_id):
								starter_counts[item_id] = int(starter_counts[item_id]) + 1

				# Red hazard zones disabled in generated worlds

				# Biome ecological props (giant mushrooms, resin trees, ruin pillars/spires)
				var prop_chance := 0.72 if biome == BiomeId.GROVE else (0.58 if biome == BiomeId.THICKET else 0.50)
				if _rng.randf() < prop_chance:
					var prop_count := 2 if biome == BiomeId.GROVE else 1
					for _p in range(prop_count):
						var px := cx + _rng.randf_range(-4.2, 4.2)
						var pz := cz + _rng.randf_range(-4.2, 4.2)
						if Vector2(px, pz).length() >= 10.5 and _can_place(px, pz, 2.2):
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

	_populate_pond_edges(props_grp)

	# 3. Scattered pickable ground pebbles/gravel outside the ship radius
	_spawn_ground_pebbles(root)

	stats["bubble_fruit"] = _spawn_bubble_fruit(res_grp)
	stats["resources"] = res_idx
	stats["props"] = prop_idx + site_props
	stats["hazards"] = hazards

func _spawn_bubble_fruit(parent: Node3D) -> int:
	# Use the actual deformed wet columns so roots meet the collision floor.
	var rng := RandomNumberGenerator.new()
	if world_def.resource_richness <= 0.0:
		return 0
	var step := ponds.blocks.spacing
	var count := 0
	for pond_index in ponds.blocks.by_pond.size():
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

func _populate_courtyard(site: AncientCourtyard) -> int:
	var court := site.root
	var altar := preload("res://scripts/world/cognition_altar.gd").new()
	altar.name = "CognitionAltar"
	altar.position = site.local_ground(AncientCourtyard.ALTAR, sample_height)
	court.add_child(altar)
	var chest := preload("res://scenes/world/treasure_chest.tscn").instantiate() as TreasureChest
	chest.name = "GalleryChest"
	chest.position = site.local_ground(AncientCourtyard.CHEST, sample_height)
	chest.ground_tint = _grass_gradient.sample(0.42)
	court.add_child(chest)
	for i in site.chest_sockets.size():
		var annex_chest := preload("res://scenes/world/treasure_chest.tscn").instantiate() as TreasureChest
		annex_chest.name = "OutlyingChest%d" % i
		annex_chest.position = site.local_ground(site.chest_sockets[i], sample_height)
		annex_chest.ground_tint = chest.ground_tint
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
	for patch in range(ores + thorns):
		var is_ore := patch < ores
		var center := Vector2.INF
		for attempt in 120:
			var outer := minf(64.0, radius - 10.0) if patch == 0 or patch == ores else radius - 10.0
			var distance := sqrt(_rng.randf_range(minf(28.0, outer)**2, outer**2))
			var candidate := Vector2.from_angle(_rng.randf_range(-PI,PI))*distance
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

func _place_ruin_site(parent: Node3D) -> int:
	_site_ground_to_local.clear()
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
	return placed

func _place_portal_pair(parent: Node3D, rng: RandomNumberGenerator, index: int, area_band: Vector2, angles: Vector2) -> int:
	var yaw := rng.randf_range(-PI, PI)
	var chest_offset := Vector2(3.15, 1.80).rotated(-yaw)
	var origin := _find_ruin_site(rng, chest_offset, area_band, angles)
	if not origin.is_finite():
		push_warning("No dry, level ruin site for world seed %d" % world_seed)
		return 0
	var chest_pos := origin + chest_offset
	var ruin := preload("res://scenes/world/portal_ruin.tscn").instantiate() as Node3D
	ruin.name = "PortalRuin" if index == 0 else "PortalRuin%d" % index
	ruin.rotation.y = yaw
	ruin.position = Vector3(origin.x, _site_ground(origin), origin.y)
	parent.add_child(ruin)
	var masonry := ruin.get_node("Model/Stonework") as MeshInstance3D
	var grass := _grass_gradient
	if terrain_material != null:
		var ramp := terrain_material.get_shader_parameter("grass_color_ramp") as GradientTexture1D
		if ramp != null and ramp.gradient != null:
			grass = ramp.gradient
	masonry.set_instance_shader_parameter("moss_root", grass.sample(0.21))
	masonry.set_instance_shader_parameter("moss_tip", grass.sample(0.87))
	if world_def != null:
		masonry.set_instance_shader_parameter("fieldstone", world_def.rock_color.lerp(Color("#c0bba6"), 0.52))
	var chest := preload("res://scenes/world/treasure_chest.tscn").instantiate() as TreasureChest
	chest.name = "TreasureChest" if index == 0 else "TreasureChest%d" % index
	chest.contains_forest_loot = is_world_a
	chest.ground_tint = grass.sample(0.5)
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
	return false

func _populate_pond_edges(props_grp: Node3D) -> void:
	# Tuck clusters of stone into the beds and shallows so their silhouettes
	# remain visible through the refracting surface.
	var reed_material := ShaderMaterial.new()
	reed_material.shader = preload("res://shaders/pond_reeds.gdshader")
	for index in range(ponds.basins.size()):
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

func _pick_biome_resource(biome: int) -> String:
	var roll := _rng.randf()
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

func _random_pull_dir() -> Vector2:
	var dirs := [Vector2(0, -1), Vector2(1, 0), Vector2(-1, 0), Vector2(0.7, -0.7), Vector2(-0.7, -0.7)]
	return dirs[_rng.randi_range(0, dirs.size() - 1)]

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

func _spawn_resource_node(parent: Node3D, node_name: String, item_id: String, yld: int, pos: Vector3, pull_dir: Vector2) -> void:
	var rn := ResourceNode.new()
	rn.name = node_name
	rn.item_id = item_id
	rn.max_yield = yld
	rn.pull_direction = pull_dir
	rn.position = pos
	rn.set_visual_yaw(_rng.randf_range(0.0, TAU))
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
		pickups_grp = Node3D.new()
		pickups_grp.name = "GroundPickups"
		root.add_child(pickups_grp)

	var target_count := world_def.field_count(_field_area, WorldDefinition.LOOSE_PEBBLES_PER_HA)
	var spawned := 0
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
						Color(0.28, 0.64, 0.72, 1.0), Color(0.56, 0.88, 0.90, 1.0), Color(0.68, 0.70, 0.82, 1.0))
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
						Color(0.26, 0.68, 0.60, 1.0), Color(0.52, 0.88, 0.74, 1.0), Color(0.70, 0.66, 0.62, 1.0))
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
	var tree := _add_stylized_tree_prop(parent, "PlantedTree", pos, _rng.randf_range(5.2, 7.4),
		Color("#72ae64"), Color("#a2c770"), Color("#967354"), planted, false)
	_rng = world_rng
	return tree

func _add_stylized_tree_prop(parent: Node3D, pname: String, pos: Vector3, height: float, leaf_tint: Color, leaf_tip_tint: Color, bark_tint: Color, planted := false, allow_random_unstable := true) -> HarvestableProp:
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
	if allow_random_unstable and not planted and is_world_a and Vector2(pos.x,pos.z).length() > 20.0 and (_rng.randf() < 0.07 or int(stats.get("unstable_trees", 0)) == 0):
		body.make_unstable()
		stats["unstable_trees"] = int(stats.get("unstable_trees", 0)) + 1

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
