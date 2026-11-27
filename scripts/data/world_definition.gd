class_name WorldDefinition
extends Resource

const WORLD_RADIUS := 96.0
const WORLD_DIAMETER := WORLD_RADIUS * 2.0
# Shards and their red outlines can lead the nominal circle by up to 4.3 m.
const COLLAPSE_START_RADIUS := WORLD_RADIUS + 6.0

@export var id: String = "world_a"
@export var display_name: String = "菌林大世界（世界 A）"
@export var theme: String = "fungal_forest"
@export var size_m: float = WORLD_DIAMETER
@export var collapse_r0: float = COLLAPSE_START_RADIUS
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
	w.display_name = "晶原遗迹大世界（世界 B）"
	w.theme = "crystal_plains"
	w.size_m = WORLD_DIAMETER
	w.collapse_r0 = COLLAPSE_START_RADIUS
	w.world_seed = p_seed
	w.ground_color = Color(0.36, 0.48, 0.64)
	w.accent_color = Color(0.35, 0.78, 0.92)
	w.rock_color = Color(0.54, 0.56, 0.72)
	w.sky_color = Color(0.28, 0.42, 0.66)
	w.sun_color = Color(0.92, 0.96, 1.0)
	w.sun_energy = 1.05
	w.shadow_dark_color = Color(0.34, 0.44, 0.82, 1.0)
	w.shadow_light_color = Color(0.56, 0.68, 0.96, 1.0)
	w.is_final_mvp_world = true
	return w
