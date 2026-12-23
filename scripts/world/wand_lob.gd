class_name WandLob
extends Node3D

const WAND_BOLT := preload("res://scripts/world/wand_bolt.gd")
const WAND_VFX := preload("res://scripts/world/wand_liquid_vfx.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")
const MIXTURE := preload("res://scripts/data/mixture.gd")
const _DeliveryCommon := preload("res://scripts/world/wand_delivery_common.gd")
const HIT_MASK := WAND_BOLT.HIT_MASK
const CORE_RADIUS := 0.20
const BASE_HORIZ_SPEED := 11.5
const INITIAL_UP_SPEED := 5.8
const BASE_GRAVITY := GameConfig.GRAVITY * 2.2
const BASE_MAX_RANGE := 9.5
const MIN_MAX_RANGE := 4.5
const MAX_MAX_RANGE := 16.5
const MIN_FLIGHT_TIME := 0.28
const MAX_FLIGHT_TIME_AIM := 0.92
const SPLASH_RADIUS_BASE := 1.65
const SPLASH_EFFECT_SCALE := 0.75
const MAX_FLIGHT_TIME := 4.0
const MIN_FALL_Y := -20.0
const DRIP_SPACING := 0.40
const LOB_HIT_RADIUS_MIN := 0.26
const FLYING_HIT_PAD_XZ := 0.35
const FLYING_HIT_PAD_Y := 0.95

var _caster: CollisionObject3D
var _effects: Dictionary = {}
var _vfx: Dictionary = {}
var _velocity := Vector3.ZERO
var _last_dir := Vector3.FORWARD
var _gravity_mult := 1.0
var _visual_scale := 1.0
var _wet := false
var _fire := false
var _explosive := false
var _to_next_drip := DRIP_SPACING * 0.5
var _flight_time := 0.0
var _homing_strength := 0.0
var _homing_range := ALCHEMICAL_FORCES.BASE_HOMING_RANGE
var _gravity_strength := 0.0
var gravity_motion := AlchemicalForces.GravityMotion.new()
var _gust_strength := 0.0
var _hit_targets: Dictionary = {}
var _free_pierce_actor: Object = null
var _triggers: Dictionary = {}
var _hit_meta: Dictionary = {}
var _trigger_callback: Callable = Callable()
var _triggers_fired: Dictionary = {}
var _drip_interval_s := 0.0
var _drip_timer := 0.0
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
	add_to_group("gravity_projectiles")
	_vfx = WAND_VFX.analyze(sample, profile)
	_caster = caster
	_effects = InteractionResolver.actor_effects(profile.effects)
	_homing_strength = _DeliveryCommon.extract_homing_strength(profile)
	_homing_range = ALCHEMICAL_FORCES.homing_range(float(profile.reach_multiplier))
	_gravity_strength = ALCHEMICAL_FORCES.wand_dose_scale(float(profile.effects.get("gravity", 0.0)), 0.10, 2.5)
	_gust_strength = clampf(ALCHEMICAL_FORCES.wand_dose_scale(float(profile.effects.get(InteractionResolver.GUST, 0.0)), 0.10, 2.0) * 1.0, 0.0, 2.0)
	_gravity_mult = maxf(0.0, float(profile.gravity_multiplier))
	_visual_scale = maxf(0.3, float(profile.visual_scale))
	_wet = bool(_vfx.get("wet", false))
	_fire = bool(_vfx.get("fire", false))
	_explosive = bool(_vfx.get("explosive", false))
	_flight_time = 0.0
	_to_next_drip = DRIP_SPACING * 0.5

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
	_hit_targets.clear()
	var free_actor: Variant = stream_meta.get("_trigger_hit_actor", null)
	_free_pierce_actor = free_actor if (free_actor is Object and is_instance_valid(free_actor)) else null

	var dir := direction.normalized() if direction.length_squared() > 0.000001 else Vector3.FORWARD
	var flat_dir := Vector3(dir.x, 0.0, dir.z)
	if flat_dir.length_squared() <= 0.000001:
		flat_dir = Vector3.FORWARD
	else:
		flat_dir = flat_dir.normalized()

	var speed_mult := maxf(0.2, float(profile.speed_multiplier))
	var g := maxf(1.0, BASE_GRAVITY * maxf(0.15, _gravity_mult))
	var max_range := clampf(
		BASE_MAX_RANGE * float(profile.reach_multiplier) * (1.12 if ancient else 1.0),
		MIN_MAX_RANGE,
		MAX_MAX_RANGE
	)
	if stream_meta.has("_aim_point") and stream_meta["_aim_point"] is Vector3:
		var aim_pt: Vector3 = stream_meta["_aim_point"]
		var delta_xz := Vector3(aim_pt.x - start.x, 0.0, aim_pt.z - start.z)
		var horiz_dist := delta_xz.length()
		var target := aim_pt
		if horiz_dist > max_range:
			var xz_dir := delta_xz / horiz_dist
			target = Vector3(start.x + xz_dir.x * max_range, aim_pt.y, start.z + xz_dir.z * max_range)
			horiz_dist = max_range
		elif horiz_dist < 0.6:
			target = Vector3(start.x + flat_dir.x * 0.6, aim_pt.y, start.z + flat_dir.z * 0.6)
			horiz_dist = 0.6
		var dy := target.y - start.y
		var base_flight_time := clampf(0.32 + horiz_dist * 0.052, maxf(MIN_FLIGHT_TIME, 0.32), MAX_FLIGHT_TIME_AIM)
		var flight_time := clampf(base_flight_time / speed_mult, 0.14, 2.2)
		if dy > 0.0:
			var min_climb_time := sqrt(dy * 2.0 / g) + 0.16 / speed_mult
			flight_time = maxf(flight_time, min_climb_time)
		var vx := (target.x - start.x) / flight_time
		var vz := (target.z - start.z) / flight_time
		var vy := (dy + 0.5 * g * flight_time * flight_time) / flight_time
		_velocity = Vector3(vx, vy, vz)
	else:
		var horiz_speed := BASE_HORIZ_SPEED * speed_mult * (1.10 if ancient else 1.0)
		var base_vy := INITIAL_UP_SPEED + clampf(dir.y, -0.35, 0.55) * 4.0
		var vy := clampf(base_vy / speed_mult, 2.0, 14.0)
		_velocity = flat_dir * horiz_speed + Vector3.UP * vy
	_last_dir = _velocity.normalized() if _velocity.length_squared() > 0.000001 else flat_dir

	global_position = start
	_orient_along(_last_dir)

	var tint: Color = _vfx.get("tint", Color("#74c7ff"))
	var core := MeshInstance3D.new()
	core.mesh = WAND_BOLT._glow_mesh(CORE_RADIUS * _visual_scale, tint)
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(core)

	var halo := MeshInstance3D.new()
	var halo_color := Color(tint.r, tint.g, tint.b, 0.30)
	halo.mesh = WAND_BOLT._glow_mesh(CORE_RADIUS * _visual_scale * 1.45, halo_color, true)
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(halo)

	WAND_VFX.attach_trail_particles(self, _vfx, _visual_scale)


func _orient_along(dir: Vector3) -> void:
	if dir.length_squared() <= 0.000001:
		return
	var forward := dir.normalized()
	var up := Vector3.UP if absf(forward.dot(Vector3.UP)) < 0.98 else Vector3.FORWARD
	basis = Basis.looking_at(forward, up)


func _physics_process(delta: float) -> void:
	if is_queued_for_deletion() or not is_inside_tree() or get_world_3d() == null:
		return
	var live_caster: CollisionObject3D = _caster if is_instance_valid(_caster) else null
	_flight_time += delta
	if _homing_strength > 0.01:
		var horiz := Vector3(_velocity.x, 0.0, _velocity.z)
		var horiz_speed := horiz.length()
		if horiz_speed > 0.05:
			var steered := ALCHEMICAL_FORCES.steer_homing_direction(get_tree(), global_position, horiz / horiz_speed, _homing_strength, delta, live_caster, _homing_range, _hit_targets)
			var steered_xz := Vector3(steered.x, 0.0, steered.z)
			if steered_xz.length_squared() > 0.0001:
				steered_xz = steered_xz.normalized() * horiz_speed
				_velocity.x = steered_xz.x
				_velocity.z = steered_xz.z
	if _gravity_strength > 0.01:
		ALCHEMICAL_FORCES.pull_nearby(get_tree(), global_position, 3.6 * _visual_scale, 1.2 * _gravity_strength, delta, live_caster, true, self)
	_velocity += gravity_motion.take()
	_velocity.y -= BASE_GRAVITY * _gravity_mult * delta

	var start_pos := global_position
	var travel := _velocity * delta
	var step := travel.length()
	var move_dir := travel / step if step > 0.00001 else _last_dir
	_last_dir = move_dir
	var end_pos := start_pos + travel
	_orient_along(move_dir)

	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(start_pos, end_pos, HIT_MASK)
	query.hit_from_inside = true
	var exclude: Array[RID] = []
	if is_instance_valid(_caster):
		exclude.append(_caster.get_rid())
	for hit_obj in _hit_targets:
		if is_instance_valid(hit_obj) and hit_obj is CollisionObject3D:
			exclude.append((hit_obj as CollisionObject3D).get_rid())
	query.exclude = exclude
	var hit := space.intersect_ray(query)
	var seg_end: Vector3 = hit.position if not hit.is_empty() else end_pos

	var prox_hit := _find_prox_enemy_hit(start_pos, seg_end)
	var use_prox := not prox_hit.is_empty()
	var effective_end: Vector3 = prox_hit.seg_point if use_prox else seg_end

	var water_hit: Variant = _find_water_hit(start_pos, effective_end)
	if water_hit != null:
		var surface: Vector3 = water_hit
		_emit_wet_drips(start_pos, surface, move_dir)
		_water_impact(surface)
		return

	if use_prox:
		var prox_target: Object = prox_hit.collider
		if _free_pierce_actor != null and prox_target == _free_pierce_actor:
			if not _hit_targets.has(prox_target):
				_hit_targets[prox_target] = true
				var prox_ctx := _DeliveryCommon.build_resolve_context("法杖抛投液球", true, _hv_wet_max_mult, {"hit_from": start_pos})
				_DeliveryCommon.resolve_hit(_hit_meta, prox_target, _effects, prox_ctx)
				if _gust_strength > 0.01 and prox_target is Node:
					ALCHEMICAL_FORCES.apply_gust_impulse(prox_target as Node, move_dir, _gust_strength, false)
		else:
			var hit_pos: Vector3 = prox_hit.position
			_emit_wet_drips(start_pos, hit_pos, move_dir)
			_impact(hit_pos, prox_target)
			return
	elif not hit.is_empty():
		var hit_pos: Vector3 = hit.position
		var hit_actor: Object = hit.collider if (hit.collider != null and hit.collider.has_method("apply_interaction")) else null
		if _free_pierce_actor != null and hit_actor == _free_pierce_actor:
			if not _hit_targets.has(hit_actor):
				_hit_targets[hit_actor] = true
				var hit_ctx := _DeliveryCommon.build_resolve_context("法杖抛投液球", true, _hv_wet_max_mult, {"hit_from": start_pos})
				_DeliveryCommon.resolve_hit(_hit_meta, hit_actor, _effects, hit_ctx)
				if _gust_strength > 0.01 and hit_actor is Node:
					ALCHEMICAL_FORCES.apply_gust_impulse(hit_actor as Node, move_dir, _gust_strength, false)
		else:
			_emit_wet_drips(start_pos, hit_pos, move_dir)
			_impact(hit_pos, hit_actor)
			return

	_emit_wet_drips(start_pos, end_pos, move_dir)
	global_position = end_pos

	if _flight_time >= MAX_FLIGHT_TIME or global_position.y < MIN_FALL_Y:
		_fire_trigger("on_expire", global_position, _last_dir, null)
		queue_free()
		return

	if _drip_interval_s > 0.001 and _trigger_callback.is_valid() and _DeliveryCommon.has_triggers_for(_triggers, "on_drip"):
		var drip_specs: Array = _triggers.get("on_drip", [])
		var drip_cb := func(mode: String, origin: Vector3, dir: Vector3, actor: Node, _ratio: float) -> void:
			_trigger_callback.call(mode, drip_specs, origin, dir, actor)
		_drip_timer = _DeliveryCommon.tick_drip(_drip_timer, delta, _drip_interval_s, _triggers, drip_cb, global_position, Vector3.DOWN)


func _find_prox_enemy_hit(seg_start: Vector3, seg_end: Vector3) -> Dictionary:
	if not is_inside_tree():
		return {}
	var seg_vec := seg_end - seg_start
	var seg_len_sq := seg_vec.length_squared()
	var seg_xz_len_sq := seg_vec.x * seg_vec.x + seg_vec.z * seg_vec.z
	var orb_r := maxf(CORE_RADIUS * _visual_scale, LOB_HIT_RADIUS_MIN)
	var best_t := INF
	var best_hit: Dictionary = {}
	var live_caster: CollisionObject3D = _caster if is_instance_valid(_caster) else null
	for node in WAND_BOLT._collect_enemy_candidates(get_tree()):
		if _hit_targets.has(node) or not WAND_BOLT._is_hittable_enemy(node, live_caster):
			continue
		var enemy := node as Node3D
		var center := WAND_BOLT.target_aim_center(enemy)
		var base_r := WAND_BOLT.target_hit_radius(enemy)
		if WAND_BOLT.is_flying_target(enemy):
			var t := 0.0
			if seg_xz_len_sq > 0.000001:
				t = clampf(((center.x - seg_start.x) * seg_vec.x + (center.z - seg_start.z) * seg_vec.z) / seg_xz_len_sq, 0.0, 1.0)
			var closest := seg_start.lerp(seg_end, t)
			var dx := closest.x - center.x
			var dz := closest.z - center.z
			var max_r_xz := base_r + orb_r + FLYING_HIT_PAD_XZ
			var max_half_y := base_r + orb_r + FLYING_HIT_PAD_Y
			if dx * dx + dz * dz <= max_r_xz * max_r_xz and absf(closest.y - center.y) <= max_half_y:
				if t < best_t:
					best_t = t
					best_hit = {
						"collider": enemy,
						"seg_point": closest,
						"position": Vector3(closest.x, lerpf(closest.y, center.y, 0.75), closest.z),
					}
		else:
			var t := 0.0
			if seg_len_sq > 0.000001:
				t = clampf((center - seg_start).dot(seg_vec) / seg_len_sq, 0.0, 1.0)
			var closest := seg_start.lerp(seg_end, t)
			var max_r := base_r + orb_r
			if closest.distance_squared_to(center) <= max_r * max_r:
				if t < best_t:
					best_t = t
					best_hit = {
						"collider": enemy,
						"seg_point": closest,
						"position": closest,
					}
	return best_hit


func _emit_wet_drips(start_pos: Vector3, final_pos: Vector3, move_dir: Vector3) -> void:
	if not _wet or not is_inside_tree():
		return
	var travelled := start_pos.distance_to(final_pos)
	while _to_next_drip <= travelled:
		get_tree().call_group("world_particles", "wet_drip", start_pos + move_dir * _to_next_drip, 0.095)
		_to_next_drip += DRIP_SPACING
	_to_next_drip -= travelled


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
	elif to.y <= WorldController.WATER_LEVEL:
		var surface := Vector3(to.x, WorldController.WATER_LEVEL, to.z)
		if float(world.get_water_depth_at(surface)) > 0.0:
			return surface
	return null


func _water_impact(surface: Vector3) -> void:
	global_position = surface
	var splash_radius := SPLASH_RADIUS_BASE * clampf(_visual_scale, 0.75, 1.6)
	var splash_effects := _scaled_effects(_effects, SPLASH_EFFECT_SCALE)
	if is_inside_tree():
		var tree := get_tree()
		var wake_strength := 1.15 if _explosive else 0.90
		tree.call_group("pond_wake", "add_splash", surface, wake_strength)
		var has_fire := _fire or float(_effects.get("burning", 0.0)) > 0.001
		if has_fire:
			tree.call_group("world_particles", "water_quench_smoke", surface, 1.35 if _explosive else 1.05)
		if not (has_fire or _explosive):
			_resolve_splash_enemies(surface, splash_radius, splash_effects, null)
			WAND_VFX.spawn_impact_burst(self, surface + Vector3.UP * 0.05, splash_radius, _vfx, splash_effects, null)
		else:
			WAND_VFX.spawn_impact_burst(self, surface + Vector3.UP * 0.05, splash_radius, _vfx, splash_effects, null)
		var live_caster: CollisionObject3D = _caster if is_instance_valid(_caster) else null
		if _gust_strength > 0.01:
			ALCHEMICAL_FORCES.apply_gust_burst(tree, surface, splash_radius * 1.25, _gust_strength, live_caster, false, _last_dir)
		if _gravity_strength > 0.01:
			ALCHEMICAL_FORCES.pull_nearby(tree, surface, splash_radius * 1.6, 2.0 * _gravity_strength, 0.25, live_caster, false)
	_fire_trigger("on_hit", surface, _last_dir, null)
	queue_free()


func _impact(hit_pos: Vector3, hit_actor: Object = null) -> void:
	global_position = hit_pos
	var splash_radius := SPLASH_RADIUS_BASE * clampf(_visual_scale, 0.75, 1.6)
	var splash_effects := _scaled_effects(_effects, SPLASH_EFFECT_SCALE)

	if hit_actor != null and is_instance_valid(hit_actor) and hit_actor.has_method("apply_interaction"):
		var direct_ctx := _DeliveryCommon.build_resolve_context("法杖抛投弹", true, _hv_wet_max_mult, {"hit_from": hit_pos})
		_DeliveryCommon.resolve_hit(_hit_meta, hit_actor, _effects, direct_ctx)

	if is_inside_tree():
		var has_fire := _fire or float(_effects.get("burning", 0.0)) > 0.001
		if has_fire or _explosive:
			# COMBUSTION.burst inside spawn_impact_burst resolves area targets (excluding hit_actor)
			# and applies explosion knockback + camera shake + network sync.
			WAND_VFX.spawn_impact_burst(self, hit_pos, splash_radius, _vfx, splash_effects, hit_actor as Node3D)
		else:
			_resolve_splash_enemies(hit_pos, splash_radius, splash_effects, hit_actor)
			WAND_VFX.spawn_impact_burst(self, hit_pos, splash_radius, _vfx, splash_effects, hit_actor as Node3D)
		var live_caster: CollisionObject3D = _caster if is_instance_valid(_caster) else null
		if _gust_strength > 0.01:
			ALCHEMICAL_FORCES.apply_gust_burst(get_tree(), hit_pos, splash_radius * 1.25, _gust_strength, live_caster, false, _last_dir)
		if _gravity_strength > 0.01:
			ALCHEMICAL_FORCES.pull_nearby(get_tree(), hit_pos, splash_radius * 1.6, 2.0 * _gravity_strength, 0.25, live_caster, false)

	_fire_trigger("on_hit", hit_pos, _last_dir, hit_actor)
	queue_free()


func _resolve_splash_enemies(center: Vector3, radius: float, splash_effects: Dictionary, excluded: Object) -> void:
	if not is_inside_tree():
		return
	var live_caster: CollisionObject3D = _caster if is_instance_valid(_caster) else null
	var resolved: Dictionary = {}
	var splash_ctx := _DeliveryCommon.build_resolve_context("法杖抛投弹", false, _hv_wet_max_mult, {"hit_from": center})
	var world_3d := get_world_3d()
	if world_3d != null:
		var space := world_3d.direct_space_state
		if space != null:
			var sphere := SphereShape3D.new()
			sphere.radius = radius
			var query := PhysicsShapeQueryParameters3D.new()
			query.shape = sphere
			query.transform = Transform3D(Basis.IDENTITY, center)
			query.collision_mask = HIT_MASK
			if live_caster != null:
				query.exclude = [live_caster.get_rid()]
			for hit in space.intersect_shape(query, 32):
				var collider: Object = hit.get("collider")
				if collider == null or not is_instance_valid(collider) or collider == excluded or collider == live_caster:
					continue
				if resolved.has(collider) or not collider.has_method("apply_interaction"):
					continue
				resolved[collider] = true
				_DeliveryCommon.resolve_hit(_hit_meta, collider, splash_effects, splash_ctx)
	for node in WAND_BOLT._collect_enemy_candidates(get_tree()):
		if node == excluded or resolved.has(node) or not WAND_BOLT._is_hittable_enemy(node, live_caster):
			continue
		var enemy := node as Node3D
		var aim_center := WAND_BOLT.target_aim_center(enemy)
		var enemy_r := WAND_BOLT.target_hit_radius(enemy)
		var max_r := radius + enemy_r
		if WAND_BOLT.is_flying_target(enemy):
			var dx := aim_center.x - center.x
			var dz := aim_center.z - center.z
			if dx * dx + dz * dz <= max_r * max_r and absf(aim_center.y - center.y) <= max_r + FLYING_HIT_PAD_Y:
				resolved[enemy] = true
				_DeliveryCommon.resolve_hit(_hit_meta, enemy, splash_effects, splash_ctx)
		else:
			if aim_center.distance_squared_to(center) <= max_r * max_r:
				resolved[enemy] = true
				_DeliveryCommon.resolve_hit(_hit_meta, enemy, splash_effects, splash_ctx)


static func _scaled_effects(effects: Dictionary, factor: float) -> Dictionary:
	var out: Dictionary = {}
	for channel in effects:
		if InteractionResolver.OPERATION_PROPERTIES.has(channel):
			out[channel] = effects[channel]
		else:
			out[channel] = float(effects[channel]) * factor
	return out


func _fire_trigger(mode: String, pos: Vector3, dir: Vector3, hit_actor: Object) -> void:
	if not _trigger_callback.is_valid() or not _DeliveryCommon.has_triggers_for(_triggers, mode):
		return
	var specs: Array = _triggers.get(mode, [])
	var adapter := func(m: String, p: Vector3, d: Vector3, actor: Node, _ratio: float) -> void:
		_trigger_callback.call(m, specs, p, d, actor)
	_DeliveryCommon.fire_trigger(mode, pos, dir, hit_actor as Node, _triggers, _triggers_fired, adapter, 1.0, false)
