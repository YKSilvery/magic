extends SceneTree

const PERFECT_SAPLING_SCENE := preload("res://scenes/world/perfect_sapling.tscn")
const THORN_SAPLING_SCENE := preload("res://scenes/world/thorn_sapling.tscn")

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	if not ok:
		failures += 1

func run() -> void:
	seed(20261203)

	# 1. Config constants
	check(is_equal_approx(GameConfig.PERFECT_SEED_CHANCE, 0.50),
		"GameConfig.PERFECT_SEED_CHANCE is 0.50")
	check(is_equal_approx(GameConfig.PLANTED_THORN_SEED_CHANCE, 0.50),
		"GameConfig.PLANTED_THORN_SEED_CHANCE is 0.50")

	# 2. Sapling maturity range [300.0, 600.0] for both perfect_seed and thorn_seed
	var perfect_in_range := true
	var thorn_in_range := true
	var perfect_min := INF
	var perfect_max := -INF
	var thorn_min := INF
	var thorn_max := -INF
	for _i in range(60):
		var ps := PERFECT_SAPLING_SCENE.instantiate()
		var pd := float(ps.get("seconds_to_maturity"))
		perfect_min = minf(perfect_min, pd)
		perfect_max = maxf(perfect_max, pd)
		if pd < 300.0 or pd > 600.0:
			perfect_in_range = false
		ps.free()

		var ts := THORN_SAPLING_SCENE.instantiate()
		var td := float(ts.get("seconds_to_maturity"))
		thorn_min = minf(thorn_min, td)
		thorn_max = maxf(thorn_max, td)
		if td < 300.0 or td > 600.0:
			thorn_in_range = false
		ts.free()

	check(perfect_in_range and perfect_max > perfect_min,
		"perfect_seed sapling maturity is within [300, 600]s (min=%.1f, max=%.1f)" % [perfect_min, perfect_max])
	check(thorn_in_range and thorn_max > thorn_min,
		"thorn_seed sapling maturity is within [300, 600]s (min=%.1f, max=%.1f)" % [thorn_min, thorn_max])

	# 3. Planted perfect_seed tree felling: guaranteed perfect_branch + ~50% perfect_seed
	var trials := 200
	var branch_drops := 0
	var tree_seed_drops := 0
	var axe := ItemInstance.new("crude_axe")
	var holder := Node3D.new()
	root.add_child(holder)
	for i in range(trials):
		var prop := HarvestableProp.new()
		prop.name = "PlantedTree_%d" % i
		holder.add_child(prop)
		prop.setup_prop("tree", 5.5)
		prop.guaranteed_branch = true
		prop.current_hp = 1.0
		var res := prop.apply_tool_attack(50.0, axe, Vector3(1, 0, 0))
		if int(res.get("dropped", 0)) == 1 and String(res.get("item_id", "")) == "perfect_branch":
			branch_drops += 1
		var extra: Dictionary = res.get("extra_drops", {})
		if int(extra.get("perfect_seed", 0)) == 1:
			tree_seed_drops += 1
		var flog: Variant = res.get("fallen_log", null)
		if flog is Node and is_instance_valid(flog):
			flog.queue_free()
		prop.queue_free()
	await process_frame

	check(branch_drops == trials,
		"Planted perfect_seed trees guarantee perfect_branch (%d/%d)" % [branch_drops, trials])
	check(tree_seed_drops >= 70 and tree_seed_drops <= 130,
		"Planted perfect_seed trees drop perfect_seed at ~50%% (%d/%d)" % [tree_seed_drops, trials])

	# 4. Planted thorn_seed magic thorns vs wild magic thorns
	var planted_thorn_seeds := 0
	var planted_fiber_ok := true
	for i in range(trials):
		var rn := ResourceNode.new()
		rn.name = "PlantedThorn_%d" % i
		rn.item_id = "mat_fiber"
		rn.is_planted_thorn = true
		holder.add_child(rn)
		rn.current_hp = 1.0
		var res := rn.apply_interaction({"pick": 20.0}, {"hit_from": Vector3(1, 0, 0)})
		var dropped := int(res.get("dropped", 0))
		if dropped < 2 or dropped > 4:
			planted_fiber_ok = false
		var extra: Dictionary = res.get("extra_drops", {})
		if int(extra.get("thorn_seed", 0)) == 1:
			planted_thorn_seeds += 1
		rn.queue_free()
	await process_frame

	check(planted_fiber_ok, "Planted magic thorns still drop 2-4 mat_fiber")
	check(planted_thorn_seeds >= 70 and planted_thorn_seeds <= 130,
		"Planted magic thorns drop thorn_seed at ~50%% (%d/%d)" % [planted_thorn_seeds, trials])

	var wild_thorn_seeds := 0
	for i in range(trials):
		var rn := ResourceNode.new()
		rn.name = "WildThorn_%d" % i
		rn.item_id = "mat_fiber"
		rn.is_planted_thorn = false
		holder.add_child(rn)
		rn.current_hp = 1.0
		var res := rn.apply_interaction({"pick": 20.0}, {"hit_from": Vector3(1, 0, 0)})
		var extra: Dictionary = res.get("extra_drops", {})
		wild_thorn_seeds += int(extra.get("thorn_seed", 0))
		rn.queue_free()
	await process_frame

	check(wild_thorn_seeds == 0,
		"Wild magic thorns never drop thorn_seed (%d/%d)" % [wild_thorn_seeds, trials])

	holder.queue_free()
	await process_frame

	# 5. End-to-end maturation, physical drop spawning, and save/load preservation
	var game := preload("res://scenes/main.tscn").instantiate() as GameRoot
	root.add_child(game)
	game.audio_synth.set_muted(true)
	game._start_new_run(false, 779340)
	while game.is_generating_world:
		await process_frame
	await physics_frame
	await process_frame

	# Mature a thorn_sapling in world and verify is_planted_thorn == true & physical thorn_seed drops
	var spawned_physical_thorn_seed := false
	game.inventory.main_hand_item = ItemInstance.new("crude_pickaxe")
	for attempt in range(25):
		var ts := game.world_controller.spawn_placed_fixture(THORN_SAPLING_SCENE, Vector3(10.0 + attempt * 0.1, 0.0, 10.0))
		var dur := float(ts.get("seconds_to_maturity"))
		ts.call("advance_growth", dur)
		var grown: ResourceNode = null
		for n in get_nodes_in_group("resource_nodes"):
			if n is ResourceNode and n.is_planted_thorn and not n.is_queued_for_deletion():
				grown = n as ResourceNode
				break
		if grown == null:
			continue
		game.player.global_position = grown.global_position + Vector3(1.0, 0.0, 0.0)
		grown.current_hp = 1.0
		game.interaction_controller._perform_harvest_attack(grown)
		await process_frame
		if get_nodes_in_group("physical_items").any(func(n): return n.item_id == "thorn_seed"):
			spawned_physical_thorn_seed = true
			break
	check(spawned_physical_thorn_seed,
		"Harvesting mature planted thorns physically spawns thorn_seed loot in world")

	# Verify save/load delta preserves mature planted thorn with is_planted_thorn == true
	var ts_save := game.world_controller.spawn_placed_fixture(THORN_SAPLING_SCENE, Vector3(14.0, 0.0, 14.0))
	ts_save.call("advance_growth", float(ts_save.get("seconds_to_maturity")))
	await process_frame
	var save_mgr := SaveManager.new()
	var delta := save_mgr._serialize_world_delta(game, {})
	var saved_thorns: Array = delta.get("planted_thorns", [])
	check(saved_thorns.size() >= 1, "SaveManager serializes mature planted thorns")
	for n in get_nodes_in_group("resource_nodes"):
		if n is ResourceNode and n.is_planted_thorn:
			n.free()
	save_mgr._restore_world_delta(game, delta)
	var restored_thorn: ResourceNode = null
	for n in get_nodes_in_group("resource_nodes"):
		if n is ResourceNode and n.is_planted_thorn and n.global_position.distance_to(Vector3(14.0, 0.0, 14.0)) < 0.5:
			restored_thorn = n as ResourceNode
			break
	check(restored_thorn != null and restored_thorn.is_planted_thorn and restored_thorn.is_harvestable(),
		"SaveManager restores mature planted thorns with is_planted_thorn preserved")

	game.queue_free()
	await process_frame
	print("Seed planting drops failures: ", failures)
	quit(1 if failures else 0)
