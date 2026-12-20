extends Node3D

const Combustion := preload("res://scripts/interaction/combustion.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")

const STEP := 1.0 / 30.0
const MAX_FLIGHT_TIME := 4.0
const HIT_MASK := 1 | 2 | 128

var _start: Vector3
var _velocity: Vector3
var _cur_velocity: Vector3
var _radius := 0.0
var _time := 0.0
var _item: ItemInstance
var _world: WorldController
var _model: Node3D
var _visual_only := false
var _homing_strength := 0.0
var _homing_range := ALCHEMICAL_FORCES.BASE_HOMING_RANGE
var _gravity_strength := 0.0
var gravity_motion := AlchemicalForces.GravityMotion.new()

static func point_at(start: Vector3, velocity: Vector3, time: float) -> Vector3:
	return start + velocity * time + Vector3.DOWN * (0.5 * GameConfig.GRAVITY * time * time)

# The preview and the flying vessel trace the same parabola against the live world.
static func contact(space: PhysicsDirectSpaceState3D, world: WorldController, a: Vector3, b: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(a, b, HIT_MASK)
	query.hit_from_inside = true
	var hit := space.intersect_ray(query)
	var end: Vector3 = hit.get("position", b)
	if a.y > WorldController.WATER_LEVEL and end.y <= WorldController.WATER_LEVEL:
		var surface := a.lerp(end, (a.y - WorldController.WATER_LEVEL) / (a.y - end.y))
		if world.get_water_depth_at(surface) > 0.0:
			return {"position": surface, "normal": Vector3.UP, "water": true}
	return hit

static func splash_radius(vessel: ItemInstance) -> float:
	var def := vessel.get_def()
	var effects := InteractionResolver.dose_effects(vessel.contents, vessel.get_effect_context())
	return def.shatter_radius * InteractionResolver.reach_multiplier(effects, vessel.get_contents_total_units(), def.effects)

static func max_dose_scale_for_capacity(capacity: float) -> float:
	var cap := maxf(3.0, capacity)
	return 2.0 + (cap - 3.0) * 0.35

func launch(item: ItemInstance, start: Vector3, velocity: Vector3, world: WorldController) -> void:
	add_to_group("gravity_projectiles")
	_visual_only = false
	_item = item
	_radius = splash_radius(item)
	_start = start
	_velocity = velocity
	_cur_velocity = velocity
	_world = world
	_homing_strength = 0.0
	_homing_range = ALCHEMICAL_FORCES.BASE_HOMING_RANGE
	_gravity_strength = 0.0
	if item != null:
		var units := item.get_contents_total_units()
		var eff := item.get_def().effects.duplicate() if item.get_def() != null else {}
		if units > 0.0:
			var liquid_eff := InteractionResolver.dose_effects(item.contents, item.get_effect_context())
			for channel in liquid_eff:
				eff[channel] = float(eff.get(channel, 0.0)) + float(liquid_eff[channel])
			_homing_strength = InteractionResolver.concentration(eff, units, InteractionResolver.HOMING)
			_homing_range = ALCHEMICAL_FORCES.homing_range(InteractionResolver.reach_multiplier(eff, units))
		else:
			_homing_strength = clampf(float(eff.get(InteractionResolver.HOMING, 0.0)), 0.0, 1.5)
			_homing_range = ALCHEMICAL_FORCES.BASE_HOMING_RANGE
		var max_scale := max_dose_scale_for_capacity(item.get_channel_capacity())
		_gravity_strength = ALCHEMICAL_FORCES.vial_dose_scale(float(eff.get("gravity", 0.0)), 1.5, max_scale)
	global_position = start
	_model = ItemMeshBuilder.build_item_visual(item.item_id)
	add_child(_model)

func launch_visual(item_id: String, start: Vector3, velocity: Vector3, world: WorldController, gravity := 0.0, radius := 0.0) -> void:
	add_to_group("gravity_projectiles")
	_visual_only = true
	_item = null
	_start = start
	_velocity = velocity
	_cur_velocity = velocity
	_homing_strength = 0.0
	_homing_range = ALCHEMICAL_FORCES.BASE_HOMING_RANGE
	_gravity_strength = gravity
	_radius = radius
	_world = world
	global_position = start
	_model = ItemMeshBuilder.build_item_visual(item_id)
	add_child(_model)

func _physics_process(delta: float) -> void:
	if not _visual_only and _item == null:
		return
	if _gravity_strength > 0.01 and is_inside_tree():
		ALCHEMICAL_FORCES.pull_nearby(get_tree(), global_position, maxf(_radius * 1.4, 3.6), 1.2 * _gravity_strength, delta, self, false, self)
	var end_time := minf(_time + delta, MAX_FLIGHT_TIME)
	var space := get_world_3d().direct_space_state
	var use_homing := not _visual_only and _homing_strength > 0.01
	var dv := gravity_motion.take()
	_cur_velocity += dv
	# Rebase the analytic arc at its current point; don't replay dv from launch.
	_velocity += dv
	_start -= dv * _time
	while _time < end_time:
		var dt := minf(STEP, end_time - _time)
		_time += dt
		var next: Vector3
		if use_homing:
			var horiz := Vector3(_cur_velocity.x, 0.0, _cur_velocity.z)
			var horiz_speed := horiz.length()
			if horiz_speed > 0.05 and is_inside_tree():
				var steered := ALCHEMICAL_FORCES.steer_homing_direction(get_tree(), global_position, horiz / horiz_speed, _homing_strength, dt, null, _homing_range)
				var steered_xz := Vector3(steered.x, 0.0, steered.z)
				if steered_xz.length_squared() > 0.0001:
					steered_xz = steered_xz.normalized() * horiz_speed
					_cur_velocity.x = steered_xz.x
					_cur_velocity.z = steered_xz.z
			_cur_velocity.y -= GameConfig.GRAVITY * dt
			next = global_position + _cur_velocity * dt
		else:
			next = point_at(_start, _velocity, _time)
		var hit := contact(space, _world, global_position, next)
		if not hit.is_empty():
			if bool(hit.get("water", false)) and is_inside_tree():
				get_tree().call_group("pond_wake", "add_splash", Vector3(hit.position.x, WorldController.WATER_LEVEL, hit.position.z), 0.90, 0.55)
			if _visual_only:
				queue_free()
			else:
				_shatter(hit.position)
			return
		global_position = next
	if _model != null:
		_model.rotation.z = _time * 8.0
	if _time >= MAX_FLIGHT_TIME:
		queue_free()

func _shatter(at: Vector3) -> void:
	var vessel := _item
	_item = null
	var units := vessel.get_contents_total_units()
	var effect_ctx := vessel.get_effect_context()
	var sample := vessel.take_sample(units)
	var wet_radius := 0.0
	var tint := Color.BLACK
	var effects := vessel.get_def().effects.duplicate()
	if units > 0.0:
		for id in sample:
			var liquid := ItemInstance.Mixture.substance(id)
			if liquid != null:
				tint += liquid.color * (float(sample[id]) / units)
		tint.a = 1.0
		var liquid_effects := InteractionResolver.dose_effects(sample, effect_ctx)
		for channel in liquid_effects:
			effects[channel] = float(effects.get(channel, 0.0)) + float(liquid_effects[channel])
		if InteractionResolver.concentration(liquid_effects, units, "wet") > 0.5:
			wet_radius = _radius
	var actor_eff := InteractionResolver.actor_effects(effects)
	if units > 0.0 or not actor_eff.is_empty():
		var area := Combustion.profile(sample, _radius, effects)
		Combustion.burst(self, at, actor_eff, area)
	var event := {"at": at, "tint": tint, "units": units}
	if is_inside_tree():
		var max_scale := max_dose_scale_for_capacity(vessel.get_channel_capacity())
		var raw_gust := float(effects.get(InteractionResolver.GUST, 0.0))
		var gust_strength := ALCHEMICAL_FORCES.vial_dose_scale(raw_gust, 1.5, max_scale)
		if gust_strength > 0.01:
			ALCHEMICAL_FORCES.apply_gust_burst(get_tree(), at, maxf(_radius * 1.6, 3.6), gust_strength, null, true)
		var raw_gravity := float(effects.get("gravity", 0.0))
		if raw_gravity > 0.0001:
			event.item_id = vessel.item_id
			event.gravity = raw_gravity
			event.splash_radius = _radius
			spawn_impact_well(get_parent(), event)
	if wet_radius > 0.0:
		event["wet_radius"] = wet_radius
	Combustion.play_vial_fx(get_tree(), event)
	get_tree().call_group("shared_enemy_network", "publish_vial_fx", event)
	queue_free()

# The throwing peer reports actual contact. A replica's predicted flight never
# spawns a second well or applies the splash dose again.
static func spawn_impact_well(parent: Node, event: Dictionary) -> void:
	var def := ItemDatabase.get_item(event.item_id)
	var max_scale := max_dose_scale_for_capacity(def.container_capacity)
	var gravity_scale := ALCHEMICAL_FORCES.vial_dose_scale(event.gravity, 1.5, max_scale)
	var dose_ratio := clampf(event.gravity / 3.0, 0.0, max_scale / 2.0)
	var well_radius := maxf(event.splash_radius * 1.8, 4.5) * lerpf(0.75, 1.25, minf(dose_ratio, 1.0)) * (1.0 + maxf(0.0, dose_ratio - 1.0) * 0.22)
	var well_strength := clampf(1.8 * gravity_scale, 0.3, 1.8 * max_scale)
	var well_duration := lerpf(1.2, 2.6, minf(dose_ratio, 1.0)) + maxf(0.0, dose_ratio - 1.0) * 0.75
	ALCHEMICAL_FORCES.spawn_gravity_well(parent, event.at, well_radius, well_strength, well_duration)
