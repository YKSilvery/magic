class_name CollapseController
extends Node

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

func setup(p_clock: SimulationClock, p_player: Node3D, p_stats: SlimeStats, p_inv: Inventory, p_base: PersistentBase) -> void:
	clock = p_clock
	player = p_player
	slime_stats = p_stats
	inventory = p_inv
	persistent_base = p_base

func reset_for_world(p_r0: float, p_center: Vector3 = Vector3.ZERO) -> void:
	r0 = p_r0
	center = p_center
	current_radius = r0
	is_collapsing = false
	_collapse_announced = false
	_sync_shader_globals()
	if slime_stats != null:
		slime_stats.set_in_collapse(false)

func is_position_collapsed(world_pos: Vector3) -> bool:
	if not is_collapsing:
		return false
	return Frontier.is_collapsed(
		Vector2(world_pos.x, world_pos.z), Vector2(center.x, center.z),
		current_radius, clock.total_time if clock != null else 0.0)

func _process(delta: float) -> void:
	if clock == null or not clock.is_running:
		return
	var t := clock.world_time
	var stable := clock.get_stable_duration()
	var collapse_dur := clock.get_collapse_duration()
	var dt := delta * clock.time_scale

	var progress := 0.0
	if t >= stable:
		is_collapsing = true
		progress = clampf((t - stable) / maxf(collapse_dur, 0.001), 0.0, 1.0)
		current_radius = r0 * clampf(1.0 - progress, 0.0, 1.0)
		if not _collapse_announced:
			_collapse_announced = true
			collapse_started.emit()
	else:
		is_collapsing = false
		current_radius = r0

	_sync_shader_globals()
	collapse_updated.emit(current_radius, is_collapsing, maxf(0.0, stable - t), progress)

	if not is_collapsing:
		if slime_stats != null:
			slime_stats.set_in_collapse(false)
		return

	# 1. Update resource nodes, harvestable props (trees/rocks/stumps), and fallen logs collapsed state
	for node in get_tree().get_nodes_in_group("resource_nodes"):
		if node is ResourceNode:
			var rn := node as ResourceNode
			rn.set_collapsed_state(is_position_collapsed(rn.global_position))
	for node in get_tree().get_nodes_in_group("harvestable_props"):
		if node is HarvestableProp:
			var prop := node as HarvestableProp
			prop.set_collapsed_state(is_position_collapsed(prop.global_position))
	for node in get_tree().get_nodes_in_group("fallen_tree_logs"):
		if node is FallenTreeLog:
			var fl := node as FallenTreeLog
			fl.set_collapsed_state(is_position_collapsed(fl.global_position))

	# 2. Player & carried items in collapse zone
	if player != null and slime_stats != null and not slime_stats.is_dead:
		var player_in := is_position_collapsed(player.global_position)
		slime_stats.set_in_collapse(player_in)
		if player_in:
			# DoT (is_direct = false) does NOT interrupt valid interactions
			slime_stats.apply_damage(GameConfig.COLLAPSE_PLAYER_MASS_DPS * dt, false, "空间褪色")
			if inventory != null and not slime_stats.is_dead:
				inventory.apply_durability_decay(GameConfig.COLLAPSE_DURABILITY_DPS * dt)

	# 3. Physical items (outside or inside ship) in collapse zone lose durability
	var dur_loss := GameConfig.COLLAPSE_DURABILITY_DPS * dt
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
