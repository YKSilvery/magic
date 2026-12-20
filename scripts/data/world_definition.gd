class_name WorldDefinition
extends Resource

# One hour at 4 m/s, using 27 m lanes under a 14 m survey radius.
const WORLD_RADIUS := 352.0
const WORLD_DIAMETER := WORLD_RADIUS * 2.0
# Shards and their red outlines can lead the nominal circle by up to 4.3 m.
const COLLAPSE_START_RADIUS := WORLD_RADIUS + 6.0

# Counts per hectare of field habitat, calibrated against the 120 m island.
const BIOME_SITES_PER_HA := 10000.0 / (16.0 * 16.0)
const LOOSE_PEBBLES_PER_HA := 11.0
const ORE_DISTRICTS_PER_HA := 0.30
const THORN_DISTRICTS_PER_HA := 0.60
const OUTER_RESOURCE_PER_HA := 0.45 # per species
const DEFAULT_POND_AREA_SHARE := 0.034

@export_range(1, 100, 1, "or_greater") var layer := 1
@export var id: String = "world_a"
@export var display_name: String = "菌林大世界（世界 A）"
@export var theme: String = "fungal_forest"
@export var size_m: float = WORLD_DIAMETER
@export var collapse_r0: float = COLLAPSE_START_RADIUS
# Multiplies field and shore resource densities. Starter supplies stay available.
@export_range(0.0, 3.0, 0.05) var resource_richness := 1.0
# Shares are fractions of the playable island (including water).
@export_range(0.0, 0.12, 0.001) var pond_area_share := DEFAULT_POND_AREA_SHARE
@export_range(0.0, 0.10, 0.001) var courtyard_area_share := 0.022
@export_range(0.0, 0.002, 0.00001) var portal_area_share := 0.00040
@export var world_seed: int = 0
@export var ground_color: Color = Color(0.24, 0.38, 0.28)
@export var accent_color: Color = Color(0.45, 0.30, 0.42)
@export var rock_color: Color = Color(0.32, 0.34, 0.38)
@export var sky_color: Color = Color(0.16, 0.24, 0.26)
@export var sun_color: Color = Color(1.0, 0.96, 0.86)
@export var sun_energy: float = 1.0
@export var shadow_dark_color: Color = Color(0.30, 0.56, 0.80, 1.0)
@export var shadow_light_color: Color = Color(0.50, 0.78, 0.94, 1.0)
@export var is_final_mvp_world: bool = false
@export var is_archipelago: bool = false

# Small pools seldom establish a plant. Mature beds support two or three at normal richness.
func bubble_fruit_expectation(wet_area_m2: float) -> float:
	var expected := lerpf(0.07, 1.0, smoothstep(65.0, 140.0, wet_area_m2))
	expected += smoothstep(230.0, 310.0, wet_area_m2) + 0.65 * smoothstep(300.0, 600.0, wet_area_m2)
	return expected * resource_richness

func courtyard_area_budget(island_area: float, seed_value: int) -> float:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value ^ 0x434F5552
	return island_area * courtyard_area_share * rng.randf_range(0.86, 1.08)

func field_count(field_area: float, per_hectare: float) -> int:
	return roundi(field_area * per_hectare * resource_richness / 10000.0)

static func create_world_a(p_seed: int = 0) -> WorldDefinition:
	var w := WorldDefinition.new()
	w.id = "world_a"
	w.display_name = "菌林大世界（世界 A）"
	w.theme = "fungal_forest"
	w.size_m = WORLD_DIAMETER
	w.collapse_r0 = COLLAPSE_START_RADIUS
	w.world_seed = p_seed
	w.ground_color = Color(0.32, 0.54, 0.36)
	w.accent_color = Color(0.58, 0.34, 0.52)
	w.rock_color = Color(0.46, 0.52, 0.60)
	w.sky_color = Color(0.38, 0.64, 0.78)
	w.sun_color = Color(1.0, 0.96, 0.86)
	w.sun_energy = 1.0
	w.shadow_dark_color = Color(0.30, 0.56, 0.80, 1.0)
	w.shadow_light_color = Color(0.52, 0.80, 0.95, 1.0)
	w.is_final_mvp_world = false
	return w

static func create_world_b(p_seed: int = 0) -> WorldDefinition:
	var w := WorldDefinition.new()
	w.id = "world_b"
	w.layer = 2
	w.display_name = "苍海群岛大世界（世界 B）"
	w.theme = "archipelago"
	w.size_m = WORLD_DIAMETER
	w.collapse_r0 = COLLAPSE_START_RADIUS
	w.world_seed = p_seed
	w.ground_color = Color(0.32, 0.54, 0.36)
	w.accent_color = Color(0.58, 0.34, 0.52)
	w.rock_color = Color(0.46, 0.52, 0.60)
	w.sky_color = Color(0.38, 0.64, 0.78)
	w.sun_color = Color(1.0, 0.96, 0.86)
	w.sun_energy = 1.0
	w.shadow_dark_color = Color(0.30, 0.56, 0.80, 1.0)
	w.shadow_light_color = Color(0.52, 0.80, 0.95, 1.0)
	w.is_final_mvp_world = true
	w.is_archipelago = true
	return w
