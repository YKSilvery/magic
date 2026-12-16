extends SceneTree

var failed := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	if not ok:
		failed += 1

func click(control: Control) -> void:
	var point := control.get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = point
	root.push_input(motion, true)
	for down in [true, false]:
		var mouse := InputEventMouseButton.new()
		mouse.position = point
		mouse.button_index = MOUSE_BUTTON_LEFT
		mouse.pressed = down
		root.push_input(mouse, true)

func run() -> void:
	var game := preload("res://scenes/main.tscn").instantiate() as GameRoot
	root.add_child(game)
	game.audio_synth.set_muted(true)
	game._start_new_run(false, 779340)
	while game.is_generating_world:
		await process_frame
	await physics_frame
	await process_frame
	var inv := game.inventory
	var hand := game.main_hand_hud
	inv.reset()
	inv.add_item("mat_gel", 3)
	inv.equip_to_main_hand_from_stack(0)
	var initial_bar := game.hud.mass_bar_hud.get_current_bar_inner_units()
	click(hand._slot_nodes[0].panel)
	check(hand._use.is_visible_in_tree() and not game.inventory_ui.visible, "Click opens held gel action in the world HUD")
	click(hand._use)
	check(inv.main_hand_item == null and is_equal_approx(game.slime_stats.mass, 100.0) and game.hud.mass_bar_hud._badges[SlimeStats.StatusEffects.RECOVERY].visible, "Using the held fruit shows the recovery badge before granting mass")
	game.slime_stats.tick(2.1)
	check(inv.main_hand_item == null and is_equal_approx(game.slime_stats.mass, 104.0) and game.hud.mass_bar_hud.get_current_bar_inner_units() > initial_bar,
		"Using the held fruit at starting mass grows the Slime and its HUD bar")
	inv.equip_to_main_hand_from_stack(0)
	game.slime_stats.apply_damage(30, false)
	var before := game.slime_stats.mass
	click(hand._slot_nodes[0].panel)
	click(hand._use)
	game.slime_stats.tick(2.1)
	check(inv.main_hand_item == null and inv.get_item_count("mat_gel") == 1 and is_equal_approx(game.slime_stats.mass - before, 4.0), "Using the held fruit restores four mass and leaves the backpack fruit")
	var vial := ItemInstance.new("glass_vial", 1, 82.0, {"mat_gel": 1.4, "potion_jump": 0.2})
	inv.add_instance(vial)
	inv.equip_to_main_hand_from_stack(inv.stacks.find(vial))
	click(hand._slot_nodes[0].panel)
	check(hand._use.is_visible_in_tree() and hand._use.text == "饮用全部", "Filled vial offers Drink")
	vial.add_mixture({"fuel": 0.1})
	inv.inventory_changed.emit()
	check(not hand._use.disabled, "Held blends containing fuel can be drunk")
	click(hand._use)
	check(game.slime_stats.effects.get_strength("flammable") > 0.0, "Drinking a held blend applies flammability")
	check(inv.main_hand_item == vial and vial.contents.is_empty() and vial.durability == 82 and game.slime_stats.effects.get_strength("agility") > 0.0, "Drinking uses the actual mixed dose and keeps the same bottle")
	click(hand._slot_nodes[0].panel)
	check(not hand._menu.visible, "Empty vial has no drink action")
	inv.add_item("wood_bowl", 1)
	inv.equip_to_main_hand_from_stack(inv.stacks.size() - 1)
	click(hand._slot_nodes[0].panel)
	click(hand._mortar)
	check(game.brewing_ui.visible and game.brewing_ui._mortar_tool == inv.main_hand_item, "Held bowl opens its own mortar")
	game.brewing_ui.close_panel()
	inv.add_item("recipe_scroll", 2)
	inv.equip_to_main_hand_from_stack(inv.stacks.size() - 1)
	var scroll := inv.main_hand_item
	RecipeUnlockManager.unlock_all()
	check(not inv.use_main_hand_item().ok and inv.main_hand_item == scroll, "Known recipes retain the held scroll")
	var blueprint := ItemDatabase.get_recipe("craft_advanced_platform").duplicate(true)
	blueprint.merge({"id": "test_held_scroll", "grade": "advanced"}, true)
	ItemDatabase.get_craft_recipes().append(blueprint)
	check(inv.use_main_hand_item().ok and inv.main_hand_item == null and inv.get_item_count("recipe_scroll") == 1, "Reading consumes only the held scroll")
	ItemDatabase.get_craft_recipes().erase(blueprint)
	inv.reset()
	inv.add_item("crude_axe", 1)
	inv.equip_to_main_hand_from_stack(0)
	seed(374)
	var felled := 0
	for prop in get_nodes_in_group("interactables"):
		if prop is HarvestableProp and prop.prop_kind == "tree" and not prop.unstable:
			prop.current_hp = 1.0
			inv.main_hand_item.durability = 100.0
			game.interaction_controller._perform_prop_attack(prop)
			felled += 1
			if felled >= 80:
				break
	var branches := get_nodes_in_group("physical_items").filter(func(n): return n.item_id == "perfect_branch")
	check(felled == 80 and branches.size() > 0 and branches.size() < 16, "Felling trees produces occasional single physical branches (%d / %d)" % [branches.size(), felled])
	var seeds := get_nodes_in_group("physical_items").filter(func(n): return n.item_id == "perfect_seed")
	check(seeds.size() >= 12 and seeds.size() <= 42, "Natural trees independently drop single physical seeds (%d / %d)" % [seeds.size(), felled])
	inv.add_item("perfect_branch", 1)
	inv.add_item("mat_fiber", 1)
	var recipe := ItemDatabase.get_recipe("craft_simple_wand")
	var craft := game.crafting_ui
	craft._selected_recipe = recipe
	craft._on_start_forging()
	craft._release_strike()
	check(inv.get_item_count("perfect_branch") == 0 and inv.get_item_count("mat_fiber") == 0 and inv.get_item_count("simple_wand") == 1, "One branch and one fiber produce a wand through forging")
	var grass_colors := {}
	var biomes := {}
	var gen := game.world_controller._generator
	for z in range(-140, 140, 5):
		for x in range(-140, 140, 5):
			var point := Vector3(x, 0, z)
			if gen.get_turf_at(point) == TurfMap.TurfType.GRASS and gen.water_depth(x,z) == 0:
				grass_colors[game.world_controller.get_map_color_at(point)] = true
				biomes[gen.sample_biome(x,z)] = true
	check(biomes.size() >= 3 and grass_colors.size() == 1, "All sampled grass habitats share one map colour")
	game.free()
	quit(int(failed > 0))
