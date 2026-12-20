extends "res://scripts/world/enemy_projectile.gd"

const COMBUSTION := preload("res://scripts/interaction/combustion.gd")
const BOLT_SPEED := 7.2
const BOLT_RANGE := 8.5
const BOLT_DAMAGE := 12.0
const BOLT_BURNING := 0.42
const CORE_RADIUS := 0.16
const HIT_MASK := 1 | 2 | 4 | 16 | 128
const MAX_FALL_TIME := 3.5
const MIN_FALL_Y := -20.0
const FALL_GRAVITY := GameConfig.GRAVITY * 4.5
const FALL_HORIZ_DRAG := 3.2
const GROUND_BURN_RADIUS := 0.65

var _direction: Vector3 = Vector3.FORWARD
var _speed: float = BOLT_SPEED
var _remaining: float = BOLT_RANGE
var _falling: bool = false
var _fall_velocity: Vector3 = Vector3.ZERO
var _fall_time: float = 0.0
var _damage_strength: float = BOLT_DAMAGE / 100.0
var _burning: float = BOLT_BURNING
var _source_name: String = "晶能浮石"
var _core_mesh: MeshInstance3D = null
var _spin_phase: float = 0.0

func launch_visual(
	start: Vector3,
	direction: Vector3,
	speed: float = BOLT_SPEED,
	max_range: float = BOLT_RANGE
) -> void:
	launch(null, start, direction, 0.0, 0.0, speed, max_range, true)

func launch(
	caster: CollisionObject3D,
	start: Vector3,
	direction: Vector3,
	damage_points: float = BOLT_DAMAGE,
	burning: float = BOLT_BURNING,
	speed: float = BOLT_SPEED,
	max_range: float = BOLT_RANGE,
	visual_only := false
) -> void:
	setup_shot(caster, visual_only)
	_direction = direction.normalized() if direction.length_squared() > 0.000001 else Vector3.FORWARD
	_speed = maxf(0.1, speed)
	_remaining = maxf(0.1, max_range)
	_falling = false
	_fall_velocity = Vector3.ZERO
	_fall_time = 0.0
	_damage_strength = maxf(0.0, damage_points) / 100.0
	_burning = maxf(0.0, burning)
	global_position = start
	_build_visuals()

func get_direction() -> Vector3:
	return _direction

func _build_visuals() -> void:
	_core_mesh = MeshInstance3D.new()
	_core_mesh.name = "BoltCore"
	_core_mesh.mesh = _glow_sphere(CORE_RADIUS, Color("#ffae42"))
	_core_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_core_mesh)

	var inner := MeshInstance3D.new()
	inner.name = "BoltInnerCore"
	inner.mesh = _glow_sphere(CORE_RADIUS * 0.58, Color("#fff4c4"))
	inner.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_core_mesh.add_child(inner)

	var trail := CPUParticles3D.new()
	trail.name = "FireTrail"
	trail.amount = 22
	trail.lifetime = 0.28
	trail.local_coords = false
	trail.gravity = Vector3.ZERO
	trail.scale_amount_min = 0.45
	trail.scale_amount_max = 1.15
	trail.mesh = _glow_sphere(0.095, Color("#ff5b24"), true)
	var fade := Gradient.new()
	fade.colors = PackedColorArray([Color(1.0, 0.92, 0.65, 1.0), Color(0.95, 0.32, 0.12, 0.0)])
	trail.color_ramp = fade
	add_child(trail)

func _physics_process(delta: float) -> void:
	_spin_phase += delta * 9.0
	if _core_mesh != null:
		_core_mesh.rotation = Vector3(_spin_phase * 0.7, _spin_phase, 0.0)

	var start_pos := global_position
	var step := 0.0
	var end: Vector3
	if not _falling:
		_direction = gravity_motion.bend(_direction, _speed)
		step = minf(_remaining, _speed * delta)
		end = start_pos + _direction * step
	else:
		_fall_velocity += gravity_motion.take()
		_fall_time += delta
		var h_damp := exp(-FALL_HORIZ_DRAG * delta)
		_fall_velocity.x *= h_damp
		_fall_velocity.z *= h_damp
		_fall_velocity.y -= FALL_GRAVITY * delta
		end = start_pos + _fall_velocity * delta

	var hit := {}
	var world := get_world_3d()
	if world != null:
		hit = raycast_segment(world.direct_space_state, start_pos, end, HIT_MASK, true)

	var seg_end: Vector3 = hit.position if not hit.is_empty() else end
	var water_hit: Variant = _find_water_hit(start_pos, seg_end)
	if water_hit != null:
		_water_impact(water_hit)
		return

	if not hit.is_empty():
		global_position = hit.position
		var hit_target: Object = hit.collider
		var hit_actor := is_instance_valid(hit_target) and hit_target.has_method("apply_interaction")
		_apply_hit(hit_target)
		_finish(hit_actor)
		return

	global_position = end
	if not _falling:
		_remaining -= step
		if _remaining <= 0.0:
			_falling = true
			_fall_velocity = _direction * _speed
			_fall_time = 0.0
	else:
		if _fall_time >= MAX_FALL_TIME or global_position.y < MIN_FALL_Y:
			queue_free()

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
		tree.call_group("pond_wake", "add_splash", surface, 0.75)
		if _burning > 0.0:
			tree.call_group("world_particles", "water_quench_smoke", surface, 1.0)
		tree.call_group("world_particles", "wet_splash", surface, 0.55, 0.4)
	queue_free()

func _apply_hit(target: Object) -> void:
	if _visual_only or not is_instance_valid(target):
		return
	var effects := {
		InteractionResolver.DAMAGE_STRENGTH: _damage_strength,
		"burning": _burning,
	}
	var context := {"source": _source_name, "direct": true}
	if target is Node and target.is_in_group("network_players"):
		var network := get_tree().get_first_node_in_group("shared_enemy_network") if is_inside_tree() else null
		if network != null and network.has_method("strike_player"):
			network.strike_player(target, _damage_strength * 100.0, Vector3.ZERO, _source_name, {"burning": _burning})
			return
	if target.has_method("apply_interaction"):
		InteractionResolver.resolve(target, effects, context)

func _finish(hit_actor: bool) -> void:
	if is_inside_tree():
		if _burning > 0.0 and not _visual_only:
			if not hit_actor and get_world_3d() != null:
				COMBUSTION.burst(
					self,
					global_position,
					{"burning": _burning},
					{"radius": GROUND_BURN_RADIUS, "explosive": false, "burning": true},
					get_shooter()
				)
				get_tree().call_group("world_particles", "ember_ash", global_position, GROUND_BURN_RADIUS, 0.85)
			else:
				get_tree().call_group("world_particles", "combustion_burst", global_position, 0.36, false)
				get_tree().call_group("world_particles", "ember_ash", global_position, 0.45, 0.65)
			get_tree().call_group("impact_camera", "shake_impact_at", global_position, 0.18)
		else:
			get_tree().call_group("world_particles", "combustion_burst", global_position, 0.36, false)
			get_tree().call_group("impact_camera", "shake_impact_at", global_position, 0.18)
	queue_free()

static func _glow_sphere(radius: float, tint: Color, fading := false) -> SphereMesh:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = tint
	material.vertex_color_use_as_albedo = true
	if fading:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.render_priority = 3
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 8
	mesh.rings = 4
	mesh.material = material
	return mesh
