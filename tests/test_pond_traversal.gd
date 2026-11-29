extends SceneTree

# Run with --headless --fixed-fps 60 --script res://tests/test_pond_traversal.gd.
# Uses the main scene, real mouse projection, Jolt contacts, and the baked navmesh.
var game: GameRoot
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for _i in count:
		await physics_frame

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
	print("[PASS] " if condition else "[FAIL] ", message)

func click_world(point: Vector3) -> void:
	var rig := game.camera_rig
	var viewport_point := rig.camera.unproject_position(point)
	var padding := Vector2(rig.current_overscan_px, rig.current_overscan_px)
	var offset := Vector2(rig.subpixel_offset.x, -rig.subpixel_offset.y)
	var rel := (viewport_point - padding - offset) / Vector2(GameConfig.RENDER_WIDTH, GameConfig.RENDER_HEIGHT)
	var rect := game.world_display.get_global_rect()
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = rect.position + rel * rect.size
	game._unhandled_input(click)

func run() -> void:
	game = preload("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	game._start_new_run(false, 779340)
	while game.is_generating_world:
		await process_frame
	game.clock.is_running = false
	game.camera_rig.set_base_ortho_size(28.0)
	game.camera_rig.set_pitch_deg(63.0)
	var player := game.player
	var world := game.world_controller
	var center := Vector3(18.0, WorldController.WATER_LEVEL, 9.0)
	var bank := _west_bank()
	var dry := bank - Vector3.RIGHT * 2.2
	var shallow := bank + Vector3.RIGHT * 0.82

	player.reset_position(dry + Vector3.UP * 0.15)
	await frames(100)
	click_world(center)
	await frames(420)
	check(player._surface_float and player.position.distance_to(center) < 0.8, "Dry land to pond center by mouse")
	click_world(dry)
	await frames(460)
	check(world.get_water_depth_at(player.position) == 0.0 and player.position.distance_to(dry) < 1.0, "Buoyant Slime exits over the vertical bank")

	game.inventory.add_item("mat_crystal", 10)
	click_world(shallow + Vector3.DOWN * 1.1)
	await frames(420)
	check(player.is_on_floor() and world.get_water_depth_at(player.position) == 1.0, "Near-neutral heavy Slime can enter the first submerged shelf")
	click_world(dry)
	await frames(200)
	check(world.get_water_depth_at(player.position) > 0.0 and world.get_water_depth_at(player._move_target_pos) > 0.0, "Heavy path and destination stop on the water side")
	await _check_rock_jumps(bank, dry)
	await frames(2)
	game.inventory.add_item("mat_crystal", 5)
	for strength: float in [0.3499, 0.35, 0.65]:
		player.reset_position(shallow + Vector3.DOWN)
		await frames(90)
		game.slime_stats.effects.reset()
		player.handle_space_pressed(dry)
		await frames(65)
		game.slime_stats.effects.stack("agility", strength)
		player.handle_space_released()
		await frames(180)
		var ashore := world.get_water_depth_at(player.position) == 0.0 and player.is_on_floor()
		check(ashore == (strength >= 0.35), "Loaded shore jump at %.2f%% agility (landed %s)" % [strength * 100.0, player.position])
	game.slime_stats.effects.reset()
	player.reset_position(shallow + Vector3.DOWN)
	game.inventory.reset()
	await frames(360)
	click_world(dry)
	await frames(400)
	check(world.get_water_depth_at(player.position) == 0.0 and player.position.distance_to(dry) < 1.05, "Shedding weight restores the route ashore")
	await _check_submerged_step()
	player.reset_position(center + Vector3.DOWN)
	await frames(420)
	check(player.get_collision_mask_value(PlayerController.SUNKEN_BANK_LAYER), "Heavy Slime is confined after sinking")
	world.load_world_b(779341)
	check(not player.get_collision_mask_value(PlayerController.SUNKEN_BANK_LAYER), "Changing worlds clears the previous shore constraint")
	game.queue_free()
	await process_frame
	quit(0 if failures == 0 else 1)

func _west_bank() -> Vector3:
	var blocks = game.world_controller._generator.ponds.blocks
	var nearest := Vector3(18.0, 0.0, 9.0)
	for cell: Vector2i in blocks.by_pond[0]:
		if int(blocks.levels[cell]) != 1 or blocks.levels.has(cell + Vector2i.LEFT):
			continue
		var quad: PackedVector2Array = blocks.quad(cell)
		var middle := quad[0].lerp(quad[3], 0.5)
		var edge := Vector3(middle.x, 0.0, middle.y)
		var anchor := Vector3(9.0, 0.0, 9.0)
		if edge.distance_to(anchor) < nearest.distance_to(anchor):
			nearest = edge
	return nearest

func _check_rock_jumps(bank: Vector3, dry: Vector3) -> void:
	var player := game.player
	var rock := StaticBody3D.new()
	var collider := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.95, 0.86, 1.25)
	collider.shape = box
	rock.add_child(collider)
	rock.position = bank + Vector3(0.82, -0.69, 0.0)
	game.add_child(rock)
	player.reset_position(rock.position + Vector3.UP * 0.47)
	await frames(75)
	check(player.is_on_floor() and player.position.y > -0.29, "Heavy Slime stands on a high submerged foothold")
	var escaped := false
	var peak := player.position.y
	var jumps := 0
	for _attempt in 4:
		player.handle_space_pressed(dry)
		await frames(65)
		player.update_charge_aim(dry)
		if player.state == PlayerController.MoveState.CHARGING:
			jumps += 1
		player.handle_space_released()
		for _i in 240:
			await physics_frame
			escaped = escaped or game.world_controller.get_water_depth_at(player.position) <= 0.0
			peak = maxf(peak, player.position.y)
	check(jumps == 4 and peak > 0.1 and not escaped, "Four charged jumps toward the bank cannot escape, even above the rim")
	rock.queue_free()

func _check_submerged_step() -> void:
	var player := game.player
	var world := game.world_controller
	var blocks = world._generator.ponds.blocks
	game.inventory.add_item("mat_crystal", 30)
	for cell: Vector2i in blocks.by_pond[0]:
		if int(blocks.levels[cell]) != 2 or int(blocks.levels.get(cell + Vector2i.RIGHT, 0)) != 1:
			continue
		var quad: PackedVector2Array = blocks.quad(cell)
		var edge := quad[1].lerp(quad[2], 0.5)
		var normal := (quad[1] - quad[2]).orthogonal().normalized()
		if normal.x < 0.0:
			normal = -normal
		var toward := Vector3(normal.x, 0.0, normal.y)
		var ledge := Vector3(edge.x, -2.1, edge.y)
		player.reset_position(ledge - toward * 0.60 + Vector3.UP * 0.02)
		await frames(90)
		player.handle_space_pressed(ledge + toward)
		await frames(65)
		player.update_charge_aim(ledge + toward)
		player.handle_space_released()
		await frames(300)
		check(world.get_water_depth_at(player.position) == 1.0 and player.is_on_floor(), "Full load can jump a one-metre submerged ledge")
		return
	check(false, "Generated pond includes an adjoining two-metre and one-metre shelf")
