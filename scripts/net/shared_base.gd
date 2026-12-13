extends Node

const REPAIR_COST := [{"item_id": "mat_crystal", "count": 1}, {"item_id": "mat_resin", "count": 1}]
const STATE_INTERVAL := 0.25

var _last_state := {}
var _elapsed := 0.0
var _pending := {}
var _next_request := 0
var _incoming_state := {}
var _applying_state := false
var _replica_warping := false
var _warp_cost := 0
var _warp_load := 0.0
var _warp: WarpController
var _last_request_by_peer := {}

func _ready() -> void:
	add_to_group("shared_base")

func is_replica() -> bool:
	return get_parent().active() and not multiplayer.is_server()

func clear_pending_without_refund() -> void:
	_pending.clear()
	_incoming_state.clear()
	_last_state.clear()
	if _replica_warping:
		if _warp != null:
			_warp.reset()
		var session := get_parent()
		if session != null and session.game != null and session.game.persistent_base != null:
			session.game.persistent_base.set_door_locked(false)
			session.game.persistent_base.set_entry_open_immediate()
	_replica_warping = false

func _process(delta: float) -> void:
	var session := get_parent()
	var game = session.game
	if game == null or game.warp_controller == null:
		return
	if _warp == null:
		_warp = game.warp_controller
		_warp.warp_countdown_started.connect(_on_host_countdown)
		_warp.warp_world_swapped.connect(_on_host_world_swapped)
		_warp.warp_completed.connect(_on_host_completed)
	_warp.network_driven = is_replica()
	if not session.active():
		_last_state.clear()
		_incoming_state.clear()
		_last_request_by_peer.clear()
		if _replica_warping:
			_warp.reset()
			game.persistent_base.set_door_locked(false)
			game.persistent_base.set_entry_open_immediate()
		_replica_warping = false
		for id in _pending.keys():
			_receive_result(id, false, "与主机的连接已断开。")
		return
	if is_replica():
		if not game.is_generating_world and not game.in_prep_lab and not game.prep_lab_return_pending and not session._world_transfer_pending and not _incoming_state.is_empty() and not _applying_state:
			_apply_remote_state()
		return
	for peer in _last_request_by_peer.keys():
		if not session.ready_peers.has(peer):
			_last_request_by_peer.erase(peer)
	_elapsed += delta
	if _elapsed >= STATE_INTERVAL:
		_elapsed = 0.0
		_publish()

func _state() -> Dictionary:
	var game = get_parent().game
	var world: WorldDefinition = game.world_controller.get_current_world_def()
	if world == null:
		return {}
	var warp: WarpController = game.warp_controller
	return {"fuel": game.persistent_base.core_fuel_units, "durability": game.persistent_base.core_durability,
		"layer": world.layer, "seed": world.world_seed, "warping": warp.is_warping or warp._in_visual_transition,
		"remaining": warp.countdown_remaining, "cost": _warp_cost, "load": _warp_load}

func _publish() -> void:
	var session := get_parent()
	if not session.active() or not multiplayer.is_server():
		return
	var game = session.game
	if game.is_generating_world or game.in_prep_lab or game.prep_lab_return_pending:
		return
	var state := _state()
	if state.is_empty() or state == _last_state:
		return
	_last_state = state
	for peer in session.ready_peers:
		_receive_state.rpc_id(int(peer), state)

func send_snapshot(peer: int) -> void:
	var state := _state()
	if multiplayer.is_server() and not state.is_empty():
		_receive_state.rpc_id(peer, state)

func _on_host_countdown(_duration: float, cost: int, load_kg: float) -> void:
	if not multiplayer.is_server():
		return
	_warp_cost = cost
	_warp_load = load_kg
	_publish()

func _on_host_world_swapped(_seed: int) -> void:
	_publish()

func _on_host_completed(_world_id: String) -> void:
	_publish()

@rpc("authority", "call_remote", "reliable")
func _receive_state(state: Dictionary) -> void:
	_incoming_state = state

func _apply_remote_state() -> void:
	_applying_state = true
	var state := _incoming_state
	_incoming_state = {}
	var game = get_parent().game
	var base: PersistentBase = game.persistent_base
	var was_warping := _replica_warping
	var old_seed: int = game.world_controller.get_world_seed()
	var old_world: WorldDefinition = game.world_controller.get_current_world_def()
	var old_layer := old_world.layer if old_world != null else 0
	_replica_warping = bool(state.warping)
	_warp.is_warping = _replica_warping
	_warp.countdown_remaining = float(state.remaining)
	base.set_door_locked(_replica_warping)
	var fuel_changed := base.core_fuel_units != float(state.fuel)
	var durability_changed := base.core_durability != float(state.durability)
	base.core_fuel_units = float(state.fuel)
	base.core_durability = float(state.durability)
	if fuel_changed:
		base.fuel_changed.emit(base.core_fuel_units)
	if durability_changed:
		base.device_durability_changed.emit("warp_core", base.core_durability)
	if _replica_warping and not was_warping:
		_warp.warp_countdown_started.emit(float(state.remaining), int(state.cost), float(state.load))
	var changed_world: bool = old_seed != int(state.seed) or old_layer != int(state.layer)
	if int(state.layer) == 2 and changed_world:
		if not game.cargo_tracker.is_player_inside_ship(game.player):
			game.player.reset_position(Vector3(0, 0.15, 0.8))
		if _replica_warping:
			RenderingServer.global_shader_parameter_set("warp_phase", 1.0)
		_warp._execute_world_swap(int(state.seed))
	elif int(state.layer) == 1 and changed_world:
		game.world_controller.load_world_a(false, int(state.seed))
		game.clock.reset_world_clock()
		game.collapse_controller.reset_for_world(game.world_controller.get_current_world_def().collapse_r0, Vector3.ZERO)
		game.player.reset_position(Vector3(0, 0.15, 0.8))
	if was_warping and not _replica_warping:
		RenderingServer.global_shader_parameter_set("warp_phase", 0.0)
		base.play_entry_opening()
		if changed_world or old_layer == 2:
			_warp.warp_completed.emit(game.world_controller.get_current_world_id())
	_applying_state = false

func request_warp(callback: Callable) -> void:
	if multiplayer.is_server():
		callback.call(_perform("warp", 0.0, 1))
	else:
		_submit("warp", 0.0, callback)

func request_fuel(max_units: int, callback: Callable) -> void:
	if _has_pending("fuel"):
		return
	var inventory: Inventory = get_parent().game.inventory
	var originals := {}
	for vessel in inventory.get_containers(true):
		if vessel.is_warp_fuel():
			originals[vessel] = ItemInstance.new(vessel.item_id, vessel.count, vessel.durability, vessel.contents, vessel.states)
	var moved := inventory.consume_fuel_units(max_units)
	if moved <= 0.0:
		return
	var drawn := {}
	for vessel: ItemInstance in originals:
		var portion: ItemInstance = originals[vessel]
		var amount := portion.get_contents_total_units() - vessel.get_contents_total_units()
		if amount > 0.0:
			portion.contents = portion.get_drink_sample(amount)
			drawn[vessel] = portion
	_submit("fuel", moved, callback, drawn)

func request_repair(callback: Callable) -> void:
	if _has_pending("repair"):
		return
	var pieces: Array[ItemInstance] = get_parent().game.inventory.take_ingredients(REPAIR_COST)
	if pieces.is_empty():
		callback.call({"ok": false, "reason": "需要辉能晶 ×1 和导能树脂 ×1。"})
		return
	_submit("repair", 0.0, callback, pieces)

func _has_pending(action: String) -> bool:
	return _pending.values().any(func(record): return record.action == action)

func _submit(action: String, amount: float, callback: Callable, reserved: Variant = null) -> void:
	_next_request += 1
	_pending[_next_request] = {"action": action, "callback": callback, "reserved": reserved}
	_request.rpc_id(1, _next_request, action, amount)

@rpc("any_peer", "call_remote", "reliable")
func _request(id: int, action: String, amount: float) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not multiplayer.is_server():
		return
	if not get_parent().ready_peers.has(peer):
		_receive_result.rpc_id(peer, id, false, "世界同步尚未完成。")
		return
	if id <= int(_last_request_by_peer.get(peer, 0)):
		return
	_last_request_by_peer[peer] = id
	var result := _perform(action, amount, peer)
	_publish()
	_receive_result.rpc_id(peer, id, bool(result.ok), String(result.get("reason", "")))

func _perform(action: String, amount: float, peer: int) -> Dictionary:
	var game = get_parent().game
	var actor := _actor(peer)
	var base: PersistentBase = game.persistent_base
	var warp: WarpController = game.warp_controller
	if not is_instance_valid(actor) or game.is_generating_world or warp.is_warping or warp._in_visual_transition:
		return {"ok": false, "reason": "飞船暂时无法操作。"}
	if not game.cargo_tracker.is_player_inside_ship(actor):
		return {"ok": false, "reason": "请先进入飞船。"}
	match action:
		"warp":
			for member in get_parent().ready_peers:
				var m_actor := _actor(int(member))
				if not is_instance_valid(m_actor):
					continue
				if m_actor.has_method("is_alive") and not bool(m_actor.call("is_alive")):
					continue
				if not game.cargo_tracker.is_player_inside_ship(m_actor):
					return {"ok": false, "reason": "等待所有存活队友进入飞船后才能启动跃迁。"}
			return warp.start_warp()
		"fuel":
			if is_finite(amount) and amount > 0.0 and amount <= 10000.0 and not base.is_device_broken("warp_core"):
				base.add_core_fuel(amount)
				return {"ok": true, "reason": "已向公共跃迁核心注入 %.2f 单位燃料。" % amount}
		"repair":
			if base.core_durability < GameConfig.DEVICE_MAX_DURABILITY - 0.1:
				base.set_device_durability("warp_core", base.core_durability + GameConfig.DEVICE_REPAIR_AMOUNT)
				return {"ok": true, "reason": "已修理公共跃迁核心。"}
	return {"ok": false, "reason": "跃迁核心目前无法执行此操作。"}

func _actor(peer: int) -> Node3D:
	if peer == 1:
		return get_parent().game.player
	for avatar in get_tree().get_nodes_in_group("network_players"):
		if int(avatar.peer_id) == peer:
			return avatar
	return null

@rpc("authority", "call_remote", "reliable")
func _receive_result(id: int, ok: bool, reason: String) -> void:
	if not _pending.has(id):
		return
	var pending: Dictionary = _pending[id]
	_pending.erase(id)
	if not ok:
		_return_reservation(pending)
	var callback: Callable = pending.callback
	if callback.is_valid():
		callback.call({"ok": ok, "reason": reason})

func _return_reservation(pending: Dictionary) -> void:
	var game = get_parent().game
	var inventory: Inventory = game.inventory
	var reserved: Variant = pending.reserved
	if pending.action == "repair":
		for item: ItemInstance in reserved:
			if not inventory.add_instance(item):
				game.interaction_controller.spawn_physical_item(item, game.player.global_position)
	elif pending.action == "fuel":
		for vessel: ItemInstance in reserved:
			var portion: ItemInstance = reserved[vessel]
			if inventory.owns_instance(vessel):
				portion.transfer_to(vessel, INF)
			while portion.get_contents_total_units() > 0.0:
				var bottle := ItemInstance.new("glass_vial")
				if portion.transfer_to(bottle, INF).is_empty():
					break
				game.interaction_controller.spawn_physical_item(bottle, game.player.global_position)
		inventory.inventory_changed.emit()
