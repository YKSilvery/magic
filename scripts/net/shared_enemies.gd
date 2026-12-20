extends Node

const FrostBatScript := preload("res://scripts/world/frost_bat.gd")
const NightBatScript := preload("res://scripts/world/night_bat.gd")
const MeleeSweep := preload("res://scripts/interaction/melee_sweep.gd")
const Combustion := preload("res://scripts/interaction/combustion.gd")
const GiantBeetleScript := preload("res://scripts/world/giant_beetle.gd")
const BubbleFlowerScript := preload("res://scripts/world/bubble_flower.gd")
const FireFlower := preload("res://scripts/world/giant_flame_flower.gd")
const GiantSporeFlowerScript := preload("res://scripts/world/giant_spore_flower.gd")
const FloatstoneBoltScript := preload("res://scripts/world/floatstone_bolt.gd")
const ThrownVialScript := preload("res://scripts/world/thrown_vial.gd")
const SNAPSHOT_INTERVAL := 0.10
const NEARBY_RADIUS := 32.0
const CONTACT_RADIUS := 12.0
const CAST_RADIUS := 44.0
const KNOWN_CHANNELS := ["impact", "pick", "cut", "damage_strength", "heal", "heal_fraction", "recovery", "wet", "adhesion", "flammable", "burning", "frost", "agility", "brittle", "armor", "blind", "gravity", "shock", "paralyze"]

var _remaining := 0.0
var _world_key := ""
var _enemies := {}
var _dead := {}
var _dead_local := {}
var _death_receipts := {}
var _dynamic_spawns := {}
var _spawn_receipts := {}
var _snapshot_seq := 0
var _last_snapshot_seq := 0
var _latest_attack_at := {}
var _latest_swing_at := {}

func _ready() -> void:
	add_to_group("shared_enemy_network")
	add_to_group("network_melee")

func _physics_process(delta: float) -> void:
	var session := get_parent()
	if not session.active():
		_enemies.clear()
		_dead.clear()
		_dead_local.clear()
		_death_receipts.clear()
		_dynamic_spawns.clear()
		_spawn_receipts.clear()
		_snapshot_seq = 0
		_last_snapshot_seq = 0
		_latest_attack_at.clear()
		_latest_swing_at.clear()
		_world_key = ""
		return
	_sync_registry()
	if not multiplayer.is_server():
		return
	_remaining -= delta
	if _remaining > 0.0:
		return
	_remaining = SNAPSHOT_INTERVAL
	_snapshot_seq += 1
	for raw_peer in session.ready_peers:
		var peer := int(raw_peer)
		var avatar := _avatar(peer)
		if avatar == null:
			continue
		var sent_spawns: Dictionary = _spawn_receipts.get(peer, {})
		for id in _dynamic_spawns:
			if not _dead.has(id) and not sent_spawns.has(id):
				var info: Dictionary = _dynamic_spawns[id]
				_receive_spawn.rpc_id(peer, _world_key, id, info.kind, info.pos, info.rot_y, info.name)
				sent_spawns[id] = true
		_spawn_receipts[peer] = sent_spawns
		var states: Array = []
		for id in _enemies:
			var enemy: Node3D = _enemies[id]
			if not is_instance_valid(enemy) or enemy.is_queued_for_deletion():
				continue
			var radius := CAST_RADIUS if enemy.is_in_group("ancient_laser_pillars") else NEARBY_RADIUS
			if enemy is FrostBatScript or avatar.global_position.distance_squared_to(enemy.global_position) <= radius * radius:
				states.append([id, enemy.enemy_network_state()])
		if not states.is_empty():
			_receive_states.rpc_id(peer, _world_key, _snapshot_seq, states)
		var sent: Dictionary = _death_receipts.get(peer, {})
		for id in _dead:
			if not sent.has(id):
				_receive_death.rpc_id(peer, _world_key, id)
				sent[id] = true
		_death_receipts[peer] = sent
	for peer in _death_receipts.keys():
		if not session.ready_peers.has(peer):
			_death_receipts.erase(peer)
			_spawn_receipts.erase(peer)
			_latest_attack_at.erase(peer)
			_latest_swing_at.erase(peer)
	for peer in _spawn_receipts.keys():
		if not session.ready_peers.has(peer):
			_spawn_receipts.erase(peer)

func _sync_registry() -> void:
	var session := get_parent()
	var world: WorldController = session.game.world_controller
	var key := "%s:%d" % [world.get_current_world_id(), world.get_world_seed()]
	if key != _world_key:
		_world_key = key
		_enemies.clear()
		_dead.clear()
		_dead_local.clear()
		_death_receipts.clear()
		_dynamic_spawns.clear()
		_spawn_receipts.clear()
		_snapshot_seq = 0
		_last_snapshot_seq = 0
		_latest_swing_at.clear()
	for enemy in get_tree().get_nodes_in_group("network_enemies"):
		if not is_instance_valid(enemy) or enemy.is_queued_for_deletion():
			continue
		var id: String = enemy.enemy_network_id()
		if id.is_empty():
			continue
		_enemies[id] = enemy
		if not multiplayer.is_server() or _dynamic_spawns.has(id) or _dead.has(id):
			continue
		var kind := ""
		if enemy is FrostBatScript:
			kind = "night_bat" if enemy is NightBatScript else "frost_bat"
		elif enemy.name.begins_with("GiantBeetle_Respawn_"):
			kind = "giant_beetle"
		if not kind.is_empty():
			_dynamic_spawns[id] = {
				"kind": kind,
				"pos": enemy.position,
				"rot_y": enemy.rotation.y,
				"name": String(enemy.name),
			}
	for id in _enemies.keys():
		if not is_instance_valid(_enemies[id]) or _enemies[id].is_queued_for_deletion():
			_enemies.erase(id)

func is_replica() -> bool:
	return get_parent().active() and not multiplayer.is_server()

func forward_hit(enemy: Node3D, effects: Dictionary, context: Dictionary) -> void:
	if not get_parent().active() or not is_instance_valid(enemy):
		return
	_sync_registry()
	_request_hit.rpc_id(1, _world_key, enemy.enemy_network_id(), effects, String(context.get("source", "")) in ["法杖飞弹", "药剂爆炸", "火焰溅射", "药瓶溅射", "投掷物"])

func mark_dead(enemy: Node3D) -> void:
	if get_parent().active() and multiplayer.is_server() and is_instance_valid(enemy):
		_sync_registry()
		var id: String = enemy.enemy_network_id()
		_dead[id] = true
		_dynamic_spawns.erase(id)
		var pos := enemy.global_position
		for raw_peer in get_parent().ready_peers:
			var peer := int(raw_peer)
			var avatar := _avatar(peer)
			var nearby := avatar != null and _avatar_distance_sq(avatar, pos) <= CAST_RADIUS * CAST_RADIUS
			_receive_death.rpc_id(peer, _world_key, id, nearby)
			var sent: Dictionary = _death_receipts.get(peer, {})
			sent[id] = true
			_death_receipts[peer] = sent

func strike_player(avatar: Node3D, damage: float, impulse: Vector3, source: String, extra_effects: Dictionary = {}) -> void:
	if not is_instance_valid(avatar):
		return
	var peer := _peer_id(avatar)
	if get_parent().active() and multiplayer.is_server() and get_parent().ready_peers.has(peer):
		if damage > 0.0 and avatar.has_method("trigger_hit_flash"):
			avatar.call("trigger_hit_flash")
		_sync_registry()
		_receive_player_strike.rpc_id(peer, _world_key, damage, impulse, source, extra_effects)

func _peer_id(avatar: Node3D) -> int:
	return int(avatar.peer_id)

func _avatar(peer: int) -> Node3D:
	for candidate in get_tree().get_nodes_in_group("network_players"):
		if is_instance_valid(candidate) and _peer_id(candidate) == peer:
			return candidate
	return null

func _avatar_distance_sq(avatar: Node3D, point: Vector3) -> float:
	var d2 := avatar.global_position.distance_squared_to(point)
	if avatar.has_method("get_payload_position"):
		var payload_pos: Vector3 = avatar.get_payload_position()
		d2 = minf(d2, payload_pos.distance_squared_to(point))
	return d2

@rpc("authority", "call_remote", "unreliable_ordered", 2)
func _receive_states(key: String, seq: int, states: Array) -> void:
	if not is_replica():
		return
	_sync_registry()
	if key != _world_key or seq <= _last_snapshot_seq:
		return
	_last_snapshot_seq = seq
	for state in states:
		var enemy: Node3D = _enemies.get(state[0])
		if is_instance_valid(enemy) and not enemy.is_queued_for_deletion():
			enemy.apply_enemy_network_state(state[1])

@rpc("authority", "call_remote", "reliable")
func _receive_spawn(key: String, id: String, kind: String, pos: Vector3, rot_y: float, node_name: String) -> void:
	if not is_replica():
		return
	_sync_registry()
	if key != _world_key or _dead_local.has(id) or _enemies.has(id):
		return
	if not pos.is_finite() or not is_finite(rot_y):
		return
	var world: WorldController = get_parent().game.world_controller
	if world == null:
		return
	var parent: Node3D = null
	if world._current_world_node != null and is_instance_valid(world._current_world_node):
		parent = world._current_world_node.get_node_or_null("Props") as Node3D
	if parent == null:
		parent = world.get_world_items_parent()
	if parent == null:
		return
	if kind in ["frost_bat", "night_bat"]:
		var bat: FrostBatScript = NightBatScript.new() if kind == "night_bat" else FrostBatScript.new()
		bat.network_spawn = id
		bat.position = pos
		bat.rotation.y = rot_y
		parent.add_child(bat)
		_enemies[id] = bat
	elif kind == "giant_beetle":
		var beetle := GiantBeetleScript.new()
		beetle.name = node_name if not node_name.is_empty() else "GiantBeetle_Respawn"
		beetle.position = pos
		beetle.rotation.y = rot_y
		parent.add_child(beetle)
		beetle.setup()
		beetle._network_spawn = id
		_enemies[id] = beetle

@rpc("authority", "call_remote", "reliable")
func _receive_death(key: String, id: String, play_fx := false) -> void:
	if not is_replica():
		return
	_sync_registry()
	if key != _world_key:
		return
	_dead_local[id] = true
	var enemy: Node3D = _enemies.get(id)
	_enemies.erase(id)
	if is_instance_valid(enemy):
		if play_fx and enemy.has_method("play_death_fx"):
			enemy.call("play_death_fx")
		enemy.queue_free()

@rpc("authority", "call_remote", "reliable")
func _receive_player_strike(key: String, damage: float, impulse: Vector3, source: String, extra_effects: Dictionary = {}) -> void:
	if not is_replica():
		return
	_sync_registry()
	if key != _world_key:
		return
	var player: PlayerController = get_parent().game.player
	if not is_instance_valid(player):
		return
	var launch := impulse if source == "古代弹板" else player.get_mass_scaled_impact_velocity(impulse)
	if damage > 0.0:
		InteractionResolver.apply_damage_points(player, damage, {"source": source, "direct": true})
	if not extra_effects.is_empty():
		InteractionResolver.resolve(player, extra_effects, {"source": source, "direct": true})
	if launch.length_squared() > 0.0001:
		player.launch_from_trap(launch)

@rpc("any_peer", "call_remote", "reliable")
func _request_hit(key: String, id: String, effects: Dictionary, projectile: bool) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not get_parent().active() or not get_parent().ready_peers.has(peer):
		return
	_sync_registry()
	var enemy: Node3D = _enemies.get(id)
	var avatar := _avatar(peer)
	var radius := CAST_RADIUS if projectile else CONTACT_RADIUS
	if key != _world_key or not is_instance_valid(enemy) or enemy.is_queued_for_deletion() or avatar == null or _avatar_distance_sq(avatar, enemy.global_position) > radius * radius:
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
	enemy.apply_interaction(effects, {"source": "联机打击", "direct": true, "melee_attack": not projectile, "hit_from": avatar.global_position})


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
		if event.has("gravity") or not (radius is float or radius is int) or not is_finite(radius) or radius <= 0.0 or radius > 8.0 or not event.get("explosive") is bool:
			return
	else:
		var radius: Variant = event.get("wet_radius", 0.0)
		if not (radius is float or radius is int) or not is_finite(float(radius)) or radius < 0.0 or radius > 8.0:
			return
		var units: Variant = event.get("units")
		if not (units is float or units is int) or not is_finite(units) or units < 0.0 or units > 20.0 or not event.get("tint") is Color:
			return
		if event.has("gravity"):
			var def := ItemDatabase.get_item(event.item_id) if event.get("item_id") is String else null
			var splash: Variant = event.get("splash_radius")
			if def == null or def.shatter_radius <= 0.0 or units > def.container_capacity + 0.0001:
				return
			if not event.gravity is float or not is_finite(event.gravity) or event.gravity <= 0.0 or event.gravity > units + 0.0001:
				return
			if not splash is float or not is_finite(splash) or splash < 0.0 or splash > def.shatter_radius * 2.0 + 0.0001:
				return
	_play_remote_vial(event)
	_relay_vial_fx(event, peer)

@rpc("authority", "call_remote", "reliable")
func _receive_vial_fx(key: String, event: Dictionary) -> void:
	if not is_replica():
		return
	_sync_registry()
	if key == _world_key:
		_play_remote_vial(event)

func _play_remote_vial(event: Dictionary) -> void:
	Combustion.play_vial_fx(get_tree(), event)
	if event.has("gravity"):
		var world: WorldController = get_parent().game.world_controller
		ThrownVialScript.spawn_impact_well(world.get_world_items_parent(), event)

func send_melee_sweep(start: Vector3, direction: Vector3, reach: float, fire: bool) -> void:
	if not get_parent().active():
		return
	_sync_registry()
	if multiplayer.is_server():
		_relay_melee(1, start, direction, reach, fire)
	else:
		_request_melee.rpc_id(1, _world_key, start, direction, reach, fire)

@rpc("any_peer", "reliable")
func _request_melee(key: String, start: Vector3, direction: Vector3, reach: float, fire: bool) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not get_parent().active() or not get_parent().ready_peers.has(peer):
		return
	_sync_registry()
	var avatar := _avatar(peer)
	direction.y = 0.0
	if key != _world_key or avatar == null or not start.is_finite() or _avatar_distance_sq(avatar, start) > 3.5 * 3.5:
		return
	if not direction.is_finite() or direction.is_zero_approx() or not is_finite(reach) or reach < MeleeSweep.REACH or reach > MeleeSweep.REACH * 2.0:
		return
	var now := Time.get_ticks_msec()
	if now - int(_latest_swing_at.get(peer, -1000)) < 240:
		return
	_latest_swing_at[peer] = now
	_relay_melee(peer, start, direction.normalized(), reach, fire)

func _relay_melee(peer: int, start: Vector3, direction: Vector3, reach: float, fire: bool) -> void:
	if peer != 1:
		_play_melee(peer, start, direction, reach, fire)
	for other in get_parent().ready_peers:
		if other != peer:
			_receive_melee.rpc_id(other, _world_key, peer, start, direction, reach, fire)

@rpc("authority", "reliable")
func _receive_melee(key: String, peer: int, start: Vector3, direction: Vector3, reach: float, fire: bool) -> void:
	_sync_registry()
	if is_replica() and key == _world_key:
		_play_melee(peer, start, direction, reach, fire)

func _play_melee(peer: int, start: Vector3, direction: Vector3, reach: float, fire: bool) -> void:
	var avatar := _avatar(peer)
	if avatar != null:
		avatar.animate_melee_sweep(direction)
	MeleeSweep.play_visual(get_parent().game.player.get_parent(), start, direction, reach, fire)

func broadcast_projectile_visual(kind: String, params: Dictionary) -> void:
	if not get_parent().active():
		return
	_sync_registry()
	if multiplayer.is_server():
		_relay_projectile_visual(kind, params, 1)
	else:
		_request_projectile_visual.rpc_id(1, _world_key, kind, params)

@rpc("any_peer", "call_remote", "reliable")
func _request_projectile_visual(key: String, kind: String, params: Dictionary) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not get_parent().active() or not get_parent().ready_peers.has(peer):
		return
	_sync_registry()
	if key != _world_key or kind != "thrown_vial":
		return
	var start: Variant = params.get("start")
	var vel: Variant = params.get("velocity")
	var item_id: Variant = params.get("item_id")
	var avatar := _avatar(peer)
	if avatar == null or not start is Vector3 or not start.is_finite() or not vel is Vector3 or not vel.is_finite() or not item_id is String:
		return
	if _avatar_distance_sq(avatar, start) > 6.0 * 6.0 or ItemDatabase.get_item(item_id) == null:
		return
	var clean := {"item_id": item_id, "start": start, "velocity": vel.limit_length(40.0)}
	var def := ItemDatabase.get_item(item_id)
	if def.shatter_radius > 0.0:
		var strength: Variant = params.get("gravity", 0.0)
		var radius: Variant = params.get("radius", 0.0)
		if not strength is float or not radius is float or not is_finite(strength) or not is_finite(radius):
			return
		clean.gravity = clampf(strength, 0.0, ThrownVialScript.max_dose_scale_for_capacity(def.container_capacity))
		clean.radius = clampf(radius, 0.0, def.shatter_radius * 2.0)
	_spawn_projectile_visual(kind, clean)
	_relay_projectile_visual(kind, clean, peer)

func _relay_projectile_visual(kind: String, params: Dictionary, origin_peer: int) -> void:
	var at: Variant = params.get("start", params.get("origin", params.get("at", Vector3.ZERO)))
	if not at is Vector3 or not at.is_finite():
		return
	for raw_peer in get_parent().ready_peers:
		var peer := int(raw_peer)
		if peer == origin_peer:
			continue
		var avatar := _avatar(peer)
		if avatar != null and _avatar_distance_sq(avatar, at) <= CAST_RADIUS * CAST_RADIUS:
			_receive_projectile_visual.rpc_id(peer, _world_key, kind, params)

@rpc("authority", "call_remote", "reliable")
func _receive_projectile_visual(key: String, kind: String, params: Dictionary) -> void:
	if not is_replica():
		return
	_sync_registry()
	if key == _world_key:
		_spawn_projectile_visual(kind, params)

func _spawn_projectile_visual(kind: String, params: Dictionary) -> void:
	var world: WorldController = get_parent().game.world_controller
	if world == null:
		return
	var parent: Node3D = world.get_world_items_parent()
	if parent == null:
		parent = get_parent().game.player.get_parent() as Node3D
	if parent == null:
		return
	match kind:
		"bubble_bomb":
			var start: Variant = params.get("start")
			var velocity: Variant = params.get("velocity")
			var landing: Variant = params.get("landing")
			var flight_time := float(params.get("flight_time", 1.0))
			var splash_radius := float(params.get("splash_radius", BubbleFlowerScript.BOMB_SPLASH_RADIUS))
			if start is Vector3 and velocity is Vector3 and landing is Vector3 and start.is_finite() and velocity.is_finite() and landing.is_finite():
				var bomb := BubbleFlowerScript.BubbleBomb.new()
				parent.add_child(bomb)
				bomb.launch_visual(start, velocity, landing, flight_time, splash_radius)
		"floatstone_bolt":
			var start: Variant = params.get("start")
			var direction: Variant = params.get("direction")
			var speed := float(params.get("speed", FloatstoneBoltScript.BOLT_SPEED))
			var max_range := float(params.get("max_range", FloatstoneBoltScript.BOLT_RANGE))
			if start is Vector3 and direction is Vector3 and start.is_finite() and direction.is_finite():
				var bolt := FloatstoneBoltScript.new()
				bolt.name = "FloatstoneBoltVisual"
				parent.add_child(bolt)
				bolt.launch_visual(start, direction, speed, max_range)
		"thrown_vial":
			var start: Variant = params.get("start")
			var velocity: Variant = params.get("velocity")
			var item_id := String(params.get("item_id", ""))
			if start is Vector3 and velocity is Vector3 and start.is_finite() and velocity.is_finite() and not item_id.is_empty():
				var vial := ThrownVialScript.new()
				parent.add_child(vial)
				vial.launch_visual(item_id, start, velocity, world, params.get("gravity", 0.0), params.get("radius", 0.0))
		"spore_pellet", "fire_pellet":
			var start: Variant = params.get("start")
			var velocity: Variant = params.get("velocity")
			var landing: Variant = params.get("landing", Vector3.INF)
			var flight_time := float(params.get("flight_time", GiantSporeFlowerScript.PELLET_FLIGHT_TIME_MIN))
			var splash_radius := float(params.get("splash_radius", GiantSporeFlowerScript.PELLET_SPLASH_RADIUS))
			if start is Vector3 and velocity is Vector3 and start.is_finite() and velocity.is_finite():
				var safe_landing: Vector3 = landing if (landing is Vector3 and landing.is_finite()) else Vector3.INF
				var pellet := FireFlower.FirePellet.new() if kind == "fire_pellet" else GiantSporeFlowerScript.SporePellet.new()
				parent.add_child(pellet)
				pellet.launch_visual(start, velocity, safe_landing, flight_time, splash_radius)
		"spore_flower_volley":
			_spawn_spore_flower_volley(parent, params)
		"spore_flower_slam":
			_play_spore_flower_slam(params)

func _spawn_spore_flower_volley(parent: Node3D, params: Dictionary, fallback_origin: Vector3 = Vector3.INF) -> void:
	if parent == null:
		return
	var pellets: Variant = params.get("pellets")
	if pellets is Array:
		for entry in pellets:
			if not entry is Dictionary:
				continue
			var start: Variant = entry.get("start", entry.get("origin", fallback_origin))
			var vel: Variant = entry.get("velocity")
			var landing: Variant = entry.get("landing", Vector3.INF)
			var flight_time := float(entry.get("flight_time", GiantSporeFlowerScript.PELLET_FLIGHT_TIME_MIN))
			var splash_radius := float(entry.get("splash_radius", GiantSporeFlowerScript.PELLET_SPLASH_RADIUS))
			if start is Vector3 and vel is Vector3 and start.is_finite() and vel.is_finite():
				var safe_landing: Vector3 = landing if (landing is Vector3 and landing.is_finite()) else Vector3.INF
				var pellet := GiantSporeFlowerScript.SporePellet.new()
				parent.add_child(pellet)
				pellet.launch_visual(start, vel, safe_landing, flight_time, splash_radius)
		return
	var origin: Variant = params.get("origin", params.get("start", fallback_origin))
	var velocities: Variant = params.get("velocities")
	if origin is Vector3 and origin.is_finite() and velocities is Array:
		var landings: Variant = params.get("landings")
		var flight_times: Variant = params.get("flight_times")
		var default_splash := float(params.get("splash_radius", GiantSporeFlowerScript.PELLET_SPLASH_RADIUS))
		for idx in velocities.size():
			var vel: Variant = velocities[idx]
			if vel is Vector3 and vel.is_finite():
				var landing := Vector3.INF
				if landings is Array and idx < landings.size() and landings[idx] is Vector3 and landings[idx].is_finite():
					landing = landings[idx]
				var ft := GiantSporeFlowerScript.PELLET_FLIGHT_TIME_MIN
				if flight_times is Array and idx < flight_times.size():
					ft = float(flight_times[idx])
				var pellet := GiantSporeFlowerScript.SporePellet.new()
				parent.add_child(pellet)
				pellet.launch_visual(origin, vel, landing, ft, default_splash)

func _play_spore_flower_slam(params: Dictionary, fallback_at: Vector3 = Vector3.INF) -> void:
	var raw_at: Variant = params.get("at", fallback_at)
	if not (raw_at is Vector3 and raw_at.is_finite()):
		return
	var at: Vector3 = raw_at
	var radius := maxf(0.5, float(params.get("radius", 4.5)))
	get_tree().call_group("world_particles", "landing_dust_burst", at, radius, 1.35)
	get_tree().call_group("world_particles", "dust", at, 1.55)
	get_tree().call_group("world_particles", "wake_wave", at)
	get_tree().call_group("impact_camera", "shake_impact_at", at, clampf(radius * 0.35, 1.0, 2.0))

func broadcast_combat_event(event_type: String, pos: Vector3, payload: Dictionary = {}) -> void:
	if not get_parent().active() or not multiplayer.is_server() or not pos.is_finite():
		return
	_sync_registry()
	for raw_peer in get_parent().ready_peers:
		var peer := int(raw_peer)
		var avatar := _avatar(peer)
		if avatar != null and _avatar_distance_sq(avatar, pos) <= CAST_RADIUS * CAST_RADIUS:
			_receive_combat_event.rpc_id(peer, _world_key, event_type, pos, payload)

@rpc("authority", "call_remote", "reliable")
func _receive_combat_event(key: String, event_type: String, pos: Vector3, payload: Dictionary) -> void:
	if not is_replica():
		return
	_sync_registry()
	if key != _world_key or not pos.is_finite():
		return
	match event_type:
		"bubble_flower_fire":
			var enemy: Node3D = _enemies.get(String(payload.get("id", "")))
			if is_instance_valid(enemy) and enemy.has_method("play_fire_recoil"):
				enemy.call("play_fire_recoil")
		"patroller_slam_land":
			get_tree().call_group("world_particles", "dust", pos, 1.60)
			get_tree().call_group("impact_camera", "shake_impact_at", pos, 1.50)
		"patroller_wake":
			get_tree().call_group("world_particles", "wake_wave", pos)
			get_tree().call_group("impact_camera", "shake_impact_at", pos, 1.25)
		"beetle_strike":
			var enemy: Node3D = _enemies.get(String(payload.get("id", "")))
			if is_instance_valid(enemy) and enemy.has_method("play_strike_visual"):
				enemy.call("play_strike_visual")
		"spore_flower_fire":
			var enemy: Node3D = _enemies.get(String(payload.get("id", "")))
			if is_instance_valid(enemy) and enemy.has_method("play_fire_recoil"):
				enemy.call("play_fire_recoil")
		"spore_flower_volley":
			var world: WorldController = get_parent().game.world_controller
			var parent: Node3D = world.get_world_items_parent() if world != null else null
			if parent == null and get_parent().game.player != null:
				parent = get_parent().game.player.get_parent() as Node3D
			_spawn_spore_flower_volley(parent, payload, pos)
		"spore_flower_slam":
			_play_spore_flower_slam(payload, pos)
