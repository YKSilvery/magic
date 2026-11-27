# godot --headless --script res://tests/test_ruin_sites.gd
extends SceneTree

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		failures += 1

func generate(def: WorldDefinition) -> Transform3D:
	var generator := BiomeWorldGenerator.new()
	generator.configure(def, def.world_seed)
	var props := Node3D.new()
	if generator._place_ruin_site(props) != 2:
		check(false, "Missing ruin and chest for seed %d" % def.world_seed)
		props.free()
		return Transform3D.IDENTITY
	var ruin := props.get_node("PortalRuin") as Node3D
	var chest := props.get_node("TreasureChest") as Node3D
	var heading := ruin.transform
	var chest_offset := ruin.transform.affine_inverse() * chest.position
	check(Vector2(chest_offset.x, chest_offset.z).distance_to(Vector2(3.15, 1.80)) < 0.001, "Chest lost its position relative to the arch")
	for prop: Node3D in [ruin, chest]:
		var p := Vector2(prop.position.x, prop.position.z)
		check(p.length() > 10.0 and p.length() < WorldDefinition.WORLD_RADIUS - 1.3, "Site intersects the base or boundary")
		check(generator.is_under_ruin_or_chest(p), "Rotated foliage exclusion missed the model")
		for offset: Vector2 in [Vector2.ZERO, Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
			var edge := p + offset
			check(generator.water_depth(edge.x, edge.y) == 0.0, "Site intersects water")
	props.free()
	return heading

func run() -> void:
	for second_world in [false, true]:
		var quadrants := {}
		var facings := {}
		var distances := {}
		for i in 24:
			var world_seed := 158827 + i * 7919
			var def := WorldDefinition.create_world_b(world_seed) if second_world else WorldDefinition.create_world_a(world_seed)
			var site := generate(def)
			var p := Vector2(site.origin.x, site.origin.z)
			quadrants[floori(wrapf(p.angle(), 0.0, TAU) / (PI / 2.0))] = true
			facings[floori(wrapf(site.basis.get_euler().y, 0.0, TAU) / (PI / 2.0))] = true
			distances[floori(p.length() / 24.0)] = true
			if i == 0:
				check(site.is_equal_approx(generate(def)), "Reload changed a seeded ruin")
		check(quadrants.size() == 4 and facings.size() == 4 and distances.size() >= 3, "Placement or orientation is concentrated in one part of the map")
		print("24 seeded sites, world ", "B" if second_world else "A", ": ", quadrants.size(), " map quadrants, ", facings.size(), " facing quadrants, ", distances.size(), " radial bands")
	print("Ruin site failures: ", failures)
	quit(1 if failures else 0)
