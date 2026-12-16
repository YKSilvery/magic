extends SceneTree
const Patroller = preload("res://scripts/world/ancient_patroller.gd")
const Floatstone = preload("res://scripts/world/crystal_floatstone.gd")
const Catalog = preload("res://scripts/world/exploration_catalog.gd")
const TreasureChest = preload("res://scripts/world/treasure_chest.gd")
# Export populated, unplayed world A layouts. See docs/encounter-distribution.md.
func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3 or int(args[2]) < 1:
		printerr("Expected output.jsonl first_index count")
		quit(2)
		return
	var output := FileAccess.open(args[0], FileAccess.WRITE)
	if output == null:
		quit(2)
		return
	for i in range(int(args[1]), int(args[1]) + int(args[2])):
		var world_seed := 905217 + 7919 * i
		var gen := BiomeWorldGenerator.new()
		var def := WorldDefinition.create_world_a(world_seed)
		gen.configure(def, world_seed)
		gen.spawn_ground_pickup_bodies = false
		var world := gen._create_world_scaffold()
		root.add_child(world)
		var start := Time.get_ticks_msec()
		gen._populate_biomes(world)
		var elapsed := Time.get_ticks_msec() - start
		if gen.stats.get("lantern_primary_hooks", 0) <= 0 or gen.lantern_graph_edges.is_empty():
			printerr("Incomplete world, seed ", world_seed)
			world.free()
			quit(1)
			return
		var nodes := []
		var points := []
		# This light-weight export skips building water meshes and markers.
		var springs := []
		for basin in gen.ponds.basins:
			if not basin.spring_effects.is_empty():
				springs.append([basin.center.x, basin.center.y, basin.spring_effects])
				points.append([basin.center.x, basin.center.y, "spring", "LiquidSpring"])
		for n in gen.lantern_graph_nodes:
			nodes.append([n.pos2d.x, n.pos2d.y, n.parent_id])
			if n.variant == "cache":
				points.append([n.pos2d.x, n.pos2d.y, "cache_lamp", "WaystoneLantern_%d" % n.id])
		for obj in world.find_children("*", "Node3D", true, false):
			var kind := ""
			if obj is ResourceNode:
				kind = obj.item_id
			elif obj is TreasureChest:
				if obj.is_starter_chest:
					continue
				kind = "chest"
			elif obj is Patroller:
				kind = "AncientPatroller"
			elif obj is Floatstone:
				kind = "CrystalFloatstone"
			elif obj.get_parent() == world.get_node("Props"):
				kind = String(obj.name).get_slice("_", 0)
				if not Catalog.FAMILY.has(kind):
					continue
			else:
				continue
			var p: Vector3 = obj.global_position
			points.append([p.x, p.z, kind, String(obj.name)])
		var water := []
		for x in range(-117, 118):
			for z in range(-117, 118):
				if gen.water_depth(x * 3.0, z * 3.0) > 0.0:
					water.append([x, z])
		output.store_line(JSON.stringify({"seed":world_seed,"nodes":nodes,"points":points,
			"springs":springs, "catalog":Catalog.FAMILY, "water":water,"ms":elapsed,"radius":gen.turf_map.rim.inner_radius}))
		output.flush()
		print(world_seed, " points=", points.size(), " ms=", elapsed)
		world.free()
		await process_frame
	quit()
