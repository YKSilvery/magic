class_name ItemDatabase
extends RefCounted

static var _items: Dictionary = {}
static var _mortar_recipes: Array[Dictionary] = []
static var _craft_recipes: Array[Dictionary] = []
static var _alchemy_recipes: Array[Dictionary] = []
static var _initialized: bool = false

static func ensure_init() -> void:
	if _initialized:
		return
	_initialized = true
	_items.clear()
	_mortar_recipes.clear()
	_craft_recipes.clear()
	_alchemy_recipes.clear()

	# --- 1. Raw Harvestable Materials (durability bar represents Material Quality / 质量) ---
	_register({
		"id": "mat_gel",
		"display_name": "凝胶果",
		"category": "material",
		"mass_kg": 0.5,
		"volume_units": 0.5,
		"max_stack": 20,
		"color": Color(0.35, 0.92, 0.48),
		"shape_type": "sphere",
		"is_consumable": true,
		"heal_mass_kg": 4.0,
		"description": "表皮半透明、触感软弹的浆果，内部饱含清凉微甜的胶质汁液，散发淡淡草木清香，轻捏会微微回弹。",
	})
	_register({
		"id": "mat_resin",
		"display_name": "导能树脂",
		"category": "material",
		"mass_kg": 0.3,
		"volume_units": 0.5,
		"max_stack": 20,
		"color": Color(0.95, 0.68, 0.22),
		"shape_type": "drop",
		"is_consumable": false,
		"description": "琥珀色半凝固天然树脂，质地粘稠拉丝，带有温润的松木香气，表面隐约可见细微的金色光纹。",
	})
	_register({
		"id": "mat_crystal",
		"display_name": "辉能晶",
		"category": "material",
		"mass_kg": 2.0,
		"volume_units": 1.0,
		"max_stack": 20,
		"color": Color(0.35, 0.85, 1.0),
		"shape_type": "crystal",
		"is_consumable": false,
		"description": "棱面分明的冰蓝色矿晶，手感冰凉且分量沉实，晶体内部持续透出稳定而清冽的微光。",
	})
	_register({
		"id": "mat_moss",
		"display_name": "轻跃苔",
		"category": "material",
		"mass_kg": 0.2,
		"volume_units": 0.5,
		"max_stack": 20,
		"color": Color(0.62, 0.95, 0.38),
		"shape_type": "moss",
		"is_consumable": true,
		"buff_id": "buff_moss_raw",
		"description": "质地蓬松、极轻且富有回弹力的翠绿苔丝，纤维细密柔软，按压后会迅速恢复原状。",
	})
	_register({
		"id": "mat_wood",
		"display_name": "朽木",
		"category": "material",
		"mass_kg": 0.8,
		"volume_units": 0.7,
		"max_stack": 20,
		"color": Color(0.64, 0.44, 0.26),
		"shape_type": "wood",
		"is_consumable": false,
		"description": "表面布满细密木纹的干燥枯木，质地疏松轻巧，断口呈暖褐色并带有淡淡的干燥木屑气息。",
	})
	_register({
		"id": "mat_pebble",
		"display_name": "碎石",
		"category": "material",
		"mass_kg": 0.4,
		"volume_units": 0.3,
		"max_stack": 20,
		"color": Color(0.68, 0.70, 0.68),
		"shape_type": "pebble",
		"is_consumable": false,
		"description": "表面微糙、棱角经风化磨圆的小块灰白碎石，质地坚硬致密，拿在手中沉甸甸的。",
	})

	# --- 2. Ground / Brewed Products ---
	_register({
		"id": "gel_paste",
		"display_name": "凝胶",
		"category": "consumable",
		"mass_kg": 0.45,
		"volume_units": 0.45,
		"max_stack": 20,
		"color": Color(0.24, 0.96, 0.66),
		"shape_type": "gel",
		"is_consumable": true,
		"heal_mass_kg": 12.0,
		"requires_container": true,
		"description": "由凝胶果捣药制成，需容器盛装。食用快速回血（较少 +12 kg）；可在炼药台进一步精炼。",
	})
	_register({
		"id": "fuel",
		"display_name": "跃迁燃料",
		"category": "fuel",
		"mass_kg": 0.25,
		"volume_units": 0.25,
		"max_stack": 40,
		"color": Color(1.0, 0.45, 0.18),
		"shape_type": "cylinder",
		"is_consumable": false,
		"requires_container": false,
		"description": "由辉能晶与导能树脂捣药制成，送入跃迁核心供星际跃迁消耗。",
	})
	_register({
		"id": "potion_jump",
		"display_name": "轻跃药水",
		"category": "consumable",
		"mass_kg": 0.25,
		"volume_units": 0.4,
		"max_stack": 10,
		"color": Color(0.78, 0.42, 1.0),
		"shape_type": "bottle",
		"is_consumable": true,
		"buff_id": "buff_jump",
		"requires_container": true,
		"description": "由轻跃苔捣药制成，需容器盛装。60秒内水平初速度×1.30、竖直初速度×1.15。",
	})
	_register({
		"id": "potion_heal",
		"display_name": "精炼凝胶药剂",
		"category": "consumable",
		"mass_kg": 0.35,
		"volume_units": 0.45,
		"max_stack": 10,
		"color": Color(0.22, 1.0, 0.85),
		"shape_type": "bottle",
		"is_consumable": true,
		"heal_mass_kg": 35.0,
		"requires_container": true,
		"description": "凝胶在炼药台进一步制备的高纯恢复药剂，需容器盛装。立即恢复 +35 kg 质量。",
	})

	# --- 3. Crafted Equipment, Containers & Stations ---
	_register({
		"id": "wood_bowl",
		"display_name": "木碗",
		"category": "tool",
		"mass_kg": 0.6,
		"volume_units": 0.6,
		"max_stack": 1,
		"color": Color(0.76, 0.54, 0.32),
		"shape_type": "bowl",
		"is_consumable": true,
		"is_container": true,
		"container_capacity": 4.0,
		"is_mortar_tool": true,
		"mortar_efficiency": 0.22,
		"description": "临时捣药装置兼容器（容量 4.0）。捣药效率极慢且持续掉耐久；碗内旧内容物会与新产物不可分离地混合，超容将溢出。",
	})
	_register({
		"id": "simple_workbench",
		"display_name": "简易工作台",
		"category": "station",
		"mass_kg": 3.5,
		"volume_units": 2.0,
		"max_stack": 1,
		"color": Color(0.58, 0.42, 0.28),
		"shape_type": "workbench",
		"is_consumable": false,
		"can_pick_up": false,
		"description": "简易木制工作台，不可拾取。制作完成后将放置于地面，靠近它即可制作高级物品；每次制作会消耗工作台耐久，耐久归零时会爆裂损毁。",
	})
	_register({
		"id": "glass_vial",
		"display_name": "晶石药瓶",
		"category": "container",
		"mass_kg": 0.35,
		"volume_units": 0.35,
		"max_stack": 1,
		"color": Color(0.62, 0.90, 1.0),
		"shape_type": "vial",
		"is_consumable": true,
		"is_container": true,
		"container_capacity": 3.0,
		"description": "纯净容器（容量 3.0），专门盛装药水与凝胶，避免在木碗中意外混杂。",
	})
	_register({
		"id": "reinforced_bowl",
		"display_name": "加固木碗",
		"category": "tool",
		"mass_kg": 1.1,
		"volume_units": 0.8,
		"max_stack": 1,
		"color": Color(0.84, 0.64, 0.30),
		"shape_type": "bowl",
		"is_consumable": true,
		"is_container": true,
		"container_capacity": 6.0,
		"is_mortar_tool": true,
		"mortar_efficiency": 0.58,
		"description": "树脂加固的大型木碗（容量 6.0），捣药更快、耐久损耗更低，同样兼作容器。",
	})
	_register({
		"id": "stone_mortar",
		"display_name": "晶石研钵",
		"category": "tool",
		"mass_kg": 2.2,
		"volume_units": 1.0,
		"max_stack": 1,
		"color": Color(0.55, 0.66, 0.78),
		"shape_type": "bowl",
		"is_consumable": false,
		"is_container": false,
		"is_mortar_tool": true,
		"mortar_efficiency": 1.10,
		"description": "高效率便携捣药具（效率 110%，高耐久），不作容器使用，成品需装入药瓶或木碗。",
	})
	_register({
		"id": "crude_axe",
		"display_name": "粗制斧头",
		"category": "tool",
		"mass_kg": 1.6,
		"volume_units": 1.0,
		"max_stack": 1,
		"color": Color(0.70, 0.58, 0.44),
		"shape_type": "axe",
		"is_consumable": false,
		"tool_type": "axe",
		"description": "以碎石与木柄捆扎而成的粗制斧头。装备至主手后可用来砍伐树木。",
	})

	# --- Mortar (捣药) Recipes ---
	_mortar_recipes.append({
		"id": "mortar_fuel",
		"name": "跃迁燃料（捣药）",
		"inputs": [
			{"item_id": "mat_crystal", "count": 1},
			{"item_id": "mat_resin", "count": 1},
		],
		"output_id": "fuel",
		"output_units": 2.0,
		"requires_container": false,
		"work_required": 100.0,
		"bowl_wear": 10.0,
		"description": "辉能晶×1 + 导能树脂×1 → 2 单位跃迁燃料（可直接收纳，也可暂存容器）",
	})
	_mortar_recipes.append({
		"id": "mortar_gel",
		"name": "凝胶（捣药）",
		"inputs": [
			{"item_id": "mat_gel", "count": 1},
		],
		"output_id": "gel_paste",
		"output_units": 1.0,
		"requires_container": true,
		"work_required": 85.0,
		"bowl_wear": 7.0,
		"description": "凝胶果×1 → 1 份凝胶（需容器盛装；直接吃回血+12kg，可在炼药台进一步制备）",
	})
	_mortar_recipes.append({
		"id": "mortar_potion_jump",
		"name": "轻跃药水（捣药）",
		"inputs": [
			{"item_id": "mat_moss", "count": 2},
		],
		"output_id": "potion_jump",
		"output_units": 1.0,
		"requires_container": true,
		"work_required": 95.0,
		"bowl_wear": 8.0,
		"description": "轻跃苔×2 → 1 份轻跃药水（需容器盛装；60s 强效跳跃增益）",
	})

	# --- Equipment Crafting (制作 / 敲铁砧小游戏) Recipes ---
	_craft_recipes.append({
		"id": "craft_wood_bowl",
		"name": "木碗",
		"inputs": [
			{"item_id": "mat_wood", "count": 2},
		],
		"output_id": "wood_bowl",
		"output_count": 1,
		"requires_workbench": false,
		"description": "朽木×2 → 木碗（临时捣药装置 + 容量 4.0 容器）",
	})
	_craft_recipes.append({
		"id": "craft_workbench",
		"name": "简易工作台",
		"inputs": [
			{"item_id": "mat_wood", "count": 3},
			{"item_id": "mat_resin", "count": 2},
		],
		"output_id": "simple_workbench",
		"output_count": 1,
		"requires_workbench": false,
		"description": "朽木×3 + 导能树脂×2 → 简易工作台（解锁更多装备制作）",
	})
	_craft_recipes.append({
		"id": "craft_glass_vial",
		"name": "晶石药瓶",
		"inputs": [
			{"item_id": "mat_crystal", "count": 1},
			{"item_id": "mat_wood", "count": 1},
		],
		"output_id": "glass_vial",
		"output_count": 1,
		"requires_workbench": true,
		"description": "辉能晶×1 + 朽木×1 → 晶石药瓶（容量 3.0 专用药水容器）",
	})
	_craft_recipes.append({
		"id": "craft_reinforced_bowl",
		"name": "加固木碗",
		"inputs": [
			{"item_id": "mat_wood", "count": 3},
			{"item_id": "mat_resin", "count": 1},
		],
		"output_id": "reinforced_bowl",
		"output_count": 1,
		"requires_workbench": true,
		"description": "朽木×3 + 导能树脂×1 → 加固木碗（容量 6.0，更高捣药效率）",
	})
	_craft_recipes.append({
		"id": "craft_stone_mortar",
		"name": "晶石研钵",
		"inputs": [
			{"item_id": "mat_crystal", "count": 2},
			{"item_id": "mat_wood", "count": 2},
		],
		"output_id": "stone_mortar",
		"output_count": 1,
		"requires_workbench": true,
		"description": "辉能晶×2 + 朽木×2 → 晶石研钵（110% 便携捣药效率，不作容器）",
	})
	_craft_recipes.append({
		"id": "craft_crude_axe",
		"name": "粗制斧头",
		"inputs": [
			{"item_id": "mat_pebble", "count": 2},
			{"item_id": "mat_wood", "count": 2},
		],
		"output_id": "crude_axe",
		"output_count": 1,
		"requires_workbench": true,
		"description": "碎石×2 + 朽木×2 → 粗制斧头（在简易工作台制作，装备主手可砍伐树木）",
	})

	# --- Alchemy Station Advanced Refinement (炼药台进阶制备) ---
	_alchemy_recipes.append({
		"id": "alchemy_heal_potion",
		"name": "精炼凝胶药剂（炼药台）",
		"requires_gel_units": 2.0,
		"output_id": "potion_heal",
		"output_units": 1.0,
		"core_fuel_cost": GameConfig.ALCHEMY_FUEL_COST,
		"description": "容器中凝胶 2.0 份 + 0.1 核心燃料 → 1 份精炼凝胶药剂（+35 kg 强效回血，装入容器）",
	})

static func _register(cfg: Dictionary) -> void:
	var def := ItemDefinition.new()
	def.id = String(cfg["id"])
	def.display_name = String(cfg["display_name"])
	def.category = String(cfg.get("category", "material"))
	def.mass_kg = float(cfg.get("mass_kg", 0.5))
	def.volume_units = float(cfg.get("volume_units", 0.5))
	def.max_stack = int(cfg.get("max_stack", 20))
	def.color = cfg.get("color", Color.WHITE)
	def.shape_type = String(cfg.get("shape_type", "box"))
	def.is_consumable = bool(cfg.get("is_consumable", false))
	def.heal_mass_kg = float(cfg.get("heal_mass_kg", 0.0))
	def.buff_id = String(cfg.get("buff_id", ""))
	def.requires_container = bool(cfg.get("requires_container", false))
	def.is_container = bool(cfg.get("is_container", false))
	def.container_capacity = float(cfg.get("container_capacity", 0.0))
	def.is_mortar_tool = bool(cfg.get("is_mortar_tool", false))
	def.mortar_efficiency = float(cfg.get("mortar_efficiency", 1.0))
	def.tool_type = String(cfg.get("tool_type", ""))
	def.can_pick_up = bool(cfg.get("can_pick_up", true))
	def.description = String(cfg.get("description", ""))
	_items[def.id] = def

static func get_item(item_id: String) -> ItemDefinition:
	ensure_init()
	return _items.get(item_id, null)

static func get_all_item_ids() -> Array[String]:
	ensure_init()
	var ids: Array[String] = []
	for k in _items.keys():
		ids.append(String(k))
	return ids

static func get_mortar_recipes() -> Array[Dictionary]:
	ensure_init()
	return _mortar_recipes

static func get_craft_recipes() -> Array[Dictionary]:
	ensure_init()
	return _craft_recipes

static func get_alchemy_recipes() -> Array[Dictionary]:
	ensure_init()
	return _alchemy_recipes

static func get_recipes() -> Array[Dictionary]:
	ensure_init()
	return _mortar_recipes

static func get_recipe(recipe_id: String) -> Dictionary:
	ensure_init()
	for r in _mortar_recipes:
		if r["id"] == recipe_id:
			return r
	for r in _craft_recipes:
		if r["id"] == recipe_id:
			return r
	for r in _alchemy_recipes:
		if r["id"] == recipe_id:
			return r
	return {}
