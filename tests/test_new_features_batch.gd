extends SceneTree

const ThrownVial := preload("res://scripts/world/thrown_vial.gd")
const PhysicalItemScene := preload("res://scripts/world/physical_item.gd")

var failures := 0

class MockWaterWorld extends WorldController:
	func get_water_depth_at(at: Vector3) -> float:
		return 2.0 if at.x >= 0.0 else 0.0

class DamageWitness extends StaticBody3D:
	var damage := 0.0
	var wet := 0.0
	var adhesion := 0.0

	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return {
			InteractionResolver.DAMAGE_STRENGTH: 1.0,
			"wet": 1.0,
			"adhesion": 1.0,
		}

	func apply_interaction(effects: Dictionary, _context: Dictionary) -> Dictionary:
		damage += InteractionResolver.damage_points(float(effects.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)))
		wet += float(effects.get("wet", 0.0))
		adhesion += float(effects.get("adhesion", 0.0))
		return effects

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1

func _make_witness(x: float) -> DamageWitness:
	var w := DamageWitness.new()
	w.collision_layer = 4
	var col := CollisionShape3D.new()
	var sph := SphereShape3D.new()
	sph.radius = 0.05
	col.shape = sph
	w.add_child(col)
	root.add_child(w)
	w.position = Vector3(x, 0.12, 0.0)
	return w

func run() -> void:
	# 1. Water & bubble_water properties
	var water_def := ItemDatabase.get_item("water")
	var bubble_def := ItemDatabase.get_item("bubble_water")
	check(water_def != null and is_equal_approx(float(water_def.effects.get("wet", 0.0)), 1.0),
		"water has 100% wet")
	check(bubble_def != null
		and is_equal_approx(float(bubble_def.effects.get("wet", 0.0)), 0.5)
		and is_equal_approx(float(bubble_def.effects.get("damage_strength", 0.0)), 0.35)
		and is_equal_approx(float(bubble_def.effects.get("adhesion", 0.0)), 0.2),
		"bubble_water has 50% wet, 35% damage_strength, 20% adhesion")

	# 2. Recipes for tool_belt & sling_pouch
	var belt_recipe := ItemDatabase.get_recipe("craft_tool_belt")
	var pouch_recipe := ItemDatabase.get_recipe("craft_sling_pouch")
	check(belt_recipe != null and belt_recipe.output_id == "tool_belt" and belt_recipe.output_count == 1 and belt_recipe.station_tier == 1,
		"craft_tool_belt registered at workbench tier 1")
	check(pouch_recipe != null and pouch_recipe.output_id == "sling_pouch" and pouch_recipe.output_count == 1 and pouch_recipe.station_tier == 1,
		"craft_sling_pouch registered at workbench tier 1 yielding 1")

	# 3. Contraction property & splash radius math
	check(InteractionResolver.OPERATION_PROPERTIES.get("contraction", "") == "收缩",
		"contraction registered in OPERATION_PROPERTIES")
	var SlingStone := preload("res://scripts/world/sling_stone.gd")
	var empty_vial := ItemInstance.new("glass_vial")
	var pouch_def := ItemDatabase.get_item("sling_pouch")
	check(is_equal_approx(ThrownVial.splash_radius(empty_vial), 2.5),
		"Plain glass_vial keeps default 2.5m splash radius")
	check(is_equal_approx(SlingStone.impact_radius(pouch_def.effects), 1.25),
		"Sling pouch native 50% contraction halves splash radius to 1.25m")
	check(is_equal_approx(InteractionResolver.reach_multiplier({"extension": 0.125}, 0.25, pouch_def.effects), 1.0),
		"50% extension offsets 50% contraction")

	# 4. Mixture aggregated property concentration display & neat formatting
	var mix_bowl := ItemInstance.new("wood_bowl", 1, 100.0, {"bubble_water": 1.0, "water": 1.0})
	var mix_text := mix_bowl.get_inspection_mixture_properties()
	check(mix_text.contains("瓶内液体性质 · 浓度") and mix_text.contains("潮湿 75%") and mix_text.contains("伤害 17.5%") and mix_text.contains("黏附 10%"),
		"1 bubble_water + 1 water shows 75%% wet, 17.5%% damage, 10%% adhesion (got: %s)" % mix_text)
	var charged_wand := WandAssembly.create_starter_simple_wand()
	WandAssembly.set_inlet_bottle(charged_wand, ItemInstance.new("glass_vial", 1, 100.0, mix_bowl.contents))
	var wand_text := charged_wand.get_inspection_mixture_properties()
	check(wand_text.contains("弹匣药液性质 · 浓度") and wand_text.contains("潮湿 75%"),
		"Charged weapon shows aggregated mixture properties (got: %s)" % wand_text)
	var messy_vial := ItemInstance.new("glass_vial", 1, 100.0, {"bubble_water": 1.583476, "extension_juice": 1.314173})
	var messy_contents := messy_vial.get_inspection_contents()
	var messy_mix := messy_vial.get_inspection_mixture_properties()
	var messy_drink := messy_vial.get_inspection_drink(ItemInstance.BACKPACK_DRINK_UNITS)
	check(messy_contents.contains("2.9 / 3 份") and not messy_contents.contains("1.583476"),
		"Inspection contents rounds decimals and shows one solution")
	check(messy_mix.contains("\n  · 伤害 19.13%") and messy_mix.contains("\n  · 延展 45.35%") and not messy_mix.contains("19.126"),
		"Inspection mixture properties rounds percentages to <=2 places on separate lines")
	check(messy_drink.contains("饮用 1 份\n  · 造成 19.13 点直接伤害") and messy_drink.contains("\n  · 增加 27.32% 潮湿"),
		"Inspection drink effects rounds decimals to <=2 places on separate lines")
	check(ItemInstance.format_weight(0.908964) == "0.91 kg" and ItemInstance.format_weight(1.258964) == "1.26 kg",
		"format_weight rounds weights to 2 decimal places")

	# 5. The sling now fires dry stones; only vessels accept the solution.
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	var pouch := ItemInstance.new("sling_pouch")
	inv.add_instance(pouch)
	var jug := ItemInstance.new("wood_bowl", 1, 100.0, {"bubble_water": 1.0})
	inv.add_instance(jug)
	var poured := inv.transfer_contents(jug, pouch, 0.5)
	check(poured.is_empty() and pouch.contents.is_empty() and jug.get_contents_total_units() == 1.0,
		"The sling rejects infusion without losing any liquid")
	inv.add_instance(empty_vial)
	poured = inv.transfer_contents(jug, empty_vial, 0.5)
	check(is_equal_approx(InteractionResolver.Mixture.total(poured), 0.5) and is_equal_approx(empty_vial.get_contents_total_units(), 0.5),
		"Transferring 0.5 liquid into a vial succeeds")

	# 6. Firing uncharged sling stone deals 15 damage inside 1.25m, not at 2.0m
	var world := MockWaterWorld.new()
	world.name = "WorldController"
	root.add_child(world)
	var near_w := _make_witness(1.0)
	var far_w := _make_witness(2.0)
	await physics_frame
	await physics_frame
	var stone := SlingStone.new()
	root.add_child(stone)
	stone.launch(null, Vector3(0.0, 0.12, 0.0), Vector3.ZERO, pouch_def.effects, world)
	stone._impact(Vector3(0.0, 0.12, 0.0))
	check(is_equal_approx(near_w.damage, 15.0) and is_zero_approx(far_w.damage),
		"Uncharged sling stone deals 15 base damage inside 1.25m and misses 2.0m")

	# 7. Dropped container in water auto-fills remaining capacity with water
	var dry_bowl := PhysicalItemScene.new()
	root.add_child(dry_bowl)
	dry_bowl.setup_from_instance(ItemInstance.new("wood_bowl", 1, 100.0, {}))
	dry_bowl.global_position = Vector3(-5.0, WorldController.WATER_LEVEL - 0.5, 0.0)
	dry_bowl._world_ctrl_cache = world

	var wet_bowl := PhysicalItemScene.new()
	root.add_child(wet_bowl)
	wet_bowl.setup_from_instance(ItemInstance.new("wood_bowl", 1, 100.0, {"bubble_water": 1.0}))
	wet_bowl.global_position = Vector3(5.0, WorldController.WATER_LEVEL - 0.5, 0.0)
	wet_bowl._world_ctrl_cache = world

	await physics_frame
	await physics_frame
	check(dry_bowl.contents.is_empty(), "Dropped container on dry land stays empty")
	check(is_equal_approx(float(wet_bowl.contents.get("bubble_water", 0.0)), 1.0)
		and is_equal_approx(float(wet_bowl.contents.get("water", 0.0)), 3.0),
		"Dropped container in water auto-fills remaining 3.0 capacity with water")

	# 8. Extended toolbag MC-style hotbar in Inventory, MainHandHUD & InventoryUI
	var hud_stats := SlimeStats.new()
	var hud_inv := Inventory.new()
	hud_inv.setup(hud_stats)
	var axe := ItemInstance.new("crude_axe")
	var pick := ItemInstance.new("crude_pick")
	hud_inv.add_instance(axe)
	hud_inv.add_instance(pick)
	var hud := MainHandHUD.new()
	root.add_child(hud)
	hud.setup(hud_inv)
	var inv_ui := InventoryUI.new()
	root.add_child(inv_ui)
	inv_ui.setup(hud_stats, hud_inv, null)
	inv_ui.visible = true
	inv_ui.refresh()

	check(hud_inv.get_hotbar_size() == 1 and hud.get_slot_count() == 1 and inv_ui.get_hotbar_slot_count() == 1,
		"Without tool_belt, hotbar has 1 slot in Inventory, MainHandHUD, and InventoryUI")
	hud_inv.add_item("tool_belt", 1)
	check(hud_inv.has_tool_belt() and hud_inv.get_hotbar_size() == 2 and hud.get_slot_count() == 2 and inv_ui.get_hotbar_slot_count() == 2,
		"With tool_belt, hotbar expands to 2 identical slots in Inventory, MainHandHUD, and InventoryUI")
	hud_inv.add_item("tool_belt", 1)
	check(hud_inv.get_hotbar_size() == 2 and hud.get_slot_count() == 2 and inv_ui.get_hotbar_slot_count() == 2,
		"Second tool_belt does not stack extra hotbar slots")

	# Equip axe into slot 0 and pick into slot 1
	hud_inv.equip_to_hotbar_from_stack(hud_inv.stacks.find(axe), 0)
	hud_inv.equip_to_hotbar_from_stack(hud_inv.stacks.find(pick), 1)
	check(hud_inv.main_hand_item == axe and hud_inv.get_hotbar_item(1) == pick,
		"Slot 0 holds axe (active) and slot 1 holds pick (inactive)")
	check((hud._slot_nodes[0]["icon"] as TextureRect).modulate == Color.WHITE
		and (hud._slot_nodes[1]["icon"] as TextureRect).modulate == MainHandHUD.INACTIVE_ICON_TINT,
		"Active hotbar slot is highlighted while inactive slot is dimmed/grayed")

	# Click slot 1 on MainHandHUD to switch active hand
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	(hud._slot_nodes[1]["panel"] as Control).gui_input.emit(click)
	check(hud_inv.active_hotbar_index == 1 and hud_inv.main_hand_item == pick,
		"Clicking slot 2 on MainHandHUD switches active hand to pick")
	check((hud._slot_nodes[1]["icon"] as TextureRect).modulate == Color.WHITE
		and (hud._slot_nodes[0]["icon"] as TextureRect).modulate == MainHandHUD.INACTIVE_ICON_TINT,
		"After switching, slot 2 is highlighted and slot 1 becomes grayed")

	# Removing all tool_belts returns slot 1 item to backpack and shrinks hotbar back to 1
	hud_inv.remove_item("tool_belt", 2)
	check(hud_inv.get_hotbar_size() == 1 and hud.get_slot_count() == 1 and hud_inv.active_hotbar_index == 0
		and hud_inv.main_hand_item == axe and hud_inv.stacks.has(pick),
		"Removing tool_belt returns extra slot item to backpack and shrinks hotbar back to 1 slot")

	# 9. Tool belt durability (Option A: only wears when using extra extended slot > 0)
	var belt := ItemInstance.new("tool_belt", 1, 10.0)
	hud_inv.add_instance(belt)
	hud_inv.equip_to_hotbar_from_stack(hud_inv.stacks.find(pick), 1)
	hud_inv.select_hotbar_slot(0)
	hud_inv.wear_active_tool_belt(5.0)
	check(is_equal_approx(belt.durability, 10.0), "Using default slot 1 does not wear tool_belt")
	hud_inv.select_hotbar_slot(1)
	var broke := hud_inv.wear_active_tool_belt(4.0)
	check(not broke and is_equal_approx(belt.durability, 6.0), "Using extended slot 2 wears tool_belt durability")
	broke = hud_inv.wear_active_tool_belt(6.0)
	check(broke and not hud_inv.has_tool_belt() and hud_inv.get_hotbar_size() == 1 and hud_inv.stacks.has(pick),
		"When tool_belt durability reaches 0 it breaks, shrinks hotbar, and returns slot 2 item to backpack")

	# 10. Ancient Core item registration
	var core_def := ItemDatabase.get_item("mat_ancient_core")
	check(core_def != null and core_def.display_name == "古代核心" and core_def.layer == 1,
		"mat_ancient_core (古代核心) is registered in ItemDatabase")

	for node in [inv_ui, hud, hud_inv, hud_stats, inv, stats]:
		node.free()
	quit(1 if failures > 0 else 0)
