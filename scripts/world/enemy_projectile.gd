extends Node3D

# Enemy shots live under the world, so they can finish their flight after the
# shooter dies. Store shot parameters at launch and resolve the shooter only
# when excluding it from collision or splash.
var _shooter_ref: WeakRef
var _visual_only := false

func setup_shot(shooter: CollisionObject3D, visual_only: bool) -> void:
	_shooter_ref = weakref(shooter) if is_instance_valid(shooter) else null
	_visual_only = visual_only

func get_shooter() -> CollisionObject3D:
	return _shooter_ref.get_ref() as CollisionObject3D if _shooter_ref != null else null

func raycast_segment(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3, mask: int, hit_from_inside := false) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, to, mask)
	query.hit_from_inside = hit_from_inside
	var shooter := get_shooter()
	if shooter != null:
		query.exclude = [shooter.get_rid()]
	return space.intersect_ray(query)
