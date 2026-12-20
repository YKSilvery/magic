extends Node3D

const ArcWarning := preload("res://scripts/visual/ground_telegraph.gd")

# Enemy shots live under the world, so they can finish their flight after the
# shooter dies. Store shot parameters at launch and resolve the shooter only
# when excluding it from collision or splash.
var _shooter_ref: WeakRef
var _visual_only := false
var gravity_motion := AlchemicalForces.GravityMotion.new()

func setup_shot(shooter: CollisionObject3D, visual_only: bool) -> void:
	add_to_group("gravity_projectiles")
	_shooter_ref = weakref(shooter) if is_instance_valid(shooter) else null
	_visual_only = visual_only

func get_shooter() -> CollisionObject3D:
	return _shooter_ref.get_ref() as CollisionObject3D if _shooter_ref != null else null

# Reproject the warning onto the ground after a deflection. Only actual contact
# resolves the hit; the forecast assumes no further changes in velocity.
func update_arc_warning(marker: ArcWarning, world: Node, velocity: Vector3, gravity: float) -> float:
	var height := global_position.y - marker.ring.global_position.y
	var time_left := maxf(0.0, (velocity.y + sqrt(maxf(0.0, velocity.y * velocity.y + 2.0 * gravity * height))) / gravity)
	var point := global_position + velocity * time_left
	point.y = marker.ring.global_position.y
	marker.place(world, point)
	return time_left

func raycast_segment(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3, mask: int, hit_from_inside := false) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, to, mask)
	query.hit_from_inside = hit_from_inside
	var shooter := get_shooter()
	if shooter != null:
		query.exclude = [shooter.get_rid()]
	return space.intersect_ray(query)
