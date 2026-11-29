class_name ItemDefinition
extends Resource

const ACTION_NAMES := {"cut": "劈砍", "pick": "镐力", "hammer": "锤力", "impact": "冲击"}

@export var layer := 1 # Earliest layer where this item enters random loot pools.
@export var id: String = ""
@export var display_name: String = ""
@export var category: String = "material" # "material", "consumable", "tool", "weapon", "container", "station", "fuel"
@export var weapon_type := ""
@export var wear_per_charge_unit := 0.0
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
@export var can_pick_up: bool = true
@export var description: String = ""

func is_wand() -> bool:
	return category == "weapon" and weapon_type == "wand"

func is_chargeable_weapon() -> bool:
	return category == "weapon" and float(channel_capacities.get("contents", 0.0)) > 0.0

func get_durability_label() -> String:
	return "品质" if category == "material" else "耐久"

func get_inspection_properties() -> PackedStringArray:
	var result := PackedStringArray()
	for action in ACTION_NAMES:
		var strength := float(actions.get(action, 0.0))
		if strength > 0.0:
			result.append("%s %s" % [ACTION_NAMES[action], String.num(strength, 2)])
	if station_tier > 0:
		result.append("%d 阶制作设施" % station_tier)
	if is_mortar_tool:
		result.append("可捣药 · 效率 %d%%" % roundi(mortar_efficiency * 100.0))
	if is_wand():
		result.append("法杖 · 主手按 T 向光标发射")
	if wear_per_charge_unit > 0.0:
		result.append("每发射 1 份药液消耗 %s 点耐久" % String.num(wear_per_charge_unit, 2))
	if is_container:
		result.append("容器")
	elif not effects.is_empty():
		var effects_summary := ItemInstance.describe_dose_effects(effects)
		if not effects_summary.is_empty():
			result.append("每份效果 · " + "，".join(effects_summary))
	if shatter_radius > 0.0:
		result.append("可投掷 · 按住 T 瞄准，松开后投出")
	if requires_container:
		result.append("需容器盛装")
	return result
