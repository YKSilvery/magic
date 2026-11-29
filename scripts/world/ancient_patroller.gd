extends CharacterBody3D

const Precinct = preload("res://scripts/world/ancient_courtyard.gd")
const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")

enum Mode { DORMANT, WAKING, ALIGN, WINDUP, RUSH, STUN, SEARCH, AIRBORNE, STONE, SLAM_WINDUP, SLAM_FLIGHT }

const SIGHT := 10.0
const WALK_SPEED := 2.45
const RUSH_PEAK_SPEED := 16.0
const RUSH_ACCEL_TIME := 0.12
const RUSH_DRIVE_TIME := 0.17
const RUSH_DRAG := 2.9
const RUSH_TIME := 1.46
const SHELL_SIZE := Vector3(1.05, 1.36, 1.05)
const WINDUP_SECONDS := 0.68
const MAX_HP := 74.0
const DAMAGE_RESPONSES := {"impact": 1.0, "hammer": 1.30, "pick": 0.65, "cut": 0.25, InteractionResolver.DAMAGE_STRENGTH: 1.0}
const SLAM_WINDUP_TIME := 0.88
const SLAM_FLIGHT_TIME := 1.24
const SLAM_RADIUS := 1.40

var effects := StatusEffects.new()
var mode := Mode.DORMANT
var hp := MAX_HP
var decay := 0.0
var last_seen := Vector3.ZERO
var rush_dir := Vector3.FORWARD
var precinct: Precinct
var _seen := false
var _timer := 0.0
var _think := 0.0
var _search_left := 0.0
var _last_seen_deadline := 0.0
var _visited_last := false
var _search_points := PackedVector3Array()
var _rush_time := 0.0
var _rush_hit := false
var _rush_dust := 0.0
var _charged_once := false
var _slam_delay := 0.0
var _align_time := 0.0
var _pursuit_anchor := Vector3.INF
var _stalled_seconds := 0.0
var _low_cover := false
var _escape_jump := false
var _slam_start := Vector3.ZERO
var _slam_target := Vector3.ZERO
var _slam_time := 0.0
var _slam_flight_duration := SLAM_FLIGHT_TIME
var _slam_height_multiplier := 1.0
var _slam_interrupted := false
var _wet_drip_credit := 0.0
var _wet_world: Node
var _ignored_player: PhysicsBody3D
var _shell := BoxShape3D.new()
var _clearance := BoxShape3D.new()
var _last_plan_target := Vector3.INF
var _blocked_goal := Vector3.INF
var _blocked_for := 0.0
var _probe_in := 0.0
var _nudge_to := Vector3.INF
var _walk_origin := Vector3.ZERO
var _air_peak := 0.0
var _home_local := Vector3.ZERO
var _path := PackedVector3Array()
var _waypoint := 0
var _player: Node3D
var _case := Node3D.new()
var _cap := Node3D.new()
var _seam: ShaderMaterial
var _shell_materials: Array[ShaderMaterial] = []
var _rng := RandomNumberGenerator.new()
var _network_spawn := ""
var _replica_position := Vector3.INF
var _replica_rotation := 0.0

func setup() -> void:
	add_to_group("enemies")
	add_to_group("network_enemies")
	add_to_group("collapse_enemies")
	collision_layer = 2 | 128
	collision_mask = 1 | 2 | 4
	floor_snap_length = 0.35
	_home_local = position
	if is_inside_tree():
		_network_spawn = str(Vector3i((global_position * 100.0).round()))
	_rng.seed = hash(position)
	_shell.size = SHELL_SIZE
	_clearance.size = SHELL_SIZE + Vector3(0.10, -0.20, 0.10)
	var shape := CollisionShape3D.new()
	shape.position.y = 0.68
	shape.shape = _shell
	add_child(shape)
	_build_shell()
	var sensor := Area3D.new()
	sensor.collision_layer = 0
	sensor.collision_mask = 8
	var touch := CollisionShape3D.new()
	var envelope := BoxShape3D.new()
	envelope.size = Vector3(1.74, 1.85, 1.74)
	touch.shape = envelope
	touch.position.y = 0.73
	sensor.add_child(touch)
	sensor.body_entered.connect(_hit_by_loose_item)
	add_child(sensor)

func _build_shell() -> void:
	var stone := ItemMeshBuilder.make_toon_material(Color("#a5a18e"))
	var pale := ItemMeshBuilder.make_toon_material(Color("#c0bda2"))
	var moss := ItemMeshBuilder.make_toon_material(Color("#798756"))
	var dark := ItemMeshBuilder.make_toon_material(Color("#655f52"))
	_seam = ItemMeshBuilder.make_toon_material(Color("#857d65"))
	_shell_materials = [stone, pale, moss, dark, _seam]
	add_child(_case)
	_case.add_child(_cap)
	_block(_case, Vector3(0, 0.14, 0), Vector3(1.18, 0.28, 1.12), stone)
	_block(_case, Vector3(0, 0.50, 0), Vector3(1.02, 0.51, 1.05), pale)
	_block(_case, Vector3(0, 0.79, 0), Vector3(0.98, 0.12, 0.98), dark)
	_block(_case, Vector3(0, 0.80, 0), Vector3(1.01, 0.04, 1.01), _seam)
	_block(_cap, Vector3(0.018, 1.015, -0.01), Vector3(1.05, 0.39, 1.03), stone)
	_block(_cap, Vector3(-0.045, 1.26, 0.015), Vector3(1.17, 0.18, 1.14), pale)
	for i in 5:
		var offset := Vector3(-0.39 + i * 0.13, 1.365, 0.27 - absf(2 - i) * 0.09)
		_block(_cap, offset, Vector3(0.19, 0.035, 0.26), moss)
	for side in [-1, 1]:
		_block(_case, Vector3(0.25, 0.46, side * 0.53), Vector3(0.1, 0.44, 0.025), dark)
		_block(_case, Vector3(side * 0.52, 0.58, -0.12), Vector3(0.035, 0.07, 0.42), _seam)

func _block(parent: Node3D, pos: Vector3, size: Vector3, material: Material) -> void:
	var piece := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	piece.mesh = box
	piece.material_override = material
	piece.position = pos
	parent.add_child(piece)

func _selectable(on: bool) -> void:
	set_collision_layer_value(5, on)
	if on and not is_in_group("interactables"):
		add_to_group("interactables")
	elif not on and is_in_group("interactables"):
		remove_from_group("interactables")

func _enter(next: Mode, seconds := 0.0) -> void:
	mode = next
	_case.scale = Vector3.ONE
	_case.position.y = 0
	_timer = seconds
	if next == Mode.WAKING:
		_shake(1.25)
		get_tree().call_group("world_particles", "wake_wave", global_position)
		_charged_once = false
	if next == Mode.RUSH:
		_charged_once = true
		_rush_time = 0.0
		_rush_dust = 0.0
		_rush_hit = false
	if next in [Mode.RUSH, Mode.SLAM_FLIGHT]:
		if _player is PhysicsBody3D and not is_instance_valid(_ignored_player):
			_ignored_player = _player
			add_collision_exception_with(_ignored_player)
			_ignored_player.add_collision_exception_with(self)
	if next == Mode.ALIGN:
		_align_time = 0.0
		_last_plan_target = Vector3.INF
		_nudge_to = Vector3.INF
		_probe_in = 0.0
	_cap.position.y = 0.09 if next in [Mode.ALIGN, Mode.SEARCH, Mode.RUSH] else 0.0
	var color := Color("#dda454") if next in [Mode.WINDUP, Mode.RUSH, Mode.SLAM_FLIGHT, Mode.SLAM_WINDUP] else Color("#8bb6a0")
	if next in [Mode.DORMANT, Mode.STONE]:
		color = Color("#817b69")
	_seam.set_shader_parameter("albedo_color", color)
	_seam.set_shader_parameter("emission_color", color)
	_seam.set_shader_parameter("emission_strength", 0.65 if next in [Mode.WINDUP, Mode.SLAM_WINDUP] else 0.0)
	_selectable(next not in [Mode.DORMANT, Mode.STONE])
	if next in [Mode.STUN, Mode.WAKING, Mode.WINDUP, Mode.SLAM_WINDUP, Mode.DORMANT]:
		velocity.x = 0
		velocity.z = 0

func _flat(diff: Vector3) -> Vector3:
	return Vector3(diff.x, 0, diff.z)

# Sweep the body's full width above a small floor clearance. The navmesh supplies the
# walkable surface; this query adds the wider machine's margin against live obstacles.
func _sweep_clear(a: Vector3, b: Vector3, breakables := false) -> bool:
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _clearance
	query.collision_mask = 2
	var skip: Array[RID] = [get_rid()]
	var space := get_world_3d().direct_space_state
	var start := Transform3D(global_basis, a + Vector3.UP * 0.80)
	var motion := b - a
	while true:
		query.exclude = skip
		query.transform = start
		query.motion = motion
		var fraction := space.cast_motion(query)
		var end := 1.0
		if fraction.size() == 2 and fraction[0] < 0.9999:
			end = minf(1.0, fraction[1] + 0.012 / maxf(0.012, motion.length()))
		query.transform.origin = start.origin + end * motion
		query.motion = Vector3.ZERO
		var hits := space.intersect_shape(query, 8)
		if hits.is_empty():
			return end >= 0.9999
		for hit in hits:
			var body: Variant = hit.collider
			if not breakables or not body is ResourceNode or not body.get_interaction_responses({"ram": true}).has("impact"):
				return false
			skip.append(hit.rid)
	return false

func _choose_player() -> void:
	_player = get_tree().get_first_node_in_group("player") as Node3D
	var best := INF
	if _player is PlayerController and _player.slime_stats != null and not _player.slime_stats.is_dead:
		best = global_position.distance_squared_to(_player.global_position)
	for candidate in get_tree().get_nodes_in_group("network_players"):
		if not candidate.visible:
			continue
		var distance := global_position.distance_squared_to(candidate.global_position)
		if distance < best and _in_court(candidate.global_position, 1.5):
			_player = candidate
			best = distance

func _observe() -> void:
	if not is_instance_valid(_player) or mode not in [Mode.RUSH, Mode.SLAM_FLIGHT, Mode.SLAM_WINDUP]:
		_choose_player()
	_seen = false
	_low_cover = false
	if not is_instance_valid(_player) or (_player is PlayerController and _player.slime_stats != null and _player.slime_stats.is_dead):
		return
	var pos := _player.global_position
	if global_position.distance_squared_to(pos) > SIGHT * SIGHT or not _in_court(pos, 1.5):
		return
	# Sight cannot pass through a solid wall, even if a breakable object is in front of it.
	var cast := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * 0.98, pos + Vector3.UP * 0.45, 3, [get_rid()])
	var space := get_world_3d().direct_space_state
	var hit := space.intersect_ray(cast)
	if not hit.is_empty() and hit.collider.is_in_group("cognition_altars"):
		# The crown can see across an altar, but a wall behind it still breaks sight.
		var eye_height := maxf(pos.y, global_position.y) + 1.72
		cast.from.y = eye_height
		cast.to.y = eye_height
		_low_cover = space.intersect_ray(cast).is_empty()
	_seen = hit.is_empty() or _low_cover
	if _seen:
		last_seen = pos

func _in_court(world_pos: Vector3, extra := 0.0) -> bool:
	if precinct != null:
		var point := Vector2(world_pos.x, world_pos.z)
		return precinct.contains(point, 1.6 + extra) or precinct.overlaps_masonry(point, 1.6 + extra)
	var local := get_parent_node_3d().to_local(world_pos)
	var extent := Precinct.HALF_EXTENT
	return absf(local.x) <= extent.x + extra and absf(local.z) <= extent.y + extra

func _route(dest: Vector3) -> PackedVector3Array:
	var map := get_world_3d().navigation_map
	if NavigationServer3D.map_get_iteration_id(map) <= 0 or NavigationServer3D.map_get_regions(map).is_empty():
		return PackedVector3Array([global_position, dest]) if _sweep_clear(global_position, dest) else PackedVector3Array()
	var projected := NavigationServer3D.map_get_closest_point(map, dest)
	if projected.distance_to(dest) > 1.6:
		return PackedVector3Array()
	var route := NavigationServer3D.map_get_path(map, global_position, projected, true)
	if route.is_empty() or route[-1].distance_to(projected) > 0.65:
		return PackedVector3Array()
	for point in route:
		if not _in_court(point, 1.4):
			return PackedVector3Array()
	return route

func _route_length(route: PackedVector3Array) -> float:
	var length := global_position.distance_to(route[0])
	for i in range(1, route.size()):
		length += route[i - 1].distance_to(route[i])
	return length

func _set_path(route: PackedVector3Array) -> void:
	_path = route
	_waypoint = 1 if route.size() > 1 else 0
	_nudge_to = Vector3.INF
	_walk_origin = Vector3.INF
	_probe_in = 0.0

func _detour_step(dir: Vector3, waypoint: Vector3) -> Vector3:
	var best := Vector3.INF
	var best_cost := INF
	var map := get_world_3d().navigation_map
	var mapped := NavigationServer3D.map_get_iteration_id(map) > 0 and not NavigationServer3D.map_get_regions(map).is_empty()
	for angle: float in [-40, 40, -68, 68, -95, 95, -120, 120]:
		var candidate := global_position + dir.rotated(Vector3.UP, deg_to_rad(angle)) * 1.1
		if not _in_court(candidate, 1.0) or (mode == Mode.SEARCH and _visited_last and not _in_search_area(candidate)):
			continue
		if mapped:
			var snap := NavigationServer3D.map_get_closest_point(map, candidate)
			if _flat(snap - candidate).length() > 0.28 or absf(snap.y - candidate.y) > 0.7:
				continue
			candidate = snap
		if not _sweep_clear(global_position, candidate):
			continue
		var cost := _flat(waypoint - candidate).length()
		if not _sweep_clear(candidate, waypoint):
			cost += 2.0
		if cost < best_cost:
			best_cost = cost
			best = candidate
	return best

func _walk(dt: float) -> bool:
	while _waypoint < _path.size() and _flat(_path[_waypoint] - global_position).length() < 0.18:
		_waypoint += 1
	var dir := Vector3.ZERO
	if _waypoint < _path.size():
		var waypoint := _path[_waypoint]
		dir = _flat(waypoint - global_position).normalized()
		_probe_in -= dt
		if _nudge_to.is_finite() and _flat(_nudge_to - global_position).length() < 0.15:
			_nudge_to = Vector3.INF
			_probe_in = 0.0
		if _probe_in <= 0.0:
			var stuck := _flat(global_position - _walk_origin).length() < 0.08 * (1.0 - decay)
			_walk_origin = global_position
			_probe_in = 0.30
			# A funnel corner is safe for the Slime but can sit inside this wider shell's
			# margin. Once around it, rejoin the next nearby segment instead of doubling back.
			if _flat(waypoint - global_position).length() < 1.35:
				var ahead_index := _waypoint
				for i in range(_waypoint + 1, _path.size()):
					if _flat(_path[i] - global_position).length() >= 2.25:
						break
					if _sweep_clear(global_position, _path[i]):
						ahead_index = i
				if ahead_index > _waypoint:
					_waypoint = ahead_index
					waypoint = _path[_waypoint]
					dir = _flat(waypoint - global_position).normalized()
					_nudge_to = Vector3.INF
					stuck = false
			var ahead := global_position.move_toward(waypoint, 0.82)
			if stuck or (not _nudge_to.is_finite() and not _sweep_clear(global_position, ahead)):
				_nudge_to = _detour_step(dir, waypoint)
				if not _nudge_to.is_finite():
					# Try another firing lane instead of repeatedly choosing the same blocked endpoint.
					_blocked_goal = _path[-1]
					_blocked_for = 1.8
					_set_path(PackedVector3Array())
					dir = Vector3.ZERO
		if _nudge_to.is_finite():
			dir = _flat(_nudge_to - global_position).normalized()
	var speed := WALK_SPEED * (1.0 - decay) * effects.get_movement_multiplier()
	velocity.x = dir.x * speed
	velocity.z = dir.z * speed
	_case.position.y = absf(sin(Time.get_ticks_msec() * 0.009)) * 0.045 if dir != Vector3.ZERO else 0.0
	_ground_move(dt)
	return dir == Vector3.ZERO

func _ground_move(dt: float) -> void:
	velocity.y = -0.45 if is_on_floor() else velocity.y - GameConfig.GRAVITY * dt
	move_and_slide()

func _plan_lane() -> void:
	var frame := get_parent_node_3d().global_basis.orthonormalized()
	var here := get_parent_node_3d().to_local(global_position)
	var target := get_parent_node_3d().to_local(last_seen)
	var diff := target - here
	if _slam_delay <= 0.0 and (_low_cover or _align_time >= 3.5 or diff.y > 0.85):
		if _prepare_slam(false):
			return
	if absf(diff.y) < 1.0 and minf(absf(diff.x), absf(diff.z)) < 0.51 and _flat(diff).length() < 8.6:
		var axis := Vector3.RIGHT * signf(diff.x) if absf(diff.x) > absf(diff.z) else Vector3.BACK * signf(diff.z)
		var heading := _flat(frame * axis).normalized()
		var travel := maxf(absf(diff.x), absf(diff.z))
		var end := global_position + heading * travel
		end.y = last_seen.y
		if axis.length_squared() > 0 and _sweep_clear(global_position, end, true):
			if _charged_once and _slam_delay <= 0.0 and _rng.randf() < 0.17 and _prepare_slam(false):
				return
			rush_dir = heading
			_enter(Mode.WINDUP, WINDUP_SECONDS)
			return
	if _waypoint < _path.size() and _last_plan_target.distance_to(last_seen) < 0.55:
		return
	_last_plan_target = last_seen
	var shortest := INF
	var best := PackedVector3Array()
	# Check both nearest perpendicular feet, then alternate offsets if either foot lies in masonry.
	for axis in [Vector3.RIGHT, Vector3.BACK]:
		var shift := (here - target).dot(axis)
		for spacing in [clampf(shift, -7.0, 7.0), -2.6, 2.6, -5.2, 5.2]:
			if absf(spacing) < 1.4:
				continue
			var dest := get_parent_node_3d().to_global(target + axis * spacing)
			if not _in_court(dest) or (_blocked_for > 0.0 and dest.distance_to(_blocked_goal) < 1.25) or not _sweep_clear(dest, last_seen, true):
				continue
			var route := _route(dest)
			if route.size() < 2:
				continue
			var length := _route_length(route)
			if length < shortest:
				best = route
				shortest = length
	# Keep closing the distance if every attack lane is blocked.
	if best.is_empty() and (_blocked_for <= 0.0 or last_seen.distance_to(_blocked_goal) >= 1.25):
		best = _route(last_seen)
	_set_path(best)

# The ground and the airborne shell use the same physics geometry as the Slime.
func _landing_floor(at: Vector3) -> Vector3:
	if not _in_court(at):
		return Vector3.INF
	var high := maxf(global_position.y, at.y) + 3.6
	var low := minf(global_position.y, at.y) - 3.5
	var query := PhysicsRayQueryParameters3D.create(Vector3(at.x, high, at.z), Vector3(at.x, low, at.z), 1, [get_rid()])
	var space := get_world_3d().direct_space_state
	var hit := space.intersect_ray(query)
	if hit.is_empty() or hit.normal.y < 0.78:
		return Vector3.INF
	var landing: Vector3 = hit.position
	for corner: Vector3 in [Vector3(-0.43,0,-0.43), Vector3(0.43,0,-0.43), Vector3(-0.43,0,0.43), Vector3(0.43,0,0.43)]:
		var point := landing + global_basis * corner
		query.from = point + Vector3.UP * 0.38
		query.to = point - Vector3.UP * 0.38
		hit = space.intersect_ray(query)
		if hit.is_empty() or hit.normal.y < 0.70:
			return Vector3.INF
	return landing

func _arc_point(start: Vector3, target: Vector3, t: float, height_multiplier: float) -> Vector3:
	# Constant horizontal velocity and constant downward acceleration.
	var pos := start.lerp(target, t)
	var rise := (3.35 + maxf(0, target.y - start.y) * 0.65) * height_multiplier
	pos.y = lerpf(start.y, target.y, t) + 4.0 * rise * t * (1.0 - t)
	return pos

func _arc_clear(landing: Vector3, height_multiplier := 0.0) -> bool:
	if not landing.is_finite() or _flat(landing - global_position).length() > 14 or absf(landing.y - global_position.y) > 3.5:
		return false
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _shell
	query.collision_mask = 3
	query.exclude = [get_rid()]
	var space := get_world_3d().direct_space_state
	var here := global_position
	if height_multiplier <= 0.0:
		height_multiplier = effects.get_jump_vertical_multiplier()
	for i in range(1, 13):
		var point := _arc_point(global_position, landing, i / 12.0, height_multiplier)
		query.transform = Transform3D(global_basis, here + Vector3.UP * 0.72)
		query.motion = point - here
		if space.cast_motion(query)[0] < 0.999:
			return false
		here = point
	return true

func _escape_landing() -> Vector3:
	var toward := _flat(last_seen - global_position) if _seen else _flat(get_parent_node_3d().to_global(_home_local) - global_position)
	if toward.length_squared() < 0.01:
		toward = Vector3.RIGHT
	toward = toward.normalized()
	var shelf := Vector3.INF
	for distance: float in [3.0, 4.8, 6.3]:
		for turn: int in [0, -1, 1, -2, 2, -3, 3, 4]:
			var probe := global_position + toward.rotated(Vector3.UP, turn * PI/4) * distance
			var ground := _landing_floor(probe)
			if not ground.is_finite() or ground.y < global_position.y + 0.75 or (shelf.is_finite() and ground.y <= shelf.y + 0.05):
				continue
			if _arc_clear(ground):
				shelf = ground
				if ground.y >= get_parent_node_3d().to_global(_home_local).y - 0.35:
					return ground
	return shelf

func _prepare_slam(escape: bool, stuck := false) -> bool:
	var landing := _landing_floor(last_seen) if _seen else Vector3.INF
	if stuck and not _arc_clear(landing):
		# The target may be brushing a pillar. Aim for nearby clear footing
		# inside the impact radius before giving up the jump.
		var facing := _flat(global_position - last_seen).normalized()
		for i in 8:
			var near := _landing_floor(last_seen + facing.rotated(Vector3.UP, i * TAU / 8) * 1.15)
			if _arc_clear(near):
				landing = near
				break
	if not _arc_clear(landing) or (escape and landing.y < global_position.y + 0.75):
		if not escape:
			_slam_delay = 0.85
			return false
		landing = _escape_landing()
	if not landing.is_finite():
		_slam_delay = 0.85
		return false
	_escape_jump = escape
	_slam_target = landing
	_enter(Mode.SLAM_WINDUP, SLAM_WINDUP_TIME)
	return true

func _launch_slam() -> void:
	# Sample the strength at takeoff so prediction, clearance and actual flight agree.
	var horizontal_multiplier := effects.get_jump_horizontal_multiplier()
	_slam_height_multiplier = effects.get_jump_vertical_multiplier()
	if horizontal_multiplier <= 0.0 or _slam_height_multiplier <= 0.0:
		_slam_delay = 0.85
		_enter(Mode.STUN, 0.3)
		return
	_slam_flight_duration = SLAM_FLIGHT_TIME / horizontal_multiplier
	_observe()
	if _seen:
		var motion := _flat(_player.get_real_velocity()) if _player is CharacterBody3D else Vector3.ZERO
		var predicted := _landing_floor(_player.global_position + motion * _slam_flight_duration)
		if _arc_clear(predicted, _slam_height_multiplier) and (not _escape_jump or predicted.y > global_position.y + 0.75):
			_slam_target = predicted
	if not _arc_clear(_slam_target, _slam_height_multiplier):
		_slam_delay = 0.85
		_enter(Mode.STUN, 0.3)
		return
	_slam_start = global_position
	_slam_time = 0.0
	_slam_interrupted = false
	_enter(Mode.SLAM_FLIGHT)
	velocity = Vector3.ZERO

func _fly_slam(dt: float) -> void:
	var next := minf(1.0, _slam_time + dt / _slam_flight_duration)
	var motion: Vector3
	if _slam_interrupted or _slam_time >= 1.0:
		velocity = Vector3.DOWN * (maxf(3.5, -velocity.y) + GameConfig.GRAVITY * dt)
		motion = velocity * dt
	else:
		motion = _arc_point(_slam_start, _slam_target, next, _slam_height_multiplier) - _arc_point(_slam_start, _slam_target, _slam_time, _slam_height_multiplier)
		velocity = motion / dt
	_slam_time = next
	var hit := move_and_collide(motion)
	if hit:
		if hit.get_normal().y >= 0.65 and motion.y < 0:
			_land_slam()
		else:
			_slam_interrupted = true
			velocity = Vector3.ZERO

func _land_slam() -> void:
	velocity = Vector3.ZERO
	_slam_delay = 2.8
	_enter(Mode.STUN, 0.95)
	_shake(1.50)
	get_tree().call_group("world_particles", "dust", global_position, 1.60)
	if not is_instance_valid(_player):
		return
	var delta := _player.global_position - global_position
	if _flat(delta).length() > SLAM_RADIUS or absf(delta.y) > 1.2:
		return
	var line := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP*0.45, _player.global_position + Vector3.UP*0.45, 3, [get_rid()])
	if get_world_3d().direct_space_state.intersect_ray(line).is_empty():
		var impulse := Vector3.ZERO
		if _player is PhysicsBody3D or _player.is_in_group("network_players"):
			# The Slime can be exactly under the base. Use the approach heading at centre,
			# and slide the knockback around a wall if it would pin both bodies together.
			var away := _flat(delta)
			if away.length_squared() < 0.16:
				away = _flat(_slam_target - _slam_start)
			away = away.normalized() if away.length_squared() > 0.001 else rush_dir
			var pose := _player.global_transform
			pose.origin.y += 0.10
			if _player is PhysicsBody3D:
				for turn in [0.0, -PI/4, PI/4, -PI/2, PI/2, PI]:
					var flank := away.rotated(Vector3.UP, turn)
					if not _player.test_move(pose, flank * 1.55):
						away = flank
						break
			impulse = away * 3.5 + Vector3.UP * 3.2
		_strike_current_player(27.0, impulse, "古代巡逻者下砸")

func _start_search() -> void:
	_enter(Mode.SEARCH)
	_search_left = 8.0
	_visited_last = false
	_search_points.clear()
	# Explore nearby sightlines around the remembered position before giving up.
	# Search destinations come only from memory, even if the player keeps moving.
	var heading := _flat(last_seen - global_position).normalized()
	if heading.is_zero_approx():
		heading = Vector3.FORWARD
	for sector in 12:
		var angle := (sector + _rng.randf_range(-0.4, 0.4)) * TAU / 12.0
		var dest := last_seen + heading.rotated(Vector3.UP, angle) * _rng.randf_range(5.5, 10.0)
		if _in_search_area(dest):
			_search_points.append(dest)
	velocity.x = 0.0
	velocity.z = 0.0
	var route := _route(last_seen)
	var distance := SIGHT if route.is_empty() else _route_length(route)
	_last_seen_deadline = minf(10.0, maxf(SIGHT, distance) / WALK_SPEED + 1.0)
	_set_path(route)

func _in_search_area(point: Vector3) -> bool:
	if precinct != null:
		return precinct.contains(Vector2(point.x, point.z))
	return _in_court(point)

func _search_route_inside(route: PackedVector3Array) -> bool:
	for i in range(1, route.size()):
		var steps := maxi(1, ceili(route[i - 1].distance_to(route[i])))
		for j in range(1, steps + 1):
			if not _in_search_area(route[i - 1].lerp(route[i], float(j) / steps)):
				return false
	return true

func _search_nearby() -> void:
	var best := PackedVector3Array()
	var best_index := -1
	var shortest := INF
	for i in _search_points.size():
		var dest := _search_points[i]
		var route := _route(dest)
		if route.size() < 2 or _flat(route[-1] - global_position).length() < 3.0 or not _search_route_inside(route):
			continue
		var length := _route_length(route)
		if length < shortest:
			shortest = length
			best = route
			best_index = i
	if best_index >= 0:
		_search_points.remove_at(best_index)
	_set_path(best)

func _update_wetness(delta: float) -> void:
	if not is_instance_valid(_wet_world):
		_wet_world = get_tree().get_first_node_in_group("world_controller")
	var contact := is_instance_valid(_wet_world) and bool(_wet_world.is_touching_water(global_position, SHELL_SIZE.x * 0.45))
	effects.set_wet_contact(contact)
	var strength := effects.get_strength("wet")
	if strength <= 0.0:
		_wet_drip_credit = 0.0
		return
	_wet_drip_credit += 14.0 * strength * delta
	if _wet_drip_credit >= 1.0:
		_wet_drip_credit -= 1.0
		get_tree().call_group("world_particles", "wet_drip_from", self)

func wet_drip_origin(direction: Vector3, clearance: float) -> Vector3:
	var pose := _case.global_transform
	var ray := pose.basis.inverse() * direction
	var span := maxf(absf(ray.x) / 0.59, absf(ray.z) / 0.57)
	return pose * Vector3(0, 0.52, 0) + direction * (1.0 / maxf(span, 0.001) + clearance)

func blocks_wet_drip(point: Vector3, clearance: float) -> bool:
	var pose := _case.global_transform
	var hit := pose.affine_inverse() * point
	var scale := pose.basis.get_scale().abs()
	var gap := Vector3.ONE * clearance / scale
	return absf(hit.x) <= 0.59 + gap.x and absf(hit.z) <= 0.57 + gap.z and hit.y >= -gap.y and hit.y <= 1.46 + gap.y

func _physics_process(delta: float) -> void:
	var network := _enemy_network()
	if network != null and network.is_replica():
		if _replica_position.is_finite():
			global_position = global_position.lerp(_replica_position, 1.0 - exp(-15.0 * delta))
			rotation.y = lerp_angle(rotation.y, _replica_rotation, 1.0 - exp(-15.0 * delta))
		return
	_replica_position = Vector3.INF
	if _seam == null or mode == Mode.STONE:
		return
	_update_wetness(delta)
	if mode not in [Mode.RUSH, Mode.SLAM_FLIGHT] and is_instance_valid(_ignored_player):
		if not _player_in_sweep(global_position, global_position):
			_restore_player_collision()
	_blocked_for = maxf(0.0, _blocked_for - delta)
	_slam_delay = maxf(0.0, _slam_delay - delta)
	_think -= delta
	var consider := _think <= 0
	if consider:
		_think = 0.24
		_observe()
		# After a fall, climb back to the patrol floor even with the Slime out of sight.
		if mode in [Mode.DORMANT, Mode.ALIGN, Mode.SEARCH] and _slam_delay <= 0.0 and is_on_floor() and position.y < _home_local.y - 0.75:
			if mode == Mode.DORMANT:
				_enter(Mode.WAKING, 0.48)
				return
			if _prepare_slam(true):
				return
	# Net displacement across replans detects both a jam and back-and-forth
	# motion. Brief windups or stuns do not erase a failed pursuit.
	if not _seen or mode not in [Mode.ALIGN, Mode.WINDUP, Mode.RUSH, Mode.STUN] or not _pursuit_anchor.is_finite() or _flat(global_position - _pursuit_anchor).length() > 1.0:
		_pursuit_anchor = global_position
		_stalled_seconds = 0.0
	elif mode in [Mode.ALIGN, Mode.RUSH]:
		_stalled_seconds += delta * (1.0 - decay)
	match mode:
		Mode.DORMANT:
			if _seen:
				_enter(Mode.WAKING, 0.48)
			elif not is_on_floor():
				_ground_move(delta)
		Mode.WAKING, Mode.STUN:
			_ground_move(delta)
			_timer -= delta * (1.0 - decay)
			_cap.position.y = absf(sin(_timer * 23)) * 0.055
			if _timer <= 0:
				if _seen:
					_enter(Mode.ALIGN)
					_think = 0
				else:
					_start_search()
		Mode.ALIGN:
			_align_time += delta
			if not _seen:
				_start_search()
				return
			if consider:
				if _stalled_seconds >= 1.25:
					_stalled_seconds = 0.0
					if _prepare_slam(false, true):
						return
				_plan_lane()
			if mode == Mode.ALIGN:
				_walk(delta)
		Mode.WINDUP:
			_ground_move(delta)
			_timer -= delta * (1.0 - decay)
			_cap.position.y = absf(sin(_timer * 40)) * 0.08
			if _timer <= 0:
				_enter(Mode.RUSH)
		Mode.RUSH:
			_rush(delta)
		Mode.SLAM_WINDUP:
			_ground_move(delta)
			_timer -= delta * (1.0 - decay)
			var charged := 1.0 - clampf(_timer / SLAM_WINDUP_TIME, 0.0, 1.0)
			_cap.position.y = -0.14 * charged
			_case.scale = Vector3(1.0 + charged * 0.08, 1.0 - charged * 0.13, 1.0 + charged * 0.08)
			if _timer <= 0:
				_launch_slam()
		Mode.SLAM_FLIGHT:
			_fly_slam(delta)
		Mode.SEARCH:
			if _seen:
				_enter(Mode.ALIGN)
				_think = 0
				return
			var arrived := _walk(delta)
			if _visited_last:
				_search_left -= delta
			else:
				_last_seen_deadline -= delta
				# A closing gate or impassable ledge can cut off the recorded position.
				if arrived or _last_seen_deadline <= 0.0:
					_visited_last = true
					_set_path(PackedVector3Array())
			if _search_left <= 0:
				_enter(Mode.DORMANT)
			elif arrived and consider:
				_search_nearby()
		Mode.AIRBORNE:
			_air_peak = maxf(_air_peak, global_position.y)
			velocity.y -= GameConfig.GRAVITY * delta
			move_and_slide()
			if is_on_floor() and velocity.y <= 0:
				_enter(Mode.STUN, 1.2)
				var height := _air_peak - global_position.y - GameConfig.FALL_DAMAGE_HEIGHT_THRESHOLD
				if height > 0:
					InteractionResolver.apply_damage_points(self, height * GameConfig.FALL_DAMAGE_PER_METER, {"source": "机关坠落"})

# Integral of a short powered stroke followed by exponential drag. Taking the
# difference across a tick also handles ticks crossing the peak or the release.
static func rush_distance(t: float) -> float:
	var accel := clampf(t, 0.0, RUSH_ACCEL_TIME)
	var drive := clampf(t - RUSH_ACCEL_TIME, 0.0, RUSH_DRIVE_TIME)
	var coast := maxf(0.0, t - RUSH_ACCEL_TIME - RUSH_DRIVE_TIME)
	return RUSH_PEAK_SPEED * (0.5 * accel * accel / RUSH_ACCEL_TIME + drive + (1.0 - exp(-RUSH_DRAG * coast)) / RUSH_DRAG)

func _player_in_sweep(start: Vector3, end: Vector3) -> bool:
	if is_instance_valid(_player) and _player.is_in_group("network_players"):
		var closest := Geometry3D.get_closest_point_to_segment(_player.global_position, start, end) if start != end else start
		var offset := _player.global_position - closest
		return _flat(offset).length_squared() <= 1.1 * 1.1 and absf(offset.y) < 1.2
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _shell
	query.transform = Transform3D(global_basis, start + Vector3.UP * 0.68)
	query.margin = 0.015
	query.collision_mask = 4
	var excluded: Array[RID] = []
	for avatar in get_tree().get_nodes_in_group("network_players"):
		if avatar is CollisionObject3D:
			excluded.append(avatar.get_rid())
	query.exclude = excluded
	var space := get_world_3d().direct_space_state
	if not space.intersect_shape(query, 1).is_empty():
		return true
	query.motion = end - start
	return query.motion.length_squared() > 0.000001 and space.cast_motion(query)[0] < 1.0

func _restore_player_collision() -> void:
	if is_instance_valid(_ignored_player):
		remove_collision_exception_with(_ignored_player)
		_ignored_player.remove_collision_exception_with(self)
	_ignored_player = null

func _exit_tree() -> void:
	_restore_player_collision()

func _rush(dt: float) -> void:
	var agility := effects.get_movement_multiplier()
	var next := minf(RUSH_TIME, _rush_time + dt * (1.0 - decay) * agility)
	var speed := (rush_distance(next) - rush_distance(_rush_time)) / dt
	_rush_time = next
	velocity.x = rush_dir.x * speed
	velocity.z = rush_dir.z * speed
	var before := global_position
	_ground_move(dt)
	_rush_dust -= dt
	if _rush_dust <= 0.0 and speed > 3.0:
		_rush_dust = 0.085
		get_tree().call_group("world_particles", "dust", global_position - rush_dir * 0.48, clampf(speed / RUSH_PEAK_SPEED, 0.2, 0.85), -rush_dir)
	if speed > 0.0 and not _rush_hit and is_instance_valid(_player) and _player_in_sweep(before, global_position):
		_rush_hit = true
		# Agility changes when the rush arrives while the attack retains its phase-based strength.
		var strength := clampf(speed / (RUSH_PEAK_SPEED * agility), 0.0, 1.0)
		var launch := rush_dir * lerpf(0.6, 5.4, strength) + Vector3.UP * lerpf(1.2, 9.0, strength)
		_strike_current_player(lerpf(3.0, 27.0, strength), launch, "古代巡逻者冲撞")
		_shake(lerpf(0.20, 0.85, strength))
	for i in get_slide_collision_count():
		var hit := get_slide_collision(i)
		if absf(hit.get_normal().y) > 0.63 or hit.get_normal().dot(rush_dir)>-0.15:
			continue
		var body := hit.get_collider()
		if body is ResourceNode:
			if body.remaining_yield <= 0:
				continue
			var broken: Variant = InteractionResolver.resolve(body, {"impact": 160.0}, {"ram": true, "hit_from": before})
			if broken is Dictionary:
				get_tree().call_group("shared_harvest", "record_enemy_ram", body, before)
			if broken is Dictionary and broken.get("depleted", false):
				get_tree().call_group("world_loot_spawners", "spawn_harvest_loot", body.item_id, int(broken.get("dropped", 0)), body.global_position)
				_shake(0.45)
				continue
		if body == _player:
			continue
		_shake(0.80)
		_enter(Mode.STUN, 1.25)
		return
	if _rush_time >= RUSH_TIME or not _in_court(global_position, 0.5):
		_enter(Mode.STUN, 0.8)

func _shake(strength: float) -> void:
	get_tree().call_group("impact_camera", "shake_impact_at", global_position, strength)

func launch_from_trap(launch: Vector3) -> void:
	var network := _enemy_network()
	if mode == Mode.STONE or (network != null and network.is_replica()):
		return
	_enter(Mode.AIRBORNE)
	_air_peak = global_position.y
	velocity = launch

func _hit_by_loose_item(body: Node3D) -> void:
	if not body is PhysicalItem or mode == Mode.STONE or hp <= 0 or body.is_claimed:
		return
	var towards := (global_position + Vector3.UP * 0.66 - body.global_position).normalized()
	var closing: float = body.linear_velocity.dot(towards)
	if closing < 2.4:
		return
	var force: float = body.get_total_mass() * closing
	if force >= 0.6:
		InteractionResolver.apply_damage_points(self, clampf(force * 8.0, 3.0, 30.0), {"source": "投掷物"})

func get_interaction_responses(_context: Dictionary) -> Dictionary:
	if mode == Mode.STONE or hp <= 0.0:
		return {}
	return effects.get_responses().merged(DAMAGE_RESPONSES)

func apply_interaction(accepted: Dictionary, context: Dictionary) -> Dictionary:
	if mode == Mode.STONE or hp <= 0.0:
		return {}
	var network := _enemy_network()
	if network != null and network.is_replica():
		if String(context.get("source", "")) == "古代穿刺机关":
			return {}
		network.forward_hit(self, accepted, context)
		for channel in DAMAGE_RESPONSES:
			if float(accepted.get(channel, 0.0)) > 0.0:
				return {"damaged": true, "tool_wear": 2.0}
		return {}
	var result := effects.apply_properties(accepted)
	var loss := 0.0
	for channel in InteractionResolver.SIGNED_RESTORATION:
		if not accepted.has(channel):
			continue
		var amount := InteractionResolver.restoration_amount(channel, accepted[channel], MAX_HP)
		var before := hp
		hp = maxf(hp + minf(0.0, amount), 0.0)
		result[channel] = hp - before
		loss += maxf(0.0, before - hp)
	for channel in DAMAGE_RESPONSES:
		if not accepted.has(channel):
			continue
		var amount := float(accepted[channel])
		if channel == InteractionResolver.DAMAGE_STRENGTH:
			amount = InteractionResolver.damage_points(amount)
		var before := hp
		hp = maxf(0.0, hp - maxf(amount, 0.0))
		result[channel] = before - hp
		loss += result[channel]
	if loss <= 0.0:
		return result
	if hp <= 0:
		if network != null:
			network.mark_dead(self)
		_selectable(false)
		set_physics_process(false)
		get_tree().call_group("world_loot_spawners", "spawn_burst_loot", ["mat_metal", "mat_parts", "mat_crystal"][_rng.randi_range(0, 2)], _rng.randi_range(1, 2), global_position)
		queue_free()
	elif mode == Mode.DORMANT:
		_enter(Mode.WAKING, 0.48)
	result["damaged"] = true
	result["tool_wear"] = 2.0
	return result

var _flame_interval := 0.0

func tick_status_effects(dt: float) -> void:
	_flame_interval = maxf(0.0, _flame_interval - dt)
	var burning := effects.get_strength(StatusEffects.BURNING)
	if _flame_interval <= 0.0 and burning > 0.0 and hp > 0.0 and is_inside_tree():
		get_tree().call_group("world_particles", "actor_flames", global_position + Vector3.UP * 1.1, 0.60, burning)
		_flame_interval = 0.075
	var network := _enemy_network()
	if network == null or not network.is_replica():
		InteractionResolver.apply_damage_points(self, effects.tick(dt), {"source": "燃烧", "direct": false})

func get_hover_info(detailed: bool) -> Dictionary:
	var body := "古代机关"
	if detailed:
		body = "机壳 %.0f / %.0f" % [hp, MAX_HP]
		var status := effects.describe()
		if not status.is_empty():
			body += "\n" + status
	return {"title": "古代巡逻者", "body": body, "accent": Color("#d8ba7e")}

func advance_collapse(dt: float, exposed: bool) -> void:
	var network := _enemy_network()
	if (network != null and network.is_replica()) or not exposed or mode == Mode.STONE or hp <= 0:
		return
	decay = minf(1.0, decay + dt / 7.0)
	for material in _shell_materials:
		material.set_shader_parameter("collapse_decay", decay)
	if decay >= 0.9999:
		_enter(Mode.STONE)
		_restore_player_collision()
		# The petrified block remains a solid part of the ruins.
		velocity = Vector3.ZERO
		collision_layer = 2
		remove_from_group("enemies")
		remove_from_group("collapse_enemies")
		set_physics_process(false)


func _enemy_network() -> Node:
	return get_tree().get_first_node_in_group("shared_enemy_network") if is_inside_tree() else null

func _strike_current_player(damage: float, impulse: Vector3, source: String) -> void:
	if _player.is_in_group("network_players"):
		var network := _enemy_network()
		if network != null:
			network.strike_player(_player, damage, impulse, source)
		return
	InteractionResolver.apply_damage_points(_player, damage, {"source": source, "direct": true})
	if _player.has_method("launch_from_trap"):
		_player.launch_from_trap(impulse)

func enemy_network_id() -> String:
	if _network_spawn.is_empty() and is_inside_tree():
		_network_spawn = str(Vector3i((global_position * 100.0).round()))
	return _network_spawn

func enemy_network_state() -> Array:
	return [global_position, rotation.y, mode, hp, decay, _case.scale, _case.position.y, _cap.position.y, effects.snapshot_strengths()]

func apply_enemy_network_state(state: Array) -> void:
	if not _replica_position.is_finite() or global_position.distance_squared_to(state[0]) > 8.0 * 8.0:
		global_position = state[0]
		rotation.y = state[1]
	_replica_position = state[0]
	_replica_rotation = state[1]
	if mode != state[2]:
		_restore_player_collision()
		_player = null
		_enter(state[2])
		if mode == Mode.STONE:
			collision_layer = 2
	hp = state[3]
	if decay != state[4]:
		decay = state[4]
		for material in _shell_materials:
			material.set_shader_parameter("collapse_decay", decay)
	_case.scale = state[5]
	_case.position.y = state[6]
	_cap.position.y = state[7]
	effects.load_strengths(state[8])
