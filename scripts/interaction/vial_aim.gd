extends Node3D

const Flight := preload("res://scripts/world/thrown_vial.gd")
const PREVIEW_INTERVAL := 0.07
const DOT_COUNT := 58
const MAX_THROW_RANGE := 12.0
const MIN_FLIGHT_TIME := 0.35
const MAX_FLIGHT_TIME := 1.15

var held: ItemInstance
var seconds := 0.0
var dots := MultiMesh.new()
var landing := MeshInstance3D.new()

func _ready() -> void:
	var ink := StandardMaterial3D.new()
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.albedo_color = Color("#d7fff4")
	var dot := BoxMesh.new()
	dot.size = Vector3.ONE * 0.068
	dot.material = ink
	dots.transform_format = MultiMesh.TRANSFORM_3D
	dots.mesh = dot
	dots.instance_count = DOT_COUNT
	var trail := MultiMeshInstance3D.new()
	trail.multimesh = dots
	trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(trail)
	var ring := TorusMesh.new()
	ring.inner_radius = 0.96
	ring.outer_radius = 1.0
	ring.rings = 20
	ring.ring_segments = 5
	ring.material = ink
	landing.mesh = ring
	landing.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(landing)
	cancel()

func begin(item: ItemInstance) -> void:
	if held != null or item == null or item.get_def().shatter_radius <= 0.0:
		return
	held = item
	seconds = 0.0

func cancel() -> void:
	held = null
	seconds = 0.0
	visible = false

func launch_point(player: PlayerController) -> Vector3:
	return player.global_position + Vector3.UP * (0.72 * player.get_body_height())

func launch_velocity(player: PlayerController, aim: Vector3) -> Vector3:
	var start := launch_point(player)
	var delta_xz := Vector3(aim.x - start.x, 0.0, aim.z - start.z)
	var horiz_dist := delta_xz.length()
	var target := aim
	if horiz_dist > MAX_THROW_RANGE:
		var dir := delta_xz / horiz_dist
		target = Vector3(start.x + dir.x * MAX_THROW_RANGE, aim.y, start.z + dir.z * MAX_THROW_RANGE)
		horiz_dist = MAX_THROW_RANGE
	var dy := target.y - start.y
	var flight_time := clampf(0.32 + horiz_dist * 0.068, MIN_FLIGHT_TIME, MAX_FLIGHT_TIME)
	if dy > 0.0:
		var min_climb_time := sqrt(dy * 2.0 / GameConfig.GRAVITY) + 0.22
		flight_time = maxf(flight_time, min_climb_time)
	var vx := (target.x - start.x) / flight_time
	var vz := (target.z - start.z) / flight_time
	var vy := (dy + 0.5 * GameConfig.GRAVITY * flight_time * flight_time) / flight_time
	return Vector3(vx, vy, vz)

func refresh(delta: float, player: PlayerController, aim: Vector3, world: WorldController) -> void:
	seconds = minf(seconds + delta, GameConfig.JUMP_CHARGE_MAX)
	var start := launch_point(player)
	var velocity := launch_velocity(player, aim)
	var space := player.get_world_3d().direct_space_state
	var previous := start
	var count := 0
	var next_dot := PREVIEW_INTERVAL
	global_position = start
	landing.hide()
	for step in range(1, ceili(Flight.MAX_FLIGHT_TIME / Flight.STEP) + 1):
		var time := step * Flight.STEP
		var point := Flight.point_at(start, velocity, time)
		var hit := Flight.contact(space, world, previous, point)
		if not hit.is_empty():
			var normal: Vector3 = hit.normal
			if normal.is_zero_approx():
				normal = Vector3.UP
			var radius := Flight.splash_radius(held)
			landing.global_transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * radius), hit.position + normal * 0.04)
			landing.show()
			break
		if time >= next_dot and count < DOT_COUNT:
			dots.set_instance_transform(count, Transform3D(Basis.IDENTITY, point - start))
			count += 1
			next_dot += PREVIEW_INTERVAL
		previous = point
	dots.visible_instance_count = count
	show()

func release(inventory: Inventory, player: PlayerController, aim: Vector3, world: WorldController) -> bool:
	var parent := world.get_world_items_parent()
	if held == null or held != inventory.get_main_hand_item() or parent == null:
		cancel()
		return false
	var start := launch_point(player)
	var velocity := launch_velocity(player, aim)
	cancel()
	var vessel := inventory.drop_main_hand()
	var projectile := Flight.new()
	parent.add_child(projectile)
	projectile.launch(vessel, start, velocity, world)
	if is_inside_tree():
		get_tree().call_group("shared_enemy_network", "broadcast_projectile_visual", "thrown_vial", {
			"item_id": vessel.item_id,
			"gravity": projectile._gravity_strength,
			"radius": projectile._radius,
			"start": start,
			"velocity": velocity,
		})
	return true
