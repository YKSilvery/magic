extends SceneTree

const LiquidAmountDialog = preload("res://scripts/ui/liquid_amount_dialog.gd")
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, description: String) -> void:
	print("PASS " if ok else "FAIL ", description)
	failures += int(not ok)

func run() -> void:
	var host := Control.new()
	root.add_child(host)
	var dialog := LiquidAmountDialog.new()
	host.add_child(dialog)
	var stats := SlimeStats.new()
	var inventory := Inventory.new()
	inventory.setup(stats)
	var source := ItemInstance.new("glass_vial", 1, 100.0, {"potion_heal": 0.75, "potion_jump": 0.25})
	var wand := ItemInstance.new("simple_wand", 1, 100.0, {"potion_heal": 1.625})
	var recipient := ItemInstance.new("wood_bowl")
	for item in [source, wand, recipient]:
		inventory.add_instance(item)
	check(inventory.get_pour_targets(source).has(wand) and not inventory.get_containers().has(wand),
		"Weapon is an incoming pour target outside the generic container list")
	var charge := func(units: float): inventory.transfer_contents(source, wand, units)
	# Use a roomy weapon to exercise moving across a full unit into the final fraction.
	var roomy := ItemInstance.new("ancient_wand")
	var flask := ItemInstance.new("glass_vial", 1, 100.0, {"potion_heal": 2.375})
	dialog.choose(flask, roomy, 2.375, func(_units: float): pass)
	await process_frame
	var location := dialog._charge.get_global_rect().position
	var drag_click := InputEventMouseButton.new()
	drag_click.button_index = MOUSE_BUTTON_LEFT
	drag_click.position = location + Vector2(6, 15)
	drag_click.pressed = true
	dialog.push_input(drag_click)
	var motion := InputEventMouseMotion.new()
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	motion.position = location + Vector2(62, 15)
	dialog.push_input(motion)
	check(is_equal_approx(dialog._charge.value, 0.56), "Mouse drag selects a fraction inside the first cell")
	motion.position = location + Vector2(155, 15)
	dialog.push_input(motion)
	check(is_equal_approx(dialog._charge.value, 1.49), "Mouse drag crosses the one-unit tick continuously")
	motion.position = location + Vector2(270, 15)
	dialog.push_input(motion)
	check(dialog._charge.value == 2.375, "Mouse drag into the last cell includes the fractional remainder")
	motion.position = location + Vector2(56, 15)
	dialog.push_input(motion)
	check(is_equal_approx(dialog._charge.value, 0.5), "Dragging back selects half a unit")
	drag_click.pressed = false
	drag_click.position = motion.position
	dialog.push_input(drag_click)
	dialog.canceled.emit()
	dialog.hide()
	dialog.choose(source, wand, 0.375, charge)
	await process_frame
	check(dialog._charge.visible and dialog._charge.has_focus(),
		"Weapon opens the segmented slider with focus")
	var track := dialog._charge
	check(track.max_value == 3.0 and track._filled == 1.0 and track._selectable == 0.375,
		"Slider spans source capacity and respects the fractional target limit")
	track.value = 0.0
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = track.get_global_rect().position + Vector2(220, 15)
	click.pressed = true
	dialog.push_input(click)
	click.pressed = false
	dialog.push_input(click)
	check(track.value == 0.375, "Clicking empty cells cannot select beyond the target limit")
	track.value = 0.0
	check(dialog.get_ok_button().disabled, "Zero charge cannot be submitted")
	track.value = 0.125
	dialog.confirmed.emit()
	check(is_equal_approx(float(wand.contents.potion_jump), 0.03125)
		and is_equal_approx(source.get_contents_total_units(), 0.875),
		"Confirming a fractional selection transfers the source mixture proportionally")
	dialog.choose(source, wand, 0.25, charge)
	dialog.canceled.emit()
	dialog.hide()
	check(is_equal_approx(wand.get_contents_total_units(), 1.75), "Cancel preserves charge")
	dialog.choose(source, recipient, 0.5, func(_units: float): pass)
	check(track.visible and track._selectable == 0.5, "Bottle transfers use the same slider")
	dialog.hide()
	var wand_index := inventory.stacks.find(wand)
	check(inventory.get_pour_targets(wand).is_empty() and not inventory.use_item_at(wand_index).ok
		and not inventory.empty_container_at(wand_index), "Inventory cannot pour, drink, or empty weapon charge")
	wand.empty_container()
	check(wand.take_sample(1.0).is_empty() and wand.transfer_to(recipient, 1.0).is_empty()
		and wand.get_contents_total_units() == 1.75, "Generic instance operations preserve weapon charge")
	inventory.equip_to_main_hand_from_stack(wand_index)
	check(inventory.use_main_hand_item().ok == false and not inventory.take_wand_dose().is_empty()
		and is_equal_approx(wand.get_contents_total_units(), 1.65), "A held weapon can spend charge through casting")
	inventory.equip_to_main_hand_from_stack(inventory.stacks.find(source))
	check(inventory.main_hand_item == source and inventory.get_pour_targets(source).has(wand)
		and not inventory.transfer_contents(source, wand, 0.125).is_empty(),
		"A held bottle can charge an owned backpack weapon")
	var backpack := InventoryUI.new()
	host.add_child(backpack)
	backpack.setup(stats, inventory, null)
	backpack.show()
	backpack._rebuild_action_buttons(backpack._build_main_hand_info(source))
	var weapon_menu: MenuButton = null
	for button in backpack._actions_box.get_children():
		if button is MenuButton:
			weapon_menu = button
	check(weapon_menu != null and weapon_menu.get_popup().item_count == 2,
		"The held bottle controls offer a backpack weapon")
	if weapon_menu != null:
		weapon_menu.get_popup().id_pressed.emit(1)
		check(backpack._pour_dialog.visible and backpack._pour_dialog._charge.visible,
			"The held bottle menu opens the charge slider")
		backpack._pour_dialog.canceled.emit()
		backpack._pour_dialog.hide()
	await process_frame
	var hand_pos := backpack._main_hand_slot.get_global_rect().get_center()
	inventory.equip_to_main_hand_from_stack(inventory.stacks.find(wand))
	await process_frame
	var bottle_info := backpack._grid_widget.build_item_info_for_instance(source, inventory.stacks.find(source))
	backpack._on_grid_item_dropped_at(bottle_info, hand_pos)
	check(backpack._pour_dialog.visible and backpack._pour_dialog.title == "武器充能"
		and inventory.main_hand_item == wand, "Dropping a bottle onto a held weapon opens charging")
	var previously_filled := wand.get_contents_total_units()
	backpack._pour_dialog.canceled.emit()
	backpack._pour_dialog.hide()
	check(wand.get_contents_total_units() == previously_filled and inventory.main_hand_item == wand,
		"Canceling a drag transfer preserves both items and equipment")
	for cell in backpack._grid_widget._grid.get_children():
		if cell.get_meta("_item_instance", null) == recipient:
			backpack._on_grid_item_dropped_at(bottle_info, cell.get_global_rect().get_center())
			break
	check(backpack._pour_dialog.visible and backpack._pour_dialog.title == "分装液体",
		"Dropping a bottle onto another container opens the same slider")
	if backpack._pour_dialog.visible:
		backpack._pour_dialog._charge.value = 0.125
		backpack._pour_dialog.confirmed.emit()
		check(is_equal_approx(float(recipient.contents.get("potion_jump", 0.0)), 0.03125),
			"Confirming a bottle-to-bottle drag preserves the mixture ratio")
	inventory.unequip_main_hand()
	await process_frame
	for cell in backpack._grid_widget._grid.get_children():
		if cell.get_meta("_item_instance", null) == wand:
			backpack._on_grid_item_dropped_at(bottle_info, cell.get_global_rect().get_center())
			break
	check(backpack._pour_dialog.visible and backpack._pour_dialog.title == "武器充能",
		"Dropping a bottle onto a backpack weapon opens charging")
	backpack._pour_dialog.canceled.emit()
	backpack._pour_dialog.hide()
	backpack._on_grid_item_dropped_at(bottle_info, hand_pos)
	check(not backpack._pour_dialog.visible and inventory.main_hand_item == source,
		"Dropping a bottle onto the empty main hand still equips it")
	var unowned := ItemInstance.new("glass_vial", 1, 100.0, {"potion_heal": 1.0})
	check(inventory.get_pour_targets(unowned).is_empty()
		and inventory.transfer_contents(unowned, wand, 0.125).is_empty(),
		"Unowned sources cannot offer or transfer charge")
	host.free()
	inventory.free()
	stats.free()
	quit(1 if failures else 0)
