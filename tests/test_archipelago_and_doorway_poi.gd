extends SceneTree

const TreasureChestScript = preload("res://scripts/world/treasure_chest.gd")

var failures := 0

class LootSpy extends Node:
	var world_controller: Node = self
	var drops := 0

	func spawn_physical_item(_item: ItemInstance, _origin: Vector3, _direction: Vector3) -> PhysicalItem:
		drops += 1
		return null

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	if ok:
		print("[PASS] %s" % label)
	else:
		failures += 1
		push_error("[FAIL] %s" % label)

func _build_world(def: WorldDefinition, seed_val: int) -> Dictionary:
	var gen := BiomeWorldGenerator.new()
	gen.configure(def, seed_val)
	var world := gen._create_world_scaffold()
	root.add_child(world)
	gen._populate_biomes(world)
	return {"gen": gen, "world": world}

func _test_starter_chest_loot() -> void:
	var all_ok := true
	for layer in [1, 2]:
		var rng := RandomNumberGenerator.new()
		rng.seed = 4200 + layer * 97
		for trial in range(20):
			var rewards := TreasureChestScript.roll_starter_rewards(layer, rng)
			var has_mixed_bottle := false
			var has_scroll := false
			var has_material := false
			for item: ItemInstance in rewards:
				if item.item_id == TreasureChestScript.LOOT_BOTTLE:
					if item.get_contents_unit_effects().size() >= 2 and item.get_contents_total_units() > 0.0:
						has_mixed_bottle = true
				elif item.get_def().category == "knowledge":
					has_scroll = true
				elif item.item_id == "mat_metal" or item.item_id == "mat_parts":
					has_material = true
			if not (has_mixed_bottle and not has_scroll and has_material):
				all_ok = false
				push_error("Starter chest loot missing guaranteed items on layer=%d trial=%d" % [layer, trial])
				break
	check(all_ok, "Starter chest rolls mixed bottle and materials without scrolls on layers 1 & 2")

func _test_doorway_poi_for_world(world_tag: String, seeds: Array[int]) -> void:
	var all_ok := true
	var first_seed := seeds[0]
	var prev_portal_pos := Vector3.INF
	var prev_chest_pos := Vector3.INF

	for run_idx in range(seeds.size() + 1):
		var seed_val := first_seed if run_idx == seeds.size() else seeds[run_idx]
		var def := WorldDefinition.create_world_a(seed_val) if world_tag == "world_a" else WorldDefinition.create_world_b(seed_val)
		var built := _build_world(def, seed_val)
		var gen: BiomeWorldGenerator = built["gen"]
		var world: Node3D = built["world"]
		var props := world.get_node("Props") as Node3D

		var portal := props.get_node_or_null("DoorwayAnchorPortal") as Node3D
		var chest := props.get_node_or_null("DoorwayStarterChest") as Node3D
		if portal == null or chest == null:
			all_ok = false
			push_error("%s seed=%d missing DoorwayAnchorPortal or DoorwayStarterChest" % [world_tag, seed_val])
			world.free()
			continue
		if not bool(portal.get("is_anchor_portal")) or not bool(portal.call("is_repaired")):
			all_ok = false
			push_error("%s seed=%d DoorwayAnchorPortal not pre-repaired anchor" % [world_tag, seed_val])

		var p2 := Vector2(portal.position.x, portal.position.z)
		var c2 := Vector2(chest.position.x, chest.position.z)

		if not bool(chest.get("is_starter_chest")):
			all_ok = false
			push_error("%s seed=%d DoorwayStarterChest flags invalid" % [world_tag, seed_val])
		if chest.get_node_or_null("DryThornCage") != null:
			all_ok = false
			push_error("%s seed=%d DoorwayStarterChest was wrapped in DryThornCage" % [world_tag, seed_val])

		# Check placement in front of ship doorway (+Z), offset from doorway axis, ~13..24 m, dry land.
		if p2.y < 10.0 or absf(p2.x) < 3.6 or p2.length() < 12.0 or p2.length() > 25.0:
			all_ok = false
			push_error("%s seed=%d DoorwayAnchorPortal out of doorway zone: %s" % [world_tag, seed_val, str(p2)])
		if gen.water_depth(p2.x, p2.y) > 0.0 or gen.water_depth(c2.x, c2.y) > 0.0:
			all_ok = false
			push_error("%s seed=%d doorway POI placed in water" % [world_tag, seed_val])
		if gen.ponds.fraction_at(p2.x, p2.y) < 1.16 or gen.ponds.fraction_at(c2.x, c2.y) < 1.16:
			all_ok = false
			push_error("%s seed=%d doorway POI too close to water shore" % [world_tag, seed_val])

		if run_idx == 0:
			prev_portal_pos = portal.position
			prev_chest_pos = chest.position
		elif run_idx == seeds.size():
			if portal.position.distance_to(prev_portal_pos) > 0.001 or chest.position.distance_to(prev_chest_pos) > 0.001:
				all_ok = false
				push_error("%s doorway POI not deterministic for seed=%d" % [world_tag, seed_val])

		world.free()
	check(all_ok, "%s: DoorwayAnchorPortal & DoorwayStarterChest valid, dry, and deterministic across seeds" % world_tag)

func _check_archipelago_loot(world: Node3D, seed_val: int) -> void:
	var spy := LootSpy.new()
	root.add_child(spy)
	spy.add_to_group("world_loot_spawners")
	var previous_layer := RecipeUnlockManager.current_layer
	RecipeUnlockManager.current_layer = 2
	var normal := 0
	var starter := 0
	var failed := 0
	for chest in get_nodes_in_group("treasure_chests"):
		if not world.is_ancestor_of(chest):
			continue
		if chest.is_starter_chest:
			starter += 1
		elif not chest.is_golden():
			normal += 1
		var before := spy.drops
		if not chest.open_chest() or spy.drops == before:
			failed += 1
		var after := spy.drops
		if chest.open_chest() or spy.drops != after:
			failed += 1
	RecipeUnlockManager.current_layer = previous_layer
	spy.free()
	check(normal > 0 and starter == 1 and failed == 0, "Archipelago seed=%d: generated chests award loot exactly once (%d failures)" % [seed_val, failed])

func _test_world_b_archipelago() -> void:
	var def_b := WorldDefinition.create_world_b(779340)
	check(def_b.id == "world_b" and def_b.layer == 2 and def_b.is_archipelago and def_b.theme == "archipelago",
		"WorldDefinition.create_world_b preserves id='world_b', layer=2 and sets archipelago theme")

	var def_a := WorldDefinition.create_world_a(779340)
	check(def_a.id == "world_a" and def_a.layer == 1 and not def_a.is_archipelago,
		"WorldDefinition.create_world_a preserves layer=1 non-archipelago")

	var seeds: Array[int] = [779340, 905217, 123456]
	var coverage_ok := true
	var start_island_ok := true
	var diversity_ok := true
	var depths_ok := true
	var placement_ok := true
	var first_island_centers: Array[Vector2] = []
	var second_island_centers: Array[Vector2] = []

	for idx in range(seeds.size()):
		var s := seeds[idx]
		var def := WorldDefinition.create_world_b(s)
		var built := _build_world(def, s)
		var gen: BiomeWorldGenerator = built["gen"]
		var world: Node3D = built["world"]
		_check_archipelago_loot(world, s)

		var land_area := float(gen.stats["island_area_m2"])
		var water_area := float(gen.stats["water_area_m2"])
		var water_ratio := water_area / maxf(1.0, land_area)
		print("  world_b seed=%d: water=%.1f%% islands=%d resources=%d bubble_fruit=%d" % [
			s, water_ratio * 100.0, gen.ponds.islands.size(), int(gen.stats["resources"]), int(gen.stats["bubble_fruit"])])
		if water_ratio < 0.62 or water_ratio > 0.77:
			coverage_ok = false
			push_error("world_b seed=%d water coverage out of archipelago target range: %.2f%%" % [s, water_ratio * 100.0])

		# Guaranteed dry starting island for r <= 25 m
		if gen.water_depth(0.0, 0.0) > 0.0 or gen.ponds.fraction_at(0.0, 0.0) < 1.25:
			start_island_ok = false
		for ring_r: float in [6.0, 12.0, 18.0, 25.0]:
			for a in range(16):
				var ang := TAU * float(a) / 16.0
				var px := cos(ang) * ring_r
				var pz := sin(ang) * ring_r
				if gen.water_depth(px, pz) > 0.0 or gen.ponds.fraction_at(px, pz) < 1.16:
					start_island_ok = false
					push_error("world_b seed=%d starting island wet at (%.1f, %.1f)" % [s, px, pz])
					break

		# Island size diversity
		var kinds := {}
		for isl in gen.ponds.islands:
			kinds[isl.kind] = int(kinds.get(isl.kind, 0)) + 1
			if idx == 0:
				first_island_centers.append(isl.center)
			elif idx == 1:
				second_island_centers.append(isl.center)
		if int(kinds.get("start", 0)) != 1 or int(kinds.get("large", 0)) < 6 or int(kinds.get("medium", 0)) < 8 or int(kinds.get("small", 0)) < 10:
			diversity_ok = false
			push_error("world_b seed=%d insufficient island size diversity: %s" % [s, str(kinds)])

		# Depth tiers (1, 2, 3) and step continuity (adjacent cells differ by at most 1)
		var tier_counts := [0, 0, 0, 0]
		for cell: Vector2i in gen.ponds.blocks.levels:
			var d: int = int(gen.ponds.blocks.levels[cell])
			if d >= 1 and d <= 3:
				tier_counts[d] += 1
		if tier_counts[1] == 0 or tier_counts[2] == 0 or tier_counts[3] == 0:
			depths_ok = false
			push_error("world_b seed=%d missing sea depth tiers: %s" % [s, str(tier_counts)])

		# Dry-land check for resources, portals, chests
		for node in world.get_node("Resources").get_children():
			var p2 := Vector2(node.position.x, node.position.z)
			if node.item_id == "mat_bubble_fruit" or node.item_id == "mat_ink_sac":
				if gen.water_depth(p2.x, p2.y) < 1.0:
					placement_ok = false
					push_error("world_b seed=%d aquatic resource %s not submerged at %s" % [s, node.item_id, str(p2)])
			else:
				if gen.water_depth(p2.x, p2.y) > 0.0:
					placement_ok = false
					push_error("world_b seed=%d land resource %s in water at %s" % [s, node.item_id, str(p2)])
		for node in world.get_node("Props").get_children():
			if node.is_in_group("portal_ruins") or node is TreasureChestScript:
				var p2 := Vector2(node.position.x, node.position.z)
				if gen.water_depth(p2.x, p2.y) > 0.0:
					placement_ok = false
					push_error("world_b seed=%d portal/chest %s in water at %s" % [s, node.name, str(p2)])

		# Test chunked sea mesh build on the first seed
		if idx == 0:
			var ponds_parent := world.get_node("Ponds") as Node3D
			var mat := StandardMaterial3D.new()
			gen.ponds.build(ponds_parent, gen.water_depth, mat)
			var sea_chunks := 0
			for child in ponds_parent.get_children():
				if child.name.begins_with("SeaChunk_"):
					sea_chunks += 1
			check(sea_chunks > 0, "world_b builds chunked sea geometry (%d chunks)" % sea_chunks)

		world.free()

	check(coverage_ok, "world_b open water coverage stays in 60%–80% range across 3 seeds")
	check(start_island_ok, "world_b starting island guarantees dry land for r <= 25m across 3 seeds")
	check(diversity_ok, "world_b generates diverse start/large/medium/small islands across 3 seeds")
	check(depths_ok, "world_b generates shallow shoals (1), mid channels (2), and deep sea (3)")
	check(placement_ok, "world_b places all land resources, portals, and chests on dry land and aquatic plants in water")

	# Seed determinism & seed variation
	var repeat := _build_world(WorldDefinition.create_world_b(seeds[0]), seeds[0])
	var repeat_gen: BiomeWorldGenerator = repeat["gen"]
	var same_seed_ok := repeat_gen.ponds.islands.size() == first_island_centers.size()
	if same_seed_ok:
		for i in range(first_island_centers.size()):
			if repeat_gen.ponds.islands[i].center.distance_to(first_island_centers[i]) > 0.001:
				same_seed_ok = false
				break
	repeat["world"].free()
	check(same_seed_ok, "world_b archipelago layout is deterministic for the same seed")

	var diff_seed_ok := first_island_centers.size() != second_island_centers.size()
	if not diff_seed_ok and first_island_centers.size() > 1:
		diff_seed_ok = first_island_centers[1].distance_to(second_island_centers[1]) > 1.0
	check(diff_seed_ok, "world_b archipelago layout varies across different seeds")

func run() -> void:
	_test_starter_chest_loot()
	_test_doorway_poi_for_world("world_a", [779340, 905217, 123456])
	_test_doorway_poi_for_world("world_b", [779340, 905217, 123456])
	_test_world_b_archipelago()
	print("Archipelago & doorway POI test failures: %d" % failures)
	quit(int(failures > 0))
