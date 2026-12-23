extends SceneTree

const DistillerUI := preload("res://scripts/ui/distiller_ui.gd")
const MeleeSweep := preload("res://scripts/interaction/melee_sweep.gd")
const ThrownVial := preload("res://scripts/world/thrown_vial.gd")
const WandBolt := preload("res://scripts/world/wand_bolt.gd")

var failures := 0
var checks := 0

func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		printerr("FAIL: %s" % msg)
	else:
		print("PASS: %s" % msg)

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	ItemDatabase.ensure_init()
	RecipeUnlockManager.reset_defaults()

	# 1. Definitions & Layer 1 Advanced Recipes
	var dist_def := ItemDatabase.get_item("distiller")
	var adv_belt_def := ItemDatabase.get_item("advanced_tool_belt")
	check(dist_def != null and dist_def.is_distiller_station and not dist_def.can_pick_up,
		"distiller item registered as non-pickup distiller station")
	check(adv_belt_def != null and adv_belt_def.hotbar_bonus_slots == 3 and adv_belt_def.max_stack == 1,
		"advanced_tool_belt registered with +3 hotbar_bonus_slots")

	var dist_recipe := ItemDatabase.get_recipe("craft_distiller")
	var adv_belt_recipe := ItemDatabase.get_recipe("craft_advanced_tool_belt")
	check(dist_recipe != null and dist_recipe.grade == "advanced" and dist_recipe.layer == 1 and dist_recipe.station_tier == 2,
		"craft_distiller is Layer 1 advanced recipe at station_tier 2")
	check(adv_belt_recipe != null and adv_belt_recipe.grade == "advanced" and adv_belt_recipe.layer == 1 and adv_belt_recipe.station_tier == 2,
		"craft_advanced_tool_belt is Layer 1 advanced recipe at station_tier 2")
	check(not RecipeUnlockManager.is_unlocked("craft_distiller") and not RecipeUnlockManager.is_unlocked("craft_advanced_tool_belt"),
		"Both advanced recipes start locked")
	check(RecipeUnlockManager.unlock_recipe("craft_distiller") and RecipeUnlockManager.unlock_recipe("craft_advanced_tool_belt"),
		"Both advanced recipes unlock via RecipeUnlockManager")

	# 2. Advanced Tool Belt: 4-slot hotbar + Option A durability wear + fallback to tool_belt
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	check(inv.get_hotbar_size() == 1, "Default hotbar has 1 slot")

	inv.add_item("advanced_tool_belt", 1)
	check(inv.get_hotbar_size() == 4, "advanced_tool_belt expands hotbar to 4 slots")
	inv.add_item("tool_belt", 1)
	check(inv.get_hotbar_size() == 4, "Carrying both advanced_tool_belt and tool_belt does not stack past 4 slots")

	# Equip items into slots 0..3
	for i in range(4):
		inv.add_item("mat_pebble", 1)
	for i in range(4):
		var idx := -1
		for s_i in range(inv.stacks.size()):
			if inv.stacks[s_i].item_id == "mat_pebble":
				idx = s_i
				break
		inv.equip_to_hotbar_from_stack(idx, i)
	check(inv.get_hotbar_item(3) != null and inv.get_hotbar_item(3).item_id == "mat_pebble",
		"Can equip item into 4th hotbar slot")

	# Slot 0 does NOT wear advanced_tool_belt; slot 3 DOES wear it
	var active_belt := inv.get_active_tool_belt()
	check(active_belt != null and active_belt.item_id == "advanced_tool_belt",
		"Active belt prefers highest-bonus belt (advanced_tool_belt)")
	var start_dur := active_belt.durability
	inv.select_hotbar_slot(0)
	inv.wear_active_tool_belt(5.0)
	check(is_equal_approx(active_belt.durability, start_dur), "Slot 0 causes zero belt wear")
	inv.select_hotbar_slot(3)
	inv.wear_active_tool_belt(5.0)
	check(is_equal_approx(active_belt.durability, start_dur - 5.0), "Extended slot 3 wears advanced_tool_belt")

	# Breaking advanced_tool_belt while still holding tool_belt shrinks 4 -> 2 and returns slots 2..3 to backpack
	inv.wear_active_tool_belt(200.0)
	check(inv.get_hotbar_size() == 2, "Breaking advanced_tool_belt falls back to 2 slots when tool_belt is held")
	check(inv.get_item_count("mat_pebble") == 2, "Items from slots 3 and 4 returned to backpack on shrink")

	# Breaking remaining tool_belt shrinks 2 -> 1 and returns slot 2 to backpack
	inv.select_hotbar_slot(1)
	inv.wear_active_tool_belt(200.0)
	check(inv.get_hotbar_size() == 1 and inv.get_item_count("mat_pebble") == 3,
		"Breaking last tool_belt shrinks to 1 slot and returns slot 2 item to backpack")

	# 3. Pure fuel validation & Distillation math (capped vs uncapped)
	var pure_fuel := ItemInstance.new("glass_vial")
	pure_fuel.add_mixture({"fuel": 2.0})
	var mixed_fuel := ItemInstance.new("glass_vial")
	mixed_fuel.add_mixture({"fuel": 1.0, "water": 1.0})
	var empty_vial := ItemInstance.new("glass_vial")
	check(PhysicalItem.is_pure_fuel_vessel(pure_fuel), "Pure fuel vial passes pure fuel check")
	check(not PhysicalItem.is_pure_fuel_vessel(mixed_fuel), "Mixed fuel+water vial rejected by pure fuel check")
	check(not PhysicalItem.is_pure_fuel_vessel(empty_vial), "Empty vial rejected by pure fuel check")

	# Capped channels clamp at 100%, uncapped channels (damage_strength / heal_fraction) rise past 100%
	var potion := ItemInstance.new("glass_vial")
	potion.add_mixture({"water": 1.0, "gel_paste": 1.0})
	var before_eff := potion.get_contents_unit_effects()
	var before_wet := float(before_eff.get("wet", 0.0))
	var before_heal := float(before_eff.get("heal_fraction", 0.0))
	check(is_equal_approx(before_wet, 0.5) and is_equal_approx(before_heal, 0.06),
		"Initial 1:1 water+gel_paste mixture has 50% wet and 6% heal_fraction")

	# Evaporate 1.5 units (2.0 -> 0.5, 4x concentration)
	var evap := potion.distill_evaporate(1.5)
	check(is_equal_approx(evap, 1.5) and is_equal_approx(potion.get_contents_total_units(), 0.5),
		"distill_evaporate reduces volume from 2.0 to 0.5")
	var after_eff := potion.get_contents_unit_effects()
	check(is_equal_approx(float(after_eff.get("wet", 0.0)), 1.0),
		"Capped property (wet) clamps at 100% (1.0) even at 4x distillation")
	check(is_equal_approx(float(after_eff.get("heal_fraction", 0.0)), before_heal * 4.0),
		"Uncapped property (heal_fraction) scales linearly 4x without clamping")
	check("浓缩" in potion.get_inspection_mixture_properties(),
		"Inspection text labels distilled liquid as 浓缩")

	# Further distillation at cap keeps wet at 1.0 without refunding liquid
	var evap2 := potion.distill_evaporate(0.25)
	check(is_equal_approx(evap2, 0.25) and is_equal_approx(potion.get_contents_total_units(), 0.25),
		"Further distillation consumes liquid even when capped channels are at 100%")
	check(is_equal_approx(float(potion.get_contents_unit_effects().get("wet", 0.0)), 1.0),
		"Capped property stays at 100% after extra distillation")

	# Damage uncapped scaling + transfer propagation + weapon/vial/wand integration
	var dmg_vial := ItemInstance.new("glass_vial")
	dmg_vial.add_mixture({"magic_glycerin": 2.0})
	var base_dmg := float(dmg_vial.get_contents_unit_effects().get(InteractionResolver.DAMAGE_STRENGTH, 0.0))
	dmg_vial.distill_evaporate(1.5) # 2.0 -> 0.5 (4x)
	var boosted_dmg := float(dmg_vial.get_contents_unit_effects().get(InteractionResolver.DAMAGE_STRENGTH, 0.0))
	check(is_equal_approx(base_dmg, 1.0) and is_equal_approx(boosted_dmg, 4.0) and is_equal_approx(float(dmg_vial.get_contents_unit_effects().get("burning", 0.0)), 1.0),
		"damage_strength rises to 400% when distilled 4x while burning stays capped at 100%")

	# Transfer distilled liquid into another vial & dilute with water
	var target_vial := ItemInstance.new("glass_vial")
	dmg_vial.transfer_to(target_vial, 0.5)
	check(is_equal_approx(float(target_vial.get_contents_unit_effects().get(InteractionResolver.DAMAGE_STRENGTH, 0.0)), boosted_dmg),
		"Transferring distilled liquid preserves elevated concentration")
	target_vial.add_mixture({"water": 0.5})
	check(is_equal_approx(float(target_vial.get_contents_unit_effects().get(InteractionResolver.DAMAGE_STRENGTH, 0.0)), boosted_dmg * 0.5),
		"Diluting distilled liquid with equal water halves its elevated concentration")

	# Wand bolt inherits distilled concentration
	var wand_effects := WandBolt.cast_effects({"magic_glycerin": 0.1}, false, target_vial.get_effect_context())
	var normal_wand_effects := WandBolt.cast_effects({"magic_glycerin": 0.1}, false, {})
	check(float(wand_effects.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)) > float(normal_wand_effects.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)) * 1.5,
		"WandBolt reflects distilled damage_strength concentration")

	# 4. Continuous PhysicalItem distiller furnace ratio (1 fuel -> 0.5 liquid)
	var holder := Node3D.new()
	root.add_child(holder)
	var station := PhysicalItem.new()
	holder.add_child(station)
	station.setup_from_instance(ItemInstance.new("distiller"))

	var fuel_bottle := ItemInstance.new("glass_vial")
	fuel_bottle.add_mixture({"fuel": 1.0})
	var liq_bottle := ItemInstance.new("glass_vial")
	liq_bottle.add_mixture({"magic_glycerin": 2.0})

	station.set_distiller_fuel(fuel_bottle)
	station.set_distiller_liquid(liq_bottle)
	check(station.is_distilling(), "Distiller activates with pure fuel and distillable liquid")

	# Burn full 1.0 fuel (at 0.25/s -> 4.0 seconds in 0.5s steps)
	for _i in range(10):
		station.step_distillation(0.5)
	check(is_equal_approx(fuel_bottle.get_contents_total_units(), 0.0), "1.0 fuel fully consumed")
	check(is_equal_approx(liq_bottle.get_contents_total_units(), 1.5),
		"1.0 fuel distilled exactly 0.5 liquid (2.0 -> 1.5)")
	check(not station.is_distilling(), "Distiller stops automatically when fuel runs out")
	check(station.durability < 100.0 and station.durability > 95.0,
		"Distiller consumes gentle station durability while running")

	# 5. DistillerUI smoke test
	var ui := DistillerUI.new()
	root.add_child(ui)
	ui.setup(inv, null)
	ui.open_station_panel(station)
	check(ui.visible, "DistillerUI opens for distiller station")
	# Refill fuel and put in inventory to test UI insertion & ejection
	var ui_fuel := ItemInstance.new("glass_vial")
	ui_fuel.add_mixture({"fuel": 1.0})
	inv.add_instance(ui_fuel)
	check(ui.eject_fuel(), "DistillerUI ejects spent fuel bottle to inventory")
	check(ui.insert_fuel_from_inventory(ui_fuel), "DistillerUI inserts pure fuel vessel from inventory")
	check(station.is_distilling(), "Station resumes distilling after UI fuel insertion")
	ui.close_panel()
	check(not ui.visible and station.is_distilling(),
		"Closing DistillerUI keeps vessels inside and continues background distillation")

	holder.queue_free()
	ui.queue_free()
	inv.free()
	stats.free()
	print("Summary: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
