extends SceneTree

const Session := preload("res://scripts/net/coop_session.gd")
const RemoteSlime := preload("res://scripts/net/remote_slime.gd")

class ActiveRoom:
	extends Node
	var game: Node
	var avatars := {}
	func active() -> bool:
		return true

class GameFixture:
	extends Node3D
	var player := Node3D.new()

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	print("PASS " if ok else "FAIL ", message)
	if not ok:
		failures += 1

func run() -> void:
	var game := GameFixture.new()
	root.add_child(game)
	game.add_child(game.player)
	var room := ActiveRoom.new()
	room.game = game
	room.add_to_group("network_session")
	game.add_child(room)

	var tracker := CargoTracker.new()
	var inventory := Inventory.new()
	var stats := SlimeStats.new()
	var base := PersistentBase.new()
	var warp := WarpController.new()
	for node in [tracker, inventory, stats, base, warp]:
		game.add_child(node)
	inventory.setup(stats)
	inventory.add_item("mat_crystal", 1)
	base.core_fuel_units = 20.0

	var crew := RemoteSlime.new()
	var ashore := RemoteSlime.new()
	for avatar in [crew, ashore]:
		game.add_child(avatar)
	room.avatars = {2: crew, 3: ashore}
	var remote_body := Session._unpack_mass(Session._pack_mass(61.232))
	var remote_pack := Session._unpack_mass(Session._pack_mass(4.361))
	crew.pose(Vector3(0.0, 0.2, 0.8), remote_body, 0.0, remote_pack)
	ashore.pose(Vector3(8.0, 0.2, 0.8), 110.0, 0.0, 11.0)
	var payload := tracker.compute_payload(stats, inventory, base.core_fuel_units)
	check(is_equal_approx(remote_body, 61.232) and is_equal_approx(remote_pack, 4.361), "Pose preserves body and equipment mass to gram precision")
	check(payload.aboard_count == 2 and is_equal_approx(payload.body_mass, 161.232)
			and is_equal_approx(payload.carried_mass, 6.361), "Payload sums both aboard players and their packed items only")
	check(is_equal_approx(payload.total_L, 172.593) and payload.required_F == 7, "Shared cargo determines the next fuel unit")

	crew.pose(Vector3(2.5, 0.2, 0.8), remote_body, 0.0, remote_pack)
	check(tracker.is_point_inside_ship(crew.global_position) and not tracker.is_player_inside_ship(crew),
			"Boarding uses the reported position before visual interpolation")
	crew.pose(Vector3(0.0, 0.2, 0.8), remote_body, 0.0, remote_pack)

	warp.setup(base, Node3D.new(), tracker, null, game.player, stats, inventory, null, null)
	game.add_child(warp.persistent_cargo)
	var result := warp.start_warp()
	check(result.ok and result.fuel_spent == 7 and is_equal_approx(base.core_fuel_units, 13.0),
			"The host deducts the full crew fuel cost once")
	room.remove_from_group("network_session")
	payload = tracker.compute_payload(stats, inventory, base.core_fuel_units)
	check(payload.aboard_count == 1 and is_equal_approx(payload.body_mass, 100.0)
			and is_equal_approx(payload.carried_mass, 2.0) and payload.required_F == 6, "Solo payload keeps the existing formula")
	game.free()
	quit(int(failures > 0))
