class_name RecipeUnlockManager
extends Node

signal recipe_unlocked(recipe_id: String, kind: String)

static var _initialized: bool = false
static var _unlocked: Dictionary = {}
static var current_layer := 1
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
	enter_layer(1)

static func enter_layer(layer: int) -> void:
	ensure_init()
	current_layer = maxi(1, layer)
	for recipe in ItemDatabase.get_all_recipes():
		if recipe.grade == "normal" and int(recipe.layer) == current_layer:
			_unlocked[recipe.id] = true

static func is_unlocked(recipe_id: String) -> bool:
	ensure_init()
	return bool(_unlocked.get(recipe_id, false))

static func unlock_recipe(recipe_id: String) -> bool:
	ensure_init()
	var recipe := ItemDatabase.get_recipe(recipe_id)
	if recipe.is_empty() or not _can_research(recipe):
		return false
	return _grant(recipe)

static func _can_research(recipe: Dictionary) -> bool:
	return recipe.grade == "advanced" and int(recipe.layer) <= current_layer and not is_unlocked(recipe.id)

static func _grant(recipe: Dictionary) -> bool:
	var recipe_id := String(recipe.id)
	if is_unlocked(recipe_id):
		return false
	_unlocked[recipe_id] = true
	if _active_instance != null and is_instance_valid(_active_instance):
		_active_instance.recipe_unlocked.emit(recipe_id, recipe.kind)
	return true

static func lock_recipe(recipe_id: String) -> void:
	ensure_init()
	_unlocked.erase(recipe_id)

static func unlock_all() -> void:
	ensure_init()
	for recipe in ItemDatabase.get_all_recipes():
		_grant(recipe)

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

static func research_choices(material_id: String = "") -> Array[String]:
	var choices: Array[String] = []
	var best_priority := 0
	for recipe in ItemDatabase.get_all_recipes():
		var id := String(recipe.id)
		if not _can_research(recipe):
			continue
		if not material_id.is_empty() and not ItemDatabase.recipe_inputs(recipe).any(func(part): return part.item_id == material_id):
			continue
		var priority := int(recipe.get("research_priority", 0))
		if choices.is_empty() or priority > best_priority:
			best_priority = priority
			choices.clear()
		if priority == best_priority:
			choices.append(id)
	return choices

static func is_product_known(output_id: String) -> bool:
	ensure_init()
	var has_recipe := false
	for recipe in ItemDatabase.get_all_recipes():
		if recipe.output_id == output_id:
			has_recipe = true
			if is_unlocked(recipe.id):
				return true
	return not has_recipe
