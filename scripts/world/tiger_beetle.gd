extends "res://scripts/world/giant_beetle.gd"

const TIGER_HP := 160.0
const DETECT := 9.0
const REST_TIME := 0.65
const HIT_EXTRA_REST := 0.30
const CRAWL_TIME := 1.4
const HIT_RADIUS := 0.72
const DASH_ACCEL := 16.0
const DASH_MAX_SPEED := 16.0
const DASH_BRAKE := 38.0
const DAMAGE := 18.0
const AMBER := Color("#ffb53c")
var _returning := false
var _rush_speed := 0.0
var _rush_left := 0.0
var _dash_cooldown := 0.0

func setup() -> void:
	if _body_root != null:
		return
	bottle_variant_override = 0
	_max_hp = TIGER_HP
	hp = TIGER_HP
	super.setup()
	add_to_group("tiger_beetles")
	_hp_bar_mesh.position.y += 0.10

func _build_visuals() -> void:
	super._build_visuals()
	_body_root.scale = Vector3.ONE * VISUAL_SCALE * 1.08
	var enamel := ItemMeshBuilder.make_toon_material(Color("#39543a"))
	var band := ItemMeshBuilder.make_toon_material(Color("#ae9050"))
	_shell_materials.append_array([enamel, band])
	for sign_x in [-1.0, 1.0]:
		var side: float = sign_x
		# Olive wing cases with narrow ochre bands.
		_add_sphere(_body_root, Vector3(side * 0.249, 0.29, 0.23), Vector3(0.232, 0.308, 0.66), enamel)
		for i in 3:
			var z := -0.05 + i * 0.26
			var stripe := _add_sphere(_body_root, Vector3(side * 0.26, 0.34, z),
				Vector3(0.24, 0.28 if i == 1 else 0.246, 0.05), band)
			stripe.rotation.y = side * 0.48
		_add_sphere(_body_root, Vector3(side * 0.205, 0.18, -0.69), Vector3(0.112, 0.11, 0.108), _eye_mat)
		var antenna := _add_box(_body_root, Vector3(side * 0.29, 0.28, -0.83), Vector3(0.024, 0.026, 0.52), _shell_materials[2])
		antenna.rotation = Vector3(0.46, -side * 0.64, 0)
		_add_sphere(_body_root, antenna.position - antenna.basis.z * 0.26, Vector3.ONE * 0.046, band)
		var mandible := _mandible_l if side < 0.0 else _mandible_r
		mandible.scale = Vector3(1.55, 1.6, 1.35)
		_add_box(mandible, Vector3(side * 0.035, 0.01, -0.21), Vector3(0.13, 0.045, 0.045), _mandible_mat)

func _enter(next: Mode) -> void:
	var was_attacking := mode in [Mode.CHASE, Mode.RECOVERY]
	super._enter(next)
	if next == Mode.WANDER and was_attacking:
		_returning = true
		_mode_timer = 5.0
	elif next != Mode.WANDER:
		_returning = false
	if next == Mode.RECOVERY:
		_mode_timer = REST_TIME + (HIT_EXTRA_REST if _strike_hit else 0.0)
		velocity.x = _attack_dir.x * _rush_speed
		velocity.z = _attack_dir.z * _rush_speed

func _effective_sight() -> float:
	return DETECT * effects.get_sight_range_multiplier()

func _should_flee() -> bool:
	return false

func _blocked(pos: Vector3) -> bool:
	return _is_water_at(pos) or PersistentBase.is_in_safe_zone(get_tree(), pos, 0.4)

func _step_special_attack(delta: float, agility: float) -> bool:
	_dash_cooldown = maxf(0.0, _dash_cooldown - delta)
	if mode == Mode.RECOVERY and _rush_speed <= 0.0:
		_mode_timer -= delta
		_animate_legs(delta, 0.0)
		_ground_move(delta)
		if _mode_timer <= 0.0:
			_dash_cooldown = CRAWL_TIME
			_enter(Mode.CHASE)
		return true
	if mode in [Mode.STRIKE, Mode.RECOVERY]:
		_dash(delta, agility)
		return true
	if mode == Mode.CHASE:
		_player = _find_nearest_player()
		var lost := not is_instance_valid(_player) or global_position.distance_to(_player.global_position) > _effective_sight()
		if lost or _blocked(_player.global_position) or global_position.distance_to(_home_world()) > 18.0:
			_enter(Mode.WANDER)
		elif _dash_cooldown <= 0.0 and _sweep_clear(global_position, _player.global_position):
			var toward := _flat(_player.global_position - global_position)
			_attack_dir = toward.normalized() if not toward.is_zero_approx() else -basis.z
			rotation.y = _yaw_from_dir(_attack_dir)
			_rush_left = toward.length() + 0.5
			_rush_speed = maxf(0.0, velocity.dot(_attack_dir))
			_enter(Mode.STRIKE)
			_dash(delta, agility)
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
	var speed := (2.6 if _returning else CHASE_SPEED) * agility
	var travel := _flat(velocity).move_toward(dir * speed, DASH_ACCEL * agility * delta)
	if _blocked(global_position + travel.normalized() * 0.6):
		travel = Vector3.ZERO
	velocity.x = travel.x
	velocity.z = travel.z
	if not dir.is_zero_approx():
		rotation.y = lerp_angle(rotation.y, _yaw_from_dir(dir), minf(delta * 12.0, 1.0))
	_animate_legs(delta, travel.length())
	_ground_move(delta)
	return true

func _dash(delta: float, agility: float) -> void:
	var braking := mode == Mode.RECOVERY
	if braking:
		_rush_speed = move_toward(_rush_speed, 0.0, DASH_BRAKE * delta)
	else:
		_rush_speed = move_toward(_rush_speed, DASH_MAX_SPEED * agility, DASH_ACCEL * delta * agility * agility)
	if _blocked(global_position + _attack_dir * (_rush_speed * delta + 0.45)):
		_rush_speed = 0.0
	var start := global_position
	velocity.x = _attack_dir.x * _rush_speed
	velocity.z = _attack_dir.z * _rush_speed
	if not braking:
		play_strike_visual()
	_animate_legs(delta, _rush_speed)
	_ground_move(delta)
	if braking:
		if _rush_speed <= 0.0 or is_on_wall():
			_rush_speed = 0.0
			velocity.x = 0.0
			velocity.z = 0.0
		return
	_rush_left -= _rush_speed * delta
	# Running straight away extends the charge; stepping sideways never steers it.
	if is_instance_valid(_player) and _player.visible and _flat(global_position - _home_world()).length() < 18.0:
		var gap := _flat(_player.global_position - global_position)
		var ahead := gap.dot(_attack_dir)
		if ahead > 0.0 and ahead <= _effective_sight() and (gap - _attack_dir * ahead).length() <= HIT_RADIUS:
			_rush_left = maxf(_rush_left, ahead + 0.5)
	# Test the actual swept segment, including a teammate intercepting the rush.
	for group in ["player", "network_players"]:
		for target in get_tree().get_nodes_in_group(group):
			if not target is Node3D or not target.visible or _blocked(target.global_position):
				continue
			if target is PlayerController and target.slime_stats != null and target.slime_stats.is_dead:
				continue
			var nearest := Geometry3D.get_closest_point_to_segment(target.global_position, start, global_position + _attack_dir * BODY_HALF_Z)
			var offset: Vector3 = target.global_position - nearest
			if absf(offset.y) > 1.05 or _flat(offset).length() > HIT_RADIUS:
				continue
			var eye := Vector3.UP * 0.36
			var ray := PhysicsRayQueryParameters3D.create(global_position + eye, target.global_position + eye, 1 | 2, [get_rid()])
			var hit := get_world_3d().direct_space_state.intersect_ray(ray)
			if not hit.is_empty() and hit.collider != target:
				continue
			_player = target
			_strike_hit = true
			_strike_current_player(DAMAGE, _attack_dir * 8.5 + Vector3.UP * 4.8, "巨型虎甲虫冲锋")
			_shake(0.38)
			_enter(Mode.RECOVERY)
			return
	if _rush_left <= 0.0 or _rush_speed <= 0.0 or is_on_wall():
		_enter(Mode.RECOVERY)

func _drop_variant_rewards() -> void:
	RecipeUnlockManager.claim_first_win("tiger_beetle")
	get_tree().call_group("world_loot_spawners", "spawn_burst_loot", "mat_tiger_elytron", 2, global_position)

func get_hover_info(detailed: bool) -> Dictionary:
	var body := "视野短，冲锋迅猛"
	if detailed:
		body = "生命 %.0f / %.0f\n横移躲开冲撞，趁它刹停时反击。撞中会把你击飞，它也会歇得更久。短暂爬行追赶后会再次冲锋。退到水中可以摆脱追击。\n掉落甲虫壳 ×1、虎纹鞘翅 ×2。首次击败学会制作加速腔。" % [hp, _max_hp]
		var status := effects.describe()
		if not status.is_empty():
			body += "\n" + status
	return {"title": "巨型虎甲虫", "body": body, "accent": AMBER}
