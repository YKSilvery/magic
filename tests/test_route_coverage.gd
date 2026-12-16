extends SceneTree

const Planner = preload("res://scripts/world/exploration_planner.gd")
const Field = preload("res://scripts/world/route_coverage.gd")
const Catalog = preload("res://scripts/world/exploration_catalog.gd")

var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)


func _initialize() -> void:
	var empty := Node3D.new()
	var nodes: Array[Dictionary] = [
		{"pos2d": Vector2(20, 0), "parent_id": -1},
		{"pos2d": Vector2(60, 0), "parent_id": 0},
		{"pos2d": Vector2(100, 0), "parent_id": 1},
		{"pos2d": Vector2(60, 20), "parent_id": 1},
	]
	var edges: Array[Dictionary] = []
	for i in range(1, nodes.size()):
		var parent: int = nodes[i].parent_id
		edges.append({"from": nodes[parent].pos2d, "to": nodes[i].pos2d, "from_id": parent, "to_id": i})
	var ids: Array[int] = [0, 1, 2]
	var field := Field.new(81, 352.0, nodes, edges, ids, empty, empty)
	field._measure_gaps()
	check(field._after[0] == 80.0, "Longest continuation across a fork must not sum both branches")
	check(field._before[-1] == 60.0, "Short branch must inherit the shared approach")
	field.cover(Vector2(80, 0))
	field._measure_gaps()
	check(field._after[0] == 60.0, "A new site should shift pressure to the unserved branch")
	check(field._before[-1] == 60.0, "Distant branch was affected")
	check(field._before[14] == 0 and field._after[14] == 0, "Covered interval must interrupt the gap")
	check(field.depth(Vector2(80, 0), 80) < field.depth(Vector2(80, 0), 110), "Longer routes should raise depth")
	check(field.depth(Vector2(80, 0), 250) < field.depth(Vector2(150, 0), 150), "Detour bonus must stay bounded")
	check(not Catalog.is_site("unknown") and not Catalog.is_site("mat_wood") and Catalog.is_site("mat_metal"), "Category rules")
	for table in [Catalog.ROAD, Catalog.DETOUR]:
		var total := Vector2.ZERO
		for kind in table:
			check(Catalog.FAMILY.has(kind), "Unclassified resource " + kind)
			var weights: Vector2 = table[kind]
			check(weights.x > 0 and weights.y > 0, "A resource became depth-locked")
			total += weights
		check(total == Vector2(100,100), "Invalid distribution at depth endpoints")
	# A cache may move only between eligible lamps. The branch at (60, 0)
	# has one covered child. A lamp on its sibling branch cannot borrow it.
	for i in nodes.size():
		nodes[i].children = [1] if i == 0 else ([2, 3] if i == 1 else [])
		nodes[i].depth = mini(2, i)
		nodes[i].variant = ["normal", "cache", "swift", "vital"][i]
	check(field.lamp_links(nodes, 1) > 0 and field.lamp_links(nodes, 3) == 0, "Links respect graph direction")
	var chest := Planner.Chest.new()
	chest.position = Vector3(40, 0, 0)
	empty.add_child(chest)
	var planner := Planner.new(81, 352.0, nodes, edges, empty)
	check(planner._field._nearest[4] > Field.REACH, "A chest cannot fill an enemy gap")
	planner.register(Vector2(92, 0))
	check(planner.weight(Vector2(88, 0)) == 0.0, "No stacking new grass enemies")
	check(Planner.depth_weight(50, 350) < Planner.depth_weight(320, 350), "Rim favours higher density")
	planner.distribute_caches(nodes, 81)
	check(planner._field._nearest[4] < Field.REACH, "Chests still count when distributing rewards")
	check([nodes[0].variant, nodes[1].variant].count("cache") == 1, "Opening cache budget preserved")
	check(nodes[2].variant == "swift" and nodes[3].variant == "vital", "Other variants remain fixed")
	empty.free()
	print("Route coverage failures: ", failures)
	quit(int(failures > 0))
