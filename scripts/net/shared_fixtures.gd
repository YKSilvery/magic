extends Node

const PLANT_SCENES := {
	"perfect_seed": preload("res://scenes/world/perfect_sapling.tscn"),
	"thorn_seed": preload("res://scenes/world/thorn_sapling.tscn"),
}
const Portal := preload("res://scripts/world/portal_ruin.gd")
const REPAIRED_MESSAGE := "传送门已修复，走入蓝色薄膜选择目的地"
const MECHANISM_VISUAL_RANGE := 32.0
const OUT_OF_REACH := "请选择身旁一块空旷的草地或泥土。"

const DebugSpawn := preload("res://scripts/world/debug_spawn.gd")

var _debug_spawn_count := 0
var _sequence := 0
var _plant_serial := 0
var _pending := {}
var _locks := {}
var _loaded_key := ""
var _world_root_id := 0
var _world_history := {}
var _local_plants := {}
var _ready_sent := {}

func _ready() -> void:
	add_to_group("shared_fixtures")

func _process(_dt: float) -> void:
	var session := get_parent()
	if not session.active():
		_pending.clear()
		_locks.clear()
		_ready_sent.clear()
		return
	_refresh_world()
	if not multiplayer.is_server():
		return
	for lock in _locks.keys():
		if not session.ready_peers.has(_locks[lock].peer):
			_locks.erase(lock)
	for peer in _ready_sent.keys():
		if not session.ready_peers.has(peer):
			_ready_sent.erase(peer)
	for raw_peer in session.ready_peers:
		var peer := int(raw_peer)
		if _ready_sent.get(peer, "") != _loaded_key:
			_send_snapshot(peer)

func is_replica() -> bool:
	return multiplayer.has_multiplayer_peer() and not multiplayer.multiplayer_peer is OfflineMultiplayerPeer and not multiplayer.is_server()

func on_mechanism_changed(mechanism: Node3D) -> void:
	if not get_parent().active() or not multiplayer.is_server():
		return
	_refresh_world()
	var id := _mechanism_key(mechanism)
	var state: int = mechanism.fixture_state()
	_records().mechanisms[id] = state
	for raw_peer in get_parent().ready_peers:
		var peer := int(raw_peer)
		var avatar := _avatar(peer)
		var nearby := avatar != null and avatar.global_position.distance_squared_to(mechanism.global_position) <= MECHANISM_VISUAL_RANGE * MECHANISM_VISUAL_RANGE
		_receive_mechanism.rpc_id(peer, _loaded_key, id, state, nearby)

@rpc("authority", "call_remote", "reliable")
func _receive_mechanism(world_key: String, id: String, state: int, animated: bool) -> void:
	if not get_parent().active() or not is_replica():
		return
	_refresh_world()
	if world_key == _loaded_key:
		_restore_mechanism(id, state, animated)

func _mechanism_key(mechanism: Node3D) -> String:
	return "%s:%s" % [mechanism.kind, _position_key(mechanism.global_position)]

func _restore_mechanism(id: String, state: int, animated: bool) -> void:
	for mechanism in get_tree().get_nodes_in_group("ruin_mechanisms"):
		if _mechanism_key(mechanism) == id:
			mechanism.apply_fixture_state(state, animated)
			return

func request_repair(gate: Portal) -> bool:
	if not get_parent().active():
		return false
	var game = get_parent().game
	_refresh_world()
	var key := _position_key(gate.global_position)
	if _locks.has(key) or _has_pending(key):
		return true
	if not game.inventory.can_pay_portal_repair():
		_notice(gate._cost_text())
		return true
	if multiplayer.is_server():
		var message := gate.repair(game.player, game.inventory)
		_notice(message)
		if gate.is_repaired():
			_commit_repair(key)
	else:
		_submit(key, gate.global_position, null)
	return true

func request_plant(hit: Dictionary, item: ItemInstance) -> bool:
	if not get_parent().active() or not PLANT_SCENES.has(item.item_id):
		return false
	_refresh_world()
	var game = get_parent().game
	if _locks.has("plant") or _has_pending("plant"):
		return true
	if hit.is_empty() or game.collapse_controller.is_position_collapsed(hit.position) or not game.world_controller.can_place_fixture(hit, game.player.global_position):
		_notice(OUT_OF_REACH)
	elif multiplayer.is_server():
		if game.inventory.consume_placed_item(item):
			_commit_plant(hit.position, item.item_id)
			_plant_feedback(item)
	else:
		_submit("plant", hit.position, item)
	return true

func _has_pending(action: String) -> bool:
	return _pending.values().any(func(record): return record.action == action)

func _submit(action: String, point: Vector3, item: ItemInstance) -> void:
	_sequence += 1
	_pending[_sequence] = {"action": action, "item": item}
	_request.rpc_id(1, _loaded_key, _sequence, action, point, item.item_id if item != null else "")

@rpc("any_peer", "call_remote", "reliable")
func _request(world_key: String, sequence: int, action: String, point: Vector3, seed_id: String) -> void:
	if not multiplayer.is_server() or not get_parent().active():
		return
	var peer := multiplayer.get_remote_sender_id()
	_refresh_world()
	var actor := _avatar(peer)
	var accepted: bool = world_key == _loaded_key and get_parent().ready_peers.has(peer) and actor != null and point.is_finite() and not _locks.has(action)
	if accepted and action == "plant":
		var game = get_parent().game
		var mask := PhysicsRayQueryParameters3D.create(point + Vector3.UP * 0.35, point + Vector3.DOWN * 0.35, 1)
		var hit := actor.get_world_3d().direct_space_state.intersect_ray(mask)
		accepted = PLANT_SCENES.has(seed_id) and not hit.is_empty() and not game.collapse_controller.is_position_collapsed(hit.position) and game.world_controller.can_place_fixture(hit, actor.global_position)
		if accepted:
			point = hit.position
	elif accepted:
		var gate := _get_portal(action)
		accepted = gate != null and gate.can_repair_from(actor.global_position)
	if accepted:
		_locks[action] = {"peer": peer, "sequence": sequence, "point": point, "world": world_key, "seed_id": seed_id}
	_authorized.rpc_id(peer, world_key, sequence, accepted)

@rpc("authority", "call_remote", "reliable")
func _authorized(world_key: String, sequence: int, accepted: bool) -> void:
	if not _pending.has(sequence):
		return
	var request: Dictionary = _pending[sequence]
	_pending.erase(sequence)
	_refresh_world()
	if not accepted or world_key != _loaded_key or not get_parent().active():
		_notice(OUT_OF_REACH if request.action == "plant" else "这座传送门暂时无法修复。")
		if accepted:
			_finish.rpc_id(1, sequence, request.action, false)
		return
	var inventory: Inventory = get_parent().game.inventory
	var spent := inventory.consume_placed_item(request.item) if request.action == "plant" else inventory.try_repair_portal()
	_finish.rpc_id(1, sequence, request.action, spent)
	if spent:
		if request.action == "plant":
			_plant_feedback(request.item)
		else:
			_notice(REPAIRED_MESSAGE)

@rpc("any_peer", "call_remote", "reliable")
func _finish(sequence: int, action: String, spent: bool) -> void:
	if not multiplayer.is_server() or not _locks.has(action):
		return
	var reservation: Dictionary = _locks[action]
	if reservation.peer != multiplayer.get_remote_sender_id() or reservation.sequence != sequence:
		return
	_locks.erase(action)
	if spent and reservation.world == _loaded_key:
		if action == "plant":
			_commit_plant(reservation.point, reservation.seed_id)
		else:
			_commit_repair(action)

func _commit_repair(id: String) -> void:
	var gate := _get_portal(id)
	if gate == null:
		return
	gate.apply_repaired()
	_records().portals[id] = true
	_publish()

func _commit_plant(point: Vector3, seed_id := "perfect_seed") -> bool:
	_plant_serial += 1
	var id := "planted-%d" % _plant_serial
	var world: WorldController = _world()
	var sapling := world.spawn_placed_fixture(PLANT_SCENES[seed_id], point)
	if sapling == null:
		return false
	sapling.set_meta("shared_plant_id", id)
	_local_plants[id] = sapling
	_records().plants[id] = {"point": point, "seed_id": seed_id, "mature": false, "remaining": sapling.seconds_to_maturity}
	_publish()
	return true

func on_tree_matured(sapling: StaticBody3D, tree: Node3D) -> void:
	if not get_parent().active() or not multiplayer.is_server() or bool(sapling.get_meta("restoring_fixture", false)):
		return
	_refresh_world()
	var id := String(sapling.get_meta("shared_plant_id", _position_key(sapling.global_position)))
	_records().plants[id] = {"point": sapling.global_position, "seed_id": sapling.seed_id, "mature": true, "remaining": 0.0}
	tree.set_meta("shared_plant_id", id)
	_local_plants[id] = tree
	_publish()

func _publish() -> void:
	for raw_peer in get_parent().ready_peers:
		_send_snapshot(int(raw_peer))

func _send_snapshot(peer: int) -> void:
	var state := _records()
	for gate in get_tree().get_nodes_in_group("portal_ruins"):
		if gate.is_repaired():
			state.portals[_position_key(gate.global_position)] = true
	for sapling in get_tree().get_nodes_in_group("growing_resources"):
		if not sapling.is_queued_for_deletion():
			var id := String(sapling.get_meta("shared_plant_id", _position_key(sapling.global_position)))
			if not state.plants.get(id, {}).get("mature", false):
				state.plants[id] = {"point": sapling.global_position, "seed_id": sapling.seed_id, "mature": false, "remaining": sapling.seconds_to_maturity}
	for mechanism in get_tree().get_nodes_in_group("ruin_mechanisms"):
		var current: int = mechanism.fixture_state()
		if current != 0:
			state.mechanisms[_mechanism_key(mechanism)] = current
	_receive_snapshot.rpc_id(peer, _loaded_key, state)
	_ready_sent[peer] = _loaded_key

@rpc("authority", "call_remote", "reliable")
func _receive_snapshot(world_key: String, state: Dictionary) -> void:
	if not get_parent().active() or multiplayer.is_server():
		return
	_refresh_world()
	if world_key == _loaded_key:
		_restore(state)

# Only the host runs commands. Movable stations and saplings already replicate
# through item and plant state. Fixed debug fixtures are replayed once per world.
func spawn_debug(kind: String, point: Vector3) -> bool:
	if not OS.is_debug_build() or not get_parent().active() or not multiplayer.is_server():
		return false
	_refresh_world()
	if kind in ["sapling", "thorn_sapling"]:
		return _commit_plant(point, "thorn_seed" if kind == "thorn_sapling" else "perfect_seed")
	if not DebugSpawn.create(get_parent().game, kind, point):
		return false
	if kind in ["simple_workbench", "advanced_platform", "alchemy_workbench"]:
		return true
	var entries: Array = _records().debug_spawns
	entries.append([kind, point])
	_debug_spawn_count = entries.size()
	for peer in get_parent().ready_peers:
		_receive_debug_spawn.rpc_id(peer, _loaded_key, entries.size() - 1, kind, point)
	return true

@rpc("authority", "call_remote", "reliable")
func _receive_debug_spawn(key: String, index: int, kind: String, point: Vector3) -> void:
	if not get_parent().active() or multiplayer.is_server():
		return
	_refresh_world()
	if key == _loaded_key and index == _debug_spawn_count and DebugSpawn.create(get_parent().game, kind, point):
		_debug_spawn_count += 1

func _restore(state: Dictionary) -> void:
	var entries: Array = state.get("debug_spawns", [])
	while _debug_spawn_count < entries.size():
		var entry: Array = entries[_debug_spawn_count]
		if not DebugSpawn.create(get_parent().game, entry[0], entry[1]):
			break
		_debug_spawn_count += 1
	for id in state.mechanisms:
		_restore_mechanism(id, state.mechanisms[id], false)
	for id in state.portals:
		var gate := _get_portal(id)
		if gate != null:
			gate.apply_repaired(false)
	var world := _world()
	for id in state.plants:
		var record: Dictionary = state.plants[id]
		var fixture: Node3D = _local_plants.get(id)
		if not is_instance_valid(fixture):
			if _local_plants.has(id):
				# A mature tree removed by harvesting must not respawn.
				continue
			fixture = world.spawn_placed_fixture(PLANT_SCENES.get(record.get("seed_id", "perfect_seed")), record.point)
			if fixture == null:
				continue
			fixture.set_meta("network_replica", not multiplayer.is_server())
			fixture.set_meta("shared_plant_id", id)
			_local_plants[id] = fixture
		if not fixture.is_in_group("growing_resources"):
			continue
		fixture.seconds_to_maturity = record.remaining
		if record.mature:
			fixture.set_meta("restoring_fixture", true)
			var tree := world.grow_planted_resource(fixture)
			if tree != null:
				tree.set_meta("shared_plant_id", id)
				_local_plants[id] = tree

func _refresh_world() -> void:
	var world := _world()
	var key := "%s:%d" % [world.get_current_world_id(), world.get_world_seed()]
	var root_id := world.get_world_items_parent().get_instance_id()
	if key != _loaded_key or root_id != _world_root_id:
		_loaded_key = key
		_world_root_id = root_id
		_debug_spawn_count = 0
		_local_plants.clear()
		_locks.clear()
		_ready_sent.clear()
		if multiplayer.is_server() and _world_history.has(_loaded_key):
			_restore(_world_history[_loaded_key])

func _records() -> Dictionary:
	if not _world_history.has(_loaded_key):
		_world_history[_loaded_key] = {"portals": {}, "plants": {}, "mechanisms": {}, "debug_spawns": []}
	return _world_history[_loaded_key]

func _get_portal(id: String) -> Portal:
	for portal in get_tree().get_nodes_in_group("portal_ruins"):
		if _position_key(portal.global_position) == id:
			return portal
	return null

func _position_key(point: Vector3) -> String:
	return str(Vector3i((point * 100.0).round()))

func _avatar(peer: int) -> Node3D:
	for avatar in get_tree().get_nodes_in_group("network_players"):
		if int(avatar.peer_id) == peer:
			return avatar
	return null

func _world() -> WorldController:
	return get_parent().game.world_controller

func _notice(message: String) -> void:
	if not message.is_empty():
		get_parent().game.hud.show_toast(message)

func _plant_feedback(item: ItemInstance) -> void:
	var game = get_parent().game
	if game._pending_placement == item:
		game._pending_placement = null
	game.audio_synth.play("drop")
	_notice("已放置：" + item.get_def().display_name)
