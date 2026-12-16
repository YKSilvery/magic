extends SceneTree

const WandBolt := preload("res://scripts/world/wand_bolt.gd")
const FloatstoneBolt := preload("res://scripts/world/floatstone_bolt.gd")

class ParticlesSpy extends Node:
	var combustion_bursts: Array = []
	var ember_ashes: Array = []
	var quench_smokes: Array = []
	var wet_splashes: Array = []

	func _ready() -> void:
		add_to_group("world_particles")

	func combustion_burst(at: Vector3, radius: float, explosive: bool) -> void:
		combustion_bursts.append({"at": at, "radius": radius, "explosive": explosive})

	func ember_ash(at: Vector3, radius: float = 0.8, strength: float = 1.0) -> void:
		ember_ashes.append({"at": at, "radius": radius, "strength": strength})

	func water_quench_smoke(at: Vector3, intensity: float = 1.0) -> void:
		quench_smokes.append({"at": at, "intensity": intensity})

	func wet_splash(at: Vector3, radius: float, units: float) -> void:
		wet_splashes.append({"at": at, "radius": radius, "units": units})

	func wet_drip(_start: Vector3, _size: float, _source: Node3D = null) -> void:
		pass

	func clear() -> void:
		combustion_bursts.clear()
		ember_ashes.clear()
		quench_smokes.clear()
		wet_splashes.clear()

class PondWakeSpy extends Node:
	var splashes: Array = []

	func _ready() -> void:
		add_to_group("pond_wake")

	func add_splash(at: Vector3, strength: float = 1.0) -> void:
		splashes.append({"at": at, "strength": strength})

	func clear() -> void:
		splashes.clear()

class CameraSpy extends Node:
	var shakes: Array = []

	func _ready() -> void:
		add_to_group("impact_camera")

	func shake_impact_at(source: Vector3, strength: float) -> void:
		shakes.append({"source": source, "strength": strength})

	func clear() -> void:
		shakes.clear()

class WaterWorldStub extends WorldController:
	var water_min_x := 1000.0

	func _ready() -> void:
		add_to_group("world_controller")

	func get_water_depth_at(world_pos: Vector3) -> float:
		return 2.0 if world_pos.x >= water_min_x else 0.0

class TargetDummy extends StaticBody3D:
	var burning_applied := 0.0
	var damage_applied := 0.0
	var launched := false

	func _ready() -> void:
		collision_layer = 4
		var col := CollisionShape3D.new()
		var sphere := SphereShape3D.new()
		sphere.radius = 0.35
		col.shape = sphere
		add_child(col)

	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return {
			InteractionResolver.DAMAGE_STRENGTH: 1.0,
			"burning": 1.0,
		}

	func apply_interaction(accepted: Dictionary, _context: Dictionary) -> Dictionary:
		var pts := InteractionResolver.damage_points(float(accepted.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)))
		var burn := float(accepted.get("burning", 0.0))
		damage_applied += pts
		burning_applied += burn
		return {"damaged": pts > 0.0, "burning": burn}

	func launch_from_explosion(_impulse: Vector3) -> void:
		launched = true

class FlyingDummy extends CharacterBody3D:
	var hp := 50.0
	var hit_count := 0
	var damage_applied := 0.0

	func _ready() -> void:
		add_to_group("enemies")
		collision_layer = 2 | 16 | 128
		motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
		var col := CollisionShape3D.new()
		var sphere := SphereShape3D.new()
		sphere.radius = 0.34
		col.shape = sphere
		add_child(col)

	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return {
			InteractionResolver.DAMAGE_STRENGTH: 1.0,
			"burning": 1.0,
		}

	func apply_interaction(accepted: Dictionary, _context: Dictionary) -> Dictionary:
		hit_count += 1
		var pts := InteractionResolver.damage_points(float(accepted.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)))
		damage_applied += pts
		hp = maxf(0.0, hp - pts)
		return {"damaged": pts > 0.0}

var _failures := 0
var _checks := 0

func _initialize() -> void:
	run.call_deferred()

func _check(cond: bool, label: String) -> void:
	_checks += 1
	print("[PASS] " if cond else "[FAIL] ", label)
	if not cond:
		_failures += 1

func _make_floor(parent: Node3D, y_top: float = 0.0, width: float = 200.0) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(width, 1.0, width)
	col.shape = box
	body.position = Vector3(0.0, y_top - 0.5, 0.0)
	body.add_child(col)
	parent.add_child(body)
	return body

func run() -> void:
	ItemDatabase.ensure_init()
	var particles := ParticlesSpy.new()
	var wake := PondWakeSpy.new()
	var camera := CameraSpy.new()
	var world := WaterWorldStub.new()
	root.add_child(particles)
	root.add_child(wake)
	root.add_child(camera)
	root.add_child(world)

	await _test_wand_bolt_zero_g_then_gravity_landing(particles, camera, world)
	await _test_floatstone_bolt_zero_g_then_gravity_landing(particles, world)
	await _test_burning_and_explosive_ground_triggers(particles, camera, world)
	await _test_water_quench_smoke_and_ripples(particles, wake, world)
	await _test_flying_enemy_hit_and_future_detection(world)

	print("test_bolt_gravity_and_landing: checks=%d failures=%d" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)

func _test_wand_bolt_zero_g_then_gravity_landing(particles: ParticlesSpy, camera: CameraSpy, world: WaterWorldStub) -> void:
	particles.clear()
	camera.clear()
	world.water_min_x = 1000.0
	var arena := Node3D.new()
	root.add_child(arena)
	_make_floor(arena, 0.0)
	await physics_frame
	await physics_frame

	var bolt := WandBolt.new()
	arena.add_child(bolt)
	var start_y := 2.0
	bolt.launch(null, {"bubble_water": 1.0}, Vector3(0.0, start_y, 0.0), Vector3.RIGHT, 4.0, false)

	var in_range_samples := 0
	var in_range_constant_y := true
	var saw_falling := false
	var saw_parabolic_drop := false
	var prev_y := start_y
	var prev_dy := 0.0
	var landed := false
	var tilted_down := false

	for _i in 240:
		await physics_frame
		if not is_instance_valid(bolt) or bolt.is_queued_for_deletion():
			landed = true
			break
		if not bolt._falling:
			in_range_samples += 1
			if absf(bolt.global_position.y - start_y) > 0.0001:
				in_range_constant_y = false
		else:
			saw_falling = true
			var cur_y := bolt.global_position.y
			var dy := prev_y - cur_y
			if dy > 0.001 and prev_dy > 0.0 and dy > prev_dy:
				saw_parabolic_drop = true
			if (-bolt.basis.z).y < -0.05:
				tilted_down = true
			prev_dy = dy
			prev_y = cur_y

	_check(in_range_samples >= 4 and in_range_constant_y,
		"WandBolt flies with zero gravity (constant Y) while within range (samples=%d)" % in_range_samples)
	_check(saw_falling and saw_parabolic_drop,
		"WandBolt transitions to gravity fall beyond range and accelerates downward parabolically")
	_check(tilted_down,
		"WandBolt tilts its facing direction downward while falling")
	_check(landed,
		"WandBolt lands on floor after gravity fall and cleans up")
	arena.queue_free()
	await physics_frame

func _test_floatstone_bolt_zero_g_then_gravity_landing(particles: ParticlesSpy, world: WaterWorldStub) -> void:
	particles.clear()
	world.water_min_x = 1000.0
	var arena := Node3D.new()
	root.add_child(arena)
	_make_floor(arena, 0.0)
	await physics_frame
	await physics_frame

	var bolt := FloatstoneBolt.new()
	arena.add_child(bolt)
	var start_y := 1.8
	bolt.launch(null, Vector3(0.0, start_y, 0.0), Vector3.RIGHT, 12.0, 0.42, 7.2, 2.5)

	var in_range_samples := 0
	var in_range_constant_y := true
	var saw_falling := false
	var saw_parabolic_drop := false
	var prev_y := start_y
	var prev_dy := 0.0
	var landed := false

	for _i in 240:
		await physics_frame
		if not is_instance_valid(bolt) or bolt.is_queued_for_deletion():
			landed = true
			break
		if not bolt._falling:
			in_range_samples += 1
			if absf(bolt.global_position.y - start_y) > 0.0001:
				in_range_constant_y = false
		else:
			saw_falling = true
			var cur_y := bolt.global_position.y
			var dy := prev_y - cur_y
			if dy > 0.001 and prev_dy > 0.0 and dy > prev_dy:
				saw_parabolic_drop = true
			prev_dy = dy
			prev_y = cur_y

	_check(in_range_samples >= 5 and in_range_constant_y,
		"FloatstoneBolt flies with zero gravity (constant Y) while within range (samples=%d)" % in_range_samples)
	_check(saw_falling and saw_parabolic_drop,
		"FloatstoneBolt transitions to gravity fall beyond range and accelerates downward parabolically")
	_check(landed,
		"FloatstoneBolt lands on floor after gravity fall and cleans up")
	_check(particles.combustion_bursts.size() >= 1 and particles.ember_ashes.size() >= 1,
		"FloatstoneBolt triggers burning combustion_burst and ember_ash on floor impact")
	arena.queue_free()
	await physics_frame

func _test_burning_and_explosive_ground_triggers(particles: ParticlesSpy, camera: CameraSpy, world: WaterWorldStub) -> void:
	world.water_min_x = 1000.0
	var arena := Node3D.new()
	root.add_child(arena)
	_make_floor(arena, 0.0)
	await physics_frame
	await physics_frame

	# 1) Burning-only WandBolt aimed downward at floor near a dummy
	particles.clear()
	camera.clear()
	var burn_dummy := TargetDummy.new()
	arena.add_child(burn_dummy)
	burn_dummy.global_position = Vector3(0.45, 0.35, 0.0)
	await physics_frame

	var burn_bolt := WandBolt.new()
	arena.add_child(burn_bolt)
	burn_bolt.launch(null, {"burning_juice": 1.0}, Vector3(0.0, 1.5, 0.0), Vector3.DOWN, 5.0, false)
	for _i in 60:
		await physics_frame
		if not is_instance_valid(burn_bolt) or burn_bolt.is_queued_for_deletion():
			break

	_check(particles.combustion_bursts.size() >= 1 and not bool(particles.combustion_bursts[0].explosive),
		"Burning WandBolt triggers non-explosive combustion_burst on floor impact")
	_check(particles.ember_ashes.size() >= 1,
		"Burning WandBolt triggers ember_ash on floor impact")
	_check(burn_dummy.burning_applied > 0.0,
		"Burning WandBolt floor impact applies burning to nearby actor (%.2f)" % burn_dummy.burning_applied)

	# 2) Explosive WandBolt falling beyond range onto floor near a dummy
	particles.clear()
	camera.clear()
	var exp_dummy := TargetDummy.new()
	arena.add_child(exp_dummy)
	# At range 2.0, speed 24.0, height 1.2 -> fall time sqrt(2*1.2/9.8) ~= 0.495s -> horizontal travel during fall ~= 11.88m -> lands near x=13.9
	# Aim slightly downward so landing spot is deterministic around x=4.0
	exp_dummy.global_position = Vector3(4.0, 0.35, 0.0)
	await physics_frame

	var exp_bolt := WandBolt.new()
	arena.add_child(exp_bolt)
	exp_bolt.launch(null, {"magic_glycerin": 1.0}, Vector3(4.0, 1.5, 0.0), Vector3.DOWN, 5.0, false)
	for _i in 60:
		await physics_frame
		if not is_instance_valid(exp_bolt) or exp_bolt.is_queued_for_deletion():
			break

	_check(particles.combustion_bursts.size() >= 1 and bool(particles.combustion_bursts[0].explosive),
		"Explosive WandBolt triggers explosive combustion_burst on floor impact")
	_check(camera.shakes.size() >= 1,
		"Explosive WandBolt triggers camera shake on floor impact")
	_check(exp_dummy.damage_applied > 0.0 and exp_dummy.burning_applied > 0.0 and exp_dummy.launched,
		"Explosive WandBolt floor impact damages, burns, and launches nearby actor")

	# 3) FloatstoneBolt ground landing applies burning to nearby actor
	particles.clear()
	var fs_dummy := TargetDummy.new()
	arena.add_child(fs_dummy)
	fs_dummy.global_position = Vector3(-4.0 + 0.4, 0.35, 0.0)
	await physics_frame

	var fs_bolt := FloatstoneBolt.new()
	arena.add_child(fs_bolt)
	fs_bolt.launch(null, Vector3(-4.0, 1.4, 0.0), Vector3.DOWN, 12.0, 0.42, 7.2, 5.0)
	for _i in 60:
		await physics_frame
		if not is_instance_valid(fs_bolt) or fs_bolt.is_queued_for_deletion():
			break

	_check(fs_dummy.burning_applied > 0.0,
		"FloatstoneBolt floor impact applies burning to nearby actor (%.2f)" % fs_dummy.burning_applied)

	arena.queue_free()
	await physics_frame

func _test_water_quench_smoke_and_ripples(particles: ParticlesSpy, wake: PondWakeSpy, world: WaterWorldStub) -> void:
	world.water_min_x = -100.0
	var arena := Node3D.new()
	root.add_child(arena)
	_make_floor(arena, WorldController.WATER_LEVEL - 2.0)
	await physics_frame
	await physics_frame

	# 1) Burning WandBolt falling into water -> ripple + black smoke, quenched (no combustion_burst)
	particles.clear()
	wake.clear()
	var fire_bolt := WandBolt.new()
	arena.add_child(fire_bolt)
	fire_bolt.launch(null, {"burning_juice": 1.0}, Vector3(0.0, WorldController.WATER_LEVEL + 1.2, 0.0), Vector3.RIGHT, 1.5, false)
	for _i in 180:
		await physics_frame
		if not is_instance_valid(fire_bolt) or fire_bolt.is_queued_for_deletion():
			break

	_check(wake.splashes.size() == 1 and is_equal_approx(wake.splashes[0].at.y, WorldController.WATER_LEVEL),
		"Burning WandBolt hitting water triggers pond_wake.add_splash at WATER_LEVEL")
	_check(particles.quench_smokes.size() == 1 and is_equal_approx(particles.quench_smokes[0].at.y, WorldController.WATER_LEVEL),
		"Burning WandBolt hitting water triggers world_particles.water_quench_smoke")
	_check(particles.combustion_bursts.is_empty() and particles.wet_splashes.size() == 1,
		"Non-explosive burning WandBolt is quenched in water (wet_splash, no combustion_burst)")

	# 2) Explosive burning WandBolt hitting water -> ripple + stronger black smoke + explosion burst
	particles.clear()
	wake.clear()
	var exp_bolt := WandBolt.new()
	arena.add_child(exp_bolt)
	exp_bolt.launch(null, {"magic_glycerin": 1.0}, Vector3(0.0, WorldController.WATER_LEVEL + 1.2, 0.0), Vector3.DOWN, 4.0, false)
	for _i in 60:
		await physics_frame
		if not is_instance_valid(exp_bolt) or exp_bolt.is_queued_for_deletion():
			break

	_check(wake.splashes.size() == 1 and float(wake.splashes[0].strength) >= 0.99,
		"Explosive WandBolt hitting water triggers strong pond_wake.add_splash")
	_check(particles.quench_smokes.size() == 1 and float(particles.quench_smokes[0].intensity) > 1.0,
		"Explosive burning WandBolt hitting water triggers boosted water_quench_smoke")
	_check(particles.combustion_bursts.size() == 1 and bool(particles.combustion_bursts[0].explosive),
		"Explosive WandBolt still triggers explosive combustion_burst at water surface")

	# 3) Non-burning WandBolt hitting water -> ripple, no black smoke
	particles.clear()
	wake.clear()
	var water_bolt := WandBolt.new()
	arena.add_child(water_bolt)
	water_bolt.launch(null, {"bubble_water": 1.0}, Vector3(0.0, WorldController.WATER_LEVEL + 1.2, 0.0), Vector3.DOWN, 4.0, false)
	for _i in 60:
		await physics_frame
		if not is_instance_valid(water_bolt) or water_bolt.is_queued_for_deletion():
			break

	_check(wake.splashes.size() == 1,
		"Non-burning WandBolt hitting water triggers pond_wake.add_splash")
	_check(particles.quench_smokes.is_empty(),
		"Non-burning WandBolt hitting water does NOT trigger water_quench_smoke")

	# 4) FloatstoneBolt falling into water -> ripple + black smoke, quenched
	particles.clear()
	wake.clear()
	var fs_bolt := FloatstoneBolt.new()
	arena.add_child(fs_bolt)
	fs_bolt.launch(null, Vector3(0.0, WorldController.WATER_LEVEL + 1.0, 0.0), Vector3.RIGHT, 12.0, 0.42, 7.2, 1.5)
	for _i in 180:
		await physics_frame
		if not is_instance_valid(fs_bolt) or fs_bolt.is_queued_for_deletion():
			break

	_check(wake.splashes.size() == 1 and is_equal_approx(wake.splashes[0].at.y, WorldController.WATER_LEVEL),
		"FloatstoneBolt hitting water triggers pond_wake.add_splash at WATER_LEVEL")
	_check(particles.quench_smokes.size() == 1 and is_equal_approx(particles.quench_smokes[0].at.y, WorldController.WATER_LEVEL),
		"FloatstoneBolt hitting water triggers world_particles.water_quench_smoke")
	_check(particles.combustion_bursts.is_empty(),
		"FloatstoneBolt is quenched in water without combustion_burst")

	arena.queue_free()
	await physics_frame

func _test_flying_enemy_hit_and_future_detection(world: WaterWorldStub) -> void:
	world.water_min_x = 1000.0
	var arena := Node3D.new()
	root.add_child(arena)
	_make_floor(arena, 0.0)

	# 1) Generic future flying enemy (MOTION_MODE_FLOATING, without explicit flying_enemies group)
	var flyer := FlyingDummy.new()
	arena.add_child(flyer)
	flyer.global_position = Vector3(5.0, 0.92, 0.0)
	await physics_frame
	await physics_frame

	_check(WandBolt.is_flying_target(flyer),
		"Future MOTION_MODE_FLOATING enemy is auto-detected by WandBolt.is_flying_target")

	# Horizontal bolt fired at cast height y=0.45 passes underneath a 0.34m sphere at y=0.92,
	# but vertical flying forgiveness must register a direct hit.
	var bolt1 := WandBolt.new()
	arena.add_child(bolt1)
	bolt1.launch(null, {"burning_juice": 1.0}, Vector3(0.0, 0.45, 0.0), Vector3.RIGHT, 12.0, false)
	for _i in 60:
		await physics_frame
		if not is_instance_valid(bolt1) or bolt1.is_queued_for_deletion():
			break
	_check(flyer.hit_count == 1,
		"Horizontal WandBolt at y=0.45 hits hovering flying enemy at y=0.92 (hits=%d)" % flyer.hit_count)

	# 2) Lateral wing-graze shot (z=0.55 off center) still hits flying enemy
	flyer.hit_count = 0
	var bolt2 := WandBolt.new()
	arena.add_child(bolt2)
	bolt2.launch(null, {"burning_juice": 1.0}, Vector3(0.0, 0.55, 0.55), Vector3.RIGHT, 12.0, false)
	for _i in 60:
		await physics_frame
		if not is_instance_valid(bolt2) or bolt2.is_queued_for_deletion():
			break
	_check(flyer.hit_count == 1,
		"Slightly off-center WandBolt (z=0.55) connects with flying enemy wingspan (hits=%d)" % flyer.hit_count)

	# 3) Solid wall between caster and flying enemy still blocks the bolt
	flyer.hit_count = 0
	var wall := StaticBody3D.new()
	wall.collision_layer = 2
	var wcol := CollisionShape3D.new()
	var wbox := BoxShape3D.new()
	wbox.size = Vector3(0.4, 3.0, 4.0)
	wcol.shape = wbox
	wall.add_child(wcol)
	wall.position = Vector3(2.5, 1.5, 0.0)
	arena.add_child(wall)
	await physics_frame
	await physics_frame

	var bolt3 := WandBolt.new()
	arena.add_child(bolt3)
	bolt3.launch(null, {"burning_juice": 1.0}, Vector3(0.0, 0.45, 0.0), Vector3.RIGHT, 12.0, false)
	for _i in 60:
		await physics_frame
		if not is_instance_valid(bolt3) or bolt3.is_queued_for_deletion():
			break
	_check(flyer.hit_count == 0,
		"Solid wall blocks WandBolt from hitting flying enemy behind cover (hits=%d)" % flyer.hit_count)

	# 4) FrostBat and CrystalFloatstone are both recognized as flying targets
	var bat := preload("res://scripts/world/frost_bat.gd").new()
	arena.add_child(bat)
	var floatstone := preload("res://scripts/world/crystal_floatstone.gd").new()
	arena.add_child(floatstone)
	floatstone.setup(Vector3(0.0, 0.0, 4.0))
	await physics_frame
	_check(WandBolt.is_flying_target(bat) and bat.is_in_group("flying_enemies"),
		"FrostBat is tagged in flying_enemies and recognized by WandBolt.is_flying_target")
	_check(WandBolt.is_flying_target(floatstone) and floatstone.is_in_group("flying_enemies"),
		"CrystalFloatstone is tagged in flying_enemies and recognized by WandBolt.is_flying_target")
	_check(WandBolt.target_aim_center(floatstone).y > floatstone.global_position.y + 0.4,
		"WandBolt.target_aim_center resolves CrystalFloatstone elevated collider center")

	arena.queue_free()
	await physics_frame
