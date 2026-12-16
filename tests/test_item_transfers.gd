extends SceneTree

const Mix = preload("res://scripts/data/mixture.gd")
class SimulatedReplicaBrewing extends BrewingMinigame:
	func _is_station_replica() -> bool:
		return is_instance_valid(_shared_station)

class StationUpdateRecorder extends Node:
	var messages: Array = []
	var refinement := Callable()
	var refinement_calls := 0

	func refine_at_station(_station: PhysicalItem, _previous: Dictionary, _contents: Dictionary, callback: Callable) -> void:
		refinement = callback
		refinement_calls += 1

	func update_brewing_station(_station: PhysicalItem, contents: Dictionary, wear: float, transaction: int = 0) -> void:
		messages.append([contents.duplicate(true), wear, transaction])

	func close_brewing_station(_station: PhysicalItem) -> void:
		messages.append("released")

var failures := 0
var inv := Inventory.new()
var stats := SlimeStats.new()
var base := PersistentBase.new()
var brew := BrewingMinigame.new()
var brewing_station := PhysicalItem.new()

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, description: String) -> void:
	print("PASS " if ok else "FAIL ", description)
	failures += int(not ok)

func run() -> void:
	root.add_child(base)
	root.add_child(brew)
	root.add_child(brewing_station)
	brewing_station.setup_raw("alchemy_workbench", 1)
	inv.setup(stats)
	brew.setup(inv, base)
	_check_sip_and_pour()
	_check_grinding_and_storage()
	_check_refinement()
	_check_glycerin_refinement()
	_check_final_refinement()
	_check_replica_refinement()
	_check_batched_station_updates()
	_check_instances()
	_check_consume_signals()
	brew.free()
	brewing_station.free()
	base.free()
	inv.free()
	stats.free()
	quit(1 if failures else 0)

func _check_batched_station_updates() -> void:
	var replica := SimulatedReplicaBrewing.new()
	var recorder := StationUpdateRecorder.new()
	root.add_child(replica)
	root.add_child(recorder)
	replica.setup(inv, base)
	replica._shared_station = recorder
	replica._activate_station(brewing_station, {}, 100.0, 0.0)
	brewing_station.durability = 100.0
	brewing_station.brewing_wear_applied = 0.0
	replica._station_bowl_contents = {"gel_paste": 0.5}
	replica._update_station(1.0, true)
	replica._station_bowl_contents["gel_paste"] = 1.0
	replica._update_station(1.0, true)
	check(recorder.messages.is_empty() and replica._station_durability == 98.0, "Replica predicts accumulated wear without sending every grinding step")
	replica._process(BrewingMinigame.STATION_SYNC_INTERVAL)
	check(recorder.messages == [[{"gel_paste": 1.0}, 2.0, 0]], "Intervals submit one combined grinding snapshot")
	brewing_station.durability = 93.0
	brewing_station.brewing_wear_applied = 2.0
	replica._sync_station_durability()
	check(replica._station_durability == 93.0, "Replica adds environmental wear without charging again for acknowledged grinding")
	replica._station_bowl_contents["gel_paste"] = 1.25
	replica._update_station(0.5, true)
	replica.close_panel()
	check(recorder.messages.slice(1) == [[{"gel_paste": 1.25}, 0.5, 0], "released"], "Closing flushes remaining contents and wear before releasing the station")
	inv.reset()
	replica._shared_station = recorder
	replica._activate_station(brewing_station, {"gel_paste": 1.0}, 93.0, 2.0)
	var target := carrier("glass_vial", {})
	replica._station_bowl_contents["gel_paste"] = 1.5
	replica._update_station(1.0, true)
	replica._store_portion(target, 0.5)
	check(recorder.messages.back() == [{"gel_paste": 1.0}, 1.0, 0]
			and target.contents == {"gel_paste": 0.5},
			"Pour immediately commits the post-pour contents and pending wear once")
	replica.close_panel()
	replica.free()
	recorder.free()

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
	brew._pour_dialog._charge.value = 0.6
	check(brew._pour_dialog._charge.value == 0.5, "The slider clamps selection to remaining bottle capacity")
	brew._pour_dialog.canceled.emit()
	brew._pour_dialog.hide()
	check(bowl.get_contents_total_units() == 4.0, "Cancel preserves the whole mixture")
	brew._on_store_into_container()
	brew._pour_dialog._charge.value = 0.2
	brew._pour_dialog.confirmed.emit()
	check(is_equal_approx(vial.get_contents_total_units(), 2.7) and is_equal_approx(vial.refinement_units("potion_jump"), 0.05), "Bottling accepts a fractional dose from a mixed bowl")
	brew._on_store_into_container()
	brew._pour_dialog._finish(brew._pour_dialog._limit)
	check(is_equal_approx(vial.refinement_units("potion_jump"), 0.125) and is_equal_approx(vial.refinement_units("gel_paste"), 2.875), "Almost-full bottle receives proportional sample")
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
	check(inv.consume_fuel_units(1.0) == 0.0 and snapshot == bowl.contents, "Core transfer cannot filter a mixed solution")
	check(inv.use_item_at(inv.stacks.find(bowl)).ok and bowl.contents.is_empty(), "Fuel blend is drinkable")
	bowl.add_mixture({"fuel": 1.0})
	var sip := inv.use_item_at(inv.stacks.find(bowl))
	check(sip.ok and is_equal_approx(stats.effects.get_strength("flammable"), 1.0), "Drinking pure fuel applies flammability")
	var alternate := carrier("glass_vial", {"water": 0.5, "gel_paste": 1.5})
	alternate.states[ItemInstance.DISTILLED_EFFECTS_STATE] = {"flammable": 0.5}
	check(inv.get_total_fuel_units() == 0.0, "Diluted flammability rejected")
	alternate.distill_evaporate(1.0)
	var restored := SaveManager.deserialize_item_instance(SaveManager.serialize_item_instance(alternate))
	check(restored.is_warp_fuel() and not restored.contents.has("water") and not restored.contents.has("gel_paste"), "Concentrated solution survives save without ingredient IDs")
	check(is_equal_approx(inv.consume_fuel_units(0.25), 0.25) and is_equal_approx(inv.get_total_fuel_units(), 0.75), "Core accepts the actual volume of property-equivalent fuel")
	alternate.states[ItemInstance.DISTILLED_EFFECTS_STATE] = {"flammable": 1.0, "wet": 1e-9}
	check(inv.consume_fuel_units(1.0) == 0.0, "Even a trace of a second property blocks injection")
	brew.close_panel()

func _check_grinding_and_storage() -> void:
	check(ItemDatabase.get_item("reinforced_bowl") == null, "reinforced_bowl item is removed")
	check(ItemDatabase.get_recipe("craft_reinforced_bowl").is_empty(), "craft_reinforced_bowl recipe is removed")
	check(SaveManager.deserialize_item_instance({"item_id": "reinforced_bowl", "count": 1}) == null, "Legacy reinforced_bowl save entry deserializes safely to null")
	var stone_def := ItemDatabase.get_item("stone_mortar")
	check(stone_def != null and stone_def.is_container and stone_def.is_consumable and stone_def.is_mortar_tool
			and is_equal_approx(stone_def.mortar_efficiency, 0.68) and is_equal_approx(stone_def.container_capacity, 5.0),
			"stone_mortar has tuned 0.68 efficiency, 5.0 capacity, and container/consumable flags")

	inv.reset()
	var stone := carrier("stone_mortar", {"gel_paste": 4.75})
	var other := carrier("stone_mortar", {})
	inv.add_item("mat_gel", 1)
	brew.open_portable_panel(stone)
	brew._selected_recipe = ItemDatabase.get_recipe("mortar_gel")
	brew._on_start_grinding()
	brew._advance_grinding(1000.0, true)
	check(is_equal_approx(stone.get_contents_total_units(), 5.0) and is_equal_approx(brew._progress, 25.0), "Grinding stops at the accepted fraction of a batch")
	var left := float(brew._active_inputs[0].durability)
	brew._advance_grinding(1000.0, true)
	check(is_equal_approx(left, 75.0) and is_equal_approx(brew._active_inputs[0].durability, left), "Full processing bowl consumes no further reagents")
	brew.close_panel()
	brew.open_portable_panel(other)
	check(brew._get_active_bowl_contents().is_empty() and stone.get_contents_total_units() == 5.0, "A second mortar cannot access the first mortar's product")
	brew.close_panel()

	# Verify stone_mortar displays liquid in inventory slots/tooltips and supports drink/pour/empty from inventory.
	var GridWidget := preload("res://scripts/ui/inventory_grid_widget.gd")
	var slot_probe := Control.new()
	GridWidget.populate_item_slot_contents(slot_probe, GridWidget.build_item_info_for_instance(stone, inv.stacks.find(stone)), 54)
	var has_liquid_bar := false
	for child in slot_probe.get_children():
		if child is ColorRect and child.get_child_count() > 0:
			has_liquid_bar = true
			break
	slot_probe.free()
	check(has_liquid_bar and GridWidget.is_liquid_drag_source(stone), "stone_mortar displays liquid fill bar and is a liquid drag source")
	check(stone.get_inspection_contents().contains("5 / 5") and not stone.get_inspection_drink(1.0).is_empty(), "stone_mortar reports liquid contents and drink inspection")
	stats.mass = 60.0
	var drink_res := inv.use_item_at(inv.stacks.find(stone))
	check(drink_res.ok and is_equal_approx(stone.get_contents_total_units(), 4.0), "stone_mortar liquid can be consumed from inventory")
	var poured := inv.transfer_contents(stone, other, 1.5)
	check(is_equal_approx(Mix.total(poured), 1.5) and is_equal_approx(other.get_contents_total_units(), 1.5) and is_equal_approx(stone.get_contents_total_units(), 2.5), "stone_mortar liquid can be poured into another container from inventory")
	check(inv.empty_container_at(inv.stacks.find(other)) and other.contents.is_empty(), "stone_mortar can be emptied from inventory")

	var old := {"gel_paste": 2.0, "potion_jump": 1.0}
	var a := carrier("wood_bowl", old)
	var b := carrier("glass_vial", {})
	var moved := inv.transfer_contents(a, b, 0.75)
	check(is_equal_approx(Mix.total(moved), 0.75) and is_equal_approx(b.refinement_units("potion_jump"), 0.25), "Inventory portion transfer keeps the mixture ratio")
	inv.transfer_contents(b, a, INF)
	check(is_equal_approx(a.refinement_units("potion_jump"), 1.0) and is_equal_approx(a.refinement_units("gel_paste"), 2.0) and b.contents.is_empty(), "Reverse pour restores both doses")

func _check_refinement() -> void:
	inv.reset()
	var source := carrier("wood_bowl", {"gel_paste": 2.0, "potion_jump": 1.0})
	var recipe := ItemDatabase.get_recipe("alchemy_heal_potion")
	brew.open_station_panel(brewing_station)
	brew._station_bowl_contents.assign({"gel_paste": 7.0})
	base.core_fuel_units = 0.0
	var fuel := base.core_fuel_units
	inv.add_item("mat_bubble_fruit", 1)
	brew._on_alchemy_refine(recipe)
	check(base.core_fuel_units == fuel and source.get_contents_total_units() == 3.0 and inv.get_item_count("mat_bubble_fruit") == 1 and brew._get_bowl_total_units() == 7.0, "Refining preflights capacity for product and companion solutes")
	brew._on_empty_bowl()
	brew._on_alchemy_refine(recipe)
	check(source.contents.is_empty() and brew._station_bowl_contents == {"potion_jump": 1.0, "potion_heal": 1.0}, "Refining transfers co-solutes and converts exactly two gel units")
	check(fuel == base.core_fuel_units and inv.get_item_count("mat_bubble_fruit") == 0 and brewing_station.durability == 90.0, "Refinement consumes one bubble fruit and ten station durability without core fuel")
	inv.equip_to_main_hand_from_stack(inv.stacks.find(source))
	brew._refresh_ui()
	check(brew._container_refs.has(source), "Station can bottle into the main hand")
	brew._container_opt.select(brew._container_refs.find(source))
	brew._on_store_into_container()
	brew._pour_dialog._charge.value = 0.125
	brew._pour_dialog.confirmed.emit()
	check(source.contents == {"potion_jump": 0.0625, "potion_heal": 0.0625}
			and is_equal_approx(brew._get_bowl_total_units(), 1.875), "Station dispensing meters a mixed fractional dose")
	brew.close_panel()

func _check_glycerin_refinement() -> void:
	inv.reset()
	var source := carrier("wood_bowl", {"fuel": 1.0, "bubble_water": 0.5})
	brew.open_station_panel(brewing_station)
	brew._on_empty_bowl()
	var recipe := ItemDatabase.get_recipe("alchemy_magic_glycerin")
	var core_fuel := base.core_fuel_units
	var durability := brewing_station.durability
	brew._on_alchemy_refine(recipe)
	check(source.get_contents_total_units() == 1.5 and brew._station_bowl_contents.is_empty(), "Glycerin requires a solid ingredient before drawing liquid")
	inv.add_item("mat_fiber", 1)
	brew._on_alchemy_refine(recipe)
	check(source.contents.is_empty() and inv.get_item_count("mat_fiber") == 0 and base.core_fuel_units == core_fuel
			and brewing_station.durability == durability - 10.0
			and brew._station_bowl_contents == {"magic_glycerin": 1.0, "bubble_water": 0.5},
			"Glycerin converts one fuel unit plus fiber and preserves co-solutes")
	brew._on_empty_bowl()
	brew.close_panel()

func _check_final_refinement() -> void:
	inv.reset()
	var station := PhysicalItem.new()
	root.add_child(station)
	station.setup_raw("alchemy_workbench", 1)
	brew.open_station_panel(station)
	var recipe := ItemDatabase.get_recipe("alchemy_heal_potion")
	var source := carrier("wood_bowl", {})
	inv.add_item("mat_bubble_fruit", 10)
	for n in 10:
		source.contents = {"gel_paste": 2.0}
		brew._on_alchemy_refine(recipe)
		check(station.durability == 100.0 - 10.0 * (n + 1), "Refinement batch %d consumes ten durability" % (n + 1))
		if n < 9:
			brew._on_empty_bowl()
	var recovered := 0.0
	for body in root.get_children():
		if body is PhysicalItem and body.item_id == "wood_bowl":
			recovered += float(body.contents.get("potion_heal", 0.0))
			body.free()
	check(station.is_queued_for_deletion() and recovered == 1.0 and source.contents.is_empty()
			and inv.get_item_count("mat_bubble_fruit") == 0, "The tenth batch breaks the station and drops its product in a recoverable bowl")
	station.free()

func _check_replica_refinement() -> void:
	inv.reset()
	var replica := SimulatedReplicaBrewing.new()
	var recorder := StationUpdateRecorder.new()
	root.add_child(replica)
	root.add_child(recorder)
	replica.setup(inv, base)
	replica._shared_station = recorder
	brewing_station.durability = 100.0
	replica._activate_station(brewing_station, {}, 100.0, brewing_station.brewing_wear_applied)
	var recipe := ItemDatabase.get_recipe("alchemy_heal_potion")
	var source := carrier("wood_bowl", {"gel_paste": 4.0})
	inv.add_item("mat_bubble_fruit", 2)
	replica._on_alchemy_refine(recipe)
	replica._on_alchemy_refine(recipe)
	check(recorder.refinement_calls == 1 and replica._station_bowl_contents.is_empty() and inv.get_item_count("mat_bubble_fruit") == 1, "A pending replica batch reserves ingredients once and waits for the host")
	recorder.refinement.call(false)
	check(source.contents == {"gel_paste": 4.0} and inv.get_item_count("mat_bubble_fruit") == 2 and replica._station_durability == 100.0, "A rejected replica batch restores the liquid and fruit without wear")
	replica._on_alchemy_refine(recipe)
	recorder.refinement.call(true)
	check(source.contents == {"gel_paste": 2.0} and inv.get_item_count("mat_bubble_fruit") == 1
			and replica._station_bowl_contents == {"potion_heal": 1.0} and replica._station_durability == 90.0,
			"An acknowledged replica batch commits once")
	replica.close_panel()
	replica.free()
	recorder.free()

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
	stats.reset()
	stats.mass = 75.0
	inv.add_item("mat_gel", 1)
	stats.buffs_changed.connect(func():
		check(inv.get_item_count("mat_gel") == 0, "Heal listeners cannot consume the reserved solid a second time")
	, CONNECT_ONE_SHOT)
	var ate := inv.use_item_at(0)
	check(ate.ok and is_equal_approx(stats.mass, 75.0) and is_equal_approx(ate.amount, 4.0), "Consuming one fruit queues exactly one dose")
	stats.tick(2.1)
	check(is_equal_approx(stats.mass, 79.0), "The whole fruit dose is delivered")
	stats.set_mass_direct(GameConfig.SLIME_INITIAL_MASS)
	inv.add_item("mat_gel", 1)
	check(inv.use_item_at(0).ok and inv.get_item_count("mat_gel") == 0, "Eating at starting mass spends one fruit")
	stats.tick(2.1)
	check(is_equal_approx(stats.mass, 104.0), "The recovery buff grows the Slime above starting mass")
