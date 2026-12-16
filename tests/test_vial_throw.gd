extends SceneTree

const Flight := preload("res://scripts/world/thrown_vial.gd")

var game: GameRoot
var failed := 0

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await physics_frame

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failed += int(not ok)

func key(keycode: Key, down: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = down
	root.push_input(event, true)

func right_click(point: Vector3, down: bool) -> void:
	var rig := game.camera_rig
	var pixel := rig.camera.unproject_position(point) - Vector2.ONE * rig.current_overscan_px
	pixel -= Vector2(rig.subpixel_offset.x, -rig.subpixel_offset.y)
	var rect := game.world_display.get_global_rect()
	var window_pos := rect.position + rect.size * pixel / Vector2(GameConfig.RENDER_WIDTH, GameConfig.RENDER_HEIGHT)
	var button := InputEventMouseButton.new()
	button.button_index = MOUSE_BUTTON_RIGHT
	button.position = window_pos
	button.pressed = down
	root.push_input(button, true)

func point_mouse(point: Vector3, click: bool) -> void:
	var rig := game.camera_rig
	var pixel := rig.camera.unproject_position(point) - Vector2.ONE * rig.current_overscan_px
	pixel -= Vector2(rig.subpixel_offset.x, -rig.subpixel_offset.y)
	var rect := game.world_display.get_global_rect()
	var window_pos := rect.position + rect.size * pixel / Vector2(GameConfig.RENDER_WIDTH, GameConfig.RENDER_HEIGHT)
	root.warp_mouse(window_pos)
	var mouse := InputEventMouseMotion.new()
	mouse.position = window_pos
	root.push_input(mouse, true)
	if click:
		for down in [true, false]:
			var button := InputEventMouseButton.new()
			button.button_index = MOUSE_BUTTON_LEFT
			button.position = window_pos
			button.pressed = down
			root.push_input(button, true)

func equip(sample: Dictionary) -> ItemInstance:
	var vial := ItemInstance.new("glass_vial", 1, 100.0, sample)
	game.inventory.add_instance(vial)
	game.inventory.equip_to_main_hand_from_stack(game.inventory.stacks.find(vial))
	return vial

func projectiles() -> Array:
	return game.world_controller.get_world_items_parent().get_children().filter(func(n): return n is Flight)

func run() -> void:
	game = preload("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	game.audio_synth.set_muted(true)
	game._start_new_run(false, 779340)
	while game.is_generating_world:
		await process_frame
	game.clock.is_running = false # Keep dose measurements independent of decay.
	var player := game.player
	var world := game.world_controller
	var at := Vector3(3.1, 0.0, 8.0)
	at.y = world.get_ground_height_at(at) + 0.05
	player.reset_position(at)
	await frames(40)
	var vial := equip({"bubble_water": 0.5})
	game.inventory_ui.open_panel()
	await frames(2)
	point_mouse(at + Vector3.RIGHT * 2.0, false)
	right_click(at + Vector3.RIGHT * 2.0, true)
	await frames(3)
	check(game.vial_aim.held == vial and game.vial_aim.dots.visible_instance_count > 1 and game.vial_aim.landing.visible,
		"Right click over the world displays the throw preview with the default inventory open")
	point_mouse(at + Vector3.RIGHT * 2.0, true)
	await frames(48)
	check(game.vial_aim.held == vial and player.global_position.distance_to(at) > 0.6, "A world click still moves the player while aiming")
	var aim_pos := player.global_position + Vector3.BACK * 3.0
	aim_pos.y = world.get_ground_height_at(aim_pos)
	point_mouse(aim_pos, false)
	await frames(3)
	point_mouse(aim_pos, false)
	await frames(1)
	var destination := game.vial_aim.landing.global_position
	var start := game.vial_aim.launch_point(player)
	check(Vector2(destination.x - aim_pos.x, destination.z - aim_pos.z).length() < 0.75, "Parabola lands directly at the cursor position without charge-up")
	right_click(aim_pos, false)
	game.inventory_ui.close_panel()
	var flights := projectiles()
	check(game.inventory.get_main_hand_item() == null and flights.size() == 1 and not game.vial_aim.visible, "Releasing right click spends the vessel exactly once")
	if flights.size() == 1:
		var flight: Node3D = flights[0]
		check(flight._velocity.z > 5.0 and absf(flight._velocity.x) < 0.75, "Direct cursor landing determines the launch velocity")
		var last := start
		var apex := start.y
		for i in 180:
			await physics_frame
			if not is_instance_valid(flight) or flight.is_queued_for_deletion():
				break
			last = flight.global_position
			apex = maxf(apex, last.y)
		check(apex > start.y + 0.1 and last.distance_to(destination) < 0.30 and vial.contents.is_empty(),
			"Short throw rises %.2fm and breaks %.2fm from the predicted contact" % [apex - start.y, last.distance_to(destination)])
	await frames(3)
	var one := equip({"bubble_water": 0.5})
	game.slime_stats.apply_damage(40.0, true)
	var before := game.slime_stats.mass
	game.slime_stats.effects.reset()
	# Intercept a short throw on a wall inside splash reach of the thrower.
	var wall := StaticBody3D.new()
	var solid := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4.0, 3.0, 0.16)
	solid.shape = box
	wall.add_child(solid)
	game.add_child(wall)
	wall.global_position = player.global_position + Vector3(0, 1, 0.98)
	var patrol_script := preload("res://scripts/world/ancient_patroller.gd")
	var nearby := patrol_script.new()
	var outside := patrol_script.new()
	for patrol in [nearby, outside]:
		patrol.setup()
		game.add_child(patrol)
		patrol.set_physics_process(false)
	nearby.global_position = player.global_position + Vector3(1.4, 0, 0.7)
	outside.global_position = player.global_position + Vector3(5.0, 0, 1.0)
	await frames(3)
	point_mouse(wall.global_position, false)
	right_click(wall.global_position, true)
	await frames(5)
	var wall_hit := game.vial_aim.landing.global_position
	right_click(wall.global_position, false)
	await frames(60)
	check(absf(wall_hit.z - wall.global_position.z) < 0.25 and one.contents.is_empty() and is_equal_approx(game.slime_stats.mass, before - 17.5) and is_equal_approx(game.slime_stats.effects.get_strength("wet"), 0.25), "First wall contact splashes a half-dose onto the nearby thrower once")
	check(is_equal_approx(nearby.hp, nearby.MAX_HP - 17.5) and is_equal_approx(nearby.effects.get_strength("wet"), 0.25) and outside.hp == outside.MAX_HP and outside.effects.get_strength("wet") == 0.0, "Different vitality targets receive the same fixed splash points inside its radius only")
	var empty := equip({})
	right_click(wall.global_position, true)
	await frames(2)
	key(KEY_ESCAPE, true)
	right_click(wall.global_position, false)
	check(game.inventory.get_main_hand_item() == empty and not game.vial_aim.visible and projectiles().is_empty(), "Cancelling retains the identical bottle")
	before = game.slime_stats.mass
	right_click(wall.global_position, true)
	await frames(3)
	right_click(wall.global_position, false)
	await frames(60)
	check(game.inventory.get_main_hand_item() == null and projectiles().is_empty() and is_equal_approx(before, game.slime_stats.mass), "Empty glass shatters without applying liquid effects")
	var explosive := equip({"magic_glycerin": 0.5, "potion_jump": 0.5})
	nearby.global_position = player.global_position + Vector3.RIGHT * 1.8
	outside.global_position = player.global_position + Vector3.RIGHT * 4.5
	nearby.velocity = Vector3.ZERO
	var enemy_before: float = nearby.hp
	await frames(3)
	right_click(wall.global_position, true)
	await frames(3)
	check(is_equal_approx(game.vial_aim.landing.global_basis.x.length(), explosive.get_def().shatter_radius), "Explosive throw previews the same radius as an ordinary vial")
	key(KEY_ESCAPE, true)
	right_click(wall.global_position, false)
	game.slime_stats.set_mass_direct(200.0)
	game.slime_stats.effects.reset()
	var drunk := game.inventory.use_main_hand_item()
	check(drunk.ok and explosive.contents.is_empty() and is_equal_approx(game.slime_stats.mass, 150.0)
		and player.velocity.y > 0.0, "Drinking an explosive dose damages and launches the drinker once")
	check(is_equal_approx(nearby.hp, enemy_before - 50.0) and nearby.effects.get_strength("burning") == 0.5
		and nearby.velocity.is_zero_approx() and outside.hp == outside.MAX_HP, "Explosion burns nearby enemies without knocking patrols back")
	game.free()
	quit(1 if failed else 0)
