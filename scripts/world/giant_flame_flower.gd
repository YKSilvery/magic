extends GiantSporeFlower

const SHOT_INTERVAL := 0.21
const HEAT := Color("#ff8125")
var _remaining := 0
var _open := 1.0

class FirePellet extends GiantSporeFlower.SporePellet:
	func _build_visuals() -> void:
		super._build_visuals()
		_orb_root.name = "Fireball"
		_orb_root.get_child(0).material_override = ItemMeshBuilder.make_toon_alpha_material(
			Color(1, 0.27, 0.025, 0.78), Color("#ff4a0d"), 1.25)
		_orb_root.get_child(1).material_override = ItemMeshBuilder.make_toon_material(
			Color("#fffbb3"), Color("#ffb42c"), 2.0)

	func _update_telegraph_visual() -> void:
		super._update_telegraph_visual()
		if _telegraph_mat != null:
			_telegraph_mat.albedo_color = Color(1, 0.39, 0.04, _telegraph_mat.albedo_color.a)
			_telegraph_fill_mat.set_shader_parameter("tint_color", Color(1, 0.27, 0.02, 0.25))

	func _apply_hit_to_actor(target: Node3D) -> void:
		var props := {StatusEffects.BURNING: 0.32}
		if target.is_in_group("network_players"):
			var network := get_tree().get_first_node_in_group("shared_enemy_network")
			if network != null:
				network.strike_player(target, _damage, Vector3.ZERO, "巨型火焰花", props)
		else:
			props[InteractionResolver.DAMAGE_STRENGTH] = _damage / GameConfig.DAMAGE_POINTS_PER_FULL_STRENGTH
			InteractionResolver.resolve(target, props, {"source": "巨型火焰花", "direct": true, "hit_from": _start})

	func _burst_fx(at: Vector3) -> void:
		get_tree().call_group("world_particles", "actor_flames", at, _splash_radius, 0.9)
		get_tree().call_group("world_particles", "harvest_chips", at, HEAT, 6)
		get_tree().call_group("impact_camera", "shake_impact_at", at, 0.16)

func setup(p_home: Vector3 = Vector3.ZERO) -> void:
	super.setup(p_home)
	add_to_group("giant_flame_flowers")
	_open = 1.0 if _daytime() else 0.0
	_hp_bar_mesh.position.y += 0.35

func _build_visuals() -> void:
	super._build_visuals()
	_base_root.name = "FlameFlowerRoot"
	_shell_materials[2].set_shader_parameter("albedo_color", Color("#d9360c"))
	_shell_materials[3].set_shader_parameter("albedo_color", Color("#ffb928"))
	_rim_mat.set_shader_parameter("albedo_color", HEAT)
	_throat_mat.set_shader_parameter("emission_color", Color("#ff450a"))
	var gold := ItemMeshBuilder.make_toon_material(Color("#ffcb38"), HEAT, 0.55)
	_shell_materials.append(gold)
	for pivot in _petal_pivots:
		pivot.scale = Vector3(0.95, 1.1, 1.35)
		var tip := _make_cylinder(0.155, 0.006, 0.48, gold)
		tip.position = Vector3(0, 0.11, -0.54)
		tip.rotation.x = -1.02
		tip.scale.z = 0.42
		pivot.add_child(tip)
	for i in 3:
		var stamen := _make_cylinder(0.065, 0.042, 0.38, gold)
		stamen.position = Vector3(0.115, 0.18, 0).rotated(Vector3.UP, i * TAU / 3)
		_throat_pivot.add_child(stamen)

func _daytime() -> bool:
	return DayNightController.current_daylight >= ResourceNode.DAYLIGHT_OPEN_THRESHOLD

func _animate_flower(delta: float) -> void:
	super._animate_flower(delta)
	if mode == Mode.STONE:
		return
	_open = move_toward(_open, 1.0 if _daytime() else 0.0, delta * 1.6)
	_throat_pivot.visible = _open > 0.25
	for pivot in _petal_pivots:
		pivot.rotation.x = lerpf(1.92, pivot.rotation.x, _open)

func _build_slam_telegraph() -> void:
	# Only individual fireballs need a ground marker.
	pass

func _step_attack_cycle(delta: float, rate: float) -> void:
	if not _daytime():
		_remaining = 0
		if mode != Mode.DORMANT:
			_enter(Mode.DORMANT)
		return
	if mode == Mode.DORMANT:
		_dormant_timer -= delta
		if _dormant_timer > 0.0:
			return
		_dormant_timer = DORMANT_CHECK_INTERVAL
	_player = _find_nearest_player()
	if not is_instance_valid(_player) or global_position.distance_to(_player.global_position) > VOLLEY_MAX_RANGE * effects.get_sight_range_multiplier():
		_remaining = 0
		_enter(Mode.DORMANT)
		return
	_mode_timer -= delta * rate * _attack_speed_multiplier()
	if mode in [Mode.DORMANT, Mode.TRACKING] or (mode == Mode.COOLDOWN and _remaining == 0 and _mode_timer <= 0.0):
		_enter(Mode.VOLLEY_WINDUP)
		_mode_timer = VOLLEY_WINDUP_TIME
		_remaining = 3
	elif _remaining > 0 and _mode_timer <= 0.0:
		_fire_one()
		_remaining -= 1
		_enter(Mode.COOLDOWN)
		_mode_timer = SHOT_INTERVAL if _remaining > 0 else VOLLEY_COOLDOWN

func _fire_one() -> void:
	var start := _muzzle_world_pos() + Vector3.UP * 0.3
	var landing := _landing_floor(_player.global_position)
	var flight := clampf(0.58 + start.distance_to(landing) * 0.03, 0.65, 1.05)
	var vel := (landing - start) / flight + Vector3.UP * (0.5 * PELLET_MORTAR_GRAVITY * flight)
	var pellet := FirePellet.new()
	get_parent().add_child(pellet)
	pellet.launch(self, start, vel, landing, flight, 1.05, 8.0)
	play_fire_recoil()
	var network := _enemy_network()
	if network != null:
		network.broadcast_projectile_visual("fire_pellet", {"start": start, "velocity": vel,
			"landing": landing, "flight_time": flight, "splash_radius": 1.05})
		network.broadcast_combat_event("spore_flower_fire", global_position, {"id": enemy_network_id()})

func get_interaction_responses(context: Dictionary) -> Dictionary:
	var responses := super.get_interaction_responses(context)
	responses.erase(StatusEffects.BURNING)
	return responses

func apply_interaction(accepted: Dictionary, context: Dictionary) -> Dictionary:
	# Remote hits can arrive directly, bypassing get_interaction_responses.
	if accepted.has(StatusEffects.BURNING):
		accepted = accepted.duplicate()
		accepted.erase(StatusEffects.BURNING)
	return super.apply_interaction(accepted, context)

func _tick_damage(dt: float) -> float:
	# Burning is immune, so all remaining damage over time is frost.
	return effects.tick(dt) * 3.0

func _spawn_hit_drops(_loss: float) -> void:
	pass

func _spawn_death_drops() -> void:
	RecipeUnlockManager.claim_first_win("giant_flame_flower")
	get_tree().call_group("world_loot_spawners", "spawn_burst_loot", "mat_blaze_core", 2, global_position)

func get_hover_info(detailed: bool) -> Dictionary:
	var body := "白天三连发，夜间闭合" if _daytime() else "夜间闭合，暂时停止攻击"
	if detailed:
		body += "\n生命 %.0f / %.0f\n持续移动避开三发燃烧火球。免疫燃烧，霜冻会降低射速并造成三倍冻伤。\n掉落炽焰花芯 ×2。首胜学会制作连发腔。" % [hp, MAX_HP]
		if not effects.describe().is_empty():
			body += "\n" + effects.describe()
	return {"title": "巨型火焰花", "body": body, "accent": HEAT}
