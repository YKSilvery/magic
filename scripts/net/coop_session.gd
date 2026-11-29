extends Node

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
const POSE_INTERVAL := 0.1
const CAST_ARRIVAL_TOLERANCE_MS := 100
const POSE_FIELDS := 8
const MASS_UNIT := 0.001
var game: GameRoot
var avatars := {}
var ready_peers := {}
var _hand_ids: Array[String] = []
var _joined := false
var _elapsed := 0.0
var _last_pose := PackedInt32Array()
var _heartbeat := 0.0
var _clock_tick := 0.0
var _next_cast_at_ms := {}

func _ready() -> void:
	game = get_parent()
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

func has_room() -> bool:
	return multiplayer.multiplayer_peer is ENetMultiplayerPeer

func active() -> bool:
	return _joined and multiplayer.has_multiplayer_peer() and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED

func host_game(port := PORT) -> Error:
	if has_room() or game.is_generating_world:
		return ERR_BUSY
	var peer := ENetMultiplayerPeer.new()
	var result := peer.create_server(port, 7)
	if result == OK:
		multiplayer.multiplayer_peer = peer
		_joined = true
		game.hud.show_toast("房间已创建 · UDP %d" % port)
	return result

func join_game(address: String, port := PORT) -> Error:
	if has_room() or game.is_generating_world:
		return ERR_BUSY
	var peer := ENetMultiplayerPeer.new()
	var result := peer.create_client(address.strip_edges(), port)
	if result == OK:
		multiplayer.multiplayer_peer = peer
	return result

func _failed() -> void:
	leave_game()
	game.hud.show_toast("连接已断开，已返回单人模式。")

func leave_game() -> void:
	_joined = false
	for id in avatars.keys():
		_remove(id)
	ready_peers.clear()
	_last_pose.clear()
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()

func _remove(id: int) -> void:
	ready_peers.erase(id)
	_next_cast_at_ms.erase(id)
	if avatars.has(id):
		var avatar: Node = avatars[id]
		avatars.erase(id)
		avatar.get_parent().remove_child(avatar)
		avatar.queue_free()

func _connected(id: int) -> void:
	if multiplayer.is_server():
		_welcome.rpc_id(id, game.world_controller.get_world_seed(), game.world_controller.get_current_world_def().layer)

@rpc("authority","reliable")
func _welcome(world_seed: int, layer: int) -> void:
	# Join with a fresh character. The host supplies terrain once, then gameplay deltas.
	await game._start_new_run_async(world_seed)
	if not multiplayer.has_multiplayer_peer() or multiplayer.multiplayer_peer is OfflineMultiplayerPeer:
		return
	if layer == 2:
		game.world_controller.load_world_b(world_seed)
		game.clock.reset_world_clock()
		game.collapse_controller.reset_for_world(game.world_controller.get_current_world_def().collapse_r0, Vector3.ZERO)
	_joined = true
	_ready_world.rpc_id(1)
	game.hud.show_toast("已加入房间")

@rpc("any_peer","reliable")
func _ready_world() -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	ready_peers[id] = true
	_last_pose.clear()
	get_node("Base").send_snapshot(id)
	_clock.rpc_id(id, game.clock.world_time, game.clock.total_time, game.clock.time_scale, game.clock.is_fast_preset)

func _physics_process(delta: float) -> void:
	if not active() or game.is_generating_world:
		return
	_elapsed += delta
	_heartbeat += delta
	if _elapsed < POSE_INTERVAL:
		return
	_elapsed = 0.0
	_clock_tick += POSE_INTERVAL
	if multiplayer.is_server() and _clock_tick >= 3.0:
		_clock_tick = 0.0
		for id in ready_peers:
			_clock.rpc_id(id, game.clock.world_time, game.clock.total_time, game.clock.time_scale, game.clock.is_fast_preset)
	var p := game.player.global_position * 100.0
	var yaw := game.player.get_movement_facing_yaw()
	var hand := game.inventory.main_hand_item
	var packet := PackedInt32Array([
		roundi(p.x), roundi(p.y), roundi(p.z),
		_pack_mass(game.slime_stats.mass), roundi(yaw * 100.0), _pack_mass(game.inventory.get_total_mass()),
		roundi(game.slime_stats.effects.get_strength("burning") * 15.0),
		_hand_ids.find(hand.item_id) if hand != null else 0,
	])
	if packet == _last_pose and _heartbeat < 1.0:
		return
	_last_pose = packet
	_heartbeat = 0.0
	if multiplayer.is_server():
		_broadcast_pose(1, packet)
	else:
		_submit_pose.rpc_id(1, packet)

@rpc("authority","reliable")
func _clock(world: float, total: float, speed: float, fast: bool) -> void:
	if _joined:
		game.clock.world_time = world
		game.clock.total_time = total
		game.clock.time_scale = speed
		game.clock.set_preset(fast)

@rpc("any_peer","call_remote","unreliable_ordered",1)
func _submit_pose(data: PackedInt32Array) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and ready_peers.has(id) and data.size() == POSE_FIELDS:
		_receive_pose(id, data)
		_broadcast_pose(id, data)

func _broadcast_pose(id: int, data: PackedInt32Array) -> void:
	for peer in ready_peers:
		if peer != id:
			_receive_pose.rpc_id(peer, id, data)

@rpc("authority","call_remote","unreliable_ordered",1)
func _receive_pose(id: int, data: PackedInt32Array) -> void:
	if not active() or data.size() != POSE_FIELDS:
		return
	if not avatars.has(id):
		var actor := Avatar.new()
		game.player.get_parent().add_child(actor)
		actor.configure(self, id, game.player)
		avatars[id] = actor
	avatars[id].pose(Vector3(data[0], data[1], data[2]) * 0.01, _unpack_mass(data[3]),
		data[4] * 0.01, _unpack_mass(data[5]), clampi(data[6], 0, 15) / 15.0)

	var index := data[7]
	avatars[id].held_item.show_item(_hand_ids[index] if index >= 0 and index < _hand_ids.size() else "")

static func _pack_mass(kg: float) -> int:
	return roundi(clampf(kg / MASS_UNIT, 0.0, 2147483647.0))

static func _unpack_mass(units: int) -> float:
	return maxi(0, units) * MASS_UNIT

func deliver(target: int, properties: Dictionary, impulse: Vector3) -> void:
	if multiplayer.is_server():
		_route_effect(1, target, properties, impulse)
	else:
		_submit_effect.rpc_id(1, target, properties, impulse)

@rpc("any_peer","reliable")
func _submit_effect(target: int, properties: Dictionary, impulse: Vector3) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and ready_peers.has(sender):
		_route_effect(sender, target, properties, impulse)

func _body(id: int) -> Node3D:
	return game.player if id == multiplayer.get_unique_id() else avatars.get(id)

func _route_effect(sender: int, target: int, properties: Dictionary, impulse: Vector3) -> void:
	var source := _body(sender)
	var dest := _body(target)
	if source == null or dest == null or source.position.distance_squared_to(dest.position) > 45.0 * 45.0 or not impulse.is_finite():
		return
	var clean := {}
	for key in ["heal","heal_fraction","damage_strength","wet","agility","flammable","burning","impact"]:
		if properties.get(key) is float or properties.get(key) is int:
			var value := float(properties[key])
			if is_finite(value):
				clean[key] = clampf(value, -100.0, 100.0)
	if target == 1:
		_apply_effect(clean, impulse.limit_length(32))
	else:
		_apply_effect.rpc_id(target, clean, impulse.limit_length(32))

@rpc("authority","reliable")
func _apply_effect(properties: Dictionary, impulse: Vector3) -> void:
	InteractionResolver.resolve(game.player, properties, {"source":"玩家药液"})
	if impulse != Vector3.ZERO:
		game.player.launch_from_explosion(impulse)

func send_wand_cast(start: Vector3, dir: Vector3, reach: float, tint: Color, fire: bool, speed: float, explosive := false) -> void:
	if not active():
		return
	if multiplayer.is_server():
		_relay_cast(1,start,dir,reach,tint,fire,speed,explosive)
	else:
		_submit_cast.rpc_id(1,start,dir,reach,tint,fire,speed,explosive)

@rpc("any_peer","reliable")
func _submit_cast(start: Vector3, dir: Vector3, reach: float, tint: Color, fire: bool, speed: float, explosive: bool) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not ready_peers.has(id) or not avatars.has(id):
		return
	if not start.is_finite() or not dir.is_finite() or dir.is_zero_approx() or avatars[id].position.distance_to(start) > 4.0:
		return
	if not is_finite(reach) or not is_finite(speed) or not is_finite(tint.r) or not is_finite(tint.g) or not is_finite(tint.b) or not is_finite(tint.a):
		return
	if not _accept_cast_arrival(id, Time.get_ticks_msec()):
		return
	_relay_cast(id,start,dir.normalized(),clampf(reach,2,40),tint,fire,clampf(speed,1,32),fire and explosive)

func _accept_cast_arrival(id: int, now_ms: int) -> bool:
	var next_at := int(_next_cast_at_ms.get(id, now_ms))
	if now_ms + CAST_ARRIVAL_TOLERANCE_MS < next_at:
		return false
	# An early packet advances the existing deadline, so the tolerance cannot accumulate.
	_next_cast_at_ms[id] = maxi(now_ms, next_at) + Inventory.WAND_CAST_COOLDOWN_MS
	return true

func _relay_cast(id: int, start: Vector3, dir: Vector3, reach: float, tint: Color, fire: bool, speed: float, explosive: bool) -> void:
	if id != 1:
		_show_cast(id,start,dir,reach,tint,fire,speed,explosive)
	for peer in ready_peers:
		if peer != id:
			_show_cast.rpc_id(peer,id,start,dir,reach,tint,fire,speed,explosive)

@rpc("authority","reliable")
func _show_cast(id: int, start: Vector3, dir: Vector3, reach: float, tint: Color, fire: bool, speed: float, explosive: bool) -> void:
	var avatar: Avatar = avatars.get(id)
	var parent := game.world_controller.get_world_items_parent()
	if avatar == null or parent == null:
		return
	avatar.animate_wand_cast(dir)
	var bolt := Bolt.new()
	parent.add_child(bolt)
	bolt.launch_visual(avatar, start, dir, reach, tint, fire, speed, explosive)
