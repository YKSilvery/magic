extends SceneTree

const Chart := preload("res://scripts/ui/exploration_map.gd")

class Gate extends Node3D:
	var repaired := false
	var faded := false

	func is_repaired() -> bool:
		return repaired

	func is_operational() -> bool:
		return repaired and not faded

	func contains_player(subject: Node3D) -> bool:
		return global_position.distance_to(subject.global_position) < 1.0

var failures := 0
var selected: Array[Node3D] = []

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", label)
	failures += int(not ok)

func gate(parent: Node3D, x: float, repaired: bool) -> Gate:
	var node := Gate.new()
	parent.add_child(node)
	node.add_to_group("portal_ruins")
	node.position.x = x
	node.repaired = repaired
	return node

func click_chart(chart: Chart, target: Node3D) -> void:
	var location := chart._dial_point(target.global_position) * chart._ui_scale()
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = location
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		root.push_input(event, true)

func run() -> void:
	var world := WorldController.new()
	root.add_child(world)
	var region := Node3D.new()
	root.add_child(region)
	world.world_container = region
	world._current_def = WorldDefinition.create_world_a(1101)
	world._current_def.size_m = 200
	world.persistent_base = Node3D.new()
	region.add_child(world.persistent_base)
	world.persistent_base.position.z = 45
	var subject := Node3D.new()
	region.add_child(subject)
	var source := gate(region, 0, true)
	var broken := gate(region, 30, false)
	var destination := gate(region, 54, true)
	var chart := Chart.new()
	root.add_child(chart)
	chart.setup(world, subject)
	chart.show()
	await process_frame
	check(chart._get_tooltip(chart._dial_point(world.persistent_base.global_position) * chart._ui_scale()) == "基地", "Base marker visible through fog")
	subject.position = broken.position
	chart._process(0.0)
	subject.position = source.position
	chart._process(0.0)
	check(chart.is_portal_discovered(broken) and not chart.is_portal_discovered(destination), "Walking away keeps discovered gates and hides unexplored gates")
	check(chart._get_tooltip(chart._dial_point(broken.global_position) * chart._ui_scale()) == "破损传送门", "Broken marker follows world state")
	chart.portal_selected.connect(func(from, to): selected.append_array([from, to]))
	chart.open_portal_map(source)
	click_chart(chart, source)
	click_chart(chart, broken)
	click_chart(chart, destination)
	check(selected.is_empty(), "Clicking the source, broken gate or unexplored gate cannot teleport")
	broken.repaired = true
	broken.faded = true
	click_chart(chart, broken)
	check(selected.is_empty(), "Faded destinations stay unavailable")
	broken.faded = false
	click_chart(chart, broken)
	check(selected == [source, broken], "A discovered gate becomes selectable immediately after repair")
	chart.hide()
	chart.show()
	click_chart(chart, broken)
	check(selected.size() == 2, "Closing the map cancels travel before reopening it normally")
	chart.open_portal_map(source)
	subject.position = destination.position
	chart._process(0.0)
	check(not chart.visible, "Being knocked out of the portal cancels travel")
	subject.position = source.position
	chart.open_portal_map(source)
	source.free()
	chart._process(0.0)
	check(not chart.visible, "Removing the source cancels the pending selection")
	chart._start_chart(world._current_def)
	check(not chart.is_portal_discovered(broken), "Starting a new world resets gate discovery")
	quit(int(failures > 0))
