class_name RecipeUnlockManager
extends Node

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
	if not silent and is_instance_valid(_active_instance):
		_active_instance.first_win.emit(enemy, ids)
	return true

static func unlock_hint(id: String) -> String:
	var enemy := String(ItemDatabase.get_recipe(id).get("first_win", ""))
	if enemy.is_empty():
		return "在认知祭坛用认知水晶与对应样本研究。"
	var reward: Dictionary = ItemDatabase.FIRST_WINS[enemy]
	return "首次击败%s自动掌握%s。进入下一层后也可在认知祭坛补学。" % [reward.enemy, reward.tech]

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

static func is_viewed(recipe_id: String) -> bool:
	ensure_init()
	return bool(_viewed.get(recipe_id, false))

static func mark_viewed(recipe_id: String) -> void:
	ensure_init()
	if recipe_id.is_empty() or bool(_viewed.get(recipe_id, false)):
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

static func get_locked_craft_recipes() -> Array[Dictionary]:
	ensure_init()
	var out: Array[Dictionary] = []
	for r in ItemDatabase.get_craft_recipes():
		if not is_unlocked(String(r["id"])) and int(r.get("layer", 1)) <= current_layer:
			out.append(r)
	return out

static func get_locked_mortar_recipes() -> Array[Dictionary]:
	ensure_init()
	var out: Array[Dictionary] = []
	for r in ItemDatabase.get_mortar_recipes():
		if not is_unlocked(String(r["id"])) and int(r.get("layer", 1)) <= current_layer:
			out.append(r)
	return out

static func get_locked_alchemy_recipes() -> Array[Dictionary]:
	ensure_init()
	var out: Array[Dictionary] = []
	for r in ItemDatabase.get_alchemy_recipes():
		if not is_unlocked(String(r["id"])) and int(r.get("layer", 1)) <= current_layer:
			out.append(r)
	return out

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
