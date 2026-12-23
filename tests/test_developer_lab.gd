extends SceneTree

const Lab := preload("res://scripts/ui/developer_lab.gd")
const Bolt := preload("res://scripts/world/wand_bolt.gd")
const ThrownVial := preload("res://scripts/world/thrown_vial.gd")
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, message: String) -> void:
	if ok:
		print("PASS: ", message)
	else:
		failures += 1
		push_error(message)

func _key(code: Key) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = true
	root.push_input(key)
	key.pressed = false
	root.push_input(key)

func _set_shift(pressed: bool) -> void:
	var shift := InputEventKey.new()
	shift.keycode = KEY_SHIFT
	shift.pressed = pressed
	Input.parse_input_event(shift)
	Input.flush_buffered_events()

func _move(point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	root.push_input(motion, true)

func _click(point: Vector2, button := MOUSE_BUTTON_LEFT) -> void:
	_move(point)
	for down in [true, false]:
		var click := InputEventMouseButton.new()
		click.position = point
		click.button_index = button
		click.pressed = down
		root.push_input(click, true)

func _capture(file: String) -> void:
	if DisplayServer.get_name() == "headless" or OS.get_cmdline_user_args().is_empty():
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(OS.get_cmdline_user_args()[0].path_join(file + ".png"))

func _run() -> void:
	var game := preload("res://scenes/main.tscn").instantiate() as GameRoot
	root.add_child(game)
	game.audio_synth.set_muted(true)
	game.enter_prep_lab()
	await process_frame
	var console := game._developer_console
	_key(KEY_QUOTELEFT)
	console._entry.text = "lab"
	_key(KEY_ENTER)
	await process_frame
	var lab := game.developer_lab as Lab
	await process_frame
	await process_frame
	_check(lab != null and paused and not console.visible and not game.persistent_base.visible, "lab replaces prep room and opens paused mixer")
	_check(game.save_current_game(true).get("skipped", false), "experimental loadout is excluded from saves")
	var inv := game.inventory
	var ready := 0
	for wand in inv.hotbar_slots:
		if wand != null and WandAssembly.evaluate_circuit(wand).is_ready:
			ready += 1
	_check(ready == 2 and inv.hotbar_slots.size() == 4, "both wand types arrive ready to fire")
	var supplied := true
	for id in WandModuleCatalog.get_all_module_specs():
		supplied = supplied and inv.get_item_count(id) >= 12
	_check(supplied, "all catalog modules available, including elite and starter parts")
	var slider: HSlider = lab._sliders.gravity
	_click(slider.get_global_rect().get_center())
	_check(absf(lab.make_bottle().get_contents_unit_effects().get("gravity", 0.0) - 0.5) < 0.02, "slider responds to pointer while paused")
	var effects := {}
	for id in lab._sliders:
		effects[id] = 0.73
		lab._sliders[id].value = 73
	lab._bottles.select(2)
	lab._give_bottle(false)
	var sample: ItemInstance = inv.stacks.back()
	_check(sample.get_contents_total_units() == 9 and ItemInstance.Mixture.same_properties(sample.get_contents_unit_effects(), effects), "independent slider concentrations survive bottling together")
	lab._set_mix({"gravity": 1.0})
	_check(lab.make_bottle().contents.has("gravity_juice"), "pure gravity uses the real stock profile")
	lab._set_mix({"damage_strength": 1.25, "frost": 0.5, "homing": 0.3})
	await process_frame
	await _capture("mixer")
	var wand := inv.main_hand_item
	_click(lab._load.get_global_rect().get_center())
	_check(not paused and inv.main_hand_item == wand and inv.stacks.back().matches_liquid("bubble_water"), "quick swap returns old vial and preserves wand")
	for i in 32:
		await physics_frame
	await _capture("range")
	var target: Node3D = get_nodes_in_group("enemies")[1]
	var vp := game.camera_rig.camera.unproject_position(Bolt.target_aim_center(target))
	_click(game._subviewport_to_window_pos(vp), MOUSE_BUTTON_RIGHT)
	for i in 45:
		await physics_frame
	_check(lab.arena.hits == 1 and lab.arena.total_damage > 0 and target.effects.get_strength("frost") > 0, "real wand projectile hits dummy with damage and frost")
	_check(WandAssembly.get_cast_counter(wand) == 1, "free casting still advances circuit")
	_check(wand.durability == 100 and wand.get_contents_total_units() == 9, "unlimited mode preserves durability and liquid")
	var hotbar := game.main_hand_hud
	var slot_center: Vector2 = hotbar._slot_nodes[inv.active_hotbar_index].panel.get_global_rect().get_center()
	_move(slot_center)
	await process_frame
	await process_frame
	_check(hotbar._slot_tip.visible and not hotbar._slot_tip._notes.visible and "每次施法消耗液体" in hotbar._slot_tip._body_lbl.text, "Hotbar states liquid use without a note")
	await _capture("terms-hotbar-compact")
	game.hover_tooltip.show_info(target.get_hover_info(true), true, Vector2(340, 100), target)
	game.hover_tooltip.pin_current()
	_set_shift(true)
	_move(slot_center)
	await process_frame
	await process_frame
	_check(hotbar._slot_tip.visible and not hotbar._slot_tip._notes.ids.has("cost") and hotbar._slot_tip._notes.ids.has("frost") and not game.hover_tooltip.visible, "Hotbar shows the loaded wand and suppresses world hover")
	_check(game.hover_tooltip.is_pinned(), "UI inspection preserves the world pin")
	var row := hotbar._hotbar_row.get_global_rect()
	var clear_row := not row.intersects(hotbar._slot_tip.get_global_rect())
	for card in hotbar._slot_tip._notes.cards:
		clear_row = clear_row and not row.intersects(card.get_global_rect())
	_check(clear_row, "Hotbar notes stay above all slots")
	_check(absf(hotbar._slot_tip.get_global_rect().get_center().x - slot_center.x) < 1.0, "Main inspection anchors to the hovered slot")
	await _capture("terms-hotbar")
	_move(Vector2(340, 240))
	await process_frame
	await process_frame
	_check(game.hover_tooltip.visible and game.hover_tooltip.get_pinned_target() == target and not hotbar._slot_tip.visible, "Leaving the hotbar restores the same pin")
	_set_shift(false)
	_click(slot_center)
	await process_frame
	await process_frame
	_check(hotbar._menu.visible and not hotbar._slot_tip.visible, "Hotbar actions take priority over notes")
	_click(slot_center)
	_move(Vector2(4, 4))
	var bag := game.inventory_ui
	bag.open_panel()
	for i in 18:
		await process_frame
	_click(slot_center)
	_move(Vector2(4, 4))
	await process_frame
	_check(bag._preview_desc_lbl.is_visible_in_tree() and bag._preview_desc_lbl.text.contains("每次施法消耗液体") and bag._preview_props_panel.visible, "Backpack paper shows wand consumption and displays its properties")
	await _capture("terms-backpack")
	_move(bag._preview_frame.get_global_rect().get_center())
	_check(bag._item_tooltip.visible and not bag._item_tooltip._notes.visible and "每次施法消耗液体" in bag._item_tooltip._body_lbl.text, "Backpack preview shows the loaded wand without notes")
	var grid_cell := bag._grid_widget._grid.get_child(1) as Control
	_set_shift(true)
	_move(grid_cell.get_global_rect().get_center())
	_check(bag._item_tooltip.visible and bag._item_tooltip._notes.ids.is_empty() and "让药液直行" in bag._item_tooltip._body_lbl.get_parsed_text(), "Grid hover shows a plain pipe with no stale notes")
	_set_shift(false)
	bag._on_grid_item_drag_started({"inst": grid_cell.get_meta("_item_instance")})
	_move(slot_center)
	await process_frame
	await process_frame
	_check(not hotbar._slot_tip.visible and not bag._item_tooltip.visible, "Dragging a solid item over the hotbar hides both inspections")
	bag._on_grid_item_drag_ended()
	bag.close_panel(false)
	_key(KEY_L)
	_check(paused, "L reopens mixer")
	lab._set_mix({})
	lab._read_held()
	_check(lab.make_bottle().contents == WandAssembly.get_inlet_bottle(wand).contents, "reload held formula for fine tuning")
	lab._copy_wand()
	var copy: ItemInstance = inv.stacks.back()
	WandAssembly.set_inlet_bottle(copy, null)
	_check(copy != wand and wand.get_contents_total_units() == 9, "copied circuit has independent bottles")
	lab._edit_wand()
	for i in 18:
		await process_frame
	await _capture("assembly")
	_check(not paused and game.wand_assembly_ui.get_active_wand() == wand, "opens normal assembly workspace")
	var assembly := game.wand_assembly_ui
	var board := assembly._board
	board._compute_layout()
	var inlet := board.get_global_transform() * board._inlet_rects[0].get_center()
	_move(inlet)
	await process_frame
	await process_frame
	var tip := assembly._item_tooltip
	_check(tip.visible and not tip._notes.visible and tip._properties_lbl.get_parsed_text().contains("伤害 125%"), "Assembly inlet shows concentrations alone on pointer entry")
	_set_shift(true)
	await process_frame
	await process_frame
	_check(tip._notes.ids.has("homing") and tip._notes.ids.has("concentration"), "Shift expands the inlet notes without moving the pointer")
	await _capture("terms-assembly")
	var cell: Rect2 = board._cell_rects[Vector2i(1, 1)]
	_move(board.get_global_transform() * cell.get_center())
	await process_frame
	_check(tip.visible and tip._notes.ids.is_empty() and "让药液直行" in tip._body_lbl.get_parsed_text() and not tip._properties_lbl.visible, "Installed pipe replaces all inlet notes")
	assembly.set_external_drag_preview(sample, inlet)
	await process_frame
	await process_frame
	_check(not tip.visible, "Dragging from the backpack suppresses assembly notes")
	assembly.clear_external_drag_preview()
	_move(assembly._val_dose_lbl.get_global_rect().get_center())
	await process_frame
	_check(tip.visible and tip._notes.ids.is_empty() and "消耗液体" in tip._title_lbl.get_parsed_text(), "Assembly consumption readout explains the real deduction")
	_move(assembly._props_panel.get_global_rect().get_center())
	await process_frame
	_check(tip.visible and tip._notes.ids.has("concentration") and tip._notes.ids.has("frost"), "Assembly property bars inspect the installed liquid")
	_set_shift(false)
	await process_frame
	await process_frame
	_check(tip.visible and not tip._notes.visible and tip._properties_lbl.visible, "Releasing Shift hides only the notes without moving the pointer")
	_move(Vector2(4, 4))
	await process_frame
	_check(not tip.visible, "Assembly clears notes on exit")
	_key(KEY_L)
	_check(paused, "mixer can be reopened directly from assembly")
	lab._clear()
	_check(get_nodes_in_group("enemies").is_empty() and lab.arena.hits == 0, "clearing removes targets and counters")
	_key(KEY_QUOTELEFT)
	console._entry.text = "spawn bat 5"
	_key(KEY_ENTER)
	await process_frame
	_check(paused and console.visible and get_nodes_in_group("frost_bats").size() == 5, "console batch works over paused lab")
	_key(KEY_ESCAPE)
	_check(not console.visible and paused, "Escape dismisses the console before the mixer")
	var rejected := true
	for count in ["0", "-1", "2.5", "65", "many"]:
		rejected = rejected and console.execute(PackedStringArray(["spawn", "beetle", count])).contains("数量")
	_check(rejected and get_nodes_in_group("enemies").size() == 5, "invalid counts never partially spawn")
	console._submit("spawn dummy 12 -9")
	var dummy: Node3D = get_nodes_in_group("enemies").back()
	dummy.apply_interaction({"damage_strength": 1.0}, {})
	_check(dummy.global_position == Vector3(12, 0, -9) and lab.arena.hits == 1, "legacy X Z spawns a single scored dummy at the exact position")
	console._submit("spawn tiger_beetle 8 77 77")
	var enemies := get_nodes_in_group("enemies")
	var positions := {}
	for enemy in enemies:
		var p: Vector3 = enemy.global_position
		positions[Vector2(p.x, p.z)] = true
	_check(positions.has(Vector2(77, 77)) and positions.size() == 14 and positions.keys().all(lab.arena.contains_point), "anchored batch spreads out inside range at a corner")
	_key(KEY_ESCAPE)
	for i in 3:
		await physics_frame
	_check(get_nodes_in_group("frost_bats").all(func(b): return b.mode != FrostBat.Mode.RETREAT), "lab bats stay to fight in daylight")
	_key(KEY_L)
	lab._clear()
	for i in lab._targets.item_count:
		lab._targets.select(i)
		lab._spawn()
	_check(get_nodes_in_group("enemies").size() == lab._targets.item_count + 3, "each target option spawns, including a flock of four guide bugs")
	lab._clear()
	lab._targets.select(Lab.DebugSpawn.TARGETS.find("beetle"))
	lab._target_count.value = 6
	lab._spawn()
	lab._spawn()
	positions.clear()
	for enemy in get_nodes_in_group("enemies"):
		positions[enemy.global_position] = true
	_check(positions.size() == 12, "successive summons use distinct positions")
	_key(KEY_ESCAPE)
	await physics_frame
	await _capture("wave")
	_check(not paused and get_nodes_in_group("enemies").size() == 12, "spawn live beetles and resume with Escape")
	inv.free_wand_casts = false
	inv._wand_ready_at_ms = 0
	var cast := inv.take_wand_cast()
	_check(cast.ok and wand.get_contents_total_units() < 9 and wand.durability < 100, "normal mode consumes real resources")
	game.slime_stats.apply_damage(9999, true)
	await process_frame
	await process_frame
	_check(not game.slime_stats.is_dead and get_nodes_in_group("enemies").size() == 3 and inv.main_hand_item == wand, "death resets the trial without losing the build")
	_key(KEY_3)
	_key(KEY_L)
	lab._set_mix({"gravity": 0.73, "gust": 0.2})
	lab._give_bottle(true)
	await physics_frame
	_click(game._subviewport_to_window_pos(vp), MOUSE_BUTTON_RIGHT)
	var flights := game.world_container.get_children().filter(func(n): return n is ThrownVial)
	_check(inv.main_hand_item == null and flights.size() == 1, "handheld lab mix can be thrown through normal controls")
	console._submit("lab exit")
	await process_frame
	_check(game.prep_lab != null and game.developer_lab == null and game.persistent_base.visible and not paused, "return restores prep stations and base")
	_check(inv.stacks.is_empty() and inv.main_hand_item == null and not game.slime_stats.ignore_encumbrance and game.collapse_controller.is_processing() and not game.clock.is_running, "no loadout, clock, or carrying overrides leak out")
	console._submit("lab")
	game._exit_prep_lab()
	_check(not paused and not inv.free_wand_casts and inv.stacks.is_empty() and game.world_container.get_child_count() == 0, "direct transfer out of paused lab is clean")
	game.queue_free()
	await process_frame
	print("Developer lab: %d failure(s)" % failures)
	quit(1 if failures else 0)
