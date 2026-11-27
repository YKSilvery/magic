class_name FoliageCardConfig
extends Resource

# ==============================================================================
# Reusable Color & Tuning Preset for Crossed-Card Ground Plants (GrassField)
# Edit in Inspector (e.g. assets/materials/foliage_cards_world_a.tres) to
# immediately tune local turf ramp adaptation, per-type foliage tints,
# flower colors, ground blending, and wind.
# ==============================================================================

@export_group("Turf Ramp Adaptation")
@export_range(0.0, 1.0, 0.01) var turf_adapt_strength: float = 0.90:
	set(v):
		turf_adapt_strength = v
		emit_changed()

@export var grass_clump_foliage_tint: Color = Color(0.98, 1.02, 0.94, 1.0):
	set(v):
		grass_clump_foliage_tint = v
		emit_changed()

@export var grass_clump_tip_warmth: Color = Color(1.12, 1.08, 0.84, 1.0):
	set(v):
		grass_clump_tip_warmth = v
		emit_changed()

@export_range(0.0, 0.5, 0.01) var grass_clump_tip_lift: float = 0.20:
	set(v):
		grass_clump_tip_lift = v
		emit_changed()

@export var flower1_foliage_tint: Color = Color(0.84, 0.94, 0.92, 1.0):
	set(v):
		flower1_foliage_tint = v
		emit_changed()

@export_range(0.0, 0.5, 0.01) var flower1_tip_lift: float = 0.10:
	set(v):
		flower1_tip_lift = v
		emit_changed()

@export var flower2_foliage_tint: Color = Color(1.04, 1.06, 0.88, 1.0):
	set(v):
		flower2_foliage_tint = v
		emit_changed()

@export_range(0.0, 0.5, 0.01) var flower2_tip_lift: float = 0.16:
	set(v):
		flower2_tip_lift = v
		emit_changed()

@export_range(0.0, 0.5, 0.01) var flower_env_adapt_strength: float = 0.12:
	set(v):
		flower_env_adapt_strength = v
		emit_changed()

@export_group("Grass Colors (Fallback / Blend)")
@export var grass_base_color: Color = Color(0.32, 0.52, 0.38, 1.0):
	set(v):
		grass_base_color = v
		emit_changed()

@export var grass_mid_color: Color = Color(0.46, 0.68, 0.41, 1.0):
	set(v):
		grass_mid_color = v
		emit_changed()

@export var grass_tip_color: Color = Color(0.66, 0.83, 0.44, 1.0):
	set(v):
		grass_tip_color = v
		emit_changed()

@export var grass_alt_tip_color: Color = Color(0.54, 0.78, 0.48, 1.0):
	set(v):
		grass_alt_tip_color = v
		emit_changed()

@export_group("Flower 1 (White & Yellow)")
@export var flower1_petal_color: Color = Color(0.98, 0.97, 0.91, 1.0):
	set(v):
		flower1_petal_color = v
		emit_changed()

@export var flower1_center_color: Color = Color(0.98, 0.78, 0.20, 1.0):
	set(v):
		flower1_center_color = v
		emit_changed()

@export_group("Flower 2 (Colored Wildflower)")
@export var flower2_petal_color: Color = Color(0.96, 0.57, 0.62, 1.0):
	set(v):
		flower2_petal_color = v
		emit_changed()

@export var flower2_center_color: Color = Color(0.99, 0.86, 0.36, 1.0):
	set(v):
		flower2_center_color = v
		emit_changed()

@export_group("Ground Blending & AO")
@export var ground_blend_color: Color = Color(0.42, 0.60, 0.43, 1.0):
	set(v):
		ground_blend_color = v
		emit_changed()

@export_range(0.0, 1.0, 0.01) var ground_blend_strength: float = 0.45:
	set(v):
		ground_blend_strength = v
		emit_changed()

@export_range(0.05, 0.65, 0.01) var ground_blend_height: float = 0.34:
	set(v):
		ground_blend_height = v
		emit_changed()

@export_range(0.0, 0.65, 0.01) var bottom_ao_strength: float = 0.18:
	set(v):
		bottom_ao_strength = v
		emit_changed()

@export_group("Density & Ratios")
@export_range(0.2, 2.5, 0.05) var density_multiplier: float = 1.0:
	set(v):
		density_multiplier = v
		emit_changed()

@export_range(0.0, 10.0, 0.05) var grass_ratio: float = 0.62:
	set(v):
		grass_ratio = v
		emit_changed()

@export_range(0.0, 10.0, 0.05) var flower1_ratio: float = 0.24:
	set(v):
		flower1_ratio = v
		emit_changed()

@export_range(0.0, 10.0, 0.05) var flower2_ratio: float = 0.14:
	set(v):
		flower2_ratio = v
		emit_changed()

@export_range(0.0, 1.0, 0.05) var flower_patchiness: float = 0.45:
	set(v):
		flower_patchiness = v
		emit_changed()

@export_group("Scale & Subtle Wind")
@export_range(0.4, 2.0, 0.02) var scale_min: float = 0.78:
	set(v):
		scale_min = v
		emit_changed()

@export_range(0.5, 2.5, 0.02) var scale_max: float = 1.24:
	set(v):
		scale_max = v
		emit_changed()

@export_range(0.25, 1.4, 0.02) var card_width: float = 0.64:
	set(v):
		card_width = v
		emit_changed()

@export_range(0.25, 1.4, 0.02) var card_height: float = 0.56:
	set(v):
		card_height = v
		emit_changed()

@export_range(0.0, 0.15, 0.005) var wind_strength: float = 0.025:
	set(v):
		wind_strength = v
		emit_changed()

@export_range(0.0, 4.0, 0.05) var wind_speed: float = 1.25:
	set(v):
		wind_speed = v
		emit_changed()


func apply_to_material(mat: ShaderMaterial) -> void:
	if mat == null:
		return
	mat.set_shader_parameter("turf_adapt_strength", turf_adapt_strength)
	mat.set_shader_parameter("grass_clump_foliage_tint", grass_clump_foliage_tint)
	mat.set_shader_parameter("grass_clump_tip_warmth", grass_clump_tip_warmth)
	mat.set_shader_parameter("grass_clump_tip_lift", grass_clump_tip_lift)
	mat.set_shader_parameter("flower1_foliage_tint", flower1_foliage_tint)
	mat.set_shader_parameter("flower1_tip_lift", flower1_tip_lift)
	mat.set_shader_parameter("flower2_foliage_tint", flower2_foliage_tint)
	mat.set_shader_parameter("flower2_tip_lift", flower2_tip_lift)
	mat.set_shader_parameter("flower_env_adapt_strength", flower_env_adapt_strength)
	mat.set_shader_parameter("grass_base_color", grass_base_color)
	mat.set_shader_parameter("grass_mid_color", grass_mid_color)
	mat.set_shader_parameter("grass_tip_color", grass_tip_color)
	mat.set_shader_parameter("grass_alt_tip_color", grass_alt_tip_color)
	mat.set_shader_parameter("flower1_petal_color", flower1_petal_color)
	mat.set_shader_parameter("flower1_center_color", flower1_center_color)
	mat.set_shader_parameter("flower2_petal_color", flower2_petal_color)
	mat.set_shader_parameter("flower2_center_color", flower2_center_color)
	mat.set_shader_parameter("ground_blend_color", ground_blend_color)
	mat.set_shader_parameter("ground_blend_strength", ground_blend_strength)
	mat.set_shader_parameter("ground_blend_height", ground_blend_height)
	mat.set_shader_parameter("bottom_ao_strength", bottom_ao_strength)
	mat.set_shader_parameter("wind_strength", wind_strength)
	mat.set_shader_parameter("wind_speed", wind_speed)


static func create_world_a_default() -> Resource:
	var cfg := new()
	cfg.turf_adapt_strength = 0.90
	cfg.grass_clump_foliage_tint = Color(0.98, 1.02, 0.94, 1.0)
	cfg.grass_clump_tip_warmth = Color(1.12, 1.08, 0.84, 1.0)
	cfg.grass_clump_tip_lift = 0.20
	cfg.flower1_foliage_tint = Color(0.84, 0.94, 0.92, 1.0)
	cfg.flower1_tip_lift = 0.10
	cfg.flower2_foliage_tint = Color(1.04, 1.06, 0.88, 1.0)
	cfg.flower2_tip_lift = 0.16
	cfg.flower_env_adapt_strength = 0.12
	cfg.grass_base_color = Color(0.32, 0.52, 0.38, 1.0)
	cfg.grass_mid_color = Color(0.46, 0.68, 0.41, 1.0)
	cfg.grass_tip_color = Color(0.66, 0.83, 0.44, 1.0)
	cfg.grass_alt_tip_color = Color(0.54, 0.78, 0.48, 1.0)
	cfg.flower1_petal_color = Color(0.98, 0.97, 0.91, 1.0)
	cfg.flower1_center_color = Color(0.98, 0.78, 0.20, 1.0)
	cfg.flower2_petal_color = Color(0.96, 0.57, 0.62, 1.0)
	cfg.flower2_center_color = Color(0.99, 0.86, 0.36, 1.0)
	cfg.ground_blend_color = Color(0.42, 0.60, 0.43, 1.0)
	cfg.ground_blend_strength = 0.45
	cfg.ground_blend_height = 0.34
	cfg.bottom_ao_strength = 0.18
	cfg.density_multiplier = 1.0
	cfg.grass_ratio = 0.62
	cfg.flower1_ratio = 0.24
	cfg.flower2_ratio = 0.14
	cfg.flower_patchiness = 0.45
	cfg.scale_min = 0.78
	cfg.scale_max = 1.24
	cfg.card_width = 0.64
	cfg.card_height = 0.56
	cfg.wind_strength = 0.025
	cfg.wind_speed = 1.25
	return cfg


static func create_world_b_default() -> Resource:
	var cfg := new()
	cfg.turf_adapt_strength = 0.90
	cfg.grass_clump_foliage_tint = Color(0.94, 1.02, 1.04, 1.0)
	cfg.grass_clump_tip_warmth = Color(0.96, 1.12, 1.08, 1.0)
	cfg.grass_clump_tip_lift = 0.20
	cfg.flower1_foliage_tint = Color(0.80, 0.90, 0.98, 1.0)
	cfg.flower1_tip_lift = 0.10
	cfg.flower2_foliage_tint = Color(0.96, 1.06, 0.98, 1.0)
	cfg.flower2_tip_lift = 0.16
	cfg.flower_env_adapt_strength = 0.12
	cfg.grass_base_color = Color(0.26, 0.46, 0.56, 1.0)
	cfg.grass_mid_color = Color(0.38, 0.62, 0.64, 1.0)
	cfg.grass_tip_color = Color(0.60, 0.82, 0.72, 1.0)
	cfg.grass_alt_tip_color = Color(0.52, 0.76, 0.84, 1.0)
	cfg.flower1_petal_color = Color(0.95, 0.98, 1.0, 1.0)
	cfg.flower1_center_color = Color(0.98, 0.84, 0.32, 1.0)
	cfg.flower2_petal_color = Color(0.84, 0.60, 0.96, 1.0)
	cfg.flower2_center_color = Color(0.99, 0.88, 0.48, 1.0)
	cfg.ground_blend_color = Color(0.36, 0.58, 0.63, 1.0)
	cfg.ground_blend_strength = 0.45
	cfg.ground_blend_height = 0.34
	cfg.bottom_ao_strength = 0.18
	cfg.density_multiplier = 1.0
	cfg.grass_ratio = 0.62
	cfg.flower1_ratio = 0.24
	cfg.flower2_ratio = 0.14
	cfg.flower_patchiness = 0.45
	cfg.scale_min = 0.78
	cfg.scale_max = 1.24
	cfg.card_width = 0.64
	cfg.card_height = 0.56
	cfg.wind_strength = 0.025
	cfg.wind_speed = 1.25
	return cfg
