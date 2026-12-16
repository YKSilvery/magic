extends SceneTree

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)

func _spawn_inside(parent: Node3D, item_id: String, pos: Vector3) -> PhysicalItem:
	var pi := PhysicalItem.new()
	parent.add_child(pi)
	pi.setup_from_instance(ItemInstance.new(item_id, 1, 100.0))
	pi.global_position = pos
	return pi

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
	world_ctrl.load_world_a(false, 515151)

	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	var clock := SimulationClock.new()
	var cc := CollapseController.new()
	host.add_child(cc)
	cc.setup(clock, Node3D.new(), stats, inv, base)
	cc.reset_for_world(24.0, Vector3.ZERO)

	var player := CharacterBody3D.new()
	var p_col := CollisionShape3D.new()
	var p_sph := SphereShape3D.new()
	p_sph.radius = 0.36
	p_col.shape = p_sph
	player.add_child(p_col)
	player.add_to_group("player")
	host.add_child(player)
	player.global_position = Vector3(0.0, 0.36, 0.5)

	var warp := WarpController.new()
	host.add_child(warp)
	warp.setup(base, cargo_holder, tracker, world_ctrl, player, stats, inv, clock, cc)
	base.core_fuel_units = 20.0 # 20 * 0.25 = 5.0 kg fuel mass

	# 1. Default limit and Slime body mass exclusion
	check(is_equal_approx(GameConfig.SHIP_BASE_MAX_PAYLOAD_KG, 65.0) and is_equal_approx(tracker.get_max_payload_kg(), 65.0),
		"Base ship max payload defaults to 65.0 kg")

	stats.mass = 150.0 # Healed/heavy Slime body must NOT count toward cargo limit
	var p_empty := tracker.compute_payload(stats, inv, base.core_fuel_units)
	check(is_equal_approx(float(p_empty["used_payload_kg"]), 5.0) and not bool(p_empty["is_overloaded"]),
		"Slime body mass (150 kg) is excluded from used_payload_kg (only 5.0 kg fuel counted)")
	check(is_equal_approx(float(p_empty["total_L"]), 155.0),
		"total_L still includes Slime body mass for fuel formula")

	# 2. Load 3 stations (12 + 15 + 18 = 45 kg) + inventory (2 * 2.0 = 4 kg) + fuel (5 kg) = 54 kg <= 65 kg
	stats.mass = 100.0
	inv.add_item("mat_crystal", 2)
	var items_parent := world_ctrl.get_world_items_parent()
	var st_simple := _spawn_inside(items_parent, "simple_workbench", Vector3(-1.2, 0.55, -0.8))
	var st_alchemy := _spawn_inside(items_parent, "alchemy_workbench", Vector3(-1.2, 0.55, 0.4))
	var st_distiller := _spawn_inside(items_parent, "distiller", Vector3(0.0, 0.55, -0.8))

	var p_three := tracker.compute_payload(stats, inv, base.core_fuel_units)
	check(is_equal_approx(float(p_three["cargo_mass"]), 45.0),
		"Three stations inside ship weigh 45.0 kg")
	check(is_equal_approx(float(p_three["used_payload_kg"]), 54.0) and not bool(p_three["is_overloaded"]),
		"54.0 kg / 65.0 kg (3 stations + supplies + fuel) is within payload limit")
	var can_ok := warp.can_start_warp()
	check(bool(can_ok.get("ok", false)),
		"can_start_warp() succeeds when under max payload limit")

	# 3. Add 4th station (advanced_platform = 30 kg) -> 84.0 kg > 65.0 kg -> OVERLOADED
	var st_adv := _spawn_inside(items_parent, "advanced_platform", Vector3(0.8, 0.55, 0.4))
	var p_four := tracker.compute_payload(stats, inv, base.core_fuel_units)
	check(is_equal_approx(float(p_four["used_payload_kg"]), 84.0) and bool(p_four["is_overloaded"]),
		"Adding 4th station (84.0 / 65.0 kg) triggers overload")
	var can_over := warp.can_start_warp()
	check(not bool(can_over.get("ok", true)) and String(can_over.get("reason", "")).contains("飞船超载（84.0 / 65.0 kg）"),
		"can_start_warp() blocks warp with clear overload reason")
	var fuel_before := base.core_fuel_units
	var start_over := warp.start_warp()
	check(not bool(start_over.get("ok", true)) and is_equal_approx(base.core_fuel_units, fuel_before),
		"start_warp() refuses overloaded ship and does not consume fuel")

	# 4. CoreUI and WarpCore hover info reflect overload state
	var core_ui := CoreUI.new()
	root.add_child(core_ui)
	core_ui.setup(base, tracker, stats, inv, warp, world_ctrl)
	core_ui.refresh()
	check(core_ui._capacity_lbl.text.contains("载重：84.0 / 65.0 kg") and core_ui._capacity_lbl.text.contains("超载"),
		"CoreUI displays overloaded payload capacity text")
	check(core_ui._capacity_lbl.get_theme_color("font_color") == CoreUI._OVERLOAD_RED and core_ui._warp_btn.disabled,
		"CoreUI colors payload label warning-red and disables warp button when overloaded")

	var hover_brief := base.get_device_hover_info("warp_core", false, p_four)
	var hover_detail := base.get_device_hover_info("warp_core", true, p_four)
	check(String(hover_brief.get("body", "")).contains("载重：84.0 / 65.0 kg [超载]")
			and String(hover_detail.get("body", "")).contains("载重：84.0 / 65.0 kg [超载]"),
		"WarpCore hover info shows overloaded payload in both brief and detailed modes")

	# 5. Future upgrade hook: bonus_max_payload_kg expands limit
	tracker.bonus_max_payload_kg = 25.0 # 65 + 25 = 90 kg
	var p_upgraded := tracker.compute_payload(stats, inv, base.core_fuel_units)
	check(is_equal_approx(float(p_upgraded["max_payload_kg"]), 90.0) and not bool(p_upgraded["is_overloaded"]),
		"bonus_max_payload_kg (+25 kg -> 90 kg) resolves overload for 84.0 kg load")
	check(bool(warp.can_start_warp().get("ok", false)),
		"can_start_warp() succeeds after payload capacity upgrade")

	# 6. Reset bonus and unload 4th station outside ship -> warp allowed again
	tracker.bonus_max_payload_kg = 0.0
	st_adv.global_position = Vector3(0.0, 0.55, 6.0)
	core_ui.refresh()
	check(not bool(tracker.compute_payload(stats, inv, base.core_fuel_units)["is_overloaded"]),
		"Unloading 4th station outside ship clears overload")
	check(core_ui._capacity_lbl.text.contains("载重：54.0 / 65.0 kg") and not core_ui._warp_btn.disabled,
		"CoreUI clears overload state and re-enables warp button after unloading")

	# Keep references alive until cleanup
	check(is_instance_valid(st_simple) and is_instance_valid(st_alchemy) and is_instance_valid(st_distiller),
		"Remaining three stations stay valid inside ship")

	core_ui.queue_free()
	inv.free()
	stats.free()
	clock.free()
	host.queue_free()
	await process_frame
	quit(int(failures > 0))
