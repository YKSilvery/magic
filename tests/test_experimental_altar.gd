extends SceneTree

const Experimental := preload("res://scripts/world/experimental_altar.gd")
const Altar := preload("res://scripts/world/cognition_altar.gd")
const ResearchPanel := preload("res://scripts/ui/research_panel.gd")
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	failures += int(not ok)
	print("[PASS] " if ok else "[FAIL] ", label)

func run() -> void:
	var tent := preload("res://scenes/world/old_tent.tscn").instantiate() as Node3D
	tent.position = Vector3(6, 1, -8)
	tent.rotation.y = -0.7
	root.add_child(tent)
	var offset := Vector3(-0.8, 0, -0.6)
	var yaw := 0.3
	var mini := Experimental.spawn(tent, offset, yaw) as Altar
	check(mini != null and mini.get_parent() == tent and mini.global_position.is_equal_approx(tent.to_global(offset))
			and mini.global_basis.z.is_equal_approx(tent.global_basis * Vector3.BACK.rotated(Vector3.UP, yaw)),
			"Tent-local placement and +Z facing survive parent rotation")
	var model := mini.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var bounds := model.transform * model.get_aabb()
	check(is_zero_approx(bounds.position.y) and bounds.size.x > 0.85 and bounds.size.x < 1.05
			and bounds.size.z > 0.85 and bounds.size.z < 1.05, "The prototype sits flat within one square metre")
	await physics_frame
	var hit := mini.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(
			mini.to_global(Vector3(0, 0.5, 1.2)), mini.to_global(Vector3(0, 0.5, 0)), 1 << 4))
	check(hit.get("collider") == mini and mini.is_in_group("interactables") and mini.is_in_group("cognition_altars")
			and mini.is_in_group("world_fixtures"), "The actual interaction ray hits the small solid altar")

	var full := Altar.new()
	full.name = "CognitionAltar"
	var panel := ResearchPanel.new()
	var player := PlayerController.new()
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	var controller := InteractionController.new()
	var warp := WarpController.new()
	for node in [full, panel, player, stats, inv, controller, warp]:
		root.add_child(node)
	inv.setup(stats)
	player.setup(stats, inv, null)
	player.set_physics_process(false)
	controller.setup(player, stats, inv, null, warp, null, null)
	controller.open_research_requested.connect(func(site): panel.open_for(site, inv, player))
	RecipeUnlockManager.reset_defaults()
	RecipeUnlockManager.enter_layer(2)
	inv.add_item("mat_wood", 1)
	inv.add_item("cognition_crystal", 1)
	inv.add_item("pipe_straight", 1)
	inv.add_item("mod_alternator", 1)
	var buttons := panel.find_children("*", "Button", true, false)
	check(not buttons.any(func(button): return "研究" in button.text)
			and "配方" not in ItemDatabase.get_item("cognition_crystal").description,
			"The workspace and crystal no longer offer recipe research")
	for site in [full, mini]:
		player.global_position = site.to_global(Vector3.BACK * 1.2)
		player.interact_target_reached.emit(site)
		check(panel.visible and panel._altar == site and panel._submit.text == "转换" and "配方" not in site.get_hover_info().body,
				"Shared conversion panel and hover instructions: " + site.name)
		panel.try_quick_insert_external_item(inv.stacks[1])
		check(not panel.try_quick_insert_external_item(inv.stacks[0]) and panel._submit.disabled,
				"An eligible catch-up ingredient is rejected: " + site.name)
		check(not panel.try_quick_insert_external_item(inv.stacks[2]) and panel._submit.disabled and panel._selected.is_empty(),
				"Basic routing pipes cannot be staged: " + site.name)
		panel._submit.pressed.emit()
		check(inv.get_item_count("mat_wood") == 1 and inv.get_item_count("cognition_crystal") == 1
				and not RecipeUnlockManager.is_unlocked("craft_refined_pick"), "No debit or recipe unlock: " + site.name)
		if site == full:
			panel.close_panel()
	check(mini.reserved_by.is_empty() and panel.try_quick_insert_external_item(inv.stacks[3]),
			"Rejected pipe leaves the prototype free for a functional alternator")
	panel._submit.pressed.emit()
	var choices := inv.get_module_exchange_choices()
	check(choices.size() == 3 and inv.get_item_count("mod_alternator") == 0 and inv.get_item_count("cognition_crystal") == 0,
			"Prototype debits exactly one module and crystal for three choices")
	panel.close_panel()
	player.interact_target_reached.emit(mini)
	check(panel._choices == choices and mini.available_to(player), "Closing preserves the paid prototype and its choices")
	# An unspent 0.06 kg pipe leaves a gap between whole 0.4 kg pebbles.
	inv.remove_item("pipe_straight", 1)
	var pebbles := inv.add_item("mat_pebble", 75)
	panel._outputs[0].pressed.emit()
	check(panel.visible and mini.available_to(player) and inv.get_module_exchange_choices() == choices,
			"A failed claim consumes neither the prototype nor its offer")
	inv.remove_item("mat_pebble", pebbles)
	mini.set_collapsed_state(true)
	await process_frame
	await process_frame
	player.interact_target_reached.emit(mini)
	check(not panel.visible and not mini.available_to(player), "Collapse closes and disables the prototype")
	player.global_position = full.to_global(Vector3.BACK * 1.2)
	player.interact_target_reached.emit(full)
	check(panel.visible and panel._choices == choices, "A courtyard altar resumes the same offer")
	if choices.size() == 3:
		panel._outputs[1].pressed.emit()
		check(inv.get_item_count(choices[1]) == 1 and inv.get_module_exchange_choices().is_empty(), "Cross-altar claim settles once")
		check(mini.is_queued_for_deletion() and mini.collision_layer == 0 and not mini.is_in_group("interactables")
				and full.available_to(player) and panel.visible, "Only the originating prototype breaks, even when claimed at a permanent altar")
		await create_timer(0.65).timeout
		var remnant := tent.get_child(-1, true) as MeshInstance3D
		var progress: float = remnant.get_instance_shader_parameter("dissolve_progress") if remnant != null else 0.0
		check(progress > 0.0 and progress < 1.0 and not is_instance_valid(mini), "Only a dissolving visual remains midway")
		await create_timer(1.0).timeout
		check(not is_instance_valid(remnant), "The last pixel of the prototype vanishes")
	quit(int(failures > 0))
