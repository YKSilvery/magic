extends SceneTree

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	if not ok:
		failures += 1

func horiz_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

func path_length(pts: PackedVector3Array) -> float:
	var total := 0.0
	for i in range(pts.size() - 1):
		total += horiz_dist(pts[i], pts[i + 1])
	return total

func max_bend_deg(pts: PackedVector3Array) -> float:
	var best := 0.0
	for i in range(1, pts.size() - 1):
		var a := Vector2(pts[i].x - pts[i - 1].x, pts[i].z - pts[i - 1].z)
		var b := Vector2(pts[i + 1].x - pts[i].x, pts[i + 1].z - pts[i].z)
		if a.length() < 0.25 or b.length() < 0.25:
			continue
		best = maxf(best, rad_to_deg(absf(a.angle_to(b))))
	return best

func run() -> void:
	var game := preload("res://scenes/main.tscn").instantiate() as GameRoot
	root.add_child(game)
	game._start_new_run(false, 779340)
	while game.is_generating_world:
		await process_frame

	var player := game.player
	player._resolve_world_refs()
	var wc := player._world_controller
	var nav_map := player.nav_agent.get_navigation_map()
	for i in 120:
		await physics_frame
		if NavigationServer3D.map_get_path(nav_map, Vector3(10, 0, 10), Vector3(20, 0, 10), true).size() >= 2:
			break

	# 1. Previously dogleg-prone open-terrain routes (flat, chunk-seam crossing, sloped)
	var open_cases := [
		{"name": "Flat open terrain (>16m)", "s": Vector3(180.7, 0.5, 196.5), "g": Vector3(190.2, 0.5, 217.4)},
		{"name": "Chunk-seam crossing at x=0", "s": Vector3(12.3, 0.54, -64.2), "g": Vector3(-9.2, 0.28, -42.7)},
		{"name": "Sloped open terrain", "s": Vector3(-106.4, 0.5, -22.4), "g": Vector3(-99.2, 1.19, -5.7)},
	]
	for c in open_cases:
		var s: Vector3 = c["s"]
		var g: Vector3 = c["g"]
		s.y = wc.get_ground_height_at(s)
		g.y = wc.get_ground_height_at(g)
		var raw := NavigationServer3D.map_get_path(nav_map, s, g, true)
		var raw_bend := max_bend_deg(raw)
		player.reset_position(s)
		player.state = player.MoveState.IDLE
		player.command_move_to(g)
		var wps := player._nav_waypoints
		var direct := horiz_dist(s, g)
		var ratio := path_length(wps) / maxf(direct, 0.01)
		var bend := max_bend_deg(wps)
		check(raw_bend > 40.0 and wps.size() == 2 and ratio <= 1.02 and bend < 1.0,
			"%s smoothed from %.0fdeg raw bend to direct (%d wps, ratio=%.3f)" % [c["name"], raw_bend, wps.size(), ratio])

	# 2. Live obstacle (e.g. wall/door barrier) must never be cut through by smoothing
	var wall := StaticBody3D.new()
	wall.name = "TestBlockerWall"
	wall.collision_layer = (1 << 1)
	wall.collision_mask = 0
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.0, 3.0, 6.0)
	col.shape = box
	col.position = Vector3(0.0, 1.5, 0.0)
	wall.add_child(col)
	var mid := Vector3(185.5, wc.get_ground_height_at(Vector3(185.5, 0.0, 207.0)), 207.0)
	wall.position = mid
	game.add_child(wall)
	for i in 3:
		await physics_frame
	var s_wall := Vector3(180.7, wc.get_ground_height_at(Vector3(180.7, 0.0, 196.5)), 196.5)
	var g_wall := Vector3(190.2, wc.get_ground_height_at(Vector3(190.2, 0.0, 217.4)), 217.4)
	check(not player._has_clear_nav_segment(nav_map, s_wall, g_wall),
		"LOS smoothing rejects cutting through a live Layer-2 wall/door barrier")
	wall.queue_free()
	await physics_frame

	# 3. Closed base DoorBarrier blocks LOS shortcut through the ship doorway
	var base := game.persistent_base
	if base != null and is_instance_valid(base):
		base.set_door_locked(true)
		for i in 3:
			await physics_frame
		var inside_ship := base.global_position + Vector3(0.0, 0.05, 0.0)
		var outside_ship := base.global_position + Vector3(0.0, 0.05, 4.5)
		check(not player._has_clear_nav_segment(nav_map, inside_ship, outside_ship),
			"LOS smoothing respects locked PersistentBase DoorBarrier")
		base.set_door_locked(false)

	# 4. Dry-to-dry smoothing never shortcuts across water
	var water_checked := false
	var rng := RandomNumberGenerator.new()
	rng.seed = 998877
	for _attempt in 400:
		var ang := rng.randf_range(0.0, TAU)
		var r := rng.randf_range(20.0, 240.0)
		var p := Vector3(cos(ang) * r, 0.0, sin(ang) * r)
		if wc.get_water_depth_at(p) <= 0.1:
			continue
		var dir := Vector3(cos(ang + 1.0), 0.0, sin(ang + 1.0))
		var dry_a := p - dir * 12.0
		var dry_b := p + dir * 12.0
		if wc.get_water_depth_at(dry_a) > 0.0 or wc.get_water_depth_at(dry_b) > 0.0:
			continue
		dry_a.y = wc.get_ground_height_at(dry_a)
		dry_b.y = wc.get_ground_height_at(dry_b)
		check(not player._has_clear_nav_segment(nav_map, dry_a, dry_b),
			"Dry-to-dry LOS smoothing rejects crossing a pond")
		water_checked = true
		break
	check(water_checked, "Found a pond crossing case to verify dry-land water avoidance")

	game.queue_free()
	await process_frame
	quit(1 if failures > 0 else 0)
