extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var game: GameRoot = preload("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	game.audio_synth.set_muted(true)
	game._start_new_run(false, 905217)
	while game.is_generating_world:
		await process_frame
	var spring = get_first_node_in_group("liquid_springs")
	var center: Vector3 = spring.global_position
	var failed := 0
	for side: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.BACK]:
		spring.restore({})
		var start: Vector3 = center + side * 3.0
		start.y = game.world_controller.get_ground_height_at(start) + 0.05
		game.player.reset_position(start)
		for i in 12: await physics_frame
		var aim := center + side * 0.15 + Vector3.UP * WorldController.WATER_LEVEL
		game._handle_world_left_click(game.camera_rig.camera.unproject_position(aim))
		if game.player._requested_move_target.distance_to(aim) > 0.02:
			print("FAIL click was redirected: ",game.player._requested_move_target - aim)
			failed += 1
		for i in 135: await physics_frame
		var offset := game.player.global_position - aim
		var ok: bool = Vector2(offset.x, offset.z).length() < 0.10 and game.world_controller.get_spring_at(game.player.global_position) == spring and spring.volume < spring.CAPACITY
		print("PASS" if ok else "FAIL", " spring walk from ", side, " offset ", game.player.global_position - center, " volume ", spring.volume)
		failed += int(not ok)
	var vessel := ItemInstance.new("glass_vial", 1, 83.0)
	game.inventory.main_hand_item = vessel
	var items := game.world_controller.get_world_items_parent()
	game.player.reset_position(center + Vector3(0, 0.1, 3))
	for i in 10: await physics_frame
	game._throw_main_hand_at(center + Vector3.BACK * 5)
	var thrown := items.get_child(-1) as PhysicalItem if items.get_child_count() > 0 else null
	var released := game.inventory.main_hand_item == null and thrown != null and thrown.item_id == "glass_vial" and thrown.linear_velocity.z > 0.0
	print("PASS" if released else "FAIL", " R throws a physical vial in the aimed direction")
	failed += int(not released)
	quit(int(failed > 0))
