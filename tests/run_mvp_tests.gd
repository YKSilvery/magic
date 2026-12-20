extends SceneTree

var _passed := 0
var _failed := 0

func _assert_true(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
		print("[PASS] ", label)
	else:
		_failed += 1
		printerr("[FAIL] ", label)

func _assert_near(a: float, b: float, eps: float, label: String) -> void:
	_assert_true(absf(a - b) <= eps, "%s (got %.4f, expected %.4f)" % [label, a, b])

var _ran := false

func _process(_delta: float) -> bool:
	if _ran:
		return true
	_ran = true
	print("=== Running Slime MVP Headless Verification ===")
	ItemDatabase.ensure_init()

	_test_t04_slime_mass_volume_encumbrance()
	_test_damage_ejection()
	_test_t05_and_t09_cargo_and_payload_formula()
	_test_t08_device_repair_and_durability()
	_test_t11_collapse_linear_and_clock()
	_test_t10_warp_atomic_and_cargo_survival()
	_test_t12_death_and_gel_recovery()
	_test_t13_wooden_bowl_container_mixing_overflow_and_wear()

	print("=== Summary: %d passed, %d failed ===" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
	return true

func _test_t04_slime_mass_volume_encumbrance() -> void:
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)

	_assert_near(stats.mass, 100.0, 0.001, "T04: Initial mass is 100 kg")
	_assert_near(stats.get_max_carry_mass(), 30.0, 0.001, "T04: Initial W_max is 0.30 * 100 = 30.0 kg")
	_assert_true(inv.get_max_volume() == INF, "T04: Inventory volume is infinite (merged into mass limit)")

	# Add 13 crystals (2.0 kg each = 26.0 kg) + 13 resin (0.3 kg each = 3.9 kg) => total mass 29.9 kg <= 30.0 kg
	var a1 := inv.add_item("mat_crystal", 13)
	var a2 := inv.add_item("mat_resin", 13)
	_assert_true(a1 == 13 and a2 == 13, "T04: Added 13 crystal + 13 resin filling W_max 30.0 kg")
	_assert_near(inv.get_total_mass(), 29.9, 0.001, "T04: Total mass W = 29.9 kg")

	# Check mobility formula k_load = 1 / (1 + W / M) = 1 / (1 + 29.9 / 100)
	var expected_k := 1.0 / (1.0 + 29.9 / 100.0)
	_assert_near(stats.get_encumbrance_mult(29.9), expected_k, 0.0005, "T04: Encumbrance curve matches 1/(1+W/M)")

	# Trying to add 1 more resin (0.3 -> 30.2 > 30.0) should be rejected (0 added)
	var a3 := inv.add_item("mat_resin", 1)
	_assert_true(a3 == 0, "T04: Mass overflow rejected when adding item")

	# Drop mass from 100 -> 90 (W_max becomes 27.0, current mass 29.9 -> excess 2.9 kg)
	# 1 crystal + 3 resin cover exactly 2.9 kg, instead of wasting 1.1 kg.
	var eject_state := {"count": 0, "crystals": 0}
	inv.items_auto_ejected.connect(func(arr: Array[ItemInstance]):
		for inst in arr:
			eject_state["count"] += inst.count
			if inst.item_id == "mat_crystal":
				eject_state["crystals"] += inst.count
	)
	stats.apply_damage(10.0, true, "test")
	_assert_near(stats.mass, 90.0, 0.001, "T04: Mass reduced to 90 kg")
	_assert_true(eject_state["count"] == 4 and eject_state["crystals"] == 1, "T04: Eject exactly one crystal and three resin")
	_assert_near(inv.get_total_mass(), 27.0, 0.0001, "T04: Exact fit instead of losing a second crystal")
	_assert_true(inv.get_total_mass() <= stats.get_max_carry_mass() + 0.0001, "T04: Remaining mass <= new W_max (27.0 kg)")

	# No auto-heal after ticking 10 seconds
	stats.tick(10.0)
	_assert_near(stats.mass, 90.0, 0.001, "T04/T12: No passive auto-heal")

	inv.free()
	stats.free()

func _test_damage_ejection() -> void:
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	inv.add_item("cognition_crystal", 1)
	inv.add_item("mat_wood", 1)
	inv.add_item("crude_axe", 1)
	stats.set_mass_direct(2.4 / 0.3)
	_assert_true(inv.get_item_count("mat_wood") == 0 and inv.get_item_count("cognition_crystal") == 1 and inv.get_item_count("crude_axe") == 1, "T04: Prefer raw material over an exact crafted material or heavy tool")
	inv.reset()
	inv.add_item("mat_moss", 2)
	inv.add_item("mat_pebble", 1, 90)
	inv.add_item("mat_pebble", 1, 30)
	stats.set_mass_direct(0.8 / 0.3)
	_assert_true(inv.get_item_count("mat_moss") == 2 and inv.get_item_count("mat_pebble") == 1 and inv.stacks[1].durability == 90, "T04: Equal mass favors fewer units then lower quality")
	inv.reset()
	stats.set_mass_direct(100)
	inv.add_item("mat_resin", 1)
	inv.add_item("wood_bowl", 1)
	inv.add_item("crude_axe", 1)
	stats.set_mass_direct(1.9 / 0.3)
	_assert_true(inv.get_item_count("mat_resin") == 1 and inv.get_item_count("wood_bowl") == 0 and inv.get_item_count("crude_axe") == 1, "T04: An unavoidable finished item saves redundant raw drops")
	inv.reset()
	stats.set_mass_direct(100)
	var loaded := ItemInstance.new("glass_vial", 1, 85, {"water": 1.5})
	inv.add_instance(loaded)
	inv.add_item("wood_bowl", 1)
	inv.add_item("crude_pick", 1)
	stats.set_mass_direct(2.1 / 0.3)
	_assert_true(inv.get_item_count("glass_vial") == 0 and is_equal_approx(inv.get_total_mass(), 2.1), "T04: Finished goods use actual mass including fractional contents")
	inv.reset()
	stats.set_mass_direct(100)
	inv.add_item("tool_belt", 1)
	var vial := ItemInstance.new("glass_vial", 1, 72, {"water": 2.0})
	inv.hotbar_slots[0] = ItemInstance.new("mat_wood")
	inv.hotbar_slots[1] = vial
	inv.select_hotbar_slot(1)
	stats.set_mass_direct(3.0)
	_assert_true(inv.main_hand_item == vial and inv.hotbar_slots.size() == 1 and inv.stacks.is_empty() and vial.contents == {"water": 2.0}, "T04: Losing the belt preserves the held instance even above the new limit")
	_assert_true(inv.add_item("mat_resin", 1) == 0, "T04: Protected hand still counts against pickup capacity")
	inv.free()
	stats.free()

func _test_t05_and_t09_cargo_and_payload_formula() -> void:
	var host := Node3D.new()
	root.add_child(host)

	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	var tracker := CargoTracker.new()
	host.add_child(tracker)

	# 1. Empty ship, M=100, W=0, cargo=0, core_fuel=0 -> L=100 -> F=ceil(3+100/50)=5
	var p0 := tracker.compute_payload(stats, inv, 0.0)
	_assert_near(p0["total_L"], 100.0, 0.001, "T09: Base L = 100 kg")
	_assert_true(p0["required_F"] == 5, "T09: Base F = ceil(3 + 100/50) = 5")

	# 2. Place 10 physical crystals (20kg) strictly inside ship (0, 0.5, 0)
	var pi_in := PhysicalItem.new()
	host.add_child(pi_in)
	pi_in.setup_from_instance(ItemInstance.new("mat_crystal", 10, 100.0))
	pi_in.global_position = Vector3(0.0, 0.5, 0.0)

	# Center the resin on the cargo boundary so the test is independent of its model radius.
	var pi_edge := PhysicalItem.new()
	host.add_child(pi_edge)
	pi_edge.setup_from_instance(ItemInstance.new("mat_resin", 1, 100.0))
	pi_edge.global_position = Vector3(tracker.interior_aabb.end.x, 0.5, 0.0)

	# 4. Place 1 physical moss outside ship (x = 8.0) -> outside!
	var pi_out := PhysicalItem.new()
	host.add_child(pi_out)
	pi_out.setup_from_instance(ItemInstance.new("mat_moss", 1, 100.0))
	pi_out.global_position = Vector3(8.0, 0.5, 0.0)

	# Core fuel = 6.0 units (6 * 0.25 = 1.5 kg)
	# Expected L = 100 + 0 + 20 + 1.5 = 121.5 -> F = ceil(3 + 121.5/50) = ceil(5.43) = 6
	var p1 := tracker.compute_payload(stats, inv, 6.0)
	_assert_true((p1["inside_items"] as Array).size() == 1, "T05: Strictly 1 item inside ship")
	_assert_true((p1["overlapping_items"] as Array).size() == 1, "T05: Boundary-straddling item classified as overlapping (not inside)")
	_assert_true((p1["outside_items"] as Array).size() == 1, "T05: Far item classified as outside")
	_assert_near(p1["total_L"], 121.5, 0.01, "T09: Payload L = 121.5 kg")
	_assert_true(p1["required_F"] == 6, "T09: Fuel F = ceil(3 + 121.5/50) = 6")

	inv.free()
	stats.free()
	root.remove_child(host)
	host.free()

func _test_t08_device_repair_and_durability() -> void:
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	var base := PersistentBase.new()
	root.add_child(base)

	base.set_device_durability("warp_core", 0.0)
	_assert_near(base.core_durability, 0.0, 0.001, "T08: Core durability set to 0")

	# Repair without materials should fail
	var r_fail := base.repair_device("warp_core", inv)
	_assert_true(not r_fail["ok"], "T08: Repair fails without crystal+resin")

	# Add 1 crystal + 1 resin -> repair succeeds (+30)
	inv.add_item("mat_crystal", 1)
	inv.add_item("mat_resin", 1)
	var r_ok := base.repair_device("warp_core", inv)
	_assert_true(r_ok["ok"], "T08: Repair succeeds with 1 crystal + 1 resin")
	_assert_near(base.core_durability, 30.0, 0.001, "T08: Core durability restored to 30")
	_assert_true(inv.get_item_count("mat_crystal") == 0 and inv.get_item_count("mat_resin") == 0, "T08: Repair consumed ingredients")

	inv.free()
	stats.free()
	root.remove_child(base)
	base.free()

func _test_t11_collapse_linear_and_clock() -> void:
	var host := Node3D.new()
	root.add_child(host)

	var clock := SimulationClock.new()
	clock.set_preset(true) # 180s stable, 90s collapse
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	inv.add_item("mat_crystal", 1, 64.0)
	inv.add_item("crude_axe", 1, 80.0)
	inv.equip_to_main_hand_from_stack(1)
	var axe := inv.get_main_hand_item()
	var base := PersistentBase.new()
	host.add_child(base)
	var dummy_player := Node3D.new()
	host.add_child(dummy_player)
	dummy_player.global_position = Vector3(15.0, 0.0, 0.0) # 15m from center

	var loose := PhysicalItem.new()
	host.add_child(loose)
	loose.setup_raw("mat_pebble", 1, 70.0)
	loose.global_position = dummy_player.global_position
	var sheltered := PhysicalItem.new()
	host.add_child(sheltered)
	sheltered.setup_raw("mat_pebble", 1, 70.0)
	sheltered.global_position = Vector3.ZERO

	var cc := CollapseController.new()
	host.add_child(cc)
	cc.setup(clock, dummy_player, stats, inv, base)
	cc.reset_for_world(24.0, Vector3.ZERO)

	# At t = 180s -> radius still 24.0
	clock.advance_time(180.0)
	cc._process(0.0)
	_assert_near(cc.current_radius, 24.0, 0.01, "T11: At t=T_stable, R = R0 = 24.0m")

	# Advance 45s into 90s collapse -> R should be linearly 12.0m
	clock.advance_time(45.0)
	cc._process(0.0)
	_assert_near(cc.current_radius, 12.0, 0.05, "T11: Midpoint collapse R = 12.0m (linear)")
	_assert_true(cc.is_position_collapsed(dummy_player.global_position), "T11: Player at 15m is inside collapsed zone (R=12m)")

	# Tick exposure while the axe is held, then stow it and move into safety.
	var m_before := stats.mass
	var packed := inv.stacks[0]
	cc._process(2.0)
	_assert_near(m_before - stats.mass, 2.0, 0.05, "T11: Collapse DoT deals 1.0 kg/s")
	_assert_near(packed.durability, 64.0, 0.001, "T11: Backpack contents stay sheltered outside the circle")
	_assert_near(axe.durability, 70.0, 0.001, "T11: Equipped axe loses 5 durability/s outside")
	_assert_near(loose.durability, 60.0, 0.001, "T11: Loose item loses 5 durability/s outside")
	_assert_near(sheltered.durability, 70.0, 0.001, "T11: Loose item inside the circle stays intact")
	_assert_true(stats.in_collapse_zone, "T11: Collapse mobility debuff active")
	_assert_near(stats.get_total_move_mult(0.0), stats.get_state_mobility() * 0.8, 0.01, "T11: Collapse applies x0.8 mobility multiplier")

	inv.unequip_main_hand()
	cc._process(1.0)
	_assert_near(axe.durability, 70.0, 0.001, "T11: Putting the axe away immediately stops exposure")
	inv.equip_to_main_hand_from_stack(inv.stacks.find(axe))
	dummy_player.global_position = Vector3.ZERO
	cc._process(1.0)
	_assert_near(axe.durability, 70.0, 0.001, "T11: Equipped axe is safe inside the circle")
	_assert_near(loose.durability, 50.0, 0.001, "T11: Ground exposure follows the item while the player is safe")
	dummy_player.global_position = loose.global_position
	cc._process(14.0)
	_assert_true(inv.get_main_hand_item() == null and loose.is_claimed, "T11: Exposed items break at zero durability")
	_assert_near(packed.durability, 64.0, 0.001, "T11: The bagged crystal survives the same exposure")

	inv.free()
	stats.free()
	clock.free()
	root.remove_child(host)
	host.free()

func _test_t10_warp_atomic_and_cargo_survival() -> void:
	var host := Node3D.new()
	root.add_child(host)

	var clock := SimulationClock.new()
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	var base := PersistentBase.new()
	host.add_child(base)
	var cargo_holder := Node3D.new()
	host.add_child(cargo_holder)
	var world_holder := Node3D.new()
	host.add_child(world_holder)
	var tracker := CargoTracker.new()
	host.add_child(tracker)
	var world_ctrl := WorldController.new()
	host.add_child(world_ctrl)
	world_ctrl.setup(world_holder, null, null)
	world_ctrl.load_world_a()

	var player := Node3D.new()
	host.add_child(player)
	player.global_position = Vector3(0, 0.2, 0.5) # Inside ship

	var cc := CollapseController.new()
	host.add_child(cc)
	cc.setup(clock, player, stats, inv, base)
	cc.reset_for_world(24.0, Vector3.ZERO)

	var warp := WarpController.new()
	host.add_child(warp)
	warp.setup(base, cargo_holder, tracker, world_ctrl, player, stats, inv, clock, cc)

	# Put 10 physical crystals (20kg) inside ship, 1 resin outside ship
	var pi_in := PhysicalItem.new()
	world_ctrl.get_world_items_parent().add_child(pi_in)
	pi_in.setup_from_instance(ItemInstance.new("mat_crystal", 10, 100.0))
	pi_in.global_position = Vector3(0.5, 0.5, 0.5)

	var pi_out := PhysicalItem.new()
	world_ctrl.get_world_items_parent().add_child(pi_out)
	pi_out.setup_from_instance(ItemInstance.new("mat_resin", 1, 100.0))
	pi_out.global_position = Vector3(10.0, 0.5, 0.0)

	# Base fuel starts at 1.0 -> insufficient for F=6
	var fail_start := warp.start_warp()
	_assert_true(not fail_start["ok"], "T10: Warp blocked when fuel insufficient")

	# Add 7.0 fuel (total 8.0; L = 100 + 20 + 8.0*0.25 = 122.0 -> F = ceil(3 + 122/50) = 6)
	base.add_core_fuel(7.0)
	var ok_start := warp.start_warp()
	_assert_true(ok_start["ok"], "T10: Warp starts when fuel sufficient and player inside")
	_assert_near(base.core_fuel_units, 2.0, 0.01, "T10: Atomic fuel deduction (8.0 - 6 = 2.0)")
	_assert_true(not base.door_barrier_mesh.visible, "T10: Blue energy barrier visual remains hidden during warp")
	_assert_true(base.is_door_locked() and base.door_barrier_body.collision_layer != 0, "T10: Physical ship doors seal doorway during 10s countdown")

	# Advance 10.1s of warp countdown -> enters visual transition (2.0s total: 1.0 dissolve + 1.0 reconstruct)
	warp._process(10.1)
	warp._process(1.1) # crosses dissolve midpoint -> executes world swap!
	warp._process(1.1) # finishes visual transition
	_assert_true(not warp.is_warping, "T10: Warp completed after 10s countdown + transition")
	_assert_true(world_ctrl.get_current_world_id() == "world_b", "T10: Transitioned to World B")
	_assert_true(is_instance_valid(pi_in) and pi_in.get_parent() == cargo_holder, "T10: Inside cargo survived warp into World B")
	_assert_true(not is_instance_valid(pi_out) or pi_out.is_queued_for_deletion(), "T10: Outside cargo lost with World A")

	# On World B (final MVP world), cannot warp further
	base.add_core_fuel(20.0)
	var b_check := warp.can_start_warp()
	_assert_true(not b_check["ok"], "T10: Final MVP World B blocks further warp cleanly")

	inv.free()
	stats.free()
	clock.free()
	root.remove_child(host)
	host.free()

func _test_t12_death_and_gel_recovery() -> void:
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)

	stats.apply_damage(30.0, true, "hazard")
	_assert_near(stats.mass, 70.0, 0.001, "T12: Mass drops to 70 after damage")

	inv.add_item("mat_gel", 1)
	var use_res := inv.use_item_at(0)
	_assert_true(use_res["ok"], "T12: Consuming raw mat_gel succeeds")
	_assert_near(stats.mass, 74.0, 0.001, "T12: Raw mat_gel recovers small +4 kg mass (70 -> 74)")

	inv.add_item("mat_moss", 1)
	var moss_res := inv.use_item_at(0)
	_assert_true(moss_res["ok"], "T12: Consuming raw mat_moss succeeds")
	_assert_true(stats.effects.get_strength("agility") > 0.0, "T12: Raw mat_moss adds a small amount of agility")

	var state := {"died": false}
	stats.died.connect(func(): state["died"] = true)
	stats.apply_damage(100.0, true, "fatal")
	_assert_true(stats.is_dead and state["died"], "T12: Mass reaching 0 triggers death signal")

	inv.free()
	stats.free()

func _test_t13_wooden_bowl_container_mixing_overflow_and_wear() -> void:
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)

	# Craft/add a wooden bowl (capacity 4.0)
	inv.add_item("wood_bowl", 1, 80.0)
	var bowls := inv.get_containers()
	_assert_true(bowls.size() == 1, "T13: Wooden bowl recognized as container")
	var bowl := bowls[0]
	_assert_true(inv.get_mortar_tools().size() == 1, "T13: Wooden bowl also recognized as mortar tool")

	# Put 2.5 units of gel_paste, then grind 2.5 units of potion_jump inside the same bowl -> mixes & overflows 1.0!
	var r1 := bowl.add_to_container("gel_paste", 2.5)
	_assert_near(float(r1["added"]), 2.5, 0.001, "T13: Added 2.5 gel_paste to wooden bowl")
	_assert_near(float(r1["overflow"]), 0.0, 0.001, "T13: No overflow yet")

	var r2 := bowl.add_to_container("potion_jump", 2.5)
	_assert_near(float(r2["added"]), 1.5, 0.001, "T13: Only 1.5 potion_jump fits in remaining capacity")
	_assert_near(float(r2["overflow"]), 1.0, 0.001, "T13: Excess 1.0 overflows and is lost")
	_assert_true(bowl.is_mixed_contents(), "T13: Bowl contents permanently mixed (gel_paste + potion_jump)")
	_assert_near(bowl.get_contents_total_units(), 4.0, 0.001, "T13: Bowl stays capped at capacity 4.0")

	# Drinking 1.0 unit from mixed bowl heals proportionally AND grants jump buff!
	stats.apply_damage(20.0, true, "test")
	var before_m := stats.mass
	var sip := inv.use_item_at(0)
	_assert_true(sip["ok"], "T13: Drinking from mixed wooden bowl succeeds")
	_assert_true(stats.mass > before_m + 5.0, "T13: Mixed sip restores mass from gel_paste portion")
	_assert_true(stats.effects.get_strength("agility") > 0.0, "T13: Mixed sip adds agility from the potion_jump portion")

	# Wooden bowl durability wear breaks it at 0
	var broke := inv.damage_instance(bowl, 85.0)
	_assert_true(broke and inv.stacks.is_empty(), "T13: Wooden bowl breaks when durability reaches 0")

	# T14: HP-based resource node attack harvesting
	var rn := ResourceNode.new()
	rn.setup("mat_gel", 3)
	_assert_near(rn.max_hp, 60.0, 0.001, "T14: mat_gel node with yield 3 has 60 HP")
	var h1 := rn.apply_harvest_attack(20.0)
	_assert_true(bool(h1["hit"]) and int(h1["dropped"]) == 0 and rn.remaining_yield == 3 and is_equal_approx(rn.current_hp, 40.0), "T14: First attack brings HP from 60 to 40 and retains the yield")
	var h2 := rn.apply_harvest_attack(20.0)
	_assert_true(bool(h2["hit"]) and int(h2["dropped"]) == 0 and rn.remaining_yield == 3 and is_equal_approx(rn.current_hp, 20.0), "T14: Second attack brings HP from 40 to 20 without drops")
	var h3 := rn.apply_harvest_attack(20.0)
	_assert_true(bool(h3["hit"]) and int(h3["dropped"]) in range(1, 5) and bool(h3["depleted"]) and rn.remaining_yield == 0 and is_zero_approx(rn.current_hp), "T14: Final attack breaks the node and releases its 1–4 drops")
	rn.free()

	inv.free()
	stats.free()
