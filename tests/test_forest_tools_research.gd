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
	var hammer := ItemInstance.new("crude_hammer")
	for id in ["mat_crystal", "mat_metal"]:
		var vein := node_for(id)
		check(InteractionResolver.strike(vein, null, Vector3.ZERO) == null and InteractionResolver.strike(vein, hammer, Vector3.ZERO) == null, id + " rejects fist and hammer")
		check(InteractionResolver.resolve(vein, {"pick": 2}) == null, "Weak pick cannot mine " + id)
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
	check(InteractionResolver.strike(wreck, pick, Vector3.ZERO) == null and InteractionResolver.strike(wreck, hammer, Vector3.ZERO).damage == 32.0, "Wreck responds to hammer only")
	var thorn := node_for("mat_fiber")
	var start_mass := stats.mass
	controller._on_interact_target_reached(thorn)
	check(stats.mass == start_mass - 4.0 and thorn.current_hp < thorn.max_hp, "Unarmed thorn harvesting pricks the player")
	inventory.main_hand_item = pick
	controller._harvest_cooldown = 0
	controller._on_interact_target_reached(thorn)
	check(stats.mass == start_mass - 4.0 and pick.durability == 98.0, "A sufficient pick safely harvests thorns and wears")
	check(InteractionResolver.strike(thorn, hammer, Vector3.ZERO).contact_damage == 0.0, "Hammer also safely harvests thorn fiber")
	var rock := HarvestableProp.new()
	stage.add_child(rock)
	rock.setup_prop("rock", 1.0)
	var first: Dictionary = InteractionResolver.strike(rock, hammer, Vector3.ZERO)
	var second: Dictionary = InteractionResolver.strike(rock, hammer, Vector3.ZERO)
	var debris: Dictionary = InteractionResolver.strike(rock, hammer, Vector3.ZERO)
	check(not first.depleted and first.dropped == 0 and not second.depleted and second.dropped == 0,
		"The first two hammer strikes damage the 80-HP rock without dropping pebbles")
	check(debris.depleted and debris.dropped in range(GameConfig.HARVEST_DROP_MIN, GameConfig.HARVEST_DROP_MAX + 1) and debris.item_id == "mat_pebble",
		"The third hammer strike breaks the rock and drops one to four pebbles")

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
	var recipes := ["craft_crude_axe", "craft_crude_hammer", "craft_crude_pick"]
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

	var research_bp := ItemDatabase.get_recipe("craft_advanced_platform").duplicate(true)
	research_bp.merge({"id": "test_metal_research", "grade": "advanced"}, true)
	var scroll_bp := ItemDatabase.get_recipe("craft_wood_bowl").duplicate(true)
	scroll_bp.merge({"id": "test_scroll", "grade": "advanced"}, true)
	ItemDatabase.get_craft_recipes().append_array([research_bp, scroll_bp])
	var panel := ResearchPanel.new()
	stage.add_child(panel)
	var altar := Altar.new()
	stage.add_child(altar)
	controller.open_research_requested.connect(func(site): panel.open_for(site, inventory, player))
	inventory.add_item("cognition_crystal", 2)
	inventory.add_item("mat_metal", 2)
	controller._on_interact_target_reached(altar)
	check(panel.visible and panel._submit.disabled and panel._tabs[0].button_pressed, "Arriving at the altar opens module conversion")
	panel._tabs[1].pressed.emit()
	for stack in inventory.stacks:
		if stack.item_id == "mat_metal":
			panel.try_quick_insert_external_item(stack)
	check(panel._submit.disabled, "Research requires a crystal in its slot")
	panel._crystal.pressed.emit()
	check(not panel._submit.disabled, "Loading both research ingredients enables submission")
	panel._submit.pressed.emit()
	check(RecipeUnlockManager.is_unlocked("test_metal_research") and inventory.get_item_count("cognition_crystal") == 1 and inventory.get_item_count("mat_metal") == 1, "Submitting the selected material spends exactly one sample and crystal")
	check(not inventory.discover_recipe("mat_metal").ok and inventory.get_item_count("mat_metal") == 1 and inventory.get_item_count("cognition_crystal") == 1, "Exhausted research costs nothing")
	player.position.x = 5.0
	panel._process(0.0)
	check(not panel.visible, "Leaving the altar closes its panel")
	inventory.add_item("recipe_scroll", 2)
	var index := inventory.stacks.size() - 1
	check(inventory.use_item_at(index).ok and inventory.get_item_count("recipe_scroll") == 1, "Reading a scroll teaches an unknown recipe")
	RecipeUnlockManager.unlock_all()
	check(not inventory.use_item_at(index).ok and inventory.get_item_count("recipe_scroll") == 1, "A redundant scroll is retained")
	ItemDatabase.get_craft_recipes().erase(research_bp)
	ItemDatabase.get_craft_recipes().erase(scroll_bp)
	var chest := Chest.instantiate()
	stage.add_child(chest)
	# Force the optional reward branch without changing the production loot table.
	seed(1)
	check(chest.open_chest() and not chest.open_chest() and drops.get_child_count() in [2, 3], "Chest dispenses physical loot once")
	var item := drops.get_child(0) as PhysicalItem
	var scrolls := drops.get_children().filter(func(n): return n.item_id == "recipe_scroll")
	check(scrolls.size() == 1 and scrolls[0].gravity_scale == 0.0, "Chest scrolls share the item hover effect")
	if scrolls.size() == 1:
		var prior := inventory.get_item_count("recipe_scroll")
		controller._on_interact_target_reached(scrolls[0])
		check(inventory.get_item_count("recipe_scroll") == prior + 1 and scrolls[0].is_claimed, "A floating scroll can be picked up immediately")
	var height := item.position.y
	for _step in 160: await physics_frame
	check(item.gravity_scale == 0 and item.position.y > height + 0.3 and absf(item.linear_velocity.y) < 0.05, "Reward rises and damps to a stable hover")
	for _step in 484: await physics_frame
	check(item.gravity_scale == 1 and item.linear_velocity.y < 0 and item.find_children("*", "CPUParticles3D", true, false).is_empty(), "After ten seconds the particles fade and gravity resumes")
	stage.free()
	RecipeUnlockManager.reset_defaults()
	quit(1 if failures else 0)
