extends SceneTree

const Altar = preload("res://scripts/world/cognition_altar.gd")
const ResearchPanel = preload("res://scripts/ui/research_panel.gd")
const Chest = preload("res://scenes/world/treasure_chest.tscn")
var failures := 0
var stage := Node3D.new()
var inventory := Inventory.new()
var stats := SlimeStats.new()
var player := PlayerController.new()
var controller := InteractionController.new()

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	if not ok:
		failures += 1

func node_for(id: String) -> ResourceNode:
	var node := ResourceNode.new()
	node.item_id = id
	node.max_yield = 2
	stage.add_child(node)
	return node

func run() -> void:
	root.add_child(stage)
	stage.add_child(inventory)
	stage.add_child(stats)
	inventory.setup(stats)
	stage.add_child(player)
	player.setup(stats, inventory, null)
	player.set_physics_process(false)
	var warp := WarpController.new()
	var world := WorldController.new()
	var drops := Node3D.new()
	stage.add_child(warp)
	stage.add_child(world)
	stage.add_child(drops)
	world.world_container = drops
	stage.add_child(controller)
	controller.setup(player, stats, inventory, null, warp, world, null)
	RecipeUnlockManager.reset_defaults()
	var pick := ItemInstance.new("crude_pick")
	var axe := ItemInstance.new("crude_axe")
	for id in ["mat_crystal", "mat_metal"]:
		var vein := node_for(id)
		check(InteractionResolver.strike(vein, null, Vector3.ZERO) == null and InteractionResolver.strike(vein, axe, Vector3.ZERO) == null, id + " rejects fist and axe")
		check(InteractionResolver.resolve(vein, {"pick": 2}).damage == 2, "Weak pick deals proportional damage to " + id)
		check(InteractionResolver.strike(vein, pick, Vector3.ZERO).damage == 24 and InteractionResolver.resolve(vein, {"pick": 150}).dropped > 0, "Both item and direct pick mine " + id)
	var old_world := preload("res://scenes/world/world_a.tscn").instantiate()
	var baked := old_world.get_node("Resources/Crystal_1") as ResourceNode
	baked.get_parent().remove_child(baked)
	old_world.free()
	stage.add_child(baked)
	var before := baked.current_hp
	check(not baked.apply_harvest_attack(9999).hit and baked.current_hp == before, "Legacy attack on a serialized crystal cannot bypass the pick requirement")
	baked.setup("mat_parts", 2)
	var art := baked.get_node("MeshRoot")
	check(art.get_meta("resource_visual_id") == "mat_parts" and art.get_node_or_null("Crystal_0") == null and art.get_child_count() >= 10, "Serialized crystal geometry is replaced when reconfigured as a wreck")
	var wreck := node_for("mat_parts")
	check(InteractionResolver.strike(wreck, axe, Vector3.ZERO) == null and InteractionResolver.strike(wreck, pick, Vector3.ZERO).damage == 24.0, "Wreck responds to pick only")
	var thorn := node_for("mat_fiber")
	var start_mass := stats.mass
	controller._on_interact_target_reached(thorn)
	check(stats.mass == start_mass - 4.0 and thorn.current_hp < thorn.max_hp, "Unarmed thorn harvesting pricks the player")
	inventory.main_hand_item = pick
	controller._harvest_cooldown = 0
	controller._on_interact_target_reached(thorn)
	check(stats.mass == start_mass - 4.0 and pick.durability == 98.0, "A sufficient pick safely harvests thorns and wears")
	check(InteractionResolver.strike(thorn, axe, Vector3.ZERO) == null, "An axe cannot cut thorn fiber")
	var rock := HarvestableProp.new()
	stage.add_child(rock)
	rock.setup_prop("rock", 1.0)
	for i in 3:
		var hit: Dictionary = InteractionResolver.strike(rock, pick, Vector3.ZERO)
		check(not hit.depleted and hit.dropped == 0, "Pick strike %d damages the 80-HP rock without drops" % (i + 1))
	var debris: Dictionary = InteractionResolver.strike(rock, pick, Vector3.ZERO)
	check(debris.depleted and debris.dropped in range(GameConfig.HARVEST_DROP_MIN, GameConfig.HARVEST_DROP_MAX + 1) and debris.item_id == "mat_pebble",
		"The fourth pick strike breaks the rock and drops one to four pebbles")

	var platform := PhysicalItem.new()
	stage.add_child(platform)
	platform.setup_raw("advanced_platform", 1)
	var forge := CraftingMinigame.new()
	stage.add_child(forge)
	forge.setup(inventory, player)
	check(forge.has_available_workbench(2) and forge.has_available_workbench(1), "Advanced platform satisfies both station tiers")
	platform.free()
	check(not forge.has_available_workbench(2), "Tier-two condition requires its platform")
	check(inventory.add_item("simple_workbench", 1) == 0 and not inventory.add_instance(ItemInstance.new("advanced_platform")), "Crafted stations cannot enter inventory through either insertion path")
	var bench := PhysicalItem.new()
	stage.add_child(bench)
	bench.setup_raw("simple_workbench", 1)
	var recipes := ["craft_crude_axe", "craft_crude_pick"]
	for id in recipes:
		var recipe := ItemDatabase.get_recipe(id)
		for ingredient in recipe.inputs:
			inventory.add_item(ingredient.item_id, ingredient.count)
		forge._selected_recipe = recipe
		bench.position.x = 20.0
		forge._on_start_forging()
		check(not forge._is_forging, id + " requires more than a carried or distant bench")
		bench.position.x = 0.0
		forge._on_start_forging()
		check(forge._is_forging, id + " accepts a nearby deployed simple workbench")
		bench.position.x = 20.0
		forge._release_strike()
		check(inventory.has_ingredients(recipe.inputs) and inventory.get_item_count(recipe.output_id) == 0,
			id + " preserves ingredients if the bench moves out of reach during crafting")
		for ingredient in recipe.inputs:
			inventory.remove_item(ingredient.item_id, ingredient.count)
	bench.free()

	var panel := ResearchPanel.new()
	stage.add_child(panel)
	var altar := Altar.new()
	stage.add_child(altar)
	controller.open_research_requested.connect(func(site): panel.open_for(site, inventory, player))
	inventory.add_item("cognition_crystal", 2)
	inventory.add_item("mat_metal", 2)
	controller._on_interact_target_reached(altar)
	check(panel.visible and panel._submit.disabled and panel._submit.text == "转换", "Arriving at the altar opens module conversion")
	panel._crystal.pressed.emit()
	for stack in inventory.stacks:
		if stack.item_id == "mat_metal":
			check(not panel.try_drop_external_item(stack, panel._source.get_global_rect().get_center()), "Dragging a material onto the input is rejected")
	panel._submit.pressed.emit()
	check(panel._submit.disabled and inventory.get_item_count("cognition_crystal") == 2 and inventory.get_item_count("mat_metal") == 2,
		"A crystal and a material cannot be consumed by an altar")
	player.position.x = 5.0
	panel._process(0.0)
	check(not panel.visible, "Leaving the altar closes its panel")
	RecipeUnlockManager.enter_layer(2)
	inventory.add_item("recipe_scroll", 2)
	var index := inventory.stacks.size() - 1
	check(inventory.use_item_at(index).ok and inventory.get_item_count("recipe_scroll") == 1, "Reading a scroll teaches an unknown recipe")
	RecipeUnlockManager.unlock_all()
	check(not inventory.use_item_at(index).ok and inventory.get_item_count("recipe_scroll") == 1, "A redundant scroll is retained")
	var chest := Chest.instantiate()
	stage.add_child(chest)
	check(chest.open_chest() and not chest.open_chest() and drops.get_child_count() >= chest.MIN_NORMAL_REWARDS, "Chest dispenses physical loot once")
	var item := drops.get_child(0) as PhysicalItem
	var reward := drops.get_child(1) as PhysicalItem
	check(reward.gravity_scale == 0.0, "Chest rewards share the item hover effect")
	controller._on_interact_target_reached(reward)
	check(reward.is_claimed, "Floating loot can be picked up immediately")
	var height := item.position.y
	for _step in 160: await physics_frame
	check(item.gravity_scale == 0 and item.position.y > height + 0.3 and absf(item.linear_velocity.y) < 0.05, "Reward rises and damps to a stable hover")
	var hover_pos := item.global_position
	var center := hover_pos + Vector3.RIGHT * 2.0
	check(AlchemicalForces.pull_nearby(self, center, 5.0, 2.0, 0.25, null, false) == 0, "A gravity burst cannot pull hovering rewards")
	AlchemicalForces.spawn_gravity_well(stage, center, 5.0, 2.0, 9.0)
	for _step in 470: await physics_frame
	check(item.global_position.distance_to(hover_pos) < 0.05, "Rewards stay suspended in a gravity well through the hover fade")
	for _step in 14: await physics_frame
	check(item.gravity_scale == 1 and item.linear_velocity.y < 0 and item.find_children("*", "CPUParticles3D", true, false).is_empty(), "After ten seconds the particles fade and gravity resumes")
	check(item.linear_velocity.x > 0.1, "The same well pulls the reward once suspension ends")
	stage.free()
	RecipeUnlockManager.reset_defaults()
	quit(1 if failures else 0)
