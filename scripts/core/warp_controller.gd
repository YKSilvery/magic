class_name WarpController
extends Node

signal warp_countdown_started(duration: float, fuel_spent: int, snapshot_L: float)
signal warp_countdown_tick(remaining: float)
signal warp_world_swapped(seed: int)
signal warp_completed(new_world_id: String)

var network_driven := false
var is_warping: bool = false
var countdown_remaining: float = 0.0
var _transition_phase: float = 0.0 # 0 = none, 0..1 = dissolve, 1..2 = reconstruct
var _in_visual_transition: bool = false
var _world_swapped_mid_transition: bool = false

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
	RenderingServer.global_shader_parameter_set("warp_phase", 0.0)

func can_start_warp() -> Dictionary:
	if is_warping or _in_visual_transition:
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
	var overlapping: Array = payload["overlapping_items"]
	if not overlapping.is_empty():
		return {"ok": false, "reason": "有 %d 件物品卡在门边/边界，请先完全移入或移出货舱" % overlapping.size()}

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
	persistent_base.set_door_locked(true)
	warp_countdown_started.emit(countdown_remaining, req_F, float(payload["total_L"]))
	return {"ok": true, "fuel_spent": req_F, "snapshot_L": payload["total_L"]}

func _process(delta: float) -> void:
	if network_driven:
		if is_warping and countdown_remaining > 0.0:
			countdown_remaining = maxf(0.0, countdown_remaining - delta * (clock.time_scale if clock != null else 1.0))
			warp_countdown_tick.emit(countdown_remaining)
			if countdown_remaining <= 2.0:
				RenderingServer.global_shader_parameter_set("warp_phase", (2.0 - countdown_remaining) / 2.0 * 0.35)
		return
	if slime_stats != null and slime_stats.is_dead:
		if is_warping or _in_visual_transition:
			is_warping = false
			_in_visual_transition = false
			persistent_base.set_door_locked(false)
			RenderingServer.global_shader_parameter_set("warp_phase", 0.0)
		return

	if is_warping:
		var dt := delta * (clock.time_scale if clock != null else 1.0)
		countdown_remaining = maxf(0.0, countdown_remaining - dt)
		warp_countdown_tick.emit(countdown_remaining)
		# Start slight visual shimmer during final 2 seconds
		if countdown_remaining <= 2.0:
			var pre := (2.0 - countdown_remaining) / 2.0 * 0.35
			RenderingServer.global_shader_parameter_set("warp_phase", pre)
		if countdown_remaining <= 0.0:
			is_warping = false
			_in_visual_transition = true
			_transition_phase = 0.35
			_world_swapped_mid_transition = false
		return

	if _in_visual_transition:
		_transition_phase += delta * 1.15
		RenderingServer.global_shader_parameter_set("warp_phase", clampf(_transition_phase, 0.0, 2.0))
		if not _world_swapped_mid_transition and _transition_phase >= 1.0:
			_world_swapped_mid_transition = true
			_execute_world_swap()
		if _transition_phase >= 2.0:
			_in_visual_transition = false
			_transition_phase = 0.0
			RenderingServer.global_shader_parameter_set("warp_phase", 0.0)
			persistent_base.set_door_locked(false)
			warp_completed.emit(world_controller.get_current_world_id())

func _execute_world_swap(seed := 0) -> void:
	# 1. Final inventory of physical items strictly inside ship; reparent to PersistentCargo preserving global_transform
	var scan := cargo_tracker.scan_physical_items()
	var inside_items: Array = scan["inside"]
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

	# 2. Remove outside and boundary-overlapping physical items (not inherited!)
	for pi in scan["outside"]:
		if is_instance_valid(pi):
			pi.is_claimed = true
			pi.queue_free()
	for pi in scan["overlapping"]:
		if is_instance_valid(pi):
			pi.is_claimed = true
			pi.queue_free()

	# 3. Replace external world A -> B (base, player, buffs, PersistentCargo untouched!)
	world_controller.load_world_b(seed)

	# 4. Reset world clock & collapse controller for new world
	if clock != null:
		clock.reset_world_clock()
	if collapse_controller != null:
		collapse_controller.reset_for_world(world_controller.get_current_world_def().collapse_r0, Vector3.ZERO)

	# 5. Unfreeze cargo after brief physics frame settle
	call_deferred("_unfreeze_cargo", frozen_bodies)
	warp_world_swapped.emit(world_controller.get_world_seed())

func _unfreeze_cargo(bodies: Array[PhysicalItem]) -> void:
	for pi in bodies:
		if is_instance_valid(pi) and not pi.is_queued_for_deletion() and (not network_driven or pi.network_item_id == 0):
			pi.freeze = false
