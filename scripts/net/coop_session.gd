extends Node

signal peer_ready(peer_id: int)
signal peer_left(peer_id: int)
signal restored_player_state_received(state: Dictionary)
signal chat_message_received(sender_name: String, text: String, is_system: bool, sender_color: Color)
signal waypoints_changed()

const HuntLoot := preload("res://scripts/data/hunt_loot.gd")
const Avatar := preload("res://scripts/net/remote_slime.gd")
const Bolt := preload("res://scripts/world/wand_bolt.gd")
const SERVICES := {
	"Harvest": preload("res://scripts/net/shared_harvest.gd"),
	"Enemies": preload("res://scripts/net/shared_enemies.gd"),
	"Base": preload("res://scripts/net/shared_base.gd"),
	"Fixtures": preload("res://scripts/net/shared_fixtures.gd"),
	"Items": preload("res://scripts/net/shared_items.gd"),
}
const PORT := 24861
const POSE_INTERVAL := 0.05
const CAST_ARRIVAL_TOLERANCE_MS := 100
const POSE_FIELDS := 10
const MASS_UNIT := 0.001
const PROFILE_SETTINGS_PATH := "user://settings.cfg"
const DEFAULT_NICKNAME := "史莱姆"
const MAX_NICKNAME_LENGTH := 16
const MAX_CHAT_LENGTH := 160
const SYSTEM_CHAT_COLOR := Color("#e8c282")
var game: GameRoot
var avatars := {}
var ready_peers := {}
var _peer_colors := {}
var _peer_names: Dictionary = {}
var _peer_uids: Dictionary = {}
var _saved_peer_states: Dictionary = {}
var _restored_peers: Dictionary = {}
var _peer_waypoints := {}
var _announced_join_peers := {}
var local_nickname: String = DEFAULT_NICKNAME
var local_player_uid: String = ""
var _hand_ids: Array[String] = []
var _joined := false
var _is_hosting := false
var _world_transfer_pending := false
var _run_id := 0
var _last_wiped_run := -1
var _dead_in_run := {}
var _elapsed := 0.0
var _last_pose := PackedInt32Array()
var _pose_seq := 0
var _last_pose_seq_by_peer := {}
var _last_recv_pose_seq := {}
var _heartbeat := 0.0
var _clock_tick := 0.0
var _next_cast_at_ms := {}

func _ready() -> void:
	game = get_parent()
	local_nickname = _load_local_nickname()
	local_player_uid = _load_or_create_player_uid()
	_hand_ids = ItemDatabase.get_all_item_ids()
	_hand_ids.sort()
	_hand_ids.push_front("")
	add_to_group("network_session")
	add_to_group("network_wand")
	for service_name: String in SERVICES:
		var service: Node = SERVICES[service_name].new()
		service.name = service_name
		add_child(service)
	multiplayer.peer_connected.connect(_connected)
	multiplayer.peer_disconnected.connect(_remove)
	multiplayer.connection_failed.connect(_failed)
	multiplayer.server_disconnected.connect(_failed)
	if game != null and is_instance_valid(game.player) and game.player.has_signal("attack_anim_played"):
		if not game.player.attack_anim_played.is_connected(notify_local_attack_anim):
			game.player.attack_anim_played.connect(notify_local_attack_anim)
	game.day_night_controller.time_controls_changed.connect(_broadcast_clock)
	game.recipe_unlock_manager.first_win.connect(_share_first_win)

func _share_first_win(enemy: String, _learned: Array[String]) -> void:
	if is_host():
		for peer in ready_peers:
			_sync_first_win.rpc_id(peer, _run_id, enemy, false)

@rpc("authority", "call_remote", "reliable")
func _sync_first_win(run_id: int, enemy: String, silent: bool) -> void:
	if run_id != _run_id or game.in_prep_lab:
		return
	RecipeUnlockManager.claim_first_win(enemy, silent)

func has_room() -> bool:
	return multiplayer.multiplayer_peer is ENetMultiplayerPeer

func active() -> bool:
	return _joined and multiplayer.has_multiplayer_peer() and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED

func is_multiplayer() -> bool:
	return active()

func is_host() -> bool:
	return active() and multiplayer.is_server()

func is_client() -> bool:
	return active() and not multiplayer.is_server()

func get_connected_peer_ids() -> Array[int]:
	var ids: Array[int] = []
	for raw_id in ready_peers:
		ids.append(int(raw_id))
	ids.sort()
	return ids

func peer_save_key(peer_id: int) -> String:
	return "guest:" + str(_peer_uids.get(peer_id, "peer_%d" % peer_id))

func get_peer_state(peer_id: int) -> Dictionary:
	var avatar: Avatar = avatars.get(peer_id)
	if not is_instance_valid(avatar):
		return {}
	return {
		"peer_id": peer_id,
		"position": avatar.destination,
		"yaw": avatar._movement_yaw,
		"body_mass": avatar.body_mass,
		"carried_mass": avatar.carried_mass,
		"burning": avatar._burning,
		"held_item_id": avatar.held_item.item_id if avatar.held_item != null else "",
		"is_dead": avatar.is_dead,
	}

func get_all_peer_states() -> Dictionary:
	var states := {}
	for peer_id in get_connected_peer_ids():
		var state := get_peer_state(peer_id)
		if not state.is_empty():
			states[peer_id] = state
	return states

func get_alive_spectate_peers() -> Array[int]:
	var alive: Array[int] = []
	for raw_id in avatars:
		var pid := int(raw_id)
		var av = avatars[raw_id]
		if not _dead_in_run.has(pid) and is_instance_valid(av) and av.is_alive():
			alive.append(pid)
	alive.sort()
	return alive

func clear_saved_peer_states() -> void:
	_saved_peer_states.clear()
	_restored_peers.clear()

func export_saved_peer_states() -> Dictionary:
	return _saved_peer_states.duplicate(true)

func import_saved_peer_states(states: Dictionary) -> void:
	_saved_peer_states = states.duplicate(true)
	_restored_peers.clear()

func submit_local_player_state(state: Dictionary) -> void:
	if active() and is_client() and not game.in_prep_lab and not game.is_generating_world and not game.prep_lab_return_pending:
		_submit_player_state.rpc_id(1, get_local_player_uid(), state)

@rpc("any_peer", "call_remote", "reliable")
func _submit_player_state(player_uid: String, state: Dictionary) -> void:
	if not multiplayer.is_server() or not active() or game.in_prep_lab or game.prep_lab_return_pending:
		return
	var sender := multiplayer.get_remote_sender_id()
	if not ready_peers.has(sender) or not (state is Dictionary):
		return
	var uid := player_uid.strip_edges().left(48)
	if uid.is_empty():
		uid = String(_peer_uids.get(sender, "")).strip_edges().left(48)
	if uid.is_empty():
		uid = "peer_%d" % sender
	_peer_uids[sender] = uid
	var merged: Dictionary = state.duplicate(true)
	var prev_raw: Variant = _saved_peer_states.get(uid, {})
	if prev_raw is Dictionary and not merged.has("exploration_map"):
		if prev_raw.has("exploration_map"):
			merged["exploration_map"] = prev_raw["exploration_map"].duplicate(true) if prev_raw["exploration_map"] is Dictionary else prev_raw["exploration_map"]
		if prev_raw.has("exploration_world_id"):
			merged["exploration_world_id"] = prev_raw["exploration_world_id"]
		if prev_raw.has("exploration_world_seed"):
			merged["exploration_world_seed"] = prev_raw["exploration_world_seed"]
	_saved_peer_states[uid] = merged

func send_restored_player_state(peer_id: int, state: Dictionary) -> bool:
	if not is_host() or not ready_peers.has(peer_id) or state.is_empty():
		return false
	_receive_restored_player_state.rpc_id(peer_id, state.duplicate(true))
	return true

@rpc("authority", "call_remote", "reliable")
func _receive_restored_player_state(state: Dictionary) -> void:
	if not is_client():
		return
	restored_player_state_received.emit(state)

func host_game(port := PORT) -> Error:
	if has_room() or game.is_generating_world:
		return ERR_BUSY
	var peer := ENetMultiplayerPeer.new()
	var result := peer.create_server(port, 7)
	if result == OK:
		multiplayer.multiplayer_peer = peer
		_is_hosting = true
		_joined = true
		_peer_colors[1] = _get_local_slime_color()
		_peer_names[1] = local_nickname
		game.hud.show_toast("房间已创建 · UDP %d" % port)
	return result

func join_game(address: String, port := PORT) -> Error:
	if has_room() or game.is_generating_world:
		return ERR_BUSY
	var peer := ENetMultiplayerPeer.new()
	var result := peer.create_client(address.strip_edges(), port)
	if result == OK:
		_is_hosting = false
		multiplayer.multiplayer_peer = peer
	return result

func _failed() -> void:
	var was_server := _is_hosting
	var was_in_room_or_joining := _joined or _world_transfer_pending
	leave_game(false)
	if game.loading_screen != null:
		game.loading_screen.hide_loading()
	if not was_server and was_in_room_or_joining:
		if game.in_prep_lab:
			game.player.set_physics_frozen(false)
		else:
			game.request_return_to_prep_lab()
		game.hud.show_toast("与房主断开连接，已返回准备实验室", 5.0)
		chat_message_received.emit("系统", "与房主断开连接，已返回准备实验室", true, SYSTEM_CHAT_COLOR)
	elif not was_server:
		game.hud.show_toast("连接房间失败，请检查地址与端口。")
	else:
		game.hud.show_toast("联机连接已断开。")

func leave_game(return_to_lab: bool = false) -> void:
	HuntLoot.use_control = OS.get_cmdline_user_args().has("--hunt-baseline")
	var was_client_in_world := active() and is_client() and not bool(game.get("in_prep_lab"))
	if was_client_in_world and game.has_method("capture_local_coop_player_state"):
		var snapshot: Variant = game.call("capture_local_coop_player_state")
		if snapshot is Dictionary:
			_submit_player_state.rpc_id(1, get_local_player_uid(), snapshot)
			if multiplayer.multiplayer_peer != null:
				multiplayer.multiplayer_peer.poll()
	_joined = false
	_is_hosting = false
	_world_transfer_pending = false
	_run_id = 0
	_last_wiped_run = -1
	_dead_in_run.clear()
	for id in avatars.keys():
		_remove(id)
	ready_peers.clear()
	_peer_colors.clear()
	_peer_names.clear()
	_peer_uids.clear()
	_restored_peers.clear()
	_saved_peer_states.clear()
	var had_waypoints := not _peer_waypoints.is_empty()
	_peer_waypoints.clear()
	_announced_join_peers.clear()
	_last_pose.clear()
	_pose_seq = 0
	_last_pose_seq_by_peer.clear()
	_last_recv_pose_seq.clear()
	_next_cast_at_ms.clear()
	_elapsed = 0.0
	_heartbeat = 0.0
	_clock_tick = 0.0
	var base_service := get_node_or_null("Base")
	if base_service != null and base_service.has_method("clear_pending_without_refund"):
		base_service.call("clear_pending_without_refund")
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	if had_waypoints:
		waypoints_changed.emit()
	if return_to_lab and was_client_in_world:
		game.request_return_to_prep_lab()

func _remove(id: int) -> void:
	var was_known: bool = ready_peers.has(id) or avatars.has(id)
	var left_name: String = get_peer_name(id)
	var had_waypoint := _peer_waypoints.has(id)
	if multiplayer.is_server() and not game.in_prep_lab and not game.prep_lab_return_pending and _peer_uids.has(id) and avatars.has(id) and is_instance_valid(avatars[id]):
		var uid := String(_peer_uids[id])
		var av: Avatar = avatars[id]
		var saved_raw: Variant = _saved_peer_states.get(uid, {})
		var saved: Dictionary = saved_raw.duplicate(true) if saved_raw is Dictionary else {}
		saved["position"] = [av.destination.x, av.destination.y, av.destination.z]
		saved["rotation_y"] = av.rotation.y
		saved["mass"] = av.body_mass
		saved["is_dead"] = av.is_dead
		_saved_peer_states[uid] = saved
	ready_peers.erase(id)
	_dead_in_run.erase(id)
	_peer_colors.erase(id)
	_peer_names.erase(id)
	_peer_uids.erase(id)
	_restored_peers.erase(id)
	_peer_waypoints.erase(id)
	_announced_join_peers.erase(id)
	_next_cast_at_ms.erase(id)
	_last_pose_seq_by_peer.erase(id)
	_last_recv_pose_seq.erase(id)
	if avatars.has(id):
		var avatar: Node = avatars[id]
		avatars.erase(id)
		if is_instance_valid(avatar):
			if avatar.get_parent() != null:
				avatar.get_parent().remove_child(avatar)
			avatar.queue_free()
	if had_waypoint:
		waypoints_changed.emit()
	if was_known:
		if active() and multiplayer.is_server():
			for peer in ready_peers:
				_peer_left.rpc_id(int(peer), id)
			broadcast_system_message("%s 离开了游戏" % left_name)
		peer_left.emit(id)
	_check_team_wipe()

@rpc("authority", "call_remote", "reliable")
func _peer_left(id: int) -> void:
	_remove(id)

func _is_peer_connected() -> bool:
	return multiplayer.has_multiplayer_peer() and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer) \
			and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED

func _get_all_connected_peers() -> Array[int]:
	var peer_set := {}
	for raw_id in ready_peers:
		var pid := int(raw_id)
		if pid != 1:
			peer_set[pid] = true
	if multiplayer.has_multiplayer_peer():
		for pid in multiplayer.get_peers():
			if pid != 1:
				peer_set[pid] = true
	var ids: Array[int] = []
	for pid in peer_set:
		ids.append(int(pid))
	ids.sort()
	return ids

func _connected(id: int) -> void:
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
		var peer_obj := enet.get_peer(id)
		if peer_obj != null:
			peer_obj.set_timeout(0, 60000, 120000)
	if multiplayer.is_server():
		if game.prep_lab_return_pending:
			_return_after_team_wipe.rpc_id(id, _run_id)
			return
		if game.is_generating_world:
			_client_begin_world_transfer.rpc_id(id, 0, 1, "房主正在生成大世界，请稍候...")
			return
		var in_lab: bool = bool(game.get("in_prep_lab"))
		if in_lab:
			_welcome.rpc_id(id, true, 0, 0, _run_id, HuntLoot.use_control)
		else:
			var wdef: WorldDefinition = game.world_controller.get_current_world_def()
			var layer: int = wdef.layer if wdef != null else 1
			_welcome.rpc_id(id, false, game.world_controller.get_world_seed(), layer, _run_id, HuntLoot.use_control)

@rpc("authority", "reliable")
func _welcome(in_lab: bool, world_seed: int, layer: int, run_id: int, use_control: bool) -> void:
	var peer := multiplayer.multiplayer_peer
	while multiplayer.multiplayer_peer == peer and _is_peer_connected() and (game.is_generating_world or game.prep_lab_return_pending):
		await get_tree().process_frame
	if multiplayer.multiplayer_peer != peer or not _is_peer_connected() or run_id < _run_id or run_id <= _last_wiped_run:
		return
	HuntLoot.use_control = use_control
	_run_id = run_id
	_peer_waypoints.clear()
	waypoints_changed.emit()
	if in_lab:
		game.enter_prep_lab(false)
		await get_tree().process_frame
		if multiplayer.multiplayer_peer != peer or not _is_peer_connected() or run_id != _run_id:
			return
		_joined = true
		_last_pose.clear()
		_last_recv_pose_seq.clear()
		_ready_world.rpc_id(1, run_id)
		_submit_profile.rpc_id(1, get_local_nickname(), _get_local_slime_color(), get_local_player_uid())
		game.hud.show_toast("已加入房主的准备实验室，等待房主启动跃迁")
		return
	# Join with a fresh character. The host supplies terrain once, then gameplay deltas.
	_world_transfer_pending = true
	if game.player != null and is_instance_valid(game.player) and game.player.has_method("set_physics_frozen"):
		game.player.set_physics_frozen(true)
	if game.loading_screen != null:
		game.loading_screen.show_loading("正在接收房主大世界数据...", world_seed)
	await game._start_new_run_async(world_seed, layer)
	if multiplayer.multiplayer_peer != peer or not _is_peer_connected() or run_id != _run_id or run_id <= _last_wiped_run:
		return
	_world_transfer_pending = false
	# Mid-game joiners without existing map state spawn directly inside the persistent base.
	if game.player != null and is_instance_valid(game.player):
		var base_spawn := Vector3(0.0, 0.15, 0.8)
		if game.persistent_base != null and is_instance_valid(game.persistent_base):
			base_spawn = game.persistent_base.global_position + Vector3(0.0, 0.15, 0.8)
		game.player.reset_position(base_spawn)
	_joined = true
	_last_pose.clear()
	_last_recv_pose_seq.clear()
	_ready_world.rpc_id(1, run_id)
	_submit_profile.rpc_id(1, get_local_nickname(), _get_local_slime_color(), get_local_player_uid())
	game.hud.show_toast("已加入房间（已在基地内出生）")

func host_notify_world_transfer_started(world_seed: int, layer: int, status_text: String = "正在接收房主大世界数据...") -> void:
	if not is_host():
		return
	_run_id += 1
	_dead_in_run.clear()
	broadcast_system_message("房主 %s 正在创建大世界，准备跃迁..." % get_local_nickname())
	_last_pose.clear()
	_peer_waypoints.clear()
	waypoints_changed.emit()
	for peer_id in _get_all_connected_peers():
		_client_begin_world_transfer.rpc_id(peer_id, world_seed, layer, status_text)

func host_notify_world_transfer_ready(world_seed: int, layer: int) -> void:
	if not is_host():
		return
	_last_pose.clear()
	_peer_waypoints.clear()
	waypoints_changed.emit()
	for peer_id in _get_all_connected_peers():
		_client_load_host_world.rpc_id(peer_id, world_seed, layer, _run_id, HuntLoot.use_control)

@rpc("authority", "call_remote", "reliable")
func _client_begin_world_transfer(world_seed: int, _layer: int, status_text: String) -> void:
	if not _is_peer_connected() or multiplayer.is_server():
		return
	_world_transfer_pending = true
	var msg := status_text if not status_text.is_empty() else "正在接收房主大世界数据..."
	if game.has_method("_close_all_modals"):
		game._close_all_modals()
	if game.player != null and is_instance_valid(game.player):
		game.player.stop_movement()
		if game.player.has_method("set_physics_frozen"):
			game.player.set_physics_frozen(true)
	if game.loading_screen != null:
		game.loading_screen.show_loading(msg, world_seed)
		game.loading_screen.update_progress(0.08, msg)

@rpc("authority", "call_remote", "reliable")
func _client_load_host_world(world_seed: int, layer: int, run_id: int, use_control: bool) -> void:
	var peer := multiplayer.multiplayer_peer
	while multiplayer.multiplayer_peer == peer and _is_peer_connected() and run_id > _last_wiped_run and (game.is_generating_world or game.prep_lab_return_pending):
		await get_tree().process_frame
	if multiplayer.multiplayer_peer != peer or not _is_peer_connected() or multiplayer.is_server() or run_id <= _last_wiped_run or run_id < _run_id:
		return
	HuntLoot.use_control = use_control
	_run_id = run_id
	_world_transfer_pending = true
	_peer_waypoints.clear()
	waypoints_changed.emit()
	if game.loading_screen != null:
		game.loading_screen.show_loading("正在接收房主大世界数据...", world_seed)
	await game._start_new_run_async(world_seed, layer)
	if multiplayer.multiplayer_peer != peer or not _is_peer_connected() or run_id != _run_id or run_id <= _last_wiped_run:
		return
	_world_transfer_pending = false
	game.clock.reset_world_clock()
	game.collapse_controller.reset_for_world(game.world_controller.get_current_world_def().collapse_r0, Vector3.ZERO)
	_joined = true
	_last_pose.clear()
	_last_recv_pose_seq.clear()
	_ready_world.rpc_id(1, run_id)
	_submit_profile.rpc_id(1, get_local_nickname(), _get_local_slime_color(), get_local_player_uid())

@rpc("any_peer", "reliable")
func _ready_world(run_id: int) -> void:
	if not multiplayer.is_server() or run_id != _run_id:
		return
	var id := multiplayer.get_remote_sender_id()
	ready_peers[id] = true
	_peer_colors[1] = _get_local_slime_color()
	_peer_names[1] = local_nickname
	_last_pose.clear()
	if not game.in_prep_lab and not game.prep_lab_return_pending:
		get_node("Base").send_snapshot(id)
		for enemy: String in RecipeUnlockManager.first_win_ids():
			_sync_first_win.rpc_id(id, _run_id, enemy, true)
		_send_clock(id)
	var existing_ids := {}
	for existing_id in _peer_colors:
		existing_ids[int(existing_id)] = true
	for existing_id in _peer_names:
		existing_ids[int(existing_id)] = true
	for existing_id in existing_ids:
		if int(existing_id) != id:
			var existing_color: Color = _peer_colors.get(existing_id, PlayerController.DEFAULT_SLIME_COLOR)
			var existing_name: String = String(_peer_names.get(existing_id, get_peer_name(existing_id)))
			_receive_slime_color.rpc_id(id, int(existing_id), existing_color)
			_receive_profile.rpc_id(id, int(existing_id), existing_name, existing_color)
	for wp_peer_id in _peer_waypoints:
		var wp_pid := int(wp_peer_id)
		if wp_pid != id:
			var wp: Dictionary = _peer_waypoints[wp_peer_id]
			var wp_pos: Vector2 = wp.get("pos", Vector2.ZERO)
			var wp_color: Color = wp.get("color", _peer_colors.get(wp_pid, PlayerController.DEFAULT_SLIME_COLOR))
			var wp_name: String = String(wp.get("name", get_peer_name(wp_pid)))
			_receive_waypoint.rpc_id(id, wp_pid, true, wp_pos, wp_color, wp_name)
	peer_ready.emit(id)

func notify_local_death() -> void:
	if not _is_peer_connected() or game.in_prep_lab or game.prep_lab_return_pending:
		return
	if is_host():
		_dead_in_run[1] = true
		_check_team_wipe()
	else:
		_report_death.rpc_id(1, _run_id)

@rpc("any_peer", "call_remote", "reliable")
func _report_death(run_id: int) -> void:
	if not is_host() or run_id != _run_id or game.in_prep_lab or game.prep_lab_return_pending:
		return
	var id := multiplayer.get_remote_sender_id()
	if id not in multiplayer.get_peers():
		return
	_dead_in_run[id] = true
	_check_team_wipe()

func _check_team_wipe() -> void:
	if not is_host() or game.in_prep_lab or game.is_generating_world or game.prep_lab_return_pending or not _dead_in_run.has(1):
		return
	# A connected player without a pose or death report may still be alive or loading.
	for id in multiplayer.get_peers():
		if not _dead_in_run.has(id):
			return
	_last_wiped_run = _run_id
	game.request_return_to_prep_lab()
	clear_saved_peer_states()
	get_node("Base").clear_pending_without_refund()
	get_node("Fixtures").clear_run_history()
	for id in multiplayer.get_peers():
		_return_after_team_wipe.rpc_id(id, _run_id)

@rpc("authority", "call_remote", "reliable")
func _return_after_team_wipe(run_id: int) -> void:
	if not _is_peer_connected() or run_id < _run_id or run_id <= _last_wiped_run:
		return
	var peer := multiplayer.multiplayer_peer
	_run_id = run_id
	_last_wiped_run = run_id
	_world_transfer_pending = true
	game.request_return_to_prep_lab()
	get_node("Base").clear_pending_without_refund()
	get_node("Fixtures").clear_run_history()
	while multiplayer.multiplayer_peer == peer and _is_peer_connected() and run_id == _run_id and (game.is_generating_world or game.prep_lab_return_pending):
		await get_tree().process_frame
	if multiplayer.multiplayer_peer != peer or not _is_peer_connected() or run_id != _run_id or not game.in_prep_lab:
		return
	_world_transfer_pending = false
	_joined = true
	if game.loading_screen != null:
		game.loading_screen.hide_loading()
	_last_pose.clear()
	_ready_world.rpc_id(1, run_id)
	_submit_profile.rpc_id(1, get_local_nickname(), _get_local_slime_color(), get_local_player_uid())

func _load_local_nickname() -> String:
	var cfg := ConfigFile.new()
	if cfg.load(PROFILE_SETTINGS_PATH) == OK:
		return _sanitize_nickname(String(cfg.get_value("profile", "nickname", DEFAULT_NICKNAME)))
	return DEFAULT_NICKNAME

func _load_or_create_player_uid() -> String:
	var cfg := ConfigFile.new()
	var loaded := cfg.load(PROFILE_SETTINGS_PATH)
	if loaded == OK:
		var existing := String(cfg.get_value("coop", "player_uid", "")).strip_edges().left(48)
		if not existing.is_empty():
			return existing
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var time_mix := int(Time.get_unix_time_from_system() * 1000.0) & 0xFFFFFFFF
	var part_a := (rng.randi() ^ time_mix) & 0xFFFFFFFF
	var part_b := rng.randi() & 0xFFFFFFFF
	var uid := "%08x%08x" % [part_a, part_b]
	cfg.set_value("coop", "player_uid", uid)
	cfg.save(PROFILE_SETTINGS_PATH)
	return uid

func get_local_player_uid() -> String:
	if local_player_uid.is_empty():
		local_player_uid = _load_or_create_player_uid()
	return local_player_uid

static func _sanitize_nickname(raw: String) -> String:
	var clean := raw.strip_edges()
	if clean.length() > MAX_NICKNAME_LENGTH:
		clean = clean.substr(0, MAX_NICKNAME_LENGTH).strip_edges()
	if clean.is_empty():
		return DEFAULT_NICKNAME
	return clean

static func _sanitize_chat_text(raw: String) -> String:
	var clean := raw.strip_edges()
	if clean.length() > MAX_CHAT_LENGTH:
		clean = clean.substr(0, MAX_CHAT_LENGTH).strip_edges()
	return clean

func get_local_nickname() -> String:
	return local_nickname

func get_peer_name(peer_id: int) -> String:
	if multiplayer.has_multiplayer_peer() and peer_id == multiplayer.get_unique_id():
		return local_nickname
	if _peer_names.has(peer_id):
		var stored := String(_peer_names[peer_id]).strip_edges()
		if not stored.is_empty():
			return stored
	return "玩家#%d" % peer_id

func notify_local_nickname(new_name: String) -> void:
	var clean := _sanitize_nickname(new_name)
	local_nickname = clean
	var my_id := multiplayer.get_unique_id() if active() else 1
	if _peer_waypoints.has(my_id):
		_peer_waypoints[my_id]["name"] = clean
		waypoints_changed.emit()
	if not active():
		return
	if multiplayer.is_server():
		_peer_names[1] = clean
		_peer_colors[1] = _get_local_slime_color()
		_broadcast_profile(1, clean, _peer_colors[1])
	else:
		_submit_profile.rpc_id(1, clean, _get_local_slime_color(), get_local_player_uid())

@rpc("any_peer", "call_remote", "reliable")
func _submit_profile(new_name: String, color: Color, player_uid: String = "") -> void:
	var sender := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not ready_peers.has(sender):
		return
	var clean_name := _sanitize_nickname(new_name)
	var clean_color := _sanitize_slime_color(color)
	var uid := player_uid.strip_edges().left(48)
	if uid.is_empty():
		uid = "peer_%d" % sender
	_peer_uids[sender] = uid
	_peer_names[sender] = clean_name
	_peer_colors[sender] = clean_color
	_apply_peer_profile(sender, clean_name, clean_color)
	_broadcast_profile(sender, clean_name, clean_color)
	if not _announced_join_peers.has(sender):
		_announced_join_peers[sender] = true
		broadcast_system_message("%s 加入了游戏" % clean_name)
	if multiplayer.is_server() and not bool(game.get("in_prep_lab")) and _saved_peer_states.has(uid) and not _restored_peers.has(sender):
		_restored_peers[sender] = true
		send_restored_player_state(sender, _saved_peer_states[uid])

func _broadcast_profile(id: int, nickname: String, color: Color) -> void:
	for peer in ready_peers:
		if int(peer) != id:
			_receive_profile.rpc_id(int(peer), id, nickname, color)

@rpc("authority", "call_remote", "reliable")
func _receive_profile(id: int, nickname: String, color: Color) -> void:
	if not active():
		return
	var clean_name := _sanitize_nickname(nickname)
	var clean_color := _sanitize_slime_color(color)
	_peer_names[id] = clean_name
	_peer_colors[id] = clean_color
	_apply_peer_profile(id, clean_name, clean_color)

func _apply_peer_profile(id: int, nickname: String, color: Color) -> void:
	var avatar: Avatar = avatars.get(id)
	if is_instance_valid(avatar):
		avatar.set_nickname(nickname)
		avatar.set_slime_color(color)
	if _peer_waypoints.has(id):
		_peer_waypoints[id]["name"] = nickname
		_peer_waypoints[id]["color"] = color
		waypoints_changed.emit()

func send_chat_message(text: String) -> void:
	var clean_text := _sanitize_chat_text(text)
	if clean_text.is_empty():
		return
	if not active():
		chat_message_received.emit(get_local_nickname(), clean_text, false, _get_local_slime_color())
		return
	if is_host():
		var sender_name := get_local_nickname()
		var sender_color := _get_local_slime_color()
		chat_message_received.emit(sender_name, clean_text, false, sender_color)
		for peer in ready_peers:
			_receive_chat.rpc_id(int(peer), sender_name, clean_text, false, sender_color)
	elif is_client():
		_submit_chat.rpc_id(1, clean_text)

func broadcast_system_message(text: String) -> void:
	var clean_text := text.strip_edges()
	if clean_text.is_empty():
		return
	chat_message_received.emit("系统", clean_text, true, SYSTEM_CHAT_COLOR)
	if is_host():
		for peer in ready_peers:
			_receive_chat.rpc_id(int(peer), "系统", clean_text, true, SYSTEM_CHAT_COLOR)

@rpc("any_peer", "call_remote", "reliable")
func _submit_chat(text: String) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not ready_peers.has(sender):
		return
	var clean_text := _sanitize_chat_text(text)
	if clean_text.is_empty():
		return
	var sender_name := get_peer_name(sender)
	var sender_color: Color = _peer_colors.get(sender, PlayerController.DEFAULT_SLIME_COLOR)
	chat_message_received.emit(sender_name, clean_text, false, sender_color)
	for peer in ready_peers:
		_receive_chat.rpc_id(int(peer), sender_name, clean_text, false, sender_color)

@rpc("authority", "call_remote", "reliable")
func _receive_chat(sender_name: String, text: String, is_system: bool, sender_color: Color) -> void:
	if not active():
		return
	var clean_text := _sanitize_chat_text(text)
	if clean_text.is_empty():
		return
	chat_message_received.emit(sender_name, clean_text, is_system, _sanitize_slime_color(sender_color))

func notify_local_slime_color(color: Color) -> void:
	var clean := _sanitize_slime_color(color)
	var my_id := multiplayer.get_unique_id() if active() else 1
	if _peer_waypoints.has(my_id):
		_peer_waypoints[my_id]["color"] = clean
		waypoints_changed.emit()
	if not active():
		return
	if multiplayer.is_server():
		_peer_colors[1] = clean
		_broadcast_slime_color(1, clean)
	else:
		_submit_slime_color.rpc_id(1, clean)

func _get_local_slime_color() -> Color:
	if game != null and is_instance_valid(game.player) and game.player.has_method("get_slime_color"):
		return _sanitize_slime_color(game.player.get_slime_color())
	return PlayerController.DEFAULT_SLIME_COLOR

static func _sanitize_slime_color(color: Color) -> Color:
	if not is_finite(color.r) or not is_finite(color.g) or not is_finite(color.b):
		return PlayerController.DEFAULT_SLIME_COLOR
	return Color(clampf(color.r, 0.0, 1.0), clampf(color.g, 0.0, 1.0), clampf(color.b, 0.0, 1.0), 1.0)

@rpc("any_peer", "call_remote", "reliable")
func _submit_slime_color(color: Color) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not ready_peers.has(sender):
		return
	var clean := _sanitize_slime_color(color)
	_peer_colors[sender] = clean
	_apply_peer_slime_color(sender, clean)
	_broadcast_slime_color(sender, clean)

func _broadcast_slime_color(id: int, color: Color) -> void:
	for peer in ready_peers:
		if int(peer) != id:
			_receive_slime_color.rpc_id(int(peer), id, color)

@rpc("authority", "call_remote", "reliable")
func _receive_slime_color(id: int, color: Color) -> void:
	if not active():
		return
	var clean := _sanitize_slime_color(color)
	_peer_colors[id] = clean
	_apply_peer_slime_color(id, clean)

func _apply_peer_slime_color(id: int, color: Color) -> void:
	var avatar: Avatar = avatars.get(id)
	if is_instance_valid(avatar):
		avatar.set_slime_color(color)
	if _peer_waypoints.has(id):
		_peer_waypoints[id]["color"] = color
		waypoints_changed.emit()

func get_peer_waypoints() -> Dictionary:
	return _peer_waypoints

func set_local_waypoint(world_xz: Vector2) -> void:
	if not world_xz.is_finite():
		return
	var my_id := multiplayer.get_unique_id() if active() else 1
	var col := _get_local_slime_color()
	var nm := get_local_nickname()
	_peer_waypoints[my_id] = {"pos": world_xz, "color": col, "name": nm}
	waypoints_changed.emit()
	if is_host():
		for peer in ready_peers:
			_receive_waypoint.rpc_id(int(peer), 1, true, world_xz, col, nm)
	elif is_client():
		_submit_waypoint.rpc_id(1, true, world_xz)

func clear_local_waypoint() -> void:
	var my_id := multiplayer.get_unique_id() if active() else 1
	_peer_waypoints.erase(my_id)
	waypoints_changed.emit()
	if is_host():
		for peer in ready_peers:
			_receive_waypoint.rpc_id(int(peer), 1, false, Vector2.ZERO, Color.WHITE, "")
	elif is_client():
		_submit_waypoint.rpc_id(1, false, Vector2.ZERO)

func clear_all_waypoints() -> void:
	_peer_waypoints.clear()
	waypoints_changed.emit()

@rpc("any_peer", "call_remote", "reliable")
func _submit_waypoint(active_flag: bool, world_xz: Vector2) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not ready_peers.has(sender):
		return
	if active_flag:
		if not world_xz.is_finite():
			return
		var col: Color = _peer_colors.get(sender, PlayerController.DEFAULT_SLIME_COLOR)
		var nm: String = get_peer_name(sender)
		_peer_waypoints[sender] = {"pos": world_xz, "color": col, "name": nm}
		waypoints_changed.emit()
		for peer in ready_peers:
			if int(peer) != sender:
				_receive_waypoint.rpc_id(int(peer), sender, true, world_xz, col, nm)
	else:
		_peer_waypoints.erase(sender)
		waypoints_changed.emit()
		for peer in ready_peers:
			if int(peer) != sender:
				_receive_waypoint.rpc_id(int(peer), sender, false, Vector2.ZERO, Color.WHITE, "")

@rpc("authority", "call_remote", "reliable")
func _receive_waypoint(peer_id: int, active_flag: bool, world_xz: Vector2, color: Color, sender_name: String) -> void:
	if not active():
		return
	if active_flag:
		if not world_xz.is_finite():
			return
		_peer_waypoints[peer_id] = {
			"pos": world_xz,
			"color": _sanitize_slime_color(color),
			"name": _sanitize_nickname(sender_name),
		}
	else:
		_peer_waypoints.erase(peer_id)
	waypoints_changed.emit()

func _physics_process(delta: float) -> void:
	if not active() or game.is_generating_world or game.prep_lab_return_pending:
		return
	_check_team_wipe()
	if game.prep_lab_return_pending:
		return
	_elapsed += delta
	_heartbeat += delta
	if _elapsed < POSE_INTERVAL:
		return
	_elapsed = 0.0
	_clock_tick += POSE_INTERVAL
	if _clock_tick >= 3.0:
		_broadcast_clock()
	var p := game.player.global_position * 100.0
	var yaw := game.player.get_movement_facing_yaw()
	var hand := game.inventory.main_hand_item
	var burn_bits := clampi(roundi(game.slime_stats.effects.get_strength("burning") * 15.0), 0, 15)
	var wet_bits := clampi(roundi(game.slime_stats.effects.get_strength("wet") * 15.0), 0, 15)
	var gravity_bits := clampi(roundi(game.slime_stats.effects.get_strength("gravity") * 255.0), 0, 255)
	var packet := PackedInt32Array([
		roundi(p.x), roundi(p.y), roundi(p.z),
		_pack_mass(game.slime_stats.mass), roundi(yaw * 100.0), _pack_mass(game.inventory.get_total_mass()),
		burn_bits | (wet_bits << 4) | (gravity_bits << 8),
		_hand_ids.find(hand.item_id) if hand != null else 0,
		game.player.get_network_anim_state(),
		roundi(clampf(game.player.velocity.y, -30.0, 30.0) * 100.0),
	])
	if packet == _last_pose and _heartbeat < 1.0:
		return
	_last_pose = packet
	_heartbeat = 0.0
	_pose_seq += 1
	if multiplayer.is_server():
		_broadcast_pose(1, _pose_seq, packet)
	else:
		_submit_pose.rpc_id(1, _run_id, _pose_seq, packet)

func _broadcast_clock() -> void:
	_clock_tick = 0.0
	if not is_host() or game.in_prep_lab or game.is_generating_world or game.prep_lab_return_pending:
		return
	for id in ready_peers:
		_send_clock(id)

func _send_clock(peer_id: int) -> void:
	var clock := game.clock
	var daylight := game.day_night_controller
	_clock.rpc_id(peer_id, _run_id, clock.world_time, clock.total_time, clock.time_scale, clock.is_fast_preset,
		daylight.time_of_day_hours, daylight.time_scale, daylight.paused)

@rpc("authority","reliable")
func _clock(run_id: int, world: float, total: float, speed: float, fast: bool, hours: float, day_speed: float, day_paused: bool) -> void:
	if not _joined or run_id != _run_id or game.in_prep_lab or game.is_generating_world or game.prep_lab_return_pending or _world_transfer_pending:
		return
	game.clock.world_time = world
	game.clock.total_time = total
	game.clock.time_scale = speed
	game.clock.set_preset(fast)
	game.day_night_controller.apply_time_state(hours, day_speed, day_paused)

@rpc("any_peer","call_remote","unreliable_ordered",1)
func _submit_pose(run_id: int, seq: int, data: PackedInt32Array) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or run_id != _run_id or not ready_peers.has(id) or data.size() != POSE_FIELDS:
		return
	if seq <= int(_last_pose_seq_by_peer.get(id, 0)):
		return
	_last_pose_seq_by_peer[id] = seq
	_receive_pose(id, run_id, seq, data)
	_broadcast_pose(id, seq, data)

func _broadcast_pose(id: int, seq: int, data: PackedInt32Array) -> void:
	for peer in ready_peers:
		if peer != id:
			_receive_pose.rpc_id(peer, id, _run_id, seq, data)

@rpc("authority","call_remote","unreliable_ordered",1)
func _receive_pose(id: int, run_id: int, seq: int, data: PackedInt32Array) -> void:
	if not active() or run_id != _run_id or game.is_generating_world or game.prep_lab_return_pending or data.size() != POSE_FIELDS:
		return
	if game.in_prep_lab and data[3] <= 0:
		return
	if seq <= int(_last_recv_pose_seq.get(id, 0)):
		return
	_last_recv_pose_seq[id] = seq
	if not avatars.has(id) or not is_instance_valid(avatars[id]):
		var actor := Avatar.new()
		game.player.get_parent().add_child(actor)
		actor.configure(self, id, game.player)
		if _peer_colors.has(id):
			actor.set_slime_color(_peer_colors[id])
		if _peer_names.has(id):
			actor.set_nickname(String(_peer_names[id]))
		avatars[id] = actor
	var status_packed := int(data[6])
	var burn_str := float(status_packed & 0xF) / 15.0
	var wet_str := float((status_packed >> 4) & 0xF) / 15.0
	avatars[id].gravity_strength = float((status_packed >> 8) & 0xFF) / 255.0
	avatars[id].pose(Vector3(data[0], data[1], data[2]) * 0.01, _unpack_mass(data[3]),
		data[4] * 0.01, _unpack_mass(data[5]), burn_str,
		data[8], float(data[9]) * 0.01, wet_str)

	var index := data[7]
	avatars[id].held_item.show_item(_hand_ids[index] if index >= 0 and index < _hand_ids.size() else "")

static func _pack_mass(kg: float) -> int:
	return roundi(clampf(kg / MASS_UNIT, 0.0, 2147483647.0))

static func _unpack_mass(units: int) -> float:
	return maxi(0, units) * MASS_UNIT

func deliver(target: int, properties: Dictionary, impulse: Vector3, melee := false, source_label := "") -> void:
	if multiplayer.is_server():
		_route_effect(1, target, properties, impulse, melee, source_label)
	else:
		_submit_effect.rpc_id(1, target, properties, impulse, melee, source_label)

@rpc("any_peer","reliable")
func _submit_effect(target: int, properties: Dictionary, impulse: Vector3, melee: bool, source_label := "") -> void:
	var sender := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and ready_peers.has(sender):
		_route_effect(sender, target, properties, impulse, melee, source_label)

func _body(id: int) -> Node3D:
	return game.player if id == multiplayer.get_unique_id() else avatars.get(id)

func _route_effect(sender: int, target: int, properties: Dictionary, impulse: Vector3, melee := false, source_label := "") -> void:
	var source := _body(sender)
	var dest := _body(target)
	if not is_instance_valid(source) or not is_instance_valid(dest) or not impulse.is_finite():
		return
	# Authoritative host (sender == 1) also relays environmental/enemy AoE effects (e.g. BubbleBomb)
	# that may hit remote players anywhere on the map.
	if sender != 1:
		var max_distance := 8.0 if melee else 45.0
		if source.global_position.distance_squared_to(dest.global_position) > max_distance * max_distance:
			return
	var clean := {}
	for key in ["heal","heal_fraction","recovery","damage_strength","wet","adhesion","agility","flammable","burning","frost","brittle","armor","blind","gravity","shock","paralyze","impact"]:
		if properties.get(key) is float or properties.get(key) is int:
			var value := float(properties[key])
			if is_finite(value):
				clean[key] = clampf(value, -100.0, 100.0)
	var label := source_label.strip_edges().substr(0, 24)
	if dest != game.player and SlimeStats.has_instant_damage(clean) and dest.has_method("trigger_hit_flash"):
		dest.call("trigger_hit_flash")
	if target == 1:
		_apply_effect(clean, impulse.limit_length(32), melee, label)
	else:
		_apply_effect.rpc_id(target, clean, impulse.limit_length(32), melee, label)

@rpc("authority","reliable")
func _apply_effect(properties: Dictionary, impulse: Vector3, melee := false, source_label := "") -> void:
	if not active() or game == null or not is_instance_valid(game.player):
		return
	if not properties.is_empty():
		var src := source_label if not source_label.is_empty() else ("玩家近战" if melee else "玩家药液")
		InteractionResolver.resolve(game.player, properties, {"source": src, "direct": true})
	if impulse != Vector3.ZERO:
		game.player.launch_from_explosion(impulse)

func send_wand_cast(start: Vector3, dir: Vector3, reach: float, tint: Color, fire: bool, speed: float, explosive := false, wet := false, gravity := 0.0, scale := 1.0) -> void:
	if not active():
		return
	if multiplayer.is_server():
		_relay_cast(1,start,dir,reach,tint,fire,speed,explosive,wet,gravity,scale)
	else:
		_submit_cast.rpc_id(1,start,dir,reach,tint,fire,speed,explosive,wet,gravity,scale)

@rpc("any_peer","reliable")
func _submit_cast(start: Vector3, dir: Vector3, reach: float, tint: Color, fire: bool, speed: float, explosive: bool, wet := false, gravity := 0.0, scale := 1.0) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not ready_peers.has(id) or not avatars.has(id) or not is_instance_valid(avatars[id]):
		return
	var avatar: Avatar = avatars[id]
	var dist := minf(avatar.global_position.distance_to(start), avatar.destination.distance_to(start))
	if not start.is_finite() or not dir.is_finite() or dir.is_zero_approx() or dist > 4.0:
		return
	if not is_finite(reach) or not is_finite(speed) or not is_finite(tint.r) or not is_finite(tint.g) or not is_finite(tint.b) or not is_finite(tint.a):
		return
	if not is_finite(gravity) or not is_finite(scale) or not _accept_cast_arrival(id, Time.get_ticks_msec()):
		return
	_relay_cast(id,start,dir.normalized(),clampf(reach,0.8,32.0),tint,fire,clampf(speed,1,32),fire and explosive,wet,clampf(gravity,0.0,2.5),clampf(scale,0.25,3.0))

func _accept_cast_arrival(id: int, now_ms: int) -> bool:
	var next_at := int(_next_cast_at_ms.get(id, now_ms))
	if now_ms + CAST_ARRIVAL_TOLERANCE_MS < next_at:
		return false
	# An early packet advances the existing deadline, so the tolerance cannot accumulate.
	_next_cast_at_ms[id] = maxi(now_ms, next_at) + Inventory.WAND_CAST_COOLDOWN_MS
	return true

func _relay_cast(id: int, start: Vector3, dir: Vector3, reach: float, tint: Color, fire: bool, speed: float, explosive: bool, wet := false, gravity := 0.0, scale := 1.0) -> void:
	if id != 1:
		_show_cast(id,start,dir,reach,tint,fire,speed,explosive,wet,gravity,scale)
	for peer in ready_peers:
		if peer != id:
			_show_cast.rpc_id(peer,id,start,dir,reach,tint,fire,speed,explosive,wet,gravity,scale)

@rpc("authority","reliable")
func _show_cast(id: int, start: Vector3, dir: Vector3, reach: float, tint: Color, fire: bool, speed: float, explosive: bool, wet := false, gravity := 0.0, scale := 1.0) -> void:
	var avatar: Avatar = avatars.get(id)
	var parent: Node = game.world_controller.get_world_items_parent()
	if parent == null:
		parent = game.world_container
	if avatar == null or parent == null:
		return
	avatar.animate_wand_cast(dir)
	var bolt := Bolt.new()
	parent.add_child(bolt)
	bolt.launch_visual(avatar, start, dir, reach, tint, fire, speed, explosive, wet, scale, gravity)

func notify_local_attack_anim(target_world_pos: Vector3) -> void:
	if not active() or not target_world_pos.is_finite():
		return
	if is_host():
		for peer in ready_peers:
			_receive_attack_anim.rpc_id(int(peer), 1, target_world_pos)
	elif is_client():
		_submit_attack_anim.rpc_id(1, target_world_pos)

@rpc("any_peer", "call_remote", "unreliable")
func _submit_attack_anim(target_world_pos: Vector3) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if not is_host() or not ready_peers.has(sender) or not target_world_pos.is_finite():
		return
	if avatars.has(sender) and is_instance_valid(avatars[sender]):
		avatars[sender].play_attack_anim(target_world_pos)
	for peer in ready_peers:
		var peer_id := int(peer)
		if peer_id != sender:
			_receive_attack_anim.rpc_id(peer_id, sender, target_world_pos)

@rpc("authority", "call_remote", "unreliable")
func _receive_attack_anim(peer_id: int, target_world_pos: Vector3) -> void:
	if not target_world_pos.is_finite():
		return
	if avatars.has(peer_id) and is_instance_valid(avatars[peer_id]):
		avatars[peer_id].play_attack_anim(target_world_pos)
