extends SceneTree

const Fire := preload("res://scripts/world/giant_flame_flower.gd")
const Fixtures := preload("res://tests/test_giant_beetle.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var arena := Node3D.new()
	root.add_child(arena)
	var player := Fixtures.DummyPlayer.new()
	player.position.x = 7.0
	arena.add_child(player)
	DayNightController.current_daylight = 1.0
	var flower := Fire.new()
	arena.add_child(flower)
	flower.setup()
	var frames: Array[int] = []
	var current_frame := 0
	var apex := 0.0
	var shot: Fire.FirePellet
	for frame in 110:
		await physics_frame
		current_frame = frame
		for child in arena.get_children():
			if child is Fire.FirePellet:
				if shot == null:
					shot = child
				if child._time == 0.0:
					frames.append(frame)
		if shot != null:
			apex = maxf(apex, shot.position.y)
			if shot._time >= 0.75:
				break
	var ok := frames.size() == 3 and frames[2] - frames[0] in range(24, 29) and apex > 3.0
	print("Shot frames: ", frames, ", apex: ", apex)
	if shot != null:
		var radius := shot._marker.fill.mesh.get_aabb().size.x / 2.0
		player.position = shot._landing + Vector3.RIGHT * (radius - 0.02)
		var inside := shot._collect_splash_targets(shot._landing).has(player)
		player.position.x += 0.04
		var outside := shot._collect_splash_targets(shot._landing).has(player)
		print("Marker radius: ", radius, ", inside hit: ", inside, ", outside hit: ", outside)
		ok = ok and radius >= 1.75 and inside and not outside
	player.position = Vector3(7, 0, -2)
	player.velocity = Vector3.BACK * 2.0
	for frame in 120:
		player.move_and_slide()
		await physics_frame
		current_frame += 1
		if flower._remaining == 2:
			break
	var lead := 0.0
	for child in arena.get_children():
		if child is Fire.FirePellet and child._time == 0.0:
			lead = child._landing.z - player.position.z
	var gap := current_frame - frames[2] if frames.size() == 3 else -1
	print("Frames from third shot to next volley: ", gap, ", lead: ", lead)
	ok = ok and gap in range(104, 109) and lead > 2.0
	arena.free()
	quit(int(not ok))
