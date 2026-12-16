extends SceneTree

const GiantBeetleScript := preload("res://scripts/world/giant_beetle.gd")
const FrostBatScript := preload("res://scripts/world/frost_bat.gd")
const CrystalFloatstoneScript := preload("res://scripts/world/crystal_floatstone.gd")
const GiantFrogScript := preload("res://scripts/world/giant_frog.gd")
const BubbleFlowerScript := preload("res://scripts/world/bubble_flower.gd")

var _pass_count := 0
var _fail_count := 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass_count += 1
		print("[PASS] %s" % msg)
	else:
		_fail_count += 1
		push_error("[FAIL] %s" % msg)

func _frames(n: int) -> void:
	for _i in n:
		await physics_frame

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var host := Node3D.new()
	root.add_child(host)

	# Flat ground collider so ground enemies don't fall
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var floor_shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(120.0, 1.0, 120.0)
	floor_shape.shape = box
	floor_body.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(floor_shape)
	host.add_child(floor_body)

	# PersistentBase at origin
	var base := PersistentBase.new()
	host.add_child(base)
	await _frames(2)

	_check(base.is_in_group("persistent_base"), "PersistentBase joins persistent_base group")
	_check(base.is_safe_zone_active(), "Safe zone active when visible in world")
	_check(PersistentBase.is_in_safe_zone(self, Vector3(0.0, 0.0, 6.0)), "Point inside SAFE_ZONE_RADIUS is protected")
	_check(not PersistentBase.is_in_safe_zone(self, Vector3(0.0, 0.0, PersistentBase.SAFE_ZONE_RADIUS + 2.0)), "Point outside SAFE_ZONE_RADIUS is not protected")
	_check(base.get_node_or_null("EmfSafeZoneField") == null, "Safe zone is invisible (no EMF ring mesh)")
	_check(base.warp_core != null and base.warp_core.position.is_equal_approx(Vector3(-1.45, 0.65, -1.45)), "WarpCore is positioned at top-left corner (-1.45, 0.65, -1.45)")
	var hover_brief := base.get_device_hover_info("warp_core", false)
	var hover_detail := base.get_device_hover_info("warp_core", true)
	_check(String(hover_brief.get("body", "")).contains("它似乎在发射某种神秘的电磁波，让本地生物不敢靠近"), "Brief WarpCore hover text includes EMF lore line")
	_check(String(hover_detail.get("body", "")).contains("它似乎在发射某种神秘的电磁波，让本地生物不敢靠近"), "Detailed WarpCore hover text includes EMF lore line")

	base.visible = false
	_check(not PersistentBase.is_in_safe_zone(self, Vector3(0.0, 0.0, 3.0)), "Safe zone inactive when base is hidden")
	base.visible = true

	# Dummy player node
	var player := Node3D.new()
	player.add_to_group("player")
	player.position = Vector3(0.0, 0.0, 14.0)
	host.add_child(player)

	# 1. GiantBeetle chases outside safe zone, then flees/disengages when player enters safe zone
	var beetle := GiantBeetleScript.new()
	host.add_child(beetle)
	beetle.setup()
	beetle.global_position = Vector3(0.0, 0.0, 16.5)
	beetle._enter(GiantBeetleScript.Mode.CHASE)
	await _frames(3)
	_check(beetle.mode == GiantBeetleScript.Mode.CHASE, "GiantBeetle chases player outside safe zone")

	# Move player into base safe zone and beetle near boundary
	player.global_position = Vector3(0.0, 0.0, 6.0)
	beetle.global_position = Vector3(0.0, 0.0, PersistentBase.SAFE_ZONE_RADIUS + 0.3)
	await _frames(6)
	_check(beetle.mode == GiantBeetleScript.Mode.FLEE, "GiantBeetle flees away when chasing into base EMF zone (mode=%d)" % beetle.mode)

	# 2. FrostBat swoops outside safe zone, then breaks off and flies away when player enters safe zone
	var bat := FrostBatScript.new()
	bat.ignore_daylight_despawn = true
	host.add_child(bat)
	bat.setup()
	player.global_position = Vector3(20.0, 0.0, 0.0)
	bat.global_position = Vector3(24.0, 1.0, 0.0)
	bat._enter(FrostBatScript.Mode.SWOOP)
	await _frames(3)
	_check(bat.mode in [FrostBatScript.Mode.SWOOP, FrostBatScript.Mode.MELEE_WINDUP, FrostBatScript.Mode.DASH_WINDUP], "FrostBat engages player outside safe zone (mode=%d)" % bat.mode)

	player.global_position = Vector3(6.0, 0.0, 0.0)
	bat.global_position = Vector3(PersistentBase.SAFE_ZONE_RADIUS + 0.4, 1.0, 0.0)
	await _frames(6)
	_check(bat.mode == FrostBatScript.Mode.WANDER and bat._base_repel_timer > 0.0, "FrostBat disengages and flies away from base EMF zone (mode=%d, timer=%.2f)" % [bat.mode, bat._base_repel_timer])

	# 3. CrystalFloatstone ignores player in safe zone and transitions to RETURN
	var stone := CrystalFloatstoneScript.new()
	host.add_child(stone)
	stone.setup()
	stone._home_local = Vector3(-18.0, 0.0, 0.0)
	stone.global_position = Vector3(-13.0, 0.0, 0.0)
	player.global_position = Vector3(-12.0, 0.0, 0.0)
	stone._enter(CrystalFloatstoneScript.Mode.ENGAGE)
	await _frames(2)
	_check(stone.mode in [CrystalFloatstoneScript.Mode.ENGAGE, CrystalFloatstoneScript.Mode.WINDUP], "CrystalFloatstone engages player outside safe zone (mode=%d)" % stone.mode)
	player.global_position = Vector3(-5.0, 0.0, 0.0)
	await _frames(4)
	_check(stone.mode == CrystalFloatstoneScript.Mode.RETURN, "CrystalFloatstone returns home when player enters safe zone (mode=%d)" % stone.mode)

	# 4. GiantFrog and BubbleFlower ignore players inside safe zone
	var frog := GiantFrogScript.new()
	host.add_child(frog)
	frog.setup()
	frog.global_position = Vector3(0.0, 0.0, -12.0)
	player.global_position = Vector3(0.0, 0.0, -6.0)
	_check(frog._find_nearest_hostile() == null, "GiantFrog ignores player inside base safe zone")

	var flower := BubbleFlowerScript.new()
	host.add_child(flower)
	flower.setup()
	flower.global_position = Vector3(0.0, 0.0, -12.0)
	_check(flower._find_nearest_player() == null, "BubbleFlower ignores player inside base safe zone")

	host.queue_free()
	await _frames(2)

	print("=== Base Safe Zone Tests: %d passed, %d failed ===" % [_pass_count, _fail_count])
	quit(0 if _fail_count == 0 else 1)
