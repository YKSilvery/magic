class_name CollapseController
extends Node

const Fixture := preload("res://scripts/world/world_fixture.gd")
const Frontier := preload("res://scripts/core/collapse_frontier.gd")

signal collapse_started()
signal collapse_updated(radius: float, is_collapsing: bool, time_to_collapse: float, collapse_progress: float)

var clock: SimulationClock
var player: Node3D
var slime_stats: SlimeStats
var inventory: Inventory
var persistent_base: PersistentBase

var center: Vector3 = Vector3.ZERO
var r0: float = WorldDefinition.COLLAPSE_START_RADIUS
var current_radius: float = WorldDefinition.COLLAPSE_START_RADIUS
var is_collapsing: bool = false
var _collapse_announced: bool = false
var _debug_radius: float = -1.0

func setup(p_clock: SimulationClock, p_player: Node3D, p_stats: SlimeStats, p_inv: Inventory, p_base: PersistentBase) -> void:
	clock = p_clock
	player = p_player
	slime_stats = p_stats
	inventory = p_inv
	persistent_base = p_base

func reset_for_world(p_r0: float, p_center: Vector3 = Vector3.ZERO) -> void:
	_debug_radius = -1.0
	r0 = p_r0
	center = p_center
	current_radius = r0
	is_collapsing = false
	_collapse_announced = false
	_sync_shader_globals()
	if is_inside_tree():
		get_tree().call_group(Fixture.GROUP, "set_collapsed_state", false)
	if slime_stats != null:
		slime_stats.set_in_collapse(false)

func is_position_collapsed(world_pos: Vector3) -> bool:
	if not is_collapsing:
		return false
	return Frontier.is_collapsed(
		Vector2(world_pos.x, world_pos.z), Vector2(center.x, center.z),
		current_radius, clock.total_time if clock != null else 0.0)

func has_debug_radius() -> bool:
	return _debug_radius >= 0.0

func set_debug_radius(radius: float) -> bool:
	if not OS.is_debug_build() or not is_finite(radius) or radius < 0.0 or radius > r0:
		return false
	_debug_radius = radius
	_update_frontier()
	return true

func clear_debug_radius() -> void:
	if has_debug_radius():
		_debug_radius = -1.0
		_update_frontier()

func _update_frontier() -> void:
	var t := clock.world_time if clock != null else 0.0
	var stable := clock.get_stable_duration() if clock != null else INF
	var progress := 0.0
	var was_collapsing := is_collapsing
	if has_debug_radius():
		is_collapsing = true
		current_radius = _debug_radius
		progress = 1.0 - current_radius / maxf(r0, 0.001)
	elif t >= stable:
		is_collapsing = true
		var collapse_dur := clock.get_collapse_duration()
		progress = clampf((t - stable) / maxf(collapse_dur, 0.001), 0.0, 1.0)
		current_radius = r0 * (1.0 - progress)
		if not _collapse_announced:
			_collapse_announced = true
			collapse_started.emit()
	else:
		is_collapsing = false
		current_radius = r0

	if was_collapsing and not is_collapsing and is_inside_tree():
		get_tree().call_group(Fixture.GROUP, "set_collapsed_state", false)
	_sync_shader_globals()
	var time_to_collapse := 0.0 if is_collapsing else maxf(0.0, stable - t)
	collapse_updated.emit(current_radius, is_collapsing, time_to_collapse, progress)

func _process(delta: float) -> void:
	if clock == null or not clock.is_running:
		return
	var dt := delta * clock.time_scale
	_update_frontier()

	if not is_collapsing:
		if slime_stats != null:
			slime_stats.set_in_collapse(false)
		return

	var is_mp_client := multiplayer != null and multiplayer.has_multiplayer_peer() and not multiplayer.is_server()

	for fixture in get_tree().get_nodes_in_group(Fixture.GROUP):
		fixture.set_collapsed_state(is_position_collapsed(fixture.global_position))

	if not is_mp_client:
		for enemy in get_tree().get_nodes_in_group("collapse_enemies"):
			enemy.advance_collapse(dt, is_position_collapsed(enemy.global_position))

	# Items stored inside the Slime are sheltered. Its equipped item is exposed.
	var dur_loss := GameConfig.COLLAPSE_DURABILITY_DPS * dt
	if player != null and slime_stats != null and not slime_stats.is_dead:
		var player_in := is_position_collapsed(player.global_position)
		slime_stats.set_in_collapse(player_in)
		if player_in:
			# DoT (is_direct = false) does NOT interrupt valid interactions
			InteractionResolver.apply_damage_points(slime_stats, GameConfig.COLLAPSE_PLAYER_MASS_DPS * dt, {"direct": false, "source": "空间褪色"})
			if inventory != null and not slime_stats.is_dead:
				inventory.apply_durability_decay(dur_loss)

	# 3. Physical items (outside or inside ship) in collapse zone lose durability (host-authoritative in MP)
	if not is_mp_client:
		for node in get_tree().get_nodes_in_group("physical_items"):
			if node is PhysicalItem:
				var pi := node as PhysicalItem
				if is_instance_valid(pi) and not pi.is_claimed and is_position_collapsed(pi.global_position):
					pi.apply_durability_decay(dur_loss)

	# 4. Ship devices in collapse zone lose durability
	if persistent_base != null:
		if is_position_collapsed(persistent_base.get_core_world_pos()):
			persistent_base.apply_device_decay("warp_core", dur_loss)

func _sync_shader_globals() -> void:
	RenderingServer.global_shader_parameter_set("collapse_radius", current_radius)
	RenderingServer.global_shader_parameter_set("collapse_center", center)
	RenderingServer.global_shader_parameter_set("collapse_active", 1.0 if is_collapsing else 0.0)
