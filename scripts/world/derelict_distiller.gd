extends PhysicalItem

const REPAIR_COST := [{"item_id": "mat_wood", "count": 1}, {"item_id": "mat_resin", "count": 1}]
const STARTING_FUEL := 3.0
const MODEL_SCALE := 1.7

var repaired := false


static func spawn(parent: Node3D, local_pos: Vector3, yaw: float) -> Node3D:
	# The host's ordinary ground-item interest stream supplies all guest copies.
	if parent.is_inside_tree() and SaveManager.is_multiplayer_client(parent):
		return null
	var station: PhysicalItem = new()
	station.name = "DerelictDistiller"
	parent.add_child(station)
	station.setup_raw("distiller", 1, 20.0)
	station.position = local_pos + Vector3.UP * station._base_half_extents.y
	station.rotation.y = yaw
	return station


func _build_visuals_and_physics() -> void:
	freeze = true
	add_to_group("derelict_distillers")
	super()
	set_collision_layer_value(2, true) # Fixed furniture, like the bench beside it.


func _build_world_visual() -> Node3D:
	return ItemMeshBuilder.build_item_visual("distiller", MODEL_SCALE, not repaired)


func _compute_dirt_ground_offset() -> float:
	return 0.0 # Anchored to the tent floor, even on a dirt biome.


func needs_distiller_repair() -> bool:
	return not repaired


func get_interact_prompt() -> String:
	return "修理破旧蒸馏器" if not repaired else super()


func get_hover_info(detailed: bool) -> Dictionary:
	if repaired:
		return super(detailed)
	return {"title": "破旧蒸馏器", "body": "左键查看修理 · 朽木 ×1、导能树脂 ×1", "accent": get_def().color}


# Restore only the condition here. Saved/replicated bottles may already be empty
# or removed; only the first successful repair unlocks the original fuel.
func restore_condition(value: bool) -> void:
	if value != repaired:
		if not value:
			set_distiller_liquid(null)
			set_distiller_fuel(null)
		repaired = value
		_refresh_scale_and_mass()


func repair(parts: Array[ItemInstance]) -> bool:
	if repaired or is_claimed or is_queued_for_deletion() or durability <= 0.001 or (is_inside_tree() and not multiplayer.is_server()):
		return false
	var required := REPAIR_COST.duplicate()
	for part in parts:
		var cost := {"item_id": part.item_id, "count": part.count}
		if cost not in required or part.has_instance_data():
			return false
		required.erase(cost)
	if not required.is_empty():
		return false
	restore_condition(true)
	durability = 60.0
	var vial := ItemInstance.new("glass_vial")
	vial.add_mixture({"fuel": STARTING_FUEL})
	set_distiller_fuel(vial)
	return true
