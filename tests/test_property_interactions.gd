# End-to-end checks for the property paths used by drinking, contact and crafting.
extends SceneTree

const Resolver = preload("res://scripts/interaction/interaction_resolver.gd")

class TestCarrier extends ItemInstance:
	var definition := ItemDefinition.new()

	func get_def() -> ItemDefinition:
		return definition

class TestTarget extends RefCounted:
	var responses := {"cut": 0.5, "heal": 1.0, "heal_fraction": 1.0, "agility": 1.0}
	var hits := 0
	var last_context := {}

	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return responses

	func apply_interaction(properties: Dictionary, context: Dictionary) -> Dictionary:
		hits += 1
		last_context = context
		return properties

var passed := 0
var failed := 0

func check(value: bool, message: String) -> void:
	if value:
		passed += 1
	else:
		failed += 1
		push_error(message)

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	test_carried_contact()
	test_drinking()
	test_environment_damage()
	test_fixed_damage_response()
	test_pour_menu_and_reaction_knowledge()
	test_recipes()
	await process_frame
	await process_frame
	print("Property integration: %d passed, %d failed" % [passed, failed])
	quit(1 if failed else 0)

func test_carried_contact() -> void:
	var tool := TestCarrier.new()
	tool.definition.actions = {"cut": 20.0}
	tool.definition.channel_capacities = {"coating": 1.0}
	tool.states = {"sharpened": {"strength": 0.5, "remaining": 2.0, "action_multipliers": {"cut": 2.0}}}
	tool.add_mixture({"gel_paste": 0.5, "potion_jump": 0.5}, "coating")
	var target := TestTarget.new()
	var hit: Dictionary = Resolver.use_item(target, tool, 0.2)
	check(target.hits == 1 and is_equal_approx(hit.cut, 15.0), "Apply state and target multiplier once at contact")
	check(is_equal_approx(hit.heal_fraction, 0.012) and is_equal_approx(hit.agility, 0.05), "One contact combines mechanical action with proportional dose")
	check(is_equal_approx(tool.get_channel_parts("coating").gel_paste, 0.4) and tool.contents.is_empty(), "Contact debits only the selected channel")
	target.responses = {"heal": 0.0}
	check(Resolver.use_item(target, tool, 1.0) == null and target.hits == 1, "Immune contact does not execute or consume")
	var stats := SlimeStats.new()
	stats.mass = 50.0
	tool.advance_states(2.0)
	check(is_equal_approx(Resolver.item_actions(tool).cut, 20.0), "Expiring a tool state restores its base action")
	Resolver.use_item(stats, tool, 2.0)
	check(is_equal_approx(stats.mass, 50.0) and is_equal_approx(stats.effects.get_strength(SlimeStats.StatusEffects.RECOVERY), 0.048) and is_equal_approx(stats.effects.get_seconds_remaining("agility"), 60.0), "Living targets accept the remaining carried dose")
	check(tool.get_channel_parts("coating").is_empty() and Resolver.use_item(stats, tool, 1.0) == null, "Empty coating cannot be spent again")
	check(ItemInstance.new("crude_axe").get_channel_capacity("coating") == 0.0, "Production axe has no coating store")
	stats.free()

func test_drinking() -> void:
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	stats.mass = 50.0
	var vial := ItemInstance.new("glass_vial", 1, 100.0, {"gel_paste": 1.5, "potion_jump": 0.5})
	inv.add_instance(vial)
	var first := inv.use_item_at(0)
	check(first.ok and is_equal_approx(stats.mass, 50.0) and is_equal_approx(first.healed, 9.0) and is_equal_approx(vial.contents.gel_paste, 0.75), "Inventory sip uses three parts gel to one part jump")
	check(is_equal_approx(stats.effects.get_seconds_remaining("agility"), 37.5) and is_equal_approx(stats.effects.get_jump_horizontal_multiplier(), 1.1625) and is_equal_approx(stats.effects.get_jump_vertical_multiplier(), 1.08125), "Quarter dose uses the mobility curve and linear duration")
	inv.use_item_at(0)
	check(is_equal_approx(stats.effects.get_strength(SlimeStats.StatusEffects.RECOVERY), 0.18) and vial.contents.is_empty(), "Second sip consumes complementary quantities")
	check(is_equal_approx(stats.effects.get_strength("agility"), 0.25), "Two sips add to the same agility status")
	stats.tick(37.5)
	check(is_equal_approx(stats.effects.get_strength("agility"), 0.125), "Agility loses one eighth of full strength over 37.5 seconds")
	stats.tick(37.5)
	vial.add_mixture({"potion_jump": 0.00001})
	inv.use_item_at(0)
	check(absf(stats.effects.get_strength("agility") - 0.000005) < 1e-10 and absf(stats.effects.get_seconds_remaining("agility") - 0.0015) < 1e-10, "Trace dose has no minimum potency or duration")
	stats.tick(0.002)
	check(is_zero_approx(stats.effects.get_strength("agility")), "Trace dose expires on simulation time")
	for id in ["mat_gel", "gel_paste", "potion_heal", "mat_moss", "potion_jump"]:
		var def := ItemDatabase.get_item(id)
		stats.mass = 40.0
		if def.requires_container:
			inv.add_instance(ItemInstance.new("glass_vial", 1, 100.0, {id: 1.0}))
		else:
			inv.add_item(id, 1)
		var result := inv.use_item_at(inv.stacks.size() - 1)
		if def.heal_mass_kg > 0.0:
			stats.tick(20.0)
		check(result.ok and (is_equal_approx(stats.mass, 40.0 + def.heal_mass_kg) if def.heal_mass_kg > 0.0 else stats.effects.get_strength("agility") > 0.0), "Full-strength dose through the supported use path: " + id)
	Resolver.consume_sample(stats, {"potion_jump": 1.0})
	var capped := Resolver.consume_sample(stats, {"potion_jump": 0.1})
	check(is_zero_approx(capped.agility) and is_equal_approx(stats.effects.get_strength("agility"), 1.0), "A capped dose cannot exceed full agility")
	for item_id in ["mat_gel", "gel_paste", "potion_heal"]:
		var def := ItemDatabase.get_item(item_id)
		check(is_equal_approx(def.heal_mass_kg, def.effects.heal_fraction * GameConfig.SLIME_INITIAL_MASS), "Legacy heal_mass_kg matches the standard recovery of " + item_id)
	stats.mass = 1.0
	var recovered := Resolver.consume_sample(stats, {"mat_gel": 0.5})
	stats.tick(1.1)
	check(is_equal_approx(recovered.heal_fraction, 2.0) and is_equal_approx(stats.mass, 3.0), "Low-mass Slime still heals from its fixed standard baseline")
	stats.mass = 80.0
	var bubble := ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 0.5})
	check(inv.add_instance(bubble), "A filled bubble-water vial fits in the backpack")
	var preview := bubble.get_inspection_drink(ItemInstance.BACKPACK_DRINK_UNITS)
	check(preview.contains("5.0 点伤害") and preview.contains("50.0% 潮湿"), "Bubble water preview shows the actual half-dose")
	var bubble_result := inv.use_item_at(inv.stacks.size() - 1)
	check(bubble_result.ok and bubble.contents.is_empty() and is_equal_approx(stats.mass, 75.0), "Drinking a half-dose applies 5 fixed damage points")
	check(String(bubble_result.get("message", "")).contains("5.00 kg") and String(bubble_result.get("message", "")).contains("潮湿 +50.0%"), "Drink feedback reports applied damage and wetness")
	inv.free()
	stats.free()

func test_fixed_damage_response() -> void:
	var target := TestTarget.new()
	target.responses = {Resolver.DAMAGE_STRENGTH: {"minimum": 0.06, "multiplier": 0.5}}
	var applied := Resolver.apply_damage_points(target, 10.0, {"source": "测试撞击", "direct": false})
	check(is_equal_approx(Resolver.damage_points(applied.damage_strength), 5.0) and target.last_context.source == "测试撞击" and target.last_context.direct == false, "Fixed damage passes source and directness through a target multiplier")
	check(Resolver.apply_damage_points(target, 5.0).is_empty(), "Target threshold can reject a weak damaging contact")
	var neg: Dictionary = Resolver.resolve(target, {"heal_fraction": -0.1})
	check(is_equal_approx(Resolver.restoration_amount("heal_fraction", neg.heal_fraction, 74.0), -5.0), "Negative restoration uses the fixed damage response and multiplier")
	target.responses = {"heal": 1.0, "heal_fraction": 1.0}
	check(Resolver.apply_damage_points(target, 120.0).is_empty() and Resolver.resolve(target, {"heal": -9.0}) == null, "Damage immunity applies to large damage and negative restoration")
	check(Resolver.damage_points(-1.0) == 0.0 and Resolver.damage_points(1.6) == 160.0, "Damage strength has a zero floor and no 100% ceiling")

func test_environment_damage() -> void:
	var stats := SlimeStats.new()
	var player := PlayerController.new()
	player.slime_stats = stats
	var zone := HazardZone.new()
	zone._player_inside = player
	var hits := []
	stats.direct_damage_taken.connect(func(amount: float, source: String): hits.append([amount, source]))
	var start := stats.mass
	zone._apply_hit()
	check(is_equal_approx(stats.mass, start - zone.damage_amount) and hits == [[zone.damage_amount, zone.zone_name]], "Environmental damage retains source, amount and interruption signal")
	stats.set_mass_direct(0.0)
	zone._apply_hit()
	check(hits.size() == 1, "An inactive living target rejects further environmental hits")
	zone.free()
	player.free()
	stats.free()

func test_pour_menu_and_reaction_knowledge() -> void:
	RecipeUnlockManager.reset_defaults()
	RecipeUnlockManager.lock_recipe("mortar_potion_jump")
	var stats := SlimeStats.new()
	stats.mass = 40.0
	var inv := Inventory.new()
	inv.setup(stats)
	var bowl := ItemInstance.new("wood_bowl", 1, 100.0, {"potion_jump": 1.0, "gel_paste": 1.0})
	var vial := ItemInstance.new("glass_vial")
	inv.add_instance(bowl)
	inv.add_instance(vial)
	var panel := InventoryUI.new()
	root.add_child(panel)
	panel.setup(stats, inv, null)
	panel.open_panel()
	inv.equip_to_main_hand_from_stack(inv.stacks.find(vial))
	panel._rebuild_action_buttons({"stack_index": 0})
	var menu: MenuButton
	for button in panel._actions_box.get_children():
		if button is MenuButton and not button.is_queued_for_deletion():
			menu = button
	if menu != null:
		check(menu.get_popup().get_item_text(0).contains("主手"), "The backpack offers the equipped bottle as a pour target")
		menu.get_popup().id_pressed.emit(0)
		check(panel._pour_dialog.visible and vial.contents.is_empty(), "Choosing a target waits for the requested dose")
		panel._pour_dialog._charge.value = 0.25
		panel._pour_dialog.confirmed.emit()
		check(vial.contents == {"gel_paste": 0.125, "potion_jump": 0.125}, "The inventory can dispense a quarter-unit blend")
		inv.transfer_contents(bowl, vial, 0.75)
	check(menu != null and vial.contents == {"gel_paste": 0.5, "potion_jump": 0.5} and bowl.contents == vial.contents, "Two draws preserve the original proportions")
	var rules := ItemDatabase.get_mixture_rules()
	rules.append({"id": "test_exposure", "requires": {"potion_jump": 1.0, "gel_paste": 1.0},
		"multipliers": {"heal_fraction": 1.5}, "add_effects": {"impact": 4.0}})
	var sip := inv.use_main_hand_item()
	rules.pop_back()
	check(is_equal_approx(sip.effects.heal_fraction, 9.0) and is_equal_approx(sip.effects.impact, 2.0) and is_equal_approx(stats.mass, 38.0) and is_equal_approx(stats.effects.get_strength(SlimeStats.StatusEffects.RECOVERY), 0.09), "Registered mixture modifier and side effect both reach the living target")
	check(not RecipeUnlockManager.is_unlocked("mortar_potion_jump") and not RecipeUnlockManager.is_product_known("potion_jump"), "Pouring, chemistry and dosing do not teach the recipe")
	RecipeUnlockManager.enter_layer(1)
	check(RecipeUnlockManager.is_product_known("potion_jump") and bowl.contents.size() == 2, "Learning a recipe reveals the product without altering stored material")
	bowl.contents["fuel"] = 0.1
	panel._rebuild_action_buttons({"stack_index": inv.stacks.find(bowl)})
	check(panel._actions_box.get_children().any(func(b):
		return b is Button and b.disabled and b.tooltip_text.contains("跃迁燃料")), "Fuel mixtures disable Drink and explain the reason")
	panel.free()
	inv.free()
	stats.free()

func test_recipes() -> void:
	var expected := ["thorn_seed", "alchemy_workbench", "ancient_wand", "magic_glycerin", "mat_bubble_fruit", "bubble_water", "perfect_seed", "perfect_branch", "simple_wand", "advanced_platform", "cognition_crystal", "crude_hammer", "crude_pick", "mat_fiber", "mat_metal", "mat_parts", "recipe_scroll", "crude_axe", "fuel", "gel_paste", "glass_vial", "mat_crystal", "mat_gel", "mat_moss", "mat_pebble", "mat_resin", "mat_wood", "potion_heal", "potion_jump", "reinforced_bowl", "simple_workbench", "stone_mortar", "wood_bowl"]
	expected.sort()
	var ids := ItemDatabase.get_all_item_ids()
	ids.sort()
	check(Array(ids) == expected and ItemDatabase.get_mixture_rules().is_empty(), "The production catalog and natural reaction list have no test content")
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	var forge := CraftingMinigame.new()
	root.add_child(forge)
	var crafter := Node3D.new()
	root.add_child(crafter)
	var station := PhysicalItem.new()
	root.add_child(station)
	station.setup_raw("advanced_platform", 1)
	forge.setup(inv, crafter)
	var made := []
	forge.item_crafted.connect(func(id: String, count: int, durability: float): made.append([id, count, durability]))
	RecipeUnlockManager.unlock_all()
	check(ItemDatabase.get_craft_recipes().size() == 13 and ItemDatabase.get_mortar_recipes().size() == 4 and ItemDatabase.get_alchemy_recipes().size() == 2, "Thirteen craft, four mortar and two refinement recipes are registered")
	for recipe in ItemDatabase.get_craft_recipes():
		inv.reset()
		station.durability = 100.0
		for ingredient in recipe.inputs:
			inv.add_item(ingredient.item_id, ingredient.count)
		forge.open_panel()
		forge._selected_recipe = recipe
		forge._on_start_forging()
		var strike := InputEventMouseButton.new()
		strike.button_index = MOUSE_BUTTON_LEFT
		strike.pressed = true
		forge._on_stage_input(strike)
		forge._charge_val = forge._perfect_pos
		strike.pressed = false
		forge._on_stage_input(strike)
		check(made.size() == 1 and made[0] == [recipe.output_id, recipe.output_count, 100.0] and not inv.has_ingredients(recipe.inputs), "Forge input, ingredients and result: " + String(recipe.id))
		made.clear()
	var base := PersistentBase.new()
	var brew := BrewingMinigame.new()
	root.add_child(brew)
	brew.setup(inv, base)
	for recipe in ItemDatabase.get_mortar_recipes():
		inv.reset()
		var bowl := ItemInstance.new("wood_bowl")
		inv.add_instance(bowl)
		for ingredient in recipe.inputs:
			inv.add_item(ingredient.item_id, ingredient.count)
		brew.open_portable_panel(bowl)
		brew._selected_recipe = recipe
		brew._on_start_grinding()
		brew._advance_grinding((recipe.work_required + 1.0) / brew._get_active_efficiency(), true)
		check(is_equal_approx(bowl.contents.get(recipe.output_id, 0.0), recipe.output_units) and is_equal_approx(bowl.durability, 100.0 - recipe.bowl_wear) and not brew._is_grinding, "Portable mortar, yield and wear: " + String(recipe.id))
	inv.reset()
	var gel := ItemInstance.new("glass_vial", 1, 100.0, {"gel_paste": 2.0})
	inv.add_instance(gel)
	inv.add_item("mat_bubble_fruit", 1)
	var brewing_station := PhysicalItem.new()
	root.add_child(brewing_station)
	brewing_station.setup_raw("alchemy_workbench", 1)
	var interaction := InteractionController.new()
	interaction.open_brewing_requested.connect(brew.open_station_panel)
	interaction._pickup_physical_item(brewing_station)
	check(brew.visible and not brewing_station.is_claimed, "Interacting with the dropped bench opens brewing and leaves it in the world")
	interaction.free()
	var refine := ItemDatabase.get_alchemy_recipes()[0]
	base.core_fuel_units = 0.0
	brew._on_alchemy_refine(refine)
	check(gel.contents.is_empty() and base.core_fuel_units == 0.0 and inv.get_item_count("mat_bubble_fruit") == 0 and is_equal_approx(brew._get_active_bowl_contents().get(refine.output_id, 0.0), refine.output_units), "Refinery consumes gel and bubble fruit with normal yield")
	check(is_equal_approx(brewing_station.durability, 90.0) and brewing_station.contents == brew._get_active_bowl_contents(), "Refinement wears the physical station and leaves products on it")
	brewing_station.free()
	forge.free()
	station.free()
	crafter.free()
	brew.free()
	base.free()
	inv.free()
	stats.free()
	RecipeUnlockManager.reset_defaults()
