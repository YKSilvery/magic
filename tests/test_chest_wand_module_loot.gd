# godot --headless --script res://tests/test_chest_wand_module_loot.gd
extends SceneTree

const TreasureChestScript := preload("res://scripts/world/treasure_chest.gd")
const WandModuleCatalog := preload("res://scripts/systems/wand_module_catalog.gd")

const CRAFTABLE_PIPES := [
	"pipe_straight",
	"pipe_elbow",
	"pipe_tee",
	"pipe_cross",
	"coupler_dual",
]

var failed := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	print("PASS " if ok else "FAIL ", message)
	if not ok:
		failed += 1

func run() -> void:
	_test_pool_sizes_and_exclusions()
	_test_monte_carlo_distribution_and_reachability()
	_test_enemy_module_rolls()
	_test_chest_reward_integration()
	quit(1 if failed > 0 else 0)

func _test_pool_sizes_and_exclusions() -> void:
	# Layer 1: 17 common + 12 uncommon + 6 rare = 35
	var c1: Array[String] = TreasureChestScript.get_loot_module_ids_for_rarity(WandModuleCatalog.RARITY_COMMON, 1)
	var u1: Array[String] = TreasureChestScript.get_loot_module_ids_for_rarity(WandModuleCatalog.RARITY_UNCOMMON, 1)
	var r1: Array[String] = TreasureChestScript.get_loot_module_ids_for_rarity(WandModuleCatalog.RARITY_RARE, 1)
	var craftable_pool: Array[String] = TreasureChestScript.get_loot_module_ids_for_rarity(WandModuleCatalog.RARITY_CRAFTABLE, 4)

	check(c1.size() == 17, "layer 1 common pool has 17 modules (got %d)" % c1.size())
	check(u1.size() == 12, "layer 1 uncommon pool has 12 modules (got %d)" % u1.size())
	check(r1.size() == 6, "layer 1 rare pool has 6 modules (got %d)" % r1.size())
	check(c1.size() + u1.size() + r1.size() == 35, "layer 1 total chest pool is 35 (got %d)" % (c1.size() + u1.size() + r1.size()))
	check(craftable_pool.is_empty(), "craftable rarity returns empty chest pool")

	check("mod_delay_025" not in c1 and "mod_purity_res" in r1 and "mod_cocktail_res" in r1, "delay is crafted, both resonances accessible in layer one")
	# Layer-gating checks: late-layer specialized modules must not leak into layer 1
	check(not u1.has("mod_conv_burn_shock") and not u1.has("mod_hv_electrode") and not u1.has("mod_conv_agi_grav"),
		"layer 1 uncommon excludes layer 2+ shock/gravity converters & electrode")
	check(not r1.has("mod_homing") and not r1.has("mod_ash") and not r1.has("mod_chaos") and not r1.has("coupler_triple"),
		"layer 1 rare excludes layer 3-4 specialized modules")

	# Layer 2: 17 common + 15 uncommon + 7 rare = 39
	var u2: Array[String] = TreasureChestScript.get_loot_module_ids_for_rarity(WandModuleCatalog.RARITY_UNCOMMON, 2)
	var r2: Array[String] = TreasureChestScript.get_loot_module_ids_for_rarity(WandModuleCatalog.RARITY_RARE, 2)
	check(u2.size() == 15 and u2.has("mod_conv_burn_shock") and u2.has("mod_alternator") and u2.has("mod_pulse_burst"),
		"layer 2 uncommon pool expands to 15 with alternator/pulse_burst/burn_shock (got %d)" % u2.size())
	check(r2.size() == 7 and r2.has("coupler_splash") and r2.has("mod_purity_res"),
		"layer 2 rare pool expands to 7 with coupler_splash/purity_res (got %d)" % r2.size())

	# Layer 3: 17 common + 18 uncommon + 10 rare = 45
	var u3: Array[String] = TreasureChestScript.get_loot_module_ids_for_rarity(WandModuleCatalog.RARITY_UNCOMMON, 3)
	var r3: Array[String] = TreasureChestScript.get_loot_module_ids_for_rarity(WandModuleCatalog.RARITY_RARE, 3)
	check(u3.size() == 18 and u3.has("mod_hv_electrode") and u3.has("mod_conv_agi_grav") and u3.has("mod_accumulator"),
		"layer 3 uncommon pool expands to 18 with hv_electrode/agi_grav/accumulator (got %d)" % u3.size())
	check(r3.size() == 10 and r3.has("mod_hyper_speed") and r3.has("coupler_triple") and r3.has("coupler_drip"),
		"layer 3 rare pool expands to 10 with hyper_speed/triple/drip (got %d)" % r3.size())

	# Layer 4: full 48 non-craftable pool
	var c4: Array[String] = TreasureChestScript.get_loot_module_ids_for_rarity(WandModuleCatalog.RARITY_COMMON, 4)
	var u4: Array[String] = TreasureChestScript.get_loot_module_ids_for_rarity(WandModuleCatalog.RARITY_UNCOMMON, 4)
	var r4: Array[String] = TreasureChestScript.get_loot_module_ids_for_rarity(WandModuleCatalog.RARITY_RARE, 4)
	check(c4.size() == 17 and u4.size() == 18 and r4.size() == 13, "layer 4 unlocks full 17/18/13 pool")

	var has_uncommon_nozzles := u1.has("nozzle_lob") and u1.has("nozzle_spray") and u1.has("nozzle_orb")
	var has_rare_nozzles := r1.has("nozzle_jet") and r1.has("nozzle_nova")
	check(has_uncommon_nozzles, "uncommon pool includes nozzle_lob, nozzle_spray, nozzle_orb from layer 1")
	check(has_rare_nozzles, "rare pool includes nozzle_jet, nozzle_nova from layer 1")

	var all_ids := {}
	for id in c4 + u4 + r4:
		all_ids[id] = true
	check(all_ids.size() == 48, "all 48 chest pool module IDs are distinct")

	var no_craftables := true
	for pipe_id in CRAFTABLE_PIPES:
		if all_ids.has(pipe_id):
			no_craftables = false
	check(no_craftables, "0 craftable pipes (pipe_straight/elbow/tee/cross, coupler_dual) in chest pool")

func _test_monte_carlo_distribution_and_reachability() -> void:
	var trials := 2000
	var expected_l1 := {}
	for rarity in [WandModuleCatalog.RARITY_COMMON, WandModuleCatalog.RARITY_UNCOMMON, WandModuleCatalog.RARITY_RARE]:
		for id in TreasureChestScript.get_loot_module_ids_for_rarity(rarity, 1):
			expected_l1[id] = rarity
	var expected_l4 := {}
	for rarity in [WandModuleCatalog.RARITY_COMMON, WandModuleCatalog.RARITY_UNCOMMON, WandModuleCatalog.RARITY_RARE]:
		for id in TreasureChestScript.get_loot_module_ids_for_rarity(rarity, 4):
			expected_l4[id] = rarity

	# Layer 1: common 60%, uncommon 30%, rare 10%, only layer 1 modules (35)
	var rng1 := RandomNumberGenerator.new()
	rng1.seed = 202601
	var counts1 := {"common": 0, "uncommon": 0, "rare": 0}
	var seen1 := {}
	var valid1 := true
	for i in trials:
		var inst: ItemInstance = TreasureChestScript.roll_wand_module(1, rng1)
		if inst == null or inst.count != 1 or not expected_l1.has(inst.item_id):
			valid1 = false
			continue
		var r: String = expected_l1[inst.item_id]
		counts1[r] += 1
		seen1[inst.item_id] = true
	var p1_common := float(counts1["common"]) / float(trials)
	var p1_uncommon := float(counts1["uncommon"]) / float(trials)
	var p1_rare := float(counts1["rare"]) / float(trials)
	check(valid1, "layer 1 roll_wand_module always returns a valid layer 1 module with count=1")
	check(p1_common >= 0.54 and p1_common <= 0.66, "layer 1 common rate ~60%% (got %.3f)" % p1_common)
	check(p1_uncommon >= 0.24 and p1_uncommon <= 0.36, "layer 1 uncommon rate ~30%% (got %.3f)" % p1_uncommon)
	check(p1_rare >= 0.06 and p1_rare <= 0.14, "layer 1 rare rate ~10%% (got %.3f)" % p1_rare)
	check(seen1.size() == 35, "all 35 layer 1 modules are reachable in 2000 rolls (saw %d/35)" % seen1.size())

	# Layer 4: common 50%, uncommon 35%, rare 15%, full 48 pool reachable
	var rng4 := RandomNumberGenerator.new()
	rng4.seed = 202604
	var counts4 := {"common": 0, "uncommon": 0, "rare": 0}
	var seen4 := {}
	var valid4 := true
	for i in trials:
		var inst: ItemInstance = TreasureChestScript.roll_wand_module(4, rng4)
		if inst == null or inst.count != 1 or not expected_l4.has(inst.item_id):
			valid4 = false
			continue
		var r: String = expected_l4[inst.item_id]
		counts4[r] += 1
		seen4[inst.item_id] = true
	var p4_common := float(counts4["common"]) / float(trials)
	var p4_uncommon := float(counts4["uncommon"]) / float(trials)
	var p4_rare := float(counts4["rare"]) / float(trials)
	check(valid4, "layer 4 roll_wand_module always returns a valid non-craftable module with count=1")
	check(p4_common >= 0.44 and p4_common <= 0.56, "layer 4 common rate ~50%% (got %.3f)" % p4_common)
	check(p4_uncommon >= 0.29 and p4_uncommon <= 0.41, "layer 4 uncommon rate ~35%% (got %.3f)" % p4_uncommon)
	check(p4_rare >= 0.11 and p4_rare <= 0.19, "layer 4 rare rate ~15%% (got %.3f)" % p4_rare)
	check(seen4.size() == 48, "all 48 modules are reachable in 2000 layer 4 rolls (saw %d/48)" % seen4.size())

func _test_enemy_module_rolls() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 19402
	var valid := true
	for layer in [1, 4]:
		for i in 1000:
			var item := TreasureChestScript.roll_enemy_wand_module(layer, rng)
			if item == null or WandModuleCatalog.get_module_spec(item.item_id).get("category") == WandModuleCatalog.CAT_NOZZLE:
				valid = false
				break
	check(valid, "Enemy module rolls yield modules and exclude every nozzle")

func _test_chest_reward_integration() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 9001

	var starter_ok := true
	var starter_ids := {}
	for layer in [1, 2]:
		for i in 150:
			var rewards: Array[ItemInstance] = TreasureChestScript.roll_starter_rewards(layer, rng)
			var mod_ids: Array[String] = []
			for item in rewards:
				var def = ItemDatabase.get_item(item.item_id)
				if def != null and def.category == "wand_module":
					mod_ids.append(item.item_id)
			if mod_ids.size() != 1 or CRAFTABLE_PIPES.has(mod_ids[0]):
				starter_ok = false
			elif layer == 1:
				starter_ids[mod_ids[0]] = true
	for id in ["mod_conv_wet_frost", "mod_flame_core", "mod_scatter", "mod_aftershock", "mod_ambush", "mod_concentrate", "mod_double_dmg"]:
		check(starter_ids.has(id), "starter chest includes " + id)
		var wand := WandAssembly.create_starter_simple_wand()
		WandAssembly.remove_module_at(wand, 1, 1)
		WandAssembly.place_module(wand, id, 1, 1, 0)
		var circuit := WandAssembly.evaluate_circuit(wand)
		check(circuit.is_ready and circuit.shots_remaining == 30, id + " works as a direct replacement and keeps 30 shots")
		var main: Dictionary = circuit.streams[0]
		var profile := WandDeliveryRunner.WAND_BOLT.cast_profile({"bubble_water": 0.1}, false, {}, main)
		check(main.form == WandAssembly.FORM_BOLT and is_zero_approx(main.angle_offset_deg) and profile.effects.damage_strength >= 0.10499, id + " retains basic bolt aim and direct damage")
	check(starter_ids.size() == 7, "only selected upgrades in first-layer starter chest")
	check(starter_ok, "roll_starter_rewards always includes exactly 1 non-craftable wand module")

	# Normal chests: a module is a ~30% chance (never two); golden chests guarantee one.
	var regular_ok := true
	var module_chests := 0
	var regular_trials := 1000
	for i in regular_trials:
		var rewards: Array[ItemInstance] = TreasureChestScript.roll_rewards(1, rng)
		var mod_ids: Array[String] = []
		for item in rewards:
			var def = ItemDatabase.get_item(item.item_id)
			if def != null and def.category == "wand_module":
				mod_ids.append(item.item_id)
		if mod_ids.size() > 1:
			regular_ok = false
		for id in mod_ids:
			if CRAFTABLE_PIPES.has(id):
				regular_ok = false
		if mod_ids.size() == 1:
			module_chests += 1
	var module_rate := float(module_chests) / float(regular_trials)
	check(regular_ok, "roll_rewards gives at most 1 non-craftable wand module")
	check(module_rate >= 0.25 and module_rate <= 0.35, "roll_rewards wand module rate ~30%% (got %.3f)" % module_rate)

	var golden_ok := true
	for i in 300:
		var rewards: Array[ItemInstance] = TreasureChestScript.roll_golden_rewards(1, rng)
		var mods := 0
		for item in rewards:
			var def = ItemDatabase.get_item(item.item_id)
			if def != null and def.category == "wand_module":
				mods += 1
				if CRAFTABLE_PIPES.has(item.item_id):
					golden_ok = false
		if mods < 1:
			golden_ok = false
	check(golden_ok, "roll_golden_rewards always includes at least 1 non-craftable wand module")
