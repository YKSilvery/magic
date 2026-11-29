extends SceneTree

var fails := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, name: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", name)
	fails += int(not ok)

func place_resource(gen: BiomeWorldGenerator, wanted_depth: int) -> ResourceNode:
	var deposit := ResourceNode.new()
	deposit.item_id = "mat_resin"
	var blocks = gen.ponds.blocks
	for cell: Vector2i in blocks.by_pond[0]:
		if int(blocks.levels[cell]) != wanted_depth:
			continue
		var quad: PackedVector2Array = blocks.quad(cell)
		var center := (quad[0] + quad[1] + quad[2] + quad[3]) / 4.0
		deposit.position = Vector3(center.x, gen.sample_height(center.x, center.y), center.y)
		break
	root.add_child(deposit)
	return deposit

func run() -> void:
	var gen := BiomeWorldGenerator.new()
	gen.configure(WorldDefinition.create_world_a(779340), 779340)
	var world := WorldController.new()
	root.add_child(world)
	world._generator = gen
	world.world_container = Node3D.new()
	root.add_child(world.world_container)
	var stats := SlimeStats.new()
	root.add_child(stats)
	var player: PlayerController = preload("res://scenes/player/player.tscn").instantiate()
	root.add_child(player)
	player.setup(stats, null, null)
	player.set_physics_process(false)
	player._world_controller = world
	var interaction := InteractionController.new()
	root.add_child(interaction)
	interaction.world_controller = world
	var warp := WarpController.new()
	root.add_child(warp)
	interaction.setup(player, stats, null, null, warp, world, null)
	var feedback: Array[String] = []
	interaction.status_message.connect(func(msg): feedback.append(msg))
	var shallow := place_resource(gen, 1)
	var deep := place_resource(gen, 2)
	check(is_equal_approx(world.get_water_depth_at(deep.global_position), 2.0)
			and is_equal_approx(world.get_water_depth_at(shallow.global_position), 1.0), "Targets sit on actual one- and two-block pond terraces")
	player.global_position = Vector3(deep.position.x, WorldController.WATER_LEVEL - 0.3, deep.position.z)
	player._surface_float = true
	check(player.can_reach_resource_depth(shallow) and not player.can_reach_resource_depth(deep), "Floating reaches the one-block shelf only")
	var hp := deep.current_hp
	player.command_interact_with(deep)
	check(feedback.size() == 1 and deep.current_hp == hp and not is_instance_valid(player._pending_interact_target),
		"Initial deep click provides feedback without queuing or damaging the target")
	interaction._on_interact_target_reached(deep)
	interaction._perform_harvest_attack(deep)
	check(feedback.size() == 3 and deep.current_hp == hp, "Reached and direct attack entries both reject a too-deep target")
	player._surface_float = false
	player.global_position = deep.global_position + Vector3.UP * 0.02
	player.command_interact_with(deep)
	check(deep.current_hp < hp and interaction.active_target == deep, "A Slime actually at resource depth can harvest")
	player.global_position.y = WorldController.WATER_LEVEL + 0.1
	interaction._process(1.0)
	check(interaction.active_target == null and feedback.size() == 4, "Surfacing ends active harvesting with feedback before a further strike")
	player.global_position = deep.global_position + Vector3.RIGHT * 30.0
	player.global_position.y = WorldController.WATER_LEVEL + 0.2
	check(not player.can_reach_resource_depth(deep), "A dry bank never grants underwater reach")
	var shallow_hp := shallow.current_hp
	interaction._on_interact_target_reached(shallow)
	check(feedback[-1].contains("距离过远") and shallow.current_hp == shallow_hp,
		"An unreachable path endpoint cannot be treated as harvest range")
	var fruit_parent := Node3D.new()
	root.add_child(fruit_parent)
	gen._spawn_bubble_fruit(fruit_parent)
	var deep_fruit: ResourceNode
	for child in fruit_parent.get_children():
		if world.get_water_depth_at(child.global_position) > 1.0:
			deep_fruit = child
			break
	check(is_instance_valid(deep_fruit), "The generated crop includes a genuinely deep Bubble Fruit")
	if is_instance_valid(deep_fruit):
		player.global_position = Vector3(deep_fruit.position.x, WorldController.WATER_LEVEL - 0.2, deep_fruit.position.z)
		player._surface_float = true
		check(not player.can_reach_resource_depth(deep_fruit), "A floating Slime cannot harvest the deep Bubble Fruit")
		player._surface_float = false
		player.global_position = deep_fruit.global_position + Vector3.UP * 0.02
		check(player.can_reach_resource_depth(deep_fruit), "A submerged Slime can touch the deep Bubble Fruit")
	quit(1 if fails else 0)
