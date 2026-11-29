extends SceneTree

const PORT := 29337
const HOST_SEED := 779340
const CLIENT_SEED := 826351
const GAME := preload("res://scenes/main.tscn")

var failed := false

func _initialize() -> void:
	run.call_deferred()

func check(condition: bool, label: String) -> bool:
	print("PASS " if condition else "FAIL ", label)
	failed = failed or not condition
	return condition

func wait_for(predicate: Callable, seconds: float = 150.0) -> bool:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while not predicate.call() and Time.get_ticks_msec() < until:
		await process_frame
	return predicate.call()

func run() -> void:
	var host := OS.get_cmdline_user_args().has("host")
	var game := GAME.instantiate() as GameRoot
	root.add_child(game)
	game.audio_synth.set_muted(true)
	game._start_new_run(false, HOST_SEED if host else CLIENT_SEED)
	if not check(await wait_for(func(): return not game.is_generating_world), "Initial game world loads"):
		quit(1)
		return
	var session := game.get_node_or_null("CoopSession")
	if not check(session != null, "GameRoot contains its co-op session"):
		quit(1)
		return

	if host:
		session.host_game(PORT)
		if not check(await wait_for(func(): return session.active(), 5.0), "Host opens a listening session"):
			quit(1)
			return
		print("HOST LISTENING")
		await run_host(game, session)
	else:
		session.join_game("127.0.0.1", PORT)
		await run_client(game, session)
	quit(int(failed))

func run_host(game: GameRoot, session: Node) -> void:
	if not check(await wait_for(func(): return not session.ready_peers.is_empty() and not session.avatars.is_empty()),
		"Host observes a ready client and creates its avatar"):
		return
	check(game.world_controller.get_world_seed() == HOST_SEED, "Host retains its world seed")
	var client: Node3D = session.avatars.values()[0]
	check(await wait_for(func(): return client.held_item.item_id == "ancient_wand", 12.0), "Host sees the equipped client wand")
	check(await wait_for(func(): return client.held_item.item_id.is_empty(), 12.0), "Host sees the client return to empty hand")
	check(client is CollisionObject3D and client.is_in_group("network_players"), "Remote player is a collidable world actor")
	await create_timer(1.0).timeout
	InteractionResolver.apply_sample(client, {"mat_gel": 1.0}, 1.0, {"source": "法杖飞弹"})
	check(await wait_for(func(): return session.ready_peers.is_empty() and session.avatars.is_empty(), 20.0),
		"Host clears the avatar and readiness state after the client disconnects")
	await process_frame
	check(not is_instance_valid(client) or not client.is_inside_tree(), "Disconnected avatar leaves the world tree")

func run_client(game: GameRoot, session: Node) -> void:
	if not check(await wait_for(func():
		return (session.active() and not game.is_generating_world
			and game.world_controller.get_world_seed() == HOST_SEED and session.avatars.has(1))
	), "Client adopts the host seed and observes the host avatar"):
		return
	game.inventory.add_item("ancient_wand", 1)
	game.inventory.equip_to_main_hand_from_stack(game.inventory.stacks.size() - 1)
	await create_timer(1.0).timeout
	game.inventory.unequip_main_hand()
	game.slime_stats.set_mass_direct(60.0)
	check(await wait_for(func(): return game.slime_stats.mass > 63.9, 15.0),
		"Client receives the host healing dose through its avatar")
	if session.has_method("leave_game"):
		session.leave_game()
	else:
		root.multiplayer.multiplayer_peer.close()
		root.multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	check(await wait_for(func(): return not session.active() and session.avatars.is_empty(), 3.0),
		"Client clears its session and avatars when leaving")
