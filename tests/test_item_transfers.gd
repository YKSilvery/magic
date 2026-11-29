extends SceneTree

const Mix = preload("res://scripts/data/mixture.gd")
var failures := 0
var inv := Inventory.new()
var stats := SlimeStats.new()
var base := PersistentBase.new()
var brew := BrewingMinigame.new()

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, description: String) -> void:
	print("PASS " if ok else "FAIL ", description)
	failures += int(not ok)

func run() -> void:
	root.add_child(base)
	root.add_child(brew)
	inv.setup(stats)
	brew.setup(inv, base)
	_check_sip_and_pour()
	_check_grinding_and_storage()
	_check_refinement()
	_check_instances()
	_check_consume_signals()
	brew.free()
	base.free()
	inv.free()
	stats.free()
	quit(1 if failures else 0)

func carrier(id: String, parts: Dictionary) -> ItemInstance:
	var vessel := ItemInstance.new(id, 1, 100.0, parts)
	check(inv.add_instance(vessel), "Receive " + id)
	return vessel

func _check_sip_and_pour() -> void:
	var bowl := carrier("wood_bowl", {"potion_jump": 1.0, "gel_paste": 3.0})
	var vial := carrier("glass_vial", {"gel_paste": 2.5})
	inv.equip_to_main_hand_from_stack(inv.stacks.find(vial))
	brew.open_portable_panel(bowl)
	check(brew._container_refs.has(vial) and not brew._container_refs.has(bowl), "A hand-held bottle is a valid portable recipient")
	brew._container_opt.select(brew._container_refs.find(vial))
	brew._on_store_into_container()
	check(brew._pour_dialog.visible and bowl.get_contents_total_units() == 4.0, "Choosing a bottle leaves both vessels intact")
	brew._pour_dialog._amount.text = "0.6"
	brew._pour_dialog.confirmed.emit()
	check(bowl.get_contents_total_units() == 4.0, "An oversized amount cannot submit the pour")
	brew._pour_dialog.canceled.emit()
	brew._pour_dialog.hide()
	check(bowl.get_contents_total_units() == 4.0, "Cancel preserves the whole mixture")
	brew._on_store_into_container()
	brew._pour_dialog._amount.text = "0.2"
	brew._pour_dialog.confirmed.emit()
	check(is_equal_approx(vial.get_contents_total_units(), 2.7) and is_equal_approx(vial.contents.potion_jump, 0.05), "Bottling accepts a fractional dose from a mixed bowl")
	brew._on_store_into_container()
	brew._pour_dialog._finish(brew._pour_dialog._limit)
	check(is_equal_approx(float(vial.contents.potion_jump), 0.125) and is_equal_approx(float(vial.contents.gel_paste), 2.875), "Almost-full bottle receives proportional sample")
	check(is_equal_approx(bowl.get_contents_total_units(), 3.5) and is_equal_approx(float(bowl.contents.potion_jump), 0.875), "Unaccepted mixture stays in the same bowl")
	var snapshot := bowl.contents.duplicate()
	brew._on_store_into_container()
	check(bowl.contents == snapshot and vial.get_contents_total_units() == 3.0, "Retry against a full bottle is inert")
	inv.unequip_main_hand()
	stats.mass = 60.0
	var result := inv.use_item_at(inv.stacks.find(vial))
	check(result.ok and is_equal_approx(float(result.effects.heal_fraction), 11.5), "Sip restores the actual gel dose")
	check(is_equal_approx(float(result.effects.agility), GameConfig.JUMP_POTION_AGILITY_STRENGTH * 0.125 / 3.0), "Diluted agility uses its actual dose with no minimum floor")
	check(is_equal_approx(vial.get_contents_total_units(), 2.0), "One sip consumes exactly one unit")
	bowl.contents.assign({"fuel": 0.001, "gel_paste": 0.2})
	snapshot = bowl.contents.duplicate()
	check(not inv.use_item_at(inv.stacks.find(bowl)).ok and snapshot == bowl.contents, "Contaminated drink stays intact")
	check(inv.consume_fuel_units(1.0) == 0.0 and snapshot == bowl.contents, "Core transfer cannot filter a mixed solution")
	brew.close_panel()

func _check_grinding_and_storage() -> void:
	inv.reset()
	var stone := carrier("stone_mortar", {"gel_paste": 7.75})
	var other := carrier("stone_mortar", {})
	inv.add_item("mat_gel", 1)
	brew.open_portable_panel(stone)
	brew._selected_recipe = ItemDatabase.get_recipe("mortar_gel")
	brew._on_start_grinding()
	brew._advance_grinding(1000.0, true)
	check(is_equal_approx(stone.get_contents_total_units(), 8.0) and is_equal_approx(brew._progress, 25.0), "Grinding stops at the accepted fraction of a batch")
	var left := float(brew._active_inputs[0].durability)
	brew._advance_grinding(1000.0, true)
	check(is_equal_approx(left, 75.0) and is_equal_approx(brew._active_inputs[0].durability, left), "Full processing bowl consumes no further reagents")
	brew.close_panel()
	brew.open_portable_panel(other)
	check(brew._get_active_bowl_contents().is_empty() and stone.get_contents_total_units() == 8.0, "A second mortar cannot access the first mortar's product")
	var old := {"gel_paste": 2.0, "potion_jump": 1.0}
	var a := carrier("wood_bowl", old)
	var b := carrier("glass_vial", {})
	var moved := inv.transfer_contents(a, b, 0.75)
	check(is_equal_approx(Mix.total(moved), 0.75) and is_equal_approx(float(b.contents.potion_jump), 0.25), "Inventory portion transfer keeps the mixture ratio")
	inv.transfer_contents(b, a, INF)
	check(a.contents == old and b.contents.is_empty(), "Reverse pour returns every component to its owner")
	brew.close_panel()

func _check_refinement() -> void:
	inv.reset()
	var source := carrier("wood_bowl", {"gel_paste": 2.0, "potion_jump": 1.0})
	var recipe := ItemDatabase.get_recipe("alchemy_heal_potion")
	brew.open_station_panel()
	brew._station_bowl_contents.assign({"gel_paste": 7.0})
	var fuel := base.core_fuel_units
	brew._on_alchemy_refine(recipe)
	check(base.core_fuel_units == fuel and source.get_contents_total_units() == 3.0 and brew._get_bowl_total_units() == 7.0, "Refining preflights capacity for product and companion solutes")
	brew._on_empty_bowl()
	brew._on_alchemy_refine(recipe)
	check(source.contents.is_empty() and brew._station_bowl_contents == {"potion_jump": 1.0, "potion_heal": 1.0}, "Refining transfers co-solutes and converts exactly two gel units")
	check(is_equal_approx(fuel - base.core_fuel_units, GameConfig.ALCHEMY_FUEL_COST), "Fuel charged once on successful refinement")
	inv.equip_to_main_hand_from_stack(inv.stacks.find(source))
	brew._refresh_ui()
	check(brew._container_refs.has(source), "Station can bottle into the main hand")
	brew._container_opt.select(brew._container_refs.find(source))
	brew._on_store_into_container()
	brew._pour_dialog._amount.text = "0.125"
	brew._pour_dialog.confirmed.emit()
	check(source.contents == {"potion_jump": 0.0625, "potion_heal": 0.0625}
			and is_equal_approx(brew._get_bowl_total_units(), 1.875), "Station dispensing meters a mixed fractional dose")
	brew.close_panel()

func _check_instances() -> void:
	inv.reset()
	check(brew._station_bowl_contents.is_empty(), "A new run clears the previous station batch")
	var wet := {"wet": {"strength": 1.0, "remaining": 3.0}}
	var inst := ItemInstance.new("mat_gel", 2, 81.0, {}, wet)
	inv.add_instance(inst)
	inv.add_item("mat_gel", 1, 81.0)
	check(inv.stacks.size() == 2 and inst.count == 2, "Fresh drops cannot merge into a state-bearing stack")
	inv.equip_to_main_hand_from_stack(inv.stacks.find(inst))
	var held := inv.main_hand_item
	check(held != inst and held.states == inst.states, "Equipped split preserves state independently")
	inv.advance_states(1.0)
	var physical := PhysicalItem.new()
	physical.setup_from_instance(inv.drop_main_hand())
	root.add_child(physical)
	check(physical.has_instance_data() and physical.is_in_group("timed_item_states"), "Dropped state-bearing item opts into simulation ticks")
	physical.advance_states(1.0)
	var copy := physical.to_item_instance()
	check(float(copy.states.wet.remaining) == 1.0 and float(inst.states.wet.remaining) == 2.0, "Physical, held and stacked items keep independent clocks")
	physical.advance_states(2.0)
	check(physical.states.is_empty() and not physical.is_in_group("timed_item_states"), "Expired ground state leaves tick group")
	physical.free()
	# This fixture opts in to a surface channel. Ordinary axes are uncoated.
	var axe_def := ItemDatabase.get_item("crude_axe")
	var original_channels := axe_def.channel_capacities.duplicate()
	axe_def.channel_capacities["coating"] = 1.0
	var coated := ItemInstance.new("crude_axe", 1, 74.0, {}, {"worn": {"strength": 0.4}}, {"coating": {"gel_paste": 0.125}})
	inv.add_instance(coated)
	var ground := PhysicalItem.new()
	ground.setup_from_instance(inv.remove_from_stack(inv.stacks.find(coated), 1))
	root.add_child(ground)
	var restored := ground.to_item_instance()
	check(ground.has_instance_data() and restored.get_channel_parts("coating") == {"gel_paste": 0.125}, "Physical storage keeps fractional surface substances")
	check(is_equal_approx(ground.get_total_mass(), restored.get_total_mass()) and restored.durability == 74.0, "Dropped coated item preserves payload mass and durability")
	restored.surface_channels.coating.clear()
	check(ground.surface_channels.coating.size() == 1, "Taking a ground snapshot cannot mutate its coating")
	ground.free()
	axe_def.channel_capacities.assign(original_channels)
	var full_bowl := carrier("wood_bowl", {"potion_heal": 0.125})
	var cost := [{"item_id": "wood_bowl", "count": 1}]
	check(not inv.consume_ingredients(cost) and inv.stacks.has(full_bowl) and full_bowl.contents.size() == 1, "Crafting cannot silently consume a loaded carrier")
	carrier("wood_bowl", {})
	check(inv.consume_ingredients(cost) and inv.stacks.has(full_bowl), "Crafting uses the empty carrier when available")


func _check_consume_signals() -> void:
	inv.reset()
	stats.mass = 75.0
	inv.add_item("mat_gel", 1)
	stats.mass_changed.connect(func(_new, _old):
		check(inv.get_item_count("mat_gel") == 0, "Heal listeners cannot consume the reserved solid a second time")
	, CONNECT_ONE_SHOT)
	var ate := inv.use_item_at(0)
	check(ate.ok and is_equal_approx(stats.mass, 79.0), "Consuming one fruit applies exactly one dose")
	stats.set_mass_direct(GameConfig.SLIME_INITIAL_MASS)
	inv.add_item("mat_gel", 1)
	check(inv.use_item_at(0).ok and inv.get_item_count("mat_gel") == 0 and is_equal_approx(stats.mass, 104.0), "Eating at starting mass spends one fruit and grows the Slime")
