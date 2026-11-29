extends SceneTree

var failures := 0
var fixture := Node3D.new()
var player: PlayerController

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
	print("[PASS] " if ok else "[FAIL] ", label)

func _box(center: Vector3, size: Vector3, layer: int) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = layer
	body.collision_mask = 0
	body.position = center
	var shape := BoxShape3D.new()
	shape.size = size
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)
	fixture.add_child(body)

func _drop(id: String, at: Vector3) -> PhysicalItem:
	var item := PhysicalItem.new()
	item.position = at
	fixture.add_child(item)
	item.setup_raw(id, 1)
	return item

func _frames(count: int) -> void:
	for i in count:
		await physics_frame

func _run() -> void:
	root.add_child(fixture)
	_box(Vector3(2, -0.5, 0), Vector3(24, 1, 8), 1)
	for side in [-1, 1]:
		_box(Vector3(2, 0.75, side * 0.78), Vector3(18, 1.5, 0.12), 2)
	var region := NavigationRegion3D.new()
	var mesh := NavigationMesh.new()
	mesh.vertices = PackedVector3Array([Vector3(-7, 0, -0.6), Vector3(-7, 0, 0.6),
			Vector3(11, 0, 0.6), Vector3(11, 0, -0.6)])
	mesh.add_polygon(PackedInt32Array([0, 1, 2, 3]))
	region.navigation_mesh = mesh
	fixture.add_child(region)
	player = preload("res://scenes/player/player.tscn").instantiate()
	player.position = Vector3(-3, 0.08, 0)
	fixture.add_child(player)
	var stone := _drop("mat_pebble", Vector3(-1.4, 0.35, 0))
	for level in 2:
		for row in 3:
			for column in 3:
				var id := "mat_wood" if column == 0 else "mat_pebble"
				_drop(id, Vector3(1.0 + column * 0.34, 0.3 + level * 0.35, (row - 1) * 0.32))
	await _frames(90)
	var start_y := player.position.y
	var stone_start := stone.position
	var max_lift := 0.0
	var drop_contacts := 0
	player.command_move_to(Vector3(6, 0, 0))
	for i in 180:
		await physics_frame
		max_lift = maxf(max_lift, player.position.y - start_y)
		for j in player.get_slide_collision_count():
			if player.get_slide_collision(j).get_collider() is PhysicalItem:
				drop_contacts += 1
	_check(player.position.distance_to(Vector3(6, start_y, 0)) < 0.32, "One move command crosses the loose pile in a narrow passage")
	_check(max_lift < 0.06 and drop_contacts == 0, "Debris never lifts or blocks walking (rise %.3f m, contacts %d)" % [max_lift, drop_contacts])
	_check(stone.position.distance_to(stone_start) > 0.12, "Walking still nudges the loose stone")

	player.reset_position(Vector3(-4, 0.04, 0))
	await _frames(45)
	var rest := player.position
	for i in 5:
		_drop("mat_pebble", rest + Vector3(0.03 * i, 0.18, 0))
	var max_shift := 0.0
	for i in 75:
		await physics_frame
		max_shift = maxf(max_shift, player.position.distance_to(rest))
	_check(max_shift < 0.04 and player.is_on_floor(), "Drops spawning at the feet of an idle Slime cause no recoil (%.3f m)" % max_shift)

	for debris in get_nodes_in_group("physical_items"):
		debris.queue_free()
	await _frames(2)
	var travel: Array[float] = []
	for id in ["simple_workbench", "advanced_platform"]:
		player.reset_position(Vector3(5, 0.04, 0))
		await _frames(10)
		var bench := _drop(id, Vector3(8, 0.65, 0))
		await _frames(80)
		var origin := bench.position
		player.reset_position(Vector3(origin.x - bench.get_world_aabb().size.x * 0.5 - 0.62, start_y, origin.z))
		await _frames(5)
		player.command_move_to(Vector3(11, 0, 0))
		await _frames(36)
		travel.append(bench.position.x - origin.x)
		print("Station push %s: %.2f m" % [id, travel[-1]])
		bench.free()
	_check(travel[0] > travel[1] and travel[1] > 0.02, "Both stations can be pushed and the heavier platform moves less in the same time")
	player.reset_position(Vector3(-4, 0.04, 0))
	await _frames(10)
	var stats := SlimeStats.new()
	var inventory := Inventory.new()
	var interaction := InteractionController.new()
	var warp := WarpController.new()
	for node in [stats, inventory, interaction, warp]:
		fixture.add_child(node)
	inventory.setup(stats)
	player.setup(stats, inventory, null)
	interaction.setup(player, stats, inventory, null, warp, null, null)
	var target := _drop("mat_pebble", Vector3(-6.6, 0.35, 0))
	await _frames(45)
	var ray := PhysicsRayQueryParameters3D.create(target.position + Vector3.UP, target.position + Vector3.DOWN, 1 << 4)
	var selected := player.get_world_3d().direct_space_state.intersect_ray(ray)
	_check(selected.get("collider") == target, "A settled stone is still selectable")
	player.command_interact_with(selected.get("collider"))
	await _frames(90)
	_check(inventory.get_item_count("mat_pebble") == 1 and not is_instance_valid(target), "Approaching and picking up the stone transfers it once")
	fixture.free()
	quit(1 if failures else 0)
