extends SceneTree

const SHARED := preload("res://scripts/net/shared_harvest.gd")
const CHEST := preload("res://scenes/world/treasure_chest.tscn")
const PORT := 29284

var failed := false
var chest: Node3D
var resource: ResourceNode
var harvest: Node
var loot := 0
var ore := 0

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
	controller.harvest_attack_performed.connect(func(_target: ResourceNode, result: Dictionary): ore += int(result.get("dropped", 0)))
	root.add_child(controller)
	chest = CHEST.instantiate()
	root.add_child(chest)
	resource = ResourceNode.new()
	resource.position = Vector3.RIGHT
	root.add_child(resource)
	resource.setup("mat_gel", 1)
	var session := Node.new()
	session.name = "CoopSession"
	root.add_child(session)
	harvest = SHARED.new()
	harvest.name = "Harvest"
	session.add_child(harvest)

	if server:
		await create_timer(5.5).timeout
		check(chest.is_open and not is_instance_valid(resource), "Host applies the client's chest and harvest")
		check(loot == 0 and ore == 0, "Host cannot collect the client's loot")
	elif late:
		await create_timer(1.0).timeout
		check(chest.is_open and not is_instance_valid(resource), "Late client replays the chest and harvest")
		check(loot == 0 and ore == 0, "Late client cannot collect historical loot")
	else:
		await create_timer(0.5).timeout
		harvest.request_action(chest, "chest", null, Vector3.ZERO)
		harvest.request_action(chest, "chest", null, Vector3.ZERO)
		for index in 5:
			harvest.request_action(resource, "resource", null, Vector3.ZERO)
		await create_timer(0.8).timeout
		check(chest.is_open and not is_instance_valid(resource), "Claiming client receives shared changes")
		check(loot >= 4 and loot <= 6 and ore > 0, "Only the claiming client gets each reward once")
	quit(int(failed))
