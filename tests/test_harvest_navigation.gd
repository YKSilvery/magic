extends SceneTree

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	if not ok:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame

func width(path: PackedVector3Array, z: float) -> float:
	var result := 0.0
	for point in path:
		result = maxf(result, absf(point.z - z))
	return result

func box(body: StaticBody3D, size: Vector3) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var collider := CollisionShape3D.new()
	collider.name = "TestShape"
	collider.shape = shape
	collider.position.y = size.y * 0.5
	body.add_child(collider)

func run() -> void:
	var gen := BiomeWorldGenerator.new()
	var def := WorldDefinition.create_world_a(12345)
	def.size_m = 100
	def.pond_area_share = 0
	def.courtyard_area_share = 0
	gen.configure(def, 12345)
	var level := gen._create_world_scaffold()
	root.add_child(level)
	var nav := level.get_node("NavChunks")
	nav.setup(gen)
	# This resource straddles the x=0 seam. A second obstacle must survive its removal.
	var deposit := ResourceNode.new()
	deposit.position = Vector3(0.5, 0, 5)
	level.add_child(deposit)
	box(deposit, Vector3(4, 4, 3))
	var survivor := StaticBody3D.new()
	survivor.position = Vector3(0, 0, 13)
	survivor.collision_layer = 2
	level.add_child(survivor)
	box(survivor, Vector3(4, 4, 3))
	var obstacles := gen._parse_nav_obstacles(level, null)
	for z in gen.chunk_grid:
		for x in gen.chunk_grid:
			gen._bake_nav_chunk(nav, x, z, obstacles)
	await frames(5)
	var map := root.world_3d.navigation_map
	var start := Vector3(-5, 0, 5)
	var goal := Vector3(6, 0, 5)
	for i in 120:
		await physics_frame
		var initial := NavigationServer3D.map_get_path(map, start, goal, true)
		if initial.size() >= 2 and initial[-1].distance_to(goal) < 1:
			break
	var player := PlayerController.new()
	level.add_child(player)
	player.reset_position(start)
	player.set_physics_process(false)
	player.command_move_to(goal)
	var detour := width(player._nav_waypoints, start.z)
	check(detour > 1.4, "Player path initially goes around the solid deposit (%.2f m)" % detour)
	var untouched: NavigationMesh = nav.get_node("NavChunk_0_0").navigation_mesh
	deposit.consume_yield(1)
	check(nav._dirty.is_empty(), "Partial harvest keeps the original route")
	deposit.consume_yield(deposit.remaining_yield)
	check(nav._dirty.size() == 2, "Exhausting a deposit invalidates both adjoining chunks")
	for i in 180:
		await physics_frame
		if nav._dirty.is_empty() and nav._worker == null:
			break
	await frames(6)
	var new_path := NavigationServer3D.map_get_path(map, start, goal, true)
	var new_width := width(new_path, start.z)
	check(new_path.size() >= 2 and new_width < 0.4, "Same start and destination now cross the harvested footprint (%.2f m)" % new_width)
	check(width(player._nav_waypoints, start.z) < 0.4 and width(player._path_dot_positions, start.z) < 0.4 and not player._path_dot_positions.is_empty(), "An active move and its displayed dots update without another click")
	check(nav.get_node("NavChunk_0_0").navigation_mesh == untouched, "Distant chunks retain their existing mesh")
	var around := NavigationServer3D.map_get_path(map, start + Vector3.BACK * 8, goal + Vector3.BACK * 8, true)
	check(around.size() >= 2 and width(around, 13) > 1.4, "A surviving obstacle still blocks the route after the local rebuild")
	# The log lands sideways across the walking line, away from its pivot.
	var log_node := FallenTreeLog.new()
	level.add_child(log_node)
	log_node.position = Vector3(1.5, 0.1, 1.4)
	log_node.setup_fallen_tree(null, Vector3.BACK, 7.0, 0.75)
	log_node.is_falling = false
	log_node._on_landed()
	var blocked := false
	for i in 240:
		await physics_frame
		var path := NavigationServer3D.map_get_path(map, start, goal, true)
		if path.size() >= 2 and width(path, start.z) > 1.0:
			blocked = true
			break
	check(blocked, "The fallen trunk blocks its landed footprint away from the stump")
	log_node.apply_tool_attack(100.0, ItemInstance.new("crude_axe"), start)
	var reopened := false
	for i in 240:
		await physics_frame
		var path := NavigationServer3D.map_get_path(map, start, goal, true)
		if path.size() >= 2 and width(path, start.z) < 0.4:
			reopened = true
			break
	check(reopened, "Chopping the fallen trunk reopens the same path")
	nav.obstacle_changed(survivor)
	nav._physics_process(0.0)
	check(nav._worker != null, "World teardown is exercised with a pending navigation job")
	level.free()
	await frames(2)
	quit(1 if failures else 0)
