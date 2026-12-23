extends Node3D

const COMBUSTION := preload("res://scripts/interaction/combustion.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")
const MIXTURE = preload("res://scripts/data/mixture.gd")
const _EffectOps := preload("res://scripts/systems/wand_effect_ops.gd")
const _DeliveryCommon := preload("res://scripts/world/wand_delivery_common.gd")
const CHAOS_CHANNELS: Array[String] = _EffectOps.CHAOS_CHANNELS
const BASE_REACH_FACTOR := 0.4
const DRIP_SPACING := 0.34
const DIRECT_DAMAGE_MULTIPLIER := 3.0
const SPEED := 24.0
const ANCIENT_SPEED := 32.0
const CORE_RADIUS := 0.15
const HIT_MASK := 1 | 2 | 4 | 16 | 128
const MERGED_SPEED_MULT := 1.22
const MERGED_RANGE_MULT := 1.18
const MERGED_VISUAL_SCALE := 1.28
const SPLIT_VISUAL_SCALE := 0.82
const SPLIT_POWER_THRESHOLD := 0.95
const MAX_FALL_TIME := 3.5
const MIN_FALL_Y := -20.0
const FALL_GRAVITY := GameConfig.GRAVITY * 5.5
const FALL_HORIZ_DRAG := 6.5
const GROUND_BURN_RADIUS := 0.85
const GROUND_EXPLOSION_RADIUS := 1.55
const BOLT_HIT_RADIUS_MIN := 0.22
const FLYING_AIM_ASSIST_PX := 26.0
const FLYING_AIM_MAX_RANGE := 26.0
const FLYING_HIT_PAD_XZ := 0.30
const FLYING_HIT_PAD_Y := 0.90

var _caster: CollisionObject3D
var _effects: Dictionary = {}
var _initial_speed := SPEED
var _initial_diameter := 1.0
var _traits := {}
var _flight_distance := 0.0
var _speed_damage := 1.0
var _penetrations := 0
var _original_effects: Dictionary = {}
var _speed := SPEED
var _direction: Vector3
var _remaining: float
var _falling := false
var _fall_velocity := Vector3.ZERO
var _fall_time := 0.0
var _wet := false
var _to_next_drip := DRIP_SPACING * 0.5
var _fire := false
var _explosive := false
var _color := Color.WHITE
var _visual_scale := 1.0
var _remaining_pierce := 0
var _remaining_bounce := 0
var _gravity_mult := 1.0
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

static func is_flying_target(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	if node.is_in_group("flying_enemies"):
		return true
	if node is CharacterBody3D and (node as CharacterBody3D).motion_mode == CharacterBody3D.MOTION_MODE_FLOATING:
		return true
	var hover_h: Variant = node.get("_hover_height")
	if hover_h != null and float(hover_h) > 0.25:
		return true
	var const_hover: Variant = node.get("HOVER_HEIGHT")
	if const_hover != null and float(const_hover) > 0.25:
		return true
	return false

static func target_aim_center(node: Node3D) -> Vector3:
	if node == null or not is_instance_valid(node):
		return Vector3.ZERO
	for child in node.get_children():
		if child is CollisionShape3D:
			var col := child as CollisionShape3D
			if not col.disabled and col.shape != null:
				return col.global_position
	return node.global_position

static func target_hit_radius(node: Node3D) -> float:
	if node == null or not is_instance_valid(node):
		return 0.45
	for child in node.get_children():
		if child is CollisionShape3D:
			var col := child as CollisionShape3D
			if col.disabled or col.shape == null:
				continue
			if col.shape is SphereShape3D:
				return (col.shape as SphereShape3D).radius
			if col.shape is CapsuleShape3D:
				return (col.shape as CapsuleShape3D).radius
			if col.shape is CylinderShape3D:
				return (col.shape as CylinderShape3D).radius
			if col.shape is BoxShape3D:
				var sz := (col.shape as BoxShape3D).size
				return maxf(sz.x, sz.z) * 0.5
	return 0.45

static func _is_hittable_enemy(node: Node, caster: CollisionObject3D) -> bool:
	if node == null or not is_instance_valid(node) or node == caster:
		return false
	if not (node is CollisionObject3D):
		return false
	var co := node as CollisionObject3D
	if not co.visible or not co.is_inside_tree():
		return false
	if (co.collision_layer & HIT_MASK) == 0 or (co.collision_layer & 128) == 0:
		return false
	if not co.has_method("apply_interaction"):
		return false
	var hp_val: Variant = co.get("hp")
	if hp_val != null and float(hp_val) <= 0.0:
		return false
	return true

static func _collect_enemy_candidates(tree: SceneTree) -> Array[Node]:
	var out: Array[Node] = []
	if tree == null:
		return out
	var seen: Dictionary = {}
	for group_name in ["flying_enemies", "enemies"]:
		for n in tree.get_nodes_in_group(group_name):
			if n != null and not seen.has(n):
				seen[n] = true
				out.append(n)
	return out

static func resolve_aim_point(tree: SceneTree, camera_rig: CameraRig, cursor_vp: Vector2, start: Vector3, caster: CollisionObject3D) -> Vector3:
	var aim := camera_rig.raycast_horizontal_plane(cursor_vp, start.y)
	var actor_hit := camera_rig.raycast_from_viewport_pos(cursor_vp, 1 | 2 | 4 | 128)
	if not actor_hit.is_empty() and actor_hit.collider != caster and actor_hit.collider.has_method("apply_interaction"):
		if is_flying_target(actor_hit.collider):
			return target_aim_center(actor_hit.collider as Node3D)
		return actor_hit.position
	if tree == null or camera_rig == null or camera_rig.camera == null:
		return aim
	var cam := camera_rig.camera
	var best_px := FLYING_AIM_ASSIST_PX
	var best_center := Vector3.INF
	for node in _collect_enemy_candidates(tree):
		if not _is_hittable_enemy(node, caster) or not is_flying_target(node):
			continue
		var center := target_aim_center(node as Node3D)
		if start.distance_to(center) > FLYING_AIM_MAX_RANGE:
			continue
		if cam.is_position_behind(center):
			continue
		var px_dist := cam.unproject_position(center).distance_to(cursor_vp)
		if px_dist <= best_px:
			best_px = px_dist
			best_center = center
	return best_center if best_center.is_finite() else aim

static func cast_origin(feet: Vector3, is_over_water: bool) -> Vector3:
	var start := feet + Vector3.UP * 0.45
	if is_over_water and absf(start.y - WorldController.WATER_LEVEL) <= CORE_RADIUS:
		start.y = WorldController.WATER_LEVEL + CORE_RADIUS + 0.01
	return start

static func edge_distance(camera: Camera3D, visible: Rect2, start: Vector3, direction: Vector3) -> float:
	var point := camera.unproject_position(start)
	var screen_step := camera.unproject_position(start + direction) - point
	var distance := 40.0
	if absf(screen_step.x) > 0.001:
		var x_edge := visible.end.x if screen_step.x > 0.0 else visible.position.x
		distance = minf(distance, (x_edge - point.x) / screen_step.x)
	if absf(screen_step.y) > 0.001:
		var y_edge := visible.end.y if screen_step.y > 0.0 else visible.position.y
		distance = minf(distance, (y_edge - point.y) / screen_step.y)
	return clampf(distance, 2.0, 40.0) * BASE_REACH_FACTOR

func launch(caster: CollisionObject3D, sample: Dictionary, start: Vector3, direction: Vector3, distance: float, ancient: bool, effect_context: Dictionary = {}, stream_meta: Dictionary = {}) -> void:
	var profile := cast_profile(sample, ancient, effect_context, stream_meta)
	var total := MIXTURE.total(sample)
	distance *= float(profile.reach_multiplier)
	_effects = InteractionResolver.actor_effects(profile.effects)
	_homing_strength = _DeliveryCommon.extract_homing_strength(profile)
	_homing_range = ALCHEMICAL_FORCES.homing_range(float(profile.reach_multiplier))
	var gravity_strength := ALCHEMICAL_FORCES.wand_dose_scale(float(profile.effects.get("gravity", 0.0)), 0.10, 2.5)
	_gust_strength = clampf(ALCHEMICAL_FORCES.wand_dose_scale(float(profile.effects.get(InteractionResolver.GUST, 0.0)), 0.10, 2.0) * 1.0, 0.0, 2.0)
	_traits = stream_meta.get("traits", {})
	_original_effects = _effects.duplicate()
	_remaining_pierce = int(profile.pierce_count)
	_remaining_bounce = int(profile.bounce_count)
	_gravity_mult = float(profile.gravity_multiplier)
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
	if stream_meta.get("is_spore", false) and _free_pierce_actor != null:
		_hit_targets[_free_pierce_actor] = true
	_color = Color(0.0, 0.0, 0.0)
	var has_color := false
	if total > 0.0:
		for id in sample:
			var definition := MIXTURE.substance(id)
			if definition != null:
				_color += definition.color * (float(sample[id]) / total)
				has_color = true
	if not has_color:
		_color = Color("#74c7ff")
	_color = Color("#ff883c") if profile.fire else _color.lerp(Color.WHITE, 0.22)
	_color.a = 1.0
	var speed := (ANCIENT_SPEED if ancient else SPEED) * float(profile.speed_multiplier)
	var visual_scale := float(profile.visual_scale)
	launch_visual(caster, start, direction, distance, _color, profile.fire, speed, profile.explosive, profile.wet, visual_scale, gravity_strength)
	get_tree().call_group("network_wand", "send_wand_cast", start, direction, distance, _color, profile.fire, speed, profile.explosive, profile.wet, _gravity_strength, visual_scale)

static func cast_effects(sample: Dictionary, ancient: bool, effect_context: Dictionary = {}, stream_meta: Dictionary = {}) -> Dictionary:
	return cast_profile(sample, ancient, effect_context, stream_meta).effects

static func cast_profile(sample: Dictionary, ancient: bool, effect_context: Dictionary = {}, stream_meta: Dictionary = {}) -> Dictionary:
	var kin: Dictionary = stream_meta.get("kinematics", {}) if stream_meta.get("kinematics") is Dictionary else {}
	var power_scale := float(stream_meta.get("power_scale", 1.0))
	if not is_finite(power_scale) or power_scale <= 0.0:
		power_scale = 1.0
	var merged_count := maxi(1, int(stream_meta.get("merged_count", 1)))
	var pierce_count := maxi(0, int(stream_meta.get("pierce_count", kin.get("pierce", maxi(0, merged_count - 1)))))
	var bounce_count := maxi(0, int(kin.get("bounce", 0)))
	var kin_speed := maxf(0.2, float(kin.get("speed_mult", 1.0)))
	var kin_range := maxf(0.2, float(kin.get("range_mult", 1.0)))
	var kin_scale := maxf(0.3, float(kin.get("scale_mult", 1.0)))
	var kin_gravity := maxf(0.0, float(kin.get("gravity_mult", 1.0)))
	var effects: Dictionary
	var units: float
	var builtin_eff: Variant = stream_meta.get("builtin_effects", null)
	if builtin_eff is Dictionary and not (builtin_eff as Dictionary).is_empty():
		units = maxf(0.01, float(stream_meta.get("builtin_dose", 0.12)))
		effects = {}
		var builtin := MIXTURE.canonical_properties(builtin_eff)
		for ch in builtin:
			var conc := float(builtin[ch])
			if absf(conc) > 0.000001:
				effects[String(ch)] = conc * units
	else:
		effects = InteractionResolver.dose_effects(sample, effect_context)
		units = MIXTURE.total(sample)
	var dose_comp := float(stream_meta.get("dose_compensation", 1.0))
	if is_finite(dose_comp) and dose_comp > 0.0 and not is_equal_approx(dose_comp, 1.0):
		units *= dose_comp
		for ch in effects.keys():
			effects[ch] = float(effects[ch]) * dose_comp
	if ancient:
		for channel in effects:
			var amount := float(effects[channel])
			if String(channel) in ItemInstance.UNBOUNDED_CONCENTRATION_CHANNELS:
				effects[channel] = amount * 1.1
			else:
				var cap := units
				effects[channel] = clampf(amount * 1.1, -cap, cap)
	var effect_ops: Variant = stream_meta.get("effect_ops", [])
	if effect_ops is Array and not (effect_ops as Array).is_empty():
		_apply_effect_ops(effects, units, effect_ops as Array)
	var hv_wet_max_mult := 1.0
	var hv_cfg: Variant = stream_meta.get("hv_electrode", {})
	if hv_cfg is Dictionary and not (hv_cfg as Dictionary).is_empty():
		var hv_res: Dictionary = _EffectOps.evaluate_hv_electrode(effects, units, hv_cfg as Dictionary)
		hv_wet_max_mult = float(hv_res.get("wet_max_mult", 1.0))
		pierce_count += maxi(0, int(hv_res.get("pierce_bonus", 0)))
	# Determine the bolt's geometry and appearance from the liquid concentration (after effect_ops).
	var reach_mult := InteractionResolver.reach_multiplier(effects, units)
	var wet := InteractionResolver.concentration(effects, units, "wet") > 0.5
	var base_damage := float(effects.get(InteractionResolver.DAMAGE_STRENGTH, 0.0))
	var fire := float(effects.get("burning", 0.0)) > 0.0
	var explosive := fire and base_damage >= units * COMBUSTION.EXPLOSION_THRESHOLD
	if not is_equal_approx(power_scale, 1.0):
		for channel in effects:
			if InteractionResolver.OPERATION_PROPERTIES.has(channel):
				continue
			effects[channel] = float(effects[channel]) * power_scale
	var damage := float(effects.get(InteractionResolver.DAMAGE_STRENGTH, 0.0))
	if damage > 0.0:
		effects[InteractionResolver.DAMAGE_STRENGTH] = damage * DIRECT_DAMAGE_MULTIPLIER
	# Only the runtime copy owns its triggers. Snapshot the actual roll here so
	# random alchemy, partial draws and ancient bonuses are counted exactly once.
	if stream_meta.has("_trigger_depth"):
		for child in stream_meta.get("triggers", {}).get("on_hit", []):
			var ratio := float(child.get("hit_damage_ratio", 0.0))
			if ratio > 0.0:
				child["resolved_damage"] = maxf(0.0, float(effects.get(InteractionResolver.DAMAGE_STRENGTH, 0.0))) * ratio
	var speed_mult := (MERGED_SPEED_MULT if merged_count >= 2 else 1.0) * kin_speed
	if stream_meta.get("traits", {}).has("velocity_pierce") and speed_mult >= 3.0:
		pierce_count += 1
	var range_mult := (MERGED_RANGE_MULT if merged_count >= 2 else 1.0) * kin_range
	var visual_scale := 1.0
	if merged_count >= 2:
		visual_scale = MERGED_VISUAL_SCALE
	elif power_scale < SPLIT_POWER_THRESHOLD:
		visual_scale = SPLIT_VISUAL_SCALE
	visual_scale *= kin_scale
	return {
		"effects": effects,
		"units": units,
		"reach_multiplier": reach_mult * range_mult,
		"speed_multiplier": speed_mult,
		"visual_scale": visual_scale,
		"power_scale": power_scale,
		"merged_count": merged_count,
		"pierce_count": pierce_count,
		"bounce_count": bounce_count,
		"gravity_multiplier": kin_gravity,
		"hv_wet_max_mult": hv_wet_max_mult,
		"wet": wet,
		"fire": fire,
		"explosive": explosive,
	}


static func _apply_effect_ops(effects: Dictionary, units: float, ops: Array) -> void:
	_EffectOps.apply_ops(effects, units, ops, true)

func launch_visual(caster: CollisionObject3D, start: Vector3, direction: Vector3, distance: float, tint: Color, fire: bool, speed: float, explosive := false, wet := false, visual_scale := 1.0, gravity_strength := 0.0) -> void:
	add_to_group("gravity_projectiles")
	_gravity_strength = gravity_strength
	_wet = wet
	_caster = caster
	_direction = direction.normalized() if direction.length_squared() > 0.000001 else Vector3.FORWARD
	_remaining = distance
	_falling = false
	_fall_velocity = Vector3.ZERO
	_fall_time = 0.0
	_color = tint
	_fire = fire
	_explosive = fire and explosive
	_initial_speed = speed
	_initial_diameter = visual_scale
	_speed = speed
	_visual_scale = maxf(0.25, visual_scale)
	global_position = start
	_orient_along(_direction)
	var core := MeshInstance3D.new()
	core.mesh = _glow_mesh(CORE_RADIUS * _visual_scale, _color)
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(core)
	if _visual_scale >= MERGED_VISUAL_SCALE - 0.01:
		var halo := MeshInstance3D.new()
		var halo_color := Color(_color.r, _color.g, _color.b, 0.32)
		halo.mesh = _glow_mesh(CORE_RADIUS * _visual_scale * 1.45, halo_color, true)
		halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(halo)
	if _fire:
		var trail := CPUParticles3D.new()
		trail.amount = 20
		trail.lifetime = 0.24
		trail.local_coords = false
		trail.gravity = Vector3.ZERO
		trail.scale_amount_min = 0.45 * _visual_scale
		trail.scale_amount_max = 1.2 * _visual_scale
		trail.mesh = _glow_mesh(0.09 * _visual_scale, Color("#ff5226"), true)
		var fade := Gradient.new()
		fade.colors = PackedColorArray([Color.WHITE, Color(0.9, 0.3, 0.15, 0.0)])
		trail.color_ramp = fade
		add_child(trail)
		var bolt_light := OmniLight3D.new()
		bolt_light.name = "FireBoltLight"
		bolt_light.light_color = Color(1.0, 0.62, 0.24)
		bolt_light.light_energy = (2.4 if _explosive else 2.0) * _visual_scale
		bolt_light.omni_range = 4.2 * _visual_scale
		bolt_light.omni_attenuation = 1.20
		bolt_light.shadow_enabled = false
		add_child(bolt_light)

func _orient_along(dir: Vector3) -> void:
	if dir.length_squared() <= 0.000001:
		return
	var forward := dir.normalized()
	var up := Vector3.UP if absf(forward.dot(Vector3.UP)) < 0.98 else Vector3.FORWARD
	basis = Basis.looking_at(forward, up)

func _evolve_flight(distance: float) -> void:
	_flight_distance += distance
	var progress := minf(_flight_distance / 8.0, 1.0)
	if _traits.has("accelerate"):
		_speed = _initial_speed * lerpf(1.0, 3.0 / 1.25, progress)
		_speed_damage = 1.0 + 0.5 * progress
	if _traits.has("grow"):
		var growth := lerpf(1.0, 2.0 / 1.5, progress)
		_visual_scale = _initial_diameter * growth
		for child in get_children():
			if child is MeshInstance3D:
				child.scale = Vector3.ONE * growth


func _resolve_contact(target: Object, ctx: Dictionary) -> void:
	if _traits.has("accelerate") or _traits.has("penetration"):
		var mult := 1.0 + 0.3 * _penetrations
		for ch in _original_effects:
			_effects[ch] = float(_original_effects[ch]) * mult * (_speed_damage if ch == "damage_strength" else 1.0)
		for child in _triggers.get("on_hit", []):
			if child.has("hit_damage_ratio"):
				child.resolved_damage = float(_effects.get("damage_strength", 0.0)) * float(child.hit_damage_ratio)
		if _traits.has("penetration"):
			_penetrations += 1
	_DeliveryCommon.resolve_hit(_hit_meta, target, _effects, ctx)


func _physics_process(delta: float) -> void:
	if is_queued_for_deletion() or not is_inside_tree() or get_world_3d() == null:
		return
	var live_caster: CollisionObject3D = _caster if is_instance_valid(_caster) else null
	if not _falling and _homing_strength > 0.01:
		var steered := ALCHEMICAL_FORCES.steer_homing_direction(get_tree(), global_position, _direction, _homing_strength, delta, live_caster, _homing_range, _hit_targets)
		if steered.length_squared() > 0.000001:
			_direction = steered.normalized()
			_orient_along(_direction)
	if _gravity_strength > 0.01:
		ALCHEMICAL_FORCES.pull_nearby(get_tree(), global_position, 3.8 * _visual_scale, 1.2 * _gravity_strength, delta, live_caster, true, self)
	if _falling:
		_fall_velocity += gravity_motion.take()
	elif not gravity_motion.impulse.is_zero_approx():
		_direction = gravity_motion.bend(_direction, _speed)
		_orient_along(_direction)
	var start_pos := global_position
	var step: float
	var move_dir: Vector3
	var end: Vector3
	if not _falling:
		step = minf(_remaining, _speed * delta)
		if _traits.has("accelerate") or _traits.has("grow"):
			_evolve_flight(step)
		move_dir = _direction
		end = start_pos + _direction * step
	else:
		_fall_time += delta
		var h_damp := exp(-FALL_HORIZ_DRAG * delta)
		_fall_velocity.x *= h_damp
		_fall_velocity.z *= h_damp
		_fall_velocity.y -= FALL_GRAVITY * _gravity_mult * delta
		var travel_vec := _fall_velocity * delta
		step = travel_vec.length()
		move_dir = travel_vec / step if step > 0.00001 else Vector3.DOWN
		end = start_pos + travel_vec
		_orient_along(move_dir)

	var space := get_world_3d().direct_space_state
	var seg_start := start_pos
	var final_pos := end
	var finished := false
	var hit_actor: Object = null
	var max_checks := maxi(1, _remaining_pierce + 3)
	for _i in range(max_checks):
		var query := PhysicsRayQueryParameters3D.create(seg_start, end, HIT_MASK)
		query.hit_from_inside = true
		var exclude: Array[RID] = []
		if is_instance_valid(_caster):
			exclude.append(_caster.get_rid())
		for hit_obj in _hit_targets:
			if is_instance_valid(hit_obj) and hit_obj is CollisionObject3D:
				exclude.append((hit_obj as CollisionObject3D).get_rid())
		query.exclude = exclude
		var hit := space.intersect_ray(query)
		var seg_end: Vector3 = hit.position if not hit.is_empty() else end
		var prox_hit := _find_prox_enemy_hit(seg_start, seg_end)
		var use_prox := not prox_hit.is_empty()
		var effective_end: Vector3 = prox_hit.seg_point if use_prox else seg_end
		var water_hit: Variant = _find_water_hit(seg_start, effective_end)
		if water_hit != null:
			var surface: Vector3 = water_hit
			_emit_wet_drips(start_pos, surface, move_dir)
			_water_impact(surface)
			return
		if use_prox:
			var target: Object = prox_hit.collider
			if not _hit_targets.has(target):
				_hit_targets[target] = true
				var prox_ctx := _DeliveryCommon.build_resolve_context("法杖飞弹", true, _hv_wet_max_mult, {"hit_from": start_pos})
				_resolve_contact(target, prox_ctx)
				if _gust_strength > 0.01 and target is Node:
					ALCHEMICAL_FORCES.apply_gust_impulse(target as Node, move_dir, _gust_strength, false)
				if _free_pierce_actor == null or target != _free_pierce_actor:
					_remaining_pierce -= 1
					if _remaining_pierce < 0:
						final_pos = prox_hit.position
						hit_actor = target
						finished = true
						break
					_fire_trigger("on_hit", prox_hit.position, move_dir, target)
				else:
					_fire_trigger("on_hit", prox_hit.position, move_dir, target)
			var next_start: Vector3 = prox_hit.seg_point + move_dir * 0.02
			if next_start.distance_squared_to(start_pos) >= step * step:
				break
			seg_start = next_start
			continue
		if hit.is_empty():
			break
		var target: Object = hit.collider
		if target != null and target.has_method("apply_interaction"):
			if not _hit_targets.has(target):
				_hit_targets[target] = true
				var hit_ctx := _DeliveryCommon.build_resolve_context("法杖飞弹", true, _hv_wet_max_mult, {"hit_from": start_pos})
				_resolve_contact(target, hit_ctx)
				if _gust_strength > 0.01 and target is Node:
					ALCHEMICAL_FORCES.apply_gust_impulse(target as Node, move_dir, _gust_strength, false)
				if _free_pierce_actor == null or target != _free_pierce_actor:
					_remaining_pierce -= 1
					if _remaining_pierce < 0:
						final_pos = hit.position
						hit_actor = target
						finished = true
						break
					_fire_trigger("on_hit", hit.position, move_dir, target)
				else:
					_fire_trigger("on_hit", hit.position, move_dir, target)
			var next_start: Vector3 = hit.position + move_dir * 0.02
			if next_start.distance_squared_to(start_pos) >= step * step:
				break
			seg_start = next_start
		else:
			if _remaining_bounce > 0 and hit.has("normal"):
				_remaining_bounce -= 1
				var n: Vector3 = (hit.normal as Vector3).normalized()
				var reflected := move_dir.bounce(n).normalized()
				if not reflected.is_zero_approx():
					_direction = reflected
					if _falling:
						_fall_velocity = _fall_velocity.bounce(n) * 0.85
					_orient_along(_direction)
				final_pos = hit.position + n * 0.04
				break
			final_pos = hit.position
			finished = true
			break

	_emit_wet_drips(start_pos, final_pos, move_dir)
	global_position = final_pos
	if finished:
		_finish(true, hit_actor)
		return
	if _falling and (_fall_time >= MAX_FALL_TIME or global_position.y < MIN_FALL_Y):
		_fire_trigger("on_expire", global_position, _direction, null)
		queue_free()
		return
	if _drip_interval_s > 0.001 and _trigger_callback.is_valid() and _DeliveryCommon.has_triggers_for(_triggers, "on_drip"):
		var drip_specs: Array = _triggers.get("on_drip", [])
		var drip_cb := func(mode: String, origin: Vector3, dir: Vector3, actor: Node, _ratio: float) -> void:
			_trigger_callback.call(mode, drip_specs, origin, dir, actor)
		_drip_timer = _DeliveryCommon.tick_drip(_drip_timer, delta, _drip_interval_s, _triggers, drip_cb, global_position, Vector3.DOWN)
	if not _falling:
		_remaining -= step
		if _remaining <= 0.0:
			_fire_trigger("on_expire", global_position, _direction, null)
			_falling = true
			_fall_velocity = _direction * _speed
			_fall_time = 0.0

func _find_prox_enemy_hit(seg_start: Vector3, seg_end: Vector3) -> Dictionary:
	if not is_inside_tree():
		return {}
	var seg_vec := seg_end - seg_start
	var seg_len_sq := seg_vec.length_squared()
	var seg_xz_len_sq := seg_vec.x * seg_vec.x + seg_vec.z * seg_vec.z
	var bolt_r := maxf(CORE_RADIUS * _visual_scale, BOLT_HIT_RADIUS_MIN)
	var best_t := INF
	var best_hit: Dictionary = {}
	var live_caster: CollisionObject3D = _caster if is_instance_valid(_caster) else null
	for node in _collect_enemy_candidates(get_tree()):
		if _hit_targets.has(node) or not _is_hittable_enemy(node, live_caster):
			continue
		var enemy := node as Node3D
		var center := target_aim_center(enemy)
		var base_r := target_hit_radius(enemy)
		if is_flying_target(enemy):
			var t := 0.0
			if seg_xz_len_sq > 0.000001:
				t = clampf(((center.x - seg_start.x) * seg_vec.x + (center.z - seg_start.z) * seg_vec.z) / seg_xz_len_sq, 0.0, 1.0)
			var closest := seg_start.lerp(seg_end, t)
			var dx := closest.x - center.x
			var dz := closest.z - center.z
			var max_r_xz := base_r + bolt_r + FLYING_HIT_PAD_XZ
			var max_half_y := base_r + bolt_r + FLYING_HIT_PAD_Y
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
			var max_r := base_r + bolt_r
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
	if not _wet:
		return
	var travelled := start_pos.distance_to(final_pos)
	while _to_next_drip <= travelled:
		get_tree().call_group("world_particles", "wet_drip", start_pos + move_dir * _to_next_drip, 0.085)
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
	if is_inside_tree():
		var tree := get_tree()
		var is_merged := _visual_scale >= MERGED_VISUAL_SCALE - 0.01
		var splash_strength := 1.0 if (_explosive or is_merged) else 0.75
		tree.call_group("pond_wake", "add_splash", surface, splash_strength)
		var has_fire := _fire or float(_effects.get("burning", 0.0)) > 0.0
		if has_fire:
			var smoke_intensity := 1.35 if (_explosive or is_merged) else 1.0
			tree.call_group("world_particles", "water_quench_smoke", surface, smoke_intensity)
		if _explosive:
			var radius := GROUND_EXPLOSION_RADIUS * clampf(_visual_scale, 0.8, 1.4)
			var burst_pos := surface + Vector3.UP * 0.05
			if not _effects.is_empty() and get_world_3d() != null:
				COMBUSTION.burst(self, burst_pos, _effects, {"radius": radius, "explosive": true, "burning": true})
			else:
				tree.call_group("world_particles", "combustion_burst", burst_pos, radius, true)
				tree.call_group("impact_camera", "shake_impact_at", surface, 0.65)
		else:
			tree.call_group("world_particles", "wet_splash", surface, 0.65 * _visual_scale, 0.5)
	_fire_trigger("on_hit", surface, _direction, null)
	queue_free()

func _finish(hit_surface := true, hit_actor: Object = null) -> void:
	if hit_surface and is_inside_tree():
		var has_fire := _fire or float(_effects.get("burning", 0.0)) > 0.0
		if _explosive or has_fire:
			var radius := (GROUND_EXPLOSION_RADIUS if _explosive else GROUND_BURN_RADIUS) * clampf(_visual_scale, 0.8, 1.4)
			if not _effects.is_empty() and get_world_3d() != null:
				COMBUSTION.burst(self, global_position, _effects, {"radius": radius, "explosive": _explosive, "burning": true}, hit_actor as Node3D)
			else:
				get_tree().call_group("world_particles", "combustion_burst", global_position, radius, _explosive)
				if _explosive:
					get_tree().call_group("impact_camera", "shake_impact_at", global_position, 0.65)
			if not _explosive:
				get_tree().call_group("world_particles", "ember_ash", global_position, radius, 0.75)
		_fire_trigger("on_hit", global_position, _direction, hit_actor)
	queue_free()

func _fire_trigger(mode: String, pos: Vector3, dir: Vector3, hit_actor: Object) -> void:
	if not _trigger_callback.is_valid() or not _DeliveryCommon.has_triggers_for(_triggers, mode):
		return
	var specs: Array = _triggers.get(mode, [])
	var adapter := func(m: String, p: Vector3, d: Vector3, actor: Node, _ratio: float) -> void:
		_trigger_callback.call(m, specs, p, d, actor)
	_DeliveryCommon.fire_trigger(mode, pos, dir, hit_actor as Node, _triggers, _triggers_fired, adapter, 1.0, mode == "on_hit")

static func _glow_mesh(radius: float, tint: Color, fading := false) -> SphereMesh:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = tint
	material.vertex_color_use_as_albedo = true
	if fading:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		# The pond composites an opaque screen copy in the transparent pass.
		material.render_priority = 3
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 8
	mesh.rings = 4
	mesh.material = material
	return mesh
