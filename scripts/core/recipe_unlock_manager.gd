class_name RecipeUnlockManager
extends Node

# Presentation is derived, never saved or used as permission to consume materials.
enum RecipeState { KNOWN, PREVIEW, HIDDEN }
signal catalog_changed
signal recipe_unlocked(recipe_id: String, kind: String)
signal recipe_viewed(recipe_id: String)
signal first_win(enemy: String, learned: Array[String])

static var _initialized: bool = false
static var _unlocked: Dictionary = {}
static var _viewed: Dictionary = {}
static var _first_wins: Dictionary = {}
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
	_first_wins.clear()
	_viewed.clear()
	enter_layer(1)

static func enter_layer(layer: int) -> void:
	ensure_init()
	current_layer = maxi(1, layer)
	for recipe in ItemDatabase.get_all_recipes():
		var kind := String(recipe.get("kind", ""))
		var is_basic_liquid := (kind == "mortar" or kind == "alchemy")
		if String(recipe.get("grade", "normal")) == "normal" and (int(recipe.get("layer", 1)) <= current_layer or is_basic_liquid):
			_unlocked[recipe.id] = true
	_notify_catalog_changed()

static func _notify_catalog_changed() -> void:
	if is_instance_valid(_active_instance):
		_active_instance.catalog_changed.emit()

static func recipe_state(recipe: Dictionary) -> RecipeState:
	if recipe.is_empty():
		return RecipeState.HIDDEN
	# Normal basic liquids and explicitly granted recipes may already be known.
	if is_unlocked(recipe.id):
		return RecipeState.KNOWN
	return RecipeState.PREVIEW if int(recipe.get("layer", 1)) <= current_layer else RecipeState.HIDDEN

static func first_win_ids() -> Array:
	ensure_init()
	return _first_wins.keys()

static func claim_first_win(enemy: String, silent := false) -> bool:
	ensure_init()
	if not ItemDatabase.FIRST_WINS.has(enemy) or _first_wins.has(enemy):
		return false
	_first_wins[enemy] = true
	var ids: Array[String] = []
	for id: String in ItemDatabase.FIRST_WINS[enemy].recipes:
		if not is_unlocked(id):
			_unlocked[id] = true
			ids.append(id)
	_notify_catalog_changed()
	if not silent and is_instance_valid(_active_instance):
		_active_instance.first_win.emit(enemy, ids)
	return true

static func unlock_hint(id: String) -> String:
	var recipe := ItemDatabase.get_recipe(id)
	if recipe_state(recipe) == RecipeState.HIDDEN:
		return "抵达后续层后可查看配方。"
	if is_unlocked(id):
		return ""
	var enemy := String(recipe.get("first_win", ""))
	if not enemy.is_empty() and not _first_wins.has(enemy):
		var hint := "首次击败%s解锁" % ItemDatabase.FIRST_WINS[enemy].enemy
		if current_layer > int(recipe.layer):
			hint += "，也可在认知祭坛补学"
		return hint
	return "在认知祭坛投入认知水晶和一种配方材料研究"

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

static func _grant(recipe: Dictionary, notify_catalog := true) -> bool:
	var recipe_id := String(recipe.id)
	if is_unlocked(recipe_id):
		return false
	_unlocked[recipe_id] = true
	if notify_catalog:
		_notify_catalog_changed()
	if _active_instance != null and is_instance_valid(_active_instance):
		_active_instance.recipe_unlocked.emit(recipe_id, recipe.kind)
	return true

static func lock_recipe(recipe_id: String) -> void:
	ensure_init()
	if _unlocked.erase(recipe_id):
		_notify_catalog_changed()

static func unlock_all() -> void:
	ensure_init()
	for recipe in ItemDatabase.get_all_recipes():
		_grant(recipe, false)
	_notify_catalog_changed()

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

static func is_viewed(recipe_id: String) -> bool:
	ensure_init()
	return bool(_viewed.get(recipe_id, false))

static func mark_viewed(recipe_id: String) -> void:
	ensure_init()
	if not is_unlocked(recipe_id) or bool(_viewed.get(recipe_id, false)):
		return
	_viewed[recipe_id] = true
	if _active_instance != null and is_instance_valid(_active_instance):
		_active_instance.recipe_viewed.emit(recipe_id)

static func get_viewed_ids() -> Array[String]:
	ensure_init()
	var out: Array[String] = []
	for rid in _viewed.keys():
		if bool(_viewed.get(rid, false)):
			out.append(String(rid))
	out.sort()
	return out

static func load_viewed_ids(ids: Array) -> void:
	ensure_init()
	_viewed.clear()
	for rid in ids:
		var s := String(rid)
		if not s.is_empty():
			_viewed[s] = true

static func locked_recipes(kinds: Array) -> Array[Dictionary]:
	ensure_init()
	var previews: Array[Dictionary] = []
	var hidden: Array[Dictionary] = []
	for recipe in ItemDatabase.get_all_recipes():
		if recipe.kind not in kinds:
			continue
		match recipe_state(recipe):
			RecipeState.PREVIEW:
				previews.append(recipe)
			RecipeState.HIDDEN:
				hidden.append(recipe)
	previews.append_array(hidden)
	return previews

static func get_locked_craft_recipes() -> Array[Dictionary]:
	return locked_recipes(["craft"])

static func get_locked_mortar_recipes() -> Array[Dictionary]:
	return locked_recipes(["mortar"])

static func get_locked_alchemy_recipes() -> Array[Dictionary]:
	return locked_recipes(["alchemy"])

static func research_choices(material_id: String = "") -> Array[String]:
	ensure_init()
	var choices: Array[String] = []
	var best_priority := 0
	for recipe in ItemDatabase.get_all_recipes():
		var id := String(recipe.id)
		if not _can_research(recipe):
			continue
		if recipe.has("first_win") and not _first_wins.has(recipe.first_win) and current_layer <= int(recipe.layer):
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
