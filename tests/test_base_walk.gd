extends SceneTree

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)

func run() -> void:
	var game := preload("res://scenes/main.tscn").instantiate() as GameRoot
	root.add_child(game)
	game._start_new_run(false, 779340)
	while game.is_generating_world:
		await process_frame
	var player := game.player
	var start := Vector3(4, 0, 0)
	var goal := Vector3(3, 0, -4)
	player.reset_position(start)
	for i in 8:
		await physics_frame
	player.command_move_to(goal)
	check(player._nav_waypoints.size() == 2 and player._move_target_pos.is_equal_approx(goal),
			"Clear ground beside the base keeps the clicked destination and needs no detour")
	var dots := player._path_dot_positions
	check(not dots.is_empty() and player.position.distance_to(dots[0]) < 0.6,
			"The first visible dot starts at the Slime")
	for i in 180:
		await physics_frame
	check(player.position.distance_to(goal) < 0.32, "The Slime follows the displayed route to the click")
	check(not player._has_clear_level_walk(Vector3(-4, 0, 2)),
			"The straight-walk shortcut rejects a segment through the ship")
	game.queue_free()
	await process_frame
	quit(int(failures > 0))
