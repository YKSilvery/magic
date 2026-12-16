extends SceneTree

# Run two headless instances with `-- host [port]` and `-- client [port]`.
const DEFAULT_PORT := 29379
var game: GameRoot
var session: Node
var failed := false
var ready_count := 0
var port := DEFAULT_PORT

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> bool:
	print("[PASS] " if ok else "[FAIL] ", label)
	failed = failed or not ok
	return ok

func until(predicate: Callable, seconds: float = 15.0) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while not bool(predicate.call()) and Time.get_ticks_msec() < deadline:
		await process_frame
	return bool(predicate.call())

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 1:
		port = int(args[1])
	game = preload("res://scenes/main.tscn").instantiate() as GameRoot
	root.add_child(game)
	# Start both headless instances in the normal lobby before opening the room.
	game.enter_prep_lab(false)
	session = game.get_node("CoopSession")
	if args.has("host"):
		await test_host()
	else:
		await test_client()
	session.leave_game(false)
	game.free()
	quit(int(failed))

func test_host() -> void:
	session.peer_ready.connect(func(_id: int): ready_count += 1)
	if not check(session.host_game(port) == OK, "Host listening"):
		return
	if not check(await until(func(): return ready_count >= 1), "Client joins the prep lab"):
		return
	game.lab_departure_dialog.new_game_requested.emit(34123)
	if not check(await until(func(): return ready_count >= 2 and not session.get_alive_spectate_peers().is_empty(), 120.0), "Both players enter the world"):
		return
	game.day_night_controller.set_time_hours(15.5)
	game.day_night_controller.set_paused(true)
	var before := game.clock.world_time
	game.slime_stats.apply_damage(game.slime_stats.mass, true, "test")
	check(game._is_spectating and not game.in_prep_lab and game.clock.is_running, "Dead host spectates the living client")
	await create_timer(0.4).timeout
	check(game.clock.world_time > before and game.day_night_controller.format_clock() == "15:30", "Spectating preserves both clocks")
	if not check(await until(func(): return game.in_prep_lab), "The last death automatically returns the host"):
		return
	check(session.is_host() and game.clock.world_time == 0.0 and game.day_night_controller.format_clock() == "08:30", "Host retains the room and resets both clocks")
	if not check(await until(func(): return ready_count >= 3), "Client returns to the same room"):
		return
	game.lab_departure_dialog.new_game_requested.emit(34123)
	if not check(await until(func(): return ready_count >= 4, 120.0), "Same room launches its next run"):
		return
	# Suppress the replica pose to model a newly loaded peer who has sent no pose.
	var peer_id := int(session.ready_peers.keys()[0])
	var avatar := session.avatars.get(peer_id) as Node3D
	if is_instance_valid(avatar):
		avatar.free()
	session.avatars.erase(peer_id)
	game.slime_stats.apply_damage(game.slime_stats.mass, true, "test")
	await create_timer(0.4).timeout
	check(not session.avatars.has(peer_id) and game.slime_stats.is_dead and not game.in_prep_lab and game.clock.is_running,
		"Missing peer pose is not counted as a death")
	check(await until(func(): return game.in_prep_lab), "Disconnect of the last survivor completes the wipe")
	check(session.is_host(), "The host still owns the same room")

func test_client() -> void:
	if not check(session.join_game("127.0.0.1", port) == OK, "Client connecting"):
		return
	if not check(await until(func(): return session.is_client() and not game.in_prep_lab and not game.is_generating_world, 130.0), "Client enters the world"):
		return
	if not check(await until(func(): return session.avatars.has(1) and session.avatars[1].is_dead), "Client receives the host's death pose"):
		return
	await create_timer(0.8).timeout
	game.slime_stats.apply_damage(game.slime_stats.mass, true, "test")
	# A later live pose or local reset must not erase the death notification or cancel return.
	game.slime_stats.set_mass_direct(100.0)
	if not check(await until(func(): return game.in_prep_lab), "Client automatically returns despite a local revival"):
		return
	check(session.is_client() and game.clock.world_time == 0.0 and game.day_night_controller.format_clock() == "08:30", "Client retains the room and resets both clocks")
	session.set_physics_process(false)
	if not check(await until(func(): return not game.in_prep_lab and not game.is_generating_world, 130.0), "Client enters the next run in the same room"):
		return
	await create_timer(1.0).timeout
