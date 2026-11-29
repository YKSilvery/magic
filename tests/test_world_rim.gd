extends SceneTree

var failures := 0
func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", message)
	failures += int(not ok)

func run() -> void:
	var parent := Node3D.new()
	root.add_child(parent)
	var gen := BiomeWorldGenerator.new()
	gen.configure(WorldDefinition.create_world_a(779340),779340)
	var world := gen.build_world_sync(parent,null,false)
	await physics_frame
	await physics_frame
	var rim := gen.turf_map.rim
	var wall := world.get_node("CircularBoundary")
	var space := parent.get_world_3d().direct_space_state
	var counts := {}
	var sides_ok := true
	var ray_hits := true
	var drop_clear := true
	for i in range(0,rim.segments.size(),2):
		var a := rim.segments[i]
		var b := rim.segments[i+1]
		counts[a] = int(counts.get(a, 0)) + 1
		counts[b] = int(counts.get(b, 0)) + 1
		var mid := (a+b)*0.5
		var outward := Vector2(b.y-a.y,a.x-b.x).normalized()
		var inside := mid - outward*0.10
		var outside := mid + outward*0.10
		sides_ok = sides_ok and rim.contains(inside) and not rim.contains(outside)
		if i % 30 != 0:
			continue
		var from := Vector3(inside.x, 1.0, inside.y)
		var to := Vector3(outside.x, 1.0, outside.y)
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 2))
		ray_hits = ray_hits and not hit.is_empty() and hit.collider == wall
		for p: Vector2 in [inside, outside]:
			var high := Vector3(p.x, 5, p.y)
			var ground := space.intersect_ray(PhysicsRayQueryParameters3D.create(high, high + Vector3.DOWN * 12, 1))
			ray_hits = ray_hits and (ground.is_empty() == (p == outside))
		var drop := rim.inset_point(outside, 0.55)
		drop_clear = drop_clear and rim.contains(drop)
		for j in range(0, rim.segments.size(),2):
			var v := Geometry2D.get_closest_point_to_segment(drop,rim.segments[j],rim.segments[j+1])
			drop_clear = drop_clear and v.distance_to(drop) > 0.545
	check(counts.values().all(func(n):return n == 2), "Deformed half-tile edges form a closed boundary without gaps or branches")
	check(sides_ok, "Every segment separates playable land from empty space")
	check(ray_hits, "Real terrain and air-wall ray hits agree on outer and inner corners")
	check(drop_clear, "Dropped items keep their full footprint inside the irregular boundary")
	var old := rim.segments.duplicate()
	rim.generate(WorldDefinition.WORLD_RADIUS,gen.turf_map.grid_res,779341)
	check(rim.segments != old, "A different seed changes the outline")
	rim.generate(WorldDefinition.WORLD_RADIUS,gen.turf_map.grid_res,779340)
	check(rim.segments == old, "Replaying a seed restores the exact outline")
	parent.free()
	quit(int(failures != 0))
