class_name WarpController
extends Node

signal warp_countdown_started(duration: float, fuel_spent: int, snapshot_L: float)
signal warp_countdown_tick(remaining: float)
signal warp_swap_requested(next_seed: int)
signal warp_world_swapped(seed: int)
signal warp_completed(new_world_id: String)

var network_driven := false
var is_warping: bool = false
var countdown_remaining: float = 0.0
var _transition_phase: float = 0.0 # 0 = none, 0..1 = dissolve, 1..2 = reconstruct
var _in_visual_transition: bool = false
var _world_swapped_mid_transition: bool = false
var _awaiting_async_swap: bool = false
var _whiteout_fade_tween: Tween = null
var _whiteout_layer: CanvasLayer = null
var _whiteout_rect: ColorRect = null
var _pending_frozen_bodies: Array[PhysicalItem] = []

var persistent_base: PersistentBase
var persistent_cargo: Node3D
var cargo_tracker: CargoTracker
var world_controller: Node
var player: Node3D
var slime_stats: SlimeStats
var inventory: Inventory
var clock: SimulationClock
var collapse_controller: CollapseController

func setup(
	p_base: PersistentBase,
	p_cargo: Node3D,
	p_tracker: CargoTracker,
	p_world_ctrl: Node,
	p_player: Node3D,
	p_stats: SlimeStats,
	p_inv: Inventory,
	p_clock: SimulationClock,
	p_collapse: CollapseController
) -> void:
	persistent_base = p_base
	persistent_cargo = p_cargo
	cargo_tracker = p_tracker
	world_controller = p_world_ctrl
	player = p_player
	slime_stats = p_stats
	inventory = p_inv
	clock = p_clock
	collapse_controller = p_collapse

func reset() -> void:
	is_warping = false
	countdown_remaining = 0.0
	_transition_phase = 0.0
	_in_visual_transition = false
	_world_swapped_mid_transition = false
	_awaiting_async_swap = false
	_pending_frozen_bodies.clear()
	_stop_whiteout_tween()
	_set_whiteout_alpha(0.0)
	if persistent_base != null and persistent_base.has_method("reset_warp_countdown_fx"):
		persistent_base.reset_warp_countdown_fx()
	RenderingServer.global_shader_parameter_set("warp_phase", 0.0)

func can_start_warp() -> Dictionary:
	if is_warping or _in_visual_transition or _awaiting_async_swap:
		return {"ok": false, "reason": "跃迁已在进行中"}
	if slime_stats == null or slime_stats.is_dead:
		return {"ok": false, "reason": "角色已死亡"}
	if world_controller != null and world_controller.is_on_final_world():
		return {"ok": false, "reason": "当前原型仅支持两层世界（A → B），已抵达终点"}
	if persistent_base.core_durability <= 0.001:
		return {"ok": false, "reason": "跃迁核心已损坏，请先修理"}
	if not cargo_tracker.is_player_inside_ship(player):
		return {"ok": false, "reason": "玩家必须完整位于飞船内部才能启动跃迁"}

	var payload := cargo_tracker.compute_payload(slime_stats, inventory, persistent_base.core_fuel_units)

	if bool(payload.get("is_overloaded", false)):
		var used_kg := float(payload.get("used_payload_kg", 0.0))
		var max_kg := float(payload.get("max_payload_kg", cargo_tracker.get_max_payload_kg()))
		return {
			"ok": false,
			"reason": "飞船超载（%.1f / %.1f kg），请卸下部分设施或物资后再跃迁" % [used_kg, max_kg],
			"payload": payload,
		}

	var req_F: int = payload["required_F"]
	if persistent_base.core_fuel_units + 0.0001 < float(req_F):
		return {
			"ok": false,
			"reason": "核心燃料不足（需要 %d 单位，当前 %.2f 单位）" % [req_F, persistent_base.core_fuel_units],
			"payload": payload,
		}
	return {"ok": true, "payload": payload}

func start_warp() -> Dictionary:
	var check := can_start_warp()
	if not check["ok"]:
		return check

	var payload: Dictionary = check["payload"]
	var req_F: int = payload["required_F"]
	# Atomic single deduction
	if not persistent_base.consume_core_fuel(float(req_F)):
		return {"ok": false, "reason": "燃料扣除失败"}

	is_warping = true
	countdown_remaining = GameConfig.WARP_COUNTDOWN_SEC
	if persistent_base != null and persistent_base.has_method("bisect_doorway_threshold") and player != null:
		persistent_base.bisect_doorway_threshold([player])
	persistent_base.set_door_locked(true)
	if persistent_base.has_method("set_warp_countdown_intensity"):
		persistent_base.set_warp_countdown_intensity(0.0, true)
	warp_countdown_started.emit(countdown_remaining, req_F, float(payload["total_L"]))
	return {"ok": true, "fuel_spent": req_F, "snapshot_L": payload["total_L"]}

func _process(delta: float) -> void:
	var total_cd := maxf(GameConfig.WARP_COUNTDOWN_SEC, 0.001)
	if network_driven:
		if is_warping and countdown_remaining > 0.0:
			countdown_remaining = maxf(0.0, countdown_remaining - delta * (clock.time_scale if clock != null else 1.0))
			warp_countdown_tick.emit(countdown_remaining)
			if persistent_base != null and persistent_base.has_method("set_warp_countdown_intensity"):
				persistent_base.set_warp_countdown_intensity(1.0 - countdown_remaining / total_cd, true)
			if countdown_remaining <= 2.0:
				RenderingServer.global_shader_parameter_set("warp_phase", (2.0 - countdown_remaining) / 2.0 * 0.35)
		elif persistent_base != null and persistent_base.has_method("reset_warp_countdown_fx") and persistent_base.is_warp_countdown_fx_active():
			persistent_base.reset_warp_countdown_fx()
		return
	if slime_stats != null and slime_stats.is_dead:
		if is_warping or _in_visual_transition or _awaiting_async_swap:
			is_warping = false
			_in_visual_transition = false
			_awaiting_async_swap = false
			_pending_frozen_bodies.clear()
			_stop_whiteout_tween()
			_set_whiteout_alpha(0.0)
			if persistent_base != null and persistent_base.has_method("reset_warp_countdown_fx"):
				persistent_base.reset_warp_countdown_fx()
			persistent_base.set_door_locked(false)
			persistent_base.play_entry_opening()
			RenderingServer.global_shader_parameter_set("warp_phase", 0.0)
		return

	if is_warping:
		var dt := delta * (clock.time_scale if clock != null else 1.0)
		countdown_remaining = maxf(0.0, countdown_remaining - dt)
		warp_countdown_tick.emit(countdown_remaining)
		if persistent_base != null and persistent_base.has_method("set_warp_countdown_intensity"):
			persistent_base.set_warp_countdown_intensity(1.0 - countdown_remaining / total_cd, true)
		# Start slight visual shimmer during final 2 seconds
		if countdown_remaining <= 2.0:
			var pre := (2.0 - countdown_remaining) / 2.0 * 0.35
			RenderingServer.global_shader_parameter_set("warp_phase", pre)
		if countdown_remaining <= 0.0:
			is_warping = false
			_in_visual_transition = true
			_transition_phase = 0.35
			_world_swapped_mid_transition = false
			_awaiting_async_swap = false
			_stop_whiteout_tween()
			_set_whiteout_alpha(0.0)
		return

	if _in_visual_transition:
		if _awaiting_async_swap:
			return
		_transition_phase += delta * 1.15
		RenderingServer.global_shader_parameter_set("warp_phase", clampf(_transition_phase, 0.0, 2.0))
		if not _world_swapped_mid_transition:
			if persistent_base != null and persistent_base.has_method("set_warp_countdown_intensity"):
				persistent_base.set_warp_countdown_intensity(1.0, true)
			var w := clampf((_transition_phase - 0.42) / 0.56, 0.0, 1.0)
			_set_whiteout_alpha(w * w)
			if _transition_phase >= 1.0:
				_world_swapped_mid_transition = true
				_set_whiteout_alpha(1.0)
				if persistent_base != null and persistent_base.has_method("reset_warp_countdown_fx"):
					persistent_base.reset_warp_countdown_fx()
				_pending_frozen_bodies = _pack_cargo_for_warp()
				var next_seed := _compute_next_seed()
				if warp_swap_requested.get_connections().size() > 0:
					_awaiting_async_swap = true
					warp_swap_requested.emit(next_seed)
					return
				_finish_sync_world_swap(next_seed)
		else:
			var out_w := clampf(1.0 - (_transition_phase - 1.0) / 0.85, 0.0, 1.0)
			_set_whiteout_alpha(out_w * out_w)
		if _transition_phase >= 2.0:
			_in_visual_transition = false
			_transition_phase = 0.0
			_set_whiteout_alpha(0.0)
			RenderingServer.global_shader_parameter_set("warp_phase", 0.0)
			persistent_base.set_door_locked(false)
			persistent_base.play_entry_opening()
			warp_completed.emit(world_controller.get_current_world_id())

func _compute_next_seed() -> int:
	if world_controller != null:
		var cur_seed: int = world_controller.get_world_seed()
		if cur_seed != 0:
			return cur_seed + 7919
		if world_controller.has_method("pick_random_seed"):
			return int(world_controller.call("pick_random_seed"))
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	return rng.randi_range(100000, 999999)

func _pack_cargo_for_warp() -> Array[PhysicalItem]:
	# 1. Final inventory of physical items inside ship; reparent to PersistentCargo preserving global_transform
	var scan := cargo_tracker.scan_physical_items()
	var inside_items: Array = (scan["inside"] as Array).duplicate()
	var discard_items: Array = (scan["outside"] as Array).duplicate()
	for pi in scan["overlapping"]:
		if not is_instance_valid(pi) or pi.is_claimed:
			continue
		if cargo_tracker.is_point_inside_ship(pi.global_position):
			inside_items.append(pi)
		else:
			discard_items.append(pi)

	var frozen_bodies: Array[PhysicalItem] = []

	for pi in inside_items:
		if not is_instance_valid(pi) or pi.is_claimed:
			continue
		var xf: Transform3D = pi.global_transform
		pi.freeze = true
		frozen_bodies.append(pi)
		if pi.get_parent() != persistent_cargo:
			pi.reparent(persistent_cargo, true)
		pi.global_transform = xf

	# 2. Remove outside physical items (not inherited!)
	for pi in discard_items:
		if is_instance_valid(pi):
			pi.is_claimed = true
			pi.queue_free()

	return frozen_bodies

func _finish_sync_world_swap(next_seed: int) -> void:
	# 3. Replace external world A -> B (base, player, buffs, PersistentCargo untouched!)
	world_controller.load_world_b(next_seed)

	# 4. Reset world clock & collapse controller for new world
	if clock != null:
		clock.reset_world_clock()
	if collapse_controller != null:
		collapse_controller.reset_for_world(world_controller.get_current_world_def().collapse_r0, Vector3.ZERO)

	# 5. Unfreeze cargo after brief physics frame settle
	call_deferred("_unfreeze_cargo")
	warp_world_swapped.emit(world_controller.get_world_seed())

func _execute_world_swap(seed := 0) -> void:
	_pending_frozen_bodies = _pack_cargo_for_warp()
	_finish_sync_world_swap(seed if seed != 0 else _compute_next_seed())

func hide_whiteout_for_loading() -> void:
	_fade_out_whiteout(0.22)

func finish_async_world_swap() -> void:
	_awaiting_async_swap = false
	_in_visual_transition = false
	_transition_phase = 0.0
	_world_swapped_mid_transition = false
	RenderingServer.global_shader_parameter_set("warp_phase", 0.0)
	call_deferred("_unfreeze_cargo")
	if persistent_base != null:
		persistent_base.set_door_locked(false)
	_set_whiteout_alpha(0.85)
	_fade_out_whiteout(0.45)
	if world_controller != null:
		warp_world_swapped.emit(world_controller.get_world_seed())
		warp_completed.emit(world_controller.get_current_world_id())

func _unfreeze_cargo(bodies: Array[PhysicalItem] = []) -> void:
	var targets: Array[PhysicalItem] = bodies if not bodies.is_empty() else _pending_frozen_bodies
	for pi in targets:
		if is_instance_valid(pi) and not pi.is_queued_for_deletion() and (not network_driven or pi.network_item_id == 0):
			pi.freeze = false
	if bodies.is_empty():
		_pending_frozen_bodies.clear()

func _ensure_whiteout_overlay() -> void:
	if _whiteout_layer != null and is_instance_valid(_whiteout_layer) and _whiteout_rect != null and is_instance_valid(_whiteout_rect):
		return
	_whiteout_layer = CanvasLayer.new()
	_whiteout_layer.name = "WarpWhiteoutLayer"
	_whiteout_layer.layer = 60
	add_child(_whiteout_layer)

	_whiteout_rect = ColorRect.new()
	_whiteout_rect.name = "WarpWhiteoutRect"
	_whiteout_rect.color = Color.WHITE
	_whiteout_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_whiteout_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_whiteout_rect.modulate.a = 0.0
	_whiteout_rect.visible = false
	_whiteout_layer.add_child(_whiteout_rect)

func _stop_whiteout_tween() -> void:
	if _whiteout_fade_tween != null and is_instance_valid(_whiteout_fade_tween):
		_whiteout_fade_tween.kill()
	_whiteout_fade_tween = null

func _set_whiteout_alpha(alpha: float) -> void:
	var a := clampf(alpha, 0.0, 1.0)
	if a <= 0.001:
		if _whiteout_rect != null and is_instance_valid(_whiteout_rect):
			_whiteout_rect.modulate.a = 0.0
			_whiteout_rect.visible = false
		return
	_ensure_whiteout_overlay()
	_whiteout_rect.visible = true
	_whiteout_rect.modulate.a = a

func _fade_out_whiteout(duration: float = 0.45) -> void:
	_stop_whiteout_tween()
	if _whiteout_rect == null or not is_instance_valid(_whiteout_rect) or not _whiteout_rect.visible:
		return
	_whiteout_fade_tween = create_tween()
	_whiteout_fade_tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_whiteout_fade_tween.tween_property(_whiteout_rect, "modulate:a", 0.0, duration)
	_whiteout_fade_tween.tween_callback(func():
		if _whiteout_rect != null and is_instance_valid(_whiteout_rect):
			_whiteout_rect.visible = false
	)
