# godot --headless --fixed-fps 60 --script res://tests/test_treasure_chest.gd
extends SceneTree

var game: GameRoot
var failed := 0
var open_count := 0

func _initialize() -> void:
	run.call_deferred()

func tick(n: int) -> void:
	for i in n:
		await physics_frame

func check(ok: bool, message: String) -> void:
	print("PASS " if ok else "FAIL ", message)
	if not ok:
		failed += 1

func click(chest: Node3D, height := 0.39) -> void:
	var rig := game.camera_rig
	var vp := rig.camera.unproject_position(chest.global_position + Vector3.UP * height)
	var pad := Vector2.ONE * rig.current_overscan_px
	var offset := Vector2(rig.subpixel_offset.x, -rig.subpixel_offset.y)
	var rel := (vp - pad - offset) / Vector2(GameConfig.RENDER_WIDTH, GameConfig.RENDER_HEIGHT)
	var rect := game.world_display.get_global_rect()
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	event.position = rect.position + rel * rect.size
	game._unhandled_input(event)

func loot_pipeline_count() -> int:
	return int(Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_SURFACE)
			+ Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_DRAW))

func check_bottle_rewards() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 451
	var chest_script = preload("res://scripts/world/treasure_chest.gd")
	var allowed := {}
	for id in ItemDatabase.get_liquid_ids_for_layer(1):
		allowed.merge(ItemDatabase.get_item(id).effects)
	var valid := true
	var landed_flavors := {}
	var wand_count := 0
	var scroll_count := 0
	var parts_chests := 0
	var metal_chests := 0
	var total_items := 0
	for i in 300:
		var rewards: Array[ItemInstance] = chest_script.roll_rewards(1, rng)
		total_items += rewards.size()
		var bottle: ItemInstance = null
		for reward in rewards:
			if reward.item_id in ["glass_vial", "cracked_glass_vial"]:
				bottle = reward
			elif reward.item_id == "ancient_wand":
				wand_count += 1
			elif reward.get_def().category == "knowledge":
				scroll_count += 1
			elif reward.item_id == "mat_parts":
				parts_chests += 1
				valid = valid and reward.count in [1, 2]
			elif reward.item_id == "mat_metal":
				metal_chests += 1
				valid = valid and reward.count in [1, 2]
		valid = valid and bottle != null and bottle.contents.size() == 1
		if bottle != null:
			var units := bottle.get_contents_total_units()
			valid = valid and units >= bottle.get_container_capacity() * 0.25 and units <= bottle.get_container_capacity()
			for id in bottle.get_contents_unit_effects():
				valid = valid and id in allowed
				landed_flavors[id] = true
	check(valid and landed_flavors.size() == allowed.size(), "randomized bottles stay within capacity and cover the current layer")
	check(wand_count in range(15, 46), "rare wand occurs at approximately one in ten chests")
	check(scroll_count == 0, "ordinary chests never grant recipe scrolls")
	check(parts_chests in range(35, 85) and metal_chests in range(75, 135), "parts (~20%) and metal (~35%) drop rates match tuned weights")
	check(float(total_items) / 300.0 <= 4.6, "average chest item count is kept compact (~3.5 incl. wand module chance)")
	var glycerin := ItemDatabase.get_item("magic_glycerin")
	var original_layer := glycerin.layer
	glycerin.layer = 2
	check(not ItemDatabase.get_liquid_ids_for_layer(1).has(glycerin.id)
			and ItemDatabase.get_liquid_ids_for_layer(2).has(glycerin.id), "future liquids are gated by their item layer")
	glycerin.layer = original_layer

func run() -> void:
	check_bottle_rewards()
	game = preload("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	game.audio_synth.set_muted(true)
	game._start_new_run(false, 779340)
	while game.is_generating_world:
		await process_frame
	game.clock.is_running = false
	var chest = game.world_container.find_child("TreasureChest", true, false)
	if chest == null:
		push_error("Generated world is missing its ordinary chest")
		quit(1)
		return
	chest.opened.connect(func(): open_count += 1)
	var lid := chest.get_node("Model/Lid") as Node3D
	var before_loot := game.world_controller.get_world_items_parent().get_child_count()
	var before_mass := game.inventory.get_total_mass()
	var rig := game.camera_rig
	rig.target = null
	rig.global_position = chest.global_position + Vector3.UP * 0.16
	rig.yaw_angle = deg_to_rad(-28.0) + chest.rotation.y
	rig.set_pitch_deg(30.0)
	rig.set_base_ortho_size(12.0)
	game.player.reset_position(chest.global_position + Vector3(4.8, 0.05, 0.3))
	await tick(35)
	click(chest)
	check(not chest.is_open and game.player.state == PlayerController.MoveState.MOVING and game.player._pending_interact_target == chest, "closed chest schedules real click navigation")
	var waited := 0
	var pipelines_before_open := 0
	while not chest.is_open and waited < 400:
		pipelines_before_open = loot_pipeline_count()
		await physics_frame
		waited += 1
	check(chest.is_open and open_count == 1 and game.player.global_position.distance_to(chest.global_position) < 1.85, "arrival opens exactly once")
	var reward_count := game.world_controller.get_world_items_parent().get_child_count() - before_loot
	check(reward_count in [3, 4, 5, 6, 7] and is_equal_approx(before_mass, game.inventory.get_total_mass()), "Chest releases physical rewards into the world")
	var previous_angle := 0.0
	var previous_direction := 0
	var extrema: Array[float] = []
	var repeat_rejected := true
	for i in 85:
		await physics_frame
		if i == 4 and DisplayServer.get_name() != "headless" and RenderingServer.get_current_rendering_method() == "forward_plus":
			check(loot_pipeline_count() == pipelines_before_open, "first chest uses prewarmed surface and draw pipelines")
		var angle := -lid.rotation_degrees.x
		if i in [5, 12, 22, 45]:
			click(chest, 0.31)
			repeat_rejected = repeat_rejected and not chest.open_chest()
		var direction := int(signf(angle - previous_angle))
		if direction != 0 and direction != previous_direction:
			if previous_direction != 0:
				extrema.append(previous_angle)
			previous_direction = direction
		previous_angle = angle
	check(extrema.size() >= 4 and extrema[0] > 127.0 and extrema[1] < 102.0 and absf(extrema[2] - 108.0) < absf(extrema[0] - 108.0), "lid overshoots and reverses with diminishing amplitude: %s" % str(extrema))
	check(open_count == 1 and repeat_rejected and is_equal_approx(lid.rotation_degrees.x, -108.0) and not chest.is_physics_processing(), "repeated clicks and calls preserve stable final hinge")
	click(chest, 0.31)
	await tick(12)
	check(open_count == 1 and is_equal_approx(lid.rotation_degrees.x, -108.0), "open chest remains open on later click")
	check(game.world_controller.get_world_items_parent().get_child_count() <= before_loot + reward_count, "Subsequent interactions never duplicate chest rewards")
	game.queue_free()
	await process_frame
	quit(1 if failed else 0)
