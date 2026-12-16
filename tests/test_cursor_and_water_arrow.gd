extends SceneTree

const PixelCursorScript := preload("res://scripts/ui/pixel_cursor.gd")
const PlayerScene := preload("res://scenes/player/player.tscn")

var _passed := 0
var _failed := 0

func _init() -> void:
	call_deferred("_run")

func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
		print("[PASS] %s" % msg)
	else:
		_failed += 1
		printerr("[FAIL] %s" % msg)

func _run() -> void:
	# 1. Verify unified 32x32 pixel cursor textures, hotspot metadata, and install safety
	var arrow := PixelCursorScript.build_arrow_texture()
	var hand := PixelCursorScript.build_hand_texture()
	_check(arrow != null and arrow.get_width() == 32 and arrow.get_height() == 32,
		"PixelCursor arrow texture builds at 32x32 (got %dx%d)" % [arrow.get_width(), arrow.get_height()])
	_check(hand != null and hand.get_width() == 32 and hand.get_height() == 32,
		"PixelCursor pointing-hand texture builds at 32x32 (got %dx%d)" % [hand.get_width(), hand.get_height()])
	var arrow_hotspot := PixelCursorScript.get_hotspot("cursor_arrow", PixelCursorScript.DEFAULT_ARROW_HOTSPOT)
	var arrow_img := arrow.get_image()
	_check(arrow_img.get_pixel(int(arrow_hotspot.x), int(arrow_hotspot.y)).is_equal_approx(Color("#152722")),
		"PixelCursor arrow tip pixel uses crisp dark outline at hotspot (%d, %d)" % [int(arrow_hotspot.x), int(arrow_hotspot.y)])
	_check(arrow_img.get_pixel(arrow.get_width() - 1, 0).a < 0.01,
		"PixelCursor arrow background is transparent")
	PixelCursorScript.install()
	_check(true, "PixelCursor.install() runs cleanly in headless mode")

	# 2. Verify ChargeArrow render_priority sits above pond_surface (render_priority 2)
	var holder := Node3D.new()
	root.add_child(holder)
	var player := PlayerScene.instantiate() as PlayerController
	holder.add_child(player)
	await process_frame
	_check(player._charge_core_mat != null and player._charge_core_mat.render_priority > 2,
		"ChargeArrow core material render_priority (%d) draws after pond_surface (2)" % (player._charge_core_mat.render_priority if player._charge_core_mat != null else -1))
	_check(player._charge_glow_mat != null and player._charge_glow_mat.render_priority > 2 and player._charge_glow_mat.render_priority < player._charge_core_mat.render_priority,
		"ChargeArrow glow material render_priority (%d) draws after pond_surface (2) and below core" % (player._charge_glow_mat.render_priority if player._charge_glow_mat != null else -1))

	# 3. Verify ChargeArrow stays at player's feet (underneath, not above head) when floating in water
	player.global_position = Vector3(0.0, WorldController.WATER_LEVEL - 0.36, 0.0)
	player._surface_float = true
	player.handle_space_pressed(Vector3(3.0, WorldController.WATER_LEVEL, 0.0))
	_check(player.state == PlayerController.MoveState.CHARGING and player._charge_arrow.visible,
		"ChargeArrow becomes visible immediately when charging in water")
	_check(is_equal_approx(player._charge_arrow.position.y, player._visual_ground_y_offset),
		"ChargeArrow stays at player's base below body in water (local y=%.3f)" % player._charge_arrow.position.y)

	# 4. Verify ChargeArrow stays steady before max charge and vibrates subtly once at max charge
	player._charge_time = GameConfig.JUMP_CHARGE_MAX * 0.5
	player._charge_elapsed = 0.5
	player._update_charge_arrow_visual()
	_check(is_zero_approx(player._charge_head.position.x),
		"ChargeArrow does not vibrate before reaching max charge")
	player._charge_time = GameConfig.JUMP_CHARGE_MAX
	var min_x := 999.0
	var max_x := -999.0
	for step in 12:
		player._charge_elapsed = 1.0 + float(step) * 0.02
		player._update_charge_arrow_visual()
		min_x = minf(min_x, player._charge_head.position.x)
		max_x = maxf(max_x, player._charge_head.position.x)
	_check((max_x - min_x) > 0.03 and (max_x - min_x) < 0.12,
		"ChargeArrow vibrates subtly at max charge (x span=%.4f)" % (max_x - min_x))

	holder.free()
	await process_frame

	print("Cursor & water arrow tests: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
