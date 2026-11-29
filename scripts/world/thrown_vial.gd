extends Node3D

const STEP := 1.0 / 30.0
const MAX_FLIGHT_TIME := 4.0
const HIT_MASK := 1 | 2 | 128

var _start: Vector3
var _velocity: Vector3
var _time := 0.0
var _item: ItemInstance
var _world: WorldController
var _model: Node3D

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
			return {"position": surface, "normal": Vector3.UP}
	return hit

func launch(item: ItemInstance, start: Vector3, velocity: Vector3, world: WorldController) -> void:
	_item = item
	_start = start
	_velocity = velocity
	_world = world
	global_position = start
	_model = ItemMeshBuilder.build_item_visual(item.item_id)
	add_child(_model)

func _physics_process(delta: float) -> void:
	if _item == null:
		return
	var end_time := minf(_time + delta, MAX_FLIGHT_TIME)
	var space := get_world_3d().direct_space_state
	while _time < end_time:
		_time = minf(_time + STEP, end_time)
		var next := point_at(_start, _velocity, _time)
		var hit := contact(space, _world, global_position, next)
		if not hit.is_empty():
			_shatter(hit.position)
			return
		global_position = next
	_model.rotation.z = _time * 8.0
	if _time >= MAX_FLIGHT_TIME:
		queue_free()

func _shatter(at: Vector3) -> void:
	var vessel := _item
	_item = null
	var radius := vessel.get_def().shatter_radius
	var units := vessel.get_contents_total_units()
	var sample := vessel.take_sample(units)
	var tint := Color.BLACK
	if units > 0.0:
		for id in sample:
			tint += ItemDatabase.get_item(id).color * (float(sample[id]) / units)
		tint.a = 1.0
		var area := SphereShape3D.new()
		area.radius = radius
		var query := PhysicsShapeQueryParameters3D.new()
		query.shape = area
		query.transform.origin = at
		query.collision_mask = 4 | 128
		var touched := {}
		for collision in get_world_3d().direct_space_state.intersect_shape(query, 128):
			var actor: Object = collision.collider
			if not touched.has(actor) and actor.has_method("apply_interaction"):
				touched[actor] = true
				InteractionResolver.apply_sample(actor, sample, 1.0, {"source": "药瓶溅射"})
	get_tree().call_group("world_particles", "vial_shatter", at, tint, units)
	queue_free()
