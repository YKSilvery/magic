extends SceneTree

const Chart := preload("res://scripts/ui/exploration_map.gd")
var chart := Chart.new()
var failed := false
var alerts := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	failed = failed or not ok
	print("PASS " if ok else "FAIL ", label)

func button(index: MouseButton, pos: Vector2, down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = index
	event.position = pos
	event.pressed = down
	chart._gui_input(event)

func click(index: MouseButton, pos: Vector2) -> void:
	button(index, pos, true)
	button(index, pos, false)

func move(pos: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pos
	chart._gui_input(event)

func run() -> void:
	var world := WorldController.new()
	root.add_child(world)
	root.add_child(chart)
	chart.setup(world, null)
	chart.setup_tutorial_chart(600.0)
	chart.show()
	await process_frame
	chart.local_waypoint_changed.connect(func(_on, _pos, _color): alerts += 1)
	var center := chart._dial_center() * chart._ui_scale()
	var start := center + Vector2(24, -28) * chart._ui_scale()
	var finish := center + Vector2(96, 24) * chart._ui_scale()
	chart._swatches[1].pressed.emit()
	button(MOUSE_BUTTON_LEFT, start, true)
	move((start + finish) * 0.5)
	move(finish)
	button(MOUSE_BUTTON_LEFT, finish, false)
	click(MOUSE_BUTTON_LEFT, center)
	var saved := chart.serialize_notes()
	check(saved.size() == 2 and saved[0].size() == 7 and saved[0][0] == 1 and saved[1].size() == 3, "Draw colored stroke and dot")
	check(alerts == 0 and not chart.has_local_waypoint(), "Ink never drives the compass")
	if saved.size() < 2:
		quit(1)
		return
	var mid := chart._dial_to_world_xz((start + finish) * 0.5)
	button(MOUSE_BUTTON_WHEEL_UP, center, true)
	check(chart.get_zoom() > 1.0, "Zoom in pen mode")
	chart.set_zoom_at(4.0, center)
	button(MOUSE_BUTTON_MIDDLE, center, true)
	move(center - Vector2(100, 0))
	button(MOUSE_BUTTON_MIDDLE, center - Vector2(100, 0), false)
	check(not chart.get_pan_offset().is_zero_approx() and chart.serialize_notes() == saved, "Panning keeps the original world coordinates")
	chart._modes[Chart.MapTool.ERASE].pressed.emit()
	click(MOUSE_BUTTON_LEFT, chart._dial_point(Vector3(mid.x, 0, mid.y)) * chart._ui_scale())
	check(chart.serialize_notes().size() == 1 and chart.serialize_notes()[0] == saved[1], "Erase only the pointed stroke at maximum zoom")
	chart._undo_btn.pressed.emit()
	check(chart.serialize_notes() == saved, "Undo erasure")
	chart._select_ink(2)
	click(MOUSE_BUTTON_RIGHT, start)
	click(MOUSE_BUTTON_RIGHT, finish)
	check(alerts == 2 and chart._collect_waypoints().size() == 1 and chart.get_local_waypoint_xz().is_equal_approx(chart._dial_to_world_xz(finish)), "Right click replaces the one local destination")
	click(MOUSE_BUTTON_RIGHT, finish)
	check(not chart.has_local_waypoint() and chart.serialize_notes() == saved, "Clear navigation without losing ink")
	click(MOUSE_BUTTON_LEFT, chart._reset_button_rect().get_center() * chart._ui_scale())
	check(chart.get_zoom() == 1.0 and chart.serialize_notes() == saved, "Reset view button works while drawing")
	chart.hide()
	chart.show()
	check(chart.serialize_notes() == saved and chart._tool == Chart.MapTool.PAN, "Close and reopen in pan mode with notes")
	chart._select_ink(0)
	button(MOUSE_BUTTON_LEFT, start, true)
	move(Vector2.ZERO)
	move(center)
	button(MOUSE_BUTTON_LEFT, center, false)
	check(chart.serialize_notes().back().size() == 3, "No connecting line across a dial exit")
	chart._undo_ink()
	chart.hide()
	chart._start_chart(WorldDefinition.create_world_a(123456))
	chart.show()
	check(chart.serialize_notes().is_empty() and not chart._ink.can_undo(), "New chart clears drawing and undo history")
	chart.restore_notes(saved)
	var manager := SaveManager.new()
	var state: Dictionary = JSON.parse_string(JSON.stringify(manager.serialize_exploration_map(chart)))
	chart.restore_notes([])
	manager.restore_exploration_map(chart, world, state)
	check(chart.serialize_notes() == saved and chart._explored_count == 0, "Notes round trip through save JSON without uncovering fog")
	chart._chart.set_pixel(384, 384, Color.WHITE)
	state = JSON.parse_string(JSON.stringify(manager.serialize_exploration_map(chart)))
	chart.restore_notes([])
	manager.restore_exploration_map(chart, world, state)
	check(chart.serialize_notes() == saved and chart._explored_count == 1, "Exploration mask and ink survive the same save")
	state.erase("notes")
	manager.restore_exploration_map(chart, world, state)
	check(chart.serialize_notes().is_empty(), "Legacy chart with no notes")
	chart.hide()
	chart.open_remote_portal_map()
	click(MOUSE_BUTTON_LEFT, center)
	check(not chart._ink_bar.visible and chart.serialize_notes().is_empty(), "Portal selection stays separate")
	quit(int(failed))
