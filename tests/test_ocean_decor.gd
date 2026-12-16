extends SceneTree

const PondField = preload("res://scripts/world/pond_field.gd")
const OceanDecorFieldScript = preload("res://scripts/world/ocean_decor_field.gd")

var failures := 0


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


func _has_collision_nodes(node: Node) -> bool:
	if node is CollisionShape3D or node is CollisionPolygon3D or node is PhysicsBody3D or node is Area3D:
		return true
	for child in node.get_children():
		if _has_collision_nodes(child):
			return true
	return false


func _test_world_b_ocean_decor() -> void:
	var seed_val := 779340
	var def_b := WorldDefinition.create_world_b(seed_val)
	var built := _build_world(def_b, seed_val)
	var gen: BiomeWorldGenerator = built["gen"]
	var world: Node3D = built["world"]
	var props := world.get_node("Props") as Node3D

	var ocean := props.get_node_or_null("OceanDecorField") as Node3D
	check(ocean != null and ocean is OceanDecorFieldScript, "World B spawns OceanDecorField under Props")
	if ocean == null:
		world.free()
		return

	check(not _has_collision_nodes(ocean), "OceanDecorField has zero collision shapes or physics bodies")

	var kelp_mmi := ocean.get_node_or_null("KelpField") as MultiMeshInstance3D
	var flora_mmi := ocean.get_node_or_null("UnderseaFloraField") as MultiMeshInstance3D
	var staghorn_mmi := ocean.get_node_or_null("StaghornCoralField") as MultiMeshInstance3D
	var fan_mmi := ocean.get_node_or_null("FanCoralField") as MultiMeshInstance3D
	var bubble_mmi := ocean.get_node_or_null("BubbleField") as MultiMeshInstance3D

	var kelp_n := kelp_mmi.multimesh.instance_count if (kelp_mmi != null and kelp_mmi.multimesh != null) else 0
	var flora_n := flora_mmi.multimesh.instance_count if (flora_mmi != null and flora_mmi.multimesh != null) else 0
	var staghorn_n := staghorn_mmi.multimesh.instance_count if (staghorn_mmi != null and staghorn_mmi.multimesh != null) else 0
	var fan_n := fan_mmi.multimesh.instance_count if (fan_mmi != null and fan_mmi.multimesh != null) else 0
	var bubble_n := bubble_mmi.multimesh.instance_count if (bubble_mmi != null and bubble_mmi.multimesh != null) else 0
	var corals_n := staghorn_n + fan_n

	print("  OceanDecorField counts (seed=%d): kelp=%d undersea_flora=%d staghorn_coral=%d fan_coral=%d corals=%d bubbles=%d total=%d" % [
		seed_val, kelp_n, flora_n, staghorn_n, fan_n, corals_n, bubble_n,
		kelp_n + flora_n + corals_n + bubble_n
	])

	check(kelp_n > 0 and flora_n > 0 and staghorn_n > 0 and fan_n > 0 and bubble_n > 0,
		"World B spawns non-zero instances for kelp, crossed-card flora, staghorn & fan corals, and rising bubbles")

	# Verify every instance across all 5 MultiMesh layers is strictly underwater (depth > 0.25)
	# and strictly below PondField.LEVEL (both base and top/rise peak).
	var layers := [
		{"name": "KelpField", "mmi": kelp_mmi},
		{"name": "UnderseaFloraField", "mmi": flora_mmi},
		{"name": "StaghornCoralField", "mmi": staghorn_mmi},
		{"name": "FanCoralField", "mmi": fan_mmi},
		{"name": "BubbleField", "mmi": bubble_mmi},
	]
	var all_underwater := true
	var all_below_surface := true
	var near_start_count := 0
	var near_70_counts := {
		"KelpField": 0,
		"UnderseaFloraField": 0,
		"StaghornCoralField": 0,
		"FanCoralField": 0,
		"BubbleField": 0,
	}

	for layer_info in layers:
		var layer_name: String = String(layer_info["name"])
		var mmi: MultiMeshInstance3D = layer_info["mmi"]
		var snap: PackedVector4Array = ocean.placements.get(layer_name, PackedVector4Array())
		if snap.size() != mmi.multimesh.instance_count:
			all_underwater = false
			push_error("%s placement snapshot size mismatch: %d vs %d" % [layer_name, snap.size(), mmi.multimesh.instance_count])
			break
		for i in range(snap.size()):
			var rec := snap[i]
			var d := gen.ponds.blocks.depth_at(Vector2(rec.x, rec.z))
			if d <= 0.25:
				all_underwater = false
				push_error("%s instance %d not strictly underwater: depth=%.3f at (%.2f, %.2f, %.2f)" % [
					layer_name, i, d, rec.x, rec.y, rec.z
				])
				break
			var top_y := rec.y + rec.w
			if rec.y >= PondField.LEVEL or top_y >= PondField.LEVEL:
				all_below_surface = false
				push_error("%s instance %d reaches/exceeds PondField.LEVEL (%.3f): base_y=%.3f top_y=%.3f" % [
					layer_name, i, PondField.LEVEL, rec.y, top_y
				])
				break
			var r_origin := Vector2(rec.x, rec.z).length()
			if r_origin <= 60.0:
				near_start_count += 1
			if r_origin <= 70.0:
				near_70_counts[layer_name] = int(near_70_counts[layer_name]) + 1

	var near70_corals := int(near_70_counts["StaghornCoralField"]) + int(near_70_counts["FanCoralField"])
	var near70_total := int(near_70_counts["KelpField"]) + int(near_70_counts["UnderseaFloraField"]) + near70_corals + int(near_70_counts["BubbleField"])
	print("  OceanDecorField r<=70m counts: kelp=%d undersea_flora=%d staghorn_coral=%d fan_coral=%d corals=%d bubbles=%d total=%d" % [
		int(near_70_counts["KelpField"]),
		int(near_70_counts["UnderseaFloraField"]),
		int(near_70_counts["StaghornCoralField"]),
		int(near_70_counts["FanCoralField"]),
		near70_corals,
		int(near_70_counts["BubbleField"]),
		near70_total,
	])

	var total_n := kelp_n + flora_n + corals_n + bubble_n
	check(all_underwater, "All ocean decor instances sit strictly on submerged seabed (depth > 0.25)")
	check(all_below_surface, "All ocean decor instances (including full height & bubble rise peak) stay strictly below PondField.LEVEL")
	check(total_n >= 15000, "World B spawns rich ocean decor density across coasts & open channels (total=%d)" % total_n)
	check(near_start_count >= 150, "Starting island coast has lush nearby ocean decorations (count=%d)" % near_start_count)

	# Snapshot counts and sample positions for determinism check
	var snap_counts := [kelp_n, flora_n, staghorn_n, fan_n, bubble_n]
	var snap_positions: Array[Vector4] = [
		ocean.placements["KelpField"][0],
		ocean.placements["KelpField"][kelp_n - 1],
		ocean.placements["UnderseaFloraField"][0],
		ocean.placements["StaghornCoralField"][0],
		ocean.placements["FanCoralField"][0],
		ocean.placements["BubbleField"][0],
	]
	world.free()

	# Rebuild with same seed and verify deterministic counts & positions
	var built2 := _build_world(WorldDefinition.create_world_b(seed_val), seed_val)
	var world2: Node3D = built2["world"]
	var ocean2 := world2.get_node("Props/OceanDecorField") as Node3D
	var kelp2 := ocean2.get_node("KelpField") as MultiMeshInstance3D
	var flora2 := ocean2.get_node("UnderseaFloraField") as MultiMeshInstance3D
	var stag2 := ocean2.get_node("StaghornCoralField") as MultiMeshInstance3D
	var fan2 := ocean2.get_node("FanCoralField") as MultiMeshInstance3D
	var bub2 := ocean2.get_node("BubbleField") as MultiMeshInstance3D
	var snap_counts2 := [
		kelp2.multimesh.instance_count,
		flora2.multimesh.instance_count,
		stag2.multimesh.instance_count,
		fan2.multimesh.instance_count,
		bub2.multimesh.instance_count,
	]
	var snap_positions2: Array[Vector4] = [
		ocean2.placements["KelpField"][0],
		ocean2.placements["KelpField"][kelp2.multimesh.instance_count - 1],
		ocean2.placements["UnderseaFloraField"][0],
		ocean2.placements["StaghornCoralField"][0],
		ocean2.placements["FanCoralField"][0],
		ocean2.placements["BubbleField"][0],
	]
	var det_ok := snap_counts == snap_counts2
	if det_ok:
		for i in range(snap_positions.size()):
			if snap_positions[i].distance_to(snap_positions2[i]) > 0.0001:
				det_ok = false
				break
	check(det_ok, "OceanDecorField placement is deterministic for the same seed")
	world2.free()


func _test_world_a_untouched() -> void:
	var def_a := WorldDefinition.create_world_a(779340)
	var built := _build_world(def_a, 779340)
	var world: Node3D = built["world"]
	var ocean := world.get_node("Props").get_node_or_null("OceanDecorField")
	check(ocean == null, "World A (layer == 1) does NOT spawn OceanDecorField")
	world.free()


func run() -> void:
	_test_world_b_ocean_decor()
	_test_world_a_untouched()
	if failures > 0:
		push_error("test_ocean_decor FAILED with %d failure(s)" % failures)
		quit(1)
		return
	print("ALL OCEAN DECOR TESTS PASSED")
	quit(0)
