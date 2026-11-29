extends StaticBody3D

const HeldItem := preload("res://scripts/visual/held_item.gd")
var held_item: HeldItem
var peer_id: int
var session: Node
var destination := Vector3.ZERO
var first_pose := true
var _burning := 0.0
var _flame_cooldown := 0.0
var body_mass := 0.0
var carried_mass := 0.0
var _body_mesh: Node3D
var _shadow_caster: Node3D
var _eye_l: Node3D
var _eye_r: Node3D
var _movement_yaw := 0.0
var _cast_time := PlayerController.ATTACK_ANIM_DURATION
var _walk_phase := 0.0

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
	held_item = HeldItem.new()
	held_item.attach(_body_mesh)
	add_child(held_item)
	add_child(player.get_node("CollisionShape3D").duplicate(0))

func pose(point: Vector3, mass: float, yaw: float, equipment_mass: float, burning := 0.0) -> void:
	_burning = burning
	destination = point
	body_mass = mass
	carried_mass = equipment_mass
	if first_pose or position.distance_squared_to(point) > 16.0:
		position = point
	first_pose = false
	_movement_yaw = yaw
	if _cast_time >= PlayerController.ATTACK_ANIM_DURATION:
		rotation.y = yaw
	var factor := clampf(pow(mass / GameConfig.SLIME_INITIAL_MASS, 1.0 / 3.0), 0.25, 5.0)
	scale = Vector3.ONE * factor
	visible = mass > 0.0
	collision_layer = 4 if visible else 0

func get_payload_position() -> Vector3:
	return destination

func animate_wand_cast(direction: Vector3) -> void:
	if Vector2(direction.x, direction.z).length_squared() > 0.0001:
		rotation.y = atan2(direction.x, direction.z)
	_cast_time = 0.0
	PlayerController.apply_attack_pose(_body_mesh, _shadow_caster, _eye_l, _eye_r, _cast_time)

func _process(delta: float) -> void:
	var previous := position
	position = position.lerp(destination, 1.0 - exp(-20.0 * delta))
	if _body_mesh != null:
		_update_slime_animation(delta, position - previous)

	if visible and _burning > 0.0:
		_flame_cooldown -= delta
		if _flame_cooldown <= 0.0:
			_flame_cooldown = 0.15
			get_tree().call_group("world_particles", "actor_flames", global_position + Vector3.UP * 0.35 * scale.y, scale.x * 0.4, _burning)

func _update_slime_animation(delta: float, displacement: Vector3) -> void:
	_cast_time = minf(_cast_time + delta, PlayerController.ATTACK_ANIM_DURATION)
	var speed := Vector2(displacement.x, displacement.z).length() / maxf(delta, 0.001)
	if speed > 0.15:
		_walk_phase += delta * maxf(speed * 2.4, 3.0)
	if _cast_time < PlayerController.ATTACK_ANIM_DURATION:
		PlayerController.apply_attack_pose(_body_mesh, _shadow_caster, _eye_l, _eye_r, _cast_time)
		return
	rotation.y = _movement_yaw
	if speed > 0.15:
		PlayerController.apply_walk_pose(_body_mesh, _shadow_caster, _eye_l, _eye_r, _walk_phase)
	else:
		PlayerController.apply_slime_pose(_body_mesh, _shadow_caster, _eye_l, _eye_r, Vector3.ONE, Vector3.ZERO, Vector3.ZERO, 1.0)

func get_interaction_responses(_context: Dictionary) -> Dictionary:
	return session.game.slime_stats.effects.get_responses().merged({"heal":1.0,"heal_fraction":1.0,"damage_strength":1.0,"impact":1.0}) if visible else {}

func apply_interaction(properties: Dictionary, _context: Dictionary) -> Dictionary:
	session.deliver(peer_id, properties, Vector3.ZERO)
	return properties

func launch_from_explosion(impulse: Vector3) -> void:
	session.deliver(peer_id, {}, impulse)
