extends "res://scripts/world/giant_beetle.gd"

const TIGER_HP := 160.0
const DETECT := 9.0
const RUN_SPEED := 5.2
const LOCK_RANGE := 5.6
const DASH_SPEED := 14.0
const DASH_DISTANCE := 7.0
const DAMAGE := 18.0
const REST := 1.25
const AMBER := Color("#ffb53c")
var _marks: Node3D
var _returning := false

func setup() -> void:
	if _body_root != null:
		return
	bottle_variant_override = 0
	_max_hp = TIGER_HP
	hp = TIGER_HP
	super.setup()
	add_to_group("tiger_beetles")
	_hp_bar_mesh.position.y += 0.28

func _build_visuals() -> void:
	super._build_visuals()
	_body_root.scale = Vector3(0.82, 0.89, 0.94)
	_shell_materials[0].set_shader_parameter("albedo_color", Color("#116767"))
	_shell_materials[1].set_shader_parameter("albedo_color", Color("#082e41"))
	_shell_materials[2].set_shader_parameter("albedo_color", Color("#132236"))
	_mandible_mat.set_shader_parameter("albedo_color", Color("#ffe198"))
	var enamel := ItemMeshBuilder.make_toon_material(Color("#16948d"), Color.BLACK, 0.0, 0.75)
	var band := ItemMeshBuilder.make_toon_material(AMBER, Color("#f49719"), 0.22)
	_shell_materials.append_array([enamel, band])
	for sign_x in [-1.0, 1.0]:
		var side: float = sign_x
		# Paired emerald wing cases with three swept gold bands and dark tips.
		_add_sphere(_body_root, Vector3(side * 0.249, 0.29, 0.23), Vector3(0.232, 0.308, 0.66), enamel)
		for i in 3:
			var z := -0.05 + i * 0.26
			var stripe := _add_sphere(_body_root, Vector3(side * 0.26, 0.34, z),
				Vector3(0.24, 0.28 if i == 1 else 0.246, 0.072), band)
			stripe.rotation.y = side * 0.48
		_add_sphere(_body_root, Vector3(side * 0.205, 0.18, -0.69), Vector3(0.112, 0.11, 0.108), _eye_mat)
		var antenna := _add_box(_body_root, Vector3(side * 0.29, 0.28, -0.83), Vector3(0.024, 0.026, 0.52), _shell_materials[2])
		antenna.rotation = Vector3(0.46, -side * 0.64, 0)
		_add_sphere(_body_root, antenna.position - antenna.basis.z * 0.26, Vector3.ONE * 0.046, band)
		var mandible := _mandible_l if side < 0.0 else _mandible_r
		mandible.scale = Vector3(1.55, 1.6, 1.35)
		_add_box(mandible, Vector3(side * 0.035, 0.01, -0.21), Vector3(0.13, 0.045, 0.045), _mandible_mat)
	_marks = Node3D.new()
	_marks.visible = false
	add_child(_marks)
	var warning := ItemMeshBuilder.make_toon_material(Color("#ff7532"), Color("#ff4918"), 1.6)
	for i in 3:
		for side in [-1, 1]:
			var stroke := _add_box(_marks, Vector3(side * 0.13, 0.09, -1.65 - i * 0.68),
				Vector3(0.34, 0.024, 0.073), warning)
			stroke.rotation.y = -side * 0.6
			stroke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _enter(next: Mode) -> void:
	var was_attacking := mode in [Mode.CHASE, Mode.RECOVERY]
	super._enter(next)
	if next == Mode.WANDER and was_attacking:
		_returning = true
		_mode_timer = 5.0
	elif next != Mode.WANDER:
		_returning = false
	if _marks != null:
		_marks.visible = next == Mode.WINDUP
		_marks.scale.x = 1.0
	if next == Mode.STRIKE:
		_mode_timer = DASH_DISTANCE / DASH_SPEED
	elif next == Mode.RECOVERY:
		_mode_timer = REST

func _effective_sight() -> float:
	return DETECT * effects.get_sight_range_multiplier()

func _should_flee() -> bool:
	return false

func _blocked(pos: Vector3) -> bool:
	return _is_water_at(pos) or PersistentBase.is_in_safe_zone(get_tree(), pos, 0.4)

func _step_special_attack(delta: float, agility: float) -> bool:
	if mode == Mode.STRIKE:
		_dash(delta, agility)
		return true
	if mode == Mode.WINDUP:
		_marks.scale.x = 1.0 + _mode_timer
		if _blocked(global_position + _attack_dir * 0.65):
			_enter(Mode.RECOVERY)
			return true
		return false
	if mode == Mode.CHASE:
		_player = _find_nearest_player()
		var lost := not is_instance_valid(_player) or global_position.distance_to(_player.global_position) > _effective_sight()
		if lost or _blocked(_player.global_position) or global_position.distance_to(_home_world()) > 18.0:
			_enter(Mode.WANDER)
		elif global_position.distance_to(_player.global_position) <= LOCK_RANGE and _sweep_clear(global_position, _player.global_position):
			_enter(Mode.WINDUP)
			return true
	if mode == Mode.WANDER and _returning:
		_mode_timer -= delta
		if _flat(_home_world() - global_position).length() < 0.9 or _mode_timer <= 0.0:
			_returning = false
			_enter(Mode.WANDER)
			_base_repel_timer = 1.4
			return true
	elif mode != Mode.CHASE:
		return false
	var goal := _home_world() if _returning else _player.global_position
	_repath_timer -= delta
	if _repath_timer <= 0.0:
		_repath_timer = 0.32
		_set_path(_route(goal))
	var dir := _follow_path_direction(delta, agility)
	if dir.is_zero_approx():
		dir = _flat(goal - global_position).normalized()
	dir = _steer_avoid_water(dir)
	if _blocked(global_position + dir * 0.6):
		dir = Vector3.ZERO
	var speed := (2.6 if _returning else RUN_SPEED) * agility
	velocity.x = dir.x * speed
	velocity.z = dir.z * speed
	if not dir.is_zero_approx():
		rotation.y = lerp_angle(rotation.y, _yaw_from_dir(dir), minf(delta * 12.0, 1.0))
	_animate_legs(delta, speed * dir.length())
	_ground_move(delta)
	return true

func _dash(delta: float, agility: float) -> void:
	var step := minf(_mode_timer, delta * agility)
	var distance := DASH_SPEED * step
	if _blocked(global_position + _attack_dir * (distance + 0.45)):
		_enter(Mode.RECOVERY)
		return
	var start := global_position
	velocity.x = _attack_dir.x * distance / delta
	velocity.z = _attack_dir.z * distance / delta
	play_strike_visual()
	_animate_legs(delta, DASH_SPEED * agility)
	_ground_move(delta)
	_mode_timer -= step
	# Test the actual swept segment, including a teammate intercepting the rush.
	for group in ["player", "network_players"]:
		for target in get_tree().get_nodes_in_group(group):
			if not target is Node3D or not target.visible or _blocked(target.global_position):
				continue
			if target is PlayerController and target.slime_stats != null and target.slime_stats.is_dead:
				continue
			var nearest := Geometry3D.get_closest_point_to_segment(target.global_position, start, global_position + _attack_dir * 0.48)
			var offset: Vector3 = target.global_position - nearest
			if absf(offset.y) > 1.05 or _flat(offset).length() > 0.81:
				continue
			var eye := Vector3.UP * 0.36
			var ray := PhysicsRayQueryParameters3D.create(global_position + eye, target.global_position + eye, 1 | 2, [get_rid()])
			var hit := get_world_3d().direct_space_state.intersect_ray(ray)
			if not hit.is_empty() and hit.collider != target:
				continue
			_player = target
			_strike_current_player(DAMAGE, _attack_dir * 8.5 + Vector3.UP * 4.8, "巨型虎甲虫冲锋")
			_shake(0.38)
			_enter(Mode.RECOVERY)
			return
	if _mode_timer <= 0.0 or is_on_wall():
		_enter(Mode.RECOVERY)

func _drop_rewards() -> void:
	RecipeUnlockManager.claim_first_win("tiger_beetle")
	get_tree().call_group("world_loot_spawners", "spawn_burst_loot", "mat_tiger_elytron", 2, global_position)

func get_hover_info(detailed: bool) -> Dictionary:
	var body := "视野短，冲锋迅猛"
	if detailed:
		body = "生命 %.0f / %.0f\n蓄力时锁定方向，侧跳躲开后趁它停顿反击。它不愿涉水，退到水中可以摆脱追击。\n掉落虎纹鞘翅 ×2。首次击败学会制作加速腔。" % [hp, _max_hp]
		var status := effects.describe()
		if not status.is_empty():
			body += "\n" + status
	return {"title": "巨型虎甲虫", "body": body, "accent": AMBER}
