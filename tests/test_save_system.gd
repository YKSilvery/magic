extends SceneTree

const SaveManagerScript := preload("res://scripts/persistence/save_manager.gd")
const TEST_SAVE_DIR := "/private/var/folders/5v/_9jfjh_d11nb2gg_j516qdyr0000gn/T/opencode/magic_test_saves_tmp"

var game: GameRoot
var failed := 0

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for _i in count:
		await physics_frame

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	if not ok:
		failed += 1

func _cleanup_dir(dir_path: String) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if not entry.begins_with("."):
			var full := dir_path.path_join(entry)
			if dir.current_is_dir():
				_cleanup_dir(full)
			else:
				DirAccess.remove_absolute(full)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(dir_path)

func run() -> void:
	_cleanup_dir(TEST_SAVE_DIR)
	game = preload("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	game.audio_synth.set_muted(true)
	game.save_manager.base_dir = TEST_SAVE_DIR

	game._start_new_run(false, 779340)
	while game.is_generating_world:
		await process_frame
	game.clock.is_running = false # Pause clock during assertions for exact time checks

	# 1. Modify player position, mass, status effects
	var target_pos := Vector3(4.5, 0.0, 9.2)
	target_pos.y = game.world_controller.get_ground_height_at(target_pos) + 0.08
	game.player.reset_position(target_pos)
	game.slime_stats.set_mass_direct(72.5)
	game.slime_stats.effects.stack("agility", 0.4)
	var outer := get_nodes_in_group("outer_resources")
	var outside := 0
	var ore: ResourceNode
	var herb: ResourceNode
	for site: ResourceNode in outer:
		if site.position.length() > game.world_controller._generator.turf_map.rim.inner_radius * 0.65:
			outside += 1
		if site.item_id == ResourceNode.GRAVITY_STONE:
			ore = site
		else:
			herb = site
	check(ore != null and herb != null and outside >= outer.size() * 0.75, "Both advanced resources generate mostly on the outer rim (%d/%d)" % [outside, outer.size()])
	var ore_name := String(ore.name)
	var herb_name := String(herb.name)
	var chart := game.exploration_map
	check(not chart._charted_resources().has(ore), "Fog hides distant gravity ore")
	chart.reveal_around_world_pos(ore.global_position, 8.0)
	await frames(3)
	check(chart._charted_resources().has(ore), "Exploring reveals the ore on the map")
	for i in 4:
		InteractionResolver.strike(ore, ItemInstance.new("refined_pick"), ore.global_position)
	check(not chart._charted_resources().has(ore), "Depletion removes the ore marker")
	InteractionResolver.strike(herb, ItemInstance.new("refined_axe"), herb.global_position)
	var herb_hp := herb.current_hp

	# 2. Modify inventory: mixed liquid bottle with durability in main hand + material stack
	var vial := ItemInstance.new("glass_vial", 1, 63.5, {"bubble_water": 0.4, "fuel": 0.3})
	game.inventory.add_instance(vial)
	var vial_idx := game.inventory.stacks.find(vial)
	game.inventory.equip_to_main_hand_from_stack(vial_idx)
	game.inventory.add_instance(ItemInstance.new("mat_metal", 5, 88.0))

	# 3. Unlock an advanced recipe
	var unlocked_rid := "craft_advanced_tool_belt"
	check(RecipeUnlockManager.unlock_recipe(unlocked_rid), "Unlocked recipe %s" % unlocked_rid)

	# 4. Open a chest in the world
	RecipeUnlockManager.claim_first_win("ancient_patroller")
	var target_chest: Node3D = null
	var target_chest_key := ""
	for node in get_nodes_in_group("world_fixtures"):
		if is_instance_valid(node) and node.has_method("open_chest") and not bool(node.get("is_open")):
			target_chest = node as Node3D
			target_chest.open_chest(false, 0)
			target_chest_key = SaveManagerScript._pos_key(target_chest.global_position)
			break
	check(target_chest != null and bool(target_chest.get("is_open")), "Opened a world TreasureChest")

	var spring := get_first_node_in_group("liquid_springs")
	var spring_id := String(spring.name)
	var source: Dictionary = spring.properties.duplicate()
	spring.draw(3.0)
	check(spring.depleted, "Spring emptied before save")

	# 5. Place a sapling fixture and a ship-cargo workbench station
	var sap_pos := Vector3(6.0, 0.0, 10.5)
	sap_pos.y = game.world_controller.get_ground_height_at(sap_pos)
	var sap_scene := ItemDatabase.get_item("perfect_seed").placed_scene
	var sapling := game.world_controller.spawn_placed_fixture(sap_scene, sap_pos)
	check(sapling != null, "Spawned planted sapling fixture")
	if sapling != null:
		sapling.set("seconds_to_maturity", 420.5)

	var bench := PhysicalItem.new()
	game.persistent_cargo.add_child(bench)
	bench.setup_from_instance(ItemInstance.new("simple_workbench", 1, 77.0))
	bench.global_position = Vector3(-0.8, 0.35, -0.5)

	# 6. Modify ship core fuel & durability
	game.persistent_base.core_fuel_units = 7.25
	game.persistent_base.set_device_durability("warp_core", 82.0)

	# 7. Kill one enemy so we can verify killed_enemies persistence
	var killed_enemy_id := ""
	for enemy in get_nodes_in_group("network_enemies"):
		if is_instance_valid(enemy) and enemy.has_method("enemy_network_id"):
			killed_enemy_id = String(enemy.enemy_network_id())
			enemy.queue_free()
			break
	await frames(2)
	check(not killed_enemy_id.is_empty(), "Removed one enemy (%s) to test killed_enemies" % killed_enemy_id)

	# 8. Advance simulation clock
	game.clock.advance_time(123.5)

	# 9. Save game to temporary directory
	# Physics may separate the player from nearby props during the frames above.
	var saved_pos := game.player.global_position
	var save_res := game.save_current_game(false)
	check(bool(save_res.get("ok", false)), "save_current_game() succeeded")
	var save_id := String(save_res.get("save_id", ""))
	var save_dir := TEST_SAVE_DIR.path_join(save_id)
	check(FileAccess.file_exists(save_dir.path_join("meta.json")), "meta.json exists in per-world subfolder")
	check(FileAccess.file_exists(save_dir.path_join("state.json")), "state.json exists in per-world subfolder")

	var listed := game.save_manager.list_saves()
	check(listed.size() == 1 and String(listed[0].get("save_id", "")) == save_id and int(listed[0].get("world_seed", 0)) == 779340, "list_saves() reports saved world metadata")

	# 10. Scramble state before loading to prove restore actually overwrites everything
	game.player.reset_position(Vector3(0.0, 0.15, 0.8))
	game.slime_stats.set_mass_direct(25.0)
	game.inventory.reset()
	RecipeUnlockManager.reset_defaults()
	game.clock.reset_all()
	game.clock.is_running = false

	# 11. Load saved game back
	var load_ok := await game.load_saved_game_async(save_id)
	game.clock.is_running = false
	await frames(2)
	check(load_ok, "load_saved_game_async() succeeded")
	var restored_sites := game.world_controller.outer_resource_delta()
	check(restored_sites.get(ore_name, -1.0) == 0.0 and restored_sites.get(herb_name) == herb_hp, "Depleted ore and partial herb damage survive reload")

	# 12. Verify all restored fields
	check(game.player.global_position.distance_to(saved_pos) < 0.2, "Player position restored (got %s vs %s)" % [game.player.global_position, saved_pos])
	check(is_equal_approx(game.slime_stats.mass, 72.5), "Slime mass restored (got %.2f)" % game.slime_stats.mass)
	check(absf(game.slime_stats.effects.get_strength("agility") - 0.4) < 0.02, "Slime agility effect restored")

	var restored_hand := game.inventory.get_main_hand_item()
	check(restored_hand != null and restored_hand.item_id == "glass_vial", "Main hand glass_vial restored")
	if restored_hand != null:
		check(absf(restored_hand.durability - 63.5) < 0.05, "Main hand vial durability restored (%.2f)" % restored_hand.durability)
		check(is_equal_approx(restored_hand.get_contents_total_units(), 0.7) and ItemInstance.Mixture.same_properties(restored_hand.get_contents_unit_effects(), vial.get_contents_unit_effects()), "Mixed liquid properties and volume restored")
	check(game.inventory.get_item_count("mat_metal") == 5, "Inventory stack mat_metal count restored")

	check(RecipeUnlockManager.is_unlocked(unlocked_rid), "Unlocked recipe %s restored" % unlocked_rid)

	var chest_restored_open := false
	check(not RecipeUnlockManager.claim_first_win("ancient_patroller"), "First victory survives reload")
	check(RecipeUnlockManager.is_unlocked("craft_refined_pick") and RecipeUnlockManager.is_unlocked("craft_refined_axe"), "First victory recipes restored together")
	for node in get_nodes_in_group("world_fixtures"):
		if is_instance_valid(node) and node.has_method("open_chest") and SaveManagerScript._pos_key((node as Node3D).global_position) == target_chest_key:
			chest_restored_open = bool(node.get("is_open"))
			break
	check(chest_restored_open, "Opened chest state restored")
	var matched := false
	for restored in get_nodes_in_group("liquid_springs"):
		if String(restored.name) == spring_id:
			matched = restored.depleted and restored.properties == source and restored.seconds_to_full() > 0.0
	check(matched, "Spring profile and depletion survive save/load")

	var sapling_restored := false
	for node in get_nodes_in_group("growing_resources"):
		if is_instance_valid(node) and (node as Node3D).global_position.distance_to(sap_pos) < 0.5:
			if absf(float(node.get("seconds_to_maturity")) - 420.5) < 2.0:
				sapling_restored = true
				break
	check(sapling_restored, "Planted sapling fixture and growth timer restored")

	var bench_restored := false
	for c in game.persistent_cargo.get_children():
		if c is PhysicalItem and c.item_id == "simple_workbench" and absf(c.durability - 77.0) < 0.1:
			bench_restored = true
			break
	check(bench_restored, "Ship cargo workbench station & durability restored")
	check(absf(game.persistent_base.core_fuel_units - 7.25) < 0.01 and absf(game.persistent_base.core_durability - 82.0) < 0.1, "Ship core fuel & durability restored")

	var killed_still_absent := true
	for enemy in get_nodes_in_group("network_enemies"):
		if is_instance_valid(enemy) and not enemy.is_queued_for_deletion() and enemy.has_method("enemy_network_id"):
			if String(enemy.enemy_network_id()) == killed_enemy_id:
				killed_still_absent = false
				break
	check(killed_still_absent, "Killed enemy stayed dead after reload")

	check(absf(game.clock.world_time - 123.5) < 1.0 and absf(game.clock.total_time - 123.5) < 1.0, "Clock world_time and total_time restored (%.2f / %.2f)" % [game.clock.world_time, game.clock.total_time])

	# 13. Verify client-side guard skips saving when simulating a co-op client
	game.set_meta("simulate_coop_client", true)
	game.current_save_id = "client_should_not_exist"
	var client_res := game.save_current_game(true)
	check(not bool(client_res.get("ok", false)) and bool(client_res.get("skipped", false)) and String(client_res.get("reason", "")) == "client_no_save", "Co-op client save guard skips writing")
	check(not game.save_manager.has_save("client_should_not_exist"), "No save directory created for co-op client")
	game.set_meta("simulate_coop_client", false)

	# 14. Verify delete_saved_game cleans up the save
	check(game.delete_saved_game(save_id) and not game.save_manager.has_save(save_id), "delete_saved_game removes save folder")

	_cleanup_dir(TEST_SAVE_DIR)
	quit(1 if failed > 0 else 0)
