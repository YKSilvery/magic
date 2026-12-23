extends SceneTree

const WandBolt := preload("res://scripts/world/wand_bolt.gd")

var game: GameRoot
var _passed := 0
var _failed := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
		print("[PASS] ", label)
	else:
		_failed += 1
		push_error("FAIL: " + label)
		print("[FAIL] ", label)

func _frames(count: int) -> void:
	for _i in count:
		await physics_frame

func _screen_aim_pos(rel: Vector2 = Vector2(0.65, 0.5)) -> Vector2:
	var rect := game.world_display.get_global_rect()
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		rect = root.get_visible_rect()
	return rect.position + rect.size * rel

func _aim_and_right_button(pressed: bool, rel: Vector2 = Vector2(0.65, 0.5)) -> void:
	var win_pos := _screen_aim_pos(rel)
	var vr_size := root.get_visible_rect().size
	var scale_to_raw := Vector2(root.size) / vr_size if vr_size.x > 0.0 and vr_size.y > 0.0 else Vector2.ONE
	var raw_pos := win_pos * scale_to_raw
	var motion := InputEventMouseMotion.new()
	motion.position = raw_pos
	motion.global_position = raw_pos
	Input.parse_input_event(motion)
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_RIGHT
	mb.position = raw_pos
	mb.global_position = raw_pos
	mb.pressed = pressed
	Input.parse_input_event(mb)

func _make_fast_wand(units: float = 4.0) -> ItemInstance:
	var wand := ItemInstance.new("simple_wand", 1)
	WandAssembly.ensure_assembly(wand)
	var bottle := ItemInstance.new("glass_vial", 1)
	bottle.contents = {"bubble_water": units}
	WandAssembly.set_inlet_bottle(wand, bottle, 0)
	# simple_wand is 4x3 (cols 0..3, row 1 connects inlet to tip)
	# mod_throttle (0.55x) + mod_blood_overdrive (0.55x) -> clamped to 0.35x (~350ms cooldown)
	WandAssembly.place_module(wand, "mod_throttle", 0, 1, 0)
	WandAssembly.place_module(wand, "mod_blood_overdrive", 1, 1, 0)
	WandAssembly.place_module(wand, "pipe_straight", 2, 1, 0)
	WandAssembly.place_module(wand, "pipe_straight", 3, 1, 0)
	return wand

func _equip_item(item: ItemInstance) -> void:
	game.inventory.add_instance(item)
	var idx := game.inventory.stacks.find(item)
	game.inventory.equip_to_main_hand_from_stack(idx)

func _get_cast_counter(wand: ItemInstance) -> int:
	return int(WandAssembly.ensure_assembly(wand).get("cast_counter", 0))

func _wait_ms(ms: int) -> void:
	var deadline := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < deadline:
		await physics_frame

func _run() -> void:
	game = preload("res://scenes/main.tscn").instantiate() as GameRoot
	root.add_child(game)
	game.audio_synth.set_muted(true)
	game._start_new_run(false, 779341)
	while game.is_generating_world:
		await process_frame
	game.clock.is_running = false

	var at := Vector3(3.0, 0.0, 8.0)
	at.y = game.world_controller.get_ground_height_at(at) + 0.05
	game.player.reset_position(at)
	await _frames(40)

	# 1. Hold-to-fire continuously fires >= 3 shots over ~1.0s with a fast-cooldown wand
	var wand := _make_fast_wand(6.0)
	var eval := WandAssembly.evaluate_circuit(wand)
	_check(bool(eval.get("is_ready", false)), "Fast-cooldown wand circuit is ready (reason=%s)" % str(eval.get("status_reason", "")))
	_equip_item(wand)
	await _frames(2)

	var before_casts := _get_cast_counter(wand)
	_aim_and_right_button(true)
	await _frames(2)
	_check(game._wand_fire_held, "Holding RMB with wand arms _wand_fire_held")
	_check(_get_cast_counter(wand) == before_casts + 1, "Initial RMB press fires immediately (casts=%d)" % (_get_cast_counter(wand) - before_casts))

	await _wait_ms(1050)
	var total_casts := _get_cast_counter(wand) - before_casts
	_check(total_casts >= 3, "Holding RMB for ~1.05s fires >= 3 shots continuously (got %d)" % total_casts)

	# 2. Releasing RMB immediately stops autofiring
	_aim_and_right_button(false)
	await _frames(2)
	_check(not game._wand_fire_held, "Releasing RMB immediately clears _wand_fire_held")
	var casts_after_release := _get_cast_counter(wand)
	await _wait_ms(500)
	_check(_get_cast_counter(wand) == casts_after_release, "No extra casts occur after RMB release")

	# 3. Pressing RMB while still on cooldown chains smoothly into autofire when cooldown expires
	_aim_and_right_button(true)
	await _frames(1)
	var cd_start_casts := _get_cast_counter(wand)
	_aim_and_right_button(false)
	await _frames(1)
	_check(game.inventory.is_wand_cooling_down(), "Wand is on cooldown right after a cast")
	_aim_and_right_button(true)
	await _frames(2)
	_check(game._wand_fire_held, "Holding RMB during cooldown still arms _wand_fire_held")
	await _wait_ms(480)
	_check(_get_cast_counter(wand) >= cd_start_casts + 1, "Holding RMB during cooldown fires as soon as cooldown expires")
	_aim_and_right_button(false)
	await _frames(2)

	# 4. Default inventory allows world fire; an expanded workspace immediately stops it.
	game.inventory_ui.open_panel()
	await _wait_ms(400)
	var left := game.inventory_ui._left_panel.get_global_rect()
	var right := game.inventory_ui._right_panel.get_global_rect()
	var world_rect := game.world_display.get_global_rect()
	var gap_center := Vector2((left.end.x + right.position.x) * 0.5, world_rect.get_center().y)
	var gap_aim := (gap_center - world_rect.position) / world_rect.size
	_aim_and_right_button(true, gap_aim)
	await _frames(2)
	_check(game._wand_fire_held, "Right press in the world starts firing with default inventory open")
	var casts_with_inventory := _get_cast_counter(wand)
	await _wait_ms(450)
	_check(_get_cast_counter(wand) > casts_with_inventory, "Holding right over the world keeps firing with default inventory open")
	game.inventory_ui.open_crafting()
	await _frames(2)
	_check(not game._wand_fire_held, "Opening crafting immediately clears _wand_fire_held")
	var casts_while_modal := _get_cast_counter(wand)
	await _wait_ms(450)
	_check(_get_cast_counter(wand) == casts_while_modal, "No casts occur while the workspace is expanded")
	_aim_and_right_button(false)
	game.inventory_ui.close_panel()
	await _frames(2)

	# The same RMB must wait for release only when a connected charge tube is present.
	await _wait_ms(350)
	WandAssembly.remove_module_at(wand, 2, 1)
	WandAssembly.place_module(wand, "mod_charge", 2, 1, 0)
	var before_charge := _get_cast_counter(wand)
	_aim_and_right_button(true)
	await _frames(100)
	_check(game.inventory.manual_charge == 1.0 and _get_cast_counter(wand) == before_charge, "Held charge reaches the cap without firing")
	_aim_and_right_button(false)
	await _frames(2)
	_check(game.inventory.manual_charge == 0.0 and _get_cast_counter(wand) == before_charge + 1, "Releasing fires once and resets charge")
	WandAssembly.remove_module_at(wand, 2, 1)
	WandAssembly.place_module(wand, "pipe_straight", 2, 1, 0)

	# 5. Switching hotbar slot away from wand stops autofiring
	var axe := ItemInstance.new("crude_axe", 1)
	game.inventory.add_instance(axe)
	if game.inventory.get_hotbar_size() < 2:
		var belt := ItemInstance.new("tool_belt", 1)
		game.inventory.add_instance(belt)
	var other_slot := 1 if game.inventory.active_hotbar_index == 0 else 0
	game.inventory.hotbar_slots[other_slot] = axe
	game.inventory.stacks.erase(axe)

	await _wait_ms(400)
	_aim_and_right_button(true)
	await _frames(2)
	_check(game._wand_fire_held, "Autofire active before switching hotbar slot")
	game._select_hotbar_slot(other_slot)
	await _frames(2)
	_check(not game._wand_fire_held, "Switching hotbar slot away from wand clears _wand_fire_held")
	var casts_after_switch := _get_cast_counter(wand)
	await _wait_ms(450)
	_check(_get_cast_counter(wand) == casts_after_switch, "No casts occur after switching away from wand")
	_aim_and_right_button(false)
	await _frames(2)

	# 6. Non-wand items do NOT trigger wand autofire
	_check(game.inventory.get_main_hand_item() == axe, "Non-wand item (crude_axe) is equipped")
	_aim_and_right_button(true)
	await _frames(3)
	_check(not game._wand_fire_held, "Holding RMB with non-wand item does NOT activate _wand_fire_held")
	_aim_and_right_button(false)
	await _frames(2)

	# 7. Window focus loss clears _wand_fire_held
	var wand_slot := 0 if other_slot == 1 else 1
	game._select_hotbar_slot(wand_slot)
	await _wait_ms(400)
	_aim_and_right_button(true)
	await _frames(2)
	_check(game._wand_fire_held, "Autofire active before focus loss")
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	await _frames(2)
	_check(not game._wand_fire_held, "NOTIFICATION_APPLICATION_FOCUS_OUT clears _wand_fire_held")
	_aim_and_right_button(false)
	await _frames(2)

	# 8. Empty wand stops autofire cleanly
	var empty_wand := _make_fast_wand(0.0)
	WandAssembly.set_inlet_bottle(empty_wand, ItemInstance.new("glass_vial", 1), 0)
	_equip_item(empty_wand)
	await _wait_ms(400)
	_aim_and_right_button(true)
	await _frames(3)
	_check(not game._wand_fire_held, "Empty wand immediately stops _wand_fire_held without spamming")
	_aim_and_right_button(false)
	await _frames(2)

	print("test_wand_hold_autofire: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
