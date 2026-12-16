extends SceneTree

const PondFieldScript = preload("res://scripts/world/pond_field.gd")
const FishSchoolFieldScript = preload("res://scripts/world/fish_school_field.gd")

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	if ok:
		print("[PASS] %s" % label)
	else:
		failures += 1
		push_error("[FAIL] %s" % label)

func _build_world_with_ponds(def: WorldDefinition, seed_val: int) -> Dictionary:
	var gen := BiomeWorldGenerator.new()
	gen.configure(def, seed_val)
	var world := gen._create_world_scaffold()
	root.add_child(world)
	gen._populate_biomes(world)
	var ponds_parent := world.get_node("Ponds") as Node3D
	var mat := StandardMaterial3D.new()
	gen.ponds.build(ponds_parent, gen.water_depth, mat)
	return {"gen": gen, "world": world, "ponds_parent": ponds_parent}

func _avg_dist_to_point(fish: FishSchoolFieldScript, start_idx: int, count: int, pt_xz: Vector2) -> float:
	var sum := 0.0
	for i in range(start_idx, start_idx + count):
		var p := fish.get_fish_position(i)
		sum += Vector2(p.x, p.z).distance_to(pt_xz)
	return sum / float(maxi(1, count))

func _avg_speed(fish: FishSchoolFieldScript, start_idx: int, count: int) -> float:
	var sum := 0.0
	for i in range(start_idx, start_idx + count):
		sum += fish.get_fish_speed(i)
	return sum / float(maxi(1, count))

func _test_archipelago_spawn_and_boids() -> void:
	var seed_val := 779340
	var built := _build_world_with_ponds(WorldDefinition.create_world_b(seed_val), seed_val)
	var gen: BiomeWorldGenerator = built["gen"]
	var world: Node3D = built["world"]
	var ponds_parent: Node3D = built["ponds_parent"]

	var fish := ponds_parent.get_node_or_null("FishSchools") as FishSchoolFieldScript
	check(fish != null, "Archipelago world spawns FishSchools (FishSchoolField) under Ponds")
	if fish == null:
		world.free()
		return

	var school_count := fish.get_school_count()
	var fish_count := fish.get_fish_count()
	var coastal_schools := 0
	var coastal_fish := 0
	for s in range(school_count):
		var r := fish.get_school_home(s).length()
		if r <= 80.0:
			coastal_schools += 1
			coastal_fish += fish.get_school_fish_range(s).y
	print("Archipelago fish spawned: %d schools, %d total fish | within r<=80m: %d schools, %d fish" % [
		school_count, fish_count, coastal_schools, coastal_fish
	])
	check(school_count >= 95 and school_count <= 120, "School count in 95..120 range (%d)" % school_count)
	check(fish_count >= 1800, "Total silhouette fish >= 1800 (%d)" % fish_count)

	var mm_inst := fish.get_multimesh_instance()
	check(mm_inst != null and mm_inst.multimesh != null and mm_inst.multimesh.instance_count == fish_count,
		"Single MultiMeshInstance3D renders all %d fish" % fish_count)

	check(coastal_schools >= 8, "At least 8 coastal schools within r <= 80m of origin (%d found)" % coastal_schools)

	# Verify World B water surface uses clearer archipelago absorption uniform.
	var sea_chunk := ponds_parent.get_node_or_null("SeaChunk_0_0") as MeshInstance3D
	if sea_chunk == null:
		for child in ponds_parent.get_children():
			if child is MeshInstance3D and String(child.name).begins_with("SeaChunk_"):
				sea_chunk = child as MeshInstance3D
				break
	var sea_mat := sea_chunk.material_override as ShaderMaterial if sea_chunk != null else null
	var sea_abs: Variant = sea_mat.get_shader_parameter("absorption") if sea_mat != null else null
	check(sea_abs is Vector3 and (sea_abs as Vector3).is_equal_approx(Vector3(1.65, 0.54, 0.36)),
		"World B water material sets archipelago absorption Vector3(1.65, 0.54, 0.36) (got %s)" % str(sea_abs))

	# Verify all fish start in valid deep water (depth >= 0.60 m) and below PondField.LEVEL
	var all_spawn_valid := true
	for i in range(fish_count):
		var pos := fish.get_fish_position(i)
		var depth := gen.ponds.blocks.depth_at(Vector2(pos.x, pos.z))
		if depth < 0.60 or pos.y >= PondFieldScript.LEVEL:
			all_spawn_valid = false
			push_error("Fish %d invalid spawn pos=%s depth=%.2f" % [i, str(pos), depth])
			break
	check(all_spawn_valid, "All %d fish start in valid deep water (depth >= 0.60 m) below PondField.LEVEL" % fish_count)

	# Record initial positions, then step simulation with no players (all schools active)
	var init_positions := PackedVector2Array()
	init_positions.resize(fish_count)
	for i in range(fish_count):
		var p := fish.get_fish_position(i)
		init_positions[i] = Vector2(p.x, p.z)

	for _step in range(60):
		fish.step_simulation(0.05, [])

	var moved_count := 0
	var all_in_water := true
	var all_below_level := true
	for i in range(fish_count):
		var pos := fish.get_fish_position(i)
		var p2 := Vector2(pos.x, pos.z)
		if p2.distance_to(init_positions[i]) > 0.25:
			moved_count += 1
		var depth := gen.ponds.blocks.depth_at(p2)
		if depth <= 0.30:
			all_in_water = false
			push_error("Fish %d left water after Boids step: pos=%s depth=%.2f" % [i, str(pos), depth])
			break
		if pos.y >= PondFieldScript.LEVEL:
			all_below_level = false
			push_error("Fish %d rose above water level: y=%.3f" % [i, pos.y])
			break

	check(moved_count == fish_count, "All fish moved during free-swim Boids simulation (%d/%d)" % [moved_count, fish_count])
	check(all_in_water, "All fish stayed in valid water (depth > 0.30 m) after 3.0s of Boids swimming")
	check(all_below_level, "All fish stayed below PondField.LEVEL after 3.0s of Boids swimming")

	# Verify cohesion (bounded spread) and separation (not stacked into a single point)
	var schools_cohesive_and_separated := true
	for s in range(school_count):
		var rng_info := fish.get_school_fish_range(s)
		var center := fish.get_school_center(s)
		var max_spread := 0.0
		var min_pair_dist := 999.0
		for i in range(rng_info.x, rng_info.x + rng_info.y):
			var pi := fish.get_fish_position(i)
			var pi2 := Vector2(pi.x, pi.z)
			max_spread = maxf(max_spread, pi2.distance_to(center))
			for j in range(i + 1, rng_info.x + rng_info.y):
				var pj := fish.get_fish_position(j)
				min_pair_dist = minf(min_pair_dist, pi2.distance_to(Vector2(pj.x, pj.z)))
		if max_spread > 22.0 or min_pair_dist < 0.05:
			schools_cohesive_and_separated = false
			push_error("School %d failed cohesion/separation: max_spread=%.2f min_pair=%.3f" % [s, max_spread, min_pair_dist])
			break
	check(schools_cohesive_and_separated, "Schools maintain Boids cohesion and separation")

	world.free()

func _test_player_avoidance_and_culling() -> void:
	var seed_val := 779340
	# Build two identical archipelago worlds to compare no-player baseline vs player-avoidance.
	var built_base := _build_world_with_ponds(WorldDefinition.create_world_b(seed_val), seed_val)
	var built_avoid := _build_world_with_ponds(WorldDefinition.create_world_b(seed_val), seed_val)

	var fish_base := built_base["ponds_parent"].get_node("FishSchools") as FishSchoolFieldScript
	var fish_avoid := built_avoid["ponds_parent"].get_node("FishSchools") as FishSchoolFieldScript

	var target_school := 0
	var rng_info := fish_avoid.get_school_fish_range(target_school)
	var school_center := fish_avoid.get_school_center(target_school)
	var player_pos := Vector3(school_center.x, 0.0, school_center.y)

	# Also pick a distant school (> 100 m away) to verify active_sim_radius culling
	var far_school := -1
	for s in range(fish_avoid.get_school_count()):
		if fish_avoid.get_school_center(s).distance_to(school_center) > 110.0:
			far_school = s
			break
	var far_init_pos := Vector3.ZERO
	var far_first_idx := -1
	if far_school >= 0:
		far_first_idx = fish_avoid.get_school_fish_range(far_school).x
		far_init_pos = fish_avoid.get_fish_position(far_first_idx)

	var init_avg_dist := _avg_dist_to_point(fish_avoid, rng_info.x, rng_info.y, school_center)
	var init_avg_speed := _avg_speed(fish_avoid, rng_info.x, rng_info.y)

	# Step both worlds for 1.5 seconds (30 * 0.05s) and track peak flee speed while inside AVOID_RADIUS
	var players: Array[Vector3] = [player_pos]
	var peak_avoid_speed := 0.0
	for _step in range(30):
		fish_base.step_simulation(0.05, [])
		fish_avoid.step_simulation(0.05, players)
		peak_avoid_speed = maxf(peak_avoid_speed, _avg_speed(fish_avoid, rng_info.x, rng_info.y))

	var base_dist := _avg_dist_to_point(fish_base, rng_info.x, rng_info.y, school_center)
	var avoid_dist := _avg_dist_to_point(fish_avoid, rng_info.x, rng_info.y, school_center)
	var base_speed := _avg_speed(fish_base, rng_info.x, rng_info.y)
	var avoid_speed := _avg_speed(fish_avoid, rng_info.x, rng_info.y)

	print("Player avoidance: init_dist=%.2fm, baseline_dist=%.2fm, avoid_dist=%.2fm | init_spd=%.2f, base_spd=%.2f, peak_avoid_spd=%.2f, end_avoid_spd=%.2f" % [
		init_avg_dist, base_dist, avoid_dist, init_avg_speed, base_speed, peak_avoid_speed, avoid_speed
	])
	check(avoid_dist > init_avg_dist + 1.8 and avoid_dist > base_dist + 1.4,
		"Fish actively steer away from player (avoid_dist=%.2fm vs baseline=%.2fm)" % [avoid_dist, base_dist])
	check(peak_avoid_speed > base_speed + 2.5 and peak_avoid_speed > 4.0,
		"Startled fish enter high burst speed while fleeing (peak_avoid_spd=%.2f vs base_spd=%.2f m/s)" % [peak_avoid_speed, base_speed])

	if far_school >= 0:
		var far_after := fish_avoid.get_fish_position(far_first_idx)
		check(far_after.distance_to(far_init_pos) < 0.001,
			"Schools outside active_sim_radius sleep at 0 CPU cost")

	built_base["world"].free()
	built_avoid["world"].free()

func _test_world_a_no_ocean_fish() -> void:
	var seed_val := 779340
	var built := _build_world_with_ponds(WorldDefinition.create_world_a(seed_val), seed_val)
	var ponds_parent: Node3D = built["ponds_parent"]
	var fish := ponds_parent.get_node_or_null("FishSchools")
	check(fish == null, "World A (not is_archipelago) does NOT spawn ocean FishSchools")
	built["world"].free()

func run() -> void:
	_test_archipelago_spawn_and_boids()
	_test_player_avoidance_and_culling()
	_test_world_a_no_ocean_fish()
	print("Fish Boids test failures: %d" % failures)
	quit(int(failures > 0))
