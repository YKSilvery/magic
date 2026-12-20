extends StaticBody3D

const HeldItem := preload("res://scripts/visual/held_item.gd")
const SlimeAnimator := preload("res://scripts/visual/slime_animator.gd")
const SNAP_DISTANCE_SQ := 64.0
const POS_SMOOTH_SPEED := 16.0
const YAW_SMOOTH_SPEED := 18.0
const HIT_FLASH_DURATION := 0.14
const SYNC_MASS_DROP_FLASH_THRESHOLD := 1.5
var held_item: HeldItem
var peer_id: int
var session: Node
var destination := Vector3.ZERO
var velocity := Vector3.ZERO
var is_dead := false
var first_pose := true
var _burning := 0.0
var _flame_cooldown := 0.0
var _wet := 0.0
var gravity_strength := 0.0
var _wet_cooldown := 0.0
var body_mass := 0.0
var carried_mass := 0.0
var _last_pose_ms := 0
var slime_color: Color = Color("#78e692")
var nickname: String = ""
var _body_mesh: Node3D
var _body_material: ShaderMaterial
var _shadow_caster: Node3D
var _eye_l: Node3D
var _eye_r: Node3D
var _movement_yaw := 0.0
var _cast_time := SlimeAnimator.ATTACK_ANIM_DURATION
var _animator := SlimeAnimator.new()
var _net_anim_mode: int = SlimeAnimator.AnimMode.IDLE
var _net_charge_ratio: float = 0.0
var _net_vel_y: float = 0.0
var _hit_flash: float = 0.0

func configure(owner_session: Node, id: int, player: PlayerController) -> void:
	session = owner_session
	peer_id = id
	collision_layer = 4
	collision_mask = 0
	add_to_group("network_players")
	var body := player.get_node("VisualRoot").duplicate(0) as Node3D
	body.transform = Transform3D.IDENTITY
	add_child(body)
	_body_mesh = body.get_node("BodyMesh")
	_shadow_caster = body.get_node_or_null("ShadowCaster")
	_eye_l = body.get_node_or_null("EyeL")
	_eye_r = body.get_node_or_null("EyeR")
	_animator.bind(_body_mesh, _shadow_caster, _eye_l, _eye_r)
	_animator.posterize_fps = player.anim_posterize_fps
	_animator.idle_breath_speed = player.idle_breath_speed
	_animator.idle_breath_amp = player.idle_breath_amp
	_animator.step(0.0, false)
	_ensure_unique_body_material()
	PlayerController.apply_slime_color_to_material(_body_material, slime_color)
	held_item = HeldItem.new()
	held_item.attach(_body_mesh)
	add_child(held_item)
	add_child(player.get_node("CollisionShape3D").duplicate(0))

func set_nickname(new_name: String) -> void:
	nickname = new_name.strip_edges()

func set_slime_color(color: Color) -> void:
	slime_color = Color(clampf(color.r, 0.0, 1.0), clampf(color.g, 0.0, 1.0), clampf(color.b, 0.0, 1.0), 1.0)
	_ensure_unique_body_material()
	if _body_material != null:
		PlayerController.apply_slime_color_to_material(_body_material, slime_color)

func _ensure_unique_body_material() -> void:
	var mesh_inst := _body_mesh as MeshInstance3D
	if mesh_inst == null:
		return
	if _body_material == null:
		if mesh_inst.material_override is ShaderMaterial:
			_body_material = (mesh_inst.material_override as ShaderMaterial).duplicate() as ShaderMaterial
		else:
			_body_material = PlayerController._create_slime_toon_material()
		mesh_inst.material_override = _body_material

func pose(point: Vector3, mass: float, yaw: float, equipment_mass: float, burning := 0.0, anim_packed := 0, vel_y := 0.0, wet := 0.0) -> void:
	if not point.is_finite():
		return
	var now_ms := Time.get_ticks_msec()
	var prev_destination := destination
	var prev_mode := _net_anim_mode
	var prev_mass := body_mass
	var was_dead := is_dead
	_burning = burning
	_wet = wet
	destination = point
	body_mass = mass
	carried_mass = equipment_mass
	is_dead = mass <= 0.0
	if is_dead:
		_hit_flash = 0.0
		if _body_material != null:
			_body_material.set_shader_parameter("hit_flash", 0.0)
	elif not first_pose and not was_dead and (prev_mass - mass) >= SYNC_MASS_DROP_FLASH_THRESHOLD:
		trigger_hit_flash()
	_net_anim_mode = SlimeAnimator.unpack_network_anim_mode(anim_packed)
	_net_charge_ratio = SlimeAnimator.unpack_network_charge_ratio(anim_packed)
	_net_vel_y = vel_y if is_finite(vel_y) else 0.0
	var snapped := first_pose or position.distance_squared_to(point) > SNAP_DISTANCE_SQ
	if snapped:
		position = point
		velocity = Vector3.ZERO
		if not _animator.attack_active:
			rotation.y = yaw
	elif _last_pose_ms > 0 and now_ms > _last_pose_ms and not is_dead:
		var dt := clampf(float(now_ms - _last_pose_ms) * 0.001, 0.02, 0.5)
		velocity = velocity.lerp((point - prev_destination) / dt, 0.5)
	else:
		velocity = Vector3.ZERO
	if not first_pose and not is_dead:
		if prev_mode != SlimeAnimator.AnimMode.AIRBORNE and _net_anim_mode == SlimeAnimator.AnimMode.AIRBORNE and _net_vel_y > 1.0:
			_animator.trigger_squash(-0.32)
		elif prev_mode == SlimeAnimator.AnimMode.AIRBORNE and _net_anim_mode != SlimeAnimator.AnimMode.AIRBORNE:
			_animator.trigger_squash(0.28)
	_last_pose_ms = now_ms
	first_pose = false
	_movement_yaw = yaw
	var factor := clampf(pow(maxf(mass, 0.0) / GameConfig.SLIME_INITIAL_MASS, 1.0 / 3.0), 0.25, 5.0)
	scale = Vector3.ONE * factor
	visible = not is_dead
	collision_layer = 4 if visible else 0

func is_alive() -> bool:
	return visible and not is_dead and body_mass > 0.0

func get_payload_position() -> Vector3:
	return destination

func animate_wand_cast(direction: Vector3) -> void:
	if Vector2(direction.x, direction.z).length_squared() > 0.0001:
		rotation.y = atan2(direction.x, direction.z)
	_animator.trigger_attack()
	_cast_time = _animator.attack_time

func animate_melee_sweep(direction: Vector3) -> void:
	held_item.begin_sweep()
	animate_wand_cast(direction)

func play_attack_anim(target_world_pos: Vector3 = Vector3.ZERO) -> void:
	if is_dead:
		return
	if target_world_pos != Vector3.ZERO and target_world_pos.is_finite():
		var d := target_world_pos - global_position
		d.y = 0.0
		if d.length_squared() > 0.0004:
			rotation.y = atan2(d.x, d.z)
			_movement_yaw = rotation.y
	_animator.trigger_attack()
	_cast_time = _animator.attack_time

func _physics_process(delta: float) -> void:
	if gravity_strength > 0.01 and not is_dead and is_visible_in_tree():
		AlchemicalForces.pull_nearby(get_tree(), global_position + Vector3.UP * 0.45, 5.2, 0.85 * gravity_strength, delta, self, true, self)

func _process(delta: float) -> void:
	var previous := position
	position = position.lerp(destination, 1.0 - exp(-POS_SMOOTH_SPEED * delta))
	if _body_mesh != null:
		_update_slime_animation(delta, position - previous)
	_update_hit_flash(delta)

	if visible and _burning > 0.0:
		_flame_cooldown -= delta
		if _flame_cooldown <= 0.0:
			_flame_cooldown = 0.15
			get_tree().call_group("world_particles", "actor_flames", global_position + Vector3.UP * 0.35 * scale.y, scale.x * 0.4, _burning)
	if visible and _wet > 0.0:
		_wet_cooldown -= delta
		if _wet_cooldown <= 0.0:
			_wet_cooldown = 0.28
			get_tree().call_group("world_particles", "wet_drip", global_position + Vector3.UP * 0.35 * scale.y, scale.x * 0.14)

func get_hover_info(detailed: bool) -> Dictionary:
	if not visible or is_dead:
		return {}
	var display_name := nickname
	if display_name.is_empty() and session != null and session.has_method("get_peer_name"):
		display_name = String(session.call("get_peer_name", peer_id))
	if display_name.is_empty():
		display_name = "队友 #%d" % peer_id
	if not detailed:
		return {
			"title": display_name,
			"body": "联机队友 | 质量 %.1f kg" % body_mass,
			"accent": slime_color,
		}
	var body := "联机队友\n质量（生命） %.1f kg\n携带负重：%.2f kg" % [body_mass, carried_mass]
	var status_parts: PackedStringArray = []
	if _burning > 0.01:
		status_parts.append("燃烧")
	if _wet > 0.01:
		status_parts.append("潮湿")
	if not status_parts.is_empty():
		body += "\n状态：" + "、".join(status_parts)
	return {"title": display_name, "body": body, "accent": slime_color}

func _update_slime_animation(delta: float, displacement: Vector3) -> void:
	var horiz_speed := Vector2(displacement.x, displacement.z).length() / maxf(delta, 0.001)
	var mode := _net_anim_mode
	if mode == SlimeAnimator.AnimMode.IDLE and horiz_speed > 0.15:
		mode = SlimeAnimator.AnimMode.MOVING
	_animator.set_motion_state(mode, horiz_speed, _net_vel_y, _net_charge_ratio)
	var attack_finished := _animator.step(delta, true)
	if attack_finished:
		rotation.y = _movement_yaw
	elif not _animator.attack_active:
		rotation.y = lerp_angle(rotation.y, _movement_yaw, 1.0 - exp(-YAW_SMOOTH_SPEED * delta))
	_cast_time = _animator.attack_time if _animator.attack_active else SlimeAnimator.ATTACK_ANIM_DURATION

func get_interaction_responses(_context: Dictionary) -> Dictionary:
	if not visible or is_dead or session == null or session.game == null:
		return {}
	return {
		"heal": 1.0,
		"heal_fraction": 1.0,
		"recovery": 1.0,
		"damage_strength": 1.0,
		"impact": 1.0,
		"wet": 1.0,
		"adhesion": 1.0,
		"agility": 1.0,
		"flammable": 1.0,
		"burning": 1.0,
		"frost": 1.0,
		"brittle": 1.0,
		"armor": 1.0,
		"blind": 1.0,
		"gravity": 1.0,
		"shock": 1.0,
		"paralyze": 1.0,
	}

func trigger_hit_flash() -> void:
	if is_dead:
		return
	_hit_flash = HIT_FLASH_DURATION
	if _body_material != null:
		_body_material.set_shader_parameter("hit_flash", 1.0)

func _update_hit_flash(delta: float) -> void:
	if _hit_flash <= 0.0:
		return
	_hit_flash = maxf(0.0, _hit_flash - delta)
	var strength := clampf(_hit_flash / HIT_FLASH_DURATION, 0.0, 1.0)
	if _body_material != null:
		_body_material.set_shader_parameter("hit_flash", strength)

func apply_interaction(properties: Dictionary, context: Dictionary) -> Dictionary:
	if not visible or is_dead or session == null:
		return {}
	var melee := bool(context.get("melee_attack", false))
	var src := String(context.get("source", ""))
	if SlimeStats.has_instant_damage(properties):
		trigger_hit_flash()
	session.deliver(peer_id, properties, Vector3.ZERO, melee, src)
	return properties

func launch_from_explosion(impulse: Vector3) -> void:
	if not visible or is_dead or session == null:
		return
	session.deliver(peer_id, {}, impulse)
