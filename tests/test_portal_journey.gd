extends SceneTree

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)

func settle(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func run() -> void:
	var game := preload("res://scenes/main.tscn").instantiate() as GameRoot
	root.add_child(game)
	game._start_new_run(false, 779340)
	while game.is_generating_world:
		await process_frame
	var gates := get_nodes_in_group("portal_ruins")
	var broken_gates: Array[Node3D] = []
	for g: Node3D in gates:
		if not g.is_repaired():
			broken_gates.append(g)
	if broken_gates.size() < 2:
		check(false, "Seed contains two reachable broken portals")
		quit(1)
		return
	var source: Node3D = broken_gates[0]
	var target: Node3D = broken_gates[1]
	var player := game.player
	var inv := game.inventory
	var chart := game.exploration_map
	var liquid := ItemDatabase.get_item("fuel")
	check(liquid.is_liquid and not inv.add_instance(ItemInstance.new("fuel")) and inv.add_item("fuel", 1) == 0
			and game.interaction_controller.spawn_physical_item(ItemInstance.new("fuel"), Vector3.ZERO) == null,
			"Raw fuel cannot enter the backpack or spawn as a loose drop")
	# Brew two units, then divide them between a carried bowl and the held vial.
	var bowl := ItemInstance.new("wood_bowl")
	var vial := ItemInstance.new("glass_vial")
	inv.add_instance(bowl)
	inv.add_instance(vial)
	inv.add_item("mat_crystal", 1)
	inv.add_item("mat_resin", 1)
	var brew := game.brewing_ui
	brew.open_portable_panel(bowl)
	brew._selected_recipe = ItemDatabase.get_recipe("mortar_fuel")
	brew._on_start_grinding()
	brew._advance_grinding(1000, true)
	check(is_equal_approx(bowl.get_contents_total_units(), 2.0) and inv.get_item_count("fuel") == 0,
			"Grinding yields two units of liquid in the bowl")
	brew.close_panel()
	inv.transfer_contents(bowl, vial, 1.25)
	inv.equip_to_main_hand_from_stack(inv.stacks.find(vial))
	var mixed := ItemInstance.new("glass_vial", 1, 100.0, {"fuel": 1.0, "potion_jump": 1.0})
	inv.add_instance(mixed)
	for gate: Node3D in [target, source]:
		player.reset_position(gate.get_arrival_position() + Vector3.UP * 0.15)
		await settle(8)
		var arch_center := gate.to_global(Vector3(0.17, 1.31, -0.07))
		game._update_hover_tooltip(game.camera_rig.camera.unproject_position(arch_center), root.get_mouse_position())
		check(game.hover_tooltip.repair_target == gate and game.hover_tooltip._body_lbl.text.contains("纯跃迁燃料"),
				"Hovering the nearby arch shows the button and its material costs")
		if gate == target:
			check(game.hover_tooltip._repair_button.disabled, "Missing metal disables confirmation while keeping the cost visible")
			inv.add_item("mat_metal", 6)
		game.interaction_controller._on_interact_target_reached(gate)
		check(not gate.is_repaired() and game.hover_tooltip.repair_target == gate and not game.hover_tooltip._repair_button.disabled, "Nearby selection opens the repair offer without payment")
		await process_frame
		var click_repair := InputEventMouseButton.new()
		click_repair.position = game.hover_tooltip._repair_button.get_global_rect().get_center()
		click_repair.button_index = MOUSE_BUTTON_LEFT
		for down in [true, false]:
			click_repair.pressed = down
			root.push_input(click_repair, true)
		check(gate.is_operational() and chart.is_portal_discovered(gate), "Visited portal is discovered and repaired")
		if gate == target:
			var detail_info: Dictionary = target.get_hover_info(true)
			check(String(detail_info.get("body", "")).contains("另一座正在工作的传送门"), "Shift detail explains clicking another operational portal on the map to teleport")
			game.interaction_controller._on_interact_target_reached(target)
			for i in 150:
				await physics_frame
				if chart.visible:
					break
			check(chart.visible, "Entering the blue membrane with only 1 discovered operational portal still opens the map")
			if chart.visible:
				var dismiss_single := InputEventKey.new()
				dismiss_single.keycode = KEY_ESCAPE
				dismiss_single.pressed = true
				root.push_input(dismiss_single, true)
				await settle(3)
				check(not chart.visible, "Escape closes the single-portal map cleanly")
	check(inv.get_total_fuel_units() == 0.0 and inv.get_item_count("mat_metal") == 0
			and mixed.get_contents_total_units() == 2.0 and mixed.get_contents_unit_effects().flammable == 0.5, "Repair draws from held and bagged pure batches, preserving the mixture")
	game.interaction_controller._on_interact_target_reached(source)
	for i in 150:
		await physics_frame
		if chart.visible:
			break
	check(chart.visible, "Clicking the repaired gate walks into its membrane and opens the map")
	if chart.visible:
		var dismiss := InputEventKey.new()
		dismiss.keycode = KEY_ESCAPE
		dismiss.pressed = true
		root.push_input(dismiss, true)
		await settle(3)
		check(not chart.visible and source.contains_player(player), "Escape cancels in place")
		player.reset_position(source.get_arrival_position() + Vector3.UP * 0.15)
		await settle(6)
		game.interaction_controller._on_interact_target_reached(source)
		for i in 150:
			await physics_frame
			if chart.visible:
				break
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = true
		click.position = chart._dial_point(target.global_position) * chart._ui_scale()
		root.push_input(click, true)
		click.pressed = false
		root.push_input(click, true)
		await settle(5)
		check(not chart.visible and not target.contains_player(player) and player.global_position.distance_to(target.global_position) < 9.0,
				"Clicking the discovered destination lands the Slime safely without reopening the map")
	game.queue_free()
	await process_frame
	quit(int(failures > 0))
