extends GiantSporeFlower

const SHOT_INTERVAL := 0.21
const FIRE_VOLLEY_COOLDOWN := 1.2
const FIRE_SPLASH_RADIUS := 1.85
const CONTACT_BURN := 0.30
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
		if _marker != null:
			var progress := clampf(_time / _flight_time, 0.0, 1.0)
			_marker.paint(Color(1, 0.39, 0.04, lerpf(0.45, 0.94, progress)), Color(1, 0.27, 0.02, 0.25), lerpf(0.16, 1.0, progress))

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
		get_tree().call_group("world_particles", "actor_flames", at, _splash_radius, 3.0)
		get_tree().call_group("world_particles", "harvest_chips", at, HEAT, 6)
		get_tree().call_group("impact_camera", "shake_impact_at", at, 0.16)

func setup(p_home: Vector3 = Vector3.ZERO) -> void:
	super.setup(p_home)
	add_to_group("giant_flame_flowers")
	_open = 1.0 if _daytime() else 0.0
	_hp_bar_mesh.position.y += 0.35

func _build_visuals() -> void:
	var stem := ItemMeshBuilder.make_toon_material(Color("#30483d"))
	var leaf := ItemMeshBuilder.make_toon_material(Color("#638353"))
	var garnet := ItemMeshBuilder.make_toon_material(Color("#982e29"))
	var red := ItemMeshBuilder.make_toon_material(Color("#d54724"))
	_rim_mat = ItemMeshBuilder.make_toon_material(Color("#ff982b"), HEAT, 0.14)
	_throat_mat = ItemMeshBuilder.make_toon_material(Color("#ffe68c"), Color("#ffad32"), 0.25)
	_shell_materials = [stem, leaf, garnet, red, _rim_mat, _throat_mat]
	_base_root = Node3D.new()
	_base_root.name = "FlameFlowerRoot"
	add_child(_base_root)
	_stem_mesh = _block(_base_root, Vector3(0, CROWN_REST_Y / 2, 0), Vector3(0.42, 1, 0.42), stem)
	_stem_mesh.scale.y = CROWN_REST_Y
	_crown_root = Node3D.new()
	_crown_root.position.y = CROWN_REST_Y
	_base_root.add_child(_crown_root)
	_block(_crown_root, Vector3.ZERO, Vector3(0.68, 0.3, 0.68), garnet)
	_throat_pivot = Node3D.new()
	_throat_pivot.position.y = 0.3
	_crown_root.add_child(_throat_pivot)
	_throat_core_mesh = _block(_throat_pivot, Vector3.ZERO, Vector3(0.46, 0.48, 0.46), _rim_mat)
	_block(_throat_pivot, Vector3(0, 0.35, 0), Vector3(0.32, 0.3, 0.32), _throat_mat)
	_block(_throat_pivot, Vector3(0.08, 0.59, 0), Vector3(0.16, 0.18, 0.16), _throat_mat)

	# Shared faceted segments: broad red shoulders curl into thin gold tips.
	var shoulder := _taper(0.19, 0.32, 0.40)
	var tongue := _taper(0.32, 0.14, 0.49)
	var tip := _taper(0.14, 0.0, 0.36)
	for i in 6:
		var yaw := TAU * i / 6.0
		var blade := Node3D.new()
		blade.rotation.y = yaw + TAU / 12.0
		_base_root.add_child(blade)
		_segment(blade, shoulder, Vector3(0, 0.12, -0.27), stem)
		_segment(blade, tongue, Vector3(0, 0.12, -0.70), leaf)
		_segment(blade, tip, Vector3(0, 0.18, -1.10), leaf).rotation.x += 0.35
		var pivot := Node3D.new()
		pivot.position = Vector3.FORWARD.rotated(Vector3.UP, yaw) * 0.29
		var pitch := 1.14 if i % 2 == 0 else 0.63
		pivot.rotation = Vector3(pitch, yaw, 0)
		_crown_root.add_child(pivot)
		_petal_pivots.append(pivot)
		_petal_base_pitches.append(pitch)
		_segment(pivot, shoulder, Vector3(0, 0, -0.18), garnet)
		_segment(pivot, tongue, Vector3(0.04, 0, -0.61), red).rotation.z = -0.17
		_segment(pivot, tip, Vector3(0.15, 0.05, -0.99), _rim_mat).rotation = Vector3(-1.26, -0.43, 0)

func _taper(bottom: float, top: float, height: float) -> CylinderMesh:
	var mesh := CylinderMesh.new()
	mesh.radial_segments = 8
	mesh.rings = 0
	mesh.bottom_radius = bottom
	mesh.top_radius = top
	mesh.height = height
	return mesh

func _segment(parent: Node3D, mesh: Mesh, at: Vector3, mat: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.material_override = mat
	part.position = at
	part.rotation.x = -PI / 2
	part.scale.z = 0.46
	parent.add_child(part)
	return part

func _block(parent: Node3D, at: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var block := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	block.mesh = box
	block.material_override = mat
	block.position = at
	parent.add_child(block)
	return block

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
		_mode_timer = SHOT_INTERVAL if _remaining > 0 else FIRE_VOLLEY_COOLDOWN

func _fire_one() -> void:
	var start := _muzzle_world_pos() + Vector3.UP * 0.3
	var target := _player.global_position
	var flight := clampf(1.16 + start.distance_to(target) * 0.025, 1.2, 1.55)
	var landing := _landing_floor(target + _get_volley_target_velocity() * flight)
	var vel := (landing - start) / flight + Vector3.UP * (0.5 * PELLET_MORTAR_GRAVITY * flight)
	var pellet := FirePellet.new()
	get_parent().add_child(pellet)
	pellet.launch(self, start, vel, landing, flight, FIRE_SPLASH_RADIUS, 8.0)
	play_fire_recoil()
	var network := _enemy_network()
	if network != null:
		network.broadcast_projectile_visual("fire_pellet", {"start": start, "velocity": vel,
			"landing": landing, "flight_time": flight, "splash_radius": FIRE_SPLASH_RADIUS})
		network.broadcast_combat_event("spore_flower_fire", global_position, {"id": enemy_network_id()})

func get_interaction_responses(context: Dictionary) -> Dictionary:
	if not _daytime():
		return {}
	var responses := super.get_interaction_responses(context)
	responses.erase(StatusEffects.BURNING)
	return responses

func apply_interaction(accepted: Dictionary, context: Dictionary) -> Dictionary:
	# Remote hits can arrive directly, bypassing get_interaction_responses.
	if not _daytime():
		return {}
	if accepted.has(StatusEffects.BURNING):
		accepted = accepted.duplicate()
		accepted.erase(StatusEffects.BURNING)
	var result := super.apply_interaction(accepted, context)
	if result.get("damaged", false) and context.get("melee_contact", false):
		result["contact_effects"] = {StatusEffects.BURNING: CONTACT_BURN}
	return result

func _tick_damage(dt: float) -> float:
	# Burning is immune, so all remaining damage over time is frost.
	var damage := effects.tick(dt)
	return damage * 3.0 if _daytime() else 0.0

func _spawn_hit_drops(_loss: float) -> void:
	pass

func _spawn_death_drops() -> void:
	RecipeUnlockManager.claim_first_win("giant_flame_flower")
	get_tree().call_group("world_loot_spawners", "spawn_burst_loot", "mat_blaze_core", 2, global_position)

func get_hover_info(detailed: bool) -> Dictionary:
	var body := "白天三连发，夜间闭合无敌" if _daytime() else "夜间闭合，免疫伤害且停止攻击"
	if detailed:
		body += "\n生命 %.0f / %.0f\n徒手或用工具攻击会引火烧身。火球会预判走位，发射后变向躲避。免疫燃烧，霜冻会降低射速并造成三倍冻伤。\n掉落炽焰花芯 ×2。首胜学会制作连发腔。" % [hp, MAX_HP]
		if not effects.describe().is_empty():
			body += "\n" + effects.describe()
	return {"title": "巨型火焰花", "body": body, "accent": HEAT}
