extends SceneTree

const Altar := preload("res://scripts/world/cognition_altar.gd")
const Research := preload("res://scripts/ui/research_panel.gd")
const Distiller := preload("res://scripts/ui/distiller_ui.gd")
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	failures += int(not ok)
	print("[PASS] " if ok else "[FAIL] ", message)

func settle(label: String) -> void:
	for i in (2 if DisplayServer.get_name() == "headless" else 18):
		await process_frame
	if DisplayServer.get_name() != "headless" and OS.has_environment("STATION_CAPTURE_DIR"):
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(OS.get_environment("STATION_CAPTURE_DIR").path_join(label + ".png"))

func run() -> void:
	var stats := SlimeStats.new()
	var inv := Inventory.new()
	var ui := InventoryUI.new()
	var panel := Research.new()
	var distiller := Distiller.new()
	var altar := Altar.new()
	var player := Node3D.new()
	var station := PhysicalItem.new()
	station.setup_raw("distiller", 1)
	station.freeze = true
	for node in [stats, inv, player, altar, station, ui, panel, distiller]:
		root.add_child(node)
	inv.setup(stats)
	ui.setup(stats, inv, null)
	distiller.setup(inv)
	ui.attach_station("research", panel)
	ui.attach_station("distiller", distiller)
	inv.add_item("mod_extend", 1)
	inv.add_item("cognition_crystal", 2)
	inv.add_item("mat_metal", 2)
	inv.add_item("glass_vial", 1)
	inv.add_item("pipe_cross", 1)
	ui.open_station("research", altar, player)
	await settle("altar_empty")
	check(ui._left_panel.is_visible_in_tree() and panel.is_visible_in_tree() and not ui._details_view.visible, "Backpack and altar share one workspace")
	ui._grid_widget.item_dropped_at.emit({"inst": inv.stacks[1]}, panel._crystal.get_global_rect().get_center())
	ui._grid_widget.item_dropped_at.emit({"inst": inv.stacks[4]}, panel._source.get_global_rect().get_center())
	check(panel._submit.disabled and panel._selected.is_empty() and inv.get_item_count("pipe_cross") == 1
			and "不可转换" in panel._message.text, "Dragging a cross pipe cannot fill the altar slot")
	ui._grid_widget.item_clicked.emit({"inst": inv.stacks[0]})
	check(not panel._submit.disabled and inv.get_item_count("mod_extend") == 1 and inv.get_item_count("cognition_crystal") == 2, "Click and drag stage both inputs without spending them")
	await settle("altar_ready")
	panel._submit.pressed.emit()
	await settle("altar_pick")
	var choices := inv.get_module_exchange_choices()
	check(choices.size() == 3 and panel._submit.disabled and inv.get_item_count("cognition_crystal") == 1, "Converting spends one unit and blocks rerolling")
	if choices.size() != 3:
		quit(1)
		return
	var shift := InputEventKey.new()
	shift.keycode = KEY_SHIFT
	shift.pressed = true
	Input.parse_input_event(shift)
	panel._outputs[1].mouse_entered.emit()
	await settle("altar_shift")
	check(panel._tooltip.is_visible_in_tree() and panel._tooltip._body_lbl.get_parsed_text().contains("默认接口") and panel._tooltip._title_lbl.get_parsed_text().contains(ItemDatabase.get_item(choices[1]).display_name), "Shift displays the hovered candidate's module properties")
	shift.pressed = false
	Input.parse_input_event(shift)
	panel._outputs[1].mouse_exited.emit()
	ui.return_to_details()
	ui.open_station("research", altar, player)
	check(panel._choices == choices and panel._outputs[1].icon != null, "Reopening shows the same paid choices")
	panel._outputs[1].pressed.emit()
	check(inv.get_item_count(choices[1]) == 1 and inv.get_item_count(choices[0]) == 0 and inv.get_item_count(choices[2]) == 0 and inv.get_module_exchange_choices().is_empty(), "Clicking an output grants only that module")
	for stack in inv.stacks:
		if stack.item_id in ["mat_metal", "cognition_crystal"]:
			ui._grid_widget.item_right_clicked.emit({"inst": stack})
	panel._submit.pressed.emit()
	check(panel._submit.disabled and inv.get_item_count("mat_metal") == 2 and inv.get_item_count("cognition_crystal") == 1,
			"Quick insert cannot offer raw materials to the altar")
	ui.open_station("distiller", station, player)
	await settle("distiller_empty")
	check(distiller.is_visible_in_tree() and not panel.visible and ui._left_panel.is_visible_in_tree(), "Distiller reuses the same backpack")
	var liquid := ItemInstance.new("glass_vial")
	liquid.add_to_container("potion_heal", 2.0)
	var fuel := ItemInstance.new("glass_vial")
	fuel.add_to_container("fuel", 2.0)
	inv.add_instance(liquid)
	inv.add_instance(fuel)
	ui._grid_widget.item_clicked.emit({"inst": liquid})
	ui._grid_widget.item_dropped_at.emit({"inst": fuel}, distiller._fuel_slot.get_global_rect().get_center())
	check(station.is_distilling() and not distiller.get_displayed_channels().is_empty(), "Clicking medicine and dragging fuel starts distillation")
	await settle("distiller_active")
	distiller._liquid_slot.mouse_entered.emit()
	check(not distiller._item_tooltip._notes.visible and "恢复[/color]" in distiller._item_tooltip._properties_lbl.text, "Distiller highlights current contents without expanding notes")
	distiller._liquid_slot.mouse_exited.emit()
	distiller._effects.get_child(0).mouse_entered.emit()
	await settle("distiller_row")
	check(distiller._item_tooltip.visible and not distiller._item_tooltip._notes.visible, "Concentration row stays compact without Shift")
	shift.pressed = true
	Input.parse_input_event(shift)
	await settle("distiller_terms")
	check(distiller._item_tooltip._notes.ids.has("recovery") and distiller._item_tooltip.visible, "Live concentration rows share the glossary")
	shift.pressed = false
	Input.parse_input_event(shift)
	distiller._effects.get_child(0).mouse_exited.emit()
	ui.return_to_details()
	check(station.step_distillation(0.5) and station.get_distiller_liquid().get_contents_total_units() < 2.0, "Distillation continues outside the workspace")
	ui.open_station("distiller", station, player)
	distiller._liquid_slot.pressed.emit()
	distiller._fuel_slot.pressed.emit()
	check(station.get_distiller_liquid() == null and station.get_distiller_fuel() == null and inv.get_item_count("glass_vial") == 3, "Retrieving both vessels restores them to the backpack")
	station.queue_free()
	for i in 3:
		await process_frame
	check(ui.get_right_mode() == "details", "Removing the station returns to details")
	quit(int(failures > 0))
