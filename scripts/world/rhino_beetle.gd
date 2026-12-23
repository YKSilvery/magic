extends "res://scripts/world/giant_beetle.gd"

const RHINO_HP := 210.0
const TURN_SPEED := 1.25
const HORN_RANGE := 1.6
const PLATE := Color("#6874b8")
const FOOT_RADIUS := 0.65

var _last_gait_yaw := 0.0

func setup() -> void:
	bottle_variant_override = 0
	_max_hp = RHINO_HP
	hp = RHINO_HP
	_body_size = Vector3(1.05, 0.83, 1.42)
	super.setup()
	_last_gait_yaw = rotation.y
	add_to_group("rhino_beetles")
	_hp_bar_mesh.position.y += 0.62

func _build_visuals() -> void:
	super._build_visuals()
	_body_root.scale = Vector3.ONE * 0.96
	var armor := ItemMeshBuilder.make_toon_material(Color("#424e33"))
	var joint := ItemMeshBuilder.make_toon_material(Color("#b66d3d"))
	_shell_materials.append_array([armor, joint])
	_add_sphere(_body_root, Vector3(0, 0.32, -0.29), Vector3(0.63, 0.48, 0.49), armor)
	for side in [-1, 1]:
		var guard := _add_sphere(_body_root, Vector3(side * 0.46, 0.24, -0.40), Vector3(0.21, 0.39, 0.44), armor)
		guard.rotation.z = side * 0.32
		_add_sphere(_body_root, Vector3(side * 0.26, 0.23, -0.76), Vector3(0.105, 0.067, 0.09), _eye_mat)
		var tine := _add_box(_body_root, Vector3(side * 0.095, 0.95, -1.16), Vector3(0.10, 0.34, 0.12), _mandible_mat)
		tine.rotation.z = -side * 0.50
	_add_sphere(_body_root, Vector3(0, 0.39, -0.78), Vector3(0.19, 0.17, 0.38), _mandible_mat)
	_add_box(_body_root, Vector3(0, 0.61, -1.09), Vector3(0.18, 0.54, 0.19), _mandible_mat).rotation.x = -0.32
	for i in 3:
		_add_sphere(_body_root, Vector3(0, 0.28 - 0.07 * i, 0.64 + i * 0.1),
			Vector3(0.35 - i * 0.06, 0.15, 0.11), joint)

func _animate_legs(delta: float, speed: float) -> void:
	var turn := angle_difference(_last_gait_yaw, rotation.y)
	_last_gait_yaw = rotation.y
	if mode == Mode.CHASE and speed <= 0.05 and delta > 0.0:
		# Convert yaw to foot travel; the two sides stride in opposite directions.
		var foot_speed := minf(absf(turn) / delta, TURN_SPEED) * FOOT_RADIUS
		if foot_speed > 0.05:
			super._animate_legs(delta, foot_speed)
			for meta in _leg_meta:
				var leg: Node3D = meta.node
				leg.rotation.y *= float(meta.side) * signf(turn)
			return
	super._animate_legs(delta, speed)

func _should_flee() -> bool:
	return false

func _armor_multiplier(context: Dictionary) -> float:
	var origin: Variant = context.get("hit_from")
	if not origin is Vector3 or not origin.is_finite():
		return 1.0
	var dir := _flat(origin - global_position).normalized()
	return 0.1 if dir.dot(-global_basis.z) >= 0.25 else 1.0

func apply_interaction(accepted: Dictionary, context: Dictionary) -> Dictionary:
	var blocked := _armor_multiplier(context) < 1.0
	var result := super.apply_interaction(accepted, context)
	if blocked and result.get("damaged", false) and is_inside_tree():
		var at := global_position - global_basis.z * 0.68 + Vector3.UP * 0.6
		get_tree().call_group("world_particles", "harvest_chips", at, Color("#bee4ff"), 5)
	return result

func _can_wind_up(distance: float) -> bool:
	var toward := _flat(_player.global_position - global_position)
	return distance <= HORN_RANGE and toward.normalized().dot(-global_basis.z) >= 0.97 and _sweep_clear(global_position, _player.global_position)

func _chase_velocity(dir: Vector3, toward: Vector3, delta: float, agility: float) -> Vector3:
	var heading := toward if dir.is_zero_approx() or toward.length() <= HORN_RANGE else dir
	rotation.y = rotate_toward(rotation.y, _yaw_from_dir(heading), TURN_SPEED * agility * delta)
	if toward.length() <= HORN_RANGE or dir.dot(-global_basis.z) < 0.8:
		return Vector3.ZERO
	return dir * 1.38 * agility

func _enter(next: Mode) -> void:
	super._enter(next)
	if next == Mode.RECOVERY:
		_mode_timer = 1.65

func _begin_attack() -> void:
	if not is_instance_valid(_player) or PersistentBase.is_in_safe_zone(get_tree(), _player.global_position):
		return
	if _player is PlayerController and _player.slime_stats != null and _player.slime_stats.is_dead:
		return
	var diff := _player.global_position - global_position
	if absf(diff.y) > 1.4:
		return
	_attack_dir = _flat(diff).normalized()
	_enter(Mode.RECOVERY)
	play_strike_visual()
	var network := _enemy_network()
	if network != null and network.has_method("broadcast_combat_event"):
		network.broadcast_combat_event("beetle_strike", global_position, {"id": enemy_network_id()})
	_strike_current_player(32.0, _attack_dir * 10.0 + Vector3.UP * 6.5, "重型独角仙顶击")
	_shake(0.55)

func _drop_variant_rewards() -> void:
	RecipeUnlockManager.claim_first_win("rhino_beetle")
	get_tree().call_group("world_loot_spawners", "spawn_burst_loot", "mat_rhino_horn", 1, global_position)

func get_hover_info(detailed: bool) -> Dictionary:
	var body := "正面重甲，转身缓慢"
	if detailed:
		body = "生命 %.0f / %.0f\n正面甲壳抵消 90%% 直击伤害。正面靠近会立刻被顶飞，趁它转身或收招时绕到橙色腹节处反击。\n掉落甲虫壳 ×1、重甲叉角 ×1。首胜学会制作增压腔。" % [hp, _max_hp]
		if not effects.describe().is_empty():
			body += "\n" + effects.describe()
	return {"title": "重型独角仙", "body": body, "accent": PLATE}
