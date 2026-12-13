class_name NightBat
extends FrostBat

const NIGHT_MELEE_DAMAGE := 9.0
const NIGHT_MELEE_BLIND := 0.50
const NIGHT_DASH_DAMAGE := 11.0
const NIGHT_DASH_BLIND := 0.65

static var _night_shared_mats: Dictionary = {}


static func _get_night_shared_mats() -> Dictionary:
	if _night_shared_mats.is_empty():
		_night_shared_mats = {
			"body": ItemMeshBuilder.make_toon_material(Color("#1b1428"), Color.BLACK, 0.0, 0.22, 0.26),
			"body_dark": ItemMeshBuilder.make_toon_material(Color("#100b1a"), Color.BLACK, 0.0, 0.16, 0.20),
			"wing_mem": ItemMeshBuilder.make_toon_alpha_material(Color(0.30, 0.14, 0.44, 0.86), Color("#9b4dff"), 0.38, 0.35, 0.42),
			"wing_mem_flare": ItemMeshBuilder.make_toon_alpha_material(Color(0.54, 0.24, 0.72, 0.94), Color("#d48aff"), 1.75, 0.45, 0.52),
			"crystal": ItemMeshBuilder.make_toon_material(Color("#b68cff"), Color("#8b4dff"), 0.85, 0.65, 0.45),
			"crystal_flare": ItemMeshBuilder.make_toon_material(Color("#e9d6ff"), Color("#c882ff"), 2.40, 0.75, 0.55),
			"eye": ItemMeshBuilder.make_toon_material(Color("#ff4f8e"), Color("#ff4f8e"), 1.80, 0.10, 0.20),
			"eye_flare": ItemMeshBuilder.make_toon_material(Color("#ffa3c4"), Color("#ff4f8e"), 3.40, 0.10, 0.20),
		}
	return _night_shared_mats


func _get_species_group() -> String:
	return "night_bats"


func _get_variant_mats() -> Dictionary:
	return _get_night_shared_mats()


func _get_attack_status_id() -> String:
	return StatusEffects.BLIND


func _get_immune_status_id() -> String:
	return StatusEffects.BLIND


func _get_melee_damage() -> float:
	return NIGHT_MELEE_DAMAGE


func _get_melee_status_amount() -> float:
	return NIGHT_MELEE_BLIND


func _get_melee_source_name() -> String:
	return "暗夜蝙蝠扑咬"


func _get_dash_damage() -> float:
	return NIGHT_DASH_DAMAGE


func _get_dash_status_amount() -> float:
	return NIGHT_DASH_BLIND


func _get_dash_source_name() -> String:
	return "暗夜蝙蝠俯冲"


func _get_dash_trail_color() -> Color:
	return Color("#a855f7")


func _get_death_chip_colors() -> Array[Color]:
	return [Color("#a855f7"), Color("#1b1428")]


func _get_drop_item_id() -> String:
	return "mat_ink_sac" if _rng.randf() < 0.5 else "mat_gel"


func get_hover_info(detailed: bool = false) -> Dictionary:
	var body := "夜间暗影掠食者"
	if detailed:
		body = "仅在夜晚出没的低空暗影掠食者，免疫失明，擅长扑咬与高速俯冲并遮蔽目标视野，黎明时会升空撤离。\n体力 %.0f / %.0f" % [hp, MAX_HP]
		body += "\n击败可得幽墨囊或凝胶果，各有一半机会。"
		var status := effects.describe()
		if not status.is_empty():
			body += "\n" + status
	return {
		"title": "暗夜蝙蝠",
		"body": body,
		"accent": Color("#b97dff"),
	}
