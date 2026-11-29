extends SceneTree

const SharedItems := preload("res://scripts/net/shared_items.gd")

class SessionFixture:
	extends Node
	var game: GameFixture
	var ready_peers := {}
	func active() -> bool:
		return false

class GameFixture:
	extends Node3D
	var world_controller: WorldController
	var persistent_cargo := Node3D.new()
	var cargo_tracker := CargoTracker.new()

class FlatPebbleGenerator:
	extends BiomeWorldGenerator
	func _can_place(_x: float, _z: float, _clearance: float) -> bool:
		return true
	func sample_height(_x: float, _z: float) -> float:
		return 0.0

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(condition: bool, label: String) -> void:
	print("PASS " if condition else "FAIL ", label)
	if not condition:
		failures += 1

func spawn_item(parent: Node3D, id: String, pos: Vector3) -> PhysicalItem:
	var item := PhysicalItem.new()
	parent.add_child(item)
	item.setup_raw(id, 1)
	item.freeze = true
	item.position = pos
	return item

func test_interest() -> void:
	var session := SessionFixture.new()
	var game := GameFixture.new()
	var shared := SharedItems.new()
	session.game = game
	root.add_child(session)
	session.add_child(game)
	session.add_child(shared)
	game.add_child(game.persistent_cargo)
	game.add_child(game.cargo_tracker)
	var station := spawn_item(game, "simple_workbench", Vector3(0.0, 0.5, 0.0))
	var near := spawn_item(game, "mat_pebble", Vector3(112.0, 0.5, 0.0))
	var far := spawn_item(game, "mat_pebble", Vector3(210.0, 0.5, 0.0))
	var view := Vector3(100.0, 0.0, 0.0)
	var wire_cache := {}
	var index := shared._index_ground_items()
	var initial := shared._items_delta(index, view, {}, wire_cache)
	check(initial.changes.has(near.network_item_id) and initial.changes.has(station.network_item_id)
			and not initial.changes.has(far.network_item_id) and wire_cache.size() == 2,
			"Only nearby bodies and ship cargo are serialized")
	var unchanged := shared._items_delta(index, view, initial.visible, {})
	check(unchanged.changes.is_empty() and unchanged.removed.is_empty(), "Unchanged visible bodies send no delta")
	near.position.x += 0.10
	index = shared._index_ground_items()
	var shifted := shared._items_delta(index, view, initial.visible, {})
	check(shifted.changes.size() == 1 and shifted.changes.has(near.network_item_id), "A moving body alone emits a delta")
	var margin_view := Vector3(62.0, 0.0, 0.0)
	var margin := shared._items_delta(index, margin_view, shifted.visible, {})
	var new_observer := shared._items_delta(index, margin_view, {}, {})
	check(margin.visible.has(near.network_item_id) and not new_observer.visible.has(near.network_item_id),
			"Exit hysteresis retains existing observations at the edge")
	var away := shared._items_delta(index, Vector3(25.0, 0.0, 0.0), shifted.visible, {})
	check(away.removed == [near.network_item_id] and away.visible.has(station.network_item_id),
			"Leaving range removes the pebble while keeping ship cargo")
	var returned := shared._items_delta(index, view, away.visible, {})
	check(returned.changes.size() == 1 and returned.changes.has(near.network_item_id), "Reentering range sends the pebble once")
	near.queue_free()
	await process_frame
	var picked_up := shared._items_delta(shared._index_ground_items(), view, returned.visible, {})
	var reconnect := shared._items_delta(shared._index_ground_items(), view, {}, {})
	check(picked_up.removed.size() == 1 and reconnect.visible.size() == 1, "Removed items stay absent for existing and new observers")
	session.free()

func test_brewing_station_lease() -> void:
	var session := SessionFixture.new()
	var game := GameFixture.new()
	var shared := SharedItems.new()
	session.game = game
	root.add_child(session)
	session.add_child(game)
	session.add_child(shared)
	game.add_child(game.persistent_cargo)
	game.add_child(game.cargo_tracker)
	var station := spawn_item(game, "alchemy_workbench", Vector3.ZERO)
	var opened: Array = []
	shared.open_brewing_station(station, func(contents: Dictionary, durability: float, applied_wear: float):
		opened.append([contents, durability, applied_wear]))
	shared._grant_brewing_station(2, station, func(contents: Dictionary, durability: float, applied_wear: float):
		opened.append([contents, durability, applied_wear]))
	check(opened == [[{}, 100.0, 0.0], [{}, 0.0, 0.0]], "The host gives at most one player access to a brewing station")
	shared._apply_brewing_update(2, station, {"potion_jump": 3.0}, 10.0, true)
	check(station.contents.is_empty() and station.durability == 100.0, "Only the current user can update the station")
	var visual := station.get_node("RichItemVisual")
	var collision: Shape3D = station.get_node("CollisionShape3D").shape
	var empty_mass := station.mass
	var results: Array[bool] = []
	shared.refine_at_station(station, {}, {"potion_heal": 1.0}, func(ok: bool): results.append(ok))
	shared.refine_at_station(station, {}, {"potion_heal": 1.0}, func(ok: bool): results.append(ok))
	check(results == [true, false], "Authority rejects a repeated refinement against stale bowl contents")
	check(station.get_node("RichItemVisual") == visual and station.get_node("CollisionShape3D").shape == collision
			and station.mass > empty_mass,
			"Liquid updates change physical mass while retaining the existing mesh and collision shape")
	shared.close_brewing_station(station)
	shared._grant_brewing_station(2, station, func(contents: Dictionary, durability: float, applied_wear: float):
		opened.append([contents, durability, applied_wear]))
	check(opened.back() == [{"potion_heal": 1.0}, 90.0, 10.0], "The next player receives the authoritative liquid and wear")
	var snapshot := shared._encode(station)
	check(snapshot.contents == station.contents, "The physical item snapshot contains the station liquid")
	snapshot.cargo = true
	shared._apply_replica(100, snapshot)
	var body: PhysicalItem = shared._body(100)
	var replica_visual := body.get_node("RichItemVisual")
	var replica_collision: Shape3D = body.get_node("CollisionShape3D").shape
	snapshot.contents.clear()
	shared._apply_replica(100, snapshot)
	check(body.get_node("RichItemVisual") == replica_visual and body.get_node("CollisionShape3D").shape == replica_collision
			and is_equal_approx(body.mass, empty_mass) and body.contents.is_empty(),
			"Replicated liquid changes update mass without rebuilding geometry")
	session.free()

func make_generator(authority: bool) -> FlatPebbleGenerator:
	var generator := FlatPebbleGenerator.new()
	generator.world_def = WorldDefinition.create_world_a(7321)
	generator.radius = 100.0
	generator._field_area = 20000.0
	generator._rng = RandomNumberGenerator.new()
	generator._rng.seed = 7321
	generator.spawn_ground_pickup_bodies = authority
	return generator

func test_pebbles() -> void:
	var host := make_generator(true)
	var replica := make_generator(false)
	var host_root := Node3D.new()
	var replica_root := Node3D.new()
	root.add_child(host_root)
	root.add_child(replica_root)
	host._spawn_ground_pebbles(host_root)
	replica._spawn_ground_pebbles(replica_root)
	check(host_root.get_node("GroundPickups").get_child_count() > 0 and not replica_root.has_node("GroundPickups"),
			"Only the host generator creates original physical pebbles")
	check(host._placed_positions == replica._placed_positions and host._rng.state == replica._rng.state
			and host.stats.pebbles == replica.stats.pebbles,
			"Skipping client bodies preserves deterministic placements and random state")
	host_root.free()
	replica_root.free()

func run() -> void:
	await test_interest()
	test_brewing_station_lease()
	test_pebbles()
	quit(int(failures > 0))
