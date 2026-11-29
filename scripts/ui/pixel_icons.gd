extends RefCounted

const ATLAS_PATH := "res://assets/ui/pixel_icons.png"
const BANK := preload("res://assets/ui/pixel_icons.tres")
const ACTION_FOR_ITEM := {
	"fuel": "category_fuel",
	"knowledge": "mystery",
	"wood_bowl": "mortar",
	"reinforced_bowl": "mortar",
	"stone_mortar": "mortar",
}

static func get_symbol(id: String) -> Texture2D:
	if id.is_empty():
		return null
	if ACTION_FOR_ITEM.has(id):
		return get_icon(ACTION_FOR_ITEM[id])
	var def := ItemDatabase.get_item(id)
	if def != null:
		return get_icon(ACTION_FOR_ITEM.get(def.category, def.category))
	return get_icon(id)

static func get_icon(id: String) -> Texture2D:
	return BANK.get_frame_texture(id, 0) if BANK.has_animation(id) else null
