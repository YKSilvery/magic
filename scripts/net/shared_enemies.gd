extends Node

const Combustion := preload("res://scripts/interaction/combustion.gd")
const SNAPSHOT_INTERVAL := 0.10
const NEARBY_RADIUS := 32.0
const CONTACT_RADIUS := 12.0
const CAST_RADIUS := 44.0
const KNOWN_CHANNELS := ["impact", "hammer", "pick", "cut", "damage_strength", "heal", "heal_fraction", "wet", "flammable", "burning", "agility"]

var _remaining := 0.0
var _world_key := ""
var _enemies := {}
var _dead := {}
var _death_receipts := {}
var _latest_attack_at := {}

func _ready() -> void:
	add_to_group("shared_enemy_network")

func _physics_process(delta: float) -> void:
	var session := get_parent()
	if not session.active():
		_enemies.clear()
		_dead.clear()
		_death_receipts.clear()
		_latest_attack_at.clear()
		_world_key = ""
		return
	_sync_registry()
	if not multiplayer.is_server():
		return
	_remaining -= delta
	if _remaining > 0.0:
		return
	_remaining = SNAPSHOT_INTERVAL
	for raw_peer in session.ready_peers:
		var peer := int(raw_peer)
		var avatar := _avatar(peer)
		if avatar == null:
			continue
		var states: Array = []
		for id in _enemies:
			var enemy: Node3D = _enemies[id]
			if is_instance_valid(enemy) and avatar.global_position.distance_squared_to(enemy.global_position) <= NEARBY_RADIUS * NEARBY_RADIUS:
				states.append([id, enemy.enemy_network_state()])
		if not states.is_empty():
			_receive_states.rpc_id(peer, _world_key, states)
		var sent: Dictionary = _death_receipts.get(peer, {})
		for id in _dead:
			if not sent.has(id):
				_receive_death.rpc_id(peer, _world_key, id)
				sent[id] = true
		_death_receipts[peer] = sent
	for peer in _death_receipts.keys():
		if not session.ready_peers.has(peer):
			_death_receipts.erase(peer)
			_latest_attack_at.erase(peer)

func _sync_registry() -> void:
	var session := get_parent()
	var world: WorldController = session.game.world_controller
	var key := "%s:%d" % [world.get_current_world_id(), world.get_world_seed()]
	if key != _world_key:
		_world_key = key
		_enemies.clear()
		_dead.clear()
		_death_receipts.clear()
	for enemy in get_tree().get_nodes_in_group("network_enemies"):
		var id: String = enemy.enemy_network_id()
		_enemies[id] = enemy
	for id in _enemies.keys():
		if not is_instance_valid(_enemies[id]):
			_enemies.erase(id)

func is_replica() -> bool:
	return get_parent().active() and not multiplayer.is_server()

func forward_hit(enemy: Node3D, effects: Dictionary, context: Dictionary) -> void:
	_sync_registry()
	_request_hit.rpc_id(1, _world_key, enemy.enemy_network_id(), effects, String(context.get("source", "")) in ["法杖飞弹", "药剂爆炸", "火焰溅射", "药瓶溅射", "投掷物"])

func mark_dead(enemy: Node3D) -> void:
	if get_parent().active() and multiplayer.is_server():
		_sync_registry()
		_dead[enemy.enemy_network_id()] = true

func strike_player(avatar: Node3D, damage: float, impulse: Vector3, source: String) -> void:
	var peer := _peer_id(avatar)
	if get_parent().active() and multiplayer.is_server() and get_parent().ready_peers.has(peer):
		_sync_registry()
		_receive_player_strike.rpc_id(peer, _world_key, damage, impulse, source)

func _peer_id(avatar: Node3D) -> int:
	return int(avatar.peer_id)

func _avatar(peer: int) -> Node3D:
	for candidate in get_tree().get_nodes_in_group("network_players"):
		if _peer_id(candidate) == peer:
			return candidate
	return null

@rpc("authority", "call_remote", "unreliable_ordered")
func _receive_states(key: String, states: Array) -> void:
	if not is_replica():
		return
	_sync_registry()
	if key != _world_key:
		return
	for state in states:
		var enemy: Node3D = _enemies.get(state[0])
		if is_instance_valid(enemy):
			enemy.apply_enemy_network_state(state[1])

@rpc("authority", "call_remote", "reliable")
func _receive_death(key: String, id: String) -> void:
	if not is_replica():
		return
	_sync_registry()
	var enemy: Node3D = _enemies.get(id)
	if key == _world_key and is_instance_valid(enemy):
		enemy.queue_free()

@rpc("authority", "call_remote", "reliable")
func _receive_player_strike(key: String, damage: float, impulse: Vector3, source: String) -> void:
	if not is_replica():
		return
	_sync_registry()
	if key != _world_key:
		return
	var player: PlayerController = get_parent().game.player
	InteractionResolver.apply_damage_points(player, damage, {"source": source, "direct": true})
	player.launch_from_trap(impulse)

@rpc("any_peer", "call_remote", "reliable")
func _request_hit(key: String, id: String, effects: Dictionary, projectile: bool) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not get_parent().active() or not get_parent().ready_peers.has(peer):
		return
	_sync_registry()
	var enemy: Node3D = _enemies.get(id)
	var avatar := _avatar(peer)
	var radius := CAST_RADIUS if projectile else CONTACT_RADIUS
	if key != _world_key or not is_instance_valid(enemy) or avatar == null or avatar.global_position.distance_squared_to(enemy.global_position) > radius * radius:
		return
	var now := Time.get_ticks_msec()
	var recent: Dictionary = _latest_attack_at.get(peer, {})
	if now - int(recent.get(id, -1000)) < 90 or effects.size() > KNOWN_CHANNELS.size():
		return
	for channel in effects:
		var value: Variant = effects[channel]
		if channel not in KNOWN_CHANNELS or not (value is float or value is int) or not is_finite(float(value)) or absf(float(value)) > 200.0:
			return
	recent[id] = now
	_latest_attack_at[peer] = recent
	enemy.apply_interaction(effects, {"source": "联机打击", "direct": true})


func publish_vial_fx(event: Dictionary) -> void:
	if not get_parent().active():
		return
	_sync_registry()
	if multiplayer.is_server():
		_relay_vial_fx(event, 1)
	else:
		_request_vial_fx.rpc_id(1, _world_key, event)

func _relay_vial_fx(event: Dictionary, origin_peer: int) -> void:
	for raw_peer in get_parent().ready_peers:
		var peer := int(raw_peer)
		if peer == origin_peer:
			continue
		var avatar := _avatar(peer)
		# Scorching also changes grass outside a peer's current view.
		if event.has("radius") or (avatar != null and avatar.global_position.distance_squared_to(event.at) <= NEARBY_RADIUS * NEARBY_RADIUS):
			_receive_vial_fx.rpc_id(peer, _world_key, event)

@rpc("any_peer", "call_remote", "reliable")
func _request_vial_fx(key: String, event: Dictionary) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not get_parent().active() or not get_parent().ready_peers.has(peer):
		return
	_sync_registry()
	var at: Variant = event.get("at")
	var avatar := _avatar(peer)
	if key != _world_key or not at is Vector3 or not at.is_finite() or avatar == null:
		return
	if avatar.global_position.distance_squared_to(at) > CAST_RADIUS * CAST_RADIUS:
		return
	if event.has("radius"):
		var radius: Variant = event.radius
		if not (radius is float or radius is int) or not is_finite(radius) or radius <= 0.0 or radius > 8.0 or not event.get("explosive") is bool:
			return
	else:
		var units: Variant = event.get("units")
		if not (units is float or units is int) or not is_finite(units) or units < 0.0 or units > 20.0 or not event.get("tint") is Color:
			return
	Combustion.play_vial_fx(get_tree(), event)
	_relay_vial_fx(event, peer)

@rpc("authority", "call_remote", "reliable")
func _receive_vial_fx(key: String, event: Dictionary) -> void:
	if not is_replica():
		return
	_sync_registry()
	if key == _world_key:
		Combustion.play_vial_fx(get_tree(), event)
