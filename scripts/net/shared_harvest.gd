extends Node

const CHEST = preload("res://scripts/world/treasure_chest.gd")
const GROUP := "shared_harvest"
const TARGET_GROUPS := [&"resource_nodes", &"harvestable_props", &"fallen_tree_logs", &"treasure_chests", &"ruin_mechanisms", &"dry_thorn_cages"]

var _history: Array[Dictionary] = []
var _received := 0
var _incoming := {}
var _pending: Array[Dictionary] = []
var _connected := false
var _current_world_key := ""
var _requested_world_key := ""

func _ready() -> void:
	add_to_group(GROUP)

func _process(_delta: float) -> void:
	var online := is_online()
	if not online:
		if _connected or not _requested_world_key.is_empty():
			_history.clear()
			_pending.clear()
			_incoming.clear()
			_received = 0
			_current_world_key = ""
			_requested_world_key = ""
		_connected = false
		return
	var session := get_parent()
	var game = session.game if session != null else null
	var world := _world()
	if world != null:
		var wk := _world_key(world)
		if wk != _current_world_key:
			_current_world_key = wk
			_received = 0
			_incoming.clear()
			_pending.clear()
			_requested_world_key = ""
			if multiplayer.is_server():
				_history.clear()
		if not multiplayer.is_server() and session != null and session.active() and game != null and not game.is_generating_world and not bool(game.get("in_prep_lab")) and not wk.is_empty() and _requested_world_key != wk:
			_requested_world_key = wk
			_request_history.rpc_id(1)
	if not _connected:
		_connected = true
	_drain_pending()

func is_online() -> bool:
	var peer := multiplayer.multiplayer_peer
	return peer != null and not peer is OfflineMultiplayerPeer and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED

func request_action(target: Node3D, kind: String, tool: ItemInstance, hit_from: Vector3) -> bool:
	if not is_online():
		return false
	var world := _world()
	if world == null:
		return false
	var tool_info := {}
	if tool != null:
		tool_info = {"id": tool.item_id, "durability": tool.durability, "states": tool.states,
			"coating": tool.get_channel_parts("coating"), "uid": tool.uid}
	var action := {"world": _world_key(world), "key": _key(target), "kind": kind, "tool": tool_info, "from": hit_from}
	if multiplayer.is_server():
		_accept(action, multiplayer.get_unique_id())
	else:
		_request_action.rpc_id(1, action)
	return true

@rpc("any_peer", "call_remote", "reliable")
func _request_action(action: Dictionary) -> void:
	var peer := multiplayer.get_remote_sender_id()
	var session := get_tree().get_first_node_in_group("network_session")
	if not multiplayer.is_server():
		return
	if session != null and (not session.active() or not session.ready_peers.has(peer) or not session.avatars.has(peer)):
		return
	_accept(action, peer)

func _accept(action: Dictionary, claimant: int) -> void:
	var world := _world()
	if world == null or action.get("world") != _world_key(world):
		return
	var key: Variant = action.get("key")
	var kind: Variant = action.get("kind")
	var tool: Variant = action.get("tool")
	if not key is String or not kind is String or not tool is Dictionary:
		return
	if not tool.is_empty():
		if (not tool.get("id") is String or not tool.get("states") is Dictionary
				or not tool.get("coating") is Dictionary or not tool.get("uid") is int
				or not (tool.get("durability") is float or tool.get("durability") is int)
				or not is_finite(float(tool.durability))):
			return
		tool["durability"] = clampf(float(tool.durability), 0.0, 100.0)
		var coating: Dictionary = tool.coating
		for cid in coating:
			var amt: Variant = coating[cid]
			if not cid is String or ItemInstance.Mixture.substance(cid) == null or not (amt is float or amt is int) or not is_finite(float(amt)) or float(amt) <= 0.0 or float(amt) > 20.0:
				return
		var states: Dictionary = tool.states
		for sid in states:
			if not sid is String or not states[sid] is Dictionary:
				return
			var st: Dictionary = states[sid]
			var rem: Variant = st.get("remaining", 0.0)
			var str_v: Variant = st.get("strength", 1.0)
			if not (rem is float or rem is int) or not is_finite(float(rem)) or not (str_v is float or str_v is int) or not is_finite(float(str_v)):
				return
	var target := _find_target(key, kind)
	var hit_from: Variant = action.get("from")
	if not is_instance_valid(target) or not hit_from is Vector3 or not hit_from.is_finite():
		return
	var reach := 12.0 if target is FallenTreeLog else 6.0
	for avatar in get_tree().get_nodes_in_group("network_players"):
		if int(avatar.peer_id) == claimant:
			var dist: float = avatar.global_position.distance_to(hit_from)
			if avatar.has_method("get_payload_position"):
				var payload_pos: Vector3 = avatar.get_payload_position()
				dist = minf(dist, payload_pos.distance_to(hit_from))
			if dist > 3.5:
				return
	if target.global_position.distance_to(hit_from) > reach:
		return
	action.erase("ram")
	action["claimant"] = claimant
	if not _apply(target, action, claimant == multiplayer.get_unique_id()):
		return
	if target.has_meta("shared_plant_id") and (not is_instance_valid(target) or target.is_queued_for_deletion()):
		var fixtures := get_tree().get_first_node_in_group("shared_fixtures")
		if fixtures != null and fixtures.has_method("on_planted_tree_harvested"):
			fixtures.call("on_planted_tree_harvested", String(target.get_meta("shared_plant_id")))
	_publish(action)

func record_enemy_ram(target: ResourceNode, hit_from: Vector3) -> void:
	if not is_online() or not multiplayer.is_server():
		return
	var world := _world()
	if world != null:
		_publish({"world": _world_key(world), "key": _key(target), "kind": "resource",
			"from": hit_from, "claimant": 0, "ram": true})

func _publish(action: Dictionary) -> void:
	_history.append(action.duplicate(true))
	_receive_action.rpc(_history.size(), action)

@rpc("any_peer", "call_remote", "reliable")
func _request_history() -> void:
	var world := _world()
	if multiplayer.is_server() and world != null:
		# Changes made before hosting (including loaded saves) are absent from the action log.
		var emptied := PackedStringArray()
		for tree: HarvestableProp in get_tree().get_nodes_in_group("backpack_trees"):
			if tree.hanging_backpack == null:
				emptied.append(_key(tree))
		var opened := PackedStringArray()
		for chest in get_tree().get_nodes_in_group("treasure_chests"):
			if chest is CHEST and chest.is_open:
				opened.append(_key(chest))
		_receive_history.rpc_id(multiplayer.get_remote_sender_id(), _history, _world_key(world), emptied, opened, world.outer_resource_delta())

@rpc("authority", "call_remote", "reliable")
func _receive_history(history: Array[Dictionary], world_key: String, emptied: PackedStringArray, opened: PackedStringArray, outer_resources: Dictionary) -> void:
	if _world() != null and world_key == _world_key(_world()):
		for tree: HarvestableProp in get_tree().get_nodes_in_group("backpack_trees"):
			if _key(tree) in emptied:
				tree.release_backpack(false)
		for chest in get_tree().get_nodes_in_group("treasure_chests"):
			if chest is CHEST and not chest.is_open and _key(chest) in opened:
				chest.restore_opened_state()
	for i in history.size():
		_receive_action(i + 1, history[i], false)
	# The snapshot includes hits from both before and after hosting began.
	if _world() != null and world_key == _world_key(_world()):
		_world().restore_outer_resources(outer_resources)

@rpc("authority", "call_remote", "reliable")
func _receive_action(sequence: int, action: Dictionary, award := true) -> void:
	if sequence <= _received or _incoming.has(sequence):
		return
	_incoming[sequence] = {"action": action, "award": award}
	while _incoming.has(_received + 1):
		_received += 1
		_pending.append(_incoming[_received])
		_incoming.erase(_received)
	_drain_pending()

func _drain_pending() -> void:
	var world := _world()
	if world == null:
		return
	var current := _world_key(world)
	for pending in _pending.duplicate():
		var action: Dictionary = pending.action
		if action.world != current:
			continue
		var target := _find_target(action.key, action.kind)
		if target != null and not (target is FallenTreeLog and target.is_falling) and (action.kind != "mechanism" or target.revealed):
			_apply(target, action, pending.award and int(action.claimant) == multiplayer.get_unique_id(), pending.award)
			_pending.erase(pending)

func _apply(target: Node3D, action: Dictionary, award: bool, live := true) -> bool:
	if target is CHEST:
		# History replay (late join) jumps straight to the dissolved chest.
		if not live:
			if not target.is_open:
				target.restore_opened_state()
			return true
		var shared := get_tree().get_first_node_in_group("shared_items")
		if shared != null and shared.is_online():
			return target.open_chest(live and multiplayer.is_server(), int(action.claimant))
		return target.open_chest(award)
	if target is ResourceNode and action.get("ram", false):
		return InteractionResolver.resolve(target, {"impact": ResourceNode.RAM_IMPACT}, {"ram": true, "hit_from": action.from}) is Dictionary
	var tool_info: Dictionary = action.get("tool", {})
	var tool: ItemInstance
	if not tool_info.is_empty():
		var id := String(tool_info.get("id", ""))
		var definition := ItemDatabase.get_item(id)
		if definition != null:
			tool = ItemInstance.new(id, 1, float(tool_info.get("durability", 0.0)), {},
				tool_info.get("states", {}), {"coating": tool_info.get("coating", {})})
	var controller := get_tree().get_first_node_in_group("world_loot_spawners") as InteractionController
	return controller != null and controller.apply_shared_harvest(target, action.from, tool, int(tool_info.get("uid", 0)), award, live)

func _world() -> WorldController:
	return get_tree().get_first_node_in_group("world_controller") as WorldController

func _world_key(world: WorldController) -> String:
	return "%s/%d" % [world.get_current_world_id(), world.get_world_seed()]

func _key(target: Node3D) -> String:
	if target.has_meta("shared_plant_id"):
		return String(target.get_meta("shared_plant_id"))
	var at := target.global_position
	if target is FallenTreeLog:
		return String(target.name)
	return "%d/%d/%d" % [roundi(at.x * 100.0), roundi(at.y * 100.0), roundi(at.z * 100.0)]

func _find_target(key: String, kind: String) -> Node3D:
	var group_index := ["resource", "prop", "log", "chest", "mechanism", "thorn_cage"].find(kind)
	if group_index < 0:
		return null
	for candidate in get_tree().get_nodes_in_group(TARGET_GROUPS[group_index]):
		if candidate is Node3D and not candidate.is_queued_for_deletion() and (kind != "chest" or candidate is CHEST) and _key(candidate) == key:
			return candidate
	return null
