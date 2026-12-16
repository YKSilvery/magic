extends SceneTree

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)

func run() -> void:
	var host := Node3D.new()
	root.add_child(host)

	var base := PersistentBase.new()
	host.add_child(base)
	base.set_entry_open_immediate()

	var cargo_holder := Node3D.new()
	host.add_child(cargo_holder)

	var tracker := CargoTracker.new()
	host.add_child(tracker)

	var world_holder := Node3D.new()
	host.add_child(world_holder)
	var world_ctrl := WorldController.new()
	host.add_child(world_ctrl)
	world_ctrl.setup(world_holder, null, null)
	world_ctrl.load_world_a(false, 424242)

	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	var clock := SimulationClock.new()
	var cc := CollapseController.new()
	host.add_child(cc)
	cc.setup(clock, Node3D.new(), stats, inv, base)
	cc.reset_for_world(24.0, Vector3.ZERO)

	# Local player standing close to the doorway inside the ship (z = 2.20 <= 2.25)
	var player := CharacterBody3D.new()
	var p_col := CollisionShape3D.new()
	var p_sph := SphereShape3D.new()
	p_sph.radius = 0.36
	p_col.shape = p_sph
	player.add_child(p_col)
	player.add_to_group("player")
	host.add_child(player)
	player.global_position = Vector3(0.0, 0.36, 2.20)

	# Outside actor standing right against the exterior of the doorway (z = 2.58 > 2.5)
	var outsider := CharacterBody3D.new()
	var o_col := CollisionShape3D.new()
	var o_sph := SphereShape3D.new()
	o_sph.radius = 0.36
	o_col.shape = o_sph
	outsider.add_child(o_col)
	outsider.add_to_group("enemies")
	host.add_child(outsider)
	outsider.global_position = Vector3(0.15, 0.36, 2.58)

	# Item straddling doorway on the INSIDE half (z = 2.40 <= 2.5)
	var pi_door_in := PhysicalItem.new()
	world_ctrl.get_world_items_parent().add_child(pi_door_in)
	pi_door_in.setup_from_instance(ItemInstance.new("mat_crystal", 2, 100.0))
	pi_door_in.global_position = Vector3(-0.3, 0.55, 2.40)

	# Item straddling doorway on the OUTSIDE half (z = 2.60 > 2.5)
	var pi_door_out := PhysicalItem.new()
	world_ctrl.get_world_items_parent().add_child(pi_door_out)
	pi_door_out.setup_from_instance(ItemInstance.new("mat_resin", 2, 100.0))
	pi_door_out.global_position = Vector3(0.35, 0.55, 2.60)

	# Control items well inside and well outside (must remain unmoved)
	var pi_deep_in := PhysicalItem.new()
	world_ctrl.get_world_items_parent().add_child(pi_deep_in)
	pi_deep_in.setup_from_instance(ItemInstance.new("mat_moss", 1, 100.0))
	pi_deep_in.global_position = Vector3(-0.5, 0.55, 0.0)

	var pi_far_out := PhysicalItem.new()
	world_ctrl.get_world_items_parent().add_child(pi_far_out)
	pi_far_out.setup_from_instance(ItemInstance.new("mat_pebble", 1, 100.0))
	pi_far_out.global_position = Vector3(0.0, 0.55, 6.0)

	var warp := WarpController.new()
	host.add_child(warp)
	warp.setup(base, cargo_holder, tracker, world_ctrl, player, stats, inv, clock, cc)
	base.add_core_fuel(15.0)

	# 1. Verify items ARE overlapping boundary before warp, yet warp is NOT blocked
	var pre_scan := tracker.scan_physical_items()
	check((pre_scan["overlapping"] as Array).size() >= 1,
		"Threshold items overlap doorway boundary before warp")
	var can_res := warp.can_start_warp()
	check(bool(can_res.get("ok", false)),
		"can_start_warp() is never blocked by doorway threshold items")

	# 2. Start warp: physical doors begin closing, NO blue barrier, threshold bisected
	var start_res := warp.start_warp()
	check(bool(start_res.get("ok", false)),
		"start_warp() succeeds even with items on doorway threshold")
	check(base.door_barrier_mesh != null and not base.door_barrier_mesh.visible,
		"Blue DoorBarrier mesh stays hidden when warp seals the doorway")
	check(base.is_door_locked() and base.door_barrier_body.collision_layer == (1 << 1),
		"Doorway solid collision layer is active immediately on warp seal")

	var leaves := base.get_entry_leaves()
	check(leaves.size() == 2 and leaves[0].visible and leaves[1].visible,
		"Physical entry door leaves become visible immediately to close for warp")

	# Check bisection results
	var in_box := pi_door_in.get_world_aabb()
	var out_box := pi_door_out.get_world_aabb()
	check(in_box.end.z <= PersistentBase.DOOR_SAFE_INNER_Z + 0.02 and tracker.is_aabb_fully_inside(in_box),
		"Inside-half threshold item is bisected cleanly inside the ship")
	check(out_box.position.z >= PersistentBase.DOOR_SAFE_OUTER_Z - 0.02 and not tracker.is_aabb_fully_inside(out_box) and not tracker.is_aabb_overlapping_boundary(out_box),
		"Outside-half threshold item is bisected cleanly outside the ship")
	check(player.global_position.z <= PersistentBase.DOOR_SAFE_INNER_Z - 0.30 and tracker.is_player_inside_ship(player),
		"Player near doorway inner edge is nudged safely inward clear of door collider")
	check(outsider.global_position.z >= PersistentBase.DOOR_SAFE_OUTER_Z + 0.30,
		"Actor on outside half of doorway is nudged safely outward clear of door collider")
	check(is_equal_approx(pi_deep_in.global_position.z, 0.0) and is_equal_approx(pi_far_out.global_position.z, 6.0),
		"Non-threshold items well inside/outside are untouched by bisection")

	# 3. Step physics frames so the physical entry doors finish sliding shut
	for _i in 60:
		await physics_frame
	check(base.get_entry_fraction() <= 0.01,
		"Physical entry doors smoothly animate to fully closed (fraction == 0.0)")
	check(absf(leaves[0].position.x) <= 0.52 and absf(leaves[1].position.x) <= 0.52,
		"Closed physical door leaves meet at center (+/-0.50)")
	check(not base.door_barrier_mesh.visible and base.door_barrier_body.collision_layer == (1 << 1),
		"Closed physical doors stay solid with no blue barrier visual")

	# 4. Complete warp -> inside-bisected item survives, outside-bisected item does not, doors open via play_entry_opening()
	warp._process(10.1)
	warp._process(1.1)
	warp._process(1.1)
	check(is_instance_valid(pi_door_in) and pi_door_in.get_parent() == cargo_holder,
		"Inside-bisected threshold item survives warp in PersistentCargo")
	check(not is_instance_valid(pi_door_out) or pi_door_out.is_queued_for_deletion(),
		"Outside-bisected threshold item is left behind in World A")
	check(not base.is_door_locked(),
		"Warp door lock clears on arrival")

	# Wait for entry opening hold + slide to make progress
	for _i in 150:
		await physics_frame
	check(base.get_entry_fraction() >= 0.99 and base.door_barrier_body.collision_layer == 0,
		"Physical entry doors smoothly reopen on arrival via play_entry_opening()")
	check(not base.door_barrier_mesh.visible,
		"Blue energy barrier remains hidden after arrival")

	inv.free()
	stats.free()
	clock.free()
	host.queue_free()
	await process_frame
	quit(int(failures > 0))
