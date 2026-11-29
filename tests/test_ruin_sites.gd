# godot --headless --script res://tests/test_ruin_sites.gd
extends SceneTree

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		failures += 1

func generate(def: WorldDefinition, area_thirds: Array[int]) -> Array[Transform3D]:
	var generator := BiomeWorldGenerator.new()
	generator.configure(def, def.world_seed)
	var props := Node3D.new()
	var footprints := generator.RUIN_FLOOR.get_area() + generator.CHEST_FLOOR.get_area()
	var expected := roundi(generator.turf_map.rim.area_m2 * def.portal_area_share / footprints)
	var count := generator._place_ruin_site(props)
	check(count == expected * 2, "Missing ruin and chest for seed %d" % def.world_seed)
	var results: Array[Transform3D] = []
	for i in range(0, count, 2):
		var ruin := props.get_child(i) as Node3D
		var chest := props.get_child(i + 1) as Node3D
		results.append(ruin.transform)
		var radial_fraction := Vector2(ruin.position.x, ruin.position.z).length() / generator.turf_map.rim.inner_radius
		var band := mini(2, floori(3.0 * radial_fraction * radial_fraction))
		area_thirds[band] += 1
		var chest_offset := ruin.transform.affine_inverse() * chest.position
		check(Vector2(chest_offset.x, chest_offset.z).distance_to(Vector2(3.15, 1.80)) < 0.001, "Chest lost its position relative to the arch")
		for prop: Node3D in [ruin, chest]:
			var p := Vector2(prop.position.x, prop.position.z)
			check(p.length() >= 8.0 and generator.turf_map.rim.contains(p), "Site overlaps base or lies outside playable land")
			check(generator.is_under_ruin_or_chest(p), "Rotated foliage exclusion missed the model")
			for offset: Vector2 in [Vector2.ZERO, Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
				var edge := p + offset
				check(generator.water_depth(edge.x, edge.y) == 0.0, "Site intersects water")
	props.free()
	return results

func run() -> void:
	for second_world in [false, true]:
		var quadrants := {}
		var facings := {}
		var distances := {}
		var total := 0
		var area_thirds: Array[int] = [0, 0, 0]
		for i in 4:
			var world_seed := 158827 + i * 7919
			var def := WorldDefinition.create_world_b(world_seed) if second_world else WorldDefinition.create_world_a(world_seed)
			var sites := generate(def, area_thirds)
			total += sites.size()
			for site in sites:
				var p := Vector2(site.origin.x, site.origin.z)
				quadrants[floori(wrapf(p.angle(), 0.0, TAU) / (PI / 2.0))] = true
				facings[floori(wrapf(site.basis.get_euler().y, 0.0, TAU) / (PI / 2.0))] = true
				distances[floori(p.length() / 10.0)] = true
			if i == 0:
				var replay_counts: Array[int] = [0, 0, 0]
				check(sites == generate(def, replay_counts), "Reload changed seeded ruins")
		check(quadrants.size() == 4 and facings.size() == 4 and distances.size() >= 3, "Placement or orientation is concentrated in one part of the map")
		for n in area_thirds:
			check(absf(float(n) / total - 1.0 / 3.0) < 0.12, "Uneven density across equal-area rings: %s" % str(area_thirds))
		print("Portal counts in equal-area inner/middle/outer regions: ", area_thirds)
		print(total, " sites, world ", "B" if second_world else "A", ": ", quadrants.size(), " map quadrants, ", facings.size(), " facing quadrants, ", distances.size(), " radial bands")
	print("Ruin site failures: ", failures)
	quit(1 if failures else 0)
