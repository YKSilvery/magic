extends SceneTree

const Fixture := preload("res://scripts/world/world_fixture.gd")
var game: GameRoot
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)

func run() -> void:
	game = preload("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	game.audio_synth.set_muted(true)
	game._start_new_run(false, 779340)
	while game.is_generating_world:
		await process_frame
	game.clock.is_running = false
	var court: Node3D = get_first_node_in_group("ancient_courtyard")
	var rig := game.camera_rig
	var crystal: ResourceNode = game.world_container.find_child("StarterMatCrystal", true, false)
	check(crystal != null, "Generated starter crystal available")
	var interact := game.interaction_controller
	game.player.reset_position(crystal.global_position + Vector3.RIGHT)
	rig.target = null
	rig.global_position = crystal.global_position
	var screen := rig.camera.unproject_position(crystal.global_position + Vector3.UP * 0.45)
	var blocker := StaticBody3D.new()
	blocker.collision_layer = 2
	var shape := CollisionShape3D.new()
	shape.shape = SphereShape3D.new()
	blocker.add_child(shape)
	root.add_child(blocker)
	blocker.global_position = crystal.global_position + Vector3.UP * 0.45 - rig.camera.project_ray_normal(screen) * 2
	await physics_frame
	await physics_frame
	screen = rig.camera.unproject_position(crystal.global_position + Vector3.UP * 0.45)
	var raw := rig.raycast_from_viewport_pos(screen, 31, true)
	game._update_hover_tooltip(screen, Vector2(100, 100))
	check(raw.get("collider") == blocker and rig.raycast_interactable(screen).get("collider") == crystal
			and game.hover_tooltip.visible and game.hover_tooltip._title_lbl.text == "辉能晶簇", "Hover labels the clickable vein behind a wall collision")
	blocker.free()
	var hp := crystal.current_hp
	interact._perform_harvest_attack(crystal)
	check(crystal._shake_fx != null and crystal._shake_fx.is_active() and crystal.current_hp == hp,
			"An insufficient harvesting action pushes the vein visually without mining it")
	crystal._shake_fx = null
	crystal.set_collapsed_state(true)
	interact._perform_harvest_attack(crystal)
	check(crystal._shake_fx == null and crystal.current_hp == hp, "An unavailable vein stays still")
	crystal.set_collapsed_state(false)

	var fringe: Node3D = game.world_container.find_child("GrassFringeEmbedder", true, false)
	var vertices: PackedVector3Array = fringe.static_mesh_instance.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var origin_blades := 0
	for v in vertices:
		if absf(v.x) < 2.25 and absf(v.z) < 2.25:
			origin_blades += 1
	check(origin_blades == 0 and fringe.prop_collar_count > 0 and fringe.resource_collar_count > 0,
			"No baked grass in the landing interior; actual scenery still has fringe")

	var plate = court.get_node("Plate")
	var gate = court.get_node("Gate")
	var spikes = court.get_node("Spikes")
	var spring = court.get_node("Spring")
	var chest = court.get_node("GalleryChest")
	var altar = court.get_node("CognitionAltar")
	game.player.reset_position(altar.global_position + Vector3.RIGHT * 1.6)
	game.clock.world_time = game.clock.get_stable_duration() - 0.01
	game.clock.is_running = true
	interact._on_interact_target_reached(altar)
	# The clock and frontier tick in _process. Physics catch-up can run
	# several steps without advancing either one in a headless run.
	var before := game.clock.world_time
	for frame in 5:
		await process_frame
	check(game.research_ui.visible and game.clock.world_time > before and game.collapse_controller.is_collapsing,
			"Opening research through the interaction leaves the world clock and frontier running")
	game.research_ui.close_panel()
	game.player.reset_position(altar.global_position + Vector3.RIGHT * 2)
	var forge := game.crafting_ui
	for recipe_id in ["craft_workbench", "craft_advanced_platform"]:
		var recipe := ItemDatabase.get_recipe(recipe_id)
		for input in recipe.inputs:
			game.inventory.add_item(input.item_id, input.count)
		forge.open_panel()
		forge._selected_recipe = recipe
		forge._on_start_forging()
		forge._charge_val = forge._perfect_pos
		forge._release_strike()
		forge.close_panel()
		check(game.inventory.get_item_count(recipe.output_id) == 0, recipe_id + " produces no backpack stack")
	var bench: PhysicalItem
	for item: PhysicalItem in get_nodes_in_group("physical_items"):
		if item.item_id == "advanced_platform":
			bench = item
			break
	check(bench != null and bench.durability == 100.0 and game.inventory.get_item_count("advanced_platform") == 0,
			"Crafted platform appears on the ground with its forged durability")
	var loose := interact.spawn_physical_item(ItemInstance.new("mat_parts"), altar.global_position)
	game.player.reset_position(bench.global_position + Vector3.RIGHT)
	check(game.crafting_ui.find_nearby_workbench(2) == bench, "Deployed platform supplies its station tier")
	var collapse := game.collapse_controller
	game.clock.world_time = game.clock.get_stable_duration() + game.clock.get_collapse_duration()
	game.clock.is_running = true
	collapse._process(1.0)
	game.clock.is_running = false
	for fixture in [plate, gate, spikes, spring, altar, chest]:
		check(Fixture.disabled(fixture), "%s follows the same frontier" % fixture.name)
	var mass_before := game.slime_stats.mass
	plate._entered(game.player)
	spikes.activate(game.player)
	spring.activate(game.player)
	gate.activate()
	check(not gate.gate_open and not plate.pressed and not spikes.revealed and not spring.revealed
			and game.slime_stats.mass == mass_before, "Faded sensors, direct activations and linked gates stay inert")
	check(not chest.open_chest() and not altar.available_to(game.player), "Faded chest and altar reject use")
	check(is_equal_approx(100.0 - bench.durability, 100.0 - loose.durability) and bench.durability < 100.0
			and game.crafting_ui.find_nearby_workbench(2) == bench, "Station loses durability at the loose-item rate and still supplies recipes")
	interact._on_interact_target_reached(bench)
	check(game.crafting_ui.visible and not bench.is_claimed and game.inventory.get_item_count("advanced_platform") == 0,
			"Clicking a worn platform opens crafting and leaves it on the ground")
	game.crafting_ui.close_panel()
	var plank: MeshInstance3D = gate._moving.get_child(0)
	check(plank.get_instance_shader_parameter("world_fixture") == true and not bench.is_in_group(Fixture.GROUP),
			"Only the permanent ruin uses fixture fading")
	var durability := bench.durability
	bench.freeze = true
	bench.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, bench.get_world_aabb().size.y * 0.5 + 0.08, 3.7))
	game.player.reset_position(Vector3(0, 0.08, 5.0))
	await physics_frame
	bench.freeze = false
	for i in 180:
		await physics_frame
		if game.persistent_base.door_barrier_body.collision_layer == 0 and i >= 30:
			break
	game.player.command_move_to(Vector3(0, 0, 0.5))
	for i in 220:
		await physics_frame
		if game.cargo_tracker.scan_physical_items().inside.has(bench):
			game.player.stop_movement()
			break
	check(game.cargo_tracker.scan_physical_items().inside.has(bench), "The Slime can push a metal platform through the actual ship door into cargo")
	game.warp_controller._execute_world_swap()
	await physics_frame
	await physics_frame
	check(is_instance_valid(bench) and bench.get_parent() == game.warp_controller.persistent_cargo
			and not bench.freeze and bench.durability == durability and not is_instance_valid(loose),
			"Warp keeps the complete station and its wear, while outside drops stay behind")
	if is_instance_valid(bench):
		bench.apply_durability_decay(100)
		check(bench.is_claimed and bench.is_queued_for_deletion(), "Zero durability destroys the station like any drop")
	game.queue_free()
	await process_frame
	quit(1 if failures else 0)
