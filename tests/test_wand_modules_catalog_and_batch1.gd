extends SceneTree

const _WandModuleCatalog := preload("res://scripts/systems/wand_module_catalog.gd")
const _WandBolt := preload("res://scripts/world/wand_bolt.gd")
const _PixelIcons := preload("res://scripts/ui/pixel_icons.gd")
const _Mixture := preload("res://scripts/data/mixture.gd")

var _failures: int = 0
var _checks: int = 0


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		printerr("FAIL: ", label)


func _approx(a: float, b: float, eps: float = 0.001) -> bool:
	return absf(a - b) <= eps


func _initialize() -> void:
	ItemDatabase.ensure_init()
	_run_all.call_deferred()


func _run_all() -> void:
	_test_catalog_and_database_integrity()
	_test_batch1_effect_ops()
	_test_batch1_assembly_and_consumption()
	_test_purify_routing()
	_test_unified_recovery()

	print("test_wand_modules_catalog_and_batch1: checks=%d failures=%d" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


# =============================================================================
# Helpers
# =============================================================================

func _make_single_inlet_wand(mid_modules: Array[String], contents: Dictionary = {"water": 1.0}, distilled: Dictionary = {}) -> ItemInstance:
	var wand := ItemInstance.new("simple_wand", 1, 100.0)
	var asm := WandAssembly.ensure_assembly(wand)
	asm["grid_w"] = maxi(3, mid_modules.size() + 1)
	asm["grid_h"] = 3
	asm["inlets"] = [
		{"col": 0, "row": 1, "side": "left", "bottle": null},
	]
	asm["outlet_rows"] = [0, 1, 2]
	asm["modules"] = []
	var bottle := ItemInstance.new("glass_vial", 1, 100.0)
	bottle.add_mixture(contents)
	if not distilled.is_empty():
		bottle.states[ItemInstance.DISTILLED_EFFECTS_STATE] = distilled.duplicate(true)
	WandAssembly.set_inlet_bottle(wand, bottle, 0)
	for i in range(mid_modules.size()):
		WandAssembly.place_module(wand, mid_modules[i], i, 1, 0)
	var grid_w := int(asm["grid_w"])
	for c in range(mid_modules.size(), grid_w):
		WandAssembly.place_module(wand, "pipe_straight", c, 1, 0)
	return wand


func _test_purify_routing() -> void:
	for connected in [false, true]:
		var wand := _make_single_inlet_wand(["pipe_tee"], {"bubble_water": 1.0})
		WandAssembly.place_module(wand, "pipe_elbow", 0, 0, 2)
		WandAssembly.place_module(wand, "mod_purify", 1, 0, 0)
		if connected:
			WandAssembly.place_module(wand, "pipe_straight", 2, 0, 0)
		var circuit := WandAssembly.evaluate_circuit(wand)
		_check(circuit.lit_cells.has("1,0") == connected, "purifier lights only on a complete branch")
		_check(circuit.structural_cells.has("1,0") == connected, "preview excludes dangling purifier")
		var inv := Inventory.new()
		inv.main_hand_item = wand
		var cast := inv.take_wand_cast()
		inv.free()
		_check(cast.ok, "main route remains usable")
		if not cast.ok:
			continue
		_check(cast.cast_plan.deliveries.size() == (2 if connected else 1), "only complete routes fire")
		for delivery in cast.cast_plan.deliveries:
			_check(_approx(delivery.flow_ratio, 0.5 if connected else 1.0), "dangling purifier cannot divert flow")
			var payload := WandAssembly.build_delivery_payload(delivery, cast.samples_by_inlet, cast.contexts_by_inlet)
			var profile := _WandBolt.cast_profile(payload.sample, false, payload.effect_context, delivery)
			if delivery.row == 0:
				_check(profile.effects.size() == 1 and profile.effects.has("wet"), "connected branch purifies")
			else:
				_check(profile.effects.has("adhesion") and profile.effects.has("wet"), "main shot retains mixed effects")


func _make_multi_inlet_wand(inlet_rows: Array[int], grid_w: int = 3, grid_h: int = 3) -> ItemInstance:
	var wand := ItemInstance.new("simple_wand", 1, 100.0)
	var asm := WandAssembly.ensure_assembly(wand)
	asm["grid_w"] = grid_w
	asm["grid_h"] = grid_h
	var inlets: Array = []
	for r in inlet_rows:
		inlets.append({"col": 0, "row": r, "side": "left", "bottle": null})
	asm["inlets"] = inlets
	asm["outlet_rows"] = []
	for r in range(grid_h):
		(asm["outlet_rows"] as Array).append(r)
	asm["modules"] = []
	return wand


func _spec_ops(module_id: String) -> Array:
	var spec := WandAssembly.get_module_spec(module_id)
	var ops: Variant = spec.get("effect_ops", [])
	return (ops as Array).duplicate(true) if ops is Array else []


# =============================================================================
# 1. Catalog & Database Integrity
# =============================================================================

func _test_catalog_and_database_integrity() -> void:
	var catalog_specs: Dictionary = _WandModuleCatalog.get_module_specs()
	var catalog_items: Array[Dictionary] = _WandModuleCatalog.get_item_entries()
	var starter_ids: Array[String] = []
	for k in WandAssembly.MODULE_SPECS.keys():
		starter_ids.append(String(k))

	_check(starter_ids.size() == 8, "8 starter modules in WandAssembly.MODULE_SPECS (got %d)" % starter_ids.size())
	_check(catalog_specs.size() == 50, "50 catalog modules in WandModuleCatalog.get_module_specs() (got %d)" % catalog_specs.size())
	_check(catalog_items.size() == 50, "50 catalog items in WandModuleCatalog.get_item_entries() (got %d)" % catalog_items.size())

	var all_module_ids: Array[String] = []
	var seen_ids: Dictionary = {}
	for id in starter_ids:
		seen_ids[id] = true
		all_module_ids.append(id)
	for entry in catalog_items:
		var id := String(entry.get("id", ""))
		_check(not seen_ids.has(id), "catalog module '%s' does not duplicate a starter or earlier module" % id)
		seen_ids[id] = true
		all_module_ids.append(id)

	_check(all_module_ids.size() == 58, "total unique wand modules == 58 (got %d)" % all_module_ids.size())

	var rarity_counts := {
		_WandModuleCatalog.RARITY_CRAFTABLE: 0,
		_WandModuleCatalog.RARITY_COMMON: 0,
		_WandModuleCatalog.RARITY_UNCOMMON: 0,
		_WandModuleCatalog.RARITY_RARE: 0,
	}
	var craftable_ids: Array[String] = []
	var rare_ids: Array[String] = []

	for id in all_module_ids:
		_check(WandAssembly.is_valid_module_id(id), "WandAssembly.is_valid_module_id('%s') is true" % id)
		var def := ItemDatabase.get_item(id)
		_check(def != null, "ItemDatabase.get_item('%s') is non-null" % id)
		if def != null:
			_check(def.category == "wand_module", "ItemDatabase item '%s' has category 'wand_module'" % id)
		var r := _WandModuleCatalog.get_rarity(id)
		_check(rarity_counts.has(r), "module '%s' has valid rarity '%s'" % [id, r])
		if rarity_counts.has(r):
			rarity_counts[r] = int(rarity_counts[r]) + 1
		if r == _WandModuleCatalog.RARITY_CRAFTABLE:
			craftable_ids.append(id)
		elif r == _WandModuleCatalog.RARITY_RARE:
			rare_ids.append(id)

	_check(int(rarity_counts[_WandModuleCatalog.RARITY_CRAFTABLE]) == 6, "6 craftable modules (got %d)" % int(rarity_counts[_WandModuleCatalog.RARITY_CRAFTABLE]))
	_check(int(rarity_counts[_WandModuleCatalog.RARITY_COMMON]) == 17, "17 common modules (got %d)" % int(rarity_counts[_WandModuleCatalog.RARITY_COMMON]))
	_check(int(rarity_counts[_WandModuleCatalog.RARITY_UNCOMMON]) == 22, "22 uncommon modules (got %d)" % int(rarity_counts[_WandModuleCatalog.RARITY_UNCOMMON]))
	_check(int(rarity_counts[_WandModuleCatalog.RARITY_RARE]) == 13, "13 rare modules (got %d)" % int(rarity_counts[_WandModuleCatalog.RARITY_RARE]))

	for cid in ["pipe_straight", "pipe_elbow", "pipe_tee", "pipe_cross", "coupler_dual"]:
		_check(craftable_ids.has(cid), "craftable list contains '%s'" % cid)
	_check(rare_ids.has("mod_ash"), "rare list contains 'mod_ash'")

	# Craft recipes for pipe_cross and coupler_dual
	var r_cross := ItemDatabase.get_recipe("craft_pipe_cross")
	_check(not r_cross.is_empty(), "recipe 'craft_pipe_cross' exists")
	_check(String(r_cross.get("output_id", "")) == "pipe_cross", "'craft_pipe_cross' outputs 'pipe_cross'")
	var r_dual := ItemDatabase.get_recipe("craft_coupler_dual")
	_check(not r_dual.is_empty(), "recipe 'craft_coupler_dual' exists")
	_check(String(r_dual.get("output_id", "")) == "coupler_dual", "'craft_coupler_dual' outputs 'coupler_dual'")

	# Pixel icons for all 44 catalog modules
	for entry in catalog_items:
		var id := String(entry.get("id", ""))
		var tex := _PixelIcons.get_icon(id)
		_check(tex != null, "PixelIcons.get_icon('%s') is non-null" % id)
		if tex != null:
			var sz := tex.get_size()
			_check(int(sz.x) == 16 and int(sz.y) == 16, "PixelIcons.get_icon('%s') is 16x16 (got %dx%d)" % [id, int(sz.x), int(sz.y)])


# =============================================================================
# 2. Batch 1 effect_ops in WandBolt.cast_profile()
# =============================================================================

func _test_batch1_effect_ops() -> void:
	var dmg_sample := {"magic_glycerin": 0.10} # damage_strength: 1.0, burning: 1.0 -> raw 0.10 each
	var water_sample := {"water": 0.10} # wet: 1.0 -> raw 0.10

	# mod_pressurize: 1.25x damage only if damage present; 0 on non-damage water
	var base_dmg := _WandBolt.cast_profile(dmg_sample, false)
	var press_dmg := _WandBolt.cast_profile(dmg_sample, false, {}, {"effect_ops": _spec_ops("mod_pressurize")})
	_check(_approx(float(press_dmg.effects.get("damage_strength", 0.0)), float(base_dmg.effects.get("damage_strength", 0.0)) * 1.25),
		"mod_pressurize scales damage_strength by 1.25x when present")
	_check(_approx(float(press_dmg.effects.get("burning", 0.0)), float(base_dmg.effects.get("burning", 0.0))),
		"mod_pressurize leaves burning unchanged")
	var press_water := _WandBolt.cast_profile(water_sample, false, {}, {"effect_ops": _spec_ops("mod_pressurize")})
	_check(float(press_water.effects.get("damage_strength", 0.0)) == 0.0,
		"mod_pressurize adds 0 damage on non-damage water")

	# mod_double_dmg: 2.0x damage
	var dbl_dmg := _WandBolt.cast_profile(dmg_sample, false, {}, {"effect_ops": _spec_ops("mod_double_dmg")})
	_check(_approx(float(dbl_dmg.effects.get("damage_strength", 0.0)), float(base_dmg.effects.get("damage_strength", 0.0)) * 2.0),
		"mod_double_dmg scales damage_strength by 2.0x")
	_check(_approx(float(dbl_dmg.effects.get("burning", 0.0)), float(base_dmg.effects.get("burning", 0.0))),
		"mod_double_dmg leaves burning unchanged")

	# mod_concentrate: 1.5x all channels
	var conc := _WandBolt.cast_profile(dmg_sample, false, {}, {"effect_ops": _spec_ops("mod_concentrate")})
	_check(_approx(float(conc.effects.get("damage_strength", 0.0)), float(base_dmg.effects.get("damage_strength", 0.0)) * 1.5),
		"mod_concentrate scales damage_strength by 1.5x")
	_check(_approx(float(conc.effects.get("burning", 0.0)), float(base_dmg.effects.get("burning", 0.0)) * 1.5),
		"mod_concentrate scales burning by 1.5x")

	# mod_purify: keeps only highest concentration channel
	var mix_sample := {"bubble_water": 0.10} # wet: 0.50, damage_strength: 0.35, adhesion: 0.20
	var purified := _WandBolt.cast_profile(mix_sample, false, {}, {"effect_ops": _spec_ops("mod_purify")})
	_check(purified.effects.size() == 1 and purified.effects.has("wet"),
		"mod_purify keeps only highest concentration channel (wet)")
	_check(_approx(float(purified.effects.get("wet", 0.0)), 0.072),
		"mod_purify reclaims 40% into wet magnitude (0.072)")

	# mod_loan: +50% damage + +100% recovery directly, even on plain water
	var loan_water := _WandBolt.cast_profile(water_sample, false, {}, {"effect_ops": _spec_ops("mod_loan")})
	_check(_approx(float(loan_water.effects.get("damage_strength", 0.0)), 0.5 * 0.10 * _WandBolt.DIRECT_DAMAGE_MULTIPLIER),
		"mod_loan adds +50% damage_strength on plain water (with direct damage mult)")
	_check(_approx(float(loan_water.effects.get("heal_fraction", 0.0)), 1.0 * 0.10),
		"mod_loan adds +100% recovery on plain water")

	# mod_chaos: adds +50% of a valid alchemical property
	seed(12345)
	var chaos_prof := _WandBolt.cast_profile(water_sample, false, {}, {"effect_ops": _spec_ops("mod_chaos")})
	var added_valid := false
	for ch in _WandBolt.CHAOS_CHANNELS:
		var expected_base := 0.10 if ch == "wet" else 0.0
		var actual := float(chaos_prof.effects.get(ch, 0.0))
		if ch == "damage_strength":
			if _approx(actual, 0.5 * 0.10 * _WandBolt.DIRECT_DAMAGE_MULTIPLIER):
				added_valid = true
				break
		elif _approx(actual, expected_base + 0.5 * 0.10):
			added_valid = true
			break
	_check(added_valid, "mod_chaos adds +50% of a valid alchemical channel in CHAOS_CHANNELS")

	# mod_homing: adds +30% homing
	var homing_prof := _WandBolt.cast_profile(water_sample, false, {}, {"effect_ops": _spec_ops("mod_homing")})
	_check(_approx(float(homing_prof.effects.get("homing", 0.0)), 0.30 * 0.10),
		"mod_homing adds +30% homing")

	# mod_purity_res: 1.65x when 1 property (ignoring <1% trace); 1.0x when 2 properties >= 1%
	var purity_trace_ctx := {ItemInstance.DISTILLED_EFFECTS_STATE: {"frost": 0.80, "wet": 0.005}}
	var purity_pass := _WandBolt.cast_profile(water_sample, false, purity_trace_ctx, {"effect_ops": _spec_ops("mod_purity_res")})
	_check(_approx(float(purity_pass.effects.get("frost", 0.0)), 0.80 * 0.10 * 1.65),
		"mod_purity_res applies 1.65x when 1 significant property (ignoring <1% trace)")
	var purity_two_ctx := {ItemInstance.DISTILLED_EFFECTS_STATE: {"frost": 0.80, "wet": 0.02}}
	var purity_fail := _WandBolt.cast_profile(water_sample, false, purity_two_ctx, {"effect_ops": _spec_ops("mod_purity_res")})
	_check(_approx(float(purity_fail.effects.get("frost", 0.0)), 0.80 * 0.10),
		"mod_purity_res applies 1.0x when 2 properties >= 1%")

	# mod_cocktail_res: +15% per property >= 15%; ignores <15% trace so 1% spike cannot exploit
	var cocktail_ctx := {ItemInstance.DISTILLED_EFFECTS_STATE: {
		"frost": 0.40,
		"burning": 0.30,
		"wet": 0.20,
		"adhesion": 0.01,
		"shock": 0.10,
	}}
	var cocktail_prof := _WandBolt.cast_profile(water_sample, false, cocktail_ctx, {"effect_ops": _spec_ops("mod_cocktail_res")})
	# Exactly 3 properties >= 15% => 1.0 + 3 * 0.15 = 1.45x
	_check(_approx(float(cocktail_prof.effects.get("frost", 0.0)), 0.40 * 0.10 * 1.45),
		"mod_cocktail_res gives 1.45x for 3 properties >= 15% and ignores 1%/10% traces")
	var cocktail_trace_only_ctx := {ItemInstance.DISTILLED_EFFECTS_STATE: {"frost": 0.50, "wet": 0.01}}
	var cocktail_one := _WandBolt.cast_profile(water_sample, false, cocktail_trace_only_ctx, {"effect_ops": _spec_ops("mod_cocktail_res")})
	# Only 1 property >= 15% => 1.15x (not 1.30x)
	_check(_approx(float(cocktail_one.effects.get("frost", 0.0)), 0.50 * 0.10 * 1.15),
		"mod_cocktail_res ignores 1% spike (1.15x, not 1.30x)")

	# Conversions
	# mod_conv_wet_frost: wet -> frost
	var c_wf := _WandBolt.cast_profile(water_sample, false, {}, {"effect_ops": _spec_ops("mod_conv_wet_frost")})
	_check(not c_wf.effects.has("wet") and _approx(float(c_wf.effects.get("frost", 0.0)), 0.10),
		"mod_conv_wet_frost converts wet -> frost")

	# mod_conv_adh_flam: adhesion -> flammable
	var adh_sample := {"adhesion_juice": 0.10}
	var c_af := _WandBolt.cast_profile(adh_sample, false, {}, {"effect_ops": _spec_ops("mod_conv_adh_flam")})
	_check(_approx(c_af.effects.adhesion, 0.05) and _approx(float(c_af.effects.get("flammable", 0.0)), 0.115),
		"mod_conv_adh_flam converts adhesion -> flammable")

	# mod_conv_flam_burn: flammable -> burning
	var flam_sample := {"fuel": 0.10}
	var c_fb := _WandBolt.cast_profile(flam_sample, false, {}, {"effect_ops": _spec_ops("mod_conv_flam_burn")})
	_check(not c_fb.effects.has("flammable") and _approx(float(c_fb.effects.get("burning", 0.0)), 0.16),
		"mod_conv_flam_burn converts flammable -> burning")
	_check(bool(c_fb.fire), "mod_conv_flam_burn sets profile.fire = true")

	# Chained conversion: adhesion -> flammable -> burning
	var chained_ops := _spec_ops("mod_conv_adh_flam") + _spec_ops("mod_conv_flam_burn")
	var c_chain := _WandBolt.cast_profile(adh_sample, false, {}, {"effect_ops": chained_ops})
	_check(_approx(c_chain.effects.adhesion, 0.05) and not c_chain.effects.has("flammable") and _approx(float(c_chain.effects.get("burning", 0.0)), 0.1825),
		"chained mod_conv_adh_flam + mod_conv_flam_burn converts adhesion -> flammable -> burning")

	# mod_conv_burn_shock: burning -> shock
	var burn_sample := {"burning_juice": 0.10} # burning: 0.50 -> 0.05
	var c_bs := _WandBolt.cast_profile(burn_sample, false, {}, {"effect_ops": _spec_ops("mod_conv_burn_shock")})
	_check(not c_bs.effects.has("burning") and _approx(float(c_bs.effects.get("shock", 0.0)), 0.05),
		"mod_conv_burn_shock converts burning -> shock")

	# mod_conv_heal_dmg: recovery <-> damage_strength swap
	var swap_ctx := {ItemInstance.DISTILLED_EFFECTS_STATE: {"recovery": 0.80, "damage_strength": 0.30}}
	var c_swap := _WandBolt.cast_profile(water_sample, false, swap_ctx, {"effect_ops": _spec_ops("mod_conv_heal_dmg")})
	_check(_approx(float(c_swap.effects.get("heal_fraction", 0.0)), 0.30 * 0.10),
		"mod_conv_heal_dmg swaps damage_strength -> recovery")
	_check(_approx(float(c_swap.effects.get("damage_strength", 0.0)), 0.80 * 0.10 * _WandBolt.DIRECT_DAMAGE_MULTIPLIER),
		"mod_conv_heal_dmg swaps recovery -> damage_strength")

	# mod_conv_agi_grav: agility -> gravity
	var agi_ctx := {ItemInstance.DISTILLED_EFFECTS_STATE: {"agility": 0.75}}
	var c_ag := _WandBolt.cast_profile(water_sample, false, agi_ctx, {"effect_ops": _spec_ops("mod_conv_agi_grav")})
	_check(not c_ag.effects.has("agility") and _approx(float(c_ag.effects.get("gravity", 0.0)), 0.75 * 0.10),
		"mod_conv_agi_grav converts agility -> gravity")

	# mod_ash: all properties summed into equal burning + damage_strength
	var ash_ctx := {ItemInstance.DISTILLED_EFFECTS_STATE: {"wet": 0.40, "frost": 0.30, "adhesion": 0.20}}
	var c_ash := _WandBolt.cast_profile(water_sample, false, ash_ctx, {"effect_ops": _spec_ops("mod_ash")})
	var expected_sum := (0.40 + 0.30 + 0.20) * 0.10
	_check(c_ash.effects.size() == 2 and c_ash.effects.has("burning") and c_ash.effects.has("damage_strength"),
		"mod_ash replaces all channels with only burning and damage_strength")
	_check(_approx(float(c_ash.effects.get("burning", 0.0)), expected_sum),
		"mod_ash burning equals sum of all input properties")
	_check(_approx(float(c_ash.effects.get("damage_strength", 0.0)), expected_sum * _WandBolt.DIRECT_DAMAGE_MULTIPLIER),
		"mod_ash damage_strength equals sum of all input properties (with direct damage mult)")


# =============================================================================
# 3. Batch 1 WandAssembly & Consumption Mechanics
# =============================================================================

func _test_batch1_assembly_and_consumption() -> void:
	# --- pipe_cross 4-way connectivity and merging ---
	var w_cross := _make_multi_inlet_wand([0, 1, 2], 3, 3)
	for i in range(3):
		var b := ItemInstance.new("glass_vial", 1, 100.0)
		b.add_mixture({"water": 1.0})
		WandAssembly.set_inlet_bottle(w_cross, b, i)
	# Row 0: (0,0) straight -> (1,0) elbow rot 3 (LEFT, DOWN) -> (1,1) cross
	# Row 1: (0,1) straight -> (1,1) cross
	# Row 2: (0,2) straight -> (1,2) elbow rot 0 (LEFT, UP) -> (1,1) cross
	# Outlet: (1,1) cross -> (2,1) straight -> outlet 1
	WandAssembly.place_module(w_cross, "pipe_straight", 0, 0, 0)
	WandAssembly.place_module(w_cross, "pipe_elbow", 1, 0, 3)
	WandAssembly.place_module(w_cross, "pipe_straight", 0, 1, 0)
	WandAssembly.place_module(w_cross, "pipe_straight", 0, 2, 0)
	WandAssembly.place_module(w_cross, "pipe_elbow", 1, 2, 0)
	WandAssembly.place_module(w_cross, "pipe_cross", 1, 1, 0)
	WandAssembly.place_module(w_cross, "pipe_straight", 2, 1, 0)

	var eval_cross := WandAssembly.evaluate_circuit(w_cross)
	var cross_deliveries: Array = (eval_cross.get("cast_plan", {}) as Dictionary).get("deliveries", [])
	_check(cross_deliveries.size() == 1, "pipe_cross merges 3 inlets into 1 outlet stream")
	if cross_deliveries.size() == 1:
		var d_cross: Dictionary = cross_deliveries[0]
		_check(int(d_cross.get("merged_count", 0)) == 3, "pipe_cross merged_count == 3")
		var in_idx: Array = d_cross.get("inlet_indices", [])
		_check(in_idx.size() == 3, "pipe_cross stream carries all 3 inlet indices")

	# Also verify pipe_cross 4-way split (1 inlet -> 3 outlets via UP, RIGHT, DOWN)
	var w_cross_split := _make_multi_inlet_wand([1], 3, 3)
	var b_cs := ItemInstance.new("glass_vial", 1, 100.0)
	b_cs.add_mixture({"water": 1.0})
	WandAssembly.set_inlet_bottle(w_cross_split, b_cs, 0)
	WandAssembly.place_module(w_cross_split, "pipe_straight", 0, 1, 0)
	WandAssembly.place_module(w_cross_split, "pipe_cross", 1, 1, 0)
	WandAssembly.place_module(w_cross_split, "pipe_elbow", 1, 0, 2) # RIGHT, DOWN
	WandAssembly.place_module(w_cross_split, "pipe_straight", 2, 0, 0)
	WandAssembly.place_module(w_cross_split, "pipe_straight", 2, 1, 0)
	WandAssembly.place_module(w_cross_split, "pipe_elbow", 1, 2, 1) # UP, RIGHT
	WandAssembly.place_module(w_cross_split, "pipe_straight", 2, 2, 0)
	var eval_cs := WandAssembly.evaluate_circuit(w_cross_split)
	var cs_deliveries: Array = (eval_cs.get("cast_plan", {}) as Dictionary).get("deliveries", [])
	_check(cs_deliveries.size() == 3, "pipe_cross 4-way connectivity splits 1 inlet to 3 outlets")

	# --- mod_high_flow: 2x dose & 0.5x speed ---
	var eval_hf := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_high_flow"]))
	var d_hf: Dictionary = (eval_hf["cast_plan"]["deliveries"] as Array)[0]
	_check(_approx(float(d_hf["dose_units"]), 0.20), "mod_high_flow doubles dose_units (0.10 -> 0.20)")
	_check(_approx(float(d_hf["kinematics"]["speed_mult"]), 0.5), "mod_high_flow halves speed_mult (0.5)")

	# --- mod_throttle: 0.5x cd, 0.55x dose, 1.0x range ---
	var eval_th := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_throttle"]))
	var plan_th: Dictionary = eval_th["cast_plan"]
	var d_th: Dictionary = (plan_th["deliveries"] as Array)[0]
	_check(_approx(float(plan_th["cooldown_mult"]), 0.5), "mod_throttle sets cooldown_mult == 0.5")
	_check(_approx(float(d_th["dose_units"]), 0.055), "mod_throttle sets dose_units == 0.055")
	_check(_approx(float(d_th["kinematics"]["range_mult"]), 1.0), "mod_throttle sets range_mult == 1.0")

	# --- mod_delay_025: +0.25s delay ---
	var eval_del := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_delay_025"]))
	var d_del: Dictionary = (eval_del["cast_plan"]["deliveries"] as Array)[0]
	_check(_approx(float(d_del["delay_s"]), 0.25), "mod_delay_025 sets delay_s == 0.25")

	# --- mod_charge: +0.0s delay, 1.0x speed, 1.0x potency ---
	var eval_chg := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_charge"]))
	var d_chg: Dictionary = (eval_chg["cast_plan"]["deliveries"] as Array)[0]
	_check(_approx(float(d_chg["delay_s"]), 0.0), "mod_charge sets delay_s == 0.0")
	_check(_approx(float(d_chg["kinematics"]["speed_mult"]), 1.0), "mod_charge sets speed_mult == 1.0")
	_check(_approx(float(d_chg["potency_mult"]), 1.0), "mod_charge sets potency_mult == 1.0")

	# --- mod_heavy_hit: 0.65x speed, +100% gust, 1.5x damage ---
	var eval_hh := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_heavy_hit"], {"magic_glycerin": 1.0}))
	var d_hh: Dictionary = (eval_hh["cast_plan"]["deliveries"] as Array)[0]
	_check(_approx(float(d_hh["kinematics"]["speed_mult"]), 0.65), "mod_heavy_hit sets speed_mult == 0.65")
	var hh_prof := _WandBolt.cast_profile({"magic_glycerin": 0.10}, false, {}, d_hh)
	var base_mg := _WandBolt.cast_profile({"magic_glycerin": 0.10}, false)
	_check(_approx(float(hh_prof.effects.get("gust", 0.0)), 1.0 * 0.10), "mod_heavy_hit adds +100% gust")
	_check(_approx(float(hh_prof.effects.get("damage_strength", 0.0)), float(base_mg.effects.get("damage_strength", 0.0)) * 1.5),
		"mod_heavy_hit scales damage_strength by 1.5x")

	# --- mod_rocket: recoil >= 7.5, +15% damage, +15% gust ---
	var eval_rkt := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_rocket"]))
	var plan_rkt: Dictionary = eval_rkt["cast_plan"]
	var d_rkt: Dictionary = (plan_rkt["deliveries"] as Array)[0]
	_check(float(plan_rkt["recoil"]) >= 7.5 - 0.001, "mod_rocket sets cast_plan recoil >= 7.5 (got %.2f)" % float(plan_rkt["recoil"]))
	var rkt_prof := _WandBolt.cast_profile({"water": 0.10}, false, {}, d_rkt)
	_check(_approx(float(rkt_prof.effects.get("damage_strength", 0.0)), 0.15 * 0.10 * _WandBolt.DIRECT_DAMAGE_MULTIPLIER),
		"mod_rocket adds +15% damage_strength")
	_check(_approx(float(rkt_prof.effects.get("gust", 0.0)), 0.15 * 0.10),
		"mod_rocket adds +15% gust")

	# --- mod_pierce: +1 pierce ---
	var eval_pr := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_pierce"]))
	var d_pr: Dictionary = (eval_pr["cast_plan"]["deliveries"] as Array)[0]
	_check(int(d_pr["pierce_count"]) == 1 and int(d_pr["kinematics"]["pierce"]) == 1,
		"mod_pierce grants +1 pierce")

	# One full-strength main shot, including when two prisms share the same path.
	var wand_sc := _make_single_inlet_wand(["mod_scatter", "mod_scatter", "mod_aftershock"], {"bubble_water": 3.0})
	var eval_sc := WandAssembly.evaluate_circuit(wand_sc)
	var sc_deliveries: Array = eval_sc.cast_plan.deliveries
	_check(sc_deliveries.size() == 3, "mod_scatter adds just two companion bolts")
	_check(_approx(eval_sc.total_dose_per_shot, 0.10), "companion and aftershock draw no extra liquid")
	var drawn := WandAssembly.consume_plan_from_bottles(wand_sc, eval_sc.cast_plan)
	_check(_approx(WandAssembly.get_total_liquid_units(wand_sc), 2.90), "one real dose removed")
	if sc_deliveries.size() == 3:
		for i in 3:
			var d: Dictionary = sc_deliveries[i]
			var payload := WandAssembly.build_delivery_payload(d, drawn.samples_by_inlet, drawn.contexts_by_inlet)
			var profile := _WandBolt.cast_profile(payload.sample, false, payload.effect_context, d)
			_check(_approx(d.angle_offset_deg, [0.0, -8.0, 8.0][i]), "companion spread %d" % i)
			_check(_approx(profile.effects.damage_strength, 0.105 if i == 0 else 0.021), "companion damage %d" % i)
			_check(d.triggers.get("on_hit", []).size() == (1 if i == 0 else 0), "only main bolt triggers aftershock")

	var inv := Inventory.new()
	inv.main_hand_item = _make_single_inlet_wand(["mod_ambush", "mod_ambush"], {"bubble_water": 2.0})
	var opening := inv.take_wand_cast()
	_check(_approx(opening.streams[0].power_scale, 1.8), "first shot charged, no stacking")
	inv._physics_process(2.4)
	inv._wand_ready_at_ms = 0
	var follow := inv.take_wand_cast()
	_check(_approx(follow.streams[0].power_scale, 1.0), "follow-up shot unchanged")
	inv._physics_process(2.5)
	inv._wand_ready_at_ms = 0
	var recharged := inv.take_wand_cast()
	_check(_approx(recharged.streams[0].power_scale, 1.8), "recharged after 2.5 seconds")
	inv.free()

	# --- mod_blood_amp & mod_blood_overdrive: self_damage aggregated on cast plan ---
	var eval_ba := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_blood_amp"]))
	_check(_approx(float(eval_ba["cast_plan"]["self_damage"]), 0.012), "mod_blood_amp self_damage == 0.012")
	var eval_bo := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_blood_overdrive"]))
	_check(_approx(float(eval_bo["cast_plan"]["self_damage"]), 0.022), "mod_blood_overdrive self_damage == 0.022")
	var eval_both_blood := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_blood_amp", "mod_blood_overdrive"]))
	_check(_approx(float(eval_both_blood["cast_plan"]["self_damage"]), 0.034),
		"mod_blood_amp + mod_blood_overdrive aggregates self_damage to 0.034")

	# --- mod_blood_brew: consume_mult = 0.5 (bottle loses half liquid while delivered effect stays 100%) ---
	var w_bb := _make_single_inlet_wand(["mod_blood_brew"], {"frost_juice": 1.0})
	var eval_bb := WandAssembly.evaluate_circuit(w_bb)
	var plan_bb: Dictionary = eval_bb["cast_plan"]
	var d_bb: Dictionary = (plan_bb["deliveries"] as Array)[0]
	_check(_approx(float(d_bb["consume_mult"]), 0.5), "mod_blood_brew sets consume_mult == 0.5")
	_check(_approx(float(d_bb["dose_units"]), 0.10), "mod_blood_brew preserves delivered dose_units == 0.10")
	_check(_approx(float(d_bb["consume_dose_units"]), 0.05), "mod_blood_brew halves consume_dose_units == 0.05")
	var before_bb := WandAssembly.get_total_liquid_units(w_bb)
	var consumed_bb := WandAssembly.consume_plan_from_bottles(w_bb, plan_bb)
	var after_bb := WandAssembly.get_total_liquid_units(w_bb)
	_check(_approx(before_bb - after_bb, 0.05), "mod_blood_brew bottle loses only 0.05 liquid (50%)")
	var payload_bb := WandAssembly.build_delivery_payload(d_bb, consumed_bb["samples_by_inlet"], consumed_bb["contexts_by_inlet"])
	_check(_approx(_Mixture.total(payload_bb["sample"]), 0.10), "mod_blood_brew delivered payload stays 100% (0.10 units)")

	# --- mod_nutrient_reflux: consumes recovery linearly; 100% -> 50% save & erased; 1% -> ~0.5% save ---
	var w_ref_full := _make_single_inlet_wand(["mod_nutrient_reflux"], {"water": 1.0}, {"recovery": 1.0, "frost": 0.5})
	var eval_ref_full := WandAssembly.evaluate_circuit(w_ref_full)
	var plan_ref_full: Dictionary = eval_ref_full["cast_plan"]
	var d_ref_full: Dictionary = (plan_ref_full["deliveries"] as Array)[0]
	_check(_approx(float(d_ref_full["consume_dose_units"]), 0.05),
		"mod_nutrient_reflux with 100% recovery saves 50% bottle draw (consume_dose_units == 0.05)")
	_check(_approx(float(d_ref_full.get("reflux_save_ratio", 0.0)), 0.50),
		"mod_nutrient_reflux with 100% recovery reports reflux_save_ratio == 0.50")
	var before_rf := WandAssembly.get_total_liquid_units(w_ref_full)
	var consumed_rf := WandAssembly.consume_plan_from_bottles(w_ref_full, plan_ref_full)
	var after_rf := WandAssembly.get_total_liquid_units(w_ref_full)
	_check(_approx(before_rf - after_rf, 0.05), "mod_nutrient_reflux bottle actually loses 0.05 units")
	var payload_rf := WandAssembly.build_delivery_payload(d_ref_full, consumed_rf["samples_by_inlet"], consumed_rf["contexts_by_inlet"])
	var prof_rf := _WandBolt.cast_profile(payload_rf["sample"], false, payload_rf["effect_context"], d_ref_full)
	_check(not prof_rf.effects.has("heal_fraction") and not prof_rf.effects.has("recovery"), "mod_nutrient_reflux erases recovery from delivered effects")
	_check(_approx(float(prof_rf.effects.get("frost", 0.0)), 0.5 * 0.10), "mod_nutrient_reflux preserves other effects (frost) at 100%")

	var w_ref_trace := _make_single_inlet_wand(["mod_nutrient_reflux"], {"water": 1.0}, {"recovery": 0.01, "frost": 0.5})
	var eval_ref_trace := WandAssembly.evaluate_circuit(w_ref_trace)
	var d_ref_trace: Dictionary = (eval_ref_trace["cast_plan"]["deliveries"] as Array)[0]
	_check(_approx(float(d_ref_trace.get("reflux_save_ratio", 0.0)), 0.005, 0.0005),
		"mod_nutrient_reflux with 1% recovery gives only 0.5% save (no trace exploit)")
	_check(_approx(float(d_ref_trace["consume_dose_units"]), 0.0995, 0.0005),
		"mod_nutrient_reflux with 1% recovery consumes ~0.0995 units")

	# --- mod_overload_vent: potency_mult = 1.6 and self_leak_dose > 0 ---
	var eval_ovl := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_overload_vent"]))
	var d_ovl: Dictionary = (eval_ovl["cast_plan"]["deliveries"] as Array)[0]
	_check(_approx(float(d_ovl["potency_mult"]), 1.6), "mod_overload_vent sets potency_mult == 1.6")
	_check(float(d_ovl.get("self_leak_dose", 0.0)) > 0.0, "mod_overload_vent sets self_leak_dose > 0")

	# --- mod_flame_core: single-input builtin on_hit nova (20% burning + 100% contraction), 0 extra bottle draw ---
	var w_fc := _make_single_inlet_wand(["mod_flame_core"], {"water": 1.0})
	var eval_fc := WandAssembly.evaluate_circuit(w_fc)
	var plan_fc: Dictionary = eval_fc["cast_plan"]
	var d_fc: Dictionary = (plan_fc["deliveries"] as Array)[0]
	_check(_approx(float(plan_fc["total_dose_per_shot"]), 0.10),
		"mod_flame_core adds 0 extra bottle draw (total_dose_per_shot == 0.10)")
	var fc_on_hit: Array = (d_fc.get("triggers", {}) as Dictionary).get("on_hit", [])
	_check(fc_on_hit.size() == 1, "mod_flame_core attaches 1 builtin on_hit trigger")
	if fc_on_hit.size() == 1:
		var child_fc: Dictionary = fc_on_hit[0]
		_check(String(child_fc.get("form", "")) == WandAssembly.FORM_NOVA, "mod_flame_core builtin trigger form is nova")
		var beff: Dictionary = child_fc.get("builtin_effects", {})
		_check(_approx(float(beff.get("burning", 0.0)), 0.20) and _approx(float(beff.get("contraction", 0.0)), 1.0) and _approx(float(beff.get("damage_strength", 0.0)), 0.07),
			"mod_flame_core builtin_effects has 20% burning + 100% contraction")
		_check(_approx(float(child_fc.get("consume_dose_units", -1.0)), 0.0),
			"mod_flame_core builtin trigger has 0 consume_dose_units")
		var fc_prof := _WandBolt.cast_profile({}, false, {}, child_fc)
		var bdose := float(child_fc.get("builtin_dose", 0.12))
		_check(_approx(float(fc_prof.effects.get("burning", 0.0)), 0.20 * bdose) and _approx(float(fc_prof.effects.get("contraction", 0.0)), 1.0 * bdose),
			"WandBolt.cast_profile resolves mod_flame_core builtin_effects accurately")

	# --- coupler_splash: forced nova form on inner payload ---
	var w_sp := _make_multi_inlet_wand([0, 1], 3, 3)
	var b_sp0 := ItemInstance.new("glass_vial", 1, 100.0)
	b_sp0.add_mixture({"frost_juice": 1.0})
	var b_sp1 := ItemInstance.new("glass_vial", 1, 100.0)
	b_sp1.add_mixture({"water": 1.0})
	WandAssembly.set_inlet_bottle(w_sp, b_sp0, 0) # side line on row 0
	WandAssembly.set_inlet_bottle(w_sp, b_sp1, 1) # main line on row 1
	# Side line: (0,0) nozzle_lob -> (1,0) elbow rot 3 (LEFT, DOWN) -> enters (1,1) coupler_splash from UP
	WandAssembly.place_module(w_sp, "nozzle_lob", 0, 0, 0)
	WandAssembly.place_module(w_sp, "pipe_elbow", 1, 0, 3)
	# Main line: (0,1) straight -> (1,1) coupler_splash -> (2,1) straight -> outlet 1
	WandAssembly.place_module(w_sp, "pipe_straight", 0, 1, 0)
	WandAssembly.place_module(w_sp, "coupler_splash", 1, 1, 0)
	WandAssembly.place_module(w_sp, "pipe_straight", 2, 1, 0)

	var eval_sp := WandAssembly.evaluate_circuit(w_sp)
	var sp_deliveries: Array = eval_sp["cast_plan"]["deliveries"]
	_check(sp_deliveries.size() == 1, "coupler_splash produces 1 main delivery")
	if sp_deliveries.size() == 1:
		var sp_on_hit: Array = (sp_deliveries[0].get("triggers", {}) as Dictionary).get("on_hit", [])
		_check(sp_on_hit.size() == 1, "coupler_splash attaches 1 on_hit inner payload")
		if sp_on_hit.size() == 1:
			_check(String(sp_on_hit[0].get("form", "")) == WandAssembly.FORM_NOVA,
				"coupler_splash forces inner payload form to nova (overriding nozzle_lob)")

	# --- Speed modules & Extend modules ---
	var reference := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["pipe_straight"]))
	var standard: float = reference.cast_plan.deliveries[0].dose_units
	var salvo := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_flame_burst"]))
	_check(salvo.cast_plan.deliveries.size() == 3, "Flame chamber produces three shots")
	for i in salvo.cast_plan.deliveries.size():
		var shot: Dictionary = salvo.cast_plan.deliveries[i]
		_check(_approx(shot.delay_s, i * 0.16) and _approx(shot.consume_dose_units, standard * 0.50), "Staggered shots consume 50% each")
	var pressure := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_rhino_pressure"]))
	_check(_approx(pressure.cast_plan.deliveries[0].dose_units, standard * 1.5) and _approx(pressure.cast_plan.cooldown_mult, 1.3), "Pressure chamber increases flow and cooldown")
	var tiger := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_tiger_accel"]))
	_check(_approx(tiger.cast_plan.deliveries[0].kinematics.speed_mult, 2.0), "Tiger chamber doubles bolt speed")
	_check(_approx(tiger.cast_plan.cooldown_mult, 1.30), "Tiger chamber increases cooldown by 30%")
	var eval_v1 := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_speed_up"]))
	_check(_approx(float((eval_v1["cast_plan"]["deliveries"] as Array)[0]["kinematics"]["speed_mult"]), 1.25),
		"mod_speed_up sets speed_mult == 1.25")
	var eval_v2 := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_high_speed"]))
	_check(_approx(float((eval_v2["cast_plan"]["deliveries"] as Array)[0]["kinematics"]["speed_mult"]), 1.25),
		"mod_high_speed sets speed_mult == 1.25")
	var eval_v3 := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_hyper_speed"]))
	_check(_approx(float((eval_v3["cast_plan"]["deliveries"] as Array)[0]["kinematics"]["speed_mult"]), 2.6),
		"mod_hyper_speed sets speed_mult == 2.6")

	var eval_ex1 := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_extend"]))
	var kin_ex1: Dictionary = (eval_ex1["cast_plan"]["deliveries"] as Array)[0]["kinematics"]
	_check(_approx(float(kin_ex1["range_mult"]), 1.25) and _approx(float(kin_ex1["scale_mult"]), 1.25),
		"mod_extend sets range_mult == 1.25 and scale_mult == 1.25")
	var eval_ex2 := WandAssembly.evaluate_circuit(_make_single_inlet_wand(["mod_extend_adv"]))
	var kin_ex2: Dictionary = (eval_ex2["cast_plan"]["deliveries"] as Array)[0]["kinematics"]
	_check(_approx(float(kin_ex2["range_mult"]), 1.5) and _approx(float(kin_ex2["scale_mult"]), 1.5),
		"mod_extend_adv sets range_mult == 1.5 and scale_mult == 1.5")

func _test_unified_recovery() -> void:
	var gel := {"gel_paste": 0.1}
	var loan := _spec_ops("mod_loan")
	var swap := _spec_ops("mod_conv_heal_dmg")
	var combined := _WandBolt.cast_profile(gel, false, {}, {"effect_ops": loan})
	_check(_approx(combined.effects.heal_fraction, 0.112) and not combined.effects.has("recovery"),
		"Gel and loan add up to one 112% recovery property")
	var converted := _WandBolt.cast_profile(gel, false, {}, {"effect_ops": swap})
	_check(converted.effects.size() == 1 and _approx(converted.effects.damage_strength, 0.036),
		"Gel alone converts to 12% damage before the wand multiplier")
	var swapped := _WandBolt.cast_profile(gel, false, {}, {"effect_ops": loan + swap})
	_check(_approx(swapped.effects.damage_strength, 0.336) and _approx(swapped.effects.heal_fraction, 0.05),
		"Swap uses all 112% recovery and converts loan damage back to recovery")
	var pure := _WandBolt.cast_profile(gel, false, {}, {"effect_ops": swap + swap + _spec_ops("mod_purity_res")})
	_check(pure.effects.size() == 1 and _approx(pure.effects.heal_fraction, 0.012 * 1.65),
		"Double swap returns gel to one property for purity resonance")
	var legacy := {"heal_fraction": 0.12, "recovery": 0.40}
	var entries := ItemInstance.describe_component_entries(legacy)
	_check(entries.size() == 1 and entries[0].label == "恢复" and entries[0].value_text == "52%" and legacy.size() == 2,
		"Both old keys produce one recovery line without mutating the input")
	var old_sample := {'solution:[0.45,{"recovery":0.12}]': 1.0}
	_check(InteractionResolver.dose_effects(old_sample, {}) == {"heal_fraction": 0.12},
		"Legacy bottled solution uses the same property as gel")
	for sample in [
		[["mod_nutrient_reflux"], {"gel_paste": 1.0}, {}, 0.094, 0.0],
		[["mod_loan", "mod_nutrient_reflux"], {"gel_paste": 1.0}, {}, 0.044, 0.0],
		[["mod_nutrient_reflux", "mod_loan"], {"gel_paste": 1.0}, {}, 0.094, 0.10],
		[["mod_loan", "mod_nutrient_reflux"], {"potion_heal": 1.0}, {}, 0.04, 0.0],
		[["mod_nutrient_reflux"], {"water": 1.0}, legacy, 0.074, 0.0],
	]:
		var modules: Array[String] = []
		modules.assign(sample[0])
		var wand := _make_single_inlet_wand(modules, sample[1], sample[2])
		var plan: Dictionary = WandAssembly.evaluate_circuit(wand).cast_plan
		var delivery: Dictionary = plan.deliveries[0]
		var consumed := WandAssembly.consume_plan_from_bottles(wand, plan)
		var payload := WandAssembly.build_delivery_payload(delivery, consumed.samples_by_inlet, consumed.contexts_by_inlet)
		var profile := _WandBolt.cast_profile(payload.sample, false, payload.effect_context, delivery)
		_check(_approx(plan.total_dose_per_shot, sample[3], 0.00001) and _approx(1.0 - WandAssembly.get_total_liquid_units(wand), sample[3], 0.00001),
			"Reflux plan and actual draw agree for %s (%s)" % [modules, sample[3]])
		_check(not profile.effects.has("recovery") and _approx(profile.effects.get("heal_fraction", 0.0), sample[4], 0.00001),
			"Only recovery added downstream of reflux survives for %s" % [modules])
