extends SceneTree

const _SlimeMassBarHUD = preload("res://scripts/ui/slime_mass_bar_hud.gd")
const _CompassHUD = preload("res://scripts/ui/compass_hud.gd")

var _passed: int = 0
var _failed: int = 0

func _assert(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
		print("  [PASS] " + msg)
	else:
		_failed += 1
		printerr("  [FAIL] " + msg)

func _assert_near(a: float, b: float, eps: float, msg: String) -> void:
	_assert(absf(a - b) <= eps, "%s (got=%.4f expected=%.4f)" % [msg, a, b])

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	print("=== HUD Mass Bar & Compass Tests ===")
	_test_mass_bar_unbounded_and_carry_overlay()
	_test_sinking_badge_and_buff_wiggle()
	_test_compass_yaw_and_qe_sync()
	_test_game_hud_integration()
	print("=== Summary: %d passed, %d failed ===" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)

func _test_mass_bar_unbounded_and_carry_overlay() -> void:
	var u0 := _SlimeMassBarHUD.compute_bar_inner_units(0.0)
	var u50 := _SlimeMassBarHUD.compute_bar_inner_units(50.0)
	var u100 := _SlimeMassBarHUD.compute_bar_inner_units(100.0)
	var u150 := _SlimeMassBarHUD.compute_bar_inner_units(150.0)
	var u250 := _SlimeMassBarHUD.compute_bar_inner_units(250.0)
	var u400 := _SlimeMassBarHUD.compute_bar_inner_units(400.0)

	_assert(u0 == 0, "0 kg mass produces 0 bar inner units")
	_assert(u50 > 0 and u50 < u100, "50 kg bar is shorter than 100 kg bar (%d < %d)" % [u50, u100])
	_assert(u100 < u150 and u150 < u250 and u250 < u400, "Unbounded mass bar continues growing past 100 kg (%d < %d < %d < %d)" % [u100, u150, u250, u400])
	_assert(u400 <= _SlimeMassBarHUD.BAR_MAX_INNER_UNITS, "Extreme mass stays within screen-safe max inner width")

	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	var bar := _SlimeMassBarHUD.new()
	root.add_child(bar)
	bar.setup(stats, inv)

	_assert(bar.mouse_filter == Control.MOUSE_FILTER_IGNORE, "SlimeMassBarHUD ignores mouse input")
	_assert_near(bar.get_carry_ratio(), 0.0, 0.001, "Empty inventory has 0% carry overlay")
	_assert(bar.get_current_carry_overlay_units() == 0, "Empty inventory draws 0 carry overlay units")

	# Add 30 gel berries = 15.0 kg out of 30.0 kg max carry -> 50%
	var added := inv.add_item("mat_gel", 30)
	_assert(added == 30, "Added 30 gel berries (15 kg)")
	_assert_near(bar.get_carry_ratio(), 0.5, 0.001, "15/30 kg carry maps to 50% of mass bar")
	var half_u := bar.get_current_carry_overlay_units()
	var full_u := bar.get_current_bar_inner_units()
	_assert(half_u > 0 and abs(half_u - roundi(float(full_u) * 0.5)) <= 1, "Carry overlay fills ~50%% of mass bar (%d/%d)" % [half_u, full_u])

	# Fill to 30.0 kg -> 100% of mass bar
	inv.add_item("mat_gel", 30)
	_assert_near(bar.get_carry_ratio(), 1.0, 0.001, "30/30 kg carry maps to 100% of mass bar")
	_assert(bar.get_current_carry_overlay_units() == full_u, "Full carry weight overlays entire current mass bar")

	# Shrink mass to 50 kg -> bar shrinks and carry overlay remains within new bar width
	stats.apply_damage(50.0, true, "test")
	var shrunk_u := bar.get_current_bar_inner_units()
	_assert(shrunk_u < full_u, "Mass damage shrinks mass bar width (%d < %d)" % [shrunk_u, full_u])
	_assert(bar.get_current_carry_overlay_units() <= shrunk_u, "Carry overlay never exceeds shrunken mass bar")

	# Consume actual inventory entries across the old 100 kg cap.
	inv.reset()
	stats.reset()
	inv.add_item("mat_gel", 5)
	for i in 5:
		_assert(inv.use_item_at(0).ok, "A gel berry can be eaten above the starting mass")
	var bowl := ItemInstance.new("wood_bowl", 1, 100.0, {"potion_heal": 3.0})
	inv.add_instance(bowl)
	inv.equip_to_main_hand_from_stack(inv.stacks.find(bowl))
	var result := inv.use_main_hand_item()
	stats.tick(63.0)
	_assert(result.ok and bowl.contents.is_empty() and is_equal_approx(stats.mass, 225.0), "Five berries and three potion units yield exactly 225 kg")
	var player: PlayerController = preload("res://scenes/player/player.tscn").instantiate()
	root.add_child(player)
	player.setup(stats, inv, null)
	player._apply_size_from_mass()
	var sphere := (player.get_node("CollisionShape3D") as CollisionShape3D).shape as SphereShape3D
	_assert(player.get_hover_info(true).body.contains("225.0 kg"), "Detailed inspection shows actual body mass after eating")
	var scale_factor := pow(2.25, 1.0 / 3.0)
	_assert_near(player.get_node("VisualRoot").scale.x, scale_factor, 0.001, "Living volume scales with real body mass")
	_assert_near(sphere.radius, GameConfig.SLIME_BASE_RADIUS * scale_factor, 0.001, "World collision grows with the model")
	_assert_near(stats.get_total_move_mult(0.0), 2.0/3.0, 0.001, "Oversized Slime slows down even without cargo")
	_assert_near(stats.get_jump_v_mult(0.0), 2.0/3.0, 0.001, "Oversized Slime receives the same base jump penalty")
	stats.apply_damage(5.0, false)
	_assert_near(player.get_node("VisualRoot").scale.x, pow(2.2, 1.0 / 3.0), 0.001, "Damage immediately shrinks the live model")
	player.free()
	_assert(bar.get_current_bar_inner_units() > full_u, "Mass > 100 kg expands bar beyond 100 kg baseline")
	_assert_near(bar.get_current_max_carry_mass(), 220.0 * GameConfig.SLIME_MAX_CARRY_RATIO, 0.01, "Carry limit scales with unbounded mass")

	bar.queue_free()
	inv.free()
	stats.free()

func _test_sinking_badge_and_buff_wiggle() -> void:
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	var bar := _SlimeMassBarHUD.new()
	root.add_child(bar)
	bar.setup(stats, inv)
	var sinking_badge := bar._badges[bar.SINKING_BADGE] as TextureRect
	inv.add_item("mat_gel", 35)
	_assert(not sinking_badge.visible, "17.5 kg of cargo is still buoyant at 100 kg body mass")
	inv.add_item("mat_gel", 5)
	_assert(sinking_badge.visible and sinking_badge.texture != null, "20 kg of cargo shows a sinking badge on land")
	bar._show_status(bar.SINKING_BADGE)
	_assert(bar._status_tip.text.contains("你会沉入水底"), "Sinking badge explains what entering the water will do")
	inv.add_item("mat_float_sac", 1)
	_assert(not sinking_badge.visible and not bar._status_tip.visible, "A float sac clears the warning and its tooltip")
	stats.apply_damage(30.0, false, "test")
	_assert(sinking_badge.visible, "Losing body mass can make the same cargo sink again")

	var agility_badge := bar._badges[SlimeStats.StatusEffects.AGILITY] as TextureRect
	var agility_slot := agility_badge.get_parent() as Control
	stats.effects.apply_properties({SlimeStats.StatusEffects.AGILITY: 1.0})
	bar._show_status(SlimeStats.StatusEffects.AGILITY)
	var slot_position := agility_slot.position
	var tip_position := bar._status_tip.position
	var step := 1.0 / _SlimeMassBarHUD.BADGE_WIGGLE_FPS
	var full_offsets: Array[Vector2] = []
	var distinct_offsets := {}
	for i in 12:
		bar._pulse_time = (float(i) + 0.25) * step
		bar._animate_status_badges()
		full_offsets.append(agility_badge.position)
		distinct_offsets[agility_badge.position] = true
	_assert(distinct_offsets.size() >= 6 and is_zero_approx(agility_badge.rotation),
		"Strong buffs jitter between several offsets without rotation")
	bar._process(step * 0.25)
	_assert(agility_badge.position == full_offsets.back(), "The sampled badge position holds until the next animation step")
	_assert(agility_slot.position == slot_position and bar._status_tip.position == tip_position,
		"The hover target and tooltip stay in place as the badge moves")
	stats.tick(54.0)
	var full_distance := 0.0
	var weaker_distance := 0.0
	for i in full_offsets.size():
		bar._pulse_time = (float(i) + 0.25) * step
		bar._animate_status_badges()
		full_distance += full_offsets[i].length()
		weaker_distance += agility_badge.position.length()
	_assert(weaker_distance > 0.0 and weaker_distance < full_distance, "Buff wiggle weakens as concentration decays")
	stats.tick(111.0)
	bar._process(0.0)
	_assert(agility_badge.position == Vector2.ZERO, "Low concentrations stop wiggling")

	bar.free()
	inv.free()
	stats.free()

func _test_compass_yaw_and_qe_sync() -> void:
	var rig := CameraRig.new()
	root.add_child(rig)
	var compass := _CompassHUD.new()
	root.add_child(compass)
	compass.setup(rig)

	_assert(compass.mouse_filter == Control.MOUSE_FILTER_IGNORE, "CompassHUD ignores mouse input")
	_assert_near(compass.get_north_angle_rad(), rig.yaw_angle, 0.0001, "Compass initializes to CameraRig yaw_angle")

	# Yaw = 0 -> looking North (-Z), North points UP (0, -1)
	rig.yaw_angle = 0.0
	compass._process(0.016)
	_assert_near(compass.get_north_angle_rad(), 0.0, 0.0001, "Yaw 0 -> North angle 0 rad")
	_assert(compass.get_north_screen_dir().distance_to(Vector2(0.0, -1.0)) < 0.001, "Yaw 0 -> North screen dir is UP (0, -1)")
	_assert(compass.get_heading_cardinal() == "N", "Yaw 0 -> camera heading is N")

	# Yaw = +PI/2 (E rotation) -> looking West (-X), North points RIGHT (+1, 0)
	rig.yaw_angle = PI * 0.5
	compass._process(0.016)
	_assert(compass.get_north_screen_dir().distance_to(Vector2(1.0, 0.0)) < 0.001, "Yaw +PI/2 -> North screen dir is RIGHT (+1, 0)")
	_assert(compass.get_heading_cardinal() == "W", "Yaw +PI/2 -> camera heading is W")

	# Yaw = -PI/2 (Q rotation) -> looking East (+X), North points LEFT (-1, 0)
	rig.yaw_angle = -PI * 0.5
	compass._process(0.016)
	_assert(compass.get_north_screen_dir().distance_to(Vector2(-1.0, 0.0)) < 0.001, "Yaw -PI/2 -> North screen dir is LEFT (-1, 0)")
	_assert(compass.get_heading_cardinal() == "E", "Yaw -PI/2 -> camera heading is E")

	# Yaw = PI -> looking South (+Z), North points DOWN (0, +1)
	rig.yaw_angle = PI
	compass._process(0.016)
	_assert(compass.get_north_screen_dir().distance_to(Vector2(0.0, 1.0)) < 0.001, "Yaw PI -> North screen dir is DOWN (0, +1)")
	_assert(compass.get_heading_cardinal() == "S", "Yaw PI -> camera heading is S")

	# Simulate E then Q rotation via CameraRig._step_yaw_rotation
	rig.yaw_angle = 0.0
	rig._yaw_velocity = 0.0
	rig._step_yaw_rotation(1.0, 0.25)
	compass._process(0.016)
	_assert(compass.get_north_angle_rad() > 0.05, "Pressing E rotates compass clockwise (positive north_angle)")

	var after_e := compass.get_north_angle_rad()
	rig._yaw_velocity = 0.0
	rig._step_yaw_rotation(-1.0, 0.25)
	compass._process(0.016)
	_assert(compass.get_north_angle_rad() < after_e - 0.05, "Pressing Q rotates compass counter-clockwise")

	compass.queue_free()
	rig.queue_free()

func _test_game_hud_integration() -> void:
	var hud := GameHUD.new()
	root.add_child(hud)
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	inv.setup(stats)
	var rig := CameraRig.new()
	root.add_child(rig)

	hud.setup(stats, inv, null, null, null, null, null, null, rig)

	_assert(hud.mass_bar_hud != null and hud.mass_bar_hud.visible, "GameHUD creates visible SlimeMassBarHUD")
	_assert(hud.compass_hud != null and hud.compass_hud.visible, "GameHUD creates visible CompassHUD")
	_assert(is_equal_approx(hud.mass_bar_hud.anchor_left, 0.0) and is_equal_approx(hud.mass_bar_hud.anchor_top, 0.0), "SlimeMassBarHUD anchored top-left")
	_assert(is_equal_approx(hud.compass_hud.anchor_right, 1.0) and is_equal_approx(hud.compass_hud.anchor_top, 0.0), "CompassHUD anchored top-right")
	_assert(hud.compass_hud.camera_rig == rig, "GameHUD binds CameraRig to CompassHUD")

	hud.set_gameplay_hud_visible(false)
	_assert(not hud.mass_bar_hud.visible and not hud.compass_hud.visible, "set_gameplay_hud_visible(false) hides both HUD widgets")
	hud.set_gameplay_hud_visible(true)
	_assert(hud.mass_bar_hud.visible and hud.compass_hud.visible, "set_gameplay_hud_visible(true) restores both HUD widgets")

	hud.queue_free()
	rig.queue_free()
	inv.free()
	stats.free()
