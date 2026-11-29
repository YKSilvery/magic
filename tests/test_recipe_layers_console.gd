extends SceneTree

const Console := preload("res://scripts/ui/developer_console.gd")
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)

func press(keycode: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = keycode
		event.pressed = down
		root.push_input(event, true)

func add_fixture(source: String, grade: String, layer_number: int) -> Dictionary:
	var recipe := ItemDatabase.get_recipe(source).duplicate(true)
	recipe.merge({"id": "test_%s_%d_%s" % [grade, layer_number, source],
		"grade": grade, "layer": layer_number, "research_priority": 0}, true)
	var groups := {"craft": ItemDatabase.get_craft_recipes(), "mortar": ItemDatabase.get_mortar_recipes(),
		"alchemy": ItemDatabase.get_alchemy_recipes()}
	groups[recipe.kind].append(recipe)
	return recipe

func run() -> void:
	RecipeUnlockManager.reset_defaults()
	var catalog := ItemDatabase.get_all_recipes()
	check(RecipeUnlockManager.is_unlocked("craft_alchemy_workbench") and catalog.all(func(r):
		return r.grade == "normal" and r.layer == 1 and RecipeUnlockManager.is_unlocked(r.id)),
		"All existing forge, mortar and refinement recipes are known on arrival")
	var first := add_fixture("craft_wood_bowl", "advanced", 1)
	var second := add_fixture("craft_advanced_platform", "advanced", 2)
	var third := add_fixture("alchemy_heal_potion", "advanced", 3)
	var ordinary := add_fixture("mortar_gel", "normal", 2)
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	inv.add_item("cognition_crystal", 2)
	inv.add_item("mat_metal", 1)
	inv.add_item("recipe_scroll", 2)
	check(RecipeUnlockManager.research_choices() == [first.id] and not RecipeUnlockManager.unlock_recipe(second.id),
		"Layer one offers only its own advanced blueprint")
	check(not inv.discover_recipe("mat_metal").ok and inv.get_item_count("mat_metal") == 1
			and inv.get_item_count("cognition_crystal") == 2,
		"A future blueprint cannot consume offerings")
	RecipeUnlockManager.enter_layer(WorldDefinition.create_world_b().layer)
	var choices := RecipeUnlockManager.research_choices()
	check(RecipeUnlockManager.is_unlocked(ordinary.id) and choices.size() == 2 and choices.has(first.id)
			and choices.has(second.id) and not choices.has(third.id), "Layer two grants ordinary recipes and carries earlier research forward")

	var console := Console.new()
	root.add_child(console)
	console.show()
	console._entry.grab_focus()
	await process_frame
	console._entry.text = "gi"
	console._entry.caret_column = 2
	press(KEY_TAB)
	check(console._entry.text == "give" and console._entry.has_focus(), "Tab completes the command inside the entry")
	console._entry.text = "give mat_meta 3"
	console._entry.caret_column = 13
	press(KEY_TAB)
	check(console._entry.text == "give mat_metal 3", "Item completion preserves the trailing quantity")
	console._entry.text = "spawn p"
	console._entry.caret_column = 7
	press(KEY_TAB)
	press(KEY_TAB)
	press(KEY_TAB)
	check(console._entry.text == "spawn portal" and console._history.is_empty(), "Tab cycles matching spawn names without executing them")
	var all: String = console.execute(PackedStringArray(["/list"]))
	check(all.contains("共 %d 条" % (catalog.size() + 4)) and all.contains(third.id) and all.contains("第3层高级") and all.contains("未学会"),
		"The debug catalog includes locked and future recipes without granting them")
	var filtered: String = console.execute(PackedStringArray(["/list", "recipes", "mat_bubble_fruit"]))
	check(filtered.contains("mortar_bubble_water") and not filtered.contains("craft_wood_bowl"), "Recipe search matches ingredient IDs")
	console._entry.text = "items 木"
	press(KEY_ENTER)
	console._entry.text = "/list recipes 泡泡水"
	press(KEY_ENTER)
	var output_before: String = console._output.text
	console._entry.text = "give mat_"
	press(KEY_UP)
	check(console._entry.text == "/list recipes 泡泡水", "Up recalls the last executed command including its arguments")
	press(KEY_UP)
	press(KEY_UP)
	check(console._entry.text == "items 木", "Up stops at the oldest command")
	press(KEY_DOWN)
	check(console._entry.text == "/list recipes 泡泡水", "Down recalls the next executed command")
	press(KEY_DOWN)
	check(console._entry.text == "give mat_" and console._entry.caret_column == console._entry.text.length()
			and output_before == console._output.text, "Browsing restores the unfinished line and never executes commands")

	var types: String = console.execute(PackedStringArray(["spawn", "list"]))
	check(types.contains("thorns") and types.contains("plate") and types.contains("fallen_tree"),
		"Spawn lists the resource, pressure plate and falling-tree commands")
	console._submit(" ITEMS   木 ")
	check(console._history.size() == 2 and console._history[-1] == " ITEMS   木 ",
		"Resubmitting a command moves its single history entry to the newest position")

	inv.add_item("mat_wood", 1)
	check(inv.discover_recipe("mat_wood").get("recipe_id") == first.id and inv.get_item_count("cognition_crystal") == 1
			and inv.get_item_count("mat_wood") == 0, "The layer-two altar can research a missed layer-one blueprint")
	check(inv.discover_recipe("", true).get("recipe_id") == second.id and inv.get_item_count("recipe_scroll") == 1,
		"The scroll learns the remaining eligible advanced blueprint")
	check(not inv.discover_recipe("", true).ok and inv.get_item_count("recipe_scroll") == 1,
		"Scroll retained when only a deeper blueprint remains")
	RecipeUnlockManager.reset_defaults()
	check(not RecipeUnlockManager.is_unlocked(first.id) and not RecipeUnlockManager.is_unlocked(ordinary.id)
			and RecipeUnlockManager.current_layer == 1, "Restart resets learned and later-layer recipes")
	var debug_game := GameRoot.new()
	var debug_world := WorldController.new()
	var fixtures := Node3D.new()
	root.add_child(fixtures)
	debug_world.world_container = fixtures
	debug_world._generator = BiomeWorldGenerator.new()
	debug_world._generator._rng = RandomNumberGenerator.new()
	debug_game.world_controller = debug_world
	console.game = debug_game
	check(Console.DebugSpawn.create(debug_game, "thorns", Vector3(0, 0, 8))
		and fixtures.get_child(0) is ResourceNode and fixtures.get_child(0).item_id == "mat_fiber",
		"Spawning thorns creates an actual harvestable deposit")
	check(Console.DebugSpawn.create(debug_game, "gate", Vector3(3, 0, 0))
		and Console.DebugSpawn.create(debug_game, "plate", Vector3.ZERO)
		and fixtures.get_child(2)._links.has(fixtures.get_child(1)),
		"A debug pressure plate links to a nearby spawned gate")
	check(Console.DebugSpawn.create(debug_game, "fallen_tree", Vector3(8, 0, 0))
		and fixtures.get_child(3) is HarvestableProp and fixtures.get_child(3).unstable,
		"A debug falling-tree trap begins as an unstable standing tree")
	fixtures.free()
	debug_world.free()
	debug_game.free()

	console.free()
	inv.free()
	stats.free()
	quit(int(failures > 0))
