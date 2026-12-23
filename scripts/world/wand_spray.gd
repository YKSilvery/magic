class_name WandSpray
extends Node3D

const WAND_BOLT := preload("res://scripts/world/wand_bolt.gd")
const WAND_VFX := preload("res://scripts/world/wand_liquid_vfx.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")
const MIXTURE := preload("res://scripts/data/mixture.gd")
const _DeliveryCommon := preload("res://scripts/world/wand_delivery_common.gd")
const BASE_RANGE := 5.2
const MIN_RANGE := 2.5
const MAX_RANGE := 10.5
const BASE_HALF_ANGLE_DEG := 24.0
const MIN_HALF_ANGLE_DEG := 14.0
const MAX_HALF_ANGLE_DEG := 42.0
const SPRAY_DURATION := 1.4
const SPRAY_TICK_COUNT := 8
const SPRAY_TICK_INTERVAL := SPRAY_DURATION / float(SPRAY_TICK_COUNT)
const SPRAY_TICK_EFFECT_SCALE := 0.25
const VISUAL_TAIL := 0.28
const WALL_BLOCK_MASK := 1 | 2 | 16
const GROUND_Y_TOLERANCE := 1.4
const FLYING_Y_TOLERANCE := 2.4

var _caster: CollisionObject3D
var _follow_caster := true
var _angle_offset_rad := 0.0
var _lateral_offset := 0.0
var _dir := Vector3.FORWARD
var _range_len := BASE_RANGE
var _half_angle_deg := BASE_HALF_ANGLE_DEG
var _vfx: Dictionary = {}
var _tick_effects: Dictionary = {}
var _gust_per_tick := 0.0
var _gravity_strength := 0.0
var _ticks_remaining := 0
var _tick_accum := 0.0
var _elapsed := 0.0
var _expired := false
var _triggers: Dictionary = {}
var _hit_meta: Dictionary = {}
var _trigger_callback: Callable = Callable()
var _triggers_fired: Dictionary = {}
var _hv_wet_max_mult := 1.0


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
	var total := MIXTURE.total(sample)
	_vfx = WAND_VFX.analyze(sample, profile)

	var reach_mult := float(profile.reach_multiplier)
	var scale_mult := float(profile.visual_scale)
	_caster = caster
	_angle_offset_rad = deg_to_rad(float(stream_meta.get("angle_offset_deg", 0.0)))
	_lateral_offset = float(stream_meta.get("lateral_offset", 0.0))
	_follow_caster = false
	if is_instance_valid(_caster):
		if stream_meta.has("_trigger_depth"):
			_follow_caster = int(stream_meta.get("_trigger_depth", 0)) == 0
		else:
			var caster_origin := WAND_BOLT.cast_origin(_caster.global_position, false)
			_follow_caster = start.distance_to(caster_origin) <= maxf(2.0, absf(_lateral_offset) + 1.5)
	_range_len = clampf(BASE_RANGE * reach_mult, MIN_RANGE, MAX_RANGE)
	_half_angle_deg = clampf(BASE_HALF_ANGLE_DEG * scale_mult, MIN_HALF_ANGLE_DEG, MAX_HALF_ANGLE_DEG)
	_dir = direction.normalized() if direction.length_squared() > 0.000001 else Vector3.FORWARD

	global_position = start
	_elapsed = 0.0
	_tick_accum = 0.0
	_ticks_remaining = SPRAY_TICK_COUNT
	_expired = false

	_triggers = stream_meta.get("triggers", {}) if stream_meta.get("triggers") is Dictionary else {}
	_hit_meta = stream_meta
	var cb: Variant = stream_meta.get("_trigger_callback", Callable())
	_trigger_callback = cb if cb is Callable else Callable()
	_triggers_fired.clear()
	_hv_wet_max_mult = maxf(1.0, float(profile.get("hv_wet_max_mult", 1.0)))

	var spray_effects: Dictionary = InteractionResolver.actor_effects(profile.effects)
	_tick_effects = {}
	for channel in spray_effects:
		_tick_effects[channel] = float(spray_effects[channel]) * SPRAY_TICK_EFFECT_SCALE

	var gust_dose := ALCHEMICAL_FORCES.wand_dose_scale(float(profile.effects.get(InteractionResolver.GUST, 0.0)), 0.10, 2.5)
	_gust_per_tick = clampf(0.32 * gust_dose, 0.0, 0.85)
	_gravity_strength = ALCHEMICAL_FORCES.wand_dose_scale(float(profile.effects.get("gravity", 0.0)), 0.10, 2.5)

	# Fire tick 0 immediately for instant responsiveness.
	_execute_spray_tick(true)


func _physics_process(delta: float) -> void:
	if is_queued_for_deletion():
		return
	_elapsed += delta
	if not _expired:
		var live_caster: CollisionObject3D = _caster if is_instance_valid(_caster) else null
		if _follow_caster and live_caster != null and live_caster.is_inside_tree():
			var base_origin := WAND_BOLT.cast_origin(live_caster.global_position, false)
			if live_caster.has_method("get_wand_aim_direction"):
				var aim_dir: Variant = live_caster.call("get_wand_aim_direction")
				if aim_dir is Vector3 and (aim_dir as Vector3).length_squared() > 0.0001:
					var base_dir := (aim_dir as Vector3).normalized()
					_dir = base_dir.rotated(Vector3.UP, _angle_offset_rad).normalized() if absf(_angle_offset_rad) > 0.0001 else base_dir
			if absf(_lateral_offset) > 0.0001:
				var flat_fwd := Vector3(_dir.x, 0.0, _dir.z)
				flat_fwd = flat_fwd.normalized() if flat_fwd.length_squared() > 0.0001 else Vector3.FORWARD
				var right_vec := flat_fwd.cross(Vector3.UP).normalized()
				base_origin += right_vec * _lateral_offset
			global_position = base_origin

		if _gravity_strength > 0.01 and is_inside_tree():
			var cone_center := global_position + _dir * (_range_len * 0.5)
			ALCHEMICAL_FORCES.pull_nearby(get_tree(), cone_center, _range_len * 0.65, 1.25 * _gravity_strength, delta, live_caster, false, self)

		_tick_accum += delta
		while _tick_accum >= SPRAY_TICK_INTERVAL and _ticks_remaining > 0:
			_tick_accum -= SPRAY_TICK_INTERVAL
			_execute_spray_tick(false)

		if _elapsed >= SPRAY_DURATION and _ticks_remaining <= 0:
			_expired = true
			_fire_expire_trigger()

	if _elapsed >= SPRAY_DURATION + VISUAL_TAIL and _ticks_remaining <= 0:
		queue_free()


func _execute_spray_tick(is_first_tick: bool) -> void:
	if _ticks_remaining <= 0:
		return
	_ticks_remaining -= 1

	WAND_VFX.spawn_cone_particles(self, _dir, _range_len, _half_angle_deg, _vfx, 0.55, is_first_tick)

	if not is_inside_tree():
		return

	var origin := global_position
	var space := get_world_3d().direct_space_state if get_world_3d() != null else null
	var live_caster: CollisionObject3D = _caster if is_instance_valid(_caster) else null
	var exclude: Array[RID] = []
	if live_caster != null:
		exclude.append(live_caster.get_rid())

	var dir_xz := Vector2(_dir.x, _dir.z)
	var has_dir_xz := dir_xz.length_squared() > 0.0001
	if has_dir_xz:
		dir_xz = dir_xz.normalized()
	var half_angle_rad := deg_to_rad(_half_angle_deg)
	var tan_half := tan(half_angle_rad)

	for node in _collect_spray_candidates(space, origin, _range_len + 1.0, live_caster, exclude):
		var enemy := node as Node3D
		var center := WAND_BOLT.target_aim_center(enemy)
		var hit_r := WAND_BOLT.target_hit_radius(enemy)
		var offset := center - origin
		var xz := Vector2(offset.x, offset.z)
		var xz_dist := xz.length()
		if xz_dist > _range_len + hit_r:
			continue

		var base_y_tol := FLYING_Y_TOLERANCE if WAND_BOLT.is_flying_target(enemy) else GROUND_Y_TOLERANCE
		var y_tol := base_y_tol + hit_r + xz_dist * tan_half * 0.35
		if absf(offset.y) > y_tol:
			continue

		if has_dir_xz and xz_dist > maxf(0.25, hit_r):
			var cos_a := clampf(dir_xz.dot(xz / xz_dist), -1.0, 1.0)
			var angle := acos(cos_a)
			var angular_pad := atan2(hit_r, maxf(0.1, xz_dist))
			if angle > half_angle_rad + angular_pad:
				continue

		if space != null and _is_blocked_by_wall(space, origin, center, exclude, enemy):
			continue

		var spray_ctx := _DeliveryCommon.build_resolve_context("法杖雾化喷流", true, _hv_wet_max_mult, {"hit_from": origin})
		_DeliveryCommon.resolve_hit(_hit_meta, enemy, _tick_effects, spray_ctx)
		if _gust_per_tick > 0.001:
			ALCHEMICAL_FORCES.apply_gust_impulse(enemy, _dir, _gust_per_tick, false)
		_fire_trigger("on_hit", center, _dir, enemy, SPRAY_TICK_EFFECT_SCALE)


func _fire_expire_trigger() -> void:
	var origin := global_position
	var expire_pos := origin + _dir * _range_len
	if is_inside_tree() and get_world_3d() != null:
		var space := get_world_3d().direct_space_state
		var exclude: Array[RID] = []
		if is_instance_valid(_caster):
			exclude.append(_caster.get_rid())
		var end_query := PhysicsRayQueryParameters3D.create(origin, expire_pos, WALL_BLOCK_MASK, exclude)
		var end_hit := space.intersect_ray(end_query)
		if not end_hit.is_empty():
			expire_pos = end_hit.position
	_fire_trigger("on_expire", expire_pos, _dir, null)


static func _is_blocked_by_wall(
	space: PhysicsDirectSpaceState3D,
	from: Vector3,
	to: Vector3,
	exclude: Array[RID],
	target_node: Node3D = null
) -> bool:
	var ray_exclude: Array[RID] = exclude.duplicate()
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


func _collect_spray_candidates(
	space: PhysicsDirectSpaceState3D,
	origin: Vector3,
	radius: float,
	caster: CollisionObject3D,
	exclude: Array[RID]
) -> Array[Node]:
	var out: Array[Node] = []
	var seen: Dictionary = {}
	if space != null:
		var shape := SphereShape3D.new()
		shape.radius = radius
		var query := PhysicsShapeQueryParameters3D.new()
		query.shape = shape
		query.transform.origin = origin
		query.collision_mask = WAND_BOLT.HIT_MASK
		query.exclude = exclude
		for hit in space.intersect_shape(query, 128):
			var collider: Variant = hit.get("collider")
			if collider is Node and not seen.has(collider) and _is_hittable_target(collider as Node, caster):
				seen[collider] = true
				out.append(collider as Node)
	for node in WAND_BOLT._collect_enemy_candidates(get_tree()):
		if node != null and not seen.has(node) and _is_hittable_target(node, caster):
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
