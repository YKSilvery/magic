class_name GrassField
extends Node3D

# ==============================================================================
# Chunked Distance-Culled Crossed-Card Pixel-Art Ground Plants
# - Replaces spiky swaying 3D grass blades with cozy 3-card crossed quads.
# - 3 procedural 24x24 palette-encoded pixel-art plant variants in one atlas:
#     0 = Lush grass clump (草丛)
#     1 = White blossoms with golden-yellow centers (白花黄芯丛)
#     2 = Colored wildflower cluster (彩色小花丛)
# - Dynamically adapts each plant cluster's foliage palette to the exact local
#   grass color ramp underneath its roots (from TurfMap / terrain_material),
#   with per-plant-type tint & tip adjustments.
# - Splits the circular world into 16m x 16m MultiMesh chunks.
# - All colors, turf adaptation, ground blending, ratios, scale, and subtle wind
#   are @export'd both on GrassField and via FoliageCardConfig (.tres presets).
# ==============================================================================

const CHUNK_SIZE: float = 16.0
const GRID_DIVS: int = int(WorldDefinition.WORLD_DIAMETER / CHUNK_SIZE)
const HALF_WORLD: float = WorldDefinition.WORLD_RADIUS
const DEFAULT_VISIBLE_RADIUS: float = 19.0
const CHUNK_HALF_DIAG: float = 11.35

const TILE_SIZE: int = 24
const VARIANT_GRASS: int = 0
const VARIANT_FLOWER_1: int = 1
const VARIANT_FLOWER_2: int = 2

const WORLD_A_CONFIG_PATH: String = "res://assets/materials/foliage_cards_world_a.tres"
const WORLD_B_CONFIG_PATH: String = "res://assets/materials/foliage_cards_world_b.tres"
const FOLIAGE_SHADER_PATH: String = "res://shaders/foliage_card.gdshader"
const FoliageCardConfigScript = preload("res://scripts/world/foliage_card_config.gd")

const TURF_SHARED_UNIFORMS: Array[StringName] = [
	&"tile_value_tex",
	&"grass_color_ramp",
	&"world_size",
	&"tile_size",
	&"dirt_threshold",
	&"noise_seed_offset",
	&"world_pixel_density",
	&"edge_noise_scale",
	&"edge_breakup_strength",
	&"hf_breakup_scale",
	&"hf_island_strength",
]

@export var config: FoliageCardConfigScript = null:
	set(value):
		if config != null and config.changed.is_connected(_on_config_changed):
			config.changed.disconnect(_on_config_changed)
		config = value
		if config != null:
			if not config.changed.is_connected(_on_config_changed):
				config.changed.connect(_on_config_changed)
			_sync_from_config(config)
		apply_material_params()

@export_group("Turf Ramp Adaptation")
@export_range(0.0, 1.0, 0.01) var turf_adapt_strength: float = 0.90:
	set(v):
		turf_adapt_strength = v
		apply_material_params()

@export var grass_clump_foliage_tint: Color = Color(0.98, 1.02, 0.94, 1.0):
	set(v):
		grass_clump_foliage_tint = v
		apply_material_params()

@export var grass_clump_tip_warmth: Color = Color(1.12, 1.08, 0.84, 1.0):
	set(v):
		grass_clump_tip_warmth = v
		apply_material_params()

@export_range(0.0, 0.5, 0.01) var grass_clump_tip_lift: float = 0.20:
	set(v):
		grass_clump_tip_lift = v
		apply_material_params()

@export var flower1_foliage_tint: Color = Color(0.84, 0.94, 0.92, 1.0):
	set(v):
		flower1_foliage_tint = v
		apply_material_params()

@export_range(0.0, 0.5, 0.01) var flower1_tip_lift: float = 0.10:
	set(v):
		flower1_tip_lift = v
		apply_material_params()

@export var flower2_foliage_tint: Color = Color(1.04, 1.06, 0.88, 1.0):
	set(v):
		flower2_foliage_tint = v
		apply_material_params()

@export_range(0.0, 0.5, 0.01) var flower2_tip_lift: float = 0.16:
	set(v):
		flower2_tip_lift = v
		apply_material_params()

@export_range(0.0, 0.5, 0.01) var flower_env_adapt_strength: float = 0.12:
	set(v):
		flower_env_adapt_strength = v
		apply_material_params()

@export_group("Grass Colors (Fallback / Blend)")
@export var grass_base_color: Color = Color(0.32, 0.52, 0.38, 1.0):
	set(v):
		grass_base_color = v
		apply_material_params()

@export var grass_mid_color: Color = Color(0.46, 0.68, 0.41, 1.0):
	set(v):
		grass_mid_color = v
		apply_material_params()

@export var grass_tip_color: Color = Color(0.66, 0.83, 0.44, 1.0):
	set(v):
		grass_tip_color = v
		apply_material_params()

@export var grass_alt_tip_color: Color = Color(0.54, 0.78, 0.48, 1.0):
	set(v):
		grass_alt_tip_color = v
		apply_material_params()

@export_group("Flower 1 (White & Yellow)")
@export var flower1_petal_color: Color = Color(0.98, 0.97, 0.91, 1.0):
	set(v):
		flower1_petal_color = v
		apply_material_params()

@export var flower1_center_color: Color = Color(0.98, 0.78, 0.20, 1.0):
	set(v):
		flower1_center_color = v
		apply_material_params()

@export_group("Flower 2 (Colored Wildflower)")
@export var flower2_petal_color: Color = Color(0.96, 0.57, 0.62, 1.0):
	set(v):
		flower2_petal_color = v
		apply_material_params()

@export var flower2_center_color: Color = Color(0.99, 0.86, 0.36, 1.0):
	set(v):
		flower2_center_color = v
		apply_material_params()

@export_group("Ground Blending & AO")
@export var ground_blend_color: Color = Color(0.42, 0.60, 0.43, 1.0):
	set(v):
		ground_blend_color = v
		apply_material_params()

@export_range(0.0, 1.0, 0.01) var ground_blend_strength: float = 0.45:
	set(v):
		ground_blend_strength = v
		apply_material_params()

@export_range(0.05, 0.65, 0.01) var ground_blend_height: float = 0.34:
	set(v):
		ground_blend_height = v
		apply_material_params()

@export_range(0.0, 0.65, 0.01) var bottom_ao_strength: float = 0.18:
	set(v):
		bottom_ao_strength = v
		apply_material_params()

@export_group("Density & Ratios")
@export_range(0.2, 2.5, 0.05) var density_multiplier: float = 1.0
@export_range(0.0, 10.0, 0.05) var grass_ratio: float = 0.62
@export_range(0.0, 10.0, 0.05) var flower1_ratio: float = 0.24
@export_range(0.0, 10.0, 0.05) var flower2_ratio: float = 0.14
@export_range(0.0, 1.0, 0.05) var flower_patchiness: float = 0.45

@export_group("Scale, Wind & Culling")
@export_range(0.4, 2.0, 0.02) var scale_min: float = 0.78
@export_range(0.5, 2.5, 0.02) var scale_max: float = 1.24
@export_range(0.25, 1.4, 0.02) var card_width: float = 0.64
@export_range(0.25, 1.4, 0.02) var card_height: float = 0.56
@export_range(0.0, 0.15, 0.005) var wind_strength: float = 0.025:
	set(v):
		wind_strength = v
		apply_material_params()

@export_range(0.0, 4.0, 0.05) var wind_speed: float = 1.25:
	set(v):
		wind_speed = v
		apply_material_params()

@export_range(6.0, 50.0, 0.5) var visible_radius: float = DEFAULT_VISIBLE_RADIUS:
	set(v):
		visible_radius = v
		apply_material_params()

@export_range(1.0, 12.0, 0.25) var fade_band: float = 4.5:
	set(v):
		fade_band = v
		apply_material_params()

var _chunks: Dictionary[Vector2i, MultiMeshInstance3D] = {}
var _visible_chunks: Dictionary[Vector2i, MultiMeshInstance3D] = {}
var _card_mesh: ArrayMesh
var _foliage_mat: ShaderMaterial
var _bound_terrain_mat: ShaderMaterial = null
var _last_cull_pos: Vector2 = Vector2(1e9, 1e9)
var total_instances: int = 0
var variant_counts: Dictionary = {"grass": 0, "flower1": 0, "flower2": 0}

static var _cached_atlas_tex: ImageTexture = null


var _grid_divs := GRID_DIVS
var _radius := HALF_WORLD

const FireFront := preload("res://scripts/visual/fire_front.gd")
var _scorch_queue: Array[Dictionary] = []

func scorch(at: Vector3, radius: float) -> void:
	var origin := to_local(at)
	for key in _chunks:
		var center := Vector2(-_radius, -_radius) + (Vector2(key) + Vector2.ONE * 0.5) * CHUNK_SIZE
		if center.distance_to(Vector2(origin.x, origin.z)) > radius + CHUNK_HALF_DIAG:
			continue
		var batch: MultiMesh = _chunks[key].multimesh
		for index in batch.instance_count:
			var tuft := batch.get_instance_transform(index)
			if batch.get_instance_color(index).r < 0.99:
				continue
			var distance := tuft.origin.distance_to(origin)
			var offset := tuft.origin - origin
			var extent := radius * FireFront.edge(atan2(offset.z, offset.x), at)
			if distance <= extent and extent > 0.0:
				# Reserve the tuft without colouring it ahead of the flames.
				batch.set_instance_color(index, Color(0.985, 1, 1))
				var delay := FireFront.DURATION * FireFront.arrival(distance / extent)
				_scorch_queue.append({"batch": batch, "index": index, "tuft": tuft, "time": delay})

func _advance_scorch(delta: float) -> void:
	for index in range(_scorch_queue.size() - 1, -1, -1):
		var entry := _scorch_queue[index]
		entry.time -= delta
		if entry.time > 0.0:
			continue
		var batch: MultiMesh = entry.batch
		var tuft: Transform3D = entry.tuft
		var grass_position := to_global(tuft.origin)
		get_tree().call_group("world_particles", "actor_flames", grass_position, 0.18, 0.6, false)
		tuft.basis = tuft.basis.scaled(Vector3(0.7, 0.15, 0.7))
		batch.set_instance_transform(entry.index, tuft)
		batch.set_instance_color(entry.index, Color("#493325"))
		_scorch_queue.remove_at(index)

func build_for_world(gen: BiomeWorldGenerator, is_world_a: bool, p_seed: int, tufts_per_chunk: int = 110) -> void:
	add_to_group("burnable_grass")
	_scorch_queue.clear()
	_radius = gen.radius
	_grid_divs = ceili(2.0 * _radius / CHUNK_SIZE)
	_clear_chunks()
	if config == null:
		config = _load_or_create_config(is_world_a)
	else:
		_sync_from_config(config)

	_card_mesh = _create_crossed_cards_mesh(card_width, card_height)
	_foliage_mat = _create_foliage_material()
	bind_terrain_material(gen.terrain_material if gen != null else null)
	apply_material_params()

	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed ^ 0x47524153 # "GRAS"
	var seed_off := float(p_seed & 0xFFFF) * 0.013
	total_instances = 0
	variant_counts = {"grass": 0, "flower1": 0, "flower2": 0}

	var count_per_chunk := maxi(1, int(round(float(tufts_per_chunk) * density_multiplier)))

	for cz in range(_grid_divs):
		for cx in range(_grid_divs):
			var x0 := -_radius + float(cx) * CHUNK_SIZE
			var z0 := -_radius + float(cz) * CHUNK_SIZE
			var transforms: Array[Transform3D] = []
			var customs: Array[Color] = []

			for _i in range(count_per_chunk):
				var gx := x0 + rng.randf_range(0.3, CHUNK_SIZE - 0.3)
				var gz := z0 + rng.randf_range(0.3, CHUNK_SIZE - 0.3)

				# Keep ship interior & doorway ramp free of ground plants
				if absf(gx) < 4.3 and absf(gz) < 4.3:
					continue
				if absf(gx) < 1.8 and gz >= 2.5 and gz <= 5.2:
					continue
				if not gen.turf_map.rim.contains(Vector2(gx, gz)):
					continue
				if gen.is_under_ruin_or_chest(Vector2(gx, gz)) or gen.is_on_energy_trench(Vector2(gx, gz)):
					continue
				var cover := gen.get_turf_at(Vector3(gx, 0.0, gz))
				var grassy_joint := cover == TurfMap.TurfType.STONE and gen.turf_map.stone_sample(Vector2(gx, gz)).b > 0.65
				if cover != TurfMap.TurfType.GRASS and not grassy_joint:
					continue

				var biome := gen.sample_biome(gx, gz)
				# Sparse foliage in hazard bogs & highlands, lush in clearing/grove/thicket
				if biome == BiomeWorldGenerator.BiomeId.HAZARD_BOG and rng.randf() < 0.72:
					continue
				if biome == BiomeWorldGenerator.BiomeId.HIGHLAND and rng.randf() < 0.45:
					continue

				var h := gen.sample_height(gx, gz)
				var hx := gen.sample_height(gx + 0.5, gz)
				var hz := gen.sample_height(gx, gz + 0.5)
				if absf(hx - h) > 0.35 or absf(hz - h) > 0.35:
					continue

				var variant := VARIANT_GRASS if grassy_joint else _pick_variant(gx, gz, biome, seed_off, rng)
				match variant:
					VARIANT_GRASS:
						variant_counts["grass"] += 1
					VARIANT_FLOWER_1:
						variant_counts["flower1"] += 1
					_:
						variant_counts["flower2"] += 1

				var yaw := rng.randf_range(0.0, TAU)
				var s_base := rng.randf_range(scale_min, scale_max) * (0.66 if grassy_joint else 1.0)
				# Flowers sit slightly taller & fuller than plain grass clumps
				var s_xz := s_base * (1.04 if variant != VARIANT_GRASS else rng.randf_range(0.92, 1.08))
				var s_y := s_base * (rng.randf_range(0.98, 1.14) if variant != VARIANT_GRASS else rng.randf_range(0.84, 1.06))
				var b := Basis(Vector3.UP, yaw).scaled(Vector3(s_xz, s_y, s_xz))
				transforms.append(Transform3D(b, Vector3(gx, h - 0.02, gz)))

				var phase := rng.randf_range(0.0, TAU)
				var tint_mix := rng.randf()
				var jitter := rng.randf()
				customs.append(Color(float(variant), phase, tint_mix, jitter))

			if transforms.is_empty():
				continue

			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.use_custom_data = true
			mm.mesh = _card_mesh
			mm.instance_count = transforms.size()
			for idx in range(transforms.size()):
				mm.set_instance_transform(idx, transforms[idx])
				mm.set_instance_custom_data(idx, customs[idx])
				mm.set_instance_color(idx, Color.WHITE)

			var mmi := MultiMeshInstance3D.new()
			mmi.name = "FoliageChunk_%d_%d" % [cx, cz]
			mmi.multimesh = mm
			mmi.material_override = _foliage_mat
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.visible = false
			add_child(mmi)

			_chunks[Vector2i(cx, cz)] = mmi
			total_instances += transforms.size()

	update_visibility(Vector3.ZERO)


func bind_terrain_material(terrain_mat: ShaderMaterial) -> void:
	_bound_terrain_mat = terrain_mat
	_sync_turf_uniforms_to_material()


func _sync_turf_uniforms_to_material() -> void:
	if _foliage_mat == null:
		return
	if _bound_terrain_mat == null:
		_foliage_mat.set_shader_parameter("use_turf_ramp", false)
		return
	var tile_tex: Variant = _bound_terrain_mat.get_shader_parameter("tile_value_tex")
	var grass_ramp: Variant = _bound_terrain_mat.get_shader_parameter("grass_color_ramp")
	if tile_tex == null or grass_ramp == null:
		_foliage_mat.set_shader_parameter("use_turf_ramp", false)
		return
	_foliage_mat.set_shader_parameter("use_turf_ramp", true)
	for uname in TURF_SHARED_UNIFORMS:
		var val: Variant = _bound_terrain_mat.get_shader_parameter(uname)
		if val != null:
			_foliage_mat.set_shader_parameter(uname, val)


func _process(delta: float) -> void:
	_advance_scorch(delta)
	if _chunks.is_empty():
		return
	var p := _resolve_player_pos()
	var p2 := Vector2(p.x, p.z)
	if p2.distance_squared_to(_last_cull_pos) >= 0.25:
		update_visibility(p)


func update_visibility(player_pos: Vector3) -> void:
	var p2 := Vector2(player_pos.x, player_pos.z)
	_last_cull_pos = p2
	var max_dist := visible_radius + CHUNK_HALF_DIAG
	var max_dist_sq := max_dist * max_dist
	var grid_pos := (p2 + Vector2.ONE * _radius) / CHUNK_SIZE
	var extent := Vector2.ONE * (max_dist / CHUNK_SIZE)
	var lo := Vector2i((grid_pos - extent).floor()).max(Vector2i.ZERO)
	var hi := Vector2i((grid_pos + extent).floor()).min(Vector2i.ONE * (_grid_divs - 1))
	var nearby: Dictionary[Vector2i, MultiMeshInstance3D] = {}
	for z in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var key := Vector2i(x, z)
			var mmi := _chunks.get(key) as MultiMeshInstance3D
			var center := (Vector2(key) + Vector2.ONE * 0.5) * CHUNK_SIZE - Vector2.ONE * _radius
			if is_instance_valid(mmi) and p2.distance_squared_to(center) <= max_dist_sq:
				nearby[key] = mmi
				mmi.visible = true
	for key in _visible_chunks:
		var mmi := _visible_chunks[key]
		if not nearby.has(key) and is_instance_valid(mmi):
			mmi.visible = false
	_visible_chunks = nearby


func update_culling(player_pos: Vector3) -> void:
	update_visibility(player_pos)


func get_visible_chunk_count() -> int:
	return _visible_chunks.size()


func get_total_chunk_count() -> int:
	return _chunks.size()


func get_material() -> ShaderMaterial:
	return _foliage_mat


func apply_material_params() -> void:
	if _foliage_mat == null:
		return
	_foliage_mat.set_shader_parameter("turf_adapt_strength", turf_adapt_strength)
	_foliage_mat.set_shader_parameter("grass_clump_foliage_tint", grass_clump_foliage_tint)
	_foliage_mat.set_shader_parameter("grass_clump_tip_warmth", grass_clump_tip_warmth)
	_foliage_mat.set_shader_parameter("grass_clump_tip_lift", grass_clump_tip_lift)
	_foliage_mat.set_shader_parameter("flower1_foliage_tint", flower1_foliage_tint)
	_foliage_mat.set_shader_parameter("flower1_tip_lift", flower1_tip_lift)
	_foliage_mat.set_shader_parameter("flower2_foliage_tint", flower2_foliage_tint)
	_foliage_mat.set_shader_parameter("flower2_tip_lift", flower2_tip_lift)
	_foliage_mat.set_shader_parameter("flower_env_adapt_strength", flower_env_adapt_strength)
	_foliage_mat.set_shader_parameter("grass_base_color", grass_base_color)
	_foliage_mat.set_shader_parameter("grass_mid_color", grass_mid_color)
	_foliage_mat.set_shader_parameter("grass_tip_color", grass_tip_color)
	_foliage_mat.set_shader_parameter("grass_alt_tip_color", grass_alt_tip_color)
	_foliage_mat.set_shader_parameter("flower1_petal_color", flower1_petal_color)
	_foliage_mat.set_shader_parameter("flower1_center_color", flower1_center_color)
	_foliage_mat.set_shader_parameter("flower2_petal_color", flower2_petal_color)
	_foliage_mat.set_shader_parameter("flower2_center_color", flower2_center_color)
	_foliage_mat.set_shader_parameter("ground_blend_color", ground_blend_color)
	_foliage_mat.set_shader_parameter("ground_blend_strength", ground_blend_strength)
	_foliage_mat.set_shader_parameter("ground_blend_height", ground_blend_height)
	_foliage_mat.set_shader_parameter("bottom_ao_strength", bottom_ao_strength)
	_foliage_mat.set_shader_parameter("wind_strength", wind_strength)
	_foliage_mat.set_shader_parameter("wind_speed", wind_speed)
	_foliage_mat.set_shader_parameter("visible_radius", visible_radius)
	_foliage_mat.set_shader_parameter("fade_band", fade_band)


func _on_config_changed() -> void:
	if config != null:
		_sync_from_config(config)
	apply_material_params()


func _sync_from_config(cfg: FoliageCardConfigScript) -> void:
	turf_adapt_strength = cfg.turf_adapt_strength
	grass_clump_foliage_tint = cfg.grass_clump_foliage_tint
	grass_clump_tip_warmth = cfg.grass_clump_tip_warmth
	grass_clump_tip_lift = cfg.grass_clump_tip_lift
	flower1_foliage_tint = cfg.flower1_foliage_tint
	flower1_tip_lift = cfg.flower1_tip_lift
	flower2_foliage_tint = cfg.flower2_foliage_tint
	flower2_tip_lift = cfg.flower2_tip_lift
	flower_env_adapt_strength = cfg.flower_env_adapt_strength
	grass_base_color = cfg.grass_base_color
	grass_mid_color = cfg.grass_mid_color
	grass_tip_color = cfg.grass_tip_color
	grass_alt_tip_color = cfg.grass_alt_tip_color
	flower1_petal_color = cfg.flower1_petal_color
	flower1_center_color = cfg.flower1_center_color
	flower2_petal_color = cfg.flower2_petal_color
	flower2_center_color = cfg.flower2_center_color
	ground_blend_color = cfg.ground_blend_color
	ground_blend_strength = cfg.ground_blend_strength
	ground_blend_height = cfg.ground_blend_height
	bottom_ao_strength = cfg.bottom_ao_strength
	density_multiplier = cfg.density_multiplier
	grass_ratio = cfg.grass_ratio
	flower1_ratio = cfg.flower1_ratio
	flower2_ratio = cfg.flower2_ratio
	flower_patchiness = cfg.flower_patchiness
	scale_min = cfg.scale_min
	scale_max = cfg.scale_max
	card_width = cfg.card_width
	card_height = cfg.card_height
	wind_strength = cfg.wind_strength
	wind_speed = cfg.wind_speed


func _load_or_create_config(is_world_a: bool) -> FoliageCardConfigScript:
	var path := WORLD_A_CONFIG_PATH if is_world_a else WORLD_B_CONFIG_PATH
	if ResourceLoader.exists(path):
		var loaded := load(path)
		if loaded is FoliageCardConfigScript:
			return loaded
	return FoliageCardConfigScript.create_world_a_default() if is_world_a else FoliageCardConfigScript.create_world_b_default()


func _pick_variant(gx: float, gz: float, biome: int, seed_off: float, rng: RandomNumberGenerator) -> int:
	var w_grass := maxf(grass_ratio, 0.0)
	var w_f1 := maxf(flower1_ratio, 0.0)
	var w_f2 := maxf(flower2_ratio, 0.0)

	# Slight biome character: clearings have extra cozy blossoms, bogs stay mostly grass
	if biome == BiomeWorldGenerator.BiomeId.CLEARING:
		w_f1 *= 1.25
		w_f2 *= 1.20
	elif biome == BiomeWorldGenerator.BiomeId.HAZARD_BOG:
		w_f1 *= 0.25
		w_f2 *= 0.35

	# Soft natural wildflower drifts instead of robotic uniform scatter
	if flower_patchiness > 0.001:
		var patch1 := 0.5 + 0.5 * sin(gx * 0.22 + gz * 0.16 + seed_off) * cos(gx * 0.13 - gz * 0.25)
		var patch2 := 0.5 + 0.5 * sin(gx * 0.18 - gz * 0.21 + seed_off * 1.7) * cos(gx * 0.24 + gz * 0.11)
		w_f1 *= lerpf(1.0, 0.35 + patch1 * 1.55, flower_patchiness)
		w_f2 *= lerpf(1.0, 0.35 + patch2 * 1.55, flower_patchiness)

	var total := w_grass + w_f1 + w_f2
	if total <= 0.0001:
		return VARIANT_GRASS
	var roll := rng.randf() * total
	if roll < w_grass:
		return VARIANT_GRASS
	if roll < w_grass + w_f1:
		return VARIANT_FLOWER_1
	return VARIANT_FLOWER_2


func _resolve_player_pos() -> Vector3:
	if is_inside_tree():
		var players := get_tree().get_nodes_in_group("player")
		if not players.is_empty() and players[0] is Node3D:
			return (players[0] as Node3D).global_position
	var val: Variant = RenderingServer.global_shader_parameter_get("player_world_pos")
	if val is Vector3:
		return val
	return Vector3.ZERO


func _clear_chunks() -> void:
	for mmi in _chunks.values():
		if is_instance_valid(mmi):
			mmi.queue_free()
	_chunks.clear()
	_visible_chunks.clear()
	total_instances = 0
	variant_counts = {"grass": 0, "flower1": 0, "flower2": 0}


func _create_foliage_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load(FOLIAGE_SHADER_PATH) as Shader
	mat.set_shader_parameter("plant_atlas", _get_or_build_plant_atlas())
	mat.set_shader_parameter("alpha_scissor", 0.5)
	return mat


# Builds a 3-card crossed quad mesh (0°, 60°, 120°) with slight outward splay
# so clusters look full and cozy from any camera rotation or elevated angle.
func _create_crossed_cards_mesh(w: float, h: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var half_w := w * 0.5
	var y_bottom := -0.04
	var y_top := y_bottom + h
	var top_splay := w * 0.045

	for card_idx in range(3):
		var ang := float(card_idx) * (PI / 3.0)
		var right := Vector3(cos(ang), 0.0, sin(ang))
		var fwd := Vector3(-sin(ang), 0.0, cos(ang))
		var splay_dir := fwd * (top_splay if (card_idx % 2 == 0) else -top_splay)

		var bl := -right * half_w + Vector3(0.0, y_bottom, 0.0)
		var br := right * half_w + Vector3(0.0, y_bottom, 0.0)
		var tr := right * half_w + Vector3(0.0, y_top, 0.0) + splay_dir
		var tl := -right * half_w + Vector3(0.0, y_top, 0.0) + splay_dir

		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 1.0))
		st.add_vertex(bl)

		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(1.0, 1.0))
		st.add_vertex(br)

		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(1.0, 0.0))
		st.add_vertex(tr)

		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 1.0))
		st.add_vertex(bl)

		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(1.0, 0.0))
		st.add_vertex(tr)

		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(tl)

	return st.commit()


# Generates a crisp 72x24 RGBA8 palette-encoded pixel-art sprite atlas (3 tiles of 24x24).
# Channel encoding:
#   R = part ID (0.0 grass_base, 0.25 grass_mid, 0.50 grass_tip, 0.75 petal, 1.0 center)
#   G = hand-crafted pixel shading nuance (0.0 darker .. 0.5 neutral .. 1.0 highlight)
#   A = crisp cutout mask (0.0 or 1.0)
static func _get_or_build_plant_atlas() -> ImageTexture:
	if _cached_atlas_tex != null:
		return _cached_atlas_tex

	var img := Image.create(TILE_SIZE * 3, TILE_SIZE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))

	# Tile 0: Compact, lush stylized grass clump (草丛)
	var grass_clump: Array[String] = [
		"........................",
		"........................",
		"........................",
		"........................",
		"........................",
		"...........T............",
		"......T...Tt............",
		".....tM...MM....T.......",
		"..T..MM..tMM...tM.......",
		".tM..MM..MMM..tMM..T....",
		".MM..MM.tMMM..MM..tM....",
		"tMM.mMM.MMMM.mMM..MM....",
		".MM.MMM.MMMM.MMM.mMM....",
		".MMmMMM.MMMM.MMMmMM.....",
		".mMMMMMmMMMMmMMMMMm.....",
		"..MMMMMMMMMMMMMMMM......",
		".bMMMMMMBMMMMMMBMMb.....",
		".BMMMMMBBMMMMMBBMMB.....",
		".bBMMMBbBMMMMBbBMBb.....",
		".bBBBBbBBMMMMBBbBBb.....",
		"..BBBBbBBBBBBBBbBB......",
		"..bBBBBBBBBBBBBBBb......",
		"...bBBBBBBBBBBBBb.......",
		"....bbbbbbbbbbbb........",
	]

	# Tile 1: White blossoms with golden-yellow centers (白花黄芯丛)
	var flower_white_yellow: Array[String] = [
		"........................",
		"........................",
		".........PP.............",
		"........PCCP............",
		".......PPCCPP.....P.....",
		"........pppp.....PCP....",
		"...P.....M.......ppp....",
		"..PCP....M........M..P..",
		"..ppp....M....T...M.PCP.",
		"...M....mM...tM..mM.ppp.",
		"...M..T.MM...MM..MM..M..",
		".T.M.tM.MM..mMM.mMM.mM..",
		"tM.MmMM.MM..MMM.MMM.MM..",
		".MmMMMMmMMmmMMMmMMMMM...",
		".MMMMMMMMMMMMMMMMMMMM...",
		".bMMMMMMBMMMMMMBMMMMb...",
		".BMMMMMBBMMMMMBBMMMMB...",
		".bBMMMBbBMMMMBbBMMMBb...",
		".bBBBBbBBBBBBBBbBBBBb...",
		"..BBBBBBBBBBBBBBBBBB....",
		"..bBBBBBBBBBBBBBBBBb....",
		"...BBBBBBBBBBBBBBBB.....",
		"...bBBBBBBBBBBBBBBb.....",
		"....bbbbbbbbbbbbbb......",
	]

	# Tile 2: Colored wildflower cluster (彩色小花丛) — distinct silhouette & blossom rhythm
	var flower_colored: Array[String] = [
		"........................",
		"........................",
		".............PP.........",
		"............PCCP........",
		".....PP....PPCCPP.......",
		"....PCCP....pppp........",
		"....pppp.....M......P...",
		".....M.......M.....PCP..",
		"..P..M...T..mM.....ppp..",
		".PCP.mM.tM..MM......M...",
		".ppp.MM.MM..MM..T..mM...",
		"..M..MM.MM.mMM.tM..MM...",
		".mM.mMMmMM.MMM.MM.mMM...",
		".MMmMMMMMMMMMMmMMmMM....",
		".mMMMMMMMMMMMMMMMMMm....",
		".bMMMMBMMMMMMBMMMMMb....",
		".BMMMBBMMMMMMBBMMMMB....",
		".bBMBbBMMMMMMBbBMMBb....",
		".bBBbBBBBBBBBBBbBBBb....",
		"..BBBBBBBBBBBBBBBBBB....",
		"..bBBBBBBBBBBBBBBBBb....",
		"...BBBBBBBBBBBBBBBB.....",
		"...bBBBBBBBBBBBBBBb.....",
		"....bbbbbbbbbbbbbb......",
	]

	_blit_ascii_tile(img, 0, grass_clump)
	_blit_ascii_tile(img, 1, flower_white_yellow)
	_blit_ascii_tile(img, 2, flower_colored)

	_cached_atlas_tex = ImageTexture.create_from_image(img)
	return _cached_atlas_tex


static func _blit_ascii_tile(img: Image, tile_index: int, rows: Array[String]) -> void:
	var x_off := tile_index * TILE_SIZE
	for y in range(mini(rows.size(), TILE_SIZE)):
		var line := rows[y]
		var w := mini(line.length(), TILE_SIZE)
		for x in range(w):
			var ch := line.substr(x, 1)
			if ch == ".":
				continue
			var col := _decode_pixel_code(ch)
			img.set_pixel(x_off + x, y, col)


static func _decode_pixel_code(ch: String) -> Color:
	match ch:
		"b":
			return Color(0.0, 0.28, 0.0, 1.0)
		"B":
			return Color(0.0, 0.56, 0.0, 1.0)
		"m":
			return Color(0.25, 0.36, 0.0, 1.0)
		"M":
			return Color(0.25, 0.66, 0.0, 1.0)
		"t":
			return Color(0.50, 0.66, 0.0, 1.0)
		"T":
			return Color(0.50, 0.96, 0.0, 1.0)
		"p":
			return Color(0.75, 0.48, 0.0, 1.0)
		"P":
			return Color(0.75, 0.90, 0.0, 1.0)
		"c":
			return Color(1.0, 0.58, 0.0, 1.0)
		"C":
			return Color(1.0, 0.96, 0.0, 1.0)
		_:
			return Color(0.0, 0.0, 0.0, 0.0)
