class_name AlchemicalForces
extends RefCounted

static var _wand_bolt_script: GDScript = null

static func _get_wand_bolt() -> GDScript:
	if _wand_bolt_script == null:
		_wand_bolt_script = load("res://scripts/world/wand_bolt.gd") as GDScript
	return _wand_bolt_script

static func _is_player(node: Node) -> bool:
	return node.is_in_group("player") or node.name == "Player"

static func _is_movable_target(node: Node, include_player: bool = true) -> bool:
	if node == null or not is_instance_valid(node) or not (node is Node3D):
		return false
	if not node.is_inside_tree():
		return false
	if node is Node3D and not (node as Node3D).visible:
		return false
	if _is_player(node):
		return include_player
	if node is PhysicalItem:
		var item := node as PhysicalItem
		if item.is_claimed or item.freeze:
			return false
		return true
	var hp_val: Variant = node.get("hp")
	if hp_val != null and float(hp_val) <= 0.0:
		return false
	if node is RigidBody3D and (node as RigidBody3D).freeze:
		return false
	return node is CharacterBody3D or node is RigidBody3D or node.has_method("apply_knockback")

static func _collect_movable_targets(tree: SceneTree, include_player: bool = true) -> Array[Node3D]:
	var out: Array[Node3D] = []
	if tree == null:
		return out
	var seen: Dictionary = {}
	var groups := ["enemies", "flying_enemies", "physical_items"]
	if include_player:
		groups.append("player")
	for group_name in groups:
		for n in tree.get_nodes_in_group(group_name):
			if n == null or seen.has(n):
				continue
			seen[n] = true
			if _is_movable_target(n, include_player):
				out.append(n as Node3D)
	if include_player:
		var root := tree.current_scene
		if root != null:
			var maybe_player := root.get_node_or_null("Player")
			if maybe_player != null and not seen.has(maybe_player) and _is_movable_target(maybe_player, true):
				seen[maybe_player] = true
				out.append(maybe_player as Node3D)
	return out

static func apply_gust_impulse(target: Node, direction: Vector3, strength: float, is_vial: bool = false) -> bool:
	if target == null or not is_instance_valid(target) or not is_finite(strength) or strength <= 0.0:
		return false
	var s := clampf(strength, 0.0, 2.0)
	var eff_s := s if s <= 1.0 else 1.0 + (s - 1.0) * 0.45
	var flat := Vector3(direction.x, 0.0, direction.z)
	if flat.length_squared() > 0.0001:
		flat = flat.normalized()
	else:
		flat = Vector3.FORWARD
	var horiz := minf((10.5 if is_vial else 9.0) * eff_s, 14.0)
	var up := minf((5.4 if is_vial else 4.6) * eff_s, 6.2)
	var impulse := flat * horiz + Vector3.UP * up
	if _is_player(target):
		impulse *= 0.55
	if target.has_method("apply_knockback"):
		target.apply_knockback(impulse)
		return true
	if target is RigidBody3D:
		var rb := target as RigidBody3D
		if rb.freeze:
			return false
		rb.sleeping = false
		rb.apply_central_impulse(impulse * maxf(rb.mass, 0.5))
		return true
	if target is CharacterBody3D:
		var cb := target as CharacterBody3D
		cb.velocity += impulse
		return true
	return false

# Only the normal component of a forced slide into solid scenery can cause damage.
# Remove that component on contact so holding against a wall cannot deal repeated hits.
static func resolve_wall_impact(body: CharacterBody3D, knockback: Vector3) -> Vector3:
	if knockback.length_squared() < 16.0:
		return knockback
	var strongest := 0.0
	for i in body.get_slide_collision_count():
		var collision := body.get_slide_collision(i)
		if not collision.get_collider() is StaticBody3D:
			continue
		var normal := collision.get_normal()
		if absf(normal.y) > 0.45:
			continue
		normal.y = 0.0
		normal = normal.normalized()
		var impact := -knockback.dot(normal)
		if impact > 0.0:
			strongest = maxf(strongest, impact)
			knockback = knockback.slide(normal)
	if strongest > 4.0:
		var points := minf(20.0, (strongest - 4.0) * 2.0)
		InteractionResolver.apply_damage_points(body, points, {"source": "撞击", "direct": true})
	return knockback


static func wand_dose_scale(raw_amount: float, reference_dose: float = 0.10, max_scale: float = 2.5) -> float:
	if not is_finite(raw_amount) or raw_amount <= 0.0001 or reference_dose <= 0.0001:
		return 0.0
	return clampf(raw_amount / reference_dose, 0.15, max_scale)

static func vial_dose_scale(raw_amount: float, reference_units: float = 1.5, max_scale: float = 2.0) -> float:
	if not is_finite(raw_amount) or raw_amount <= 0.0001 or reference_units <= 0.0001:
		return 0.0
	return clampf(raw_amount / reference_units, 0.15, max_scale)

static func apply_gust_burst(tree: SceneTree, center: Vector3, radius: float, strength: float, excluded: Node = null, is_vial: bool = true, fallback_dir: Vector3 = Vector3.FORWARD) -> int:
	if tree == null or not is_finite(radius) or radius <= 0.001 or not is_finite(strength) or strength <= 0.0:
		return 0
	var fb := Vector3(fallback_dir.x, 0.0, fallback_dir.z)
	fb = fb.normalized() if fb.length_squared() > 0.0001 else Vector3.FORWARD
	var affected := 0
	for target in _collect_movable_targets(tree, true):
		if target == excluded:
			continue
		var offset := target.global_position - center
		var dist := offset.length()
		if dist > radius:
			continue
		var falloff := clampf(1.0 - (dist / radius) * 0.65, 0.2, 1.0)
		var dir := Vector3(offset.x, 0.0, offset.z)
		if dir.length_squared() > 0.01:
			dir = dir.normalized()
		else:
			dir = fb
		if apply_gust_impulse(target, dir, strength * falloff, is_vial):
			affected += 1
	return affected

# A sustained field is not a hit. Sum the vectors before limiting the result, and
# consume it once per motion step. Never feed a previous drift back into steering.
class GravityMotion:
	var impulse := Vector3.ZERO
	var _current := Vector3.ZERO
	var last_frame := -1

	func add(dv: Vector3) -> void:
		var frame := Engine.get_physics_frames()
		# A source may run after its target. Carry that contribution across one
		# tick, but never bank forces while an actor is frozen or a replica.
		if frame != last_frame:
			impulse = _current if frame == last_frame + 1 else Vector3.ZERO
			_current = Vector3.ZERO
			last_frame = frame
		_current += dv
		impulse += dv

	func take() -> Vector3:
		var age := Engine.get_physics_frames() - last_frame
		var dv := impulse if age == 0 else (_current if age == 1 else Vector3.ZERO)
		impulse = Vector3.ZERO
		_current = Vector3.ZERO
		return dv

	func bend(direction: Vector3, speed: float) -> Vector3:
		var dv := take()
		var next := direction * speed + dv
		return next.normalized() if not dv.is_zero_approx() and not next.is_zero_approx() else direction

	func drift_velocity(drive: Vector3, dt: float) -> Vector3:
		var drift := take()
		drift.y = 0.0
		if drift.is_zero_approx():
			return Vector3.ZERO
		var speed := Vector2(drive.x, drive.z).length()
		# Even a slow walker retains at least 45% of its outward speed.
		var cap := minf(2.4, speed * 0.55) if speed > 0.001 else 2.4
		return (drift * (0.10 / dt)).limit_length(cap)

	func slide(body: CharacterBody3D) -> void:
		var drive := body.velocity
		var drift := drift_velocity(drive, body.get_physics_process_delta_time())
		if drift.is_zero_approx():
			body.move_and_slide()
			return
		body.velocity += drift
		body.move_and_slide()
		body.velocity.x = drive.x
		body.velocity.z = drive.z

	func attract_item(body: RigidBody3D, dt: float) -> void:
		var dv := take()
		dv.y = clampf(dv.y, -4.0 * dt, 4.0 * dt)
		var flat := Vector3(dv.x, 0.0, dv.z)
		if not flat.is_zero_approx():
			var toward := flat.normalized()
			var speed := body.linear_velocity.dot(toward)
			# Overcome static friction once per body (not once per stone). Keep
			# thrown momentum, but stop accelerating drops already moving inward.
			var desired := minf(4.5, flat.length() * 0.20 / dt)
			var gain := minf(maxf(0.0, desired - speed), flat.length() + 8.0 * dt)
			dv = toward * gain + Vector3.UP * dv.y
		body.apply_central_impulse(dv.limit_length(36.0 * dt) * body.mass)

static func emit_actor_gravity(actor: Node3D, strength: float, dt: float, radius := 4.8, height := 0.5) -> void:
	if strength > 0.01 and actor.is_inside_tree() and actor.is_visible_in_tree():
		pull_nearby(actor.get_tree(), actor.global_position + Vector3.UP * height, radius, 0.9 * strength, dt, actor, true, actor)

# Persistent fields query Jolt's broad phase instead of scanning every drop on
# the island for each ore. Ray-swept shots have no physics body of their own.
static func _field_bodies(source: Node3D, center: Vector3, radius: float, affect_player: bool) -> Array[Node3D]:
	var query := PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = radius
	query.shape = sphere
	query.transform = Transform3D(Basis.IDENTITY, center)
	query.collision_mask = 8 | 128 | (4 if affect_player else 0)
	var out: Array[Node3D] = []
	for hit in source.get_world_3d().direct_space_state.intersect_shape(query, 256):
		var body := hit.collider as Node3D
		# Rooted plants use CharacterBody3D for collision but have no locomotion.
		if body is CharacterBody3D and body.get("gravity_motion") == null:
			continue
		if body != source and not out.has(body) and _is_movable_target(body, affect_player):
			out.append(body)
	return out

static func pull_nearby(tree: SceneTree, center: Vector3, radius: float, strength: float, dt: float, exclude_node: Node = null, affect_player: bool = true, source: Node3D = null) -> int:
	if tree == null or not is_finite(radius) or radius <= 0.001 or not is_finite(strength) or strength <= 0.0 or not is_finite(dt) or dt <= 0.0:
		return 0
	var s := clampf(strength, 0.0, 4.0)
	var pulled := 0
	var targets := _field_bodies(source, center, radius, affect_player) if source != null else _collect_movable_targets(tree, affect_player)
	for shot: Node3D in tree.get_nodes_in_group("gravity_projectiles"):
		if source == null or source.get_world_3d() == shot.get_world_3d():
			targets.append(shot)
	for target in targets:
		if target == exclude_node or target == source or target.is_queued_for_deletion():
			continue
		# Suspended loot disables gravity until its hover fades. Skip the pull
		# before waking the body or accumulating any impulse for later.
		if target is RigidBody3D and target.gravity_scale == 0.0:
			continue
		var to_center := center - target.global_position
		var dist := to_center.length()
		if dist > radius or dist < 0.001:
			continue
		var falloff := clampf(1.0 - (dist / radius) * 0.55, 0.25, 1.0)
		var is_player := _is_player(target)
		var shot := target.is_in_group("gravity_projectiles")
		var pull_vec := Vector3(to_center.x, to_center.y if shot else 0.0, to_center.z)
		if target is RigidBody3D and absf(to_center.y) > 0.45:
			pull_vec.y = to_center.y * 0.25
		if pull_vec.length_squared() <= 0.0001:
			continue
		var pull_dir := pull_vec.normalized()
		var pull_accel := (14.0 if is_player else 22.0) * s * falloff
		var max_step := pull_vec.length() * 6.0
		var dv := pull_dir * minf(pull_accel * dt, max_step)
		var motion := target.get("gravity_motion") as GravityMotion
		if motion != null:
			if target is RigidBody3D:
				target.sleeping = false
			motion.add(dv)
			pulled += 1
		elif target is RigidBody3D:
			var rb := target as RigidBody3D
			if rb.freeze:
				continue
			rb.sleeping = false
			rb.apply_central_impulse(dv * maxf(rb.mass, 0.5))
			pulled += 1
		elif target.has_method("apply_knockback"):
			target.apply_knockback(dv)
			pulled += 1
		elif target is CharacterBody3D:
			var cb := target as CharacterBody3D
			cb.velocity += dv
			pulled += 1
	return pulled

static func spawn_gravity_well(parent: Node, at: Vector3, radius: float, strength: float, duration: float = 2.2) -> Node3D:
	if parent == null or not is_instance_valid(parent):
		return null
	var well := _GravityWell.new()
	var pull_cb := func(tree: SceneTree, center: Vector3, rad: float, str_val: float, dt: float) -> void:
		pull_nearby(tree, center, rad, str_val, dt, well, true, well)
	well.configure(maxf(radius, 0.5), clampf(strength, 0.1, 4.0), maxf(duration, 0.1), pull_cb)
	parent.add_child(well)
	well.global_position = at
	return well

const BASE_HOMING_RANGE := 10.0

static func homing_range(reach_mult: float = 1.0) -> float:
	if not is_finite(reach_mult):
		return BASE_HOMING_RANGE
	return clampf(BASE_HOMING_RANGE * maxf(0.25, reach_mult), 2.5, 32.0)

static func steer_homing_direction(tree: SceneTree, pos: Vector3, current_dir: Vector3, homing_strength: float, dt: float, caster: Node = null, max_range: float = BASE_HOMING_RANGE, excluded_targets: Dictionary = {}) -> Vector3:
	var dir := current_dir.normalized() if current_dir.length_squared() > 0.000001 else Vector3.FORWARD
	if tree == null or not is_finite(homing_strength) or homing_strength <= 0.0 or not is_finite(dt) or dt <= 0.0 or not is_finite(max_range) or max_range <= 0.05:
		return dir
	var wb := _get_wand_bolt()
	if wb == null:
		return dir
	var caster_co := caster as CollisionObject3D
	var best: Node3D = null
	var best_score := -INF
	for node in wb._collect_enemy_candidates(tree):
		if excluded_targets.has(node) or not wb._is_hittable_enemy(node, caster_co):
			continue
		var n3 := node as Node3D
		if n3 == null:
			continue
		var target_pos: Vector3 = wb.target_aim_center(n3)
		var offset := target_pos - pos
		var dist := offset.length()
		if dist < 0.05 or dist > max_range:
			continue
		var to_target := offset / dist
		var alignment := dir.dot(to_target)
		if alignment < -0.25:
			continue
		var score := alignment * 2.0 + (1.0 - dist / max_range) * 1.5
		if score > best_score:
			best_score = score
			best = n3
	if best == null:
		return dir
	var desired: Vector3 = (wb.target_aim_center(best) - pos).normalized()
	var angle := dir.angle_to(desired)
	if angle <= 0.0001:
		return desired
	# First-order angular steering system:
	# - Bandwidth (omega_n) and max turn rate (max_omega) scale directly with homing_strength.
	var s := clampf(homing_strength, 0.0, 1.5)
	var omega_n := 12.0 * s
	var max_omega := 9.0 * s
	var step_turn := minf(angle * (1.0 - exp(-omega_n * dt)), max_omega * dt)
	if angle <= step_turn or step_turn <= 0.000001:
		return desired if angle <= step_turn else dir
	var axis := dir.cross(desired)
	if axis.length_squared() > 0.000001:
		return dir.rotated(axis.normalized(), step_turn).normalized()
	return dir.lerp(desired, clampf(step_turn / PI, 0.0, 1.0)).normalized()


class _GravityWell extends Node3D:
	var _radius := 4.0
	var _strength := 1.0
	var _duration := 2.2
	var _elapsed := 0.0
	var _pull_cb: Callable = Callable()
	var _core: MeshInstance3D = null
	var _ring_outer: MeshInstance3D = null
	var _ring_inner: MeshInstance3D = null
	var _core_mat: StandardMaterial3D = null
	var _ring_mat: StandardMaterial3D = null

	func configure(radius: float, strength: float, duration: float, pull_cb: Callable) -> void:
		_radius = radius
		_strength = strength
		_duration = duration
		_pull_cb = pull_cb

	func _ready() -> void:
		_core_mat = StandardMaterial3D.new()
		_core_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_core_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_core_mat.albedo_color = Color(0.24, 0.08, 0.42, 0.58)
		_core_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

		var sphere := SphereMesh.new()
		sphere.radius = clampf(_radius * 0.14, 0.24, 0.65)
		sphere.height = sphere.radius * 2.0
		_core = MeshInstance3D.new()
		_core.mesh = sphere
		_core.material_override = _core_mat
		add_child(_core)

		_ring_mat = StandardMaterial3D.new()
		_ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_ring_mat.albedo_color = Color(0.56, 0.28, 0.86, 0.42)
		_ring_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

		var outer_torus := TorusMesh.new()
		outer_torus.outer_radius = clampf(_radius * 0.55, 0.6, 2.4)
		outer_torus.inner_radius = maxf(outer_torus.outer_radius - 0.08, 0.2)
		_ring_outer = MeshInstance3D.new()
		_ring_outer.mesh = outer_torus
		_ring_outer.material_override = _ring_mat
		_ring_outer.rotation_degrees = Vector3(14.0, 0.0, 8.0)
		add_child(_ring_outer)

		var inner_torus := TorusMesh.new()
		inner_torus.outer_radius = clampf(_radius * 0.32, 0.4, 1.4)
		inner_torus.inner_radius = maxf(inner_torus.outer_radius - 0.06, 0.14)
		_ring_inner = MeshInstance3D.new()
		_ring_inner.mesh = inner_torus
		_ring_inner.material_override = _ring_mat
		_ring_inner.rotation_degrees = Vector3(-28.0, 24.0, -16.0)
		add_child(_ring_inner)

	func _physics_process(delta: float) -> void:
		_elapsed += delta
		if _elapsed >= _duration:
			queue_free()
			return
		if _pull_cb.is_valid():
			_pull_cb.call(get_tree(), global_position, _radius, _strength, delta)
		var life_t := clampf(_elapsed / _duration, 0.0, 1.0)
		var fade := 1.0 - smoothstep(0.72, 1.0, life_t)
		var pulse := 1.0 + 0.12 * sin(_elapsed * 10.0)
		if _core != null:
			_core.scale = Vector3.ONE * pulse * lerpf(0.65, 1.0, fade)
		if _ring_outer != null:
			_ring_outer.rotate_y(delta * 3.2)
			_ring_outer.scale = Vector3.ONE * lerpf(0.35, 1.0, fade)
		if _ring_inner != null:
			_ring_inner.rotate_y(-delta * 5.0)
			_ring_inner.rotate_x(delta * 1.8)
			_ring_inner.scale = Vector3.ONE * lerpf(0.45, 1.0, fade)
		if _core_mat != null:
			_core_mat.albedo_color.a = 0.58 * fade
		if _ring_mat != null:
			_ring_mat.albedo_color.a = 0.42 * fade
