extends SceneTree

const Icons = preload("res://scripts/ui/pixel_icons.gd")
var game: GameRoot
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
	print("[PASS] " if ok else "[FAIL] ", message)

func frames(count: int) -> void:
	for i in count:
		await physics_frame

func run() -> void:
	game = preload("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	game.audio_synth.set_muted(true)
	game._start_new_run(false, 779340)
	while game.is_generating_world:
		await process_frame
	var world := game.world_controller
	var player := game.player
	var inv := game.inventory
	var court := get_first_node_in_group("ancient_courtyard") as Node3D
	if court == null:
		check(false, "The first forest contains its open ruin")
		quit(1)
		return
	await frames(2)
	var atlas := Image.load_from_file(ProjectSettings.globalize_path(Icons.ATLAS_PATH))
	var gear_ok := true
	for id in ["mat_metal", "mat_parts", "mat_fiber", "crude_pick", "crude_hammer", "recipe_scroll", "advanced_platform", "cognition_crystal"]:
		var icon := Icons.get_icon(id) as AtlasTexture
		var visual := ItemMeshBuilder.build_item_visual(id)
		gear_ok = gear_ok and atlas.get_region(icon.region).get_used_rect().get_area() > 100 and visual.get_child_count() > 1
		visual.free()
	check(gear_ok, "All eight new items have painted inventory sprites and multipart drop models")
	var spot := Vector3(3.1, 0, 8.0)
	spot.y = world.get_ground_height_at(spot) + 0.06
	player.reset_position(spot)
	await frames(35)
	inv.add_item("mat_pebble", 2)
	inv.equip_to_main_hand_from_stack(inv.stacks.size() - 1)
	var before := get_nodes_in_group("physical_items")
	game._throw_main_hand_at(player.position + Vector3.FORWARD * 6.0)
	var projectile: PhysicalItem
	for drop in get_nodes_in_group("physical_items"):
		if not before.has(drop):
			projectile = drop
	check(is_instance_valid(projectile) and projectile.item_id == "mat_pebble" and projectile.linear_velocity.z < -3
			and inv.get_main_hand_item() == null and inv.get_item_count("mat_pebble") == 1,
			"An aimed throw launches exactly the held pebble into the world")
	await check_feedback_state()

	var altar := court.get_node("CognitionAltar") as Node3D
	var approach := altar.global_position + court.global_basis.z * 1.28
	approach.y = world.get_ground_height_at(approach) + 0.05
	player.reset_position(approach)
	inv.add_item("mat_metal", 1)
	inv.add_item("cognition_crystal", 1)
	await frames(55)
	var pick_at := game.camera_rig.camera.unproject_position(altar.global_position + Vector3.UP * 0.68)
	game._handle_world_left_click(pick_at)
	await frames(3)
	check(game.research_ui.visible and player.input_locked_by_ui and game.inventory_ui.get_right_mode() == "research", "Selecting the real altar opens the backpack workspace")
	if game.research_ui.visible:
		game.research_ui._tabs[1].pressed.emit()
		for stack in inv.stacks:
			if stack.item_id in ["mat_metal", "cognition_crystal"]:
				game.inventory_ui._grid_widget.item_clicked.emit({"inst": stack})
		check(game.research_ui._submit.disabled and RecipeUnlockManager.is_unlocked("craft_advanced_platform")
				and inv.get_item_count("mat_metal") == 1 and inv.get_item_count("cognition_crystal") == 1,
				"The first-layer altar keeps both offerings when every available blueprint is already known")
		var escape := InputEventKey.new()
		escape.keycode = KEY_ESCAPE
		escape.pressed = true
		game._unhandled_input(escape)
		await frames(2)
		check(not game.research_ui.visible and not player.input_locked_by_ui, "Escape returns control to the Slime")
	if DisplayServer.get_name() != "headless":
		await check_display_pixels()
	game.queue_free()
	await process_frame
	quit(1 if failures else 0)

func check_feedback_state() -> void:
	var stats := game.slime_stats
	stats.apply_damage(15, true, "穿刺")
	await frames(2)
	check(float(game.world_display_material.get_shader_parameter("hurt_pulse")) > 0.3,
			"A hit produces a full-screen pulse in the world display")
	await frames(65)
	check(is_zero_approx(game.world_display_material.get_shader_parameter("hurt_pulse")), "The direct-hit flash settles")
	stats.set_mass_direct(40)
	var previous_at_17 := 1.0 - smoothstep(0.0, 0.30, 0.17)
	check(absf(float(game.world_display_material.get_shader_parameter("low_health")) - previous_at_17) < 0.01,
			"The 40% filter matches the previous 17% intensity")
	stats.set_mass_direct(12)
	check(float(game.world_display_material.get_shader_parameter("low_health")) > 0.5, "Low mass activates the peripheral red ring and radial blur")
	stats.apply_damage(1.0, true, "穿刺")
	await frames(2)
	var first_pulse: float = game.world_display_material.get_shader_parameter("hurt_pulse")
	stats.apply_damage(1.0, true, "穿刺")
	await frames(2)
	check(float(game.world_display_material.get_shader_parameter("hurt_pulse")) > first_pulse,
			"Repeated hits deepen the same red ring")
	await frames(64)
	check(is_zero_approx(game.world_display_material.get_shader_parameter("hurt_pulse"))
			and float(game.world_display_material.get_shader_parameter("low_health")) > 0.5,
			"The extra hit fades while the low-mass ring persists")
	stats.heal_mass(60)
	check(is_zero_approx(game.world_display_material.get_shader_parameter("low_health")), "Healing past the threshold restores the view")

# Compare the same captured world frame to isolate the shader from actor and camera motion.
func check_display_pixels() -> void:
	await RenderingServer.frame_post_draw
	var frozen := ImageTexture.create_from_image(game.world_viewport.get_texture().get_image())
	var viewport := SubViewport.new()
	viewport.size = Vector2i(GameConfig.RENDER_WIDTH, GameConfig.RENDER_HEIGHT)
	viewport.disable_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var display := TextureRect.new()
	display.texture = frozen
	display.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	display.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	display.size = viewport.size
	var mat := game.world_display_material.duplicate() as ShaderMaterial
	mat.set_shader_parameter("outline_mask_enabled", false)
	display.material = mat
	viewport.add_child(display)
	await RenderingServer.frame_post_draw
	var normal := viewport.get_texture().get_image()
	mat.set_shader_parameter("hurt_pulse", 0.85)
	await RenderingServer.frame_post_draw
	var hurt := viewport.get_texture().get_image()
	mat.set_shader_parameter("hurt_pulse", 0.0)
	mat.set_shader_parameter("low_health", 0.35)
	await RenderingServer.frame_post_draw
	var mild := viewport.get_texture().get_image()
	mat.set_shader_parameter("low_health", 0.95)
	await RenderingServer.frame_post_draw
	var severe := viewport.get_texture().get_image()
	mat.set_shader_parameter("hurt_pulse", 0.75)
	await RenderingServer.frame_post_draw
	var struck := viewport.get_texture().get_image()
	var shrinking_aperture := 0
	var deeper_red := 0
	var red_edges := 0
	var changed_edges := 0
	var changed_center := 0
	for y in range(4, viewport.size.y - 4, 3):
		for x in range(4, viewport.size.x - 4, 3):
			var at := Vector2i(x, y)
			var before := normal.get_pixelv(at)
			if x < 75 or x >= viewport.size.x - 75:
				var low := severe.get_pixelv(at)
				var hit_low := struck.get_pixelv(at)
				if hit_low.r - hit_low.g > low.r - low.g + 0.035:
					deeper_red += 1
				if before != low and low.r - low.g > before.r - before.g + 0.035:
					changed_edges += 1
				var after := hurt.get_pixelv(at)
				if after.r - after.g > before.r - before.g + 0.035:
					red_edges += 1
			elif at.distance_to(viewport.size / 2) < 85 and before == mild.get_pixelv(at) and before != severe.get_pixelv(at):
				shrinking_aperture += 1
			if at.distance_to(viewport.size / 2) < 16 and (before != struck.get_pixelv(at) or before != severe.get_pixelv(at)):
				changed_center += 1
	check(red_edges > 100, "Rendered damage visibly reddens the world frame")
	check(changed_edges > 100 and deeper_red > 100, "Low mass stays red and a hit deepens the rendered outer ring")
	check(shrinking_aperture > 100 and changed_center == 0, "Losing mass shrinks the clear disc while its center remains sharp")
	viewport.queue_free()
