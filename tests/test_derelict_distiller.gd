extends SceneTree

const Derelict := preload("res://scripts/world/derelict_distiller.gd")
const Shared := preload("res://scripts/net/shared_items.gd")
const POS := Vector3(-1.04, 0.0, -1.22)

class Game extends Node3D:
	var inventory := Inventory.new()
	var player := Node3D.new()
	var world_controller := WorldController.new()
	var persistent_cargo := Node3D.new()
	var cargo_tracker := CargoTracker.new()
	var is_generating_world := false

	func _ready() -> void:
		for child in [inventory, player, world_controller, persistent_cargo, cargo_tracker]:
			add_child(child)
		world_controller._current_def = WorldDefinition.create_world_a(13882)
		world_controller.world_container = Node3D.new()
		add_child(world_controller.world_container)

class Session extends Node:
	var game := Game.new()
	var ready_peers := {}
	var shared := Shared.new()

	func _ready() -> void:
		add_child(game)
		shared.name = "Items"
		add_child(shared)
		shared.set_process(false)

	func active() -> bool:
		return multiplayer.multiplayer_peer is ENetMultiplayerPeer

class Guest extends Node3D:
	var peer_id: int

var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func check(condition: bool, label: String) -> void:
	print("PASS " if condition else "FAIL ", label)
	if not condition:
		failures += 1

func _run() -> void:
	ItemDatabase.ensure_init()
	var session := Session.new()
	session.name = "Session"
	root.add_child(session)
	var args := OS.get_cmdline_user_args()
	if args.has("host") or args.has("guest"):
		await _test_enet(session, args.has("host"))
		session.free()
		quit(int(failures > 0))
		return
	var game := session.game
	var inv := game.inventory
	var tent := Node3D.new()
	tent.position = Vector3(72, 0, 35)
	tent.rotation.y = 0.7
	game.add_child(tent)
	var station := Derelict.spawn(tent, POS, 0.2) as Derelict
	var bounds := station.get_world_aabb()
	check(station.freeze and bounds.size.x <= 1 and bounds.size.z <= 1 and is_zero_approx(bounds.position.y)
		and station.global_basis.z.is_equal_approx(tent.global_basis * Vector3.BACK.rotated(Vector3.UP, 0.2)),
		"Local placement is floor flush and fits one tile even after rotation")
	var ui := DistillerUI.new()
	game.add_child(ui)
	ui.setup(inv)
	var controller := InteractionController.new()
	game.add_child(controller)
	controller.set_process(false)
	controller.inventory = inv
	controller.open_distiller_requested.connect(ui.open_station_panel)
	controller._pickup_physical_item(station)
	check(ui.visible and ui._repair_panel.visible and not ui._layout.visible and not inv.add_instance(station.to_item_instance()),
		"Contact opens repair instead of absorbing the station")
	var drink := ItemInstance.new("glass_vial", 1, 85, {"gel_paste": 1.0, "water": 1.0})
	inv.add_instance(drink)
	station.set_distiller_liquid(drink)
	check(not ui.insert_liquid_from_inventory(drink) and not ui.eject_fuel() and inv.owns_instance(drink)
		and station.distiller_liquid == null and not station.step_distillation(8), "Broken equipment cannot accept vessels or run")
	inv.add_item("mat_wood", 1)
	check(not ui.repair_station() and inv.get_item_count("mat_wood") == 1, "Missing resin never consumes wood")
	inv.add_item("mat_resin", 1)
	check(ui.repair_station() and not ui.repair_station() and inv.get_item_count("mat_wood") == 0
		and inv.get_item_count("mat_resin") == 0 and PhysicalItem.is_pure_fuel_vessel(station.distiller_fuel)
		and ui._layout.visible and not ui._repair_panel.visible, "One repair unlocks the standard panel and a filled fuel vial")
	check(ui.try_quick_insert_external_item(drink) and station.is_distilling(), "Inventory quick insertion starts ordinary distillation")
	ui.close_panel()
	station.step_distillation(4)
	var save := SaveManager.new()
	var delta: Dictionary = JSON.parse_string(JSON.stringify(save._serialize_world_delta(game, {})))
	check(delta.physical_items.is_empty() and delta.tent_distillers.size() == 1, "Fixed station has a single save record, even far from the ship")
	station.free()
	station = Derelict.spawn(tent, POS, 0.2)
	save._restore_world_delta(game, delta)
	check(station.repaired and station.is_distilling() and is_equal_approx(station.durability, 59)
		and is_equal_approx(station.distiller_fuel.get_contents_total_units(), 2)
		and is_equal_approx(station.distiller_liquid.get_contents_total_units(), 1.5)
		and station.distiller_liquid.states.has(ItemInstance.DISTILLED_EFFECTS_STATE)
		and get_nodes_in_group("physical_items").size() == 1, "Reload resumes both slots and wear on the regenerated station without duplication")
	ui.open_station_panel(station)
	check(ui.eject_fuel() and ui.eject_liquid(), "Both bottles can be retrieved after reload")
	delta = save._serialize_world_delta(game, {})
	station.free()
	station = Derelict.spawn(tent, POS, 0.2)
	save._restore_world_delta(game, delta)
	check(station.repaired and station.distiller_fuel == null and station.distiller_liquid == null, "Reload cannot mint more fuel")
	station.set_distiller_fuel(ItemInstance.new("glass_vial", 1, 80, {"fuel": 1.0}))
	station.apply_durability_decay(100)
	delta = save._serialize_world_delta(game, {})
	check(delta.physical_items.size() == 1 and delta.physical_items[0].item.contents == {"fuel": 1.0},
		"The dropped fuel vial is retained even if the remote station breaks offscreen")
	station = Derelict.spawn(tent, POS, 0.2)
	save._restore_world_delta(game, delta)
	check(station.is_queued_for_deletion(), "Destroyed station remains destroyed on reload")
	_test_host(session, tent)
	session.free()
	quit(int(failures > 0))

func _test_host(session: Session, tent: Node3D) -> void:
	var shared := session.shared
	var actor := session.game.player
	var station := Derelict.spawn(tent, POS, 0.2) as Derelict
	shared._register_host_item(station)
	var snapshot := shared._encode(station)
	shared._apply_replica(99, snapshot)
	var replica := shared._body(99) as Derelict
	check(replica.needs_distiller_repair() and replica.freeze, "Initial snapshot reproduces the broken model and lock")
	var parts: Array[Dictionary] = [SaveManager.serialize_item_instance(ItemInstance.new("mat_resin")),
		SaveManager.serialize_item_instance(ItemInstance.new("mat_wood"))]
	check(shared._apply_distiller_request(actor, station, 0, "repair", parts).is_empty(), "Host rejects remote repair out of reach")
	actor.global_position = station.global_position
	check(not shared._grant_pickup(station.network_item_id, 1) and shared._apply_distiller_request(actor, station, 0, "repair", []).is_empty(),
		"Host rejects pickup and unpaid repair")
	check(not shared._apply_distiller_request(actor, station, 0, "repair", parts).is_empty()
		and shared._apply_distiller_request(actor, station, 0, "repair", parts).is_empty(), "Only one competing repair can commit")
	shared._apply_replica(99, shared._encode(station))
	check(replica.repaired and PhysicalItem.is_pure_fuel_vessel(replica.distiller_fuel), "Existing replica unlocks and receives ready fuel")
	var vial := ItemInstance.new("glass_vial", 1, 80, {"water": 1.0})
	var offered: Array[Dictionary] = [SaveManager.serialize_item_instance(vial)]
	var revision := station.distiller_revision
	check(shared._apply_distiller_request(actor, station, revision, "fuel", offered).is_empty()
		and not shared._apply_distiller_request(actor, station, revision, "liquid", offered).is_empty(), "Host validates the vessel against the selected slot")
	snapshot = shared._encode(station)
	station.step_distillation(1)
	check(not shared._matches_metadata(station, snapshot), "Host burn produces a reliable incremental change")
	revision = station.distiller_revision
	var result := shared._apply_distiller_request(actor, station, revision, "liquid", [])
	check(is_equal_approx(SaveManager.deserialize_item_instance(result.returned).get_contents_total_units(), 0.875)
		and shared._apply_distiller_request(actor, station, revision, "liquid", []).is_empty(), "Only the first withdrawal receives the host's current liquid")
	shared._apply_replica(99, shared._encode(station))
	check(replica.distiller_liquid == null and is_equal_approx(replica.distiller_fuel.get_contents_total_units(), 2.75), "Replica clears the withdrawn slot and receives exact remaining fuel")

# Optional two-process smoke test: run with -- host and -- guest concurrently.
func _test_enet(session: Session, host: bool) -> void:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(29452, 1) if host else peer.create_client("127.0.0.1", 29452)
	check(err == OK, "ENet peer created")
	root.multiplayer.multiplayer_peer = peer
	session.shared.set_process(true)
	var game := session.game
	var end := Time.get_ticks_msec() + 9000
	if host:
		var station := Derelict.spawn(game, POS, 0.0) as Derelict
		var guest := Guest.new()
		game.add_child(guest)
		guest.add_to_group("network_players")
		root.multiplayer.peer_connected.connect(func(id: int):
			guest.peer_id = id
			session.ready_peers[id] = true)
		while station.distiller_revision < 3 and Time.get_ticks_msec() < end:
			await process_frame
		check(station.repaired and station.distiller_revision == 3 and station.distiller_liquid == null
			and station.distiller_fuel.get_contents_total_units() < 3, "Host committed repair, insert, heating and withdrawal")
		await create_timer(0.5).timeout
	else:
		while session.shared._body(1) == null and Time.get_ticks_msec() < end:
			await process_frame
		var replica := session.shared._body(1) as Derelict
		check(replica != null and Derelict.spawn(game, POS, 0.0) == null, "Guest receives only the host station")
		if replica == null:
			return
		var ui := DistillerUI.new()
		game.add_child(ui)
		ui.setup(game.inventory)
		ui.open_station_panel(replica)
		game.inventory.add_item("mat_wood", 1)
		game.inventory.add_item("mat_resin", 1)
		# Race a stale repair first. Rejection must refund both reserved parts.
		replica.distiller_revision += 1
		ui.repair_station()
		while ui._pending and Time.get_ticks_msec() < end:
			await process_frame
		check(not replica.repaired and game.inventory.has_ingredients(Derelict.REPAIR_COST), "A stale repair is rejected and refunded")
		replica.distiller_revision = 0
		ui.repair_station()
		while not replica.repaired and Time.get_ticks_msec() < end:
			await process_frame
		check(replica.repaired and game.inventory.stacks.is_empty(), "Guest spends the repair materials once")
		var vial := ItemInstance.new("glass_vial", 1, 80, {"gel_paste": 1.0})
		game.inventory.add_instance(vial)
		ui.insert_liquid_from_inventory(vial)
		while not replica.is_distilling() and Time.get_ticks_msec() < end:
			await process_frame
		check(replica.is_distilling() and not replica.step_distillation(1), "Guest observes the burn but cannot simulate it")
		await create_timer(0.3).timeout
		ui.eject_liquid()
		while (replica.distiller_liquid != null or ui._pending) and Time.get_ticks_msec() < end:
			await process_frame
		check(game.inventory.stacks.size() == 1 and game.inventory.stacks[0].get_contents_total_units() < 1.0
			and replica.distiller_liquid == null, "Guest receives exactly one concentrated vial")
	peer.close()
