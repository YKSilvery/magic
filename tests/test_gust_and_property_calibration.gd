extends SceneTree

const Beetle := preload("res://scripts/world/giant_beetle.gd")
const Frog := preload("res://scripts/world/giant_frog.gd")
const FrostBat := preload("res://scripts/world/frost_bat.gd")
const Patroller := preload("res://scripts/world/ancient_patroller.gd")
const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")

var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	if not ok:
		failures += 1


func frames(count: int) -> void:
	for _i in count:
		await physics_frame


func make_arena() -> Node3D:
	var arena := Node3D.new()
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(120.0, 2.0, 120.0)
	col.shape = box
	col.position = Vector3(0.0, -1.0, 0.0)
	floor_body.add_child(col)
	arena.add_child(floor_body)
	root.add_child(arena)
	return arena


func run() -> void:
	await _test_giant_beetle_gust_100()
	await _test_giant_frog_gust_100()
	await _test_rapid_high_dose_gust_caps()
	await _test_mass_resistance_hierarchy()
	_test_property_100_audit()

	print("")
	if failures == 0:
		print("ALL GUST & PROPERTY CALIBRATION TESTS PASSED")
	else:
		print("GUST & PROPERTY CALIBRATION TESTS FAILED: %d" % failures)
	quit(1 if failures > 0 else 0)


func _test_giant_beetle_gust_100() -> void:
	var arena := make_arena()
	var beetle := Beetle.new()
	arena.add_child(beetle)
	beetle.setup()
	beetle.global_position = Vector3(0.0, 0.05, 0.0)
	await frames(8)

	var start_pos := beetle.global_position
	var pushed := AlchemicalForces.apply_gust_impulse(beetle, Vector3.RIGHT, 1.0, false)
	check(pushed, "GiantBeetle accepts 100% wand gust impulse")

	var peak_y := start_pos.y
	var max_horiz_speed := 0.0
	for _i in 95:
		await physics_frame
		peak_y = maxf(peak_y, beetle.global_position.y)
		var hv := Vector2(beetle.velocity.x, beetle.velocity.z).length()
		max_horiz_speed = maxf(max_horiz_speed, hv)

	var horiz_dist := Vector2(beetle.global_position.x - start_pos.x, beetle.global_position.z - start_pos.z).length()
	var peak_lift := peak_y - start_pos.y
	check(horiz_dist >= 2.5 and horiz_dist <= 6.5, "GiantBeetle 100%% wand gust travels strongly & bounded (%.2fm, target 2.5-6.5m)" % horiz_dist)
	check(peak_lift >= 0.5 and peak_lift <= 2.2, "GiantBeetle 100%% wand gust vertical lift is crisp & controlled (%.2fm, target 0.5-2.2m)" % peak_lift)
	check(max_horiz_speed <= 14.5, "GiantBeetle horizontal speed never snowballs (max=%.2f m/s)" % max_horiz_speed)
	check(beetle.global_position.y >= -0.15 and beetle.global_position.y <= start_pos.y + 0.25, "GiantBeetle lands back on floor after gust (y=%.2f)" % beetle.global_position.y)

	arena.queue_free()
	await frames(2)


func _test_giant_frog_gust_100() -> void:
	var arena := make_arena()
	var frog := Frog.new()
	arena.add_child(frog)
	frog.setup(Vector3.ZERO, Vector3.ZERO)
	frog.global_position = Vector3(0.0, 0.05, 0.0)
	await frames(8)

	# 1) 100% wand gust
	var start_pos := frog.global_position
	var pushed := AlchemicalForces.apply_gust_impulse(frog, Vector3.RIGHT, 1.0, false)
	check(pushed, "GiantFrog accepts 100% wand gust impulse")

	var peak_y := start_pos.y
	var max_horiz_speed := 0.0
	for _i in 95:
		await physics_frame
		peak_y = maxf(peak_y, frog.global_position.y)
		var hv := Vector2(frog.velocity.x, frog.velocity.z).length()
		max_horiz_speed = maxf(max_horiz_speed, hv)

	var horiz_dist := Vector2(frog.global_position.x - start_pos.x, frog.global_position.z - start_pos.z).length()
	var peak_lift := peak_y - start_pos.y
	check(horiz_dist >= 2.5 and horiz_dist <= 6.5, "GiantFrog 100%% wand gust travels strongly & bounded (%.2fm, target 2.5-6.5m)" % horiz_dist)
	check(peak_lift >= 0.5 and peak_lift <= 2.2, "GiantFrog 100%% wand gust vertical lift is crisp & controlled (%.2fm, target 0.5-2.2m)" % peak_lift)
	check(max_horiz_speed <= 14.5, "GiantFrog horizontal speed never snowballs (max=%.2f m/s)" % max_horiz_speed)
	check(frog.global_position.y >= -0.15 and frog.global_position.y <= start_pos.y + 0.25, "GiantFrog lands back on floor after wand gust (y=%.2f)" % frog.global_position.y)

	# 2) 100% vial gust
	var vial_start := frog.global_position
	AlchemicalForces.apply_gust_impulse(frog, Vector3.RIGHT, 1.0, true)
	var vial_peak_y := vial_start.y
	for _i in 105:
		await physics_frame
		vial_peak_y = maxf(vial_peak_y, frog.global_position.y)
	var vial_dist := Vector2(frog.global_position.x - vial_start.x, frog.global_position.z - vial_start.z).length()
	var vial_lift := vial_peak_y - vial_start.y
	check(vial_dist >= 3.0 and vial_dist <= 7.5, "GiantFrog 100%% vial gust travels strongly & bounded (%.2fm, target 3.0-7.5m)" % vial_dist)
	check(vial_lift >= 0.8 and vial_lift <= 2.5, "GiantFrog 100%% vial gust vertical lift is controlled (%.2fm, target 0.8-2.5m)" % vial_lift)

	arena.queue_free()
	await frames(2)


func _test_rapid_high_dose_gust_caps() -> void:
	var arena := make_arena()
	var beetle := Beetle.new()
	arena.add_child(beetle)
	beetle.setup()
	beetle.global_position = Vector3(0.0, 0.05, 0.0)
	await frames(8)

	var start_pos := beetle.global_position
	# Spam 3 consecutive 200% vial blasts
	AlchemicalForces.apply_gust_impulse(beetle, Vector3.RIGHT, 2.0, true)
	AlchemicalForces.apply_gust_impulse(beetle, Vector3.RIGHT, 2.0, true)
	AlchemicalForces.apply_gust_impulse(beetle, Vector3.RIGHT, 2.0, true)

	check(beetle._knockback_velocity.length() <= 13.6, "Rapid 200%% vial blasts respect GiantBeetle horizontal knockback cap (%.2f)" % beetle._knockback_velocity.length())
	check(beetle.velocity.y <= 6.3, "Rapid 200%% vial blasts respect GiantBeetle vertical launch cap (%.2f)" % beetle.velocity.y)

	var peak_y := start_pos.y
	for _i in 110:
		await physics_frame
		peak_y = maxf(peak_y, beetle.global_position.y)
	var total_dist := Vector2(beetle.global_position.x - start_pos.x, beetle.global_position.z - start_pos.z).length()
	var peak_lift := peak_y - start_pos.y
	check(total_dist <= 11.5, "Rapid 200%% vial blasts never yeet GiantBeetle off the map (dist=%.2fm)" % total_dist)
	check(peak_lift <= 2.6, "Rapid 200%% vial blasts never launch GiantBeetle into orbit (peak=%.2fm)" % peak_lift)

	arena.queue_free()
	await frames(2)


func _test_mass_resistance_hierarchy() -> void:
	var arena := make_arena()

	var patroller := Patroller.new()
	patroller.position = Vector3(-10.0, 0.05, 0.0)
	arena.add_child(patroller)

	var beetle := Beetle.new()
	beetle.position = Vector3(0.0, 0.05, 0.0)
	arena.add_child(beetle)

	var bat := FrostBat.new()
	bat.position = Vector3(10.0, 2.5, 0.0)
	arena.add_child(bat)

	await frames(8)

	AlchemicalForces.apply_gust_impulse(patroller, Vector3.RIGHT, 1.0, false)
	AlchemicalForces.apply_gust_impulse(beetle, Vector3.RIGHT, 1.0, false)
	AlchemicalForces.apply_gust_impulse(bat, Vector3.RIGHT, 1.0, false)

	var patroller_kb := Vector2(patroller._knockback_velocity.x, patroller._knockback_velocity.z).length()
	var beetle_kb := Vector2(beetle._knockback_velocity.x, beetle._knockback_velocity.z).length()
	var bat_kb := Vector2(bat._knockback_velocity.x, bat._knockback_velocity.z).length()

	check(patroller_kb < beetle_kb and beetle_kb < bat_kb,
		"Mass resistance hierarchy holds: Patroller (%.2f) < Beetle (%.2f) < FrostBat (%.2f)" % [patroller_kb, beetle_kb, bat_kb])

	arena.queue_free()
	await frames(2)


func _test_property_100_audit() -> void:
	var eff := StatusEffects.new()
	eff.stack(StatusEffects.BRITTLE, 1.0)
	check(absf(eff.get_damage_taken_multiplier() - 1.5) < 0.01, "100% brittle = 1.5x damage taken")
	eff.reset()

	eff.stack(StatusEffects.ARMOR, 1.0)
	check(absf(eff.get_damage_taken_multiplier() - 0.6) < 0.01, "100% armor = 0.6x damage taken")
	eff.reset()

	eff.stack(StatusEffects.FROST, 1.0)
	check(absf(eff.get_movement_multiplier() - 0.42) < 0.01, "100% frost = 0.42x movement")
	eff.reset()

	eff.stack(StatusEffects.GRAVITY, 1.0)
	check(absf(eff.get_movement_multiplier() - 0.62) < 0.01, "100% gravity = 0.62x movement")
	eff.reset()

	eff.stack(StatusEffects.AGILITY, 1.0)
	check(absf(eff.get_movement_multiplier() - 1.60) < 0.01, "100% agility = 1.60x movement")
	eff.reset()

	eff.stack(StatusEffects.BLIND, 1.0)
	check(absf(eff.get_sight_range_multiplier() - 0.55) < 0.01, "100% blind = 0.55x sight range")
	eff.reset()

	eff.stack(InteractionResolver.SHOCK, 1.0)
	check(eff.is_paralyzed() and absf(eff.get_seconds_remaining(StatusEffects.PARALYZE) - 1.0) < 0.05, "100% shock = 1.0s paralysis")
	eff.reset()

	check(absf(InteractionResolver.reach_multiplier({"extension": 1.0}, 1.0) - 2.0) < 0.01, "100% extension = 2.0x reach")
	check(absf(InteractionResolver.reach_multiplier({"contraction": 1.0}, 1.0) - 0.25) < 0.01, "100% contraction = 0.25x reach")
