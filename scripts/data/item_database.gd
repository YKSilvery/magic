class_name ItemDatabase
extends RefCounted

static var _items: Dictionary = {}
static var _mortar_recipes: Array[Dictionary] = []
static var _craft_recipes: Array[Dictionary] = []
static var _alchemy_recipes: Array[Dictionary] = []
static var _initialized: bool = false
static var _mixture_rules: Array[Dictionary] = []

static func get_mixture_rules() -> Array[Dictionary]:
	return _mixture_rules

static func ensure_init() -> void:
	if _initialized:
		return
	_initialized = true
	_items.clear()
	_mortar_recipes.clear()
	_craft_recipes.clear()
	_alchemy_recipes.clear()


	_register({"id": "perfect_seed", "display_name": "完美的种子", "mass_kg": 0.05, "color": Color("#ab8250"),
		"placed_scene": preload("res://scenes/world/perfect_sapling.tscn"),
		"description": "种在附近的草地或泥土中。15–20 分钟后长成树，砍倒时必得一根完美的树枝。"})
	_register({"id": "thorn_seed", "display_name": "魔法荆棘种子", "mass_kg": 0.05, "color": Color("#a98cbd"),
		"placed_scene": preload("res://scenes/world/thorn_sapling.tscn"),
		"description": "种在附近的草地或泥土中，15–20 分钟后长成可采集的魔法荆棘。"})
	_register({"id": "perfect_branch", "display_name": "完美的树枝", "mass_kg": 0.25, "color": Color("#ad8558"),
		"description": "木纹笔直，枝梢从一处分叉。可以用魔法棘藤缠成法杖。"})
	_register({"id": "simple_wand", "display_name": "简易法杖", "category": "weapon", "weapon_type": "wand", "mass_kg": 0.40,
		"max_stack": 1, "color": Color("#ac94ba"), "channel_capacities": {"contents": 2.0}, "wear_per_charge_unit": 12.0,
		"description": "用魔法棘藤缠紧枝梢的轻巧木杖。充能后，手持并按 T 向光标发射。"})
	_register({"id": "ancient_wand", "display_name": "古老法杖", "category": "weapon", "weapon_type": "wand", "mass_kg": 0.75,
		"max_stack": 1, "color": Color("#74dcd0"), "channel_capacities": {"contents": 5.0}, "wear_per_charge_unit": 5.0,
		"description": "青铜箍保护着古杖的发光尖端。充能后，手持并按 T 向光标发射。"})
	_register({"id": "mat_fiber", "display_name": "魔法棘藤", "mass_kg": 0.15, "color": Color("#9689bf"),
		"description": "采自魔法荆棘的柔韧藤条，可以缠绕辉能晶制成认知水晶。"})
	_register({"id": "mat_metal", "display_name": "金属矿物", "mass_kg": 1.3, "color": Color("#8f9a99"),
		"description": "从矿脉开采的金属结核，可作合成平台的底座。"})
	_register({"id": "mat_parts", "display_name": "机械零件", "mass_kg": 0.65, "color": Color("#a68e64"),
		"description": "从古代机关回收的齿轮与连杆。"})
	_register({"id": "crude_pick", "display_name": "粗制镐子", "category": "tool", "mass_kg": 1.5,
		"max_stack": 1, "color": Color("#82999b"), "actions": {"pick": 24.0},
		"description": "以石尖撬开金属矿脉与辉能晶簇，也能安全拔取荆棘。"})
	_register({"id": "crude_hammer", "display_name": "粗制锤头", "category": "tool", "mass_kg": 2.1,
		"max_stack": 1, "color": Color("#a79d86"), "actions": {"hammer": 32.0},
		"description": "沉重的石锤可击碎机械外壳，回收残骸零件，也能压倒荆棘。"})
	_register({"id": "cognition_crystal", "display_name": "认知水晶", "category": "material",
		"mass_kg": 0.4, "color": Color("#a4dcd7"), "shape_type": "crystal",
		"description": "在认知祭坛投入一枚水晶和一份材料，可研究本层或更早层中使用该材料的未知高级配方。"})
	_register({"id": "advanced_platform", "display_name": "高级合成平台", "category": "station",
		"mass_kg": 30.0, "displacement_liters": 6.0, "max_stack": 1, "can_pick_up": false, "station_tier": 2,
		"color": Color("#8c9d94"), "shape_type": "workbench",
		"description": "回收机械构成的二阶制作平台，可承担普通工作台的全部制作。"})
	_register({"id": "recipe_scroll", "display_name": "配方卷轴", "category": "knowledge",
		"mass_kg": 0.1, "color": Color("#d9c18c"),
		"description": "阅读可学会本层或更早层的一项未知高级配方。没有可学配方时保留卷轴。"})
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
		"effects": {"heal_fraction": 0.04},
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
		"effects": {"agility": GameConfig.MOSS_AGILITY_STRENGTH},
		"description": "质地蓬松、极轻且富有回弹力的翠绿苔丝，纤维细密柔软，按压后会迅速恢复原状。",
	})
	_register({
		"id": "mat_wood",
		"display_name": "朽木",
		"category": "material",
		"mass_kg": 0.8,
		"volume_units": 0.7, "displacement_liters": 1.15,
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

	_register({"id": "mat_bubble_fruit", "display_name": "水泡果", "category": "material",
		"mass_kg": 0.35, "volume_units": 0.4, "displacement_liters": 0.36, "max_stack": 20, "color": Color("#80dbee"), "shape_type": "sphere",
		"description": "扎根池底的蓝色泡囊，宜潜到植株所在的台阶附近采集。可捣成泡泡水。"})

	# --- 2. Ground / Brewed Products ---
	_register({"id": "bubble_water", "display_name": "泡泡水", "category": "consumable",
		"mass_kg": 0.32, "volume_units": 0.4, "color": Color("#83e9ff"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"wet": 1.0, "damage_strength": 0.10},
		"description": "水泡果捣出的起泡汁液，需容器盛装。每份可施加 100% 潮湿并立即造成 10 点基础伤害。"})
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
		"effects": {"heal_fraction": 0.12},
		"is_liquid": true,
		"description": "由凝胶果捣药制成，需容器盛装。饮用后持续恢复共 12 kg 质量；可在炼药台进一步精炼。",
	})
	_register({
		"id": "fuel",
		"display_name": "跃迁燃料",
		"category": "fuel",
		"effects": {"flammable": 1.0},
		"mass_kg": 0.25,
		"volume_units": 0.25,
		"max_stack": 40,
		"color": Color(1.0, 0.45, 0.18),
		"shape_type": "cylinder",
		"is_consumable": false,
		"is_liquid": true,
		"description": "由辉能晶与导能树脂制成的液体。装在碗或瓶中，纯燃料可加注跃迁核心或修复传送门。",
	})
	_register({"id": "magic_glycerin", "display_name": "魔能甘油", "category": "consumable",
		"mass_kg": 0.30, "volume_units": 0.35, "color": Color("#ff6941"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"damage_strength": 1.0, "burning": 1.0},
		"description": "用魔法棘藤精炼的燃料。每份立即造成 100 点基础伤害，并施加满强度燃烧。"})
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
		"effects": {"agility": GameConfig.JUMP_POTION_AGILITY_STRENGTH},
		"is_liquid": true,
		"description": "由轻跃苔捣药制成，需容器盛装。增加敏捷，提高移动速度和跳跃初速度。",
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
		"effects": {"heal_fraction": 0.35},
		"is_liquid": true,
		"description": "凝胶在炼药台进一步制备的高纯恢复药剂，需容器盛装。持续恢复共 35 kg 质量。",
	})

	# --- 3. Crafted Equipment, Containers & Stations ---
	_register({
		"id": "wood_bowl",
		"display_name": "木碗",
		"category": "tool",
		"mass_kg": 0.6,
		"volume_units": 0.6, "displacement_liters": 0.95,
		"max_stack": 1,
		"color": Color(0.76, 0.54, 0.32),
		"shape_type": "bowl",
		"is_consumable": true,
		"is_container": true,
		"container_capacity": 4.0,
		"is_mortar_tool": true,
		"mortar_efficiency": 0.22,
		"description": "临时捣药装置兼容器（容量 4.0）。捣药缓慢且持续消耗耐久。新产物会混入原有内容物，碗满时可先分装再继续捣药。",
	})
	_register({
		"id": "simple_workbench",
		"station_tier": 1,
		"display_name": "简易工作台",
		"category": "station",
		"mass_kg": 12.0,
		"volume_units": 2.0, "displacement_liters": 15.5,
		"max_stack": 1,
		"color": Color(0.58, 0.42, 0.28),
		"shape_type": "workbench",
		"is_consumable": false,
		"can_pick_up": false,
		"description": "简易木制工作台，不可拾取。制作完成后将放置于地面，靠近它即可制作高级物品；每次制作会消耗工作台耐久，耐久归零时会爆裂损毁。",
	})
	_register({
		"id": "alchemy_workbench",
		"display_name": "炼药台",
		"category": "station",
		"is_brewing_station": true,
		"mass_kg": 15.0,
		"displacement_liters": 12.0,
		"max_stack": 1,
		"color": Color("#527d78"),
		"shape_type": "workbench",
		"channel_capacities": {"contents": 8.0},
		"can_pick_up": false,
		"description": "装有金属研钵和辉能晶的炼药台。放置后左键使用，能研磨及精炼。耐久归零时会碎裂。",
	})
	_register({
		"id": "glass_vial",
		"display_name": "晶石药瓶",
		"category": "container",
		"mass_kg": 0.35,
		"volume_units": 0.35, "displacement_liters": 1.15,
		"max_stack": 1,
		"color": Color(0.62, 0.90, 1.0),
		"shape_type": "vial",
		"is_consumable": true,
		"is_container": true,
		"container_capacity": 3.0,
		"shatter_radius": 2.5,
		"description": "容量 3 份，可盛装燃料、药水及混合液，也可投掷。",
	})
	_register({
		"id": "reinforced_bowl",
		"display_name": "加固木碗",
		"category": "tool",
		"mass_kg": 1.1,
		"volume_units": 0.8, "displacement_liters": 1.5,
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
		"channel_capacities": {"contents": 8.0},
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
		"actions": {"cut": 20.0},
		"description": "以碎石与木柄捆扎而成的粗制斧头。装备至主手后可用来砍伐树木。",
	})

	# --- Mortar (捣药) Recipes ---
	_register_recipe(_mortar_recipes, "mortar", {
		"id": "mortar_fuel",
		"name": "跃迁燃料（捣药）",
		"inputs": [
			{"item_id": "mat_crystal", "count": 1},
			{"item_id": "mat_resin", "count": 1},
		],
		"output_id": "fuel",
		"output_units": 2.0,
		"work_required": 100.0,
		"bowl_wear": 10.0,
		"description": "辉能晶×1 + 导能树脂×1 → 2 单位跃迁燃料（需容器盛装）",
	})
	_register_recipe(_mortar_recipes, "mortar", {
		"id": "mortar_gel",
		"name": "凝胶（捣药）",
		"inputs": [
			{"item_id": "mat_gel", "count": 1},
		],
		"output_id": "gel_paste",
		"output_units": 1.0,
		"work_required": 85.0,
		"bowl_wear": 7.0,
		"description": "凝胶果×1 → 1 份凝胶（需容器盛装；直接吃回血+12kg，可在炼药台进一步制备）",
	})
	_register_recipe(_mortar_recipes, "mortar", {
		"id": "mortar_potion_jump",
		"name": "轻跃药水（捣药）",
		"inputs": [
			{"item_id": "mat_moss", "count": 2},
		],
		"output_id": "potion_jump",
		"output_units": 1.0,
		"work_required": 95.0,
		"bowl_wear": 8.0,
		"description": "轻跃苔×2 → 1 份轻跃药水（需容器盛装；增加敏捷，随时间减弱）",
	})

	_register_recipe(_mortar_recipes, "mortar", {
		"id": "mortar_bubble_water",
		"name": "泡泡水（捣药）",
		"inputs": [{"item_id": "mat_bubble_fruit", "count": 1}],
		"output_id": "bubble_water",
		"output_units": 1.0,
		"work_required": 85.0,
		"bowl_wear": 7.0,
		"description": "水泡果×1 → 1 份泡泡水（需容器盛装）",
	})

	# --- Equipment Crafting (制作 / 敲铁砧小游戏) Recipes ---
	_register_recipe(_craft_recipes, "craft", {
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
	_register_recipe(_craft_recipes, "craft", {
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
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_alchemy_workbench",
		"name": "炼药台",
		"inputs": [
			{"item_id": "mat_wood", "count": 3},
			{"item_id": "mat_crystal", "count": 1},
			{"item_id": "mat_metal", "count": 2},
			{"item_id": "mat_fiber", "count": 2},
		],
		"output_id": "alchemy_workbench",
		"output_count": 1,
		"requires_workbench": true,
		"description": "朽木×3 + 辉能晶×1 + 金属矿物×2 + 魔法棘藤×2 → 炼药台",
	})
	_register_recipe(_craft_recipes, "craft", {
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
	_register_recipe(_craft_recipes, "craft", {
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
	_register_recipe(_craft_recipes, "craft", {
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
	_register_recipe(_craft_recipes, "craft", {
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


	_register_forest_recipe("thorn_seed", {"perfect_seed": 1, "mat_fiber": 1}, 0)
	_register_forest_recipe("simple_wand", {"perfect_branch": 1, "mat_fiber": 1}, 0)
	_register_forest_recipe("crude_pick", {"mat_wood": 2, "mat_pebble": 2}, 1)
	_register_forest_recipe("crude_hammer", {"mat_wood": 2, "mat_pebble": 3}, 1)
	_register_forest_recipe("cognition_crystal", {"mat_fiber": 1, "mat_crystal": 1}, 0)
	_register_forest_recipe("advanced_platform", {"mat_metal": 3, "mat_parts": 2}, 1, -1)

	# --- Alchemy Station Advanced Refinement (炼药台进阶制备) ---
	_register_recipe(_alchemy_recipes, "alchemy", {
		"id": "alchemy_heal_potion",
		"name": "精炼凝胶药剂（炼药台）",
		"inputs": [{"item_id": "mat_bubble_fruit", "count": 1}],
		"liquid_input": {"item_id": "gel_paste", "units": 2.0},
		"output_id": "potion_heal",
		"output_units": 1.0,
		"description": "容器中凝胶 2 份 + 水泡果 1 颗 → 1 份精炼凝胶药剂（+35 kg 强效回血，装入容器）",
	})

	_register_recipe(_alchemy_recipes, "alchemy", {
		"id": "alchemy_magic_glycerin", "name": "魔能甘油（炼药台）",
		"inputs": [{"item_id": "mat_fiber", "count": 1}],
		"liquid_input": {"item_id": "fuel", "units": 1.0},
		"output_id": "magic_glycerin", "output_units": 1.0,
		"description": "容器中燃料 1 份 + 魔法棘藤 1 份 → 1 份魔能甘油。",
	})

# Recipe knowledge is independent of workshop requirements. Existing records
# belong to layer one; an advanced record declares its own grade and layer.
static func _register_recipe(collection: Array[Dictionary], kind: String, recipe: Dictionary) -> void:
	recipe.merge({"grade": "normal", "layer": 1}, false)
	recipe["kind"] = kind
	recipe["requires_container"] = _items[recipe.output_id].is_liquid
	collection.append(recipe)

static func _register_forest_recipe(output: String, materials: Dictionary, tier: int, research_priority: int = 0) -> void:
	var inputs := []
	for id in materials:
		inputs.append({"item_id": id, "count": materials[id]})
	var def: ItemDefinition = _items[output]
	_register_recipe(_craft_recipes, "craft", {"id": "craft_" + output, "name": def.display_name, "inputs": inputs,
		"output_id": output, "output_count": 1, "requires_workbench": tier > 0,
		"station_tier": tier,
		"research_priority": research_priority, "description": def.description})

static func _register(cfg: Dictionary) -> void:
	var def := ItemDefinition.new()
	def.layer = int(cfg.get("layer", 1))
	def.id = String(cfg["id"])
	def.display_name = String(cfg["display_name"])
	def.category = String(cfg.get("category", "material"))
	def.weapon_type = String(cfg.get("weapon_type", ""))
	def.wear_per_charge_unit = float(cfg.get("wear_per_charge_unit", 0.0))
	def.mass_kg = float(cfg.get("mass_kg", 0.5))
	def.volume_units = float(cfg.get("volume_units", 0.5))
	def.displacement_liters = float(cfg.get("displacement_liters", def.volume_units))
	def.max_stack = int(cfg.get("max_stack", 20))
	def.color = cfg.get("color", Color.WHITE)
	def.shape_type = String(cfg.get("shape_type", "box"))
	def.is_consumable = bool(cfg.get("is_consumable", false))
	def.placed_scene = cfg.get("placed_scene")
	def.actions = cfg.get("actions", {}).duplicate(true)
	def.effects = cfg.get("effects", {}).duplicate(true)
	def.channel_capacities = cfg.get("channel_capacities", {}).duplicate(true)
	def.is_liquid = bool(cfg.get("is_liquid", false))
	def.is_container = bool(cfg.get("is_container", false))
	def.container_capacity = float(cfg.get("container_capacity", 0.0))
	def.shatter_radius = float(cfg.get("shatter_radius", 0.0))
	def.is_mortar_tool = bool(cfg.get("is_mortar_tool", false))
	def.mortar_efficiency = float(cfg.get("mortar_efficiency", 1.0))
	def.tool_type = String(cfg.get("tool_type", ""))
	def.station_tier = int(cfg.get("station_tier", 0))
	def.is_brewing_station = bool(cfg.get("is_brewing_station", false))
	def.can_pick_up = bool(cfg.get("can_pick_up", true))
	def.description = String(cfg.get("description", ""))
	_items[def.id] = def

static func get_item(item_id: String) -> ItemDefinition:
	ensure_init()
	return _items.get(item_id, null)

static func get_liquid_ids_for_layer(layer: int) -> Array[String]:
	ensure_init()
	var ids: Array[String] = []
	for item: ItemDefinition in _items.values():
		if item.is_liquid and item.layer <= layer:
			ids.append(item.id)
	return ids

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

static func recipe_inputs(recipe: Dictionary) -> Array:
	var inputs: Array = recipe.get("inputs", [])
	if recipe.has("liquid_input"):
		return inputs + [{"item_id": recipe.liquid_input.item_id, "count": recipe.liquid_input.units}]
	return inputs

static func get_all_recipes() -> Array[Dictionary]:
	ensure_init()
	return _mortar_recipes + _craft_recipes + _alchemy_recipes

static func get_recipe(recipe_id: String) -> Dictionary:
	for recipe in get_all_recipes():
		if recipe.id == recipe_id:
			return recipe
	return {}
