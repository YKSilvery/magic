extends SceneTree

const BrewingMinigame := preload("res://scripts/ui/brewing_minigame.gd")
const PixelIcons := preload("res://scripts/ui/pixel_icons.gd")
const ItemMeshBuilder := preload("res://scripts/visual/item_mesh_builder.gd")
const AncientPatroller := preload("res://scripts/world/ancient_patroller.gd")
const AncientLaserPillar := preload("res://scripts/world/ancient_laser_pillar.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
		print("[PASS] " + msg)
	else:
		_failed += 1
		push_error("FAIL: " + msg)
		print("[FAIL] " + msg)


func _approx(a: float, b: float, eps: float = 0.001) -> bool:
	return absf(a - b) <= eps


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_liquid_tiers_and_assets()
	_test_recipe_unlocks_and_fiber_decoupling()
	_test_enemy_hp_tiers()
	_test_solver_determinism_and_priority()
	_test_solver_expected_effects_and_leftovers()
	_test_solver_diminishing_work_curve()
	await _test_brewing_live_preview_ui()

	print("test_liquid_tiers_and_mortar_solver: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _test_liquid_tiers_and_assets() -> void:
	var expected_liquids := {
		"bubble_water": {"layer": 1, "effects": {"wet": 0.50, "damage_strength": 0.35, "adhesion": 0.20}},
		"frost_juice": {"layer": 1, "effects": {"damage_strength": 0.20, "frost": 0.50}},
		"crystal_slurry": {"layer": 1, "effects": {"damage_strength": 0.45}},
		"crystal_thorn_liquid": {"layer": 1, "effects": {"damage_strength": 0.65, "extension": 0.35}},
		"frost_shard_mixture": {"layer": 1, "effects": {"damage_strength": 0.55, "frost": 0.75}},
		"flame_oil": {"layer": 1, "effects": {"damage_strength": 0.35, "burning": 0.85, "flammable": 0.60}},
		"shadow_corrosion_liquid": {"layer": 2, "effects": {"damage_strength": 0.65, "blind": 0.80}},
	}

	for id in expected_liquids:
		var spec: Dictionary = expected_liquids[id]
		var def := ItemDatabase.get_item(id)
		_check(def != null and def.is_liquid and def.is_consumable and def.shape_type == "bottle",
			"Liquid %s registered as consumable bottle liquid" % id)
		if def == null:
			continue
		_check(def.layer == int(spec["layer"]),
			"Liquid %s has layer == %d (got %d)" % [id, int(spec["layer"]), def.layer])
		var eff_spec: Dictionary = spec["effects"]
		var eff_ok := def.effects.size() == eff_spec.size()
		for ch in eff_spec:
			if not _approx(float(def.effects.get(ch, -1.0)), float(eff_spec[ch])):
				eff_ok = false
		_check(eff_ok, "Liquid %s effects match spec (%s)" % [id, str(def.effects)])

		var icon := PixelIcons.get_icon(id)
		var is_new: bool = id in ["crystal_slurry", "crystal_thorn_liquid", "frost_shard_mixture", "flame_oil", "shadow_corrosion_liquid"]
		var icon_ok := icon != null and ((icon.get_width() == 16 and icon.get_height() == 16) if is_new else (icon.get_width() >= 16 and icon.get_height() >= 16))
		_check(icon_ok, "PixelIcons builds valid icon for %s (%dx%d)" % [id, icon.get_width() if icon != null else 0, icon.get_height() if icon != null else 0])

		var mesh := ItemMeshBuilder.build_item_visual(id)
		_check(mesh != null and mesh.get_child_count() > 0,
			"ItemMeshBuilder builds 3D bottle visual for %s" % id)
		if mesh != null:
			mesh.free()

	var l1 := ItemDatabase.get_liquid_ids_for_layer(1)
	var l2 := ItemDatabase.get_liquid_ids_for_layer(2)
	for id in ["crystal_slurry", "crystal_thorn_liquid", "frost_shard_mixture", "flame_oil"]:
		_check(l1.has(id) and l2.has(id), "Layer 1 & 2 liquid pools include %s" % id)
	_check(not l1.has("shadow_corrosion_liquid") and l2.has("shadow_corrosion_liquid"),
		"shadow_corrosion_liquid is gated to layer 2 chest liquid pool")


func _test_recipe_unlocks_and_fiber_decoupling() -> void:
	RecipeUnlockManager.reset_defaults()

	var required_recipes := [
		"mortar_crystal_slurry",
		"mortar_frost_juice",
		"mortar_bubble_water",
		"mortar_armor_juice",
		"alchemy_crystal_thorn_liquid",
		"alchemy_frost_shard_mixture",
		"alchemy_flame_oil",
		"alchemy_shadow_corrosion_liquid",
		"alchemy_armor_elixir",
	]
	for rid in required_recipes:
		var r := ItemDatabase.get_recipe(rid)
		_check(not r.is_empty() and String(r.get("grade", "")) == "normal",
			"Recipe %s exists with grade == 'normal'" % rid)
		_check(RecipeUnlockManager.is_unlocked(rid),
			"Basic liquid recipe %s is unlocked at game start (layer 1)" % rid)

	# Verify mat_fiber decoupling: among all mortar & alchemy recipes, only alchemy_magic_glycerin uses mat_fiber.
	var fiber_recipes: Array[String] = []
	for r in ItemDatabase.get_mortar_recipes() + ItemDatabase.get_alchemy_recipes():
		for inp in r.get("inputs", []):
			if String(inp.get("item_id", "")) == "mat_fiber":
				fiber_recipes.append(String(r.get("id", "")))
	_check(fiber_recipes.size() == 1 and fiber_recipes[0] == "alchemy_magic_glycerin",
		"Only alchemy_magic_glycerin uses mat_fiber among liquid recipes (got %s)" % str(fiber_recipes))


func _test_enemy_hp_tiers() -> void:
	_check(_approx(AncientPatroller.MAX_HP, 560.0), "AncientPatroller.MAX_HP == 560.0")
	_check(_approx(AncientLaserPillar.MAX_HP, 240.0), "AncientLaserPillar.MAX_HP == 240.0")


func _test_solver_determinism_and_priority() -> void:
	var recipes := ItemDatabase.get_mortar_recipes()
	var reversed_recipes := recipes.duplicate()
	reversed_recipes.reverse()

	var mix_inputs := {
		"mat_crystal": 1.0,
		"mat_pebble": 1.0,
		"mat_resin": 1.0,
		"mat_night_frost_fruit": 1.0,
		"mat_gel": 1.0,
	}
	var plan_a := BrewingMinigame.compute_free_mix_plan_from_units(mix_inputs, recipes)
	var plan_b := BrewingMinigame.compute_free_mix_plan_from_units(mix_inputs, reversed_recipes)
	_check(bool(plan_a.get("valid", false)) and bool(plan_b.get("valid", false)),
		"Multi-material mix plan is valid regardless of recipe order")

	var ids_a: Array[String] = []
	var ids_b: Array[String] = []
	for m in plan_a.get("matches", []):
		ids_a.append(String(m["recipe"]["id"]))
	for m in plan_b.get("matches", []):
		ids_b.append(String(m["recipe"]["id"]))
	_check(ids_a == ids_b, "Solver match order is 100%% deterministic across shuffled recipe arrays (%s == %s)" % [str(ids_a), str(ids_b)])
	_check(_approx(float(plan_a.get("total_work", 0.0)), float(plan_b.get("total_work", 0.0))),
		"Solver total_work is identical across recipe permutations")
	_check(_approx(float(plan_a.get("total_output_units", 0.0)), float(plan_b.get("total_output_units", 0.0))),
		"Solver total_output_units is identical across recipe permutations")

	# Higher-diversity (3-ingredient) recipe must take priority over 2-ingredient recipe sharing an ingredient.
	var tiered_recipes: Array[Dictionary] = [
		{
			"id": "r_two",
			"inputs": [{"item_id": "a", "count": 1}, {"item_id": "b", "count": 1}],
			"output_id": "crystal_slurry",
			"output_units": 1.0,
			"work_required": 90.0,
			"bowl_wear": 7.0,
		},
		{
			"id": "r_three",
			"inputs": [{"item_id": "a", "count": 1}, {"item_id": "b", "count": 1}, {"item_id": "c", "count": 1}],
			"output_id": "flame_oil",
			"output_units": 1.0,
			"work_required": 110.0,
			"bowl_wear": 9.0,
		},
	]
	var tier_plan := BrewingMinigame.compute_free_mix_plan_from_units({"a": 1.0, "b": 1.0, "c": 1.0}, tiered_recipes)
	var tier_matches: Array = tier_plan.get("matches", [])
	_check(tier_matches.size() == 1 and String(tier_matches[0]["recipe"]["id"]) == "r_three",
		"3-ingredient recipe takes strict priority over 2-ingredient recipe sharing ingredients")


func _test_solver_expected_effects_and_leftovers() -> void:
	var plan := BrewingMinigame.compute_free_mix_plan_from_units(
		{
			"mat_crystal": 1.0,
			"mat_pebble": 2.0,
			"mat_night_frost_fruit": 1.0,
			"mat_wood": 1.0,
		},
		ItemDatabase.get_mortar_recipes()
	)
	_check(bool(plan.get("valid", false)), "crystal + 2x pebble + night_frost_fruit + wood produces a valid plan")
	var outputs: Dictionary = plan.get("outputs", {})
	_check(_approx(float(outputs.get("crystal_slurry", 0.0)), 1.0)
		and _approx(float(outputs.get("frost_juice", 0.0)), 1.0),
		"Outputs are 1.0 crystal_slurry + 1.0 frost_juice")
	_check(_approx(float(plan.get("total_output_units", 0.0)), 2.0),
		"total_output_units == 2.0")

	var leftovers: Dictionary = plan.get("leftovers", {})
	_check(_approx(float(leftovers.get("mat_pebble", 0.0)), 1.0)
		and _approx(float(leftovers.get("mat_wood", 0.0)), 1.0)
		and leftovers.size() == 2,
		"Leftovers cleanly report 1.0 mat_pebble and 1.0 mat_wood (got %s)" % str(leftovers))

	var expected_effects: Dictionary = plan.get("expected_effects", {})
	# (0.45 + 0.20) / 2.0 = 0.325 damage_strength; 0.50 / 2.0 = 0.25 frost
	_check(_approx(float(expected_effects.get("damage_strength", 0.0)), 0.325)
		and _approx(float(expected_effects.get("frost", 0.0)), 0.25),
		"expected_effects computes accurate volume-weighted concentrations (got %s)" % str(expected_effects))


func _test_solver_diminishing_work_curve() -> void:
	var recipes := ItemDatabase.get_mortar_recipes()
	var works: Array[float] = []
	var saved: Array[float] = []
	for n in [1, 2, 3, 4]:
		var p := BrewingMinigame.compute_free_mix_plan_from_units({"mat_gel": float(n)}, recipes)
		var w := float(p.get("total_work", 0.0))
		var lin := float(p.get("linear_work", 0.0))
		var sr := float(p.get("time_saved_ratio", 0.0))
		works.append(w)
		saved.append(sr)
		if n == 1:
			_check(_approx(w, lin) and _approx(sr, 0.0), "1 batch has total_work == linear_work and time_saved_ratio == 0")
		else:
			_check(w < lin and sr > 0.0 and sr < 1.0,
				"%d batches uses strictly sub-linear work (w=%.2f < lin=%.2f, saved=%.1f%%)" % [n, w, lin, sr * 100.0])

	var d1 := works[1] - works[0]
	var d2 := works[2] - works[1]
	var d3 := works[3] - works[2]
	_check(works[0] < works[1] and works[1] < works[2] and works[2] < works[3],
		"total_work is strictly increasing with batch count")
	_check(d1 > d2 and d2 > d3 and d3 > 0.0,
		"Marginal work per batch strictly decreases (d1=%.2f > d2=%.2f > d3=%.2f > 0)" % [d1, d2, d3])
	_check(saved[1] < saved[2] and saved[2] < saved[3],
		"time_saved_ratio increases monotonically with batch count")


func _test_brewing_live_preview_ui() -> void:
	var ui := BrewingMinigame.new()
	root.add_child(ui)
	await process_frame

	var inv := Inventory.new()
	ui.inventory = inv
	ui._active_inputs = [
		ItemInstance.new("mat_crystal"),
		ItemInstance.new("mat_pebble"),
		ItemInstance.new("mat_night_frost_fruit"),
		ItemInstance.new("mat_wood"),
	]
	ui._evaluate_active_inputs_recipe()
	ui._refresh_recipe_preview()
	await process_frame

	_check(ui._mix_preview_panel != null and ui._mix_preview_panel.visible,
		"Live mix preview panel is visible when active inputs are present")
	_check("碎晶浆" in ui._mix_preview_breakdown_lbl.text and "夜霜汁" in ui._mix_preview_breakdown_lbl.text,
		"Breakdown label lists matched reactions (%s)" % ui._mix_preview_breakdown_lbl.text)
	_check(ui._mix_preview_leftover_lbl.visible and "朽木" in ui._mix_preview_leftover_lbl.text,
		"Leftover label highlights unreacted mat_wood (%s)" % ui._mix_preview_leftover_lbl.text)
	_check(ui._mix_preview_props_rows.get_child_count() >= 2,
		"Expected concentration bars render for damage_strength and frost (rows=%d)" % ui._mix_preview_props_rows.get_child_count())
	_check(ui._mix_preview_effort_lbl.visible and "省时" in ui._mix_preview_effort_lbl.text,
		"Effort label displays batch time-saving hint (%s)" % ui._mix_preview_effort_lbl.text)

	ui.queue_free()
	await process_frame
