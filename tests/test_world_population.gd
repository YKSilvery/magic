extends SceneTree

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)

func run() -> void:
	for seed_value in [779340, 905217]:
		var reference_density := Vector3.ZERO
		for radius: float in [120.0, 240.0, 352.0]:
			var def := WorldDefinition.create_world_a(seed_value)
			def.size_m = 2.0 * radius
			var gen := BiomeWorldGenerator.new()
			gen.configure(def, seed_value)
			var world := gen._create_world_scaffold()
			root.add_child(world)
			gen._populate_biomes(world)
			var stats := gen.stats
			var land := float(stats.island_area_m2)
			var hectares := float(stats.field_area_m2) / 10000.0
			var density := Vector3(stats.resources, stats.props, stats.rocks) / hectares
			if reference_density == Vector3.ZERO:
				reference_density = density
			else:
				var relative := density / reference_density
				check(relative[relative.min_axis_index()] > 0.65 and relative[relative.max_axis_index()] < 1.35, "Resource, prop or rock density drifted with world size: %s" % relative)
			var water := gen.ponds.blocks.levels.size() * gen.ponds.blocks.spacing ** 2 / land
			var counts := {}
			for plant in world.get_node("Resources").get_children():
				if plant.item_id == "mat_bubble_fruit":
					var coord := Vector2(plant.position.x, plant.position.z)
					var key := Vector2i(gen.ponds.blocks.logical_at(coord).floor())
					counts[key] = int(counts.get(key, 0)) + 1
			var ponds_by_size := Vector3i.ZERO
			var fruit_by_size := Vector3i.ZERO
			for columns in gen.ponds.blocks.by_pond:
				var pond_area: float = columns.size() * gen.ponds.blocks.spacing ** 2
				var crop := 0
				for cell in columns:
					crop += int(counts.get(cell, 0))
				var band := 0 if pond_area < 85.0 else (1 if pond_area < 285.0 else 2)
				ponds_by_size[band] += 1
				fruit_by_size[band] += crop
				check(crop >= floori(def.bubble_fruit_expectation(pond_area)) and crop <= ceili(def.bubble_fruit_expectation(pond_area)), "Crop outside pond's richness budget")
			check(stats.bubble_fruit == fruit_by_size.x + fruit_by_size.y + fruit_by_size.z, "Plants outside pond beds")
			if radius == WorldDefinition.WORLD_RADIUS:
				check(gen.courtyards.size() in [3, 4], "Full island needs 3 or 4 courtyards")
				check(ponds_by_size[ponds_by_size.min_axis_index()] > 0 and fruit_by_size.x < ponds_by_size.x / 2.0, "Missing pond size diversity or too many plants in small ponds")
				print("Ponds S/M/L: ", ponds_by_size, " fruit S/M/L: ", fruit_by_size)
			var rock_floor := 0.0
			for site in gen.courtyards:
				rock_floor += site.footprint_area()
				check(site.root.has_node("AncientPatroller") and site.root.has_node("Gate"), "Incomplete courtyard")
				check(gen.get_turf_at(Vector3(site.origin.x, 0, site.origin.y)) == TurfMap.TurfType.STONE, "Missing paved site")
				check(gen.water_depth(site.origin.x, site.origin.y) == 0.0, "Flooded court")
			check(absf(water - def.pond_area_share) < 0.003, "Pond area mismatch")
			check(absf(rock_floor - def.courtyard_area_budget(land, seed_value)) < 1500.0, "Missing courtyard area")
			check(stats.pebbles == def.field_count(stats.field_area_m2, WorldDefinition.LOOSE_PEBBLES_PER_HA), "Missing ground pebbles")
			check(gen._forest_districts.size() == def.field_count(stats.field_area_m2, WorldDefinition.ORE_DISTRICTS_PER_HA) + def.field_count(stats.field_area_m2, WorldDefinition.THORN_DISTRICTS_PER_HA), "Missing wild districts")
			var thorn_centers := gen.get_debug_landmarks("thicket")
			var thorn_nodes := world.get_node("Resources").get_children().filter(func(n): return n.item_id == "mat_fiber" and n.remaining_yield > 0)
			for center in thorn_centers:
				var nearby := thorn_nodes.filter(func(n): return center.distance_to(Vector2(n.position.x, n.position.z)) < 3)
				check(nearby.size() == 2, "Thorn patch missing its harvestable plants")
			var footprint := gen.RUIN_FLOOR.get_area() + gen.CHEST_FLOOR.get_area()
			check(stats.portal_sites == roundi(land * def.portal_area_share / footprint), "Missing portal sites")
			print("seed=%d R=%.0f land=%.0f field_ha=%.2f ponds=%d water=%.2f%% courts=%d ruin=%.2f%% portals=%d loose=%d patches=%d resources=%d" % [
				seed_value, radius, land, hectares, gen.ponds.basins.size(), water * 100, gen.courtyards.size(),
				100 * rock_floor / land, stats.portal_sites, stats.pebbles, gen._forest_districts.size(), stats.resources])
			world.free()
			await process_frame
	check_richness()
	print("Population failures: ", failures)
	quit(int(failures > 0))

func check_richness() -> void:
	var def := WorldDefinition.create_world_a(779340)
	def.size_m = 240.0
	def.courtyard_area_share = 0.0
	def.portal_area_share = 0.0
	var sparse := 0
	var sparse_fruit := 0
	for richness: float in [0.0, 0.5, 2.0]:
		def.resource_richness = richness
		def.pond_area_share = 0.06
		var gen := BiomeWorldGenerator.new()
		gen.configure(def, def.world_seed)
		var world := gen._create_world_scaffold()
		root.add_child(world)
		gen._populate_biomes(world)
		check(gen.courtyards.is_empty() and gen.stats.portal_sites == 0, "Disabled ruins still generated")
		var water := float(gen.stats.water_area_m2) / float(gen.stats.island_area_m2)
		check(absf(water - def.pond_area_share) < 0.003, "Configured water share ignored")
		check(not world.has_node("GroundPickups/StarterPebble0"), "Base still has guaranteed pebbles")
		var ground := world.get_node("GroundPickups").get_child_count()
		check(ground == def.field_count(gen.stats.field_area_m2, WorldDefinition.LOOSE_PEBBLES_PER_HA), "Loose pebbles use the updated density per field hectare")
		if richness == 0.0:
			check(gen.stats.bubble_fruit == 0, "Aquatic plants must obey zero richness")
			check(gen._forest_districts.is_empty() and not world.get_node("Props").find_child("PondStone_*", false, false), "Natural resources generated at zero richness")
		elif richness == 0.5:
			sparse = gen.stats.resources
			sparse_fruit = gen.stats.bubble_fruit
		else:
			check(gen.stats.resources > sparse * 2, "Common resource density did not increase")
			check(gen.stats.bubble_fruit > sparse_fruit * 2, "Higher abundance should populate the same wet beds more densely")
		world.free()
