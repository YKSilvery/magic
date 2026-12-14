# godot --headless --fixed-fps 60 -s tests/test_archipelago_lanterns.gd
extends SceneTree

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

func run() -> void:
	for world_seed in [12345, 424242, 987654, 20261214]:
		var gen := BiomeWorldGenerator.new()
		gen.configure(WorldDefinition.create_world_b(world_seed))
		var props := Node3D.new()
		root.add_child(props)
		# Reserve the real portal/chest footprints before picking island sites.
		gen._place_ruin_site(props)
		gen._plan_lantern_graph()
		var graph := gen.lantern_graph_nodes.duplicate(true)
		gen._plan_lantern_graph()
		check(graph == gen.lantern_graph_nodes, "unstable lantern IDs or targets")
		check(gen._spawn_waystone_lanterns(props) == graph.size(), "incomplete spawn")
		verify_graph(gen, props)
		props.free()
		await process_frame
	print("Archipelago lantern failures: ", failures)
	quit(1 if failures else 0)

func verify_graph(gen: BiomeWorldGenerator, props: Node3D) -> void:
	var nodes := gen.lantern_graph_nodes
	var covered := {}
	var roots := 0
	var max_depth := 0
	var edges := {}
	for edge in gen.lantern_graph_edges:
		if not edge.is_landmark_link:
			edges[edge.to_id] = edge.from_id
	for node in nodes:
		var p: Vector2 = node.pos2d
		var lamp := props.get_node("WaystoneLantern_%d" % node.id) as WaystoneLantern
		check(lamp.global_position == node.pos and lamp.child_targets == node.child_targets, "spawned graph mismatch")
		check(gen.water_depth(p.x, p.y) == 0 and gen.ponds.fraction_at(p.x, p.y) >= 1.18, "unsafe landing")
		for island in gen.ponds.islands:
			if island.signed_distance(p) <= 0.0:
				covered[island] = true
				check((node.parent_id == -1) == (island.kind == "start"), "disconnected island")
				break
		if node.parent_id == -1:
			roots += 1
			check(node.depth == 0 and not node.children.is_empty(), "starter without a route")
		else:
			var parent := nodes[node.parent_id]
			check(parent.id < node.id and parent.depth + 1 == node.depth, "cycle or invalid depth")
			check(edges.get(node.id) == parent.id and node.id in parent.children and node.pos in parent.child_targets, "broken parent link")
		max_depth = maxi(max_depth, node.depth)
		var before := props.get_child_count()
		check(lamp.light_lantern().get("first_time", false) and lamp.is_lit(), "ignition failed")
		check(not lamp.light_lantern().get("first_time", true), "repeated first ignition")
		check(props.get_child_count() - before == maxi(1, lamp.child_targets.size()), "incorrect stream count")
		for i in lamp.child_targets.size():
			var stream := props.get_child(before + i) as LanternGuideStream
			check(stream != null and stream._target_world == lamp.child_targets[i] and stream.get_particle_count() > 0, "incorrect guide stream")
	for island in gen.ponds.islands:
		if island.kind != "small":
			check(covered.has(island), "missed %s island at %s" % [island.kind, island.center])
	check(roots > 0 and max_depth >= 3 and covered.size() >= 0.95 * gen.ponds.islands.size(), "insufficient coverage")
	print("seed=%d islands=%d/%d lamps=%d roots=%d depth=%d" % [gen.world_seed, covered.size(), gen.ponds.islands.size(), nodes.size(), roots, max_depth])
