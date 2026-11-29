extends SceneTree

const Patroller := preload("res://scripts/world/ancient_patroller.gd")
const Court := preload("res://scripts/world/ancient_courtyard.gd")

class FX extends Node:
	var shakes := []
	var waves := []
	var clouds := []
	func shake_impact_at(pos: Vector3, intensity: float) -> void:
		shakes.append([pos, intensity])
	func wake_wave(pos: Vector3) -> void:
		waves.append(pos)
	func dust(pos: Vector3, intensity: float, drift := Vector3.ZERO) -> void:
		clouds.append([pos,intensity,drift])

class Walker extends CharacterBody3D:
	var heading := Vector3.ZERO
	var slams := 0
	func _ready() -> void:
		add_to_group("player")
		collision_layer = 4
		collision_mask = 1 | 2
		var collider := CollisionShape3D.new()
		var shape := CapsuleShape3D.new()
		shape.height = 0.8
		shape.radius = 0.3
		collider.shape = shape
		collider.position.y = 0.4
		add_child(collider)
	func _physics_process(_delta: float) -> void:
		velocity = heading + Vector3.DOWN * 0.5
		move_and_slide()
	func get_interaction_responses(_context: Dictionary) -> Dictionary:
		return {InteractionResolver.DAMAGE_STRENGTH: 1.0}
	func apply_interaction(accepted: Dictionary, context: Dictionary) -> Dictionary:
		if context.get("source") == "古代巡逻者下砸" and is_equal_approx(InteractionResolver.damage_points(accepted.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)), 27.0):
			slams += 1
		return {"damaged":true}

var fx := FX.new()
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	print("[PASS] " if ok else "[FAIL] ",label)
	if not ok:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame

func run() -> void:
	root.add_child(fx)
	fx.add_to_group("world_particles")
	fx.add_to_group("impact_camera")
	await real_court()
	check_collapse_skin()
	await stalled_pursuit()
	await moving_target(false)
	await moving_target(true)
	await moving_target(false, true)
	quit(1 if failures else 0)

func check_collapse_skin() -> void:
	var level := Node3D.new()
	root.add_child(level)
	var enemy := Patroller.new()
	level.add_child(enemy)
	enemy.setup()
	enemy._enter(Patroller.Mode.SLAM_WINDUP)
	enemy.advance_collapse(3.5, true)
	var parts := enemy.find_children("*", "MeshInstance3D", true, false)
	var half_faded := true
	for part: MeshInstance3D in parts:
		var material := part.material_override as ShaderMaterial
		half_faded = half_faded and is_equal_approx(material.get_shader_parameter("collapse_decay"), 0.5)
	enemy.advance_collapse(3.5, false)
	check(parts.size() == 15 and half_faded and enemy.decay == 0.5, "Every shell part tracks exposure and keeps its progress outside collapse")
	enemy.advance_collapse(3.5, true)
	check(enemy.mode == Patroller.Mode.STONE and enemy.collision_layer == 2 and not enemy.is_in_group("enemies"),
			"Full exposure petrifies the patrol into solid scenery")
	level.free()

func real_court() -> void:
	var level := Node3D.new()
	root.add_child(level)
	var gen := BiomeWorldGenerator.new()
	gen.configure(WorldDefinition.create_world_a(779340),779340)
	gen.build_world_sync(level,null,true)
	var court := gen.courtyard
	var enemy: CharacterBody3D = court.root.get_node("AncientPatroller")
	var player: PlayerController = preload("res://scenes/player/player.tscn").instantiate()
	var stats := SlimeStats.new()
	level.add_child(stats)
	level.add_child(player)
	player.setup(stats,null,null)
	var altar := get_first_node_in_group("cognition_altars") as Node3D
	enemy.position = court.local_ground(Court.ALTAR+Vector2(-3.5,0),gen.sample_height)+Vector3.UP*0.04
	player.reset_position(court.root.to_global(court.local_ground(Court.ALTAR+Vector2(3.5,0),gen.sample_height))+Vector3.UP*0.04)
	var opened := false
	var airborne := false
	var reached := false
	var clearance := INF
	for i in 260:
		await physics_frame
		opened = opened or enemy.mode == Patroller.Mode.SLAM_WINDUP
		airborne = airborne or enemy.mode == Patroller.Mode.SLAM_FLIGHT
		var p := altar.to_local(enemy.global_position)
		if absf(p.x) < 0.9 and absf(p.z) < 0.8:
			clearance = minf(clearance,p.y)
		if airborne and enemy.mode == Patroller.Mode.STUN:
			reached = p.x > 2.8
			break
	check(opened and airborne and reached and clearance > 1.46 and clearance < INF and stats.mass < 100,
			"A real altar between a sleeping patrol and Slime prompts a charged leap, clears its stone crown and hits on the far side (%.2f m)" % clearance)
	check(fx.waves.size()==1 and fx.shakes.any(func(e):return is_equal_approx(e[1],1.25))
			and fx.shakes.any(func(e):return e[0].distance_to(enemy.global_position)<0.2 and is_equal_approx(e[1],1.50)) and fx.clouds.any(func(e):return e[1]>1 and e[0].distance_to(enemy.global_position)<0.2),
			"Wake wave, distant-source wake shake, and heavier landing shake and dust occur at their actual positions")
	var contact := player.global_position
	await frames(45)
	var separation := Vector2(player.global_position.x-enemy.global_position.x,player.global_position.z-enemy.global_position.z).length()
	check(separation > 1.2 and player.global_position.distance_to(contact) > 1.2 and not enemy.get_collision_exceptions().has(player) and not player.get_collision_exceptions().has(enemy),
			"Centre impact pushes the live Slime clear of the shell and restores collision on both bodies (%.2f m separation)" % separation)
	player.reset_position(Vector3.ZERO)
	enemy.free()
	enemy = Patroller.new()
	enemy.precinct = court
	enemy.position = court.local_ground(Court.PATROLLER,gen.sample_height)
	court.root.add_child(enemy)
	enemy.setup()
	# Place the patrol above a supported deep tier, then let Jolt drop it into the fissure.
	var bottom := Vector3.INF
	for z in range(-5,1):
		for x in range(-9,-4):
			var p := court.root.to_global(court.local_ground(Vector2(x,z),gen.sample_height))
			if gen.ruin_relief.surface_level(Vector2(p.x,p.z)) <= -2:
				var floor_point: Vector3 = enemy._landing_floor(p)
				if floor_point.is_finite() and (not bottom.is_finite() or floor_point.y < bottom.y):
					bottom = floor_point
	if bottom.is_finite():
		enemy.global_position = bottom + Vector3.UP*0.65
	var touched_bottom := false
	var launched := false
	var escaped := false
	for i in 650:
		await physics_frame
		launched = launched or enemy.mode == Patroller.Mode.SLAM_FLIGHT
		touched_bottom = touched_bottom or (bottom.is_finite() and absf(enemy.global_position.y-bottom.y)<0.08)
		if launched and enemy.mode != Patroller.Mode.SLAM_FLIGHT and gen.ruin_relief.surface_level(Vector2(enemy.global_position.x,enemy.global_position.z)) == 0:
			escaped = true
			break
	check(touched_bottom and launched and escaped and enemy.global_position.y-bottom.y>1.75,
			"Patrol escapes a real multi-tier fissure under its own power without a visible target (climbed %.2f m)" % (enemy.global_position.y-bottom.y))
	level.free()
	await frames(4)

func stalled_pursuit() -> void:
	var arena := Node3D.new()
	root.add_child(arena)
	for spec in [
		[Vector3(0,-0.5,0), Vector3(40,1,40)],
		[Vector3(-1,0.22,0), Vector3(0.12,0.44,2.2)], [Vector3(1,0.22,0), Vector3(0.12,0.44,2.2)],
		[Vector3(0,0.22,-1), Vector3(2.2,0.44,0.12)], [Vector3(0,0.22,1), Vector3(2.2,0.44,0.12)],
	]:
		var body := StaticBody3D.new()
		body.position = spec[0]
		body.collision_layer = 1 if body.position.y < 0 else 2
		var collider := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = spec[1]
		collider.shape = box
		body.add_child(collider)
		arena.add_child(body)
	var target := Walker.new()
	target.position = Vector3(4,0.02,2.5)
	arena.add_child(target)
	var enemy := Patroller.new()
	arena.add_child(enemy)
	enemy.setup()
	enemy._slam_delay = 12.0
	for i in 175:
		await physics_frame
		if enemy.mode == Patroller.Mode.SLAM_WINDUP:
			break
	check(enemy.mode == Patroller.Mode.SLAM_WINDUP and enemy._seen and enemy._slam_delay > 5, "A patrol trapped by low stone with a visible player forces a telegraphed slam")
	enemy._start_search()
	var spread := enemy._search_points.size() >= 6
	for point in enemy._search_points:
		spread = spread and enemy._in_search_area(point) and enemy._flat(point - enemy.last_seen).length() >= 5.49
	check(spread, "Search destinations spread out at least 5.5 metres from the last sighting and stay in the precinct")
	arena.free()
	await frames(2)

func moving_target(dodge: bool, agile := false) -> void:
	var level := Node3D.new()
	root.add_child(level)
	var floor_body := StaticBody3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(40,1,40)
	var collider := CollisionShape3D.new()
	collider.shape = box
	floor_body.position.y = -0.5
	floor_body.add_child(collider)
	level.add_child(floor_body)
	var target := Walker.new()
	target.position = Vector3(2,0.04,-2.7)
	level.add_child(target)
	var enemy := Patroller.new()
	enemy.position = Vector3(-3,0.04,0)
	level.add_child(enemy)
	enemy.setup()
	enemy.set_physics_process(false)
	await frames(5)
	var rushes := 0
	var slams := 0
	if not dodge and not agile:
		target.position.z = 0
		await frames(2)
		enemy._observe()
		enemy._charged_once = true
		enemy._rng.seed = 216
		for i in 150:
			enemy._enter(Patroller.Mode.ALIGN)
			enemy._plan_lane()
			if enemy.mode == Patroller.Mode.WINDUP:
				rushes += 1
			if enemy.mode == Patroller.Mode.SLAM_WINDUP:
				slams += 1
		check(slams>0 and rushes>slams*2 and rushes+slams==150,
				"On clear level ground both attacks are available and charging is more common (%d charges, %d slams)" %[rushes,slams])
		target.position.z = -2.7
	if agile:
		InteractionResolver.consume_sample(enemy, {"potion_jump": 2.0})
	target.heading = Vector3.BACK*3.25
	await frames(3)
	enemy._observe()
	var armed := enemy._prepare_slam(false)
	enemy.set_physics_process(true)
	var flight := false
	var aim := Vector3.ZERO
	var lead_error := INF
	var locked := true
	for i in 190:
		await physics_frame
		if enemy.mode == Patroller.Mode.SLAM_FLIGHT:
			if not flight:
				flight = true
				aim = enemy._slam_target
				var duration := Patroller.SLAM_FLIGHT_TIME / (GameConfig.AGILITY_JUMP_H_MULT if agile else 1.0)
				var expected := target.global_position + target.heading * duration
				lead_error = Vector2(aim.x-expected.x, aim.z-expected.z).length()
				if dodge:
					target.heading = Vector3.LEFT*3.25
			locked = locked and aim.is_equal_approx(enemy._slam_target)
		elif flight and enemy.mode == Patroller.Mode.STUN:
			break
		elif dodge and enemy.mode == Patroller.Mode.SLAM_WINDUP and enemy._timer < 0.34:
			# A feint during the windup must still be accounted for at takeoff.
			target.heading = Vector3.RIGHT * 3.25
	check(armed and flight and lead_error < 0.10 and locked, "Takeoff leads actual movement by flight time and holds its mark throughout (%s, error %.3f m)"%["turn" if dodge else "straight",lead_error])
	check(target.slams == (0 if dodge else 1), "Turning during the flight dodges the impact" if dodge else "Holding the same course takes precisely one landing hit")
	if not dodge and not agile:
		enemy.rush_dir = Vector3.RIGHT
		var start := enemy.global_position
		var dust_start := fx.clouds.size()
		enemy._enter(Patroller.Mode.RUSH)
		await frames(18)
		var trail := fx.clouds.slice(dust_start).filter(func(e): return e[2].dot(Vector3.LEFT) > 0.8)
		check(trail.size() >= 2 and trail[0][0].distance_to(trail[-1][0]) > 0.45 and enemy.global_position.x > start.x + 1.2,
				"A live charge leaves successive rearward dust puffs at different world positions")
	level.free()
	await frames(3)
