class_name CargoTracker
extends Node

# Tracks physical containment inside the ship interior purely by geometric AABB/position,
# NEVER by scene tree parenting.

var ship_center: Vector3 = Vector3.ZERO
# Interior walkable & cargo box: x in [-2.35, 2.35], y in [-0.1, 2.9], z in [-2.35, 2.35]
var interior_aabb: AABB = AABB(
	Vector3(-GameConfig.SHIP_HALF_W + 0.15, -0.1, -GameConfig.SHIP_HALF_D + 0.15),
	Vector3((GameConfig.SHIP_HALF_W - 0.15) * 2.0, GameConfig.SHIP_HEIGHT, (GameConfig.SHIP_HALF_D - 0.15) * 2.0)
)
# Expanded outer shell AABB to detect items overlapping the doorway/boundary
var boundary_aabb: AABB = AABB(
	Vector3(-GameConfig.SHIP_HALF_W - 0.45, -0.2, -GameConfig.SHIP_HALF_D - 0.45),
	Vector3((GameConfig.SHIP_HALF_W + 0.45) * 2.0, GameConfig.SHIP_HEIGHT + 0.3, (GameConfig.SHIP_HALF_D + 0.45) * 2.0)
)

var extra_equipment_mass: float = 0.0 # Future extension hook
var bonus_max_payload_kg: float = 0.0 # Future extension hook (e.g., cognition crystal ship upgrades)

func get_max_payload_kg() -> float:
	return maxf(0.0, GameConfig.SHIP_BASE_MAX_PAYLOAD_KG + bonus_max_payload_kg)

func is_point_inside_ship(pos: Vector3) -> bool:
	return interior_aabb.has_point(pos - ship_center)

func is_aabb_fully_inside(world_aabb: AABB) -> bool:
	var local_aabb := AABB(world_aabb.position - ship_center, world_aabb.size)
	return interior_aabb.encloses(local_aabb)

func is_aabb_overlapping_boundary(world_aabb: AABB) -> bool:
	var local_aabb := AABB(world_aabb.position - ship_center, world_aabb.size)
	if interior_aabb.encloses(local_aabb):
		return false
	return interior_aabb.intersects(local_aabb)

func is_player_inside_ship(player: Node3D) -> bool:
	if not is_instance_valid(player) or not player.is_inside_tree():
		return false
	var p: Vector3 = player.get_payload_position() if player.has_method("get_payload_position") else player.global_position
	# Check XZ strictly inside interior with small margin
	var local := p - ship_center
	return (
		absf(local.x) <= GameConfig.SHIP_HALF_W - 0.25
		and absf(local.z) <= GameConfig.SHIP_HALF_D - 0.25
		and local.y >= -0.3
		and local.y <= GameConfig.SHIP_HEIGHT
	)

func scan_physical_items() -> Dictionary:
	var inside: Array[PhysicalItem] = []
	var overlapping: Array[PhysicalItem] = []
	var outside: Array[PhysicalItem] = []
	var inside_mass: float = 0.0

	for node in get_tree().get_nodes_in_group("physical_items"):
		if not (node is PhysicalItem):
			continue
		var pi := node as PhysicalItem
		if pi.is_claimed or not is_instance_valid(pi) or pi.is_queued_for_deletion():
			continue
		var box := pi.get_world_aabb()
		if is_aabb_fully_inside(box):
			inside.append(pi)
			inside_mass += pi.get_total_mass()
		elif is_aabb_overlapping_boundary(box):
			overlapping.append(pi)
		else:
			outside.append(pi)

	return {
		"inside": inside,
		"overlapping": overlapping,
		"outside": outside,
		"inside_mass": inside_mass,
	}

# Computes real-time payload L and required fuel F = ceil(3 + L / 50).
# Does NOT double-count carried items!
func compute_payload(slime_stats: SlimeStats, inventory: Inventory, core_fuel_units: float) -> Dictionary:
	var scan := scan_physical_items()
	var body_mass := slime_stats.mass if slime_stats != null else 0.0
	var carried_mass := inventory.get_total_mass() if inventory != null else 0.0
	var aboard_count := int(body_mass > 0.0)
	var session := get_tree().get_first_node_in_group("network_session")
	if session != null and session.active():
		if aboard_count == 0 or not is_player_inside_ship(session.game.player):
			body_mass = 0.0
			carried_mass = 0.0
			aboard_count = 0
		for avatar in session.avatars.values():
			if not is_player_inside_ship(avatar) or avatar.body_mass <= 0.0:
				continue
			body_mass += avatar.body_mass
			carried_mass += avatar.carried_mass
			aboard_count += 1
	var cargo_mass: float = scan["inside_mass"]
	var core_fuel_mass := maxf(core_fuel_units, 0.0) * GameConfig.FUEL_MASS_PER_UNIT
	var used_payload_kg := carried_mass + cargo_mass + core_fuel_mass + extra_equipment_mass
	var max_payload_kg := get_max_payload_kg()
	var is_overloaded := used_payload_kg > max_payload_kg + 0.0001
	var total_L := body_mass + used_payload_kg
	var required_F := int(ceil(GameConfig.WARP_BASE_FUEL + total_L / GameConfig.WARP_PAYLOAD_DIVISOR))

	return {
		"aboard_count": aboard_count,
		"body_mass": body_mass,
		"carried_mass": carried_mass,
		"cargo_mass": cargo_mass,
		"core_fuel_units": core_fuel_units,
		"core_fuel_mass": core_fuel_mass,
		"extra_mass": extra_equipment_mass,
		"used_payload_kg": used_payload_kg,
		"max_payload_kg": max_payload_kg,
		"is_overloaded": is_overloaded,
		"total_L": total_L,
		"required_F": required_F,
		"inside_items": scan["inside"],
		"overlapping_items": scan["overlapping"],
		"outside_items": scan["outside"],
	}
