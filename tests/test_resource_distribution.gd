extends SceneTree

const SEEDS := [779340, 905217, 123456, 424242, 888888]
const SECTORS := 8
const MID_OUTER := 180.0

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error("[FAIL] " + label)
	else:
		print("[PASS] " + label)

func _collect_layout(world: Node3D) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for child in world.get_node("Resources").get_children():
		if child is ResourceNode:
			out.append({
				"name": String(child.name),
				"item_id": String(child.item_id),
				"pos": Vector3(child.position),
				"yield": int(child.max_yield),
			})
	return out

func run() -> void:
	# 1. Determinism check (World A and World B)
	for is_a in [true, false]:
		var s := SEEDS[0]
		var layouts: Array = []
		for _run in range(2):
			var def := WorldDefinition.create_world_a(s) if is_a else WorldDefinition.create_world_b(s)
			var gen := BiomeWorldGenerator.new()
			gen.configure(def, s)
			var world := gen._create_world_scaffold()
			root.add_child(world)
			gen._populate_biomes(world)
			layouts.append(_collect_layout(world))
			world.free()
			await process_frame
		var same: bool = layouts[0].size() == layouts[1].size()
		if same:
			for i in range(layouts[0].size()):
				var a: Dictionary = layouts[0][i]
				var b: Dictionary = layouts[1][i]
				if a["name"] != b["name"] or a["item_id"] != b["item_id"] or a["yield"] != b["yield"] or a["pos"].distance_to(b["pos"]) > 0.001:
					same = false
					break
		check(same, "Deterministic resource layout for %s seed=%d (%d nodes)" % ["world_a" if is_a else "world_b", s, layouts[0].size()])

	# 2. Multi-seed distribution, clustering, and placement safety
	var core_a := ["mat_fiber", "mat_metal", "mat_adhesive_fruit", "mat_extension_leaf", "mat_crystal", "mat_resin", "mat_wood", "mat_gel", "mat_moss"]
	var core_b := ["mat_adhesive_fruit", "mat_extension_leaf", "mat_crystal", "mat_resin", "mat_wood", "mat_gel", "mat_moss"]

	for is_a in [true, false]:
		var label := "world_a" if is_a else "world_b"
		var core_ids := core_a if is_a else core_b
		var all_seeds_ok := true
		var bad_spawns := 0
		var cluster_ratio_ok := true
		for s in SEEDS:
			var def := WorldDefinition.create_world_a(s) if is_a else WorldDefinition.create_world_b(s)
			var gen := BiomeWorldGenerator.new()
			gen.configure(def, s)
			var world := gen._create_world_scaffold()
			root.add_child(world)
			gen._populate_biomes(world)

			if is_a:
				var phase_x := Vector2.ZERO
				var phase_z := Vector2.ZERO
				var samples := 0
				for resource in world.get_node("Resources").get_children():
					if resource is ResourceNode:
						phase_x += Vector2.from_angle(TAU * resource.position.x / 16.0)
						phase_z += Vector2.from_angle(TAU * resource.position.z / 16.0)
						samples += 1
				check(maxf(phase_x.length(), phase_z.length()) < 0.12 * samples,
					"World A has no dominant 16 m field grid, seed=%d" % s)
				var safe := true
				var roadside := 0
				var ranges := {
					"GiantBeetle": BiomeWorldGenerator.GiantBeetleScript.SIGHT,
					"TigerBeetle": BiomeWorldGenerator.TigerBeetleScript.DETECT,
					"RhinoBeetle": BiomeWorldGenerator.GiantBeetleScript.SIGHT,
					"GiantFlameFlower": GiantSporeFlower.VOLLEY_MAX_RANGE,
				}
				for obj in world.get_node("Props").get_children():
					var kind := String(obj.name).get_slice("_", 0)
					if kind in ranges:
						var pos := Vector2(obj.position.x, obj.position.z)
						var limit := 32.0 if kind == "GiantBeetle" else 46.0
						var distance := gen._distance_to_lantern_edges(pos)
						var clearance := float(ranges[kind]) + 0.5
						if kind == "GiantBeetle" and pos.length() >= 48.0:
							clearance = 7.0
							if distance <= 12.0:
								roadside += 1
						if pos.length() < limit or distance < clearance:
							safe = false
				check(safe, "Grass encounters respect road and base clearance, seed=%d" % s)
				check(roadside >= 20, "Common beetles reach lamp verges beyond camp, seed=%d" % s)
				check(gen.stats.giant_beetles >= 70 and gen.stats.tiger_beetles == 13
					and gen.stats.rhino_beetles == 13 and gen.stats.giant_flame_flowers == 13
					and gen.stats.giant_spore_flowers == 11,
					"Standard world keeps grass encounter budgets, seed=%d" % s)

			var by_id: Dictionary = {}
			var sec_cov: Dictionary = {}
			var mid_cov: Dictionary = {}
			for iid in core_ids:
				by_id[iid] = []
				var a1: Array[int] = []
				a1.resize(SECTORS)
				a1.fill(0)
				sec_cov[iid] = a1
				var a2: Array[int] = []
				a2.resize(SECTORS)
				a2.fill(0)
				mid_cov[iid] = a2

			for child in world.get_node("Resources").get_children():
				if not (child is ResourceNode):
					continue
				var iid: String = child.item_id
				var p := Vector2(child.position.x, child.position.z)
				var d := p.length()
				if iid != "mat_bubble_fruit":
					# Ship footprint & doorway clearance
					if d < 6.0:
						bad_spawns += 1
					if absf(p.x) < 3.6 and p.y >= 0.0 and p.y <= 9.5:
						bad_spawns += 1
					# Water & ruin clearance
					var depth := gen.water_depth(p.x, p.y)
					if iid == ResourceNode.INK_SAC:
						if is_a or depth < 1.0:
							bad_spawns += 1
					elif depth > 0.0:
						bad_spawns += 1
					if gen.is_under_ruin_or_chest(p):
						bad_spawns += 1
					# The ocean reaches the actual stepped rim, beyond the dry field's inset.
					if iid == ResourceNode.INK_SAC:
						if not gen.turf_map.rim.contains(p):
							bad_spawns += 1
					elif d > gen.turf_map.rim.inner_radius:
						bad_spawns += 1
				if by_id.has(iid):
					by_id[iid].append(p)
					var ang := fposmod(atan2(p.y, p.x), TAU)
					var sec := mini(SECTORS - 1, int(floor(ang / (TAU / SECTORS))))
					sec_cov[iid][sec] += 1
					if d >= 20.0 and d <= MID_OUTER:
						mid_cov[iid][sec] += 1

			# Verify sector coverage for all core resources
			for iid in core_ids:
				var full_sectors := 0
				var mid_sectors := 0
				for sec in range(SECTORS):
					if sec_cov[iid][sec] > 0:
						full_sectors += 1
					if mid_cov[iid][sec] > 0:
						mid_sectors += 1
				if full_sectors < SECTORS or mid_sectors < SECTORS:
					all_seeds_ok = false
					push_error("%s seed=%d %s coverage full=%d/%d mid=%d/%d" % [label, s, iid, full_sectors, SECTORS, mid_sectors, SECTORS])

			if is_a:
				var fiber_count: int = by_id["mat_fiber"].size()
				var metal_count: int = by_id["mat_metal"].size()
				if fiber_count < 42 or metal_count < 32:
					all_seeds_ok = false
					push_error("world_a seed=%d low counts fiber=%d metal=%d" % [s, fiber_count, metal_count])
				# Verify rich clusters remain intact (each thorn district has 2 nodes within 3m, ore has 4 within 3.5m)
				for center in gen.get_debug_landmarks("thicket"):
					var near := 0
					for pt: Vector2 in by_id["mat_fiber"]:
						if center.distance_to(pt) < 3.0:
							near += 1
					if near != 2:
						cluster_ratio_ok = false
						push_error("world_a seed=%d thorn district at %s has %d nodes (expected 2)" % [s, center, near])
				for center in gen.get_debug_landmarks("ore"):
					var near_ore := 0
					for pt: Vector2 in by_id["mat_metal"]:
						if center.distance_to(pt) < 3.5:
							near_ore += 1
					if near_ore != 3:
						cluster_ratio_ok = false
						push_error("world_a seed=%d ore district at %s has %d metal nodes (expected 3)" % [s, center, near_ore])

			# Verify sparse scatter is a small fraction (<10%) of total resources (clusters dominate)
			var scatter_n := int(gen.stats.get("sector_scatter", 0))
			var total_n := int(gen.stats.get("resources", 0))
			if total_n <= 0 or float(scatter_n) / float(total_n) >= 0.10:
				cluster_ratio_ok = false
				push_error("%s seed=%d scatter share too high: %d / %d" % [label, s, scatter_n, total_n])

			# Verify biome veins still exhibit strong spatial clustering (majority of mat_wood have neighbor within 6.5m)
			var wood_pts: Array = by_id["mat_wood"]
			var clustered_wood := 0
			for i in range(wood_pts.size()):
				var p1: Vector2 = wood_pts[i]
				for j in range(wood_pts.size()):
					if i != j and p1.distance_squared_to(wood_pts[j]) <= 6.5 * 6.5:
						clustered_wood += 1
						break
			if wood_pts.size() > 0 and float(clustered_wood) / float(wood_pts.size()) < 0.70:
				cluster_ratio_ok = false
				push_error("%s seed=%d mat_wood clustering ratio too low: %d / %d" % [label, s, clustered_wood, wood_pts.size()])

			world.free()
			await process_frame

		check(all_seeds_ok, "%s: all core resources present with 8/8 full & mid-ring sector coverage across %d seeds" % [label, SEEDS.size()])
		check(bad_spawns == 0, "%s: zero invalid spawns (ship/doorway/water/ruin/rim) across %d seeds (found %d)" % [label, SEEDS.size(), bad_spawns])
		check(cluster_ratio_ok, "%s: rich clusters preserved and sparse scatter < 10%% of total across %d seeds" % [label, SEEDS.size()])

	# 3. Zero-richness guard
	var zero_def := WorldDefinition.create_world_a(SEEDS[0])
	zero_def.resource_richness = 0.0
	var zero_gen := BiomeWorldGenerator.new()
	zero_gen.configure(zero_def, SEEDS[0])
	var zero_world := zero_gen._create_world_scaffold()
	root.add_child(zero_world)
	zero_gen._populate_biomes(zero_world)
	check(int(zero_gen.stats.get("sector_scatter", -1)) == 0 and zero_gen._forest_districts.is_empty(), "resource_richness=0.0 produces zero districts and zero sector scatter")
	zero_world.free()
	await process_frame

	print("Resource distribution test failures: ", failures)
	quit(int(failures > 0))
