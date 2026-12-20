extends Node3D

const STEP := 1.0 / 30.0
const MAX_FLIGHT_TIME := 4.0
const BASE_IMPACT_RADIUS := 2.5
const MAX_RANGE := 12.0
const MIN_FLIGHT_TIME := 0.28
const MAX_FLIGHT_TIME_AIM := 0.95
const HIT_MASK := 1 | 2 | 4 | 128
const STONE_COLOR := Color("#7d786a")
const DEFAULT_BASE_EFFECTS := {"damage_strength": 0.15, "contraction": 0.5}
const KNOCKBACK_HORIZONTAL := 3.2
const KNOCKBACK_VERTICAL := 2.0

var _caster: CollisionObject3D
var _start: Vector3
var _velocity: Vector3
var _radius := 0.0
var _time := 0.0
var _base_effects: Dictionary = {}
var _world: WorldController
var _model: Node3D
var _impacted := false
var gravity_motion := AlchemicalForces.GravityMotion.new()

static func point_at(start: Vector3, velocity: Vector3, time: float) -> Vector3:
	return start + velocity * time + Vector3.DOWN * (0.5 * GameConfig.GRAVITY * time * time)

static func launch_velocity(start: Vector3, aim: Vector3) -> Vector3:
	var delta_xz := Vector3(aim.x - start.x, 0.0, aim.z - start.z)
	var horiz_dist := delta_xz.length()
	var target := aim
	if horiz_dist > MAX_RANGE:
		var dir := delta_xz / horiz_dist
		target = Vector3(start.x + dir.x * MAX_RANGE, aim.y, start.z + dir.z * MAX_RANGE)
		horiz_dist = MAX_RANGE
	var dy := target.y - start.y
	var flight_time := clampf(0.28 + horiz_dist * 0.058, MIN_FLIGHT_TIME, MAX_FLIGHT_TIME_AIM)
	if dy > 0.0:
		var min_climb_time := sqrt(dy * 2.0 / GameConfig.GRAVITY) + 0.18
		flight_time = maxf(flight_time, min_climb_time)
	var vx := (target.x - start.x) / flight_time
	var vz := (target.z - start.z) / flight_time
	var vy := (dy + 0.5 * GameConfig.GRAVITY * flight_time * flight_time) / flight_time
	return Vector3(vx, vy, vz)

static func contact(space: PhysicsDirectSpaceState3D, world: WorldController, a: Vector3, b: Vector3, excluded_rid: RID = RID()) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(a, b, HIT_MASK)
	query.hit_from_inside = true
	if excluded_rid.is_valid():
		query.exclude = [excluded_rid]
	var hit := space.intersect_ray(query)
	var end: Vector3 = hit.get("position", b)
	if world != null and a.y > WorldController.WATER_LEVEL and end.y <= WorldController.WATER_LEVEL:
		var surface := a.lerp(end, (a.y - WorldController.WATER_LEVEL) / (a.y - end.y))
		if world.get_water_depth_at(surface) > 0.0:
			return {"position": surface, "normal": Vector3.UP}
	return hit

static func impact_radius(base_effects: Dictionary = {}) -> float:
	var eff := DEFAULT_BASE_EFFECTS if base_effects.is_empty() else base_effects
	return BASE_IMPACT_RADIUS * InteractionResolver.reach_multiplier({}, 0.0, eff)

func launch(caster: CollisionObject3D, start: Vector3, velocity: Vector3, base_effects: Dictionary = {}, world: WorldController = null) -> void:
	add_to_group("gravity_projectiles")
	_impacted = false
	_time = 0.0
	_caster = caster
	_base_effects = DEFAULT_BASE_EFFECTS.duplicate() if base_effects.is_empty() else base_effects.duplicate()
	_radius = impact_radius(_base_effects)
	_start = start
	_velocity = velocity
	_world = world
	global_position = start
	_model = ItemMeshBuilder.build_item_visual("mat_pebble")
	add_child(_model)
	if is_inside_tree():
		get_tree().call_group("shared_enemy_network", "broadcast_projectile_visual", "thrown_vial", {
			"item_id": "mat_pebble",
			"start": start,
			"velocity": velocity,
		})

func _physics_process(delta: float) -> void:
	if _impacted:
		return
	var dv := gravity_motion.take()
	_velocity += dv
	_start -= dv * _time
	var end_time := minf(_time + delta, MAX_FLIGHT_TIME)
	var space := get_world_3d().direct_space_state
	var excluded_rid := _caster.get_rid() if is_instance_valid(_caster) else RID()
	while _time < end_time:
		_time = minf(_time + STEP, end_time)
		var next := point_at(_start, _velocity, _time)
		var hit := contact(space, _world, global_position, next, excluded_rid)
		if not hit.is_empty():
			_impact(hit.position, hit.get("normal", Vector3.UP), hit.get("collider", null))
			return
		global_position = next
	if _model != null:
		_model.rotation.z = _time * 12.0
		_model.rotation.x = _time * 8.0
	if _time >= MAX_FLIGHT_TIME:
		queue_free()

func _impact(at: Vector3, hit_normal: Vector3 = Vector3.UP, direct_target: Object = null) -> void:
	if _impacted:
		return
	_impacted = true
	var actor_eff := InteractionResolver.actor_effects(_base_effects)
	var touched := {}
	if is_instance_valid(_caster):
		touched[_caster] = true
	if not actor_eff.is_empty():
		if is_instance_valid(direct_target) and not touched.has(direct_target) and direct_target.has_method("apply_interaction"):
			touched[direct_target] = true
			_apply_physical_hit(direct_target, at, actor_eff)
		if _radius > 0.0 and is_inside_tree():
			var area := SphereShape3D.new()
			area.radius = _radius
			var query := PhysicsShapeQueryParameters3D.new()
			query.shape = area
			query.transform.origin = at
			query.collision_mask = 4 | 128
			for collision in get_world_3d().direct_space_state.intersect_shape(query, 64):
				var actor: Object = collision.collider
				if touched.has(actor) or not is_instance_valid(actor) or not actor.has_method("apply_interaction"):
					continue
				touched[actor] = true
				_apply_physical_hit(actor, at, actor_eff)
			for actor in get_tree().get_nodes_in_group("network_players"):
				if touched.has(actor) or not is_instance_valid(actor) or not actor.has_method("apply_interaction"):
					continue
				var center: Vector3 = actor.global_position + Vector3.UP * 0.45
				if center.distance_squared_to(at) <= _radius * _radius:
					touched[actor] = true
					_apply_physical_hit(actor, at, actor_eff)
	if is_inside_tree():
		var tree := get_tree()
		var hit_water := _world != null and hit_normal.is_equal_approx(Vector3.UP) and _world.get_water_depth_at(at) > 0.0 and absf(at.y - WorldController.WATER_LEVEL) <= 0.15
		if hit_water:
			tree.call_group("pond_wake", "add_splash", Vector3(at.x, WorldController.WATER_LEVEL, at.z), 0.85, 0.48)
			tree.call_group("world_particles", "wet_splash", at, 0.45, 0.35)
		else:
			tree.call_group("world_particles", "dust", at, 0.55, hit_normal * 0.6)
			tree.call_group("world_particles", "harvest_chips", at + Vector3.UP * 0.06, STONE_COLOR, 3)
		tree.call_group("impact_camera", "shake_impact_at", at, 0.25)
		var audio := tree.root.find_child("AudioSynth", true, false)
		if audio != null and audio.has_method("play"):
			audio.play("land")
	queue_free()

func _apply_physical_hit(actor: Object, at: Vector3, actor_eff: Dictionary) -> void:
	InteractionResolver.resolve(actor, actor_eff, {"source": "投石打击", "direct": true})
	if actor is Node3D and actor.has_method("launch_from_explosion"):
		var away := (actor as Node3D).global_position - at
		away.y = 0.0
		if away.length_squared() < 0.0001:
			away = Vector3(_velocity.x, 0.0, _velocity.z)
		var dir := away.normalized() if away.length_squared() > 0.0001 else Vector3.ZERO
		actor.launch_from_explosion(dir * KNOCKBACK_HORIZONTAL + Vector3.UP * KNOCKBACK_VERTICAL)
