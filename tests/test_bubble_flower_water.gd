extends SceneTree

class FakeWaterWorld extends WorldController:
	var fake_depth := 2.0
	func get_water_depth_at(_world_pos: Vector3) -> float:
		return fake_depth
	func get_ground_height_at(_world_pos: Vector3) -> float:
		return WorldController.WATER_LEVEL - fake_depth

var _failures := 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  [PASS] ", msg)
	else:
		print("  [FAIL] ", msg)
		_failures += 1

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	print("=== BubbleBomb Water Physics & Telegraph Tests ===")
	var world := FakeWaterWorld.new()
	world.add_to_group("world_controller")
	get_root().add_child(world)

	# Test 1: Telegraph placed on water surface even if raw landing is underwater; plunges, rebounds, drifts, then explodes
	var bomb1 := BubbleFlower.BubbleBomb.new()
	get_root().add_child(bomb1)
	var start1 := Vector3(0.0, 2.0, 0.0)
	var raw_landing := Vector3(5.0, WorldController.WATER_LEVEL - 1.4, 0.0) # pond floor
	var ft := 1.0
	var vel1 := Vector3(
		(raw_landing.x - start1.x) / ft,
		((WorldController.WATER_LEVEL - start1.y) + 0.5 * GameConfig.GRAVITY * ft * ft) / ft,
		0.0
	)
	bomb1.launch_visual(start1, vel1, raw_landing, ft, 1.15)
	var marker := bomb1._marker
	_check(marker != null and marker.ring.mesh != null, "Telegraph ring created")
	if marker == null or marker.ring.mesh == null:
		quit(1)
		return
	# The ring now keeps its lift in the conforming mesh, not the node.
	_check(marker.ring.global_position.y + marker.ring.mesh.get_aabb().position.y > WorldController.WATER_LEVEL,
		"Telegraph geometry stays above water")
	_check(absf(bomb1._marker.ring.global_position.y - (WorldController.WATER_LEVEL)) < 0.01,
		"Telegraph ring clamped to water surface (y=%.3f)" % bomb1._marker.ring.global_position.y)
	_check(bomb1._marker.rim.render_priority > 2, "Telegraph ring render_priority above water surface")

	var entered_water := false
	var entry_x := 0.0
	var min_y := 999.0
	var max_y_after_min := -999.0
	var exploded := false
	var explode_water_time := 0.0
	var final_x := 0.0
	var ring_followed := false

	for i in range(180):
		bomb1._physics_process(1.0 / 30.0)
		if bomb1.is_queued_for_deletion():
			exploded = true
			explode_water_time = bomb1._water_time
			final_x = bomb1.global_position.x
			break
		if bomb1._in_water:
			if not entered_water:
				entered_water = true
				entry_x = bomb1.global_position.x
			if bomb1.global_position.y < min_y:
				min_y = bomb1.global_position.y
				max_y_after_min = min_y
			elif bomb1.global_position.y > max_y_after_min:
				max_y_after_min = bomb1.global_position.y
			if bomb1._marker.ring != null:
				var dx := absf(bomb1._marker.ring.global_position.x - bomb1.global_position.x)
				var dy := absf(bomb1._marker.ring.global_position.y - (WorldController.WATER_LEVEL))
				if dx < 0.02 and dy < 0.02 and bomb1.global_position.x > entry_x + 0.3:
					ring_followed = true

	_check(entered_water, "Bomb entered water without exploding immediately on surface")
	_check(min_y < WorldController.WATER_LEVEL - 0.15, "Bomb plunged underwater (min_y=%.3f vs water=%.3f)" % [min_y, WorldController.WATER_LEVEL])
	_check(max_y_after_min > min_y + 0.20, "Buoyancy pushed bomb back up (min=%.3f -> rebound=%.3f)" % [min_y, max_y_after_min])
	_check(final_x - entry_x > 0.6, "Bomb drifted forward with inertia (drift=%.3f m)" % (final_x - entry_x))
	_check(ring_followed, "Telegraph ring tracked drifting bomb on water surface")
	_check(exploded and explode_water_time >= BubbleFlower.BubbleBomb.WATER_FUSE_TIME - 0.05,
		"Bomb exploded after water bobbing fuse (t=%.3fs)" % explode_water_time)

	# Test 2: Immediate explosion when touching player during water bobbing
	var fake_player := Node3D.new()
	fake_player.add_to_group("player")
	get_root().add_child(fake_player)
	fake_player.global_position = Vector3(entry_x + 0.55, WorldController.WATER_LEVEL - 0.45, 0.0)

	var bomb2 := BubbleFlower.BubbleBomb.new()
	get_root().add_child(bomb2)
	bomb2.launch_visual(start1, vel1, raw_landing, ft, 1.15)
	var early_hit := false
	var early_t := 0.0
	for i in range(180):
		bomb2._physics_process(1.0 / 30.0)
		if bomb2.is_queued_for_deletion():
			early_hit = bomb2._in_water and bomb2._water_time < BubbleFlower.BubbleBomb.WATER_FUSE_TIME * 0.7
			early_t = bomb2._water_time
			break
	_check(early_hit, "Bomb detonated immediately on player touch in water (t=%.3fs < fuse)" % early_t)

	print("=== Summary: failures=%d ===" % _failures)
	quit(1 if _failures > 0 else 0)
