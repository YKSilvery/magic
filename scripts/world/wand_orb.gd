class_name WandOrb
extends Node3D

const WAND_BOLT := preload("res://scripts/world/wand_bolt.gd")
const WAND_VFX := preload("res://scripts/world/wand_liquid_vfx.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")
const MIXTURE := preload("res://scripts/data/mixture.gd")
const _DeliveryCommon := preload("res://scripts/world/wand_delivery_common.gd")

const BASE_LIFETIME := 3.0
const MIN_LIFETIME := 1.5
const MAX_LIFETIME := 9.0
const BASE_RADIUS := 1.1
const MIN_RADIUS := 0.9
const MAX_RADIUS := 1.6
const TICK_INTERVAL := 0.2
const ORB_TICK_EFFECT_SCALE := 0.25
const EXTERNAL_SPAWN_OFFSET := 2.0
const SPEED_MOD_SCALE := 14.0
const VELOCITY_DRAG := 3.2
const HOMING_DRIFT_SPEED := 2.6
const VISUAL_TAIL := 0.22
const WALL_BLOCK_MASK := 1 | 2 | 16
const VERTICAL_TOLERANCE := 1.5

var _caster: CollisionObject3D
var _dir := Vector3.FORWARD
var _velocity := Vector3.ZERO
var _radius := BASE_RADIUS
var _lifetime := BASE_LIFETIME
var _remaining_bounces := 0
var _homing_strength := 0.0
var _homing_range := ALCHEMICAL_FORCES.BASE_HOMING_RANGE
var _gust_per_tick := 0.0
var _gravity_strength := 0.0
var gravity_motion := AlchemicalForces.GravityMotion.new()
var _vfx: Dictionary = {}
var _tick_effects: Dictionary = {}
var _triggers: Dictionary = {}
var _hit_meta: Dictionary = {}
var _trigger_callback: Callable = Callable()
var _triggers_fired: Dictionary = {}
var _drip_interval_s := 0.0
var _drip_timer := 0.0
var _hv_wet_max_mult := 1.0

var _elapsed := 0.0
var _tick_accum := 0.0
var _expired := false
var _pulse := 0.0
var _visual_root: Node3D
var _core_mesh: MeshInstance3D
var _aura_mesh: MeshInstance3D
var _ring_mesh: MeshInstance3D
var _base_y := 0.0


func launch(
	caster: CollisionObject3D,
	sample: Dictionary,
	start: Vector3,
	direction: Vector3,
	_distance: float,
	ancient: bool,
	effect_context: Dictionary = {},
	stream_meta: Dictionary = {}
) -> void:
	var profile := WAND_BOLT.cast_profile(sample, ancient, effect_context, stream_meta)
	_vfx = WAND_VFX.analyze(sample, profile)

	_caster = caster
	_dir = direction.normalized() if direction.length_squared() > 0.000001 else Vector3.FORWARD

	var reach_mult := float(profile.reach_multiplier)
	var scale_mult := float(profile.visual_scale)
	_lifetime = clampf(BASE_LIFETIME * reach_mult, MIN_LIFETIME, MAX_LIFETIME)
	_radius = clampf(BASE_RADIUS * clampf(scale_mult, 0.85, 1.45), MIN_RADIUS, MAX_RADIUS)
	_remaining_bounces = int(profile.get("bounce_count", 0))

	var kin: Dictionary = stream_meta.get("kinematics", {}) if stream_meta.get("kinematics") is Dictionary else {}
	var kin_speed := maxf(0.2, float(kin.get("speed_mult", 1.0)))
	if kin_speed > 1.001:
		var flat_vel_dir := Vector3(_dir.x, 0.0, _dir.z)
		flat_vel_dir = flat_vel_dir.normalized() if flat_vel_dir.length_squared() > 0.0001 else Vector3.FORWARD
		_velocity = flat_vel_dir * ((kin_speed - 1.0) * SPEED_MOD_SCALE)
	else:
		_velocity = Vector3.ZERO

	_homing_strength = _DeliveryCommon.extract_homing_strength(profile)
	_homing_range = ALCHEMICAL_FORCES.homing_range(reach_mult)

	var orb_effects: Dictionary = InteractionResolver.actor_effects(profile.effects)
	_tick_effects = {}
	for channel in orb_effects:
		_tick_effects[channel] = float(orb_effects[channel]) * ORB_TICK_EFFECT_SCALE

	var gust_dose := ALCHEMICAL_FORCES.wand_dose_scale(float(profile.effects.get(InteractionResolver.GUST, 0.0)), 0.10, 2.5)
	_gust_per_tick = clampf(0.32 * gust_dose, 0.0, 0.85)
	_gravity_strength = ALCHEMICAL_FORCES.wand_dose_scale(float(profile.effects.get("gravity", 0.0)), 0.10, 2.5)
	add_to_group("gravity_projectiles")

	_triggers = stream_meta.get("triggers", {}) if stream_meta.get("triggers") is Dictionary else {}
	_hit_meta = stream_meta
	var cb: Variant = stream_meta.get("_trigger_callback", Callable())
	_trigger_callback = cb if cb is Callable else Callable()
	_triggers_fired.clear()
	_drip_interval_s = maxf(0.0, float(stream_meta.get("drip_interval_s", 0.0)))
	if _drip_interval_s <= 0.001 and _DeliveryCommon.has_triggers_for(_triggers, "on_drip"):
		_drip_interval_s = 0.25
	_drip_timer = 0.0
	_hv_wet_max_mult = maxf(1.0, float(profile.get("hv_wet_max_mult", 1.0)))

	# External cast spawns safely ahead of stationary caster; internal coupler spawns in place.
	var trigger_depth := int(stream_meta.get("_trigger_depth", 0))
	var spawn_pos := start
	if trigger_depth == 0:
		var flat_dir := Vector3(_dir.x, 0.0, _dir.z)
		flat_dir = flat_dir.normalized() if flat_dir.length_squared() > 0.0001 else Vector3.FORWARD
		var offset_dist := maxf(EXTERNAL_SPAWN_OFFSET, _radius + 0.90)
		var desired_pos := start + flat_dir * offset_dist
		if is_inside_tree() and get_world_3d() != null:
			var space := get_world_3d().direct_space_state
			var exclude: Array[RID] = []
			if is_instance_valid(_caster):
				exclude.append(_caster.get_rid())
			var ray := PhysicsRayQueryParameters3D.create(start, desired_pos, WALL_BLOCK_MASK, exclude)
			var hit := space.intersect_ray(ray)
			if not hit.is_empty():
				var hit_pos: Vector3 = hit.position
				var dist_to_wall := start.distance_to(hit_pos)
				spawn_pos = start + flat_dir * maxf(0.0, dist_to_wall - 0.35)
			else:
				spawn_pos = desired_pos
		else:
			spawn_pos = desired_pos

	global_position = spawn_pos
	_base_y = spawn_pos.y
	_elapsed = 0.0
	_tick_accum = 0.0
	_expired = false
	_pulse = 0.0

	_build_visual()
	# Tick 0 immediately on spawn so internal triggers and close contacts feel responsive.
	_execute_orb_tick()


func _physics_process(delta: float) -> void:
	if is_queued_for_deletion():
		return
	_elapsed += delta
	if not _expired:
		_step_movement(delta)

		if _gravity_strength > 0.01 and is_inside_tree():
			ALCHEMICAL_FORCES.pull_nearby(get_tree(), global_position, _radius * 2.2, 1.5 * _gravity_strength, delta, self, true, self)

		_tick_accum += delta
		while _tick_accum >= TICK_INTERVAL:
			_tick_accum -= TICK_INTERVAL
			_execute_orb_tick()

		if _elapsed >= _lifetime:
			_expired = true
			remove_from_group("gravity_projectiles")
			_fire_trigger("on_expire", global_position, _dir, null, 1.0)
		elif _drip_interval_s > 0.001 and _trigger_callback.is_valid() and _DeliveryCommon.has_triggers_for(_triggers, "on_drip"):
			var drip_specs: Array = _triggers.get("on_drip", [])
			var drip_cb := func(mode: String, origin: Vector3, dir: Vector3, actor: Node, _ratio: float) -> void:
				_trigger_callback.call(mode, drip_specs, origin, dir, actor)
			_drip_timer = _DeliveryCommon.tick_drip(_drip_timer, delta, _drip_interval_s, _triggers, drip_cb, global_position, Vector3.DOWN)

	_update_visual(delta)
	if _elapsed >= _lifetime + VISUAL_TAIL:
		queue_free()


func _step_movement(delta: float) -> void:
	_velocity += gravity_motion.take()
	var step_vec := Vector3.ZERO
	if _velocity.length_squared() > 0.0025:
		step_vec += _velocity * delta
		_velocity *= exp(-VELOCITY_DRAG * delta)
		if _velocity.length_squared() < 0.0025:
			_velocity = Vector3.ZERO

	if _homing_strength > 0.01 and is_inside_tree():
		var target := _find_nearest_homing_enemy()
		if target != null:
			var target_pos: Vector3 = WAND_BOLT.target_aim_center(target)
			var to_target := Vector3(target_pos.x - global_position.x, 0.0, target_pos.z - global_position.z)
			var dist := to_target.length()
			if dist > 0.35:
				var drift_speed := HOMING_DRIFT_SPEED * clampf(_homing_strength, 0.5, 1.5)
				step_vec += (to_target / dist) * minf(drift_speed * delta, dist - 0.25)

	if step_vec.length_squared() <= 0.000001:
		return

	var start_pos := global_position
	var end_pos := start_pos + step_vec
	if is_inside_tree() and get_world_3d() != null:
		var space := get_world_3d().direct_space_state
		var exclude: Array[RID] = []
		if is_instance_valid(_caster):
			exclude.append(_caster.get_rid())
		var ray := PhysicsRayQueryParameters3D.create(start_pos, end_pos, WALL_BLOCK_MASK, exclude)
		var hit := space.intersect_ray(ray)
		if not hit.is_empty():
			var normal: Vector3 = hit.normal
			var hit_pos: Vector3 = hit.position
			if _remaining_bounces > 0 and _velocity.length_squared() > 0.01:
				_remaining_bounces -= 1
				var flat_n := Vector3(normal.x, 0.0, normal.z)
				flat_n = flat_n.normalized() if flat_n.length_squared() > 0.0001 else normal.normalized()
				_velocity = _velocity.bounce(flat_n) * 0.85
				global_position = hit_pos + flat_n * 0.18
			else:
				_velocity = Vector3.ZERO
				global_position = hit_pos + normal * 0.20
			_base_y = global_position.y
			return

	global_position = end_pos
	_base_y = global_position.y


func _find_nearest_homing_enemy() -> Node3D:
	var best: Node3D = null
	var best_dist_sq := _homing_range * _homing_range
	var live_caster: CollisionObject3D = _caster if is_instance_valid(_caster) else null
	for node in WAND_BOLT._collect_enemy_candidates(get_tree()):
		if node == null or not is_instance_valid(node) or node == live_caster:
			continue
		if not WAND_BOLT._is_hittable_enemy(node, live_caster):
			continue
		var n3 := node as Node3D
		if n3 == null:
			continue
		var d_sq := global_position.distance_squared_to(WAND_BOLT.target_aim_center(n3))
		if d_sq < best_dist_sq:
			best_dist_sq = d_sq
			best = n3
	return best


func _execute_orb_tick() -> void:
	_pulse = 1.0
	if not is_inside_tree():
		return

	var origin := global_position
	var space := get_world_3d().direct_space_state if get_world_3d() != null else null
	var live_caster: CollisionObject3D = _caster if is_instance_valid(_caster) else null

	for node in _collect_orb_candidates(space, origin, _radius + 1.0):
		var target := node as Node3D
		if target == null:
			continue
		var center: Vector3 = WAND_BOLT.target_aim_center(target)
		var hit_r: float = WAND_BOLT.target_hit_radius(target)
		if absf(center.y - origin.y) > VERTICAL_TOLERANCE + hit_r:
			continue
		var dx := center.x - origin.x
		var dz := center.z - origin.z
		var max_r := _radius + hit_r
		if dx * dx + dz * dz > max_r * max_r:
			continue
		if space != null and target != live_caster and _is_blocked_by_wall(space, origin, center, target):
			continue

		var orb_ctx := _DeliveryCommon.build_resolve_context("法杖驻留体", true, _hv_wet_max_mult, {"hit_from": origin})
		_DeliveryCommon.resolve_hit(_hit_meta, target, _tick_effects, orb_ctx)
		var out_dir := Vector3(dx, 0.0, dz)
		out_dir = out_dir.normalized() if out_dir.length_squared() > 0.0001 else _dir
		if _gust_per_tick > 0.001:
			ALCHEMICAL_FORCES.apply_gust_impulse(target, out_dir, _gust_per_tick, false)
		_fire_trigger("on_hit", center, out_dir, target, ORB_TICK_EFFECT_SCALE)


func _collect_orb_candidates(
	space: PhysicsDirectSpaceState3D,
	origin: Vector3,
	search_radius: float
) -> Array[Node]:
	var out: Array[Node] = []
	var seen: Dictionary = {}
	if space != null:
		var shape := SphereShape3D.new()
		shape.radius = search_radius
		var query := PhysicsShapeQueryParameters3D.new()
		query.shape = shape
		query.transform.origin = origin
		query.collision_mask = WAND_BOLT.HIT_MASK
		for hit in space.intersect_shape(query, 128):
			var collider: Variant = hit.get("collider")
			if collider is Node and not seen.has(collider) and _is_hittable_target(collider as Node):
				seen[collider] = true
				out.append(collider as Node)
	for node in WAND_BOLT._collect_enemy_candidates(get_tree()):
		if node != null and not seen.has(node) and _is_hittable_target(node):
			seen[node] = true
			out.append(node)
	# Include caster so walking into own orb triggers both self-effect and coupler on_hit.
	if _caster != null and is_instance_valid(_caster) and not seen.has(_caster) and _is_hittable_target(_caster):
		seen[_caster] = true
		out.append(_caster)
	return out


static func _is_hittable_target(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	if not (node is CollisionObject3D):
		return false
	var co := node as CollisionObject3D
	if not co.visible or not co.is_inside_tree():
		return false
	if not co.has_method("apply_interaction"):
		return false
	var hp_val: Variant = co.get("hp")
	if hp_val != null and float(hp_val) <= 0.0:
		return false
	return true


static func _is_blocked_by_wall(
	space: PhysicsDirectSpaceState3D,
	from: Vector3,
	to: Vector3,
	target_node: Node3D
) -> bool:
	var ray_exclude: Array[RID] = []
	if target_node is CollisionObject3D:
		ray_exclude.append((target_node as CollisionObject3D).get_rid())
	var query := PhysicsRayQueryParameters3D.create(from, to, WALL_BLOCK_MASK, ray_exclude)
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return false
	var collider: Object = hit.collider
	if collider == target_node:
		return false
	if collider != null and collider.has_method("apply_interaction"):
		return false
	return true


func _fire_trigger(mode: String, pos: Vector3, dir: Vector3, hit_actor: Object, effect_scale: float = 1.0) -> void:
	if not _trigger_callback.is_valid() or not _DeliveryCommon.has_triggers_for(_triggers, mode):
		return
	var specs: Array = _triggers.get(mode, [])
	var adapter := func(m: String, p: Vector3, d: Vector3, actor: Node, ratio: float) -> void:
		var out_specs: Array = specs
		if not is_equal_approx(ratio, 1.0):
			out_specs = []
			for raw_s in specs:
				if raw_s is Dictionary:
					var scaled: Dictionary = (raw_s as Dictionary).duplicate(false)
					scaled["power_scale"] = float(scaled.get("power_scale", 1.0)) * ratio
					out_specs.append(scaled)
		_trigger_callback.call(m, out_specs, p, d, actor)
	_DeliveryCommon.fire_trigger(mode, pos, dir, hit_actor as Node, _triggers, _triggers_fired, adapter, effect_scale, mode == "on_hit")


func _build_visual() -> void:
	var tint: Color = _vfx.get("tint", Color("#76b8ff"))
	_visual_root = Node3D.new()
	add_child(_visual_root)

	# Glowing liquid core
	var core_sphere := SphereMesh.new()
	core_sphere.radius = _radius * 0.34
	core_sphere.height = _radius * 0.68
	core_sphere.radial_segments = 16
	core_sphere.rings = 10
	var core_mat := StandardMaterial3D.new()
	core_mat.albedo_color = tint.lightened(0.25)
	core_mat.emission_enabled = true
	core_mat.emission = tint.lightened(0.15)
	core_mat.emission_energy_multiplier = 2.0
	core_mat.roughness = 0.2
	core_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_core_mesh = MeshInstance3D.new()
	_core_mesh.mesh = core_sphere
	_core_mesh.material_override = core_mat
	_visual_root.add_child(_core_mesh)

	# Translucent outer field indicating contact radius
	var aura_sphere := SphereMesh.new()
	aura_sphere.radius = _radius * 0.96
	aura_sphere.height = _radius * 1.92
	aura_sphere.radial_segments = 20
	aura_sphere.rings = 12
	var aura_mat := StandardMaterial3D.new()
	aura_mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.22)
	aura_mat.emission_enabled = true
	aura_mat.emission = tint
	aura_mat.emission_energy_multiplier = 0.75
	aura_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	aura_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	aura_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_aura_mesh = MeshInstance3D.new()
	_aura_mesh.mesh = aura_sphere
	_aura_mesh.material_override = aura_mat
	_visual_root.add_child(_aura_mesh)

	# Equatorial ring to make the hovering boundary clearly legible
	var ring_torus := TorusMesh.new()
	ring_torus.inner_radius = _radius * 0.88
	ring_torus.outer_radius = _radius * 0.98
	ring_torus.rings = 24
	ring_torus.ring_segments = 8
	var ring_mat := StandardMaterial3D.new()
	ring_mat.albedo_color = Color(tint.lightened(0.35).r, tint.lightened(0.35).g, tint.lightened(0.35).b, 0.65)
	ring_mat.emission_enabled = true
	ring_mat.emission = tint.lightened(0.25)
	ring_mat.emission_energy_multiplier = 1.4
	ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ring_mesh = MeshInstance3D.new()
	_ring_mesh.mesh = ring_torus
	_ring_mesh.material_override = ring_mat
	_visual_root.add_child(_ring_mesh)


func _update_visual(delta: float) -> void:
	if _visual_root == null or not is_instance_valid(_visual_root):
		return
	_pulse = maxf(0.0, _pulse - delta * 4.5)
	var bob_y := sin(_elapsed * 4.2) * 0.08
	_visual_root.position.y = bob_y
	if _ring_mesh != null:
		_ring_mesh.rotation.y += delta * 1.8
		_ring_mesh.rotation.x = sin(_elapsed * 2.1) * 0.18
	var pulse_scale := 1.0 + _pulse * 0.12
	if _expired:
		var fade_t := clampf(1.0 - (_elapsed - _lifetime) / VISUAL_TAIL, 0.0, 1.0)
		_visual_root.scale = Vector3.ONE * maxf(0.01, fade_t * pulse_scale)
	else:
		_visual_root.scale = Vector3.ONE * pulse_scale
