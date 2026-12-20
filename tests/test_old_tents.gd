extends SceneTree

var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)


func run() -> void:
	var game := preload("res://scenes/main.tscn").instantiate() as GameRoot
	root.add_child(game)
	game.audio_synth.set_muted(true)
	await game._start_new_run_async(905217)
	await check_world(game)
	await check_clicks(game, get_first_node_in_group("old_tents"))
	await game.warp_to_layer_async(2, 1, true)
	await check_world(game)
	var console := game._developer_console
	for command in ["spawn", "locate", "tp"]:
		var options: PackedStringArray = console._completion_candidates(PackedStringArray([command]))
		check(options.has("tent") and options.has("old_tent"), "%s completes both tent names" % command)
	var count := get_nodes_in_group("old_tents").size()
	var result: String = console.execute(PackedStringArray(["spawn", "tent", "0", "10"]))
	check(result.contains("已生成") and get_nodes_in_group("old_tents").size() == count + 1,
		"Console adds one extra tent")
	var found: String = console.execute(PackedStringArray(["locate", "old_tent"]))
	check(found.contains("旧帐篷在 X 0.0，Z 10.0"), "Locate includes manually spawned tents at the requested coordinates")
	var tp: String = console.execute(PackedStringArray(["tp", "tent"]))
	check(tp.contains("已传送") and game.player.global_position.distance_to(Vector3(0, 0, 10)) < 5.0,
		"Teleport reaches the nearest tent")
	game.queue_free()
	await process_frame
	quit(int(failures > 0))


func check_world(game: GameRoot) -> void:
	for i in 12:
		await physics_frame
	var tents := get_nodes_in_group("old_tents")
	var stats := game.world_controller.get_generator_stats()
	check(tents.size() >= 7 and tents.size() <= 11 and stats.old_tents == tents.size(),
		"Seed %d generated %d tents" % [stats.seed, tents.size()])
	var located: String = game._developer_console.execute(PackedStringArray(["locate", "tent"]))
	check(located.contains("旧帐篷在 X"), "Locate finds naturally generated tents")
	var nav_map := game.player.nav_agent.get_navigation_map()
	var deadline := Time.get_ticks_msec() + 10000
	while not NavigationServer3D.map_get_closest_point_owner(nav_map, Vector3.ZERO).is_valid():
		if Time.get_ticks_msec() > deadline:
			check(false, "Navigation map failed to synchronize")
			return
		await physics_frame
	for tent: Node3D in tents:
		var door := tent.to_global(Vector3(0, 0, 3.7))
		var center := tent.global_position
		var path := NavigationServer3D.map_get_path(nav_map, door, center, true)
		# Paths use the voxelized surface; movement samples the actual ground Y.
		var reachable := not path.is_empty() and game.player._horiz_dist(path[0], door) < 0.35 and game.player._horiz_dist(path[-1], center) < 0.35
		var clear := not game.player.test_move(Transform3D(Basis.IDENTITY, door + Vector3.UP * 0.08), center - door)
		check(reachable and clear and game.world_controller.get_water_depth_at(center) == 0.0,
			"%s has a dry interior, open entrance and navigation path (nav=%s, clear=%s)" % [tent.name, reachable, clear])
	if not tents.is_empty():
		var tent := tents.front() as Node3D
		game.player.reset_position(tent.to_global(Vector3(0, 0.05, 3.7)))
		for i in 6:
			await physics_frame
		game.player.command_move_to(tent.global_position)
		for i in 120:
			await physics_frame
		var distance := game.player._horiz_dist(game.player.global_position, tent.global_position)
		check(distance <= 0.28, "Slime walks through the entrance and stops %.3f m from center" % distance)
		game.player.reset_position(Vector3(0, 0.15, 0.8))


func click(game: GameRoot, point: Vector3) -> void:
	var rig := game.camera_rig
	var vp := rig.camera.unproject_position(point)
	var offset := Vector2(rig.subpixel_offset.x, -rig.subpixel_offset.y)
	var rel := (vp - rig.current_overscan_px - offset) / Vector2(GameConfig.RENDER_WIDTH, GameConfig.RENDER_HEIGHT)
	var rect := game.world_display.get_global_rect()
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	event.position = rect.position + rel * rect.size
	game._unhandled_input(event)


func check_clicks(game: GameRoot, tent: OldTent) -> void:
	var player := game.player
	var rig := game.camera_rig
	player.reset_position(tent.to_global(Vector3(0, 0.05, 3.7)))
	rig.global_position = player.global_position
	rig.yaw_angle = tent.global_rotation.y
	for i in 6:
		await physics_frame
	var rear := tent.to_global(Vector3(0, 1.2, -2))
	var vp := rig.camera.unproject_position(rear)
	var grass := rig.raycast_from_viewport_pos(vp, 1)
	check(tent.to_local(grass.position).z < -3.0, "The original terrain-only ray reaches grass beyond the rear wall")
	click(game, rear)
	for i in 120:
		await physics_frame
	check(player._horiz_dist(player.global_position, tent.global_position) < 0.8,
		"Clicking the visible roof walks through the entrance")
	var item := PhysicalItem.new()
	game.world_controller.get_world_items_parent().add_child(item)
	item.setup_raw("mat_wood", 1)
	item.freeze = true
	item.global_position = tent.to_global(Vector3(0, 0.18, -3.34))
	for i in 3:
		await physics_frame
	click(game, item.global_position)
	var goal := tent.to_local(player._move_target_pos)
	check(player._pending_interact_target == null and goal.z < -0.7 and goal.z > -1.9,
		"A visible inner wall stops the click before a hidden item and the grass")
	for i in 90:
		await physics_frame
	var stopped := tent.to_local(player.global_position)
	check(stopped.z < 0.0 and player._horiz_dist(stopped, goal) <= 0.28,
		"The walk ends inside at the foot of the rear wall (goal=%s, stopped=%s)" % [goal, stopped])
	rig.yaw_angle += PI * 0.5
	item.global_position = tent.to_global(Vector3(0, 0.18, 1.25))
	for i in 4:
		await physics_frame
	click(game, item.global_position)
	check(player._pending_interact_target == item, "Visible item wins through the cutaway roof after camera rotation")
	player.stop_movement()
	item.free()
	var floor_point := tent.to_global(Vector3(-0.55, 0.0, 0.4))
	click(game, floor_point)
	check(player._horiz_dist(player._requested_move_target, floor_point) < 0.06, "An exposed floor keeps the clicked coordinates")
	var outside := tent.to_global(Vector3(0, 0, -3.4))
	click(game, outside)
	check(player._horiz_dist(player._requested_move_target, outside) < 0.06, "Visible grass behind the tent remains selectable")
	click(game, tent.to_global(Vector3(0, 0, 3.6)))
	for i in 135:
		await physics_frame
	check(tent.to_local(player.global_position).z > 3.0, "A deliberate outdoor click leads back out through the door")
	player.reset_position(Vector3(0, 0.15, 0.8))
