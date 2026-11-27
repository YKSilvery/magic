class_name ItemDefinition
extends Resource

@export var id: String = ""
@export var display_name: String = ""
@export var category: String = "material" # "material", "consumable", "tool", "container", "station", "fuel"
@export var mass_kg: float = 0.5
@export var volume_units: float = 0.5 # kept for visual scale only (inventory volume is infinite)
@export var max_stack: int = 20
@export var color: Color = Color.WHITE
@export var shape_type: String = "box" # "crystal", "drop", "sphere", "moss", "wood", "bowl", "vial", "workbench", "cylinder", "bottle", "gel"
@export var is_consumable: bool = false
@export var heal_mass_kg: float = 0.0
@export var buff_id: String = ""
@export var requires_container: bool = false # potions / liquid mortar outputs need a container
@export var is_container: bool = false
@export var container_capacity: float = 0.0 # max liquid/paste units this container can hold
@export var is_mortar_tool: bool = false # can be used to grind herbs/materials
@export var mortar_efficiency: float = 1.0
@export var tool_type: String = "" # e.g. "", "axe"
@export var can_pick_up: bool = true
@export var description: String = ""

func get_durability_label() -> String:
	return "质量" if category == "material" else "耐久"
