extends Node

const MIXTURE := preload("res://scripts/data/mixture.gd")
const UPDATE_SECONDS := 0.05
# Keep moving loot bursts below the ENet MTU. Each pose carries a transform and velocity.
const POSES_PER_PACKET := 9
const INTEREST_ENTER_RADIUS := 48.0
const INTEREST_EXIT_RADIUS := 56.0
const INTEREST_CELL_SIZE := 24.0
const POSITION_CHANGE_SQUARED := 0.0004
const DURABILITY_CHANGE := 0.05
# Timed states (e.g. a cracked vial's countdown) tick every frame on the host;
# resend them only once the countdown has moved by this many seconds.
const STATE_TIME_CHANGE := 1.0
const INTERP_SPEED := 18.0
const SNAP_DISTANCE_SQUARED := 16.0
const SETTLE_DISTANCE_SQUARED := 0.000004
const SETTLE_ANGLE_RADIANS := 0.005
const CHEST_FLOAT := preload("res://scripts/world/chest_loot_float.gd")
const Derelict := preload("res://scripts/world/derelict_distiller.gd")

var _sequence := 0
var _items := {}
var _sent_states := {}
var _pending_frames: Array[Dictionary] = []
var _replica_targets: Dictionary = {}
var _settled_replicas: Dictionary = {}
var _claims := {}
var _brewing_users := {}
var _brewing_requests := {}
var _brewing_request_id := 0
var _refinement_requests := {}
var _last_refinement_request := {}
var _distiller_requests := {}
var _distiller_request_id := 0
var _pickup_pending := {}
var _early_drops: Array[WeakRef] = []
var _elapsed := 0.0
var _push_elapsed := 0.0
var _pending_pushes := {}
var _network_open := false
var _was_server := false
var _replicated_key := ""

func _ready() -> void:
	add_to_group("shared_items")

func is_online() -> bool:
	return get_parent().active() and get_parent().game != null

func _process(delta: float) -> void:
	if not is_online():
		if _network_open:
			_clear_network()
		_network_open = false
		return
	_network_open = true
	_was_server = multiplayer.is_server()
	var game = get_parent().game
	if game.is_generating_world or _world_key().is_empty():
		return
	_elapsed += delta
	if multiplayer.is_server():
		if _elapsed >= UPDATE_SECONDS:
			_elapsed = 0.0
			_update_host()
	else:
		_flush_replica_frames()
		_interpolate_replicas(delta)
		_push_elapsed += delta
		if _push_elapsed >= UPDATE_SECONDS:
			_push_elapsed = 0.0
			for id in _pending_pushes:
				_push_item.rpc_id(1, _world_key(), int(id), _pending_pushes[id])
			_pending_pushes.clear()
		if not _early_drops.is_empty():
			var drops := _early_drops.duplicate()
			_early_drops.clear()
			for reference: WeakRef in drops:
				_submit_drop(reference.get_ref())

func notify_spawn_burst() -> void:
	if is_online() and multiplayer.is_server():
		_elapsed = UPDATE_SECONDS

func _clear_network() -> void:
	for id in _distiller_requests.keys():
		_distiller_result(id, false, {})
	for id in _refinement_requests.keys():
		_refinement_result(id, false)
	for id in _brewing_requests.keys():
		_brewing_station_opened(id, {}, 0.0, 0.0)
	_last_refinement_request.clear()
	for id in _items:
		var body := _body(int(id))
		if body != null:
			if _was_server:
				body.network_item_id = 0
				body.loot_owner_peer = 0
				body.is_claimed = false
			else:
				body.queue_free()
	_items.clear()
	_sent_states.clear()
	_claims.clear()
	_brewing_users.clear()
	_brewing_requests.clear()
	_pickup_pending.clear()
	_pending_pushes.clear()
	_pending_frames.clear()
	_replica_targets.clear()
	_settled_replicas.clear()
	_early_drops.clear()
	_replicated_key = ""

func _update_host() -> void:
	var session := get_parent()
	var key := _world_key()
	var connected := multiplayer.get_peers()
	for peer in _last_refinement_request.keys():
		if peer not in connected:
			_last_refinement_request.erase(peer)
	for peer in _sent_states.keys():
		if not session.ready_peers.has(peer):
			_sent_states.erase(peer)
	for id in _claims.keys():
		if not session.ready_peers.has(_claims[id]):
			_claims.erase(id)
			var drop := _body(id)
			if is_instance_valid(drop):
				drop.is_claimed = false
	for id in _brewing_users.keys():
		var lease_peer := int(_brewing_users[id].get("peer", 0))
		if lease_peer != 1 and not session.ready_peers.has(lease_peer):
			_brewing_users.erase(id)
	for id in _items.keys():
		var existing := _body(id)
		if not is_instance_valid(existing) or existing.is_queued_for_deletion():
			_items.erase(id)
			_claims.erase(id)
			_brewing_users.erase(id)

	var interest := _index_ground_items()
	var encoded := {}
	for peer in session.ready_peers:
		if not connected.has(int(peer)):
			continue
		var avatar := _actor(int(peer))
		if avatar == null:
			continue
		var cache: Dictionary = _sent_states.get(peer, {})
		var full: bool = cache.get("key") != key
		var prior: Dictionary = cache.get("items", {}) if not full else {}
		var delta := _items_delta(interest, avatar.global_position, prior, encoded)
		if full or not delta.reliable_changes.is_empty() or not delta.removed.is_empty():
			_receive_items.rpc_id(int(peer), key, full, delta.reliable_changes, delta.removed)
		if not full and not delta.poses.is_empty():
			var batch := {}
			for id in delta.poses:
				batch[id] = delta.poses[id]
				if batch.size() == POSES_PER_PACKET:
					_receive_item_poses.rpc_id(int(peer), key, batch)
					batch = {}
			if not batch.is_empty():
				_receive_item_poses.rpc_id(int(peer), key, batch)
		_sent_states[peer] = {"key": key, "items": delta.visible}

func _index_ground_items() -> Dictionary:
	var session := get_parent()
	var tracker: CargoTracker = session.game.cargo_tracker
	var cells := {}
	var cargo := {}
	for node in get_tree().get_nodes_in_group("physical_items"):
		var body := node as PhysicalItem
		if body == null or body.is_queued_for_deletion() or (body.is_claimed and not _claims.has(body.network_item_id)):
			continue
		if body.network_item_id == 0:
			_register_host_item(body)
		if body.loot_owner_peer > 1 and not session.ready_peers.has(body.loot_owner_peer):
			body.loot_owner_peer = 0
		var offset := body.global_position - tracker.ship_center
		if absf(offset.x) < GameConfig.SHIP_HALF_W and absf(offset.z) < GameConfig.SHIP_HALF_D \
				and tracker.is_aabb_fully_inside(body.get_world_aabb()):
			cargo[body.network_item_id] = body
			continue
		var cell := _interest_cell(Vector2(body.global_position.x, body.global_position.z))
		if not cells.has(cell):
			cells[cell] = []
		cells[cell].append(body)
	return {"cells": cells, "cargo": cargo}

func _interest_cell(pos: Vector2) -> Vector2i:
	return Vector2i((pos / INTEREST_CELL_SIZE).floor())

func _items_delta(interest: Dictionary, at: Vector3, prior: Dictionary, encoded: Dictionary) -> Dictionary:
	var center := Vector2(at.x, at.z)
	var margin := Vector2.ONE * INTEREST_EXIT_RADIUS
	var first := _interest_cell(center - margin)
	var last := _interest_cell(center + margin)
	var nearby: Dictionary = interest.cargo.duplicate()
	for x in range(first.x, last.x + 1):
		for z in range(first.y, last.y + 1):
			for body: PhysicalItem in interest.cells.get(Vector2i(x, z), []):
				var id := body.network_item_id
				var radius := INTEREST_EXIT_RADIUS if prior.has(id) else INTEREST_ENTER_RADIUS
				var pos := Vector2(body.global_position.x, body.global_position.z)
				if pos.distance_squared_to(center) <= radius * radius:
					nearby[id] = body
	var visible := {}
	var changes := {}
	var reliable_changes := {}
	var poses := {}
	var removed: Array[int] = []
	for id in nearby:
		var body: PhysicalItem = nearby[id]
		var previous: Dictionary = prior.get(id, {})
		if _matches_metadata(body, previous):
			if _matches_transform(body, previous):
				visible[id] = previous
				continue
			var updated := previous.duplicate()
			updated["transform"] = body.global_transform
			visible[id] = updated
			changes[id] = updated
			poses[id] = {"t": body.global_transform, "v": body.linear_velocity}
			continue
		if not encoded.has(id):
			encoded[id] = _encode(body)
		visible[id] = encoded[id]
		changes[id] = encoded[id]
		reliable_changes[id] = encoded[id]
	for id in prior:
		if not nearby.has(id):
			removed.append(int(id))
	return {"visible": visible, "changes": changes, "reliable_changes": reliable_changes, "poses": poses, "removed": removed}

func _matches_metadata(body: PhysicalItem, previous: Dictionary) -> bool:
	if previous.is_empty() or previous.count != body.count or previous.owner != body.loot_owner_peer:
		return false
	if previous.cargo != (body.get_parent() == get_parent().game.persistent_cargo):
		return false
	if absf(float(previous.dur) - body.durability) > DURABILITY_CHANGE or (body.durability == 100.0 and previous.dur != 100.0):
		return false
	if body.item_id == "distiller":
		# Ordinary wear already sends progress about every 0.2s. Also send slot
		# changes immediately, including the final fraction of a burn and timed vials.
		if previous.get("revision") != body.distiller_revision or previous.get("burning") != body.is_distilling():
			return false
		if body.distiller_liquid != null and not previous.burning and not _states_match(previous.distiller_liquid.states, body.distiller_liquid.states):
			return false
		if body.distiller_fuel != null and not _states_match(previous.distiller_fuel.states, body.distiller_fuel.states):
			return false
	return float(previous.get("brew_wear", 0.0)) == body.brewing_wear_applied \
			and previous.contents == body.contents and _states_match(previous.states, body.states) \
			and previous.surface == body.surface_channels

static func _states_match(sent: Dictionary, current: Dictionary) -> bool:
	if sent == current:
		return true
	if sent.size() != current.size():
		return false
	for key in current:
		if not sent.has(key):
			return false
		var a: Variant = sent[key]
		var b: Variant = current[key]
		if a is Dictionary and b is Dictionary and a.has("remaining") and b.has("remaining"):
			var a_rest: Dictionary = a.duplicate()
			var b_rest: Dictionary = b.duplicate()
			a_rest.erase("remaining")
			b_rest.erase("remaining")
			if a_rest != b_rest or absf(float(a.remaining) - float(b.remaining)) >= STATE_TIME_CHANGE:
				return false
		elif a != b:
			return false
	return true

func _matches_transform(body: PhysicalItem, previous: Dictionary) -> bool:
	var last_transform: Transform3D = previous.transform
	var transform := body.global_transform
	return last_transform.origin.distance_squared_to(transform.origin) < POSITION_CHANGE_SQUARED \
			and last_transform.basis.is_equal_approx(transform.basis)

func _matches_last_sent(body: PhysicalItem, previous: Dictionary) -> bool:
	return _matches_metadata(body, previous) and _matches_transform(body, previous)

func _register_host_item(body: PhysicalItem) -> void:
	_sequence += 1
	body.network_item_id = _sequence
	_items[_sequence] = weakref(body)

func _body(id: int) -> PhysicalItem:
	var reference: WeakRef = _items.get(id)
	return reference.get_ref() if reference != null else null

func _encode(body: PhysicalItem) -> Dictionary:
	var data := {"item": body.item_id, "count": body.count, "dur": body.durability,
		"brew_wear": body.brewing_wear_applied,
		"contents": body.contents.duplicate(true), "states": body.states.duplicate(true),
		"surface": body.surface_channels.duplicate(true), "transform": body.global_transform,
		"cargo": body.get_parent() == get_parent().game.persistent_cargo, "owner": body.loot_owner_peer}
	if body.item_id == "distiller":
		data["revision"] = body.distiller_revision
		data["burning"] = body.is_distilling()
		data["distiller_liquid"] = SaveManager.serialize_item_instance(body.distiller_liquid)
		data["distiller_fuel"] = SaveManager.serialize_item_instance(body.distiller_fuel)
		if body is Derelict:
			data["repaired"] = body.repaired
	return data

@rpc("authority", "call_remote", "reliable")
func _receive_items(key: String, full: bool, changes: Dictionary, removed: Array[int]) -> void:
	_pending_frames.append({"key": key, "full": full, "changes": changes, "removed": removed})

@rpc("authority", "call_remote", "unreliable_ordered")
func _receive_item_poses(key: String, poses: Dictionary) -> void:
	if key != _world_key() or key != _replicated_key:
		return
	var now_ms := Time.get_ticks_msec()
	for id in poses:
		var item_id := int(id)
		var body := _body(item_id)
		if not is_instance_valid(body) or body.is_queued_for_deletion():
			continue
		var pose: Variant = poses[id]
		if not pose is Dictionary:
			continue
		var xf: Variant = pose.get("t")
		if not xf is Transform3D or not xf.is_finite():
			continue
		var vel_v: Variant = pose.get("v", Vector3.ZERO)
		var vel: Vector3 = vel_v if vel_v is Vector3 and vel_v.is_finite() else Vector3.ZERO
		_replica_targets[item_id] = {"transform": xf, "vel": vel, "time_ms": now_ms}
		_settled_replicas.erase(item_id)

func _flush_replica_frames() -> void:
	var key := _world_key()
	for frame in _pending_frames.duplicate():
		if frame.key != key:
			continue
		var changes: Dictionary = frame.changes
		if not _replicated_key.is_empty() and _replicated_key != key:
			_discard_frames_for(_replicated_key)
		_replicated_key = key
		if bool(frame.full):
			for id in _items.keys():
				if not changes.has(id):
					_remove_replica(int(id))
		for id in frame.removed:
			_remove_replica(id)
		for id in changes:
			_apply_replica(int(id), changes[id])
		_pending_frames.erase(frame)

func _discard_frames_for(key: String) -> void:
	for frame in _pending_frames.duplicate():
		if frame.key == key:
			_pending_frames.erase(frame)

# Leaving the interest radius also removes a replica. Only a real opening or
# break should turn it to dust, before the next ordinary removal delta arrives.
func on_backpack_destroyed(id: int) -> void:
	if not is_online() or not multiplayer.is_server():
		return
	for peer in get_parent().ready_peers:
		if _sent_states.get(peer, {}).get("items", {}).has(id):
			_dissolve_backpack.rpc_id(peer, _world_key(), id)

@rpc("authority", "call_remote", "reliable")
func _dissolve_backpack(key: String, id: int) -> void:
	if key != _world_key():
		return
	_flush_replica_frames()
	var body := _body(id)
	if is_instance_valid(body) and body.item_id == "old_backpack":
		body.dissolve_backpack()
		_remove_replica(id)

func _remove_replica(id: int) -> void:
	var body := _body(id)
	_items.erase(id)
	_replica_targets.erase(id)
	_settled_replicas.erase(id)
	if is_instance_valid(body):
		if body.has_method("notify_replica_removed"):
			body.notify_replica_removed()
		body.is_claimed = true
		body.queue_free()

func _interpolate_replicas(delta: float) -> void:
	if _replica_targets.is_empty():
		return
	var weight := clampf(delta * INTERP_SPEED, 0.0, 1.0)
	var stale: Array[int] = []
	for id in _replica_targets:
		var item_id := int(id)
		if _settled_replicas.has(item_id):
			continue
		var body := _body(item_id)
		if not is_instance_valid(body) or body.is_queued_for_deletion():
			stale.append(item_id)
			continue
		var entry: Dictionary = _replica_targets[id]
		var target: Transform3D = entry.transform
		var dist_sq := body.global_position.distance_squared_to(target.origin)
		if dist_sq > SNAP_DISTANCE_SQUARED:
			body.global_transform = target
			_settled_replicas[item_id] = true
			continue
		var q_cur := body.global_basis.get_rotation_quaternion()
		var q_tgt := target.basis.get_rotation_quaternion()
		if dist_sq <= SETTLE_DISTANCE_SQUARED and q_cur.angle_to(q_tgt) < SETTLE_ANGLE_RADIANS:
			body.global_transform = target
			_settled_replicas[item_id] = true
			continue
		body.global_position = body.global_position.lerp(target.origin, weight)
		body.global_basis = Basis(q_cur.slerp(q_tgt, weight))
	for item_id in stale:
		_replica_targets.erase(item_id)
		_settled_replicas.erase(item_id)

func _apply_replica(id: int, data: Dictionary) -> void:
	var game = get_parent().game
	var parent: Node3D = game.persistent_cargo if data.cargo else game.world_controller.get_world_items_parent()
	if not is_instance_valid(parent):
		return
	var body := _body(id)
	var is_new := not is_instance_valid(body) or body.is_queued_for_deletion()
	if is_new:
		body = Derelict.new() if data.has("repaired") else PhysicalItem.new()
		if body is Derelict:
			body.repaired = data.repaired
		body.network_item_id = id
		parent.add_child(body)
		body.setup_from_instance(_decode(data))
		body.freeze = true
		_items[id] = weakref(body)
		if int(data.owner) > 0:
			body.add_child(CHEST_FLOAT.new())
	else:
		if body.get_parent() != parent:
			body.reparent(parent, true)
		var mass_changed: bool = body.contents != data.contents or body.surface_channels != data.surface or body.states != data.states
		body.states = data.states.duplicate(true)
		body.contents = data.contents.duplicate(true)
		body.surface_channels = data.surface.duplicate(true)
		if body.count != int(data.count):
			body.update_count(int(data.count))
		elif mass_changed:
			body.refresh_mass_and_buoyancy()
		body.durability = float(data.dur)
		body._sync_state_group()
		body._update_hp_bar_visual()
	if body is Derelict:
		body.restore_condition(data.repaired)
	if body.item_id == "distiller":
		SaveManager.restore_distiller_slots(body, data)
		body.distiller_revision = int(data.revision)
	body.brewing_wear_applied = float(data.get("brew_wear", 0.0))
	body.freeze = true
	body.loot_owner_peer = int(data.owner)
	var target_xf: Transform3D = data.transform
	var now_ms := Time.get_ticks_msec()
	_replica_targets[id] = {"transform": target_xf, "vel": Vector3.ZERO, "time_ms": now_ms}
	if is_new:
		body.global_transform = target_xf
		_settled_replicas[id] = true
	else:
		_settled_replicas.erase(id)

func _decode(data: Dictionary) -> ItemInstance:
	return ItemInstance.new(data.item, int(data.count), float(data.dur), data.contents, data.states, data.surface)

func register_local_drop(body: PhysicalItem) -> void:
	if not is_online() or multiplayer.is_server():
		return
	body.freeze = true
	_early_drops.append(weakref(body))

func _submit_drop(body: PhysicalItem) -> void:
	if not is_instance_valid(body) or body.is_queued_for_deletion():
		return
	_spawn_drop.rpc_id(1, _world_key(), _encode(body), body.linear_velocity, body.angular_velocity)
	body.is_claimed = true
	body.queue_free()

@rpc("any_peer", "call_remote", "reliable")
func _spawn_drop(key: String, data: Dictionary, velocity: Vector3, spin: Vector3) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not _accept(peer, key) or not velocity.is_finite() or not spin.is_finite():
		return
	var definition := ItemDatabase.get_item(String(data.get("item", "")))
	var xf: Variant = data.get("transform")
	if definition == null or definition.requires_container or not xf is Transform3D:
		return
	if not xf.is_finite() or absf(xf.basis.determinant()) < 0.00001 or _actor_distance(_actor(peer), xf.origin) > 14.0:
		return
	var amount: Variant = data.get("count")
	var durability: Variant = data.get("dur")
	if not amount is int or amount <= 0 or amount > definition.max_stack:
		return
	if not durability is float or not is_finite(durability) or durability <= 0.0 or durability > 100.0:
		return
	for field in ["contents", "states", "surface"]:
		if not data.get(field) is Dictionary:
			return
	if not _valid_drop_contents(ItemInstance.new(definition.id, amount), data):
		return
	var instance := _decode(data)
	xf = Transform3D(xf.basis.orthonormalized(), xf.origin)
	var body := PhysicalItem.new()
	var parent: Node3D = get_parent().game.world_controller.get_world_items_parent()
	parent.add_child(body)
	body.setup_from_instance(instance)
	body.global_transform = xf
	body.linear_velocity = velocity.limit_length(14.0)
	body.angular_velocity = spin.limit_length(12.0)
	_register_host_item(body)
	notify_spawn_burst()

func _valid_drop_contents(instance: ItemInstance, data: Dictionary) -> bool:
	if not _valid_mixture(data.contents, instance.get_channel_capacity()):
		return false
	for channel in data.surface:
		if not channel is String or channel == "contents":
			return false
		var parts: Variant = data.surface[channel]
		if not parts is Dictionary or not _valid_mixture(parts, instance.get_channel_capacity(channel)):
			return false
	for id in data.states:
		if not id is String or not data.states[id] is Dictionary:
			return false
		var state: Dictionary = data.states[id]
		var remaining: Variant = state.get("remaining", 0.0)
		var strength: Variant = state.get("strength", 1.0)
		if not _finite_number(remaining) or not _finite_number(strength):
			return false
		var multipliers: Variant = state.get("action_multipliers", {})
		if not multipliers is Dictionary:
			return false
		for action in multipliers:
			if not action is String or not _finite_number(multipliers[action]):
				return false
	return true

func _valid_mixture(parts: Dictionary, capacity: float) -> bool:
	for id in parts:
		var amount: Variant = parts[id]
		if not id is String or MIXTURE.substance(id) == null or not _finite_number(amount) or float(amount) <= 0.0:
			return false
	return MIXTURE.fits(MIXTURE.total(parts), capacity)

func _finite_number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))

func request_pickup(body: PhysicalItem) -> bool:
	if not is_online():
		return false
	var id := body.network_item_id
	if multiplayer.is_server() and id == 0:
		_register_host_item(body)
		id = body.network_item_id
	if id <= 0 or _pickup_pending.has(id):
		return true
	if body.loot_owner_peer != 0 and body.loot_owner_peer != multiplayer.get_unique_id():
		get_parent().game.hud.show_toast("这是队友的战利品。")
		return true
	if multiplayer.is_server():
		_grant_pickup(id, 1)
	else:
		_pickup_pending[id] = true
		_pickup_item.rpc_id(1, _world_key(), id)
	return true

@rpc("any_peer", "call_remote", "reliable")
func _pickup_item(key: String, id: int) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not _accept(peer, key) or not _grant_pickup(id, peer):
		_receive_pickup.rpc_id(peer, id, {})

func _grant_pickup(id: int, peer: int) -> bool:
	var body := _body(id)
	var actor := _actor(peer)
	if not is_instance_valid(body) or body.is_claimed or not is_instance_valid(actor):
		return false
	if _actor_distance(actor, body.global_position) > 3.0:
		return false
	if body.loot_owner_peer != 0 and body.loot_owner_peer != peer:
		if peer == 1:
			get_parent().game.hud.show_toast("这是队友的战利品。")
		return false
	if body.item_id == "old_backpack":
		if not preload("res://scripts/world/treasure_chest.gd").open_backpack(body, peer):
			return false
		if peer != 1:
			_receive_pickup.rpc_id(peer, id, {"opened": true})
		notify_spawn_burst()
		return true
	var def := body.get_def()
	if def == null or not def.can_pick_up:
		return false
	body.is_claimed = true
	_claims[id] = peer
	if peer == 1:
		_finish_pickup(id, peer, _store_pickup(_encode(body)))
	else:
		_receive_pickup.rpc_id(peer, id, _encode(body))
	return true

@rpc("authority", "call_remote", "reliable")
func _receive_pickup(id: int, data: Dictionary) -> void:
	if not _pickup_pending.erase(id) or data.get("opened", false):
		return
	if data.is_empty():
		get_parent().game.hud.show_toast("该物品当前无法领取。")
		return
	var taken := _store_pickup(data)
	_pickup_done.rpc_id(1, id, taken)

func _store_pickup(data: Dictionary) -> int:
	var inventory: Inventory = get_parent().game.inventory
	var item := _decode(data)
	var def := item.get_def()
	var taken := 0
	if item.has_instance_data() or def.is_mortar_tool or def.max_stack <= 1:
		if inventory.add_instance(item):
			taken = item.count
	else:
		taken = inventory.add_item(item.item_id, item.count, item.durability)
	get_parent().game.hud.show_toast("吸收了 %s ×%d" % [def.display_name, taken] if taken > 0 else "负重不足，物品仍留在地面。")
	return taken

@rpc("any_peer", "call_remote", "reliable")
func _pickup_done(id: int, taken: int) -> void:
	if multiplayer.is_server():
		_finish_pickup(id, multiplayer.get_remote_sender_id(), taken)

func _finish_pickup(id: int, peer: int, taken: int) -> void:
	if int(_claims.get(id, -1)) != peer:
		return
	_claims.erase(id)
	var body := _body(id)
	if not is_instance_valid(body):
		return
	body.update_count(body.count - clampi(taken, 0, body.count))
	body.is_claimed = body.count <= 0

func request_push(body: PhysicalItem, impulse: Vector3) -> void:
	if is_online() and not multiplayer.is_server():
		var id := body.network_item_id
		_pending_pushes[id] = Vector3(_pending_pushes.get(id, Vector3.ZERO)) + impulse

@rpc("any_peer", "call_remote", "unreliable_ordered")
func _push_item(key: String, id: int, impulse: Vector3) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not _accept(peer, key) or not impulse.is_finite():
		return
	var body := _body(id)
	if is_instance_valid(body) and not body.is_claimed and not body.freeze and _actor_distance(_actor(peer), body.global_position) <= 2.7:
		var flat := Vector3(impulse.x, 0.0, impulse.z)
		body.apply_central_impulse(flat.limit_length(body.mass * 1.8))

# Inventories are peer-local. Reserve the offered items until the host commits
# against the revision seen by the player. Another player may win the same slot.
func request_distiller(body: PhysicalItem, action: String, reserved: Array[ItemInstance], callback: Callable) -> void:
	_distiller_request_id += 1
	_distiller_requests[_distiller_request_id] = {"reserved": reserved, "callback": callback}
	var offer: Array[Dictionary] = []
	for item in reserved:
		offer.append(SaveManager.serialize_item_instance(item))
	_change_distiller.rpc_id(1, _world_key(), body.network_item_id, _distiller_request_id, body.distiller_revision, action, offer)

@rpc("any_peer", "call_remote", "reliable")
func _change_distiller(key: String, id: int, request: int, revision: int, action: String, offer: Array[Dictionary]) -> void:
	if not multiplayer.is_server():
		return
	var peer := multiplayer.get_remote_sender_id()
	var result := {}
	if _accept(peer, key) and not get_parent().game.is_generating_world:
		result = _apply_distiller_request(_actor(peer), _body(id), revision, action, offer)
	_distiller_result.rpc_id(peer, request, not result.is_empty(), result.get("returned", {}))
	if not result.is_empty():
		notify_spawn_burst()

func _apply_distiller_request(actor: Node3D, body: PhysicalItem, revision: int, action: String, offer: Array[Dictionary]) -> Dictionary:
	if not is_instance_valid(body) or body.is_claimed or body.is_queued_for_deletion() or body.durability <= 0.001 \
			or body.item_id != "distiller" or body.distiller_revision != revision or not is_instance_valid(actor) \
			or _actor_distance(actor, body.global_position) > 3.0:
		return {}
	if action == "repair":
		if not body is Derelict or not body.needs_distiller_repair() or offer.size() != Derelict.REPAIR_COST.size():
			return {}
		var parts: Array[ItemInstance] = []
		for part in offer:
			if not part.get("item_id") is String or part.get("count") != 1 or part.get("contents") != {} \
					or part.get("surface_channels") != {} or part.get("states") != {}:
				return {}
			parts.append(ItemInstance.new(part.item_id))
		return {"returned": {}} if body.repair(parts) else {}
	if body.needs_distiller_repair() or action not in ["liquid", "fuel"] or offer.size() > 1:
		return {}
	var existing := body.distiller_liquid if action == "liquid" else body.distiller_fuel
	var incoming: ItemInstance
	if not offer.is_empty():
		incoming = _decode_distiller_vessel(offer[0])
		if not (PhysicalItem.is_distillable_vessel(incoming) if action == "liquid" else PhysicalItem.is_pure_fuel_vessel(incoming)):
			return {}
	elif existing == null:
		return {}
	if action == "liquid":
		body.set_distiller_liquid(incoming)
	else:
		body.set_distiller_fuel(incoming)
	return {"returned": SaveManager.serialize_item_instance(existing)}

func _decode_distiller_vessel(data: Dictionary) -> ItemInstance:
	if not data.get("item_id") is String:
		return null
	var def := ItemDatabase.get_item(data.item_id)
	if def == null or not def.is_container or not def.can_pick_up or def.is_chargeable_weapon() or data.get("count") != 1:
		return null
	if not _finite_number(data.get("durability")) or data.durability <= 0.001 or data.durability > 100.0:
		return null
	for field in ["contents", "surface_channels", "states"]:
		if not data.get(field) is Dictionary:
			return null
	var drop := {"contents": data.contents, "surface": data.surface_channels, "states": data.states}
	if not _valid_drop_contents(ItemInstance.new(def.id), drop):
		return null
	var effects: Dictionary = data.states.get(ItemInstance.DISTILLED_EFFECTS_STATE, {})
	for channel in effects:
		if not channel is String or not _finite_number(effects[channel]) or effects[channel] < 0.0:
			return null
	return SaveManager.deserialize_item_instance(data)

@rpc("authority", "call_remote", "reliable")
func _distiller_result(request: int, committed: bool, returned: Dictionary) -> void:
	var pending: Dictionary = _distiller_requests.get(request, {})
	if pending.is_empty():
		return
	_distiller_requests.erase(request)
	var inventory: Inventory = get_parent().game.inventory
	if not committed:
		for item in pending.reserved:
			inventory.return_disassembled_item(item)
	elif not returned.is_empty():
		inventory.return_disassembled_item(SaveManager.deserialize_item_instance(returned))
	if pending.callback.is_valid():
		pending.callback.call(committed)

func open_brewing_station(body: PhysicalItem, callback: Callable) -> void:
	if multiplayer.is_server():
		if body.network_item_id <= 0:
			_register_host_item(body)
		_grant_brewing_station(1, body, callback)
		return
	_brewing_request_id += 1
	_brewing_requests[_brewing_request_id] = callback
	_open_brewing_station.rpc_id(1, _world_key(), body.network_item_id, _brewing_request_id)

func _grant_brewing_station(peer: int, body: PhysicalItem, reply: Callable) -> void:
	if not is_instance_valid(body) or body.is_claimed or not body.get_def().is_brewing_station:
		reply.call({}, 0.0, 0.0)
		return
	var id := body.network_item_id
	var lease: Dictionary = _brewing_users.get(id, {})
	if not lease.is_empty() and lease.key == _world_key() and (lease.peer == 1 or lease.peer in multiplayer.get_peers()):
		reply.call({}, 0.0, 0.0)
		return
	_brewing_users[id] = {"peer": peer, "key": _world_key()}
	reply.call(body.contents.duplicate(true), body.durability, body.brewing_wear_applied)

@rpc("any_peer", "call_remote", "reliable")
func _open_brewing_station(key: String, id: int, request_id: int) -> void:
	var peer := multiplayer.get_remote_sender_id()
	var body := _body(id)
	if not _accept(peer, key) or not is_instance_valid(body) or _actor_distance(_actor(peer), body.global_position) > 5.0:
		_brewing_station_opened.rpc_id(peer, request_id, {}, 0.0, 0.0)
		return
	_grant_brewing_station(peer, body, func(contents: Dictionary, durability: float, applied_wear: float):
		_brewing_station_opened.rpc_id(peer, request_id, contents, durability, applied_wear))

@rpc("authority", "call_remote", "reliable")
func _brewing_station_opened(request_id: int, contents: Dictionary, durability: float, applied_wear: float) -> void:
	var callback: Callable = _brewing_requests.get(request_id, Callable())
	_brewing_requests.erase(request_id)
	if callback.is_valid():
		callback.call(contents, durability, applied_wear)

func update_brewing_station(body: PhysicalItem, contents: Dictionary, wear: float) -> void:
	if multiplayer.is_server():
		_apply_brewing_update(1, body, contents, wear)
	else:
		_update_brewing_station.rpc_id(1, _world_key(), body.network_item_id, contents, wear)

@rpc("any_peer", "call_remote", "reliable")
func _update_brewing_station(key: String, id: int, contents: Dictionary, wear: float) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and _accept(peer, key):
		_apply_brewing_update(peer, _body(id), contents, wear)

func refine_at_station(body: PhysicalItem, previous: Dictionary, contents: Dictionary, callback: Callable) -> void:
	if multiplayer.is_server():
		callback.call(is_instance_valid(body) and body.contents == previous
				and _apply_brewing_update(1, body, contents, BrewingMinigame.REFINEMENT_WEAR, true))
		return
	_brewing_request_id += 1
	_refinement_requests[_brewing_request_id] = callback
	_refine_at_station.rpc_id(1, _world_key(), body.network_item_id, _brewing_request_id, previous, contents)

@rpc("any_peer", "call_remote", "reliable")
func _refine_at_station(key: String, id: int, request_id: int, previous: Dictionary, contents: Dictionary) -> void:
	if not multiplayer.is_server():
		return
	var peer := multiplayer.get_remote_sender_id()
	var committed := false
	if request_id > int(_last_refinement_request.get(peer, 0)):
		_last_refinement_request[peer] = request_id
		var body := _body(id)
		if _accept(peer, key) and is_instance_valid(body) and _actor_distance(_actor(peer), body.global_position) <= 5.0:
			if body.contents == previous:
				committed = _apply_brewing_update(peer, body, contents, BrewingMinigame.REFINEMENT_WEAR, true)
	_refinement_result.rpc_id(peer, request_id, committed)

@rpc("authority", "call_remote", "reliable")
func _refinement_result(request_id: int, committed: bool) -> void:
	var callback: Callable = _refinement_requests.get(request_id, Callable())
	_refinement_requests.erase(request_id)
	if callback.is_valid():
		callback.call(committed)

func _apply_brewing_update(peer: int, body: PhysicalItem, contents: Dictionary, wear: float, refining: bool = false) -> bool:
	if not is_instance_valid(body) or body.is_claimed or not body.get_def().is_brewing_station:
		return false
	if refining and body.durability < wear:
		return false
	var lease: Dictionary = _brewing_users.get(body.network_item_id, {})
	if lease.get("peer") != peer or lease.get("key") != _world_key():
		return false
	if not is_finite(wear) or wear < 0.0 or wear > BrewingMinigame.REFINEMENT_WEAR:
		return false
	if not _valid_mixture(contents, body.to_item_instance().get_channel_capacity()):
		return false
	body.apply_brewing_update(contents, wear, refining)
	return true

func close_brewing_station(body: PhysicalItem) -> void:
	if multiplayer.is_server():
		_release_brewing_station(1, body.network_item_id)
	else:
		_close_brewing_station.rpc_id(1, body.network_item_id)

@rpc("any_peer", "call_remote", "reliable")
func _close_brewing_station(id: int) -> void:
	if multiplayer.is_server():
		_release_brewing_station(multiplayer.get_remote_sender_id(), id)

func _release_brewing_station(peer: int, id: int) -> void:
	if _brewing_users.has(id) and _brewing_users[id].peer == peer:
		_brewing_users.erase(id)

func request_station_wear(body: PhysicalItem) -> void:
	if is_online() and not multiplayer.is_server():
		_station_wear.rpc_id(1, _world_key(), body.network_item_id)

@rpc("any_peer", "call_remote", "reliable")
func _station_wear(key: String, id: int) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not _accept(peer, key):
		return
	var body := _body(id)
	if is_instance_valid(body) and body.get_def().station_tier > 0 and _actor_distance(_actor(peer), body.global_position) <= 5.0:
		body.consume_craft_durability(CraftingMinigame.WORKBENCH_CRAFT_WEAR)

func _accept(peer: int, key: String) -> bool:
	return multiplayer.is_server() and is_online() and get_parent().ready_peers.has(peer) \
			and key == _world_key() and is_instance_valid(_actor(peer))

func _actor(peer: int) -> Node3D:
	if peer == 1:
		return get_parent().game.player
	for avatar in get_tree().get_nodes_in_group("network_players"):
		if int(avatar.peer_id) == peer:
			return avatar
	return null

func _actor_distance(actor: Node3D, point: Vector3) -> float:
	var dist := actor.global_position.distance_to(point)
	if actor.has_method("get_payload_position"):
		var payload_pos: Vector3 = actor.get_payload_position()
		dist = minf(dist, payload_pos.distance_to(point))
	return dist

func _world_key() -> String:
	var wc: WorldController = get_parent().game.world_controller
	if wc == null or wc.get_current_world_def() == null:
		return ""
	return "%s/%d" % [wc.get_current_world_id(), wc.get_world_seed()]
