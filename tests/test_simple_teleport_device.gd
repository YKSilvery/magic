extends SceneTree

const PixelIcons = preload("res://scripts/ui/pixel_icons.gd")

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

func _total_device_count(inv: Inventory) -> int:
	var total := inv.get_item_count("simple_teleport_device")
	for slot_item in inv.hotbar_slots:
		if slot_item != null and slot_item.item_id == "simple_teleport_device":
			total += slot_item.count
	return total

func run() -> void:
	# 1. Item definition, recipe, icon, 3D mesh checks
	var def := ItemDatabase.get_item("simple_teleport_device")
	check(def != null and def.display_name == "简易传送仪" and def.is_consumable and def.max_stack == 5 and def.layer == 1,
			"Item definition for simple_teleport_device is registered with expected metadata")

	var recipe := ItemDatabase.get_recipe("craft_simple_teleport_device")
	check(not recipe.is_empty() and String(recipe.get("output_id", "")) == "simple_teleport_device"
			and String(recipe.get("grade", "")) == "normal" and int(recipe.get("layer", 0)) == 1,
			"Normal layer-1 craft recipe craft_simple_teleport_device exists")

	var inputs: Array = recipe.get("inputs", [])
	var metal_cost := 0
	var crystal_cost := 0
	var has_fiber := false
	for inp: Dictionary in inputs:
		var iid := String(inp.get("item_id", ""))
		var cnt := int(inp.get("count", 0))
		if iid == "mat_metal":
			metal_cost += cnt
		elif iid == "mat_crystal":
			crystal_cost += cnt
		elif iid == "mat_fiber":
			has_fiber = true
	check(metal_cost < Inventory.PORTAL_METAL_COST and not recipe.has("liquid_input") and not has_fiber and crystal_cost >= 1,
			"Craft cost is strictly cheaper than portal repair (metal %d < %d, no fuel, no fiber)" % [metal_cost, Inventory.PORTAL_METAL_COST])

	var icon := PixelIcons.get_icon("simple_teleport_device")
	check(icon != null and icon.get_width() == 16 and icon.get_height() == 16,
			"16x16 procedural pixel icon exists for simple_teleport_device")

	var mesh_root := ItemMeshBuilder.build_item_visual("simple_teleport_device")
	var mesh_count := 0
	for child in mesh_root.get_children():
		if child is MeshInstance3D:
			mesh_count += 1
	check(mesh_count >= 4, "Procedural 3D mesh builds multi-part relay model (%d parts)" % mesh_count)
	mesh_root.free()

	# 2. Boot game world with portals
	var game := preload("res://scenes/main.tscn").instantiate() as GameRoot
	root.add_child(game)
	game._start_new_run(false, 779340)
	while game.is_generating_world:
		await process_frame

	check(RecipeUnlockManager.is_unlocked("craft_simple_teleport_device"),
			"craft_simple_teleport_device is unlocked at start")

	var gates := get_nodes_in_group("portal_ruins")
	if gates.size() < 2:
		check(false, "Seed contains at least two portals")
		game.queue_free()
		await process_frame
		quit(1)
		return

	var gate_a: Node3D = gates[0]
	var gate_b: Node3D = gates[1]
	var player := game.player
	var inv := game.inventory
	var chart := game.exploration_map

	# Give player 2 devices in backpack
	inv.add_item("simple_teleport_device", 2)
	check(_total_device_count(inv) == 2, "Player starts test with 2 simple_teleport_device")

	# 3. Using device with 0 discovered/operational portals does NOT open map or consume device
	var stack_idx := -1
	for i in range(inv.stacks.size()):
		if inv.stacks[i].item_id == "simple_teleport_device":
			stack_idx = i
			break
	game._on_inventory_use_requested(stack_idx)
	await settle(3)
	check(not chart.visible and _total_device_count(inv) == 2,
			"Using device with 0 operational portals does not open map or consume item")

	# 4. Discover gate_a and repair it; leave gate_b undiscovered & unrepaired
	player.reset_position(gate_a.get_arrival_position() + Vector3.UP * 0.15)
	await settle(8)
	inv.add_item("mat_metal", Inventory.PORTAL_METAL_COST)
	inv.add_instance(ItemInstance.new("glass_vial", 1, 100.0, {"fuel": Inventory.PORTAL_FUEL_COST}))
	gate_a.repair(player, inv)
	await settle(3)
	check(gate_a.is_operational() and chart.is_portal_discovered(gate_a),
			"Destination portal A is discovered and operational")
	check(not gate_b.is_operational(),
			"Portal B remains unrepaired")

	# Move player far away from gate_a (back to origin / safe spot)
	var origin_landing := game.find_safe_landing(Vector2.ZERO, Vector2(0.0, 2.0), 16)
	if origin_landing.is_finite() and origin_landing.distance_to(gate_a.global_position) > 12.0:
		player.reset_position(origin_landing)
	else:
		var far_target := Vector2(-gate_a.global_position.x, -gate_a.global_position.z) * 0.5
		var far_landing := game.find_safe_landing(far_target, far_target + Vector2(2.0, 0.0), 24)
		player.reset_position(far_landing if far_landing.is_finite() else Vector3(0.0, 1.0, 0.0))
	await settle(6)
	var start_pos := player.global_position
	check(start_pos.distance_to(gate_a.global_position) > 10.0,
			"Player is positioned away from portal A before remote teleport (dist=%.1f)" % start_pos.distance_to(gate_a.global_position))

	# 5. Open remote portal map from inventory use, then cancel with Escape -> no consumption
	game._on_inventory_use_requested(stack_idx)
	await settle(3)
	check(chart.visible and chart.is_remote_portal_mode(),
			"Using device from inventory opens exploration map in remote portal mode")

	var dismiss := InputEventKey.new()
	dismiss.keycode = KEY_ESCAPE
	dismiss.pressed = true
	root.push_input(dismiss, true)
	await settle(3)
	check(not chart.visible and _total_device_count(inv) == 2,
			"Canceling remote portal map with Escape does not consume device")

	# 6. Equip device to main hand, open via main-hand use, reject unrepaired/undiscovered gate_b
	inv.equip_to_main_hand_from_stack(stack_idx)
	game._on_hand_action("use")
	await settle(3)
	check(chart.visible and chart.is_remote_portal_mode(),
			"Using device from main hand opens exploration map in remote portal mode")

	# Attempt to select unrepaired/undiscovered gate_b directly -> rejected, no consumption
	game._on_portal_selected(null, gate_b)
	await settle(3)
	check(chart.visible and _total_device_count(inv) == 2 and player.global_position.distance_to(start_pos) < 1.0,
			"Undiscovered/unrepaired portal is rejected and does not consume device")

	# 7. Confirm teleport by clicking discovered operational gate_a on map
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = chart._dial_point(gate_a.global_position) * chart._ui_scale()
	click.pressed = true
	root.push_input(click, true)
	click.pressed = false
	root.push_input(click, true)
	await settle(5)

	check(not chart.visible and not gate_a.contains_player(player)
			and player.global_position.distance_to(gate_a.global_position) < 9.0,
			"Clicking discovered operational portal teleports player safely near portal A")
	check(_total_device_count(inv) == 1,
			"Successful remote teleport consumes exactly 1 simple_teleport_device (remaining: %d)" % _total_device_count(inv))

	game.queue_free()
	await process_frame
	quit(int(failures > 0))
