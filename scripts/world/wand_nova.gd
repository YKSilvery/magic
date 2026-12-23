extends Node3D

const WAND_BOLT := preload("res://scripts/world/wand_bolt.gd")
const COMBUSTION := preload("res://scripts/interaction/combustion.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")
const MIXTURE := preload("res://scripts/data/mixture.gd")
const _DeliveryCommon := preload("res://scripts/world/wand_delivery_common.gd")
const MIN_RADIUS := 2.0
const START_RADIUS := 0.3
const EXPAND_DURATION := 0.28
const TOTAL_LIFETIME := 0.45
const VERTICAL_TOLERANCE := 2.4
const SELF_HEAL_RATIO := 0.65
const MINI_EXPLOSION_EFFECT_SCALE := 0.55

var _caster: CollisionObject3D
var _effects: Dictionary = {}
var _origin := Vector3.ZERO
var _direction := Vector3.FORWARD
var _max_radius := 3.4
var _explosive := false
var _visual_scale := 1.0
var _gust_strength := 0.0
var _gust_burst_done := false
var _gravity_strength := 0.0
var _elapsed := 0.0
var _expanded_done := false
var _hit_targets: Dictionary = {}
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
	_caster = caster
	var profile: Dictionary = WAND_BOLT.cast_profile(sample, ancient, effect_context, stream_meta)
	_effects = InteractionResolver.actor_effects(profile.effects)
	if stream_meta.has("resolved_damage"):
		_effects[InteractionResolver.DAMAGE_STRENGTH] = float(stream_meta["resolved_damage"]) * float(stream_meta.get("power_scale", 1.0))
	_origin = start
	_direction = direction.normalized() if direction.length_squared() > 0.000001 else Vector3.FORWARD
	_explosive = bool(profile.get("explosive", false))
	_visual_scale = maxf(0.4, float(profile.get("visual_scale", 1.0)))
	_max_radius = clampf(3.4 * float(profile.get("reach_multiplier", 1.0)) * _visual_scale, MIN_RADIUS, 7.5)
	_gust_strength = clampf(ALCHEMICAL_FORCES.wand_dose_scale(float(profile.effects.get(InteractionResolver.GUST, 0.0)), 0.10, 2.0) * 1.0, 0.0, 2.0)
	_gust_burst_done = false
	_gravity_strength = ALCHEMICAL_FORCES.wand_dose_scale(float(profile.effects.get("gravity", 0.0)), 0.10, 2.5)
	_elapsed = 0.0
	_expanded_done = false
	_hit_targets.clear()
	_triggers = stream_meta.get("triggers", {}) if stream_meta.get("triggers") is Dictionary else {}
	_hit_meta = stream_meta
	var cb: Variant = stream_meta.get("_trigger_callback", Callable())
	_trigger_callback = cb if cb is Callable else Callable()
	_triggers_fired.clear()
	_hv_wet_max_mult = maxf(1.0, float(profile.get("hv_wet_max_mult", 1.0)))

	global_position = start
	if _gust_strength > 0.01 and is_inside_tree():
		_gust_burst_done = true
		ALCHEMICAL_FORCES.apply_gust_burst(get_tree(), _origin, _max_radius, _gust_strength, _caster, false)

	var vfx_script: Variant = load("res://scripts/world/wand_liquid_vfx.gd")
	var vfx: Dictionary = _analyze_vfx(vfx_script, sample, profile)
	if vfx_script != null:
		vfx_script.spawn_nova_ring_vfx(self, start, _max_radius, EXPAND_DURATION, vfx)

	var has_beneficial := bool(vfx.get("heal", false)) or float(_effects.get("armor", 0.0)) > 0.001 or float(_effects.get("agility", 0.0)) > 0.001
	var has_hostile: bool = bool(vfx.get("fire", false)) \
		or bool(vfx.get("frost", false)) \
		or _DeliveryCommon.is_hostile_effects(_effects) \
		or _gust_strength > 0.01
	if has_beneficial and not has_hostile and caster != null and is_instance_valid(caster) and caster.has_method("apply_interaction"):
		var self_effects: Dictionary = {}
		for channel in _effects:
			self_effects[channel] = float(_effects[channel]) * SELF_HEAL_RATIO
		InteractionResolver.resolve(caster, self_effects, _DeliveryCommon.build_resolve_context("法杖汽化场", false))


func _physics_process(delta: float) -> void:
	if is_queued_for_deletion():
		return
	var live_caster: CollisionObject3D = _caster if is_instance_valid(_caster) else null
	_elapsed += delta
	if _gust_strength > 0.01 and not _gust_burst_done and is_inside_tree():
		_gust_burst_done = true
		ALCHEMICAL_FORCES.apply_gust_burst(get_tree(), _origin, _max_radius, _gust_strength, live_caster, false)
	if not _expanded_done:
		if _gravity_strength > 0.01 and is_inside_tree():
			ALCHEMICAL_FORCES.pull_nearby(get_tree(), _origin, _max_radius * 1.15, 1.85 * _gravity_strength, delta, live_caster, false, self)
		var t := clampf(_elapsed / EXPAND_DURATION, 0.0, 1.0)
		var current_radius := lerpf(START_RADIUS, _max_radius, t)
		_check_ring_hits(current_radius)
		if t >= 1.0:
			_expanded_done = true
			_fire_trigger("on_expire", _origin, _direction, null)

	if _elapsed >= TOTAL_LIFETIME:
		queue_free()


func _check_ring_hits(current_radius: float) -> void:
	if not is_inside_tree():
		return
	for node in _collect_ring_candidates(current_radius + 0.8):
		if _hit_targets.has(node):
			continue
		var enemy := node as Node3D
		var center: Vector3 = WAND_BOLT.target_aim_center(enemy)
		if absf(center.y - _origin.y) > VERTICAL_TOLERANCE:
			continue
		var hit_r: float = WAND_BOLT.target_hit_radius(enemy)
		var dx := center.x - _origin.x
		var dz := center.z - _origin.z
		var max_r := current_radius + hit_r
		if dx * dx + dz * dz <= max_r * max_r:
			_hit_targets[enemy] = true
			var nova_ctx := _DeliveryCommon.build_resolve_context("法杖汽化场", true, _hv_wet_max_mult, {"hit_from": _origin})
			_DeliveryCommon.resolve_hit(_hit_meta, enemy, _effects, nova_ctx)
			if _explosive and _is_creature_target(enemy):
				_trigger_mini_explosion(center)
			var out_dir := center - _origin
			out_dir = out_dir.normalized() if out_dir.length_squared() > 0.0001 else _direction
			_fire_trigger("on_hit", center, out_dir, enemy)


func _trigger_mini_explosion(center: Vector3) -> void:
	if not is_inside_tree() or get_world_3d() == null:
		return
	var mini_radius := clampf(1.15 * _visual_scale, 0.85, 1.85)
	var mini_effects: Dictionary = {}
	for channel in _effects:
		mini_effects[channel] = float(_effects[channel]) * MINI_EXPLOSION_EFFECT_SCALE
	var tree := get_tree()
	var event := {"at": center, "radius": mini_radius, "explosive": true}
	COMBUSTION.play_vial_fx(tree, event)
	tree.call_group("shared_enemy_network", "publish_vial_fx", event)
	var area := SphereShape3D.new()
	area.radius = mini_radius
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = area
	query.transform.origin = center
	query.collision_mask = 4 | 128
	var live_caster: CollisionObject3D = _caster if is_instance_valid(_caster) else null
	if live_caster != null:
		query.exclude = [live_caster.get_rid()]
	var touched: Dictionary = {}
	if live_caster != null:
		touched[live_caster] = true
	var mini_ctx := _DeliveryCommon.build_resolve_context("药剂爆炸", true, _hv_wet_max_mult, {"hit_from": center})
	for collision in get_world_3d().direct_space_state.intersect_shape(query, 64):
		var actor: Object = collision.collider
		if touched.has(actor) or not (actor is Node3D) or not actor.has_method("apply_interaction"):
			continue
		touched[actor] = true
		InteractionResolver.resolve(actor, mini_effects, mini_ctx)
		COMBUSTION.launch(actor as Node3D, center, mini_radius)
	for actor in tree.get_nodes_in_group("network_players"):
		if touched.has(actor) or not (actor is Node3D) or not actor.has_method("apply_interaction"):
			continue
		var actor_center: Vector3 = (actor as Node3D).global_position + Vector3.UP * 0.45
		if actor_center.distance_squared_to(center) <= mini_radius * mini_radius:
			touched[actor] = true
			InteractionResolver.resolve(actor, mini_effects, mini_ctx)
			COMBUSTION.launch(actor as Node3D, center, mini_radius)


func _collect_ring_candidates(radius: float) -> Array[Node]:
	var out: Array[Node] = []
	var seen: Dictionary = {}
	var live_caster: CollisionObject3D = _caster if is_instance_valid(_caster) else null
	var space := get_world_3d().direct_space_state if get_world_3d() != null else null
	if space != null:
		var shape := SphereShape3D.new()
		shape.radius = radius
		var query := PhysicsShapeQueryParameters3D.new()
		query.shape = shape
		query.transform.origin = _origin
		query.collision_mask = WAND_BOLT.HIT_MASK
		if live_caster != null:
			query.exclude = [live_caster.get_rid()]
		for hit in space.intersect_shape(query, 128):
			var collider: Variant = hit.get("collider")
			if collider is Node and not seen.has(collider) and _is_hittable_target(collider as Node, live_caster):
				seen[collider] = true
				out.append(collider as Node)
	for node in WAND_BOLT._collect_enemy_candidates(get_tree()):
		if node != null and not seen.has(node) and _is_hittable_target(node, live_caster):
			seen[node] = true
			out.append(node)
	return out


static func _is_creature_target(node: Node) -> bool:
	if node is CollisionObject3D:
		return ((node as CollisionObject3D).collision_layer & (4 | 128)) != 0
	return false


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
	_DeliveryCommon.fire_trigger(mode, pos, dir, hit_actor as Node, _triggers, _triggers_fired, adapter, 1.0, mode == "on_hit")
