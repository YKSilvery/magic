extends SceneTree

const ThrownVial := preload("res://scripts/world/thrown_vial.gd")
const TreasureChest := preload("res://scripts/world/treasure_chest.gd")
const Icons := preload("res://scripts/ui/pixel_icons.gd")
const WandAssembly := preload("res://scripts/systems/wand_assembly.gd")
const CraftChainResolver := preload("res://scripts/systems/craft_chain_resolver.gd")

var _passed := 0
var _failed := 0

func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		printerr("[FAIL] ", label)

func _approx(a: float, b: float, eps: float = 0.001) -> bool:
	return absf(a - b) <= eps

func _consume_map(plan: Dictionary) -> Dictionary:
	var out := {}
	for entry in plan.get("consume_items", []):
		out[String(entry["item_id"])] = int(entry["count"])
	return out

func _init() -> void:
	ItemDatabase.ensure_init()
	RecipeUnlockManager.reset_defaults()
	_test_item_definitions_and_wand_mount()
	_test_thrown_vial_scaling()
	_test_l2_chest_loot_and_prewarm()
	_test_visuals_and_icons()
	_test_chain_crafting_and_empty_container_safeguard()
	print("Upgraded Flasks & Chain Crafting Tests: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)

func _test_item_definitions_and_wand_mount() -> void:
	var vial := ItemDatabase.get_item("glass_vial")
	var resin := ItemDatabase.get_item("resin_flask")
	var reef := ItemDatabase.get_item("reef_flask")
	_check(vial != null and resin != null and reef != null, "all 3 bottle definitions exist")
	_check(_approx(vial.container_capacity, 3.0) and _approx(vial.shatter_radius, 2.5), "glass_vial cap=3.0 radius=2.5")
	_check(_approx(resin.container_capacity, 6.0) and _approx(resin.shatter_radius, 3.1), "resin_flask cap=6.0 radius=3.1")
	_check(_approx(reef.container_capacity, 9.0) and _approx(reef.shatter_radius, 3.8), "reef_flask cap=9.0 radius=3.8")
	_check(resin.is_container and resin.is_consumable and resin.layer == 1, "resin_flask container/consumable/L1")
	_check(reef.is_container and reef.is_consumable and reef.layer == 2, "reef_flask container/consumable/L2")

	# Wand mounting compatibility
	var wand := ItemInstance.new("simple_wand")
	var rf := ItemInstance.new("resin_flask", 1, 100.0, {"bubble_water": 6.0})
	var rff := ItemInstance.new("reef_flask", 1, 100.0, {"crystal_slurry": 9.0})
	_check(WandAssembly.can_load_as_bottle(rf), "resin_flask can mount on wand")
	_check(WandAssembly.can_load_as_bottle(rff), "reef_flask can mount on wand")
	WandAssembly.set_inlet_bottle(wand, rf, 0)
	var loaded_rf := WandAssembly.get_inlet_bottle(wand, 0)
	_check(loaded_rf != null and loaded_rf.item_id == "resin_flask" and _approx(loaded_rf.get_contents_total_units(), 6.0), "wand stores resin_flask with 6.0 units")
	WandAssembly.set_inlet_bottle(wand, rff, 0)
	var loaded_rff := WandAssembly.get_inlet_bottle(wand, 0)
	_check(loaded_rff != null and loaded_rff.item_id == "reef_flask" and _approx(loaded_rff.get_contents_total_units(), 9.0), "wand stores reef_flask with 9.0 units")

func _test_thrown_vial_scaling() -> void:
	_check(_approx(ThrownVial.max_dose_scale_for_capacity(3.0), 2.0), "max_dose_scale at 3.0 == 2.0")
	_check(_approx(ThrownVial.max_dose_scale_for_capacity(6.0), 3.05), "max_dose_scale at 6.0 == 3.05")
	_check(_approx(ThrownVial.max_dose_scale_for_capacity(9.0), 4.10), "max_dose_scale at 9.0 == 4.10")

	var v3 := ItemInstance.new("glass_vial", 1, 100.0, {"crystal_slurry": 3.0})
	var v6 := ItemInstance.new("resin_flask", 1, 100.0, {"crystal_slurry": 6.0})
	var v9 := ItemInstance.new("reef_flask", 1, 100.0, {"crystal_slurry": 9.0})
	_check(_approx(ThrownVial.splash_radius(v3), 2.5), "glass_vial splash_radius == 2.5")
	_check(_approx(ThrownVial.splash_radius(v6), 3.1), "resin_flask splash_radius == 3.1")
	_check(_approx(ThrownVial.splash_radius(v9), 3.8), "reef_flask splash_radius == 3.8")

	var e3 := InteractionResolver.dose_effects(v3.contents, v3.get_effect_context())
	var e6 := InteractionResolver.dose_effects(v6.contents, v6.get_effect_context())
	var e9 := InteractionResolver.dose_effects(v9.contents, v9.get_effect_context())
	_check(_approx(float(e6["damage_strength"]), float(e3["damage_strength"]) * 2.0), "resin_flask full dose damage == 2x glass_vial")
	_check(_approx(float(e9["damage_strength"]), float(e3["damage_strength"]) * 3.0), "reef_flask full dose damage == 3x glass_vial")

func _test_l2_chest_loot_and_prewarm() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261208
	var l1_resin := 0
	for _i in range(100):
		for inst in TreasureChest.roll_rewards(1, rng):
			if inst.item_id == "resin_flask":
				l1_resin += 1
	_check(l1_resin == 0, "L1 chests never drop resin_flask")

	var l2_resin := 0
	var l2_glass := 0
	var l2_cracked := 0
	for _i in range(240):
		for inst in TreasureChest.roll_rewards(2, rng):
			if inst.item_id == "resin_flask":
				l2_resin += 1
			elif inst.item_id == "glass_vial":
				l2_glass += 1
			elif inst.item_id == "cracked_glass_vial":
				l2_cracked += 1
	_check(l2_resin + l2_glass + l2_cracked == 240, "Every L2 chest includes one bottle, including cracked vials")
	_check(l2_resin > 25 and l2_resin < 100, "L2 chests drop ~25%% resin_flask (%d/240)" % l2_resin)

	var dummy_parent := Node3D.new()
	TreasureChest.prewarm_loot_visuals(dummy_parent)
	_check(dummy_parent.get_child_count() > 0, "TreasureChest.prewarm_loot_visuals builds without error")
	dummy_parent.free()

func _test_visuals_and_icons() -> void:
	for id in ["glass_vial", "resin_flask", "reef_flask"]:
		var vis := ItemMeshBuilder.build_item_visual(id)
		_check(vis != null and vis.get_child_count() >= 4, "%s 3D visual builds with meshes" % id)
		_check(vis.get_node_or_null("BottleShadowProxy") != null, "%s has BottleShadowProxy" % id)
		ItemMeshBuilder.apply_bottle_liquid_visual(vis, Color("#ff6a2b"), 0.75, false, 1.16 if id == "resin_flask" else (1.30 if id == "reef_flask" else 1.0))
		_check(vis.get_node_or_null("BottleLiquidMesh") != null, "%s accepts dynamic liquid visual" % id)
		vis.free()

		var static_icon := Icons.get_icon(id)
		_check(static_icon != null, "%s static icon exists" % id)
		var empty_inst := ItemInstance.new(id)
		var full_inst := ItemInstance.new(id, 1, 100.0, {"flame_oil": 3.0})
		var icon_empty := Icons.get_icon_for_instance(empty_inst)
		var icon_full := Icons.get_icon_for_instance(full_inst)
		_check(icon_empty != null and icon_full != null and icon_empty != icon_full, "%s dynamic empty vs full icons differ" % id)

	var g_icon := Icons.get_icon_for_instance(ItemInstance.new("glass_vial"))
	var r_icon := Icons.get_icon_for_instance(ItemInstance.new("resin_flask"))
	var rf_icon := Icons.get_icon_for_instance(ItemInstance.new("reef_flask"))
	_check(g_icon != r_icon and r_icon != rf_icon and g_icon != rf_icon, "all 3 bottle tiers have distinct icon textures")

func _find_recipe(recipe_id: String) -> Dictionary:
	for r in ItemDatabase.get_craft_recipes():
		if String(r.get("id", "")) == recipe_id:
			return r
	return {}

func _test_chain_crafting_and_empty_container_safeguard() -> void:
	var r_resin := _find_recipe("craft_resin_flask")
	var r_reef := _find_recipe("craft_reef_flask")
	var r_adv_belt := _find_recipe("craft_advanced_tool_belt")
	_check(not r_resin.is_empty() and not r_reef.is_empty() and not r_adv_belt.is_empty(), "target craft recipes found")

	# Unlock all needed recipes for chain tests
	RecipeUnlockManager.unlock_recipe("craft_glass_vial")
	RecipeUnlockManager.unlock_recipe("craft_resin_flask")
	RecipeUnlockManager.unlock_recipe("craft_reef_flask")
	RecipeUnlockManager.unlock_recipe("craft_tool_belt")
	RecipeUnlockManager.unlock_recipe("craft_advanced_tool_belt")

	# 1. Direct craft when 2 empty glass_vials exist
	var inv1 := Inventory.new()
	inv1.add_instance(ItemInstance.new("glass_vial"))
	inv1.add_instance(ItemInstance.new("glass_vial"))
	inv1.add_item("mat_resin", 2)
	var p1 := CraftChainResolver.resolve(r_resin, inv1, 1, true)
	_check(bool(p1["can_craft"]) and not bool(p1["used_chain"]), "direct resin_flask craft does not chain")
	var c1 := _consume_map(p1)
	_check(c1.get("glass_vial", 0) == 2 and c1.get("mat_resin", 0) == 2, "direct craft consumes 2 vials + 2 resin")

	# 2. Empty-container safeguard + partial chain: 1 empty vial + 1 filled vial + 1 crystal + 1 wood + 2 resin
	var inv2 := Inventory.new()
	inv2.add_instance(ItemInstance.new("glass_vial"))
	inv2.add_instance(ItemInstance.new("glass_vial", 1, 100.0, {"potion_heal": 2.0}))
	inv2.add_item("mat_crystal", 1)
	inv2.add_item("mat_wood", 1)
	inv2.add_item("mat_resin", 2)
	_check(inv2.count_craftable_item("glass_vial") == 1, "only empty glass_vial counts as craftable ingredient")
	var p2 := CraftChainResolver.resolve(r_resin, inv2, 1, true)
	_check(bool(p2["can_craft"]) and bool(p2["used_chain"]), "partial chain resolves missing 1 glass_vial")
	var c2 := _consume_map(p2)
	_check(c2.get("glass_vial", 0) == 1 and c2.get("mat_crystal", 0) == 1 and c2.get("mat_wood", 0) == 1 and c2.get("mat_resin", 0) == 2, "partial chain consumes 1 empty vial + 1 crystal + 1 wood + 2 resin")
	_check(CraftChainResolver.consume_resolved(inv2, p2), "partial chain atomic consume succeeds")
	_check(inv2.get_item_count("glass_vial") == 1, "filled glass_vial survives craft untouched")
	var survivor: ItemInstance = null
	for s in inv2.stacks:
		if s.item_id == "glass_vial":
			survivor = s
	_check(survivor != null and _approx(survivor.get_contents_total_units(), 2.0), "surviving glass_vial still holds 2.0 potion_heal")

	# 3. Full 2-level chain: craft_reef_flask from pure raw materials
	var inv3 := Inventory.new()
	inv3.add_item("mat_crystal", 2)
	inv3.add_item("mat_wood", 2)
	inv3.add_item("mat_resin", 4)
	inv3.add_item("mat_reef_shell", 2)
	var p3 := CraftChainResolver.resolve(r_reef, inv3, 2, true)
	_check(bool(p3["can_craft"]) and bool(p3["used_chain"]), "2-level chain craft_reef_flask resolves from raw mats")
	var c3 := _consume_map(p3)
	_check(c3.get("mat_crystal", 0) == 2 and c3.get("mat_wood", 0) == 2 and c3.get("mat_resin", 0) == 4 and c3.get("mat_reef_shell", 0) == 2, "2-level chain merges shared mat_resin (2+2=4)")
	_check(CraftChainResolver.consume_resolved(inv3, p3), "2-level chain consume succeeds")
	_check(inv3.get_item_count("mat_resin") == 0 and inv3.get_item_count("mat_crystal") == 0 and inv3.get_item_count("mat_reef_shell") == 0, "all raw mats consumed cleanly")

	# 4. Shared resource double-count guard: only 3 mat_resin (needs 4) must FAIL
	var inv3b := Inventory.new()
	inv3b.add_item("mat_crystal", 2)
	inv3b.add_item("mat_wood", 2)
	inv3b.add_item("mat_resin", 3)
	inv3b.add_item("mat_reef_shell", 2)
	var p3b := CraftChainResolver.resolve(r_reef, inv3b, 2, true)
	_check(not bool(p3b["can_craft"]), "2-level chain rejects when shared mat_resin is short (3 < 4)")

	# 5. Advanced Tool Belt chained from raw materials without tool_belt
	var inv4 := Inventory.new()
	inv4.add_item("mat_ancient_core", 1)
	inv4.add_item("mat_beetle_shell", 8) # 5 direct + 3 for tool_belt
	inv4.add_item("mat_extension_leaf", 3) # 2 direct + 1 for tool_belt
	inv4.add_item("mat_fiber", 3) # 2 direct + 1 for tool_belt
	var p4 := CraftChainResolver.resolve(r_adv_belt, inv4, 2, true)
	_check(bool(p4["can_craft"]) and bool(p4["used_chain"]), "advanced_tool_belt chains tool_belt from raw mats")
	var c4 := _consume_map(p4)
	_check(c4.get("mat_ancient_core", 0) == 1 and c4.get("mat_beetle_shell", 0) == 8 and c4.get("mat_extension_leaf", 0) == 3 and c4.get("mat_fiber", 0) == 3, "advanced_tool_belt merges direct + tool_belt raw mats")
	_check(CraftChainResolver.consume_resolved(inv4, p4), "advanced_tool_belt chain consume succeeds")
	_check(inv4.get_item_count("mat_beetle_shell") == 0 and inv4.get_item_count("mat_fiber") == 0, "advanced_tool_belt raw mats consumed")

	# 6. Station tier / unlock gating: if sub-recipe is locked or tier-gated, cannot chain-expand it
	RecipeUnlockManager.reset_defaults()
	RecipeUnlockManager.unlock_recipe("craft_advanced_tool_belt")
	RecipeUnlockManager.lock_recipe("craft_tool_belt")
	var inv5_lock := Inventory.new()
	inv5_lock.add_item("mat_ancient_core", 1)
	inv5_lock.add_item("mat_beetle_shell", 8)
	inv5_lock.add_item("mat_extension_leaf", 3)
	inv5_lock.add_item("mat_fiber", 3)
	var p5_lock := CraftChainResolver.resolve(r_adv_belt, inv5_lock, 2, true)
	_check(not bool(p5_lock["can_craft"]), "locked sub-recipe craft_tool_belt cannot be chain-expanded")

	var inv5 := Inventory.new()
	inv5.add_item("mat_crystal", 2)
	inv5.add_item("mat_wood", 2)
	inv5.add_item("mat_resin", 4)
	inv5.add_item("mat_reef_shell", 2)
	# Tier 0 workbench cannot expand tier-1 craft_resin_flask
	var p5 := CraftChainResolver.resolve(r_reef, inv5, 0, false)
	_check(not bool(p5["can_craft"]), "station tier 0 cannot chain-expand tier-1 sub-recipe")
	for inv in [inv1, inv2, inv3, inv3b, inv4, inv5_lock, inv5]:
		inv.free()
