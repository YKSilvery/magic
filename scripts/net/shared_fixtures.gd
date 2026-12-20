extends Node

const Spring = preload("res://scripts/world/liquid_spring.gd")
const PLANT_SCENES := {
	"perfect_seed": preload("res://scenes/world/perfect_sapling.tscn"),
	"thorn_seed": preload("res://scenes/world/thorn_sapling.tscn"),
}
const Portal := preload("res://scripts/world/portal_ruin.gd")
const Experimental := preload("res://scripts/world/experimental_altar.gd")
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
var _last_immersion := {}
var _world_root_id := 0
var _world_history := {}
var _local_plants := {}
var _ready_sent := {}
var _was_active := false
var _watched_cages := {}
var _burning_cages := {}
var _disturbed_cages := {}

func _ready() -> void:
	add_to_group("shared_fixtures")

func clear_run_history() -> void:
	_world_history.clear()
	_ready_sent.clear()
	_debug_spawn_count = 0

func _process(_dt: float) -> void:
	var session := get_parent()
	if not session.active():
		_pending.clear()
		_last_immersion.clear()
		_locks.clear()
		_ready_sent.clear()
		if _was_active:
			_world_history.clear()
			_local_plants.clear()
			_watched_cages.clear()
			_burning_cages.clear()
			_disturbed_cages.clear()
			_loaded_key = ""
			_world_root_id = 0
			_debug_spawn_count = 0
		_was_active = false
		return
	_was_active = true
	if session.game.prep_lab_return_pending:
		return
	_refresh_world()
	_poll_thorn_cages()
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
	return get_parent().active() and not multiplayer.is_server()

func request_immersion(plan: Dictionary, units: float) -> void:
	if not is_replica() or _loaded_key.is_empty() or _has_pending("immersion"):
		return
	_sequence += 1
	_pending[_sequence] = {"action": "immersion", "plan": plan, "root": _world_root_id}
	_request_immersion.rpc_id(1, _loaded_key, _sequence, units)

@rpc("any_peer", "call_remote", "reliable")
func _request_immersion(key: String, sequence: int, units: float) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not get_parent().ready_peers.has(peer):
		return
	var sample := {}
	var actor := _avatar(peer)
	var now := Engine.get_physics_frames()
	var interval := floori(Inventory.IMMERSION_INTERVAL * Engine.physics_ticks_per_second)
	if key == _loaded_key and is_instance_valid(actor) and actor.visible and not get_parent().game.is_generating_world \
			and now - int(_last_immersion.get(peer, -interval)) >= interval - 1 and is_finite(units) and units > 0.0:
		var point := actor.global_position
		if _world().get_spring_at(point) != null:
			_last_immersion[peer] = now
			var max_units := 4 * Inventory.IMMERSION_INTERVAL * Inventory.IMMERSION_UNITS_PER_SECOND
			sample = _world().draw_map_liquid(point, minf(max_units, units))
	_receive_immersion.rpc_id(peer, key, sequence, sample)

@rpc("authority", "call_remote", "reliable")
func _receive_immersion(key: String, sequence: int, sample: Dictionary) -> void:
	var request: Dictionary = _pending.get(sequence, {})
	if request.get("action") != "immersion":
		return
	_pending.erase(sequence)
	if key == _loaded_key and request.root == _world_root_id and not get_parent().game.is_generating_world:
		get_parent().game.inventory.fill_immersed(request.plan, sample)

func on_spring_changed(spring: Node3D) -> void:
	if not get_parent().active() or not multiplayer.is_server():
		return
	_refresh_world()
	var change := {String(spring.name): spring.snapshot()}
	for peer in get_parent().ready_peers:
		_receive_spring.rpc_id(int(peer), _loaded_key, change)


@rpc("authority", "call_remote", "reliable")
func _receive_spring(world_key: String, change: Dictionary) -> void:
	if not is_replica():
		return
	_refresh_world()
	if world_key == _loaded_key:
		Spring.restore_all(get_tree(), change, false)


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

# Reserve on payment, not on opening the panel. A paid draw can be picked
# up at another altar, so only the owner may retire the original prototype.
func request_exchange(altar: Experimental, item: String) -> bool:
	if not get_parent().active():
		return false
	_refresh_world()
	var key := altar.site_id()
	if _locks.has(key) or _has_pending(key) or not altar.reserved_by.is_empty():
		_notice("这座祭坛已有待领取的构件。")
	elif multiplayer.is_server():
		get_parent().game.research_ui.begin_exchange(altar, item, "local")
	else:
		_sequence += 1
		_pending[_sequence] = {"action": key, "module": item}
		_request.rpc_id(1, _loaded_key, _sequence, key, altar.global_position, "")
	return true

func on_exchange_claimed(altar: Experimental) -> void:
	if not get_parent().active():
		return
	_refresh_world()
	if multiplayer.is_server():
		_broadcast_spent(altar.site_id())
	else:
		_claim_exchange.rpc_id(1, _loaded_key, altar.site_id())

@rpc("any_peer", "call_remote", "reliable")
func _claim_exchange(world_key: String, site: String) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not get_parent().ready_peers.has(peer) or world_key != _loaded_key:
		return
	var altar := Experimental.find_site(get_tree(), site) as Experimental
	if altar != null and altar.reserved_by == get_parent().peer_save_key(peer):
		altar.consume()
		_broadcast_spent(site)

func _broadcast_spent(site: String) -> void:
	for peer in get_parent().ready_peers:
		_receive_spent.rpc_id(peer, _loaded_key, site)

@rpc("authority", "call_remote", "reliable")
func _receive_spent(world_key: String, site: String) -> void:
	if world_key == _loaded_key:
		var altar := Experimental.find_site(get_tree(), site) as Experimental
		if altar != null:
			altar.consume()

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
	var lock_key := "plant:%d" % peer if action == "plant" else action
	var accepted: bool = world_key == _loaded_key and get_parent().ready_peers.has(peer) and actor != null and point.is_finite() and not _locks.has(lock_key)
	if accepted and action == "plant":
		var game = get_parent().game
		var mask := PhysicsRayQueryParameters3D.create(point + Vector3.UP * 0.35, point + Vector3.DOWN * 0.35, 1)
		var hit := actor.get_world_3d().direct_space_state.intersect_ray(mask)
		accepted = PLANT_SCENES.has(seed_id) and not hit.is_empty() and not game.collapse_controller.is_position_collapsed(hit.position) and game.world_controller.can_place_fixture(hit, actor.global_position)
		if accepted:
			point = hit.position
	elif accepted and action.begins_with("altar:"):
		var altar := Experimental.find_site(get_tree(), action) as Experimental
		accepted = altar != null and altar.reserved_by.is_empty() and altar.available_to(actor)
	elif accepted:
		var gate := _get_portal(action)
		accepted = gate != null and gate.can_repair_from(actor.global_position)
	if accepted:
		_locks[lock_key] = {"peer": peer, "sequence": sequence, "point": point, "world": world_key, "seed_id": seed_id}
	_authorized.rpc_id(peer, world_key, sequence, accepted)

@rpc("authority", "call_remote", "reliable")
func _authorized(world_key: String, sequence: int, accepted: bool) -> void:
	if not _pending.has(sequence):
		return
	var request: Dictionary = _pending[sequence]
	_pending.erase(sequence)
	_refresh_world()
	if request.has("module"):
		if not accepted:
			_notice("这座实验祭坛暂时无法使用。")
			return
		var altar := Experimental.find_site(get_tree(), request.action) as Experimental
		var paid: bool = world_key == _loaded_key and altar != null and get_parent().active() \
			and get_parent().game.research_ui.begin_exchange(altar, request.module, "local")
		_finish.rpc_id(1, sequence, request.action, paid)
		return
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
	var peer := multiplayer.get_remote_sender_id()
	var lock_key := "plant:%d" % peer if action == "plant" else action
	if not multiplayer.is_server() or not _locks.has(lock_key):
		return
	var reservation: Dictionary = _locks[lock_key]
	if reservation.peer != peer or reservation.sequence != sequence:
		return
	_locks.erase(lock_key)
	if spent and reservation.world == _loaded_key:
		if action == "plant":
			_commit_plant(reservation.point, reservation.seed_id)
		elif action.begins_with("altar:"):
			var altar := Experimental.find_site(get_tree(), action) as Experimental
			if altar != null:
				altar.reserved_by = get_parent().peer_save_key(peer)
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

func on_planted_tree_harvested(id: String) -> void:
	if not get_parent().active() or not multiplayer.is_server() or id.is_empty():
		return
	_refresh_world()
	var plants: Dictionary = _records().plants
	if plants.has(id):
		plants[id]["harvested"] = true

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
	var lanterns: Dictionary = state.get("lanterns", {})
	state["lanterns"] = lanterns
	for lantern in get_tree().get_nodes_in_group("waystone_lanterns"):
		if is_instance_valid(lantern) and not lantern.is_queued_for_deletion():
			if (lantern.has_method("is_lit") and bool(lantern.call("is_lit"))) or bool(lantern.get_meta("waystone_was_lit", false)):
				lanterns[_position_key(lantern.global_position)] = true
	# Spring volume changes continuously, so never store a stale copy in history.
	var payload := state.duplicate()
	var spent: Array[String] = []
	for tent in get_tree().get_nodes_in_group("spent_altar_tents"):
		spent.append(_position_key(tent.global_position))
	payload["spent_altars"] = spent
	payload["springs"] = Spring.capture_all(get_tree())
	_receive_snapshot.rpc_id(peer, _loaded_key, payload)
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
	if kind in ["simple_workbench", "advanced_platform", "alchemy_workbench", "distiller"]:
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
	for tent in get_tree().get_nodes_in_group("altar_tents"):
		if _position_key(tent.global_position) in state.get("spent_altars", []):
			tent.get_node("ExperimentalAltar").consume(false)
	if state.has("springs"):
		Spring.restore_all(get_tree(), state.springs)
	var entries: Array = state.get("debug_spawns", [])
	while _debug_spawn_count < entries.size():
		var entry: Array = entries[_debug_spawn_count]
		if not DebugSpawn.create(get_parent().game, entry[0], entry[1]):
			break
		_debug_spawn_count += 1
	for id in state.mechanisms:
		_restore_mechanism(id, state.mechanisms[id], false)
	var thorn_cages: Dictionary = state.get("thorn_cages", {})
	for id in thorn_cages:
		var entry: Dictionary = thorn_cages[id]
		_apply_thorn_cage_state(String(id), String(entry.get("state", "cleared")), bool(entry.get("by_fire", false)), true)
	for id in state.portals:
		var gate := _get_portal(id)
		if gate != null:
			gate.apply_repaired(false)
	var lanterns: Dictionary = state.get("lanterns", {})
	for id in lanterns:
		if not bool(lanterns[id]):
			continue
		var lantern := _find_lantern(String(id))
		if lantern != null:
			lantern.set_meta("waystone_was_lit", true)
			if lantern.has_method("set_lit_state_silent"):
				lantern.call("set_lit_state_silent", true)
	var world := _world()
	for id in state.plants:
		var record: Dictionary = state.plants[id]
		if bool(record.get("harvested", false)):
			continue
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
		_last_immersion.clear()
		for seq in _pending.keys():
			if _pending[seq].action == "immersion":
				_pending.erase(seq)
		_loaded_key = key
		_world_root_id = root_id
		_debug_spawn_count = 0
		_local_plants.clear()
		_watched_cages.clear()
		_burning_cages.clear()
		_disturbed_cages.clear()
		_locks.clear()
		_ready_sent.clear()
		if multiplayer.is_server() and _world_history.has(_loaded_key):
			_restore(_world_history[_loaded_key])

func _records() -> Dictionary:
	if not _world_history.has(_loaded_key):
		_world_history[_loaded_key] = {"portals": {}, "plants": {}, "mechanisms": {}, "thorn_cages": {}, "lanterns": {}, "debug_spawns": []}
	return _world_history[_loaded_key]

func request_light_lantern(lantern: Node3D) -> bool:
	if not get_parent().active():
		return false
	if lantern == null or not is_instance_valid(lantern) or lantern.is_queued_for_deletion():
		return true
	_refresh_world()
	var key := _position_key(lantern.global_position)
	if multiplayer.is_server():
		_server_handle_light_lantern(1, _loaded_key, key)
	else:
		_rpc_request_light_lantern.rpc_id(1, _loaded_key, key)
	return true

@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_light_lantern(world_key: String, key: String) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not get_parent().active() or not get_parent().ready_peers.has(peer):
		return
	_server_handle_light_lantern(peer, world_key, key)

func _server_handle_light_lantern(actor_peer: int, world_key: String, key: String) -> void:
	_refresh_world()
	if world_key != _loaded_key:
		return
	var lantern := _find_lantern(key)
	if lantern == null:
		return
	if lantern.has_method("is_collapsed") and bool(lantern.call("is_collapsed")):
		return
	var actor_node: Node3D = null
	if actor_peer == 1:
		actor_node = get_parent().game.player
	else:
		actor_node = _avatar(actor_peer)
		if actor_node == null:
			return
		var reach := GameConfig.INTERACT_DISTANCE + float(lantern.get_meta("interact_radius_bonus", 0.0)) + 4.5
		var offset := actor_node.global_position - lantern.global_position
		if Vector2(offset.x, offset.z).length() > reach:
			return
	var records := _records()
	var lanterns: Dictionary = records.get("lanterns", {})
	records["lanterns"] = lanterns
	var already_lit: bool = bool(lanterns.get(key, false)) or (lantern.has_method("is_lit") and bool(lantern.call("is_lit")))
	var first_time := not already_lit
	lanterns[key] = true
	lantern.set_meta("waystone_was_lit", true)
	var result: Dictionary = {}
	if lantern.has_method("light_lantern"):
		result = lantern.call("light_lantern", actor_node, true, 1 if first_time else 0)
	var variant := String(result.get("variant", lantern.get("lantern_variant")))
	for raw_peer in get_parent().ready_peers:
		var peer := int(raw_peer)
		_rpc_receive_light_lantern.rpc_id(peer, _loaded_key, key, actor_peer, first_time, variant)
	var game = get_parent().game
	if game != null and game.has_method("on_waystone_lantern_lit_synced"):
		game.call("on_waystone_lantern_lit_synced", lantern, first_time, variant, actor_peer == 1, true)

@rpc("authority", "call_remote", "reliable")
func _rpc_receive_light_lantern(world_key: String, key: String, actor_peer: int, first_time: bool, variant: String) -> void:
	if not get_parent().active() or multiplayer.is_server():
		return
	_refresh_world()
	if world_key != _loaded_key:
		return
	var lantern := _find_lantern(key)
	if lantern == null:
		return
	var is_actor := (actor_peer == multiplayer.get_unique_id())
	var actor_node: Node3D = get_parent().game.player if is_actor else _avatar(actor_peer)
	lantern.set_meta("waystone_was_lit", true)
	if lantern.has_method("light_lantern"):
		lantern.call("light_lantern", actor_node, true, 1 if first_time else 0)
	var game = get_parent().game
	if game != null and game.has_method("on_waystone_lantern_lit_synced"):
		game.call("on_waystone_lantern_lit_synced", lantern, first_time, variant, is_actor, false)

func _find_lantern(key: String) -> Node3D:
	for lantern in get_tree().get_nodes_in_group("waystone_lanterns"):
		if is_instance_valid(lantern) and not lantern.is_queued_for_deletion() and _position_key(lantern.global_position) == key:
			return lantern
	return null

func _poll_thorn_cages() -> void:
	for cage in get_tree().get_nodes_in_group("dry_thorn_cages"):
		if not is_instance_valid(cage) or cage.is_queued_for_deletion():
			continue
		var iid := cage.get_instance_id()
		if not _watched_cages.has(iid):
			var key := _position_key(cage.global_position)
			_watched_cages[iid] = key
			if cage.has_signal("cleared") and not cage.cleared.is_connected(_on_thorn_cage_cleared):
				cage.cleared.connect(_on_thorn_cage_cleared.bind(key))
		# First hit/ignition on a pillar-guarded cage wakes the linked pillar on every peer.
		if bool(cage.get("was_disturbed")) and not _disturbed_cages.has(iid):
			_disturbed_cages[iid] = true
			if not bool(cage.get_meta("network_disturbed", false)) and not bool(cage.get_meta("network_clearing", false)):
				var dkey: String = _watched_cages[iid]
				if multiplayer.is_server():
					_commit_thorn_cage(dkey, "disturbed", false, 1)
				else:
					_request_thorn_cage.rpc_id(1, _loaded_key, dkey, "disturbed", false)
		if bool(cage.get("is_burning")) and not _burning_cages.has(iid) and not bool(cage.get_meta("network_clearing", false)):
			_burning_cages[iid] = true
			var key: String = _watched_cages[iid]
			if multiplayer.is_server():
				_commit_thorn_cage(key, "burning", true, 1)
			else:
				_request_thorn_cage.rpc_id(1, _loaded_key, key, "burning", true)

func _on_thorn_cage_cleared(cage: Node3D, by_fire: bool, key: String) -> void:
	if not get_parent().active():
		return
	var iid := cage.get_instance_id()
	_watched_cages.erase(iid)
	_burning_cages.erase(iid)
	_disturbed_cages.erase(iid)
	_refresh_world()
	if multiplayer.is_server():
		if bool(cage.get_meta("network_clearing", false)):
			_records().thorn_cages[key] = {"state": "cleared", "by_fire": by_fire}
			return
		_commit_thorn_cage(key, "cleared", by_fire, 1)
	elif not bool(cage.get_meta("network_clearing", false)) and not by_fire:
		_request_thorn_cage.rpc_id(1, _loaded_key, key, "cleared", false)

func _commit_thorn_cage(key: String, state: String, by_fire: bool, origin_peer: int) -> void:
	var cages: Dictionary = _records().thorn_cages
	var prev: Dictionary = cages.get(key, {})
	if prev.get("state") == "cleared":
		return
	# "disturbed" never overrides a later burning/cleared record (restore treats those as cleared).
	if state == "disturbed" and not prev.is_empty():
		return
	cages[key] = {"state": state, "by_fire": by_fire}
	for raw_peer in get_parent().ready_peers:
		var peer := int(raw_peer)
		if peer == origin_peer:
			continue
		_receive_thorn_cage.rpc_id(peer, _loaded_key, key, state, by_fire)

@rpc("any_peer", "call_remote", "reliable")
func _request_thorn_cage(world_key: String, key: String, state: String, by_fire: bool) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not get_parent().active() or not get_parent().ready_peers.has(peer):
		return
	if state != "burning" and state != "cleared" and state != "disturbed":
		return
	_refresh_world()
	if world_key != _loaded_key:
		return
	var actor := _avatar(peer)
	if actor == null:
		return
	var cage := _find_thorn_cage(key)
	if cage == null:
		return
	var dist: float = actor.global_position.distance_to(cage.global_position)
	if actor.has_method("get_payload_position"):
		var payload_pos: Vector3 = actor.get_payload_position()
		dist = minf(dist, payload_pos.distance_to(cage.global_position))
	if dist > 48.0:
		return
	_apply_thorn_cage_state(key, state, by_fire, false)
	_commit_thorn_cage(key, state, by_fire, peer)

@rpc("authority", "call_remote", "reliable")
func _receive_thorn_cage(world_key: String, key: String, state: String, by_fire: bool) -> void:
	if not get_parent().active() or multiplayer.is_server():
		return
	_refresh_world()
	if world_key == _loaded_key:
		_apply_thorn_cage_state(key, state, by_fire, false)

func _apply_thorn_cage_state(key: String, state: String, by_fire: bool, silent: bool) -> void:
	var cage := _find_thorn_cage(key)
	if cage == null:
		return
	if state == "disturbed":
		# Only a live replica wakes the pillar; history restore leaves the cage untouched.
		if not silent and cage.has_method("notify_disturbed"):
			cage.set_meta("network_disturbed", true)
			cage.notify_disturbed()
		return
	cage.set_meta("network_clearing", true)
	if state == "burning" and not silent:
		if cage.has_method("ignite_burn"):
			cage.ignite_burn()
	else:
		if cage.has_method("_finish_cleared"):
			cage._finish_cleared(by_fire or silent)

func _find_thorn_cage(key: String) -> Node3D:
	for cage in get_tree().get_nodes_in_group("dry_thorn_cages"):
		if is_instance_valid(cage) and not cage.is_queued_for_deletion() and _position_key(cage.global_position) == key:
			return cage
	return null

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
