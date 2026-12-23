class_name ItemDefinition
extends Resource

const ACTION_NAMES := {"cut": "劈砍", "pick": "采掘", "impact": "冲击"}
const OPERATION_HINTS := {"extension": "扩大武器或溅射范围", "contraction": "缩小武器或溅射范围"}

@export var layer := 1 # Earliest layer where this item enters random loot pools.
@export var id: String = ""
@export var display_name: String = ""
@export var rarity := ""
@export var category: String = "material" # "material", "consumable", "tool", "weapon", "wand_module", "container", "station", "fuel"
var is_craft_output := false
@export var weapon_type := ""
@export var wear_per_charge_unit := 0.0
@export var tool_wear_scale := 1.0
@export var mass_kg: float = 0.5
@export var volume_units: float = 0.5 # visual volume and default displacement (inventory volume is infinite)
@export var displacement_liters := 0.0 # Exterior volume override for buoyancy, independent of the drop model scale.
@export var max_stack: int = 20
@export var color: Color = Color.WHITE
@export var shape_type: String = "box" # "crystal", "drop", "sphere", "moss", "wood", "bowl", "vial", "workbench", "cylinder", "bottle", "gel"
@export var placed_scene: PackedScene
@export var is_consumable: bool = false
@export var actions: Dictionary = {} # Mechanical strength per use.
@export var effects: Dictionary = {} # Effect strength per unit of substance.
@export var channel_capacities: Dictionary = {} # Additional explicitly supported stores.

# Read-compatible views of the original definitions.
var heal_mass_kg: float:
	get: return float(effects.get("heal", 0.0)) + float(effects.get("heal_fraction", 0.0)) * GameConfig.SLIME_INITIAL_MASS
@export var is_liquid := false
var requires_container: bool:
	get: return is_liquid
@export var is_container: bool = false
@export var container_capacity: float = 0.0 # max liquid/paste units this container can hold
@export var shatter_radius := 0.0 # Positive values enable charged throws and set the splash radius in metres.
@export var is_mortar_tool: bool = false # can be used to grind herbs/materials
@export var mortar_efficiency: float = 1.0
@export var tool_type: String = "" # e.g. "", "axe"
@export var station_tier: int = 0
@export var is_brewing_station: bool = false
@export var is_distiller_station: bool = false
@export var hotbar_bonus_slots: int = 0
@export var can_pick_up: bool = true
@export var description: String = ""

func is_wand() -> bool:
	return category == "weapon" and weapon_type == "wand"

func is_wand_module() -> bool:
	return category == "wand_module"

func is_melee() -> bool:
	return weapon_type == "melee"

func is_sling() -> bool:
	return category == "weapon" and weapon_type == "sling"

func is_chargeable_weapon() -> bool:
	return category == "weapon" and not is_wand() and not is_sling() and float(channel_capacities.get("contents", 0.0)) > 0.0

func get_durability_label() -> String:
	return "品质" if category == "material" else "耐久"

func get_inspection_properties() -> PackedStringArray:
	var result := PackedStringArray()
	if rarity == "rare":
		result.append("稀有物品")
	for action in ACTION_NAMES:
		var strength := float(actions.get(action, 0.0))
		if strength > 0.0:
			result.append("%s %s" % [ACTION_NAMES[action], String.num(strength, 2)])
	if station_tier > 0:
		result.append("%d 阶制作设施" % station_tier)
	if is_distiller_station:
		result.append("蒸馏设施 · 消耗纯燃料持续浓缩药液")
	if is_mortar_tool:
		result.append("可捣药 · 效率 %d%%" % roundi(mortar_efficiency * 100.0))
	if is_melee():
		result.append("近战横扫 · 直接伤害 %s · 点击敌人攻击" % String.num(InteractionResolver.damage_points(float(actions.get("damage_strength", 0.0))), 2))
	if is_wand():
		result.append("法杖 · 主手右键向光标发射")
		result.append("装配: 引液回路（弹匣装瓶）")
	if is_wand_module():
		result.append("类型: 引液杖构件（1×1）")
	if is_sling():
		result.append("投石武器 · 消耗背包碎石，主手右键向光标发射")
	if wear_per_charge_unit > 0.0:
		result.append("每发射 1 份药液消耗 %s 点耐久" % String.num(wear_per_charge_unit, 2))
	if is_container:
		result.append("容器 · 落水自动取液，放在快捷栏时随浸泡逐渐灌入")
	if not effects.is_empty():
		var effects_summary := ItemInstance.describe_dose_effects(effects)
		if not effects_summary.is_empty():
			var label := "基础效果" if (is_container or is_sling()) else "每份效果"
			result.append("%s · %s" % [label, "，".join(effects_summary)])
	for channel in InteractionResolver.OPERATION_PROPERTIES:
		if effects.has(channel):
			var hint: String = OPERATION_HINTS.get(channel, "改变武器或溅射范围")
			result.append("%s %s%% · %s" % [InteractionResolver.OPERATION_PROPERTIES[channel], String.num(float(effects[channel]) * 100, 1), hint])
	if shatter_radius > 0.0:
		result.append("可投掷 · 按住右键瞄准，松开后投出")
	if requires_container:
		result.append("需容器盛装")
	return result
