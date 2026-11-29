extends Node3D

const COMBUSTION := preload("res://scripts/interaction/combustion.gd")
const MIXTURE = preload("res://scripts/data/mixture.gd")
const SPEED := 24.0
const ANCIENT_SPEED := 32.0
const CORE_RADIUS := 0.15
const HIT_MASK := 1 | 2 | 4 | 16 | 128

var _caster: CollisionObject3D
var _effects: Dictionary = {}
var _speed := SPEED
var _direction: Vector3
var _remaining: float
var _fire := false
var _explosive := false
var _color := Color.WHITE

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
	return clampf(distance, 2.0, 40.0)

func launch(caster: CollisionObject3D, sample: Dictionary, start: Vector3, direction: Vector3, distance: float, ancient: bool) -> void:
	_effects = cast_effects(sample, ancient)
	var total := MIXTURE.total(sample)
	_color = Color(0.0, 0.0, 0.0)
	for id in sample:
		var definition := ItemDatabase.get_item(id)
		if definition != null:
			_color += definition.color * (float(sample[id]) / total)
	_fire = float(_effects.get("burning", 0.0)) > 0.0
	_explosive = _fire and float(_effects.get("damage_strength", 0.0)) >= total * COMBUSTION.EXPLOSION_THRESHOLD
	_color = Color("#ff883c") if _fire else _color.lerp(Color.WHITE, 0.22)
	_color.a = 1.0
	var speed := ANCIENT_SPEED if ancient else SPEED
	launch_visual(caster, start, direction, distance, _color, _fire, speed, _explosive)
	get_tree().call_group("network_wand", "send_wand_cast", start, direction, distance, _color, _fire, speed, _explosive)

static func cast_effects(sample: Dictionary, ancient: bool) -> Dictionary:
	var effects := InteractionResolver.dose_effects(sample, {})
	if ancient:
		var units := MIXTURE.total(sample)
		for channel in effects:
			var amount := float(effects[channel])
			var cap := units * GameConfig.SLIME_INITIAL_MASS if channel == "heal" else units
			effects[channel] = clampf(amount * 1.1, -cap, cap)
	return effects

func launch_visual(caster: CollisionObject3D, start: Vector3, direction: Vector3, distance: float, tint: Color, fire: bool, speed: float, explosive := false) -> void:
	_caster = caster
	_direction = direction
	_remaining = distance
	_color = tint
	_fire = fire
	_explosive = fire and explosive
	_speed = speed
	global_position = start
	var core := MeshInstance3D.new()
	core.mesh = _glow_mesh(CORE_RADIUS, _color)
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(core)
	if _fire:
		var trail := CPUParticles3D.new()
		trail.amount = 20
		trail.lifetime = 0.24
		trail.local_coords = false
		trail.gravity = Vector3.ZERO
		trail.scale_amount_min = 0.45
		trail.scale_amount_max = 1.2
		trail.mesh = _glow_mesh(0.09, Color("#ff5226"), true)
		var fade := Gradient.new()
		fade.colors = PackedColorArray([Color.WHITE, Color(0.9, 0.3, 0.15, 0.0)])
		trail.color_ramp = fade
		add_child(trail)

func _physics_process(delta: float) -> void:
	var step := minf(_remaining, _speed * delta)
	var end := global_position + _direction * step
	var query := PhysicsRayQueryParameters3D.create(global_position, end, HIT_MASK)
	query.hit_from_inside = true
	if is_instance_valid(_caster):
		query.exclude = [_caster.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		global_position = hit.position
		var target: Object = hit.collider
		if target.has_method("apply_interaction"):
			InteractionResolver.resolve(target, _effects, {"source": "法杖飞弹"})
		_finish()
		return
	global_position = end
	_remaining -= step
	if _remaining <= 0.0:
		_finish()

func _finish() -> void:
	if _explosive:
		get_tree().call_group("world_particles", "combustion_burst", global_position, 0.75, false)
		get_tree().call_group("impact_camera", "shake_impact_at", global_position, 0.45)
	queue_free()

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
