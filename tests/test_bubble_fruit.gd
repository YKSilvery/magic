extends SceneTree

const Icons := preload("res://scripts/ui/pixel_icons.gd")
const ThrownVial := preload("res://scripts/world/thrown_vial.gd")
const DeveloperConsole := preload("res://scripts/ui/developer_console.gd")
const FRUIT := "mat_bubble_fruit"
const WATER := "bubble_water"
const RECIPE := "mortar_bubble_water"
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)

func run() -> void:
	RecipeUnlockManager.reset_defaults()
	var stage := Node3D.new()
	root.add_child(stage)
	var generator := BiomeWorldGenerator.new()
	var definition := WorldDefinition.create_world_a(779340)
	definition.size_m = 240.0
	generator.configure(definition, definition.world_seed)
	var world := generator._create_world_scaffold()
	stage.add_child(world)
	generator._populate_biomes(world)
	var controller := WorldController.new()
	stage.add_child(controller)
	controller.world_container = stage
	controller._generator = generator
	controller._current_def = definition
	controller._current_world_node = world

	var shallow := 0
	var deep: ResourceNode
	var count := 0
	for node in world.get_node("Resources").get_children():
		if not node is ResourceNode or node.item_id != FRUIT:
			continue
		count += 1
		var depth := controller.get_water_depth_at(node.position)
		check(depth >= 1.0 and is_equal_approx(node.position.y, WorldController.WATER_LEVEL - depth),
			"Plant is rooted on a real wet column")
		if depth == 1.0:
			shallow += 1
		elif depth >= 2.0:
			deep = node
	check(shallow > 0 and deep != null and count == generator.stats.bubble_fruit,
		"Seed produces both shallow and deep plants")
	if deep == null:
		stage.free()
		quit(1)
		return
	check(deep.get_node("MeshRoot").get_child(0).mesh.get_aabb().size.y > 0.65,
		"Plant has a distinctive full-size world mesh")
	for id in [FRUIT, WATER]:
		var icon := Icons.get_icon(id)
		check(icon != null and icon.get_image().get_used_rect().has_area(), id + " displays a nonempty icon")

	var stats := SlimeStats.new()
	var inv := Inventory.new()
	var player := PlayerController.new()
	var warp := WarpController.new()
	var interaction := InteractionController.new()
	for node in [stats, inv, player, warp, interaction]:
		stage.add_child(node)
	inv.setup(stats)
	player.setup(stats, inv, null)
	player._world_controller = controller
	player.set_physics_process(false)
	interaction.setup(player, stats, inv, null, warp, controller, null)
	var harvested: Array[PhysicalItem] = []
	interaction.harvest_attack_performed.connect(func(plant, hit):
		if hit.depleted:
			harvested.assign(interaction.spawn_harvest_loot(plant.item_id, hit.dropped, plant.global_position)))
	player.position = Vector3(deep.position.x, 0.0, deep.position.z)
	var hp_before := deep.current_hp
	interaction._on_interact_target_reached(deep)
	check(deep.current_hp == hp_before and RecipeUnlockManager.is_unlocked(RECIPE),
		"The deep plant is out of reach at the surface even with its recipe known")
	player.position = deep.position
	while deep.is_harvestable():
		interaction._harvest_cooldown = 0.0
		interaction._on_interact_target_reached(deep)
		if deep.current_hp == hp_before:
			break
		hp_before = deep.current_hp
	check(not harvested.is_empty() and RecipeUnlockManager.is_unlocked(RECIPE),
		"Underwater harvest drops fruit for the known brewing recipe")
	if harvested.is_empty():
		stage.free()
		quit(1)
		return
	interaction._on_interact_target_reached(harvested[0])
	check(inv.get_item_count(FRUIT) == 1, "The dropped fruit can be picked up")

	check(inv.add_item(WATER, 1) == 0 and not inv.add_instance(ItemInstance.new(WATER)),
		"Inventory rejects loose bubble water")
	check(interaction.spawn_physical_item(ItemInstance.new(WATER), Vector3.ZERO) == null
		and interaction.spawn_burst_loot(WATER, 1, Vector3.ZERO).is_empty(),
		"World drop and loot APIs reject loose bubble water")

	var bowl := ItemInstance.new("wood_bowl")
	var vial := ItemInstance.new("glass_vial")
	inv.add_instance(bowl)
	inv.add_instance(vial)
	var brew := BrewingMinigame.new()
	stage.add_child(brew)
	brew.setup(inv, null)
	brew.open_portable_panel(bowl)
	var recipe := ItemDatabase.get_recipe(RECIPE)
	brew._selected_recipe = recipe
	brew._on_start_grinding()
	brew._advance_grinding((recipe.work_required + 1.0) / brew._get_active_efficiency(), true)
	check(is_equal_approx(bowl.contents.get(WATER, 0.0), 1.0) and inv.get_item_count(FRUIT) == 0
		and ItemDatabase.get_item(WATER).requires_container, "One fruit produces one contained dose")
	brew._container_opt.select(brew._container_refs.find(vial))
	brew._on_store_into_container()
	brew._pour_dialog.confirmed.emit()
	check(bowl.contents.is_empty() and is_equal_approx(vial.contents.get(WATER, 0.0), 1.0)
		and inv.get_item_count(WATER) == 0, "The dose transfers into a glass vial")
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var floor_collision := CollisionShape3D.new()
	var floor_shape := BoxShape3D.new()
	floor_shape.size = Vector3(6.0, 0.5, 6.0)
	floor_collision.shape = floor_shape
	floor_body.position.y = -0.25
	floor_body.add_child(floor_collision)
	stage.add_child(floor_body)
	var player_collision := CollisionShape3D.new()
	var player_shape := SphereShape3D.new()
	player_shape.radius = 0.25
	player_collision.shape = player_shape
	player.add_child(player_collision)
	player.position = Vector3(1.25, 0.35, 0.0)
	stats.mass = 60.0
	await physics_frame
	await physics_frame
	check(is_zero_approx(stats.effects.get_strength("wet")), "Player starts dry beside the target")
	var projectile := ThrownVial.new()
	stage.add_child(projectile)
	inv.stacks.erase(vial)
	projectile.launch(vial, Vector3(0, 1.2, 0), Vector3(0, 1.5, 0), controller)
	for frame in 120:
		if not is_instance_valid(projectile):
			break
		await physics_frame
	check(not is_instance_valid(projectile) and vial.contents.is_empty(),
		"Ground impact shatters the actual filled bottle and empties its original instance")
	check(is_equal_approx(stats.effects.get_strength("wet"), 0.5) and is_equal_approx(stats.effects.get_strength("adhesion"), 0.2) and is_equal_approx(stats.mass, 40.0),
		"One dose splashes 50% wet, 20% adhesion and instantly deals a fixed 20 points of damage")
	var game := GameRoot.new()
	game.inventory = inv
	game.player = player
	game.world_controller = controller
	game.interaction_controller = interaction
	var console := DeveloperConsole.new()
	console.game = game
	console._item_command(PackedStringArray(["give", WATER, "4"]))
	var carried_units := 0.0
	for vessel in inv.get_containers():
		carried_units += float(vessel.contents.get(WATER, 0.0))
	console._item_command(PackedStringArray(["drop", WATER, "4"]))
	var dropped_units := 0.0
	for item in controller.get_world_items_parent().get_children():
		if item is PhysicalItem and item.item_id == "glass_vial":
			dropped_units += float(item.to_item_instance().contents.get(WATER, 0.0))
	check(is_equal_approx(carried_units, 4.0) and is_equal_approx(dropped_units, 4.0)
		and inv.get_item_count(WATER) == 0, "Debug give and drop package liquid doses into vials")
	console.free()
	game.free()
	stage.free()
	quit(1 if failures else 0)
