extends SceneTree

const SHARED := preload("res://scripts/net/shared_harvest.gd")
const CHEST := preload("res://scenes/world/treasure_chest.tscn")
const PORT := 29284

var failed := false
var chest: Node3D
var resource: ResourceNode
var herb: ResourceNode
var harvest: Node
var loot := 0
var rewards: Array[String] = []

class TestSession extends Node:
	var game := {"is_generating_world": false, "in_prep_lab": false}

	func active() -> bool:
		return true

class TestInteraction extends InteractionController:
	var tracker: Callable

	func spawn_physical_item(_inst: ItemInstance, _origin: Vector3, _direction: Vector3 = Vector3.ZERO) -> PhysicalItem:
		tracker.call()
		return null

func _initialize() -> void:
	run.call_deferred()

func check(condition: bool, label: String) -> void:
	print("PASS " if condition else "FAIL ", label)
	failed = failed or not condition

func run() -> void:
	var server := OS.get_cmdline_user_args().has("host")
	var late := OS.get_cmdline_user_args().has("late")
	var peer := ENetMultiplayerPeer.new()
	if server:
		check(peer.create_server(PORT, 4) == OK, "Host listening")
	else:
		check(peer.create_client("127.0.0.1", PORT) == OK, "Client connecting")
	root.multiplayer.multiplayer_peer = peer

	var world := WorldController.new()
	world._current_def = WorldDefinition.create_world_a(12466)
	root.add_child(world)
	var controller := TestInteraction.new()
	controller.world_controller = world
	controller.tracker = func(): loot += 1
	controller.harvest_attack_performed.connect(func(target: ResourceNode, result: Dictionary):
		if int(result.get("dropped", 0)) > 0:
			rewards.append(target.item_id))
	root.add_child(controller)
	chest = CHEST.instantiate()
	root.add_child(chest)
	resource = ResourceNode.new()
	resource.position = Vector3.RIGHT
	root.add_child(resource)
	resource.setup(ResourceNode.GRAVITY_STONE, 3)
	herb = ResourceNode.new()
	herb.position = Vector3.LEFT
	herb.item_id = ResourceNode.PURIFICATION_LEAF
	root.add_child(herb)
	var session := TestSession.new()
	session.name = "CoopSession"
	root.add_child(session)
	harvest = SHARED.new()
	harvest.name = "Harvest"
	session.add_child(harvest)

	if server:
		await create_timer(5.5).timeout
		check(chest.is_open and not is_instance_valid(resource) and not is_instance_valid(herb), "Host applies the client's chest and harvest")
		check(loot == 0 and rewards.is_empty(), "Host cannot collect the client's loot")
	elif late:
		await create_timer(1.0).timeout
		check(chest.is_open and not is_instance_valid(resource) and not is_instance_valid(herb), "Late client replays the chest and harvest")
		check(loot == 0 and rewards.is_empty(), "Late client cannot collect historical loot")
	else:
		await create_timer(0.5).timeout
		harvest.request_action(chest, "chest", null, Vector3.ZERO)
		harvest.request_action(chest, "chest", null, Vector3.ZERO)
		harvest.request_action(resource, "resource", ItemInstance.new("crude_pick"), Vector3.ZERO)
		var pick := ItemInstance.new("refined_pick")
		for index in 3:
			harvest.request_action(resource, "resource", pick, Vector3.ZERO)
		await create_timer(0.25).timeout
		check(is_instance_valid(resource) and is_equal_approx(resource.current_hp, resource.max_hp * 0.25), "Only refined hits damage the shared ore")
		if is_instance_valid(resource):
			harvest.request_action(resource, "resource", pick, Vector3.ZERO)
		var axe := ItemInstance.new("refined_axe")
		for index in 3:
			harvest.request_action(herb, "resource", axe, Vector3.ZERO)
		await create_timer(0.8).timeout
		check(chest.is_open and not is_instance_valid(resource) and not is_instance_valid(herb), "Claiming client receives shared changes")
		check(loot >= SHARED.CHEST.MIN_NORMAL_REWARDS and loot <= 5 and rewards == [ResourceNode.GRAVITY_STONE, ResourceNode.PURIFICATION_LEAF], "Only the claiming client gets each reward once")
	quit(int(failed))
