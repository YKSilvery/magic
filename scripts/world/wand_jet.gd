extends Node3D

const WAND_BOLT := preload("res://scripts/world/wand_bolt.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")
const MIXTURE := preload("res://scripts/data/mixture.gd")
const _DeliveryCommon := preload("res://scripts/world/wand_delivery_common.gd")
const ENV_HIT_MASK := 1 | 2 | 4 | 16
const BASE_BEAM_RADIUS := 0.28
const BASE_BEAM_WIDTH := 0.14
const BASE_PUSHBACK := 3.2
const VISUAL_LIFETIME := 0.28
const HOMING_VIRTUAL_SPEED := 20.0
const HOMING_STEP_LEN := 0.45

var _caster: CollisionObject3D
var _effects: Dictionary = {}
var _triggers: Dictionary = {}
var _hit_meta: Dictionary = {}
var _trigger_callback: Callable = Callable()
var _triggers_fired: Dictionary = {}
var _hv_wet_max_mult := 1.0
var _remaining_life := VISUAL_LIFETIME
var last_beam_points := PackedVector3Array()


func launch(
	caster: CollisionObject3D,
	sample: Dictionary,
	start: Vector3,
	direction: Vector3,
	distance: float,
	ancient: bool,
	effect_context: Dictionary = {},
	stream_meta: Dictionary = {}
) -> void:
	_caster = caster
	var profile: Dictionary = WAND_BOLT.cast_profile(sample, ancient, effect_context, stream_meta)
	_effects = InteractionResolver.actor_effects(profile.effects)
	_triggers = stream_meta.get("triggers", {}) if stream_meta.get("triggers") is Dictionary else {}
	_hit_meta = stream_meta
	var cb: Variant = stream_meta.get("_trigger_callback", Callable())
	_trigger_callback = cb if cb is Callable else Callable()
	_triggers_fired.clear()
	_hv_wet_max_mult = maxf(1.0, float(profile.get("hv_wet_max_mult", 1.0)))
	_remaining_life = VISUAL_LIFETIME

	var dir := direction.normalized() if direction.length_squared() > 0.000001 else Vector3.FORWARD
	var scale := clampf(float(profile.get("visual_scale", 1.0)), 0.4, 2.5)
	var reach_mult := float(profile.get("reach_multiplier", 1.0))
	var jet_len := clampf(maxf(distance * 1.25, 11.0) * reach_mult, 5.0, 22.0)

	global_position = start
	var end_pos := start + dir * jet_len
	var final_dir := dir
	var hit_wall := false
	var hit_water := false

	var beam_radius := BASE_BEAM_RADIUS * scale
	var pierce_limit := 2 + int(profile.get("pierce_count", 0))
	var max_hits := 1 + pierce_limit
	var hits_done := 0
	var first_hit_enemy: Node3D = null
	var first_hit_pos := end_pos
	var stop_hit_actor: Node3D = null

	var push_strength := BASE_PUSHBACK * clampf(scale, 0.7, 1.5)
	var gust_strength := clampf(ALCHEMICAL_FORCES.wand_dose_scale(float(profile.effects.get(InteractionResolver.GUST, 0.0)), 0.10, 2.0) * 1.0, 0.0, 2.0)
	var gravity_strength := ALCHEMICAL_FORCES.wand_dose_scale(float(profile.effects.get("gravity", 0.0)), 0.10, 2.5)
	var homing_strength := _DeliveryCommon.extract_homing_strength(profile)
	var homing_range := ALCHEMICAL_FORCES.homing_range(reach_mult)

	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state if (is_inside_tree() and get_world_3d() != null) else null
	var base_wall_exclude: Array[RID] = []
	if caster != null and is_instance_valid(caster):
		base_wall_exclude.append(caster.get_rid())

	var beam_points := PackedVector3Array()
	if homing_strength > 0.01 and is_inside_tree():
		# Approximate the homing laser as an ultra-fast virtual bullet, trace its curved path, then render the polyline.
		var tree := get_tree()
		var cur_pos := start
		var cur_dir := dir
		var remaining := jet_len
		var hit_set: Dictionary = {}
		beam_points.append(start)
		while remaining > 0.02 and hits_done < max_hits:
			var step_len := minf(HOMING_STEP_LEN, remaining)
			var step_dt := step_len / HOMING_VIRTUAL_SPEED
			cur_dir = ALCHEMICAL_FORCES.steer_homing_direction(tree, cur_pos, cur_dir, homing_strength, step_dt, _caster, homing_range, hit_set)
			var next_pos := cur_pos + cur_dir * step_len
			if space != null:
				var wall_hit := _raycast_env_wall(space, cur_pos, next_pos, base_wall_exclude)
				if not wall_hit.is_empty():
					next_pos = wall_hit.position
					hit_wall = true
			var water_hit: Variant = _find_water_hit(cur_pos, next_pos)
			if water_hit != null:
				next_pos = water_hit
				hit_water = true
				hit_wall = false
			var seg_candidates := _collect_line_enemies(cur_pos, next_pos, beam_radius)
			var stopped_on_enemy := false
			for entry in seg_candidates:
				var enemy: Node3D = entry.enemy
				if hit_set.has(enemy):
					continue
				hit_set[enemy] = true
				var hit_pos: Vector3 = entry.hit_pos
				_apply_jet_hit(enemy, start, cur_dir, push_strength, gust_strength)
				if first_hit_enemy == null:
					first_hit_enemy = enemy
					first_hit_pos = hit_pos
				hits_done += 1
				if hits_done >= max_hits:
					next_pos = hit_pos
					stop_hit_actor = enemy
					stopped_on_enemy = true
					break
			beam_points.append(next_pos)
			cur_pos = next_pos
			remaining -= step_len
			if stopped_on_enemy or hit_wall or hit_water:
				break
		end_pos = cur_pos
		final_dir = cur_dir
	else:
		if space != null:
			var wall_hit := _raycast_env_wall(space, start, end_pos, base_wall_exclude)
			if not wall_hit.is_empty():
				end_pos = wall_hit.position
				hit_wall = true
		var water_hit: Variant = _find_water_hit(start, end_pos)
		if water_hit != null:
			end_pos = water_hit
			hit_water = true
			hit_wall = false
		var candidates := _collect_line_enemies(start, end_pos, beam_radius)
		for entry in candidates:
			var enemy: Node3D = entry.enemy
			var hit_pos: Vector3 = entry.hit_pos
			_apply_jet_hit(enemy, start, dir, push_strength, gust_strength)
			if first_hit_enemy == null:
				first_hit_enemy = enemy
				first_hit_pos = hit_pos
			hits_done += 1
			if hits_done >= max_hits:
				end_pos = hit_pos
				stop_hit_actor = enemy
				break
		beam_points = PackedVector3Array([start, end_pos])

	last_beam_points = beam_points

	if gravity_strength > 0.01 and is_inside_tree():
		var tree := get_tree()
		var pull_rad := maxf(3.2 * scale, 2.8)
		var mid_pos := beam_points[beam_points.size() / 2] if beam_points.size() >= 3 else start.lerp(end_pos, 0.5)
		ALCHEMICAL_FORCES.pull_nearby(tree, mid_pos, pull_rad, 1.45 * gravity_strength, 0.22, _caster, false)
		ALCHEMICAL_FORCES.pull_nearby(tree, end_pos, pull_rad * 1.15, 1.95 * gravity_strength, 0.25, _caster, false)

	var vfx_script: Variant = load("res://scripts/world/wand_liquid_vfx.gd")
	var vfx: Dictionary = _analyze_vfx(vfx_script, sample, profile)
	if vfx_script != null:
		if beam_points.size() > 2:
			vfx_script.spawn_curved_beam_vfx(self, beam_points, BASE_BEAM_WIDTH * scale, vfx)
		else:
			vfx_script.spawn_beam_vfx(self, start, end_pos, BASE_BEAM_WIDTH * scale, vfx)
		vfx_script.spawn_impact_burst(self, end_pos, 0.85 * scale, vfx, _effects, stop_hit_actor)

	if hit_water and stop_hit_actor == null and is_inside_tree():
		var tree := get_tree()
		tree.call_group("pond_wake", "add_splash", end_pos, 0.85)
		if bool(vfx.get("fire", false)):
			tree.call_group("world_particles", "water_quench_smoke", end_pos, 1.1)

	if first_hit_enemy != null:
		_fire_trigger("on_hit", first_hit_pos, final_dir, first_hit_enemy)
	elif hit_wall or hit_water:
		_fire_trigger("on_hit", end_pos, final_dir, null)
	_fire_trigger("on_expire", end_pos, final_dir, null)


func _raycast_env_wall(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3, base_exclude: Array[RID]) -> Dictionary:
	var wall_exclude: Array[RID] = base_exclude.duplicate()
	for _step in range(16):
		var query := PhysicsRayQueryParameters3D.create(from, to, ENV_HIT_MASK, wall_exclude)
		var env_hit := space.intersect_ray(query)
		if env_hit.is_empty():
			return {}
		var collider: Object = env_hit.collider
		if collider != null and collider.has_method("apply_interaction") and collider is CollisionObject3D:
			wall_exclude.append((collider as CollisionObject3D).get_rid())
			continue
		return env_hit
	return {}


func _apply_jet_hit(enemy: Node3D, start: Vector3, hit_dir: Vector3, push_strength: float, gust_strength: float) -> void:
	var jet_ctx := _DeliveryCommon.build_resolve_context("法杖高压射流", true, _hv_wet_max_mult, {"hit_from": start})
	_DeliveryCommon.resolve_hit(_hit_meta, enemy, _effects, jet_ctx)
	if gust_strength > 0.01:
		ALCHEMICAL_FORCES.apply_gust_impulse(enemy, hit_dir, gust_strength, false)
	var flat_dir := Vector3(hit_dir.x, 0.0, hit_dir.z)
	if enemy is CharacterBody3D and flat_dir.length_squared() > 0.0001:
		var push_dir := flat_dir.normalized()
		if enemy.has_method("apply_knockback"):
			enemy.apply_knockback(push_dir * push_strength)
		else:
			(enemy as CharacterBody3D).velocity += push_dir * push_strength


func _process(delta: float) -> void:
	if is_queued_for_deletion():
		return
	_remaining_life -= delta
	if _remaining_life <= 0.0:
		queue_free()


func _collect_line_enemies(seg_start: Vector3, seg_end: Vector3, beam_radius: float) -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	if not is_inside_tree():
		return results
	var seg_vec := seg_end - seg_start
	var seg_len_sq := seg_vec.length_squared()
	var seg_xz_len_sq := seg_vec.x * seg_vec.x + seg_vec.z * seg_vec.z
	for node in _collect_segment_candidates(seg_start, seg_end, beam_radius):
		var enemy := node as Node3D
		var center: Vector3 = WAND_BOLT.target_aim_center(enemy)
		var base_r: float = WAND_BOLT.target_hit_radius(enemy)
		if WAND_BOLT.is_flying_target(enemy):
			var t := 0.0
			if seg_xz_len_sq > 0.000001:
				t = clampf(((center.x - seg_start.x) * seg_vec.x + (center.z - seg_start.z) * seg_vec.z) / seg_xz_len_sq, 0.0, 1.0)
			var closest := seg_start.lerp(seg_end, t)
			var dx := closest.x - center.x
			var dz := closest.z - center.z
			var max_r_xz := base_r + beam_radius + WAND_BOLT.FLYING_HIT_PAD_XZ
			var max_half_y := base_r + beam_radius + WAND_BOLT.FLYING_HIT_PAD_Y
			if dx * dx + dz * dz <= max_r_xz * max_r_xz and absf(closest.y - center.y) <= max_half_y:
				results.append({
					"enemy": enemy,
					"t": t,
					"hit_pos": Vector3(closest.x, lerpf(closest.y, center.y, 0.75), closest.z),
				})
		else:
			var t := 0.0
			if seg_len_sq > 0.000001:
				t = clampf((center - seg_start).dot(seg_vec) / seg_len_sq, 0.0, 1.0)
			var closest := seg_start.lerp(seg_end, t)
			var max_r := base_r + beam_radius
			if closest.distance_squared_to(center) <= max_r * max_r:
				results.append({
					"enemy": enemy,
					"t": t,
					"hit_pos": closest,
				})
	results.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.t) < float(b.t))
	return results


func _collect_segment_candidates(seg_start: Vector3, seg_end: Vector3, beam_radius: float) -> Array[Node]:
	var out: Array[Node] = []
	var seen: Dictionary = {}
	var space := get_world_3d().direct_space_state if get_world_3d() != null else null
	if space != null:
		var midpoint := (seg_start + seg_end) * 0.5
		var half_len := seg_start.distance_to(seg_end) * 0.5
		var shape := SphereShape3D.new()
		shape.radius = half_len + beam_radius + 1.0
		var query := PhysicsShapeQueryParameters3D.new()
		query.shape = shape
		query.transform.origin = midpoint
		query.collision_mask = WAND_BOLT.HIT_MASK
		if _caster != null and is_instance_valid(_caster):
			query.exclude = [_caster.get_rid()]
		for hit in space.intersect_shape(query, 128):
			var collider: Variant = hit.get("collider")
			if collider is Node and not seen.has(collider) and _is_hittable_target(collider as Node, _caster):
				seen[collider] = true
				out.append(collider as Node)
	for node in WAND_BOLT._collect_enemy_candidates(get_tree()):
		if node != null and not seen.has(node) and _is_hittable_target(node, _caster):
			seen[node] = true
			out.append(node)
	return out


static func _is_hittable_target(node: Node, caster: CollisionObject3D) -> bool:
	if node == null or not is_instance_valid(node) or node == caster:
		return false
	if not (node is CollisionObject3D):
		return false
	var co := node as CollisionObject3D
	if not co.visible or not co.is_inside_tree():
		return false
	if (co.collision_layer & WAND_BOLT.HIT_MASK) == 0:
		return false
	if not co.has_method("apply_interaction"):
		return false
	var hp_val: Variant = co.get("hp")
	if hp_val != null and float(hp_val) <= 0.0:
		return false
	return true


func _find_water_hit(from: Vector3, to: Vector3) -> Variant:
	if not is_inside_tree():
		return null
	var world := get_tree().get_first_node_in_group("world_controller")
	if world == null or not world.has_method("get_water_depth_at"):
		return null
	if from.y > WorldController.WATER_LEVEL and to.y <= WorldController.WATER_LEVEL:
		var denom := from.y - to.y
		var t := (from.y - WorldController.WATER_LEVEL) / denom if denom > 0.00001 else 1.0
		var surface := from.lerp(to, clampf(t, 0.0, 1.0))
		surface.y = WorldController.WATER_LEVEL
		if float(world.get_water_depth_at(surface)) > 0.0:
			return surface
	return null


func _analyze_vfx(vfx_script: Variant, sample: Dictionary, profile: Dictionary) -> Dictionary:
	if vfx_script != null:
		return vfx_script.analyze(sample, profile)
	return {
		"tint": Color("#5ad8f5"),
		"fire": bool(profile.get("fire", false)),
		"explosive": bool(profile.get("explosive", false)),
		"wet": bool(profile.get("wet", false)),
		"frost": false,
		"adhesion": false,
		"heal": false,
		"tag": "default",
	}


func _fire_trigger(mode: String, pos: Vector3, dir: Vector3, hit_actor: Object) -> void:
	if not _trigger_callback.is_valid() or not _DeliveryCommon.has_triggers_for(_triggers, mode):
		return
	var specs: Array = _triggers.get(mode, [])
	var adapter := func(m: String, p: Vector3, d: Vector3, actor: Node, _ratio: float) -> void:
		_trigger_callback.call(m, specs, p, d, actor)
	_DeliveryCommon.fire_trigger(mode, pos, dir, hit_actor as Node, _triggers, _triggers_fired, adapter, 1.0, false)
