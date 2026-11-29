extends RefCounted

const Portal := preload("res://scenes/world/portal_ruin.tscn")
const Chest := preload("res://scenes/world/treasure_chest.tscn")
const Altar := preload("res://scripts/world/cognition_altar.gd")
const Patroller := preload("res://scripts/world/ancient_patroller.gd")

const RuinMechanism := preload("res://scripts/world/ruin_mechanism.gd")
const Hazard := preload("res://scenes/world/hazard_zone.tscn")

const SPAWN_TYPES := {
	"portal": "传送门遗迹", "chest": "宝箱", "altar": "认知祭坛", "patroller": "古代巡逻者",
	"warp_core": "跃迁核心终端（连接飞船核心）", "plate": "压力板", "gate": "闸门", "spikes": "穿刺机关", "spring": "古代弹板",
	"fallen_tree": "摇摇欲坠的树（受击后倒下）", "unstable_tree": "摇摇欲坠的树（受击后倒下）",
	"tree": "树木", "rock": "岩石",
	"moss_rock": "苔岩", "hazard": "危险区",
	"sapling": "树苗", "thorn_sapling": "魔法荆棘幼苗",
	"simple_workbench": "简易工作台", "advanced_platform": "高级合成平台", "alchemy_workbench": "炼药台",
}
const SPAWN_RESOURCES := [
	"mat_bubble_fruit", "mat_crystal", "mat_fiber", "mat_gel", "mat_metal",
	"mat_moss", "mat_parts", "mat_pebble", "mat_resin", "mat_wood",
]

const RESOURCE_ALIASES := {"metal": "mat_metal", "crystal": "mat_crystal", "fiber": "mat_fiber", "thorns": "mat_fiber"}

static func create(game: GameRoot, kind: String, position: Vector3) -> bool:
	var item_id: String = RESOURCE_ALIASES.get(kind, kind)
	var world := game.world_controller
	var parent := world.get_world_items_parent()
	if parent == null:
		return false
	var local := parent.to_local(position)
	var entity: Node3D
	if item_id in SPAWN_RESOURCES:
		var deposit := ResourceNode.new()
		deposit.item_id = item_id
		entity = deposit
	else:
		match kind:
			"warp_core":
				if game.persistent_base == null or game.persistent_base.warp_core == null:
					return false
				entity = game.persistent_base.warp_core.duplicate() as StaticBody3D
				entity.add_to_group("interactables")
				local.y += game.persistent_base.warp_core.position.y
			"portal":
				entity = Portal.instantiate() as Node3D
			"chest":
				entity = Chest.instantiate() as Node3D
			"altar":
				entity = Altar.new()
			"hazard":
				entity = Hazard.instantiate() as Node3D
			"patroller":
				# The patroller uses its parent's local origin as its patrol area.
				var patrol_area := Node3D.new()
				patrol_area.name = "DebugPatrolArea"
				patrol_area.position = local
				parent.add_child(patrol_area, true)
				var patroller := Patroller.new()
				patrol_area.add_child(patroller)
				patroller.setup()
				return true
			"plate", "gate", "spikes", "spring":
				var mechanism := RuinMechanism.new()
				mechanism.position = local
				parent.add_child(mechanism, true)
				mechanism.setup(kind)
				_link_debug_mechanism(mechanism)
				mechanism.notify_navigation_changed()
				return true
			"sapling", "thorn_sapling":
				var seed_id := "thorn_seed" if kind == "thorn_sapling" else "perfect_seed"
				return world.spawn_placed_fixture(ItemDatabase.get_item(seed_id).placed_scene, position) != null
			"tree", "rock", "moss_rock", "fallen_tree", "unstable_tree":
				return world.spawn_debug_harvestable(kind, position)
			"simple_workbench", "advanced_platform", "alchemy_workbench":
				return game.interaction_controller.spawn_physical_item(ItemInstance.new(item_id), position) != null
	if entity == null:
		return false
	entity.position = local
	parent.add_child(entity, true)
	if entity.has_method("notify_navigation_changed"):
		entity.notify_navigation_changed()
	return true

static func _link_debug_mechanism(mechanism: Node3D) -> void:
	mechanism.add_to_group("debug_ruin_mechanisms")
	for other in mechanism.get_tree().get_nodes_in_group("debug_ruin_mechanisms"):
		if other == mechanism or other.get_parent() != mechanism.get_parent():
			continue
		if other.global_position.distance_squared_to(mechanism.global_position) > 64.0:
			continue
		if mechanism.kind == "plate" and other.kind in ["gate", "spikes", "spring"]:
			mechanism.link(other)
		elif other.kind == "plate" and mechanism.kind in ["gate", "spikes", "spring"]:
			other.link(mechanism)
