class_name ItemDatabase
extends RefCounted

const _WandModuleCatalog := preload("res://scripts/systems/wand_module_catalog.gd")

# Stable enemy keys are shared by saves, combat and co-op.
const FIRST_WINS := {
	"giant_flame_flower": {"enemy": "巨型火焰花", "tech": "花芯加工",
		"recipes": ["craft_mod_flame_burst"]},
	"rhino_beetle": {"enemy": "重型独角仙", "tech": "重角加工",
		"recipes": ["craft_mod_rhino_pressure", "craft_advanced_tool_belt"]},
	"tiger_beetle": {"enemy": "巨型虎甲虫", "tech": "鞘翅加工",
		"recipes": ["craft_mod_tiger_accel"]},
	"giant_spore_flower": {"enemy": "巨型孢子花", "tech": "生物加工",
		"recipes": ["mortar_spore_toxin", "craft_mod_spore_scatter"]},
	"crystal_floatstone": {"enemy": "晶能浮石", "tech": "古代精馏技术",
		"recipes": ["craft_distiller"]},
	"archipelago_floatstone": {"enemy": "群岛的晶能浮石", "tech": "礁甲加工",
		"recipes": ["craft_reef_flask"]},
	"ancient_patroller": {"enemy": "古代巡逻者", "tech": "机械加工",
		"recipes": ["craft_refined_pick", "craft_refined_axe"]},
}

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
		"description": "种在附近的草地或泥土中，5–10 分钟后长成树，砍倒时必得一根完美的树枝。获取：砍伐森林树木几率掉落，或开启遗迹宝箱获得。"})
	_register({"id": "thorn_seed", "display_name": "魔法荆棘种子", "mass_kg": 0.05, "color": Color("#a98cbd"),
		"placed_scene": preload("res://scenes/world/thorn_sapling.tscn"),
		"description": "种在附近的草地或泥土中，5–10 分钟后长成可采集的魔法荆棘。获取：用完美的种子与魔法棘藤直接制作获得。"})
	_register({"id": "perfect_branch", "display_name": "完美的树枝", "mass_kg": 0.25, "color": Color("#ad8558"),
		"description": "木纹笔直，枝梢从一处分叉。获取：砍伐森林树木时有几率掉落（砍倒由完美的种子长成的树必得）。"})
	_register({"id": "simple_wand", "display_name": "基础引液杖", "category": "weapon", "weapon_type": "wand", "mass_kg": 0.40,
		"max_stack": 1, "color": Color("#ac94ba"), "wear_per_charge_unit": 12.0,
		"description": "用魔法棘藤捆扎朽木制成的轻巧引液杖（3×3 回路盘）。装配导液管并在弹匣装入药瓶后，手持并右键向光标发射。"})
	_register({"id": "ancient_wand", "display_name": "古代引液杖", "category": "weapon", "weapon_type": "wand", "mass_kg": 0.75,
		"max_stack": 1, "color": Color("#74dcd0"), "wear_per_charge_unit": 5.0,
		"description": "青铜箍保护着古杖的发光尖端（4×3 回路盘，内置固定三通管）。装配导液管并在弹匣装入药瓶后，手持并右键向光标发射。"})
	_register({"id": "pipe_straight", "display_name": "直通导液管", "category": "wand_module", "layer": 1, "mass_kg": 0.06,
		"volume_units": 0.15, "max_stack": 16, "color": Color(0.56, 0.78, 0.84), "shape_type": "cylinder",
		"description": "连接相对的两个接口，让药液直行。可旋转。"})
	_register({"id": "pipe_elbow", "display_name": "L形弯液管", "category": "wand_module", "layer": 1, "mass_kg": 0.06,
		"volume_units": 0.15, "max_stack": 16, "color": Color(0.52, 0.76, 0.82), "shape_type": "cylinder",
		"description": "让药液转弯 90°。可旋转。"})
	_register({"id": "pipe_tee", "display_name": "T形三通管", "category": "wand_module", "layer": 1, "mass_kg": 0.08,
		"volume_units": 0.18, "max_stack": 16, "color": Color(0.62, 0.82, 0.86), "shape_type": "cylinder",
		"description": "一路进、两路出时分流。两路进、一路出时合流。"})
	_register({"id": "nozzle_lob", "display_name": "抛投嘴", "category": "wand_module", "layer": 1, "mass_kg": 0.09,
		"volume_units": 0.18, "max_stack": 16, "color": Color(0.76, 0.58, 0.38), "shape_type": "cylinder",
		"description": "把药液高高抛出，越过低矮障碍，在落点溅向四周。"})
	_register({"id": "nozzle_spray", "display_name": "雾化喷嘴", "category": "wand_module", "layer": 1, "mass_kg": 0.08,
		"volume_units": 0.16, "max_stack": 16, "color": Color(0.66, 0.86, 0.90), "shape_type": "cylinder",
		"description": "向前喷出扇形药雾，持续 1.4 秒。目标一直留在雾中，药液最多生效 8 次。"})
	_register({"id": "nozzle_jet", "display_name": "高压射流嘴", "category": "wand_module", "layer": 1, "mass_kg": 0.12,
		"volume_units": 0.20, "max_stack": 16, "color": Color(0.78, 0.72, 0.44), "shape_type": "cylinder",
		"description": "瞬间射出一道药液，沿直线击退最多 3 个目标。每多 1 次穿透，可多击中 1 个目标。"})
	_register({"id": "nozzle_nova", "display_name": "汽化环", "category": "wand_module", "layer": 1, "mass_kg": 0.11,
		"volume_units": 0.18, "max_stack": 16, "color": Color(0.76, 0.88, 0.88), "shape_type": "cylinder",
		"description": "从施法处向四周扩散一圈药雾，扫过的目标都会沾上药液。"})
	_register({"id": "nozzle_orb", "display_name": "驻留嘴", "category": "wand_module", "layer": 1, "mass_kg": 0.10,
		"volume_units": 0.18, "max_stack": 16, "color": Color(0.68, 0.78, 0.96), "shape_type": "cylinder",
		"description": "在前方留下悬浮药球，持续 3 秒。每 0.2 秒对接触者生效一次，你自己也会受影响。"})
	for module_entry in _WandModuleCatalog.get_item_entries():
		_register(module_entry)
	_register({"id": "mat_fiber", "display_name": "魔法棘藤", "mass_kg": 0.15, "color": Color("#9689bf"),
		"description": "采自魔法荆棘的柔韧藤条，可缠绕辉能晶制成认知水晶。获取：用镐安全采集野外及种植的魔法荆棘（赤手会被刺伤），或开启遗迹宝箱获得。"})
	_register({"id": "mat_metal", "display_name": "金属矿物", "mass_kg": 1.3, "color": Color("#8f9a99"),
		"description": "从矿脉开采的金属结核，可作高级合成平台的底座。获取：用镐开采金属矿脉，或击败古代巡逻者、开启遗迹宝箱获得。"})
	_register({"id": "mat_parts", "display_name": "机械零件", "mass_kg": 0.65, "color": Color("#a68e64"),
		"description": "从古代机关回收的齿轮与连杆。可用镐拆解机械残骸和已触发的机关，或击败古代机关石柱、古代巡逻者、晶能浮石。遗迹宝箱也可能开出。"})
	_register({"id": "crude_pick", "display_name": "粗制镐子", "category": "tool", "weapon_type": "melee", "mass_kg": 1.5,
		"max_stack": 1, "color": Color("#82999b"), "actions": {"pick": 24.0, "damage_strength": 0.07},
		"description": "以石尖打造的粗制镐子，可开采岩石、金属矿脉与辉能晶簇，也可拆解机械残骸与石碑、安全采集荆棘；紧急时可近战横扫防身。"})
	_register({"id": "cognition_crystal", "display_name": "认知水晶", "category": "material",
		"mass_kg": 0.4, "color": Color("#a4dcd7"), "shape_type": "crystal",
		"description": "在认知祭坛投入一枚水晶和一个普通、罕见或稀有法杖构件，可从另外三个同级构件中选一个。获取：用魔法棘藤与辉能晶直接制作获得。"})
	_register({"id": "advanced_platform", "display_name": "高级合成平台", "category": "station",
		"mass_kg": 30.0, "displacement_liters": 6.0, "max_stack": 1, "can_pick_up": false, "station_tier": 2,
		"color": Color("#8c9d94"), "shape_type": "workbench",
		"description": "回收机械构成的二阶制作平台，可承担普通工作台的全部制作。"})
	_register({"id": "recipe_scroll", "display_name": "配方卷轴", "category": "knowledge",
		"mass_kg": 0.1, "color": Color("#d9c18c"),
		"description": "旧版卷轴。阅读可随机补学一项之前层级的未知高级配方，没有可学配方时保留。"})
	_register({"id": "old_electronic_record", "display_name": "旧电子记录", "category": "knowledge", "rarity": "rare",
		"mass_kg": 0.18, "max_stack": 1, "color": Color("#78d9cd"),
		"description": "野外调查队留下的记录终端。阅读日志可在本层地图上标出一顶旧帐篷。可重复阅读，跨层后仍能查看原文。偶尔能在宝箱和旧背包里找到。"})
	_register({"id": "old_backpack", "display_name": "旧背包", "category": "container",
		"mass_kg": 1.6, "displacement_liters": 3.0, "max_stack": 1, "can_pick_up": false, "color": Color("#d8bd85"),
		"description": "挂在树枝上的旧帆布单肩包。树倒后会掉下来，打开可获得少量物资或装备，比宝箱更容易找到旧电子记录。"})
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
		"description": "表皮半透明、触感软弹的浆果，内部饱含清凉微甜的胶质汁液，轻捏会微微回弹。获取：采集野外凝胶果植株（荧光菌林等林地常见），或开启遗迹宝箱获得。",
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
		"description": "琥珀色半凝固天然树脂，质地粘稠拉丝，带有温润的松木香气，表面隐约可见金色光纹。获取：采集野外树脂节点（琥珀树脂林等密林常见），或开启遗迹宝箱获得。",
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
		"description": "棱面分明的冰蓝色矿晶，手感冰凉且分量沉实，内部透出稳定微光。可用镐开采高地的辉能晶簇，或击败晶能浮石、古代机关石柱。遗迹宝箱也可能开出。",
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
		"description": "质地蓬松、极轻且富有回弹力的翠绿苔丝，纤维细密柔软，按压后会迅速回弹。获取：采集野外轻跃苔节点（菌林与沼泽群系常见）、击败巨型青蛙或开启遗迹宝箱。",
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
		"description": "表面布满细密木纹的干燥枯木，质地疏松轻巧，断口呈暖褐色。获取：采集野外朽木堆，或用斧头砍伐森林树木并劈开倒木获得。",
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
		"description": "表面微糙、棱角经风化磨圆的小块灰白碎石，质地坚硬致密。获取：在野外与遗迹地面直接拾取，或敲碎野外石块获得。",
	})

	_register({"id": "mat_bubble_fruit", "display_name": "水泡果", "category": "material",
		"mass_kg": 0.35, "volume_units": 0.4, "displacement_liters": 0.36, "max_stack": 20, "color": Color("#80dbee"), "shape_type": "sphere",
		"description": "扎根池底的蓝色泡囊，可捣成泡泡水或用于炼药。获取：潜入水池采集池底水泡果植株，或击败水泡花、巨型青蛙获得。"})
	_register({"id": "mat_float_sac", "display_name": "浮囊", "category": "material",
		"mass_kg": 0.15, "volume_units": 0.45, "max_stack": 20, "color": Color("#8fd8e6"), "shape_type": "sphere",
		"description": "水泡花体内充满轻盈气体的半透明囊泡。陆地上仅计正常重量，入水时每个浮囊可抵消约 6 kg 的水中负重，帮助上浮。获取：击败水泡花掉落。"})

	_register({"id": "mat_adhesive_fruit", "display_name": "魔黏果", "category": "material",
		"mass_kg": 0.35, "volume_units": 0.4, "max_stack": 20, "color": Color("#b8bd47"), "shape_type": "sphere",
		"description": "沾着金绿色黏胶的小果，可捣制成魔黏液。获取：在沼泽与裂隙盆地使用带切割力的工具（如斧头）采集魔黏草获得。"})
	_register({"id": "mat_extension_leaf", "display_name": "延展叶", "category": "material",
		"mass_kg": 0.25, "volume_units": 0.4, "max_stack": 20, "color": Color("#ac87e5"), "shape_type": "leaf",
		"description": "从延展灌木摘下的卷叶，回弹时会把采集者掀飞。获取：在密林与废墟区域多次击打延展灌木采集获得。"})
	_register({"id": "mat_flame_petal", "display_name": "火焰花瓣", "category": "material", "layer": 1,
		"mass_kg": 0.25, "volume_units": 0.4, "max_stack": 20, "color": Color("#ff6230"), "shape_type": "petal",
		"description": "采自野外稀有火焰花的炽热花瓣，可在木碗、研钵或炼药台中捣成燃烧汁液。获取：白昼在野外探索并采摘绽放的火焰花植株获得。"})
	_register({"id": "mat_night_frost_fruit", "display_name": "夜霜果", "category": "material", "layer": 1,
		"mass_kg": 0.28, "volume_units": 0.4, "max_stack": 20, "color": Color("#7ce2ff"), "shape_type": "sphere",
		"description": "仅在夜间凝霜绽放的寒晶果实，可在木碗、研钵或炼药台中捣成夜霜汁。获取：夜间采摘绽放的夜霜果，或击败寒霜蝙蝠。"})
	_register({"id": "mat_gravity_stone", "display_name": "重力石", "category": "material", "layer": 1,
		"mass_kg": 0.85, "volume_units": 0.4, "max_stack": 20, "color": Color("#9184ad"), "shape_type": "crystal",
		"effects": {"gravity": 0.25},
		"description": "离开矿床后仍有微弱引力，散落的石块会聚拢。用精制镐子开采外圈的重力矿石获得，每块可捣出一份重力液。"})
	_register({"id": "mat_purification_leaf", "display_name": "净化叶", "category": "material", "layer": 1,
		"mass_kg": 0.18, "volume_units": 0.3, "max_stack": 20, "color": Color("#80bfa4"), "shape_type": "leaf",
		"is_consumable": true, "effects": {"purify": 0.75},
		"description": "用精制斧头采集外圈的净化草获得。直接食用使所有当前状态（含增益、负面状态和待恢复量）减弱 75%，不可捣药。"})
	_register({"id": "mat_ink_sac", "display_name": "幽墨囊", "category": "material", "layer": 2,
		"mass_kg": 0.30, "volume_units": 0.4, "displacement_liters": 0.34, "max_stack": 20, "color": Color("#4a2d6b"), "shape_type": "sphere",
		"description": "蓄满浓黑幽紫墨液的暗影囊泡，可在木碗、研钵或炼药台中捣成暗影墨汁。获取：在群岛浅海区采集幽墨囊簇，或击败夜间出没的暗夜蝙蝠有几率掉落。"})
	_register({"id": "mat_reef_shell", "display_name": "礁甲珊瑚", "category": "material", "layer": 2,
		"mass_kg": 0.55, "volume_units": 0.45, "max_stack": 20, "color": Color("#5c8599"), "shape_type": "box",
		"description": "群岛海岸岩礁间层叠钙化的坚硬珊瑚甲片，可捣成石甲药液，或在炼药台精炼为坚甲药剂。获取：在群岛岸边使用镐开采礁甲珊瑚簇获得。"})
	_register({"id": "mat_blaze_core", "display_name": "炽焰花芯", "category": "material", "layer": 1,
		"mass_kg": 0.2, "volume_units": 0.4, "max_stack": 20, "color": Color("#ff8125"), "shape_type": "box",
		"description": "击败第一层草地与林间的巨型火焰花可获得 2 个，用于制作连发腔。"})
	_register({"id": "mat_rhino_horn", "display_name": "重甲叉角", "category": "material", "layer": 1,
		"mass_kg": 0.8, "volume_units": 0.4, "max_stack": 20, "color": Color("#6874b8"), "shape_type": "box",
		"description": "击败第一层草地与林间的重型独角仙可获得 1 个，用于制作增压腔。"})
	_register({"id": "mat_tiger_elytron", "display_name": "虎纹鞘翅", "category": "material", "layer": 1,
		"mass_kg": 0.35, "volume_units": 0.4, "max_stack": 20, "color": Color("#16948d"), "shape_type": "box",
		"description": "带有金色斜纹的坚韧翅鞘。击败第一层草地与林间的巨型虎甲虫可获得一对，用于制作加速腔。"})
	_register({"id": "mat_beetle_shell", "display_name": "甲虫壳", "category": "material", "layer": 1,
		"mass_kg": 0.6, "volume_units": 0.5, "max_stack": 20, "color": Color("#4c6452"), "shape_type": "box",
		"description": "坚硬的甲壳，可用于制作扩展工具包与投石包。击败巨型甲虫、巨型虎甲虫或重型独角仙，必定掉落 1 个。"})
	_register({"id": "mat_ancient_core", "display_name": "古代核心", "category": "material", "layer": 1,
		"mass_kg": 1.2, "volume_units": 0.6, "max_stack": 10, "color": Color("#f0a848"), "shape_type": "crystal",
		"description": "古代巡逻者与晶能浮石体内蕴含的高阶能量核心，用于打造高阶装备与设施。击败古代巡逻者必定掉落。晶能浮石首胜必掉，之后每次有 25% 概率掉落。"})
	_register({"id": "mat_spore_sac", "display_name": "高能孢囊", "category": "material", "layer": 1,
		"mass_kg": 0.28, "volume_units": 0.30, "max_stack": 20, "color": Color("#c94b5e"), "shape_type": "sphere",
		"description": "巨型孢子花成熟的孢囊，富含粘稠致盲孢粉。可捣制孢子毒浆、精炼浓孢蚀液，或在工作台制作法杖构件「孢囊散射腔」。"})

	# --- 2. Ground / Brewed Products ---
	_register({"id": "gravity_juice", "display_name": "重力液", "category": "consumable", "layer": 1,
		"mass_kg": 0.38, "volume_units": 0.35, "color": Color("#9889b4"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"gravity": 1.0},
		"description": "由重力石研磨而成，每份提供 100% 重力。使目标行动沉重，并吸引附近的生物、物品和弹幕。"})
	_register({"id": "adhesion_juice", "display_name": "魔黏液", "category": "consumable",
		"mass_kg": 0.32, "volume_units": 0.4, "color": Color("#c4cb55"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"adhesion": 1.0},
		"description": "魔黏果捣出的浓稠汁液，每份提供 100% 黏附。获取：通过木碗、研钵或炼药台将魔黏果捣药获得（需容器盛装）。"})
	_register({"id": "extension_juice", "display_name": "延展液", "category": "consumable",
		"mass_kg": 0.30, "volume_units": 0.4, "color": Color("#a77de4"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"extension": 1.0},
		"description": "延展叶捣出的汁液，每份提供 100% 延展，用于增加武器攻击范围。获取：通过木碗、研钵或炼药台将延展叶捣药获得（需容器盛装）。"})
	_register({"id": "burning_juice", "display_name": "燃烧汁液", "category": "consumable", "layer": 1,
		"mass_kg": 0.30, "volume_units": 0.35, "color": Color("#ff5b28"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"burning": 0.50},
		"description": "火焰花瓣捣出的炽热汁液，每份提供 50% 燃烧，适合点燃易燃液体、干燥荆棘笼或敌人。获取：通过木碗、研钵或炼药台将火焰花瓣捣药获得（需容器盛装）。"})
	_register({"id": "frost_juice", "display_name": "夜霜汁", "category": "consumable", "layer": 1,
		"mass_kg": 0.30, "volume_units": 0.35, "color": Color("#8ce8ff"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"damage_strength": 0.20, "frost": 0.50},
		"description": "夜霜果捣出的寒冽汁液，每份提供 20% 伤害与 50% 霜冻，可大幅减速并造成持续冻伤。获取：通过木碗、研钵或炼药台将夜霜果捣药获得（需容器盛装）。"})
	_register({"id": "blind_juice", "display_name": "暗影墨汁", "category": "consumable", "layer": 2,
		"mass_kg": 0.30, "volume_units": 0.35, "color": Color("#382052"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"blind": 0.65},
		"description": "幽墨囊捣出的浓稠暗影墨液，每份提供 65% 失明，大幅缩小目标视野与感知范围。获取：通过木碗、研钵或炼药台将幽墨囊捣药获得（需容器盛装）。"})
	_register({"id": "armor_juice", "display_name": "石甲药液", "category": "consumable", "layer": 2,
		"mass_kg": 0.34, "volume_units": 0.38, "color": Color("#5b849b"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"armor": 0.65},
		"description": "礁甲珊瑚捣出的矿质浆液，每份提供 65% 护甲，显著降低所受伤害。获取：通过木碗、研钵或炼药台将礁甲珊瑚捣药获得（需容器盛装）。"})
	_register({"id": "armor_elixir", "display_name": "坚甲药剂", "category": "consumable", "layer": 2,
		"mass_kg": 0.36, "volume_units": 0.42, "color": Color("#78b4cc"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"armor": 1.0, "heal_fraction": 0.15},
		"description": "每份含 100% 护甲和 15% 恢复。饮用后最多减伤 40%，并逐渐补回 15 kg 质量。获取：在炼药台用凝胶与礁甲珊瑚精炼获得（需容器盛装）。"})
	_register({"id": "water", "display_name": "水", "category": "consumable", "is_liquid": true,
		"is_consumable": true, "mass_kg": 0.4, "volume_units": 0.4, "color": Color("#91c8db"), "shape_type": "bottle",
		"effects": {"wet": 1.0},
		"description": "每份提供 100% 潮湿，也可用于稀释混合液。获取：将容器投入水域自动装满获得。"})
	_register({"id": "bubble_water", "display_name": "泡泡水", "category": "consumable",
		"mass_kg": 0.32, "volume_units": 0.4, "color": Color("#83e9ff"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"wet": 0.50, "damage_strength": 0.35, "adhesion": 0.20},
		"description": "水泡果捣出的起泡汁液，每份提供 50% 潮湿、35% 伤害与 20% 黏附。获取：通过木碗、研钵或炼药台将水泡果捣药获得（需容器盛装）。"})
	_register({"id": "crystal_slurry", "display_name": "碎晶浆", "category": "consumable", "layer": 1,
		"mass_kg": 0.34, "volume_units": 0.38, "color": Color("#63e6ff"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"damage_strength": 0.45},
		"description": "辉能晶与碎石捣磨出的细晶浆液，每份提供 45% 伤害。获取：通过木碗、研钵或炼药台将辉能晶与碎石捣药获得（需容器盛装）。"})
	_register({"id": "crystal_thorn_liquid", "display_name": "晶刺液", "category": "consumable", "layer": 1,
		"mass_kg": 0.34, "volume_units": 0.40, "color": Color("#4be8c8"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"damage_strength": 0.65, "extension": 0.35},
		"description": "延展液与辉能晶在炼药台精炼出的锐利晶刺药液，每份提供 65% 伤害与 35% 延展。获取：在炼药台用延展液与辉能晶精炼获得（需容器盛装）。"})
	_register({"id": "frost_shard_mixture", "display_name": "霜刺合剂", "category": "consumable", "layer": 1,
		"mass_kg": 0.34, "volume_units": 0.40, "color": Color("#6ed4ff"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"damage_strength": 0.55, "frost": 0.75},
		"description": "夜霜汁与辉能晶精炼而成的寒晶合剂，每份提供 55% 伤害与 75% 霜冻。获取：在炼药台用夜霜汁与辉能晶精炼获得（需容器盛装）。"})
	_register({"id": "flame_oil", "display_name": "烈焰油", "category": "consumable", "layer": 1,
		"mass_kg": 0.32, "volume_units": 0.38, "color": Color("#ff6e24"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"damage_strength": 0.35, "burning": 0.85, "flammable": 0.60},
		"description": "跃迁燃料与火焰花瓣精炼出的高热火油，每份提供 35% 伤害、85% 燃烧与 60% 易燃。获取：在炼药台用跃迁燃料与火焰花瓣精炼获得（需容器盛装）。"})
	_register({"id": "shadow_corrosion_liquid", "display_name": "暗影蚀液", "category": "consumable", "layer": 2,
		"mass_kg": 0.34, "volume_units": 0.40, "color": Color("#5c2a86"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"damage_strength": 0.65, "blind": 0.80},
		"description": "暗影墨汁与辉能晶在炼药台精炼出的蚀影药液，每份提供 65% 伤害与 80% 失明。获取：在炼药台用暗影墨汁与辉能晶精炼获得（需容器盛装）。"})
	_register({"id": "spore_toxin", "display_name": "孢子毒浆", "category": "consumable", "layer": 1,
		"mass_kg": 0.35, "volume_units": 0.35, "max_stack": 1, "color": Color("#b53d5c"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"damage_strength": 0.55, "adhesion": 0.70, "blind": 0.70},
		"description": "由高能孢囊捣制的粘稠孢粉液（55% 伤害 + 70% 黏附 + 70% 失明）。"})
	_register({"id": "concentrated_spore_elixir", "display_name": "浓孢蚀液", "category": "consumable", "layer": 1,
		"mass_kg": 0.35, "volume_units": 0.35, "max_stack": 1, "color": Color("#8c2348"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"damage_strength": 0.80, "adhesion": 0.90, "blind": 0.90},
		"description": "高能孢囊与魔黏液在炼药台精炼而成的浓缩孢蚀剂（80% 伤害 + 90% 黏附 + 90% 失明）。"})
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
		"description": "每份含 12% 恢复，饮用后逐渐补回 12 kg 质量。可在炼药台进一步精炼。获取：通过木碗、研钵或炼药台将凝胶果捣药获得（需容器盛装）。",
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
		"is_consumable": true,
		"is_liquid": true,
		"description": "饮用后获得易燃。仅含易燃 100% 的液体可加注跃迁核心、驱动蒸馏器或修复传送门。获取：用辉能晶与导能树脂捣药获得（需容器盛装）。",
	})
	_register({"id": "magic_glycerin", "display_name": "魔能甘油", "category": "consumable",
		"mass_kg": 0.30, "volume_units": 0.35, "color": Color("#ff6941"), "shape_type": "bottle",
		"is_consumable": true, "is_liquid": true, "effects": {"damage_strength": 1.0, "burning": 1.0},
		"description": "每份造成 100 点直接伤害，并施加满强度燃烧。获取：在炼药台用跃迁燃料与魔法棘藤精炼获得（需容器盛装）。"})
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
		"description": "饮用后增加敏捷，提高移动速度和跳跃初速度。获取：通过木碗、研钵或炼药台将轻跃苔捣药获得（需容器盛装）。",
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
		"description": "每份含 35% 恢复，饮用后逐渐补回 35 kg 质量。获取：在炼药台用凝胶与水泡果精炼获得（需容器盛装）。",
	})
	_register({
		"id": "test_liquid_gust",
		"display_name": "测试疾风液",
		"category": "consumable",
		"mass_kg": 0.30,
		"volume_units": 0.35,
		"color": Color(0.72, 0.94, 0.98),
		"shape_type": "bottle",
		"is_consumable": true,
		"is_liquid": true,
		"effects": {"gust": 1.0},
		"description": "调试测试用疾风药液，每份提供 100% 疾风击退冲击。",
	})
	_register({
		"id": "test_liquid_brittle",
		"display_name": "测试脆蚀液",
		"category": "consumable",
		"mass_kg": 0.30,
		"volume_units": 0.35,
		"color": Color(0.82, 0.78, 0.22),
		"shape_type": "bottle",
		"is_consumable": true,
		"is_liquid": true,
		"effects": {"brittle": 1.0},
		"description": "调试测试用脆蚀药液，每份提供 100% 脆蚀，使目标受到的伤害最高提升至 1.5 倍。",
	})
	_register({
		"id": "test_liquid_armor",
		"display_name": "测试护甲液",
		"category": "consumable",
		"mass_kg": 0.30,
		"volume_units": 0.35,
		"color": Color(0.48, 0.62, 0.78),
		"shape_type": "bottle",
		"is_consumable": true,
		"is_liquid": true,
		"effects": {"armor": 1.0},
		"description": "调试测试用护甲药液，每份提供 100% 护甲，使目标受到的伤害最低降至 0.6 倍。",
	})
	_register({
		"id": "test_liquid_blind",
		"display_name": "测试失明液",
		"category": "consumable",
		"mass_kg": 0.30,
		"volume_units": 0.35,
		"color": Color(0.18, 0.12, 0.26),
		"shape_type": "bottle",
		"is_consumable": true,
		"is_liquid": true,
		"effects": {"blind": 1.0},
		"description": "调试测试用失明药液，每份提供 100% 失明，遮蔽视野并缩小感知范围。",
	})
	_register({
		"id": "test_liquid_gravity",
		"display_name": "测试重力液",
		"category": "consumable",
		"mass_kg": 0.30,
		"volume_units": 0.35,
		"color": Color(0.46, 0.22, 0.72),
		"shape_type": "bottle",
		"is_consumable": true,
		"is_liquid": true,
		"effects": {"gravity": 1.0},
		"description": "调试测试用重力药液，每份提供 100% 重力，降低移速与跳跃并吸引周围生物与物品。",
	})
	_register({
		"id": "test_liquid_homing",
		"display_name": "测试追踪液",
		"category": "consumable",
		"mass_kg": 0.30,
		"volume_units": 0.35,
		"color": Color(0.95, 0.34, 0.68),
		"shape_type": "bottle",
		"is_consumable": true,
		"is_liquid": true,
		"effects": {"homing": 1.0},
		"description": "调试测试用追踪药液，每份提供 100% 追踪制导，使法杖弹道自动转向附近敌人。",
	})
	_register({
		"id": "test_liquid_shock",
		"display_name": "测试电击液",
		"category": "consumable",
		"mass_kg": 0.30,
		"volume_units": 0.35,
		"color": Color(0.98, 0.88, 0.22),
		"shape_type": "bottle",
		"is_consumable": true,
		"is_liquid": true,
		"effects": {"shock": 1.0},
		"description": "调试测试用电击药液，每份提供 100% 电击，使目标陷入短暂麻痹（满浓度持续 1 秒），期间完全无法移动或行动。",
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
		"mortar_efficiency": 0.35,
		"description": "临时捣药装置兼容器（容量 4.0）。便携捣药且持续消耗耐久。新产物会混入原有内容物，碗满时可先分装再继续捣药。",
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
		"id": "distiller",
		"display_name": "蒸馏器",
		"category": "station",
		"layer": 1,
		"is_distiller_station": true,
		"mass_kg": 18.0,
		"displacement_liters": 14.0,
		"max_stack": 1,
		"color": Color("#c27b48"),
		"shape_type": "workbench",
		"can_pick_up": false,
		"description": "铜晶蒸馏装置，放置后左键打开蒸馏面板。投入纯跃迁燃料与液体容器可持续蒸发提纯，每 1 份燃料可蒸馏 0.5 份液体，有上限性质封顶于 100%，伤害与恢复无上限持续提升。",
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
		"id": "cracked_glass_vial",
		"display_name": "破损晶石药瓶",
		"category": "container",
		"mass_kg": 0.35,
		"volume_units": 0.35, "displacement_liters": 1.15,
		"max_stack": 1,
		"color": Color(0.70, 0.88, 0.96),
		"shape_type": "vial",
		"is_consumable": true,
		"is_container": true,
		"container_capacity": 3.0,
		"shatter_radius": 2.5,
		"description": "布满裂纹的晶石药瓶，掉落后约 5 分钟会彻底碎裂，瓶身与瓶中剩余药液一并损失。可照常投掷、装入引液杖或倒出药液；想保留里面的药液，就把它倒进完好的药瓶。获取：开启遗迹宝箱，或从背瓶甲虫背上甩落。",
	})
	_register({
		"id": "resin_flask",
		"display_name": "树脂扩口瓶",
		"category": "container",
		"layer": 1,
		"mass_kg": 0.50,
		"volume_units": 0.45, "displacement_liters": 1.45,
		"max_stack": 1,
		"color": Color("#d9a252"),
		"shape_type": "vial",
		"is_consumable": true,
		"is_container": true,
		"container_capacity": 6.0,
		"shatter_radius": 3.1,
		"description": "容量 6 份，以导能树脂加固扩口，可盛装更多药液或装入引液杖，投掷时溅射范围与效果显著提升。",
	})
	_register({
		"id": "reef_flask",
		"display_name": "礁甲承压瓶",
		"category": "container",
		"layer": 2,
		"mass_kg": 0.72,
		"volume_units": 0.58, "displacement_liters": 1.85,
		"max_stack": 1,
		"color": Color("#5fa8a6"),
		"shape_type": "vial",
		"is_consumable": true,
		"is_container": true,
		"container_capacity": 9.0,
		"shatter_radius": 3.8,
		"description": "容量 9 份，以礁甲珊瑚与树脂锻压成厚壁耐压瓶，适合作为引液杖大容量药仓或重型投掷药弹。",
	})
	_register({
		"id": "tool_belt",
		"display_name": "扩展工具包",
		"category": "tool",
		"layer": 1,
		"mass_kg": 1.2,
		"volume_units": 0.8,
		"max_stack": 1,
		"color": Color("#8c6b48"),
		"shape_type": "box",
		"hotbar_bonus_slots": 1,
		"description": "放在背包中即可额外增加 1 个主手快捷栏格子，可在底部点击或按数字键 1-4 切换当前手持物品。使用扩展快捷栏中的物品时会分摊消耗工具包耐久，携带多个不叠加。获取：在简易工作台用甲虫壳、魔法棘藤与延展叶制作获得。",
	})
	_register({
		"id": "advanced_tool_belt",
		"display_name": "高阶工具包",
		"category": "tool",
		"layer": 1,
		"mass_kg": 1.8,
		"volume_units": 1.0,
		"max_stack": 1,
		"color": Color("#634d7d"),
		"shape_type": "box",
		"hotbar_bonus_slots": 3,
		"description": "以古代核心与厚重甲壳打造的高阶工具包，放在背包中可将主手快捷栏扩展至 4 格（数字键 1-4 切换）。使用扩展快捷栏中的物品时会分摊消耗耐久，携带多个不叠加。",
	})
	_register({
		"id": "sling_pouch",
		"display_name": "投石包",
		"category": "weapon",
		"weapon_type": "sling",
		"layer": 1,
		"mass_kg": 0.45,
		"volume_units": 0.35,
		"max_stack": 1,
		"color": Color("#7d786a"),
		"shape_type": "sphere",
		"is_container": false,
		"effects": {"damage_strength": 0.15, "contraction": 0.5},
		"description": "由甲虫壳与魔法棘藤制成的可重复使用远程投石武器。主手右键消耗背包内 1 颗碎石向光标抛射，命中造成 15 点直接伤害（自带 50% 收缩，默认溅射半径 1.25 米）。",
	})
	_register({
		"id": "float_raft",
		"display_name": "浮筏",
		"category": "tool",
		"layer": 1,
		"mass_kg": 1.4,
		"volume_units": 1.2,
		"displacement_liters": 4.0,
		"max_stack": 1,
		"color": Color("#b58958"),
		"shape_type": "box",
		"description": "以枯木捆扎双浮囊制成的轻便浮筏。携带在背包或快捷栏中即可生效：入水时每个浮筏可额外抵消 28 kg 水中负重，并使水面移动速度提升至 1.55×（水面加速效果不叠加，陆地移动不受影响）。获取：在简易工作台用浮囊、枯木与魔法棘藤制作获得。",
	})
	_register({
		"id": "simple_teleport_device",
		"display_name": "简易传送仪",
		"category": "consumable",
		"layer": 1,
		"mass_kg": 0.45,
		"volume_units": 0.4,
		"max_stack": 5,
		"color": Color("#5cc8e6"),
		"shape_type": "box",
		"is_consumable": true,
		"description": "一次性简易传送装置。在任意地点使用即可打开星图，定向传送至任意已发现且已开启的古代传送门（传送成功后消耗）。",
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
		"is_consumable": true,
		"is_container": true,
		"container_capacity": 5.0,
		"is_mortar_tool": true,
		"mortar_efficiency": 0.68,
		"description": "高效率便携捣药具兼容器（容量 5.0，效率 68%，高耐久）。成品直接保存在研钵内，可饮用、分装或向武器注能。",
	})
	_register({
		"id": "crude_axe",
		"display_name": "粗制斧头",
		"category": "tool",
		"weapon_type": "melee",
		"mass_kg": 1.6,
		"volume_units": 1.0,
		"max_stack": 1,
		"color": Color(0.70, 0.58, 0.44),
		"shape_type": "axe",
		"is_consumable": false,
		"tool_type": "axe",
		"tool_wear_scale": 0.45,
		"actions": {"cut": 20.0, "damage_strength": 0.08},
		"description": "以碎石与木柄捆扎而成的粗制斧头。装备至主手后可砍伐树木与倒木；紧急时可近战横扫防身。",
	})

	_register_refined_tool("refined_axe", "精制斧头", 1.6, "cut", 32.0, 0.11, 0.30)
	_register_refined_tool("refined_pick", "精制镐子", 1.5, "pick", 36.0, 0.09, 0.60)

	# --- Mortar (捣药) Recipes ---
	_register_recipe(_mortar_recipes, "mortar", {
		"id": "mortar_gravity_juice", "name": "重力液（捣药）", "grade": "normal", "layer": 1,
		"inputs": [{"item_id": "mat_gravity_stone", "count": 1}],
		"output_id": "gravity_juice", "output_units": 1.0, "work_required": 95.0, "bowl_wear": 8.0,
		"description": "重力石×1 → 1 份重力液（100% 重力）",
	})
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

	_register_recipe(_mortar_recipes, "mortar", {
		"id": "mortar_adhesion_juice", "name": "魔黏液（捣药）",
		"inputs": [{"item_id": "mat_adhesive_fruit", "count": 2}],
		"output_id": "adhesion_juice", "output_units": 1.0, "work_required": 85.0, "bowl_wear": 7.0,
		"description": "魔黏果×2 → 1 份魔黏液（需容器盛装）",
	})
	_register_recipe(_mortar_recipes, "mortar", {
		"id": "mortar_extension_juice", "name": "延展液（捣药）",
		"inputs": [{"item_id": "mat_extension_leaf", "count": 2}],
		"output_id": "extension_juice", "output_units": 1.0, "work_required": 85.0, "bowl_wear": 7.0,
		"description": "延展叶×2 → 1 份延展液（需容器盛装）",
	})
	_register_recipe(_mortar_recipes, "mortar", {
		"id": "mortar_burning_juice", "name": "燃烧汁液（捣药）",
		"inputs": [{"item_id": "mat_flame_petal", "count": 1}],
		"output_id": "burning_juice", "output_units": 1.0, "work_required": 85.0, "bowl_wear": 7.0,
		"grade": "normal", "layer": 1,
		"description": "火焰花瓣×1 → 1 份燃烧汁液（50% 燃烧，需容器盛装）",
	})
	_register_recipe(_mortar_recipes, "mortar", {
		"id": "mortar_frost_juice", "name": "夜霜汁（捣药）",
		"inputs": [{"item_id": "mat_night_frost_fruit", "count": 1}],
		"output_id": "frost_juice", "output_units": 1.0, "work_required": 85.0, "bowl_wear": 7.0,
		"grade": "normal", "layer": 1,
		"description": "夜霜果×1 → 1 份夜霜汁（20% 伤害 + 50% 霜冻，需容器盛装）",
	})
	_register_recipe(_mortar_recipes, "mortar", {
		"id": "mortar_crystal_slurry", "name": "碎晶浆（捣药）",
		"inputs": [
			{"item_id": "mat_crystal", "count": 1},
			{"item_id": "mat_pebble", "count": 1},
		],
		"output_id": "crystal_slurry", "output_units": 1.0, "work_required": 95.0, "bowl_wear": 8.0,
		"grade": "normal", "layer": 1,
		"description": "辉能晶×1 + 碎石×1 → 1 份碎晶浆（45% 伤害，需容器盛装）",
	})
	_register_recipe(_mortar_recipes, "mortar", {
		"id": "mortar_blind_juice", "name": "暗影墨汁（捣药）",
		"inputs": [{"item_id": "mat_ink_sac", "count": 1}],
		"output_id": "blind_juice", "output_units": 1.0, "work_required": 85.0, "bowl_wear": 7.0,
		"grade": "normal", "layer": 1,
		"description": "幽墨囊×1 → 1 份暗影墨汁（65% 失明，需容器盛装）",
	})
	_register_recipe(_mortar_recipes, "mortar", {
		"id": "mortar_armor_juice", "name": "石甲药液（捣药）",
		"inputs": [{"item_id": "mat_reef_shell", "count": 2}],
		"output_id": "armor_juice", "output_units": 1.0, "work_required": 95.0, "bowl_wear": 8.0,
		"grade": "normal", "layer": 2,
		"description": "礁甲珊瑚×2 → 1 份石甲药液（65% 护甲，需容器盛装）",
	})
	_register_recipe(_mortar_recipes, "mortar", {
		"id": "mortar_spore_toxin", "name": "孢子毒浆（捣药）",
		"inputs": [{"item_id": "mat_spore_sac", "count": 2}],
		"output_id": "spore_toxin", "output_units": 1.0, "work_required": 95.0, "bowl_wear": 8.0,
		"grade": "normal", "layer": 1,
		"description": "高能孢囊×2 → 1 份孢子毒浆（55% 伤害 + 70% 黏附 + 70% 失明，需容器盛装）",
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
		"id": "craft_resin_flask",
		"name": "树脂扩口瓶",
		"inputs": [
			{"item_id": "glass_vial", "count": 2},
			{"item_id": "mat_resin", "count": 2},
		],
		"output_id": "resin_flask",
		"output_count": 1,
		"requires_workbench": true,
		"station_tier": 1,
		"layer": 1,
		"grade": "normal",
		"description": "晶石药瓶×2 + 导能树脂×2 → 树脂扩口瓶（容量 6.0，溅射半径 3.1m；支持用原材料链式直造）",
	})
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_reef_flask",
		"name": "礁甲承压瓶",
		"inputs": [
			{"item_id": "resin_flask", "count": 1},
			{"item_id": "mat_reef_shell", "count": 2},
			{"item_id": "mat_resin", "count": 2},
		],
		"output_id": "reef_flask",
		"output_count": 1,
		"requires_workbench": true,
		"station_tier": 2,
		"layer": 2,
		"grade": "advanced",
		"description": "树脂扩口瓶×1 + 礁甲珊瑚×2 + 导能树脂×2 → 礁甲承压瓶（容量 9.0，溅射半径 3.8m；支持用原材料链式直造）",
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
		"description": "辉能晶×2 + 朽木×2 → 晶石研钵（容量 5.0，68% 便携捣药效率，兼作容器）",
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
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_simple_teleport_device",
		"name": "简易传送仪",
		"inputs": [
			{"item_id": "mat_crystal", "count": 1},
			{"item_id": "mat_metal", "count": 1},
		],
		"output_id": "simple_teleport_device",
		"output_count": 1,
		"requires_workbench": true,
		"station_tier": 1,
		"layer": 1,
		"grade": "normal",
		"description": "辉能晶×1 + 金属矿物×1 → 简易传送仪（一次性便携传送器，在任意地点传送至已发现且已开启的古代传送门）",
	})
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_tool_belt",
		"name": "扩展工具包",
		"inputs": [
			{"item_id": "mat_beetle_shell", "count": 3},
			{"item_id": "mat_fiber", "count": 1},
			{"item_id": "mat_extension_leaf", "count": 1},
		],
		"output_id": "tool_belt",
		"output_count": 1,
		"requires_workbench": true,
		"station_tier": 1,
		"layer": 1,
		"grade": "normal",
		"description": "甲虫壳×3 + 魔法棘藤×1 + 延展叶×1 → 扩展工具包（放在背包中显示快捷工具栏）",
	})
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_sling_pouch",
		"name": "投石包",
		"inputs": [
			{"item_id": "mat_beetle_shell", "count": 2},
			{"item_id": "mat_fiber", "count": 1},
			{"item_id": "mat_wood", "count": 1},
		],
		"output_id": "sling_pouch",
		"output_count": 1,
		"requires_workbench": true,
		"station_tier": 1,
		"layer": 1,
		"grade": "normal",
		"description": "甲虫壳×2 + 魔法棘藤×1 + 朽木×1 → 投石包（远程投石武器，消耗碎石发射，直接伤害 15，收缩 50%）",
	})
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_pipe_straight",
		"name": "直通导液管",
		"inputs": [
			{"item_id": "mat_wood", "count": 1},
		],
		"output_id": "pipe_straight",
		"output_count": 2,
		"requires_workbench": true,
		"station_tier": 1,
		"layer": 1,
		"grade": "normal",
		"description": "朽木×1 → 直通导液管×2（1×1 直通引液杖构件，可旋转装配）",
	})
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_mod_delay_025",
		"name": "延时管",
		"inputs": [
			{"item_id": "mat_wood", "count": 1},
		],
		"output_id": "mod_delay_025",
		"output_count": 2,
		"requires_workbench": true,
		"station_tier": 1,
		"layer": 1,
		"grade": "normal",
		"description": "朽木×1 → 延时管×2（1×1 发射延迟 0.25 秒，可旋转装配）",
	})
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_pipe_elbow",
		"name": "L形弯液管",
		"inputs": [
			{"item_id": "mat_wood", "count": 1},
		],
		"output_id": "pipe_elbow",
		"output_count": 2,
		"requires_workbench": true,
		"station_tier": 1,
		"layer": 1,
		"grade": "normal",
		"description": "朽木×1 → L形弯液管×2（1×1 直角转向引液杖构件，可旋转装配）",
	})
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_pipe_tee",
		"name": "T形三通管",
		"inputs": [
			{"item_id": "mat_wood", "count": 1},
			{"item_id": "mat_pebble", "count": 1},
		],
		"output_id": "pipe_tee",
		"output_count": 2,
		"requires_workbench": true,
		"station_tier": 1,
		"layer": 1,
		"grade": "normal",
		"description": "朽木×1 + 碎石×1 → T形三通管×2（1×1 分流/合流引液杖构件，可旋转装配）",
	})
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_pipe_cross",
		"name": "构件「十字汇流」",
		"inputs": [
			{"item_id": "mat_wood", "count": 1},
			{"item_id": "mat_pebble", "count": 2},
		],
		"output_id": "pipe_cross",
		"output_count": 1,
		"requires_workbench": true,
		"station_tier": 1,
		"layer": 1,
		"grade": "normal",
		"description": "朽木×1 + 碎石×2 → 构件「十字汇流」×1。四个方向都能接管，可分流或合流。",
	})
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_coupler_dual",
		"name": "构件「双芯封装腔」",
		"inputs": [
			{"item_id": "mat_crystal", "count": 1},
			{"item_id": "mat_fiber", "count": 1},
			{"item_id": "mat_pebble", "count": 2},
		],
		"output_id": "coupler_dual",
		"output_count": 1,
		"requires_workbench": true,
		"station_tier": 1,
		"layer": 1,
		"grade": "normal",
		"description": "辉能晶×1 + 魔法棘藤×1 + 碎石×2 → 构件「双芯封装腔」×1。主弹命中时释放内封药液。默认左右是主路，上口接入另一路药液。",
	})
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_mod_flame_burst",
		"name": "构件「连发腔」",
		"inputs": [
			{"item_id": "mat_blaze_core", "count": 2},
			{"item_id": "mat_resin", "count": 2},
			{"item_id": "mat_crystal", "count": 1},
		],
		"output_id": "mod_flame_burst", "output_count": 1,
		"requires_workbench": true, "station_tier": 1, "layer": 1, "grade": "normal",
		"description": "炽焰花芯×2 + 导能树脂×2 + 辉能晶×1 → 构件「连发腔」。每隔 0.16 秒发射一发，共 3 发，每发流量减半。连续命中同一目标时，效力依次为 1 倍、1.5 倍、2 倍。",
	})
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_mod_rhino_pressure",
		"name": "构件「增压腔」",
		"inputs": [
			{"item_id": "mat_rhino_horn", "count": 1},
			{"item_id": "mat_resin", "count": 2},
			{"item_id": "mat_crystal", "count": 1},
		],
		"output_id": "mod_rhino_pressure", "output_count": 1,
		"requires_workbench": true, "station_tier": 1, "layer": 1, "grade": "normal",
		"description": "重甲叉角×1 + 导能树脂×2 + 辉能晶×1 → 构件「增压腔」。流量提高 50%，施法冷却时间延长 30%。飞弹多穿透 1 个目标，每穿过一个目标，后续效力提高 30%。",
	})
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_mod_tiger_accel",
		"name": "构件「加速腔」",
		"inputs": [
			{"item_id": "mat_tiger_elytron", "count": 2},
			{"item_id": "mat_resin", "count": 2},
			{"item_id": "mat_crystal", "count": 1},
		],
		"output_id": "mod_tiger_accel", "output_count": 1,
		"requires_workbench": true, "station_tier": 1, "layer": 1, "grade": "normal",
		"description": "虎纹鞘翅×2 + 导能树脂×2 + 辉能晶×1 → 构件「加速腔」。飞弹速度翻倍，施法冷却时间延长 30%。射流不受速度加成影响。",
	})
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_mod_spore_scatter",
		"name": "构件「孢囊散射腔」",
		"inputs": [
			{"item_id": "mat_spore_sac", "count": 4},
			{"item_id": "mat_resin", "count": 2},
			{"item_id": "mat_crystal", "count": 1},
		],
		"output_id": "mod_spore_scatter",
		"output_count": 1,
		"requires_workbench": true,
		"station_tier": 1,
		"layer": 1,
		"grade": "normal",
		"description": "高能孢囊×4 + 导能树脂×2 + 辉能晶×1 → 构件「孢囊散射腔」×1。主弹首次命中时，向四周发射 5 枚效力为 25% 的孢子。多消耗 50% 液体。孢子不会再分裂，同一路只生效一次。",
	})
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_float_raft",
		"name": "浮筏",
		"inputs": [
			{"item_id": "mat_float_sac", "count": 2},
			{"item_id": "mat_wood", "count": 3},
			{"item_id": "mat_fiber", "count": 1},
		],
		"output_id": "float_raft",
		"output_count": 1,
		"requires_workbench": true,
		"station_tier": 1,
		"layer": 1,
		"grade": "normal",
		"description": "浮囊×2 + 枯木×3 + 魔法棘藤×1 → 浮筏（携带即抵消 28 kg 水中负重并提升水面移速至 1.55×）",
	})
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_distiller",
		"name": "蒸馏器",
		"inputs": [
			{"item_id": "mat_ancient_core", "count": 1},
			{"item_id": "mat_parts", "count": 3},
			{"item_id": "mat_metal", "count": 3},
			{"item_id": "mat_crystal", "count": 3},
			{"item_id": "mat_resin", "count": 3},
			{"item_id": "mat_fiber", "count": 2},
		],
		"output_id": "distiller",
		"output_count": 1,
		"requires_workbench": true,
		"station_tier": 2,
		"layer": 1,
		"grade": "advanced",
		"description": "古代核心×1 + 机械零件×3 + 金属矿物×3 + 辉能晶×3 + 导能树脂×3 + 魔法棘藤×2 → 蒸馏器（持续消耗纯燃料浓缩药液）",
	})
	_register_recipe(_craft_recipes, "craft", {
		"id": "craft_advanced_tool_belt",
		"name": "高阶工具包",
		"inputs": [
			{"item_id": "mat_ancient_core", "count": 1},
			{"item_id": "mat_beetle_shell", "count": 5},
			{"item_id": "mat_extension_leaf", "count": 2},
			{"item_id": "tool_belt", "count": 1},
			{"item_id": "mat_fiber", "count": 2},
		],
		"output_id": "advanced_tool_belt",
		"output_count": 1,
		"requires_workbench": true,
		"station_tier": 2,
		"layer": 1,
		"grade": "advanced",
		"description": "古代核心×1 + 甲虫壳×5 + 延展叶×2 + 扩展工具包×1 + 魔法棘藤×2 → 高阶工具包（将主手快捷栏扩展至 4 格）",
	})


	_register_forest_recipe("thorn_seed", {"perfect_seed": 1, "mat_fiber": 1}, 0)
	_register_forest_recipe("simple_wand", {"mat_wood": 3, "mat_fiber": 1}, 0)
	_register_forest_recipe("crude_pick", {"mat_wood": 2, "mat_pebble": 2}, 1)
	_register_forest_recipe("cognition_crystal", {"mat_fiber": 1, "mat_crystal": 1}, 0)
	_register_forest_recipe("advanced_platform", {"mat_metal": 3, "mat_parts": 2, "mat_fiber": 2, "mat_resin": 2}, 1)

	for id in ["refined_axe", "refined_pick"]:
		_register_forest_recipe(id, {"mat_wood": 2, "mat_metal": 3, "mat_crystal": 2, "mat_fiber": 1}, 2, "advanced")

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
	_register_recipe(_alchemy_recipes, "alchemy", {
		"id": "alchemy_armor_elixir", "name": "坚甲药剂（炼药台）",
		"inputs": [{"item_id": "mat_reef_shell", "count": 2}],
		"liquid_input": {"item_id": "gel_paste", "units": 1.0},
		"output_id": "armor_elixir", "output_units": 1.0,
		"layer": 2,
		"description": "容器中凝胶 1 份 + 礁甲珊瑚 2 份 → 1 份坚甲药剂（100% 护甲 + 15% 恢复，装入容器）",
	})
	_register_recipe(_alchemy_recipes, "alchemy", {
		"id": "alchemy_crystal_thorn_liquid", "name": "晶刺液（炼药台）",
		"inputs": [{"item_id": "mat_crystal", "count": 1}],
		"liquid_input": {"item_id": "extension_juice", "units": 1.0},
		"output_id": "crystal_thorn_liquid", "output_units": 1.0,
		"grade": "normal", "layer": 1,
		"description": "容器中延展液 1 份 + 辉能晶 1 份 → 1 份晶刺液（65% 伤害 + 35% 延展，装入容器）",
	})
	_register_recipe(_alchemy_recipes, "alchemy", {
		"id": "alchemy_frost_shard_mixture", "name": "霜刺合剂（炼药台）",
		"inputs": [{"item_id": "mat_crystal", "count": 1}],
		"liquid_input": {"item_id": "frost_juice", "units": 1.0},
		"output_id": "frost_shard_mixture", "output_units": 1.0,
		"grade": "normal", "layer": 1,
		"description": "容器中夜霜汁 1 份 + 辉能晶 1 份 → 1 份霜刺合剂（55% 伤害 + 75% 霜冻，装入容器）",
	})
	_register_recipe(_alchemy_recipes, "alchemy", {
		"id": "alchemy_flame_oil", "name": "烈焰油（炼药台）",
		"inputs": [{"item_id": "mat_flame_petal", "count": 1}],
		"liquid_input": {"item_id": "fuel", "units": 1.0},
		"output_id": "flame_oil", "output_units": 1.0,
		"grade": "normal", "layer": 1,
		"description": "容器中跃迁燃料 1 份 + 火焰花瓣 1 份 → 1 份烈焰油（35% 伤害 + 85% 燃烧 + 60% 易燃，装入容器）",
	})
	_register_recipe(_alchemy_recipes, "alchemy", {
		"id": "alchemy_shadow_corrosion_liquid", "name": "暗影蚀液（炼药台）",
		"inputs": [{"item_id": "mat_crystal", "count": 1}],
		"liquid_input": {"item_id": "blind_juice", "units": 1.0},
		"output_id": "shadow_corrosion_liquid", "output_units": 1.0,
		"grade": "normal", "layer": 2,
		"description": "容器中暗影墨汁 1 份 + 辉能晶 1 份 → 1 份暗影蚀液（65% 伤害 + 80% 失明，装入容器）",
	})
	_register_recipe(_alchemy_recipes, "alchemy", {
		"id": "alchemy_concentrated_spore_elixir", "name": "浓孢蚀液（炼药台）",
		"inputs": [{"item_id": "mat_spore_sac", "count": 2}],
		"liquid_input": {"item_id": "adhesion_juice", "units": 1.0},
		"output_id": "concentrated_spore_elixir", "output_units": 1.0,
		"grade": "normal", "layer": 1,
		"description": "容器中魔黏液 1 份 + 高能孢囊 2 份 → 1 份浓孢蚀液（80% 伤害 + 90% 黏附 + 90% 失明，装入容器）",
	})

	for enemy: String in FIRST_WINS:
		var reward: Dictionary = FIRST_WINS[enemy]
		for id: String in reward.recipes:
			var recipe := get_recipe(id)
			assert(not recipe.is_empty() and not recipe.has("first_win"), "Invalid first-win recipe: " + id)
			recipe.first_win = enemy
			recipe.grade = "advanced"

# Recipe knowledge is independent of workshop requirements. Existing records
# belong to layer one; an advanced record declares its own grade and layer.
static func _register_recipe(collection: Array[Dictionary], kind: String, recipe: Dictionary) -> void:
	recipe.merge({"grade": "normal", "layer": 1}, false)
	recipe["kind"] = kind
	if kind == "craft":
		_items[recipe.output_id].is_craft_output = true
	recipe["requires_container"] = _items[recipe.output_id].is_liquid
	collection.append(recipe)

static func _register_refined_tool(id: String, label: String, mass: float, action: String, force: float, damage: float, wear_scale: float = 1.0) -> void:
	_register({"id": id, "display_name": label, "category": "tool", "weapon_type": "melee", "mass_kg": mass,
		"max_stack": 1, "color": Color("#91b7ad"), "actions": {action: force, "damage_strength": damage},
		"tool_type": "axe" if action == "cut" else "",
		"tool_wear_scale": wear_scale,
		"description": "以朽木、金属矿物与辉能晶在高级合成平台制作。相比粗制工具拥有更高的采集效率与耐久，紧急时可近战横扫防身。"})

static func _register_forest_recipe(output: String, materials: Dictionary, tier: int, grade := "normal") -> void:
	var inputs := []
	for id in materials:
		inputs.append({"item_id": id, "count": materials[id]})
	var def: ItemDefinition = _items[output]
	_register_recipe(_craft_recipes, "craft", {"id": "craft_" + output, "name": def.display_name, "inputs": inputs,
		"output_id": output, "output_count": 1, "requires_workbench": tier > 0,
		"station_tier": tier, "grade": grade, "description": def.description})

static func _register(cfg: Dictionary) -> void:
	var def := ItemDefinition.new()
	def.layer = int(cfg.get("layer", 1))
	def.id = String(cfg["id"])
	def.display_name = String(cfg["display_name"])
	def.rarity = String(cfg.get("rarity", ""))
	def.category = String(cfg.get("category", "material"))
	def.weapon_type = String(cfg.get("weapon_type", ""))
	def.wear_per_charge_unit = float(cfg.get("wear_per_charge_unit", 0.0))
	def.tool_wear_scale = float(cfg.get("tool_wear_scale", 1.0))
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
	def.is_distiller_station = bool(cfg.get("is_distiller_station", false))
	def.hotbar_bonus_slots = int(cfg.get("hotbar_bonus_slots", 0))
	def.can_pick_up = bool(cfg.get("can_pick_up", true))
	def.description = String(cfg.get("description", ""))
	_items[def.id] = def

static func get_item(item_id: String) -> ItemDefinition:
	ensure_init()
	return _items.get(item_id, null)

static func get_station_for_tier(tier: int) -> ItemDefinition:
	if tier <= 0:
		return null
	ensure_init()
	for def: ItemDefinition in _items.values():
		if def.station_tier == tier:
			return def
	return null

static func get_station_tier_name(tier: int) -> String:
	if tier <= 0:
		return ""
	var def := get_station_for_tier(tier)
	if def != null:
		return def.display_name
	return "%d阶制作设施" % tier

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
