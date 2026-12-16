extends SceneTree

class Pond extends WorldController:
	func get_water_depth_at(pos: Vector3) -> float:
		return 3.0 if pos.x >= 0.0 else 0.0

var stage := Node3D.new()
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func drop(item: ItemInstance, at: Vector3) -> PhysicalItem:
	var loose := PhysicalItem.new()
	stage.add_child(loose)
	loose.setup_from_instance(item)
	loose.position = at
	return loose

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)

func run() -> void:
	root.add_child(stage)
	var water := Pond.new()
	stage.add_child(water)
	var bed := StaticBody3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(50, 1, 15)
	var collider := CollisionShape3D.new()
	collider.shape = box
	bed.position.y = -3.6
	bed.add_child(collider)
	stage.add_child(bed)
	var bench := drop(ItemInstance.new("simple_workbench"), Vector3(14, -1.8, 0))
	var platform := drop(ItemInstance.new("advanced_platform"), Vector3(16, -1.8, 0))
	var fruit := drop(ItemInstance.new("mat_bubble_fruit"), Vector3(1, -1.8, 0))
	var stone := drop(ItemInstance.new("mat_pebble"), Vector3(3, 1.0, 0))
	var wood := drop(ItemInstance.new("mat_wood"), Vector3(5, -1.8, 0))
	var dry := drop(ItemInstance.new("mat_wood"), Vector3(-3, 1.0, 0))
	var glass := drop(ItemInstance.new("glass_vial"), Vector3(7, 1.0, 0))
	# Empty glass automatically takes on pond water. A full low-density
	# solution keeps its composition, allowing a like-for-like buoyancy test.
	var light := drop(ItemInstance.new("glass_vial", 1, 100, ItemInstance.Mixture.solution({"agility": 0.2}, 3.0, 0.2)), Vector3(19, 1.0, 0))
	var full := drop(ItemInstance.new("glass_vial", 1, 100, {"gel_paste": 3.0}), Vector3(9, 1.0, 0))
	var stack := drop(ItemInstance.new("mat_bubble_fruit", 3), Vector3(11, -1.8, 0))
	check(fruit._base_half_extents.y * 2.0 >= 0.20, "The visible single fruit and its collider are at least 20 cm tall")
	for i in 120:
		await physics_frame
	var rise := fruit.position.y + 1.8
	check(rise > 0.03 and rise < 0.8 and wood.position.y > fruit.position.y + 0.6, "Fruit rises slowly and wood rises faster (fruit rise %.3f)" % rise)
	check(absf(fruit.position.y - stack.position.y) < 0.05, "Stacking fruit preserves its density")
	for i in 1000:
		await physics_frame
	check(stone.position.y < -2.8 and dry.position.y < -2.6, "Stone sinks, and dry land below sea level applies no buoyancy")
	check(wood.position.y > -0.45 and absf(wood.linear_velocity.y) < 0.10, "Wood reaches stable flotation")
	check(glass.contents == {"water": 3.0} and glass.position.y < -2.7, "An empty bottle fills with ordinary water and sinks")
	check(light.position.y > -0.4 and full.position.y < -2.7, "The same bottle floats or sinks according to actual contents")
	check(fruit.position.y > -0.6 and is_equal_approx(fruit.mass, 0.35), "Fruit approaches the surface without a change in gameplay mass")
	check(bench.position.y > -0.6 and platform.position.y < -2.5, "A wooden station floats and the metal platform settles on the bed")
	stage.free()
	quit(int(failures > 0))
