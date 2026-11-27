class_name RecipeUnlockManager
extends Node

signal recipe_unlocked(recipe_id: String, kind: String)

static var _initialized: bool = false
static var _unlocked: Dictionary = {}
static var _discovery_rules: Dictionary = {}
static var _active_instance: RecipeUnlockManager = null

func _ready() -> void:
	_active_instance = self
	ensure_init()

func _exit_tree() -> void:
	if _active_instance == self:
		_active_instance = null

static func ensure_init() -> void:
	if not _initialized:
		reset_defaults()

static func reset_defaults() -> void:
	_initialized = true
	_unlocked.clear()
	# Starter unlocked mortar recipes ("mortar_potion_jump" is locked by default for exploration/mystery brewing)
	_unlocked["mortar_fuel"] = true
	_unlocked["mortar_gel"] = true
	# Starter unlocked craft recipes ("craft_stone_mortar" is locked by default)
	_unlocked["craft_wood_bowl"] = true
	_unlocked["craft_workbench"] = true
	_unlocked["craft_glass_vial"] = true
	_unlocked["craft_reinforced_bowl"] = true
	_unlocked["craft_crude_axe"] = true

	# Exploration tag -> recipe IDs discovery rules
	_discovery_rules = {
		"explore_moss_grove": ["mortar_potion_jump"],
		"discover_moss_shrine": ["mortar_potion_jump"],
		"explore_crystal_ruin": ["craft_stone_mortar"],
		"discover_ancient_mortar": ["craft_stone_mortar"],
		"discover_fuel": ["mortar_fuel"],
		"discover_gel": ["mortar_gel"],
	}

static func is_unlocked(recipe_id: String) -> bool:
	ensure_init()
	return bool(_unlocked.get(recipe_id, false))

static func unlock_recipe(recipe_id: String) -> bool:
	ensure_init()
	if recipe_id.is_empty() or bool(_unlocked.get(recipe_id, false)):
		return false
	_unlocked[recipe_id] = true
	var kind := _get_recipe_kind(recipe_id)
	if _active_instance != null and is_instance_valid(_active_instance):
		_active_instance.recipe_unlocked.emit(recipe_id, kind)
	return true

static func lock_recipe(recipe_id: String) -> void:
	ensure_init()
	_unlocked.erase(recipe_id)

static func unlock_all() -> void:
	ensure_init()
	for r in ItemDatabase.get_mortar_recipes():
		unlock_recipe(String(r["id"]))
	for r in ItemDatabase.get_craft_recipes():
		unlock_recipe(String(r["id"]))

static func unlock_by_exploration_tag(tag: String) -> Array[String]:
	ensure_init()
	var newly_unlocked: Array[String] = []
	var ids: Array = _discovery_rules.get(tag, [])
	for rid in ids:
		var rid_str := String(rid)
		if unlock_recipe(rid_str):
			newly_unlocked.append(rid_str)
	return newly_unlocked

static func get_unlocked_mortar_recipes() -> Array[Dictionary]:
	ensure_init()
	var out: Array[Dictionary] = []
	for r in ItemDatabase.get_mortar_recipes():
		if is_unlocked(String(r["id"])):
			out.append(r)
	return out

static func get_unlocked_craft_recipes() -> Array[Dictionary]:
	ensure_init()
	var out: Array[Dictionary] = []
	for r in ItemDatabase.get_craft_recipes():
		if is_unlocked(String(r["id"])):
			out.append(r)
	return out

static func is_product_known(output_id: String) -> bool:
	ensure_init()
	var has_mortar_recipe := false
	for r in ItemDatabase.get_mortar_recipes():
		if String(r.get("output_id", "")) == output_id:
			has_mortar_recipe = true
			if is_unlocked(String(r["id"])):
				return true
	if not has_mortar_recipe:
		return true
	return false

static func _get_recipe_kind(recipe_id: String) -> String:
	for r in ItemDatabase.get_mortar_recipes():
		if String(r.get("id", "")) == recipe_id:
			return "mortar"
	for r in ItemDatabase.get_craft_recipes():
		if String(r.get("id", "")) == recipe_id:
			return "craft"
	for r in ItemDatabase.get_alchemy_recipes():
		if String(r.get("id", "")) == recipe_id:
			return "alchemy"
	return "unknown"
