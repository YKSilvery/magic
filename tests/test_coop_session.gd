extends SceneTree

const Loot := preload("res://scripts/data/hunt_loot.gd")
const PORT := 29337
const HOST_SEED := 779340
const CLIENT_SEED := 826351
const GAME := preload("res://scenes/main.tscn")
const Flight := preload("res://scripts/world/thrown_vial.gd")

var failed := false

class LootSpy extends Node:
	var drops := {}
	func spawn_burst_loot(id: String, count: int, _pos: Vector3) -> void:
		drops[id] = int(drops.get(id, 0)) + count

var spy := LootSpy.new()

func setup_hunt(game: GameRoot, host: bool) -> Array:
	# Fixed synthetic targets keep both peers in interest range. Leave hit,
	# death and item replication live, but disable wandering and retaliation.
	root.add_child(spy)
	spy.add_to_group("world_loot_spawners")
	var parent := game.world_controller._current_world_node.get_node("Props")
	var pillar := AncientLaserPillar.new()
	pillar.position = Vector3(7, 1, 1)
	parent.add_child(pillar)
	if host:
		pillar.awaken_by_mechanism()
	pillar.set_physics_process(false)
	var frog := GiantFrog.new()
	frog.position = Vector3(7, 1, 3)
	parent.add_child(frog)
	frog.setup()
	frog.set_physics_process(false)
	if host:
		var bat := FrostBat.new()
		bat.position = Vector3(7, 2, 5)
		parent.add_child(bat)
		bat.set_physics_process(false)
	var tiger := preload("res://scripts/world/tiger_beetle.gd").new()
	tiger.position = Vector3(6, 1, -2)
	parent.add_child(tiger)
	tiger.setup()
	tiger.set_physics_process(false)
	var fire := preload("res://scripts/world/giant_flame_flower.gd").new()
	fire.position = Vector3(6, 1, -4)
	parent.add_child(fire)
	fire.setup()
	fire.set_physics_process(false)
	var rhino := preload("res://scripts/world/rhino_beetle.gd").new()
	rhino.position = Vector3(6, 1, -6)
	parent.add_child(rhino)
	rhino.setup()
	rhino.set_physics_process(false)
	return [pillar, frog, tiger, fire, rhino]

func count_items(id: String) -> int:
	var total := 0
	for body in get_nodes_in_group("physical_items"):
		if body.item_id == id and not body.is_queued_for_deletion():
			total += body.count
	return total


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
		RecipeUnlockManager.claim_first_win("giant_spore_flower")
		for site: ResourceNode in get_nodes_in_group("outer_resources"):
			if site.item_id == ResourceNode.GRAVITY_STONE:
				for i in 4:
					InteractionResolver.strike(site, ItemInstance.new("refined_pick"), site.global_position)
				break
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
	RecipeUnlockManager.claim_first_win("ancient_patroller")
	var client: Node3D = session.avatars.values()[0]
	# The host also simulates preplaced supplies in distant tents.
	var initial_counts := {}
	for id in ["mat_parts", "mat_crystal", "mat_moss", "mat_bubble_fruit", "mat_night_frost_fruit", "mat_tiger_elytron", "mat_blaze_core", "mat_rhino_horn"]:
		initial_counts[id] = count_items(id)
	setup_hunt(game, true)
	check(await wait_for(func(): return client.held_item.item_id == "ancient_wand", 12.0), "Host sees the equipped client wand")
	check(await wait_for(func(): return client.gravity_strength > 0.2, 3.0), "Host sees the client's gravity status")
	var items := game.world_controller.get_world_items_parent()
	check(await wait_for(func(): return items.get_children().any(func(n): return n is Flight and n._visual_only and n._gravity_strength > 0.5), 5.0), "Host simulates the client's flying gravity vial")
	check(await wait_for(func(): return items.get_children().filter(func(n): return n is AlchemicalForces._GravityWell).size() == 1, 4.0), "Host receives one well at the client's vial impact")
	check(await wait_for(func(): return client.held_item.item_id.is_empty(), 12.0), "Host sees the client return to empty hand")
	check(client is CollisionObject3D and client.is_in_group("network_players"), "Remote player is a collidable world actor")
	check(await wait_for(func(): return absf(client.body_mass - 60.0) < 0.01, 20.0), "Host sees the injured client before healing")
	check(await wait_for(func(): return spy.drops.has("mat_night_frost_fruit") and spy.drops.has("mat_moss") and spy.drops.has("mat_parts") and spy.drops.has("mat_tiger_elytron") and spy.drops.has("mat_blaze_core") and spy.drops.has("mat_rhino_horn"), 15.0), "Host resolves all six client kills")
	print("Host drops ", spy.drops)
	for id in initial_counts:
		check(count_items(id) - initial_counts[id] == int(spy.drops.get(id, -1)), "Host physical count matches one payout for " + id)
	var applied := InteractionResolver.apply_sample(client, {"mat_gel": 1.0}, 1.0, {"source": "法杖飞弹"})
	check(is_equal_approx(float(applied.get("heal_fraction", 0)), 0.04), "Host submits a 4 kg healing dose")
	check(await wait_for(func(): return session.ready_peers.is_empty() and session.avatars.is_empty(), 35.0),
		"Host clears the avatar and readiness state after the client disconnects")
	await process_frame
	check(not is_instance_valid(client) or not client.is_inside_tree(), "Disconnected avatar leaves the world tree")

func run_client(game: GameRoot, session: Node) -> void:
	if not check(await wait_for(func():
		return (session.active() and not game.is_generating_world
			and game.world_controller.get_world_seed() == HOST_SEED and session.avatars.has(1))
	), "Client adopts the host seed and observes the host avatar"):
		return
	var targets := setup_hunt(game, false)
	game.slime_stats.effects.stack("gravity", 0.8)
	var expect_control := OS.get_cmdline_user_args().has("--expect-host-control")
	check(Loot.trial_enabled() == (not expect_control), "Client follows the host hunt table")
	game.inventory.add_item("ancient_wand", 1)
	game.inventory.equip_to_main_hand_from_stack(game.inventory.stacks.size() - 1)
	await create_timer(1.0).timeout
	game.inventory.unequip_main_hand()
	var vial := ItemInstance.new("glass_vial", 1, 100.0, {"gravity_juice": 1.0})
	game.inventory.add_instance(vial)
	game.inventory.equip_to_main_hand_from_stack(game.inventory.stacks.find(vial))
	game.vial_aim.begin(vial)
	var aim := game.player.global_position + Vector3.LEFT * 9.0
	check(game.vial_aim.release(game.inventory, game.player, aim, game.world_controller), "Client throws a gravity vial")
	check(await wait_for(func(): return game.world_controller.outer_resource_delta().values().has(0.0), 4.0), "Late join receives ore depleted before hosting")
	check(RecipeUnlockManager.is_unlocked("mortar_spore_toxin"), "Late join receives earlier first wins")
	check(RecipeUnlockManager.is_unlocked("craft_refined_pick") and RecipeUnlockManager.is_unlocked("craft_refined_axe"), "Live first win unlocks the full bundle on client")
	if not check(await wait_for(func(): return get_first_node_in_group("frost_bats") != null and targets[0].mode != AncientLaserPillar.Mode.SEALED, 10.0), "Client sees dynamic frost bat and active pillar"):
		return
	targets.append(get_first_node_in_group("frost_bats"))
	for target in targets:
		for i in 2:
			InteractionResolver.apply_damage_points(target, 500, {"source": "法杖飞弹"})
	check(await wait_for(func(): return targets.all(func(n): return not is_instance_valid(n)), 10.0), "Client removes all six defeated targets")
	game.slime_stats.set_mass_direct(60.0)
	# Recovery takes two game seconds. World damage can arrive between ticks,
	# so measure the dose and actual positive deltas independently of losses.
	var stats := game.slime_stats
	var changes := {"gained": 0.0, "lost": 0.0}
	var track := func(now: float, before: float):
		changes.gained += maxf(now - before, 0.0)
		changes.lost += maxf(before - now, 0.0)
	stats.mass_changed.connect(track)
	var received := func():
		var pending := stats.effects.get_strength("recovery") * GameConfig.SLIME_INITIAL_MASS
		return is_equal_approx(changes.gained + pending, 4.0)
	check(await wait_for(received, 12.0), "Client receives the host healing dose through its avatar")
	check(await wait_for(func(): return is_equal_approx(changes.gained, 4.0), 12.0), "Client heals exactly 4 kg")
	stats.mass_changed.disconnect(track)
	print("Client recovery ", changes)
	check(is_equal_approx(stats.mass, 64.0 - changes.lost), "Final mass accounts for healing and world damage")
	check(spy.drops.is_empty(), "Replica emits no local enemy drops")
	for id in ["mat_parts", "mat_crystal", "mat_moss", "mat_bubble_fruit", "mat_night_frost_fruit", "mat_tiger_elytron", "mat_blaze_core", "mat_rhino_horn"]:
		print("Client ", id, " ", count_items(id))
	check(count_items("mat_blaze_core") == 2 and RecipeUnlockManager.is_unlocked("craft_mod_flame_burst"), "Shared flower drops and burst recipe")
	check(count_items("mat_rhino_horn") == 1 and RecipeUnlockManager.is_unlocked("craft_mod_rhino_pressure"), "Shared horn and pressure recipe")
	check(count_items("mat_tiger_elytron") == 2 and RecipeUnlockManager.is_unlocked("craft_mod_tiger_accel"), "Client receives two wing cases and the shared first-win recipe")
	var table := Loot.CONTROL if expect_control else Loot.TRIAL
	for kind in table:
		for id in table[kind]:
			var bounds: Vector2i = table[kind][id]
			var count := count_items(id)
			check(count >= bounds.x and count <= bounds.y, "Client receives one payout for " + id)
	if session.has_method("leave_game"):
		session.leave_game()
	else:
		root.multiplayer.multiplayer_peer.close()
		root.multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	check(await wait_for(func(): return not session.active() and session.avatars.is_empty(), 3.0),
		"Client clears its session and avatars when leaving")
	check(Loot.use_control == OS.get_cmdline_user_args().has("--hunt-baseline"), "Leaving restores local hunt settings")
