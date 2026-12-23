extends CharacterBody3D

const HuntLoot := preload("res://scripts/data/hunt_loot.gd")
const Precinct = preload("res://scripts/world/ancient_courtyard.gd")
const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")
const WorldHPBar := preload("res://scripts/visual/world_hp_bar.gd")
const TreasureChest := preload("res://scripts/world/treasure_chest.gd")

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
const INTERCEPT_FIT_EPS := 0.03
const INTERCEPT_SAMPLES := 28
const INTERCEPT_BISECT_ITERS := 18
const INTERCEPT_MAX_TARGET_SPEED := 7.5
const MAX_HP := 560.0
const DAMAGE_RESPONSES := {"impact": 1.0, "pick": 1.15, "cut": 0.25, InteractionResolver.DAMAGE_STRENGTH: 1.0}
const SLAM_WINDUP_TIME := 0.88
const SLAM_FLIGHT_TIME := 1.24
const SLAM_RADIUS := 1.40

var effects := StatusEffects.new()
var gravity_motion := AlchemicalForces.GravityMotion.new()
var mode := Mode.DORMANT
var hp := MAX_HP
var decay := 0.0
var last_seen := Vector3.ZERO
var rush_dir := Vector3.FORWARD
var _rush_lane_end := Vector3.ZERO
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
var _vel_track_node: Node3D = null
var _vel_track_pos := Vector3.INF
var _target_vel := Vector3.ZERO
var _case := Node3D.new()
var _cap := Node3D.new()
var _hp_bar_mesh: MeshInstance3D = null
var _hp_bar_mat: ShaderMaterial = null
var _hit_flash := 0.0
var _frost_visual := 0.0
var _knockback_velocity := Vector3.ZERO
var _blind_panic_timer := 0.0
var _blind_panic_dir := Vector3.ZERO
var _blind_panic_retarget := 0.0
var _blind_panic_hint := Vector3.ZERO
const HIT_FLASH_DURATION := 0.14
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
	_build_hp_bar()

func _build_hp_bar() -> void:
	var bar := WorldHPBar.attach(self, Vector3(0.0, SHELL_SIZE.y + 0.58, 0.0))
	_hp_bar_mesh = bar.mesh
	_hp_bar_mat = bar.material
	_update_hp_bar_visual()

func _update_hp_bar_visual() -> void:
	if _hp_bar_mesh == null or not is_instance_valid(_hp_bar_mesh):
		return
	var show_bar := mode != Mode.STONE and hp > 0.0 and hp < MAX_HP - 0.001
	_hp_bar_mesh.visible = show_bar
	if show_bar and _hp_bar_mat != null:
		_hp_bar_mat.set_shader_parameter("ratio", clampf(hp / MAX_HP, 0.0, 1.0))

func _trigger_hit_flash() -> void:
	_hit_flash = HIT_FLASH_DURATION
	for material in _shell_materials:
		material.set_shader_parameter("hit_flash", 1.0)

func _update_hit_flash(delta: float) -> void:
	if _hit_flash <= 0.0:
		return
	_hit_flash = maxf(0.0, _hit_flash - delta)
	var strength := clampf(_hit_flash / HIT_FLASH_DURATION, 0.0, 1.0)
	for material in _shell_materials:
		material.set_shader_parameter("hit_flash", strength)

func _update_frost_visual(delta: float) -> void:
	var target := clampf(effects.get_strength("frost"), 0.0, 1.0)
	if absf(target - _frost_visual) <= 0.0005:
		return
	_frost_visual = move_toward(_frost_visual, target, delta * 3.2)
	if absf(_frost_visual - target) <= 0.001:
		_frost_visual = target
	for material in _shell_materials:
		material.set_shader_parameter("frost_amount", _frost_visual)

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
	_update_hp_bar_visual()
	if next in [Mode.STUN, Mode.WAKING, Mode.WINDUP, Mode.SLAM_WINDUP, Mode.DORMANT]:
		velocity.x = 0
		velocity.z = 0

func _flat(diff: Vector3) -> Vector3:
	return Vector3(diff.x, 0, diff.z)

func _face_direction(world_dir: Vector3, dt: float, turn_speed := 10.0) -> void:
	var flat_dir := _flat(world_dir)
	if flat_dir.length_squared() <= 0.0001:
		return
	var parent := get_parent_node_3d()
	var local_dir := _flat(parent.global_basis.orthonormalized().inverse() * flat_dir) if parent != null else flat_dir
	if local_dir.length_squared() <= 0.0001:
		return
	var target_yaw := atan2(-local_dir.x, -local_dir.z)
	rotation.y = lerp_angle(rotation.y, target_yaw, 1.0 - exp(-turn_speed * dt))

# Sweep the body's full width above a small floor clearance. The navmesh supplies the
# walkable surface; this query adds the wider machine's margin against live obstacles.
func _sweep_clear(a: Vector3, b: Vector3, breakables := true, align_to_motion := false) -> bool:
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _clearance
	# Include solid terrain/fixtures as well as props; the player is the destination.
	query.collision_mask = 3 if align_to_motion else 2
	var skip: Array[RID] = [get_rid()]
	var space := get_world_3d().direct_space_state
	var sweep_basis := global_basis
	if align_to_motion:
		var flat_motion := _flat(b - a)
		if flat_motion.length_squared() > 0.0001:
			sweep_basis = Basis.looking_at(flat_motion.normalized(), Vector3.UP)
	var start := Transform3D(sweep_basis, a + Vector3.UP * 0.80)
	var motion := b - a
	while true:
		query.exclude = skip
		query.transform = start
		# cast_motion ignores colliders already intersecting the starting box.
		# This matters when turning the wide shell next to a pillar or doorway.
		query.motion = Vector3.ZERO
		if align_to_motion:
			var overlaps := space.intersect_shape(query, 8)
			for hit in overlaps:
				var obstacle: Variant = hit.collider
				if not breakables or not obstacle is ResourceNode or not obstacle.can_break_with_ram():
					return false
				skip.append(hit.rid)
			if not overlaps.is_empty():
				continue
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
			if not breakables or not body is ResourceNode or not body.can_break_with_ram():
				return false
			skip.append(hit.rid)
	return false

func _choose_player() -> void:
	_player = null
	var best := INF
	var local_player := get_tree().get_first_node_in_group("player") as Node3D
	if local_player is PlayerController and local_player.slime_stats != null and not local_player.slime_stats.is_dead:
		if _in_court(local_player.global_position, 1.5):
			_player = local_player
			best = global_position.distance_squared_to(local_player.global_position)
	for candidate in get_tree().get_nodes_in_group("network_players"):
		if not candidate.visible:
			continue
		var distance := global_position.distance_squared_to(candidate.global_position)
		if distance < best and _in_court(candidate.global_position, 1.5):
			_player = candidate
			best = distance
	if _player == null:
		_player = local_player

func _observe() -> void:
	if not is_instance_valid(_player) or mode not in [Mode.RUSH, Mode.SLAM_FLIGHT, Mode.SLAM_WINDUP]:
		_choose_player()
	_seen = false
	_low_cover = false
	if not is_instance_valid(_player):
		return
	if _player is PlayerController and _player.slime_stats != null and _player.slime_stats.is_dead:
		return
	if _player.is_in_group("network_players") and not _player.visible:
		return
	var pos := _player.global_position
	if PersistentBase.is_in_safe_zone(get_tree(), pos) or PersistentBase.is_in_safe_zone(get_tree(), global_position, 0.5):
		return
	var eff_sight := _effective_sight()
	if global_position.distance_squared_to(pos) > eff_sight * eff_sight or not _in_court(pos, 1.5):
		return
	# Sight cannot pass through a solid wall, even if a breakable object is in front of it.
	var cast := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * 0.98, pos + Vector3.UP * 0.45, 3, [get_rid()])
	var hit := _first_sight_blocker(cast)
	if not hit.is_empty() and hit.collider.is_in_group("cognition_altars"):
		# The crown can see across an altar, but a wall behind it still breaks sight.
		var eye_height := maxf(pos.y, global_position.y) + 1.72
		cast.from.y = eye_height
		cast.to.y = eye_height
		_low_cover = _first_sight_blocker(cast).is_empty()
	_seen = hit.is_empty() or _low_cover
	if _seen:
		last_seen = pos

func _first_sight_blocker(cast: PhysicsRayQueryParameters3D) -> Dictionary:
	var space := get_world_3d().direct_space_state
	var excluded := cast.exclude
	while true:
		var hit := space.intersect_ray(cast)
		if hit.is_empty() or not hit.collider is ResourceNode or not hit.collider.can_break_with_ram():
			return hit
		excluded.append(hit.rid)
		cast.exclude = excluded
	return {}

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
	# The shared navmesh has holes at resource sites. Prefer the straight approach
	# through one only if the terrain underneath supports the whole crossing.
	if not _sweep_clear(global_position, dest, false, true) and _sweep_clear(global_position, dest, true, true):
		var steps := maxi(1, ceili(global_position.distance_to(dest) / 0.65))
		var supported := true
		for i in range(1, steps + 1):
			var at := global_position.lerp(dest, float(i) / steps)
			var floor_point := _landing_floor(at)
			if not floor_point.is_finite() or absf(at.y - floor_point.y) > floor_snap_length:
				supported = false
				break
		if supported:
			return PackedVector3Array([global_position, dest])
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
	if dir != Vector3.ZERO:
		_face_direction(dir, dt, 8.0)
	_case.position.y = absf(sin(Time.get_ticks_msec() * 0.009)) * 0.045 if dir != Vector3.ZERO else 0.0
	_ground_move(dt)
	# Walking cannot destroy a resource. Wind up a real ram when one is in the
	# chosen path instead of repeatedly walking into it or detouring around it.
	if not dir.is_zero_approx() and is_on_wall():
		for i in get_slide_collision_count():
			var hit := get_slide_collision(i)
			var body := hit.get_collider()
			if not body is ResourceNode or not body.can_break_with_ram() or hit.get_normal().dot(dir) >= -0.15:
				continue
			var end := global_position + dir * minf(rush_distance(RUSH_TIME), _flat(_path[_waypoint] - global_position).length())
			if _sweep_clear(global_position, end, true, true):
				velocity.x = 0.0
				velocity.z = 0.0
				_rush_lane_end = end
				rush_dir = dir
				_enter(Mode.WINDUP, WINDUP_SECONDS)
				break
	return dir == Vector3.ZERO

func _effective_sight() -> float:
	return SIGHT * effects.get_sight_range_multiplier()

func _pick_blind_panic_dir(hint_dir: Vector3 = Vector3.ZERO) -> Vector3:
	var base_dir := _flat(hint_dir)
	for _attempt in 6:
		var cand: Vector3
		if base_dir.length_squared() > 0.0001:
			var angle := _rng.randf_range(-0.95, 0.95) if _rng.randf() < 0.55 else _rng.randf_range(-PI, PI)
			cand = base_dir.normalized().rotated(Vector3.UP, angle)
		else:
			var angle := _rng.randf_range(0.0, TAU)
			cand = Vector3(sin(angle), 0.0, cos(angle))
		if _in_court(global_position + cand * 1.8, 0.5):
			return cand
	var to_home := _flat(get_parent_node_3d().to_global(_home_local) - global_position) if get_parent_node_3d() != null else Vector3.FORWARD
	return to_home.normalized() if to_home.length_squared() > 0.0001 else Vector3.FORWARD

func _ground_move(dt: float) -> void:
	var base_vx := velocity.x
	var base_vz := velocity.z
	var kb_active := _knockback_velocity.length_squared() > 0.0001
	if kb_active:
		velocity.x = base_vx + _knockback_velocity.x
		velocity.z = base_vz + _knockback_velocity.z
		_knockback_velocity = _knockback_velocity.move_toward(Vector3.ZERO, 14.0 * dt)
	velocity.y = -0.45 if is_on_floor() else velocity.y - GameConfig.GRAVITY * dt
	gravity_motion.slide(self)
	_knockback_velocity = AlchemicalForces.resolve_wall_impact(self, _knockback_velocity)
	if kb_active:
		if is_on_wall():
			_knockback_velocity = Vector3.ZERO
		velocity.x = base_vx
		velocity.z = base_vz

func _update_target_velocity(dt: float) -> void:
	if not is_instance_valid(_player):
		_vel_track_node = null
		_vel_track_pos = Vector3.INF
		_target_vel = Vector3.ZERO
		return
	if _player is CharacterBody3D:
		var vel := _flat((_player as CharacterBody3D).velocity)
		_target_vel = _target_vel.lerp(vel, minf(1.0, dt * 14.0))
		_vel_track_node = _player
		_vel_track_pos = _player.global_position
		return
	var pos := _player.global_position
	if _vel_track_node == _player and _vel_track_pos.is_finite() and dt > 0.0001:
		var inst_vel := _flat(pos - _vel_track_pos) / dt
		if inst_vel.length() <= 14.0:
			_target_vel = _target_vel.lerp(inst_vel, minf(1.0, dt * 10.0))
	else:
		_target_vel = Vector3.ZERO
	_vel_track_node = _player
	_vel_track_pos = pos

func _get_target_velocity() -> Vector3:
	if is_instance_valid(_player) and _player is CharacterBody3D:
		var raw := _flat((_player as CharacterBody3D).velocity)
		if raw.length_squared() > _target_vel.length_squared():
			return raw
	return _target_vel

## Solves for the earliest intercept time t_rush in [0, RUSH_TIME / rush_rate]
## where the patroller's decaying-speed rush_distance(t_rush * rush_rate) matches
## the horizontal distance to target_pos + target_vel * (windup_delay + t_rush)
## within fit_eps meters.
static func solve_rush_intercept(
	origin: Vector3,
	target_pos: Vector3,
	target_vel: Vector3,
	windup_delay: float = WINDUP_SECONDS,
	rush_rate: float = 1.0,
	fit_eps: float = INTERCEPT_FIT_EPS
) -> Dictionary:
	var p0 := Vector3(target_pos.x - origin.x, 0.0, target_pos.z - origin.z)
	var v := Vector3(target_vel.x, 0.0, target_vel.z)
	var v_len := v.length()
	if v_len > INTERCEPT_MAX_TARGET_SPEED:
		v = v * (INTERCEPT_MAX_TARGET_SPEED / v_len)
	var rate := maxf(0.1, rush_rate)
	var delay := maxf(0.0, windup_delay)
	var t_max := RUSH_TIME / rate
	var eps := maxf(0.001, fit_eps)

	var fallback_dir := p0.normalized() if p0.length_squared() > 0.0001 else Vector3.FORWARD
	var offset0 := p0 + v * delay
	var dist0 := offset0.length()
	if dist0 <= eps:
		return {
			"valid": true,
			"dir": fallback_dir,
			"point": Vector3(origin.x + offset0.x, target_pos.y, origin.z + offset0.z),
			"rush_time": 0.0,
			"error": dist0,
		}

	var t_lo := 0.0
	var f_lo := -dist0
	var found_bracket := false
	var t_hi := 0.0
	var f_hi := f_lo
	var best_err := absf(f_lo)

	for i in range(1, INTERCEPT_SAMPLES + 1):
		var t := t_max * (float(i) / float(INTERCEPT_SAMPLES))
		var pred := p0 + v * (delay + t)
		var f := rush_distance(minf(RUSH_TIME, t * rate)) - pred.length()
		best_err = minf(best_err, absf(f))
		if absf(f) <= eps:
			var hit_dir := pred.normalized() if pred.length_squared() > 0.0001 else fallback_dir
			return {
				"valid": true,
				"dir": hit_dir,
				"point": Vector3(origin.x + pred.x, target_pos.y, origin.z + pred.z),
				"rush_time": t,
				"error": absf(f),
			}
		if f_lo <= 0.0 and f >= 0.0:
			t_hi = t
			f_hi = f
			found_bracket = true
			break
		t_lo = t
		f_lo = f

	if not found_bracket:
		return {
			"valid": false,
			"dir": fallback_dir,
			"point": target_pos,
			"rush_time": t_max,
			"error": best_err,
		}

	var t_mid := 0.5 * (t_lo + t_hi)
	var f_mid := f_hi
	for _iter in range(INTERCEPT_BISECT_ITERS):
		t_mid = 0.5 * (t_lo + t_hi)
		var pred_mid := p0 + v * (delay + t_mid)
		f_mid = rush_distance(minf(RUSH_TIME, t_mid * rate)) - pred_mid.length()
		if absf(f_mid) <= eps:
			break
		if f_mid < 0.0:
			t_lo = t_mid
		else:
			t_hi = t_mid

	var final_offset := p0 + v * (delay + t_mid)
	var final_err := absf(f_mid)
	var final_dir := final_offset.normalized() if final_offset.length_squared() > 0.0001 else fallback_dir
	return {
		"valid": final_err <= eps,
		"dir": final_dir,
		"point": Vector3(origin.x + final_offset.x, target_pos.y, origin.z + final_offset.z),
		"rush_time": t_mid,
		"error": final_err,
	}

func _plan_lane() -> void:
	var diff := last_seen - global_position
	var flat_diff := _flat(diff)
	var dist := flat_diff.length()
	if _slam_delay <= 0.0 and (_low_cover or _align_time >= 3.5 or diff.y > 0.85):
		if _prepare_slam(false):
			return
	if absf(diff.y) < 1.0 and dist > 0.05 and dist < 8.6:
		var windup_delay := WINDUP_SECONDS / maxf(0.1, 1.0 - decay)
		var rush_rate := maxf(0.1, (1.0 - decay) * effects.get_movement_multiplier())
		var intercept := solve_rush_intercept(global_position, last_seen, _get_target_velocity(), windup_delay, rush_rate)
		var chosen_heading := Vector3.ZERO
		if bool(intercept.get("valid", false)):
			var pred_point: Vector3 = intercept["point"]
			var pred_dir: Vector3 = intercept["dir"]
			var pred_dist := _flat(pred_point - global_position).length()
			if pred_dist > 0.05 and _in_court(pred_point, 1.4):
				var pred_end := global_position + pred_dir * pred_dist
				pred_end.y = last_seen.y
				if _sweep_clear(global_position, pred_end, true, true):
					chosen_heading = pred_dir
					_rush_lane_end = pred_end
		if chosen_heading == Vector3.ZERO:
			var heading := flat_diff / dist
			var end := global_position + heading * dist
			end.y = last_seen.y
			if _sweep_clear(global_position, end, true, true):
				chosen_heading = heading
				_rush_lane_end = end
		if chosen_heading != Vector3.ZERO:
			if _charged_once and _slam_delay <= 0.0 and _rng.randf() < 0.17 and _prepare_slam(false):
				return
			rush_dir = chosen_heading
			_enter(Mode.WINDUP, WINDUP_SECONDS)
			return
	if _waypoint < _path.size() and _last_plan_target.distance_to(last_seen) < 0.55:
		return
	_last_plan_target = last_seen
	var shortest := INF
	var best := PackedVector3Array()
	# Sample clear firing lanes around the target in all directions when direct charge is blocked or out of range.
	var away := -flat_diff / dist if dist > 0.05 else Vector3.FORWARD
	var probe_dist := clampf(dist, 2.6, 6.8)
	# A short step beside the current lane can clear a corner even without a
	# baked navigation path to one of the positions surrounding the target.
	var side := away.cross(Vector3.UP)
	for width: float in [1.4, 2.8]:
		if dist >= 8.6 or absf(diff.y) >= 1.0:
			break
		for sign_x: float in [-1.0, 1.0]:
			var dest := _landing_floor(global_position + side * width * sign_x)
			if not dest.is_finite() or absf(dest.y - global_position.y) > 0.35 or (_blocked_for > 0.0 and dest.distance_to(_blocked_goal) < 1.25):
				continue
			if not _sweep_clear(global_position, dest, true, true) or not _sweep_clear(dest, last_seen, true, true):
				continue
			_set_path(PackedVector3Array([global_position, dest]))
			return
	for angle: float in [0.0, PI / 4.0, -PI / 4.0, PI / 2.0, -PI / 2.0, 3.0 * PI / 4.0, -3.0 * PI / 4.0, PI]:
		var dir := away.rotated(Vector3.UP, angle)
		var dest := last_seen + dir * (probe_dist if angle == 0.0 else 3.2)
		if not _in_court(dest) or (_blocked_for > 0.0 and dest.distance_to(_blocked_goal) < 1.25) or not _sweep_clear(dest, last_seen, true, true):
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
	motion += gravity_motion.drift_velocity(velocity, dt) * dt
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
	var net := _enemy_network()
	if net != null and net.has_method("broadcast_combat_event"):
		net.broadcast_combat_event("patroller_slam_land", global_position)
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
	_update_hit_flash(delta)
	_update_frost_visual(delta)
	if hp > 0.0 and mode != Mode.STONE:
		ALCHEMICAL_FORCES.emit_actor_gravity(self, effects.get_strength("gravity"), delta)
	var network := _enemy_network()
	if network != null and network.is_replica():
		if _replica_position.is_finite():
			global_position = global_position.lerp(_replica_position, 1.0 - exp(-15.0 * delta))
			rotation.y = lerp_angle(rotation.y, _replica_rotation, 1.0 - exp(-15.0 * delta))
		if mode != Mode.STONE:
			_update_wetness(delta)
			if mode == Mode.RUSH:
				_rush_dust -= delta
				if _rush_dust <= 0.0:
					_rush_dust = 0.085
					get_tree().call_group("world_particles", "dust", global_position, 0.75)
		return
	_replica_position = Vector3.INF
	if _seam == null or mode == Mode.STONE:
		return
	_update_wetness(delta)
	if mode not in [Mode.RUSH, Mode.SLAM_FLIGHT] and is_instance_valid(_ignored_player):
		if not _player_in_sweep(global_position, global_position):
			_restore_player_collision()
	if effects.is_paralyzed():
		velocity.x = 0.0
		velocity.z = 0.0
		_ground_move(delta)
		return
	_blocked_for = maxf(0.0, _blocked_for - delta)
	_slam_delay = maxf(0.0, _slam_delay - delta)
	_think -= delta
	_update_target_velocity(delta)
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
			elif not is_on_floor() or _knockback_velocity.length_squared() > 0.0001 or not gravity_motion.impulse.is_zero_approx():
				velocity.x = 0.0
				velocity.z = 0.0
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
			if _seen and _timer > WINDUP_SECONDS * 0.62:
				var rem_delay := _timer / maxf(0.1, 1.0 - decay)
				var rush_rate := maxf(0.1, (1.0 - decay) * effects.get_movement_multiplier())
				var refine := solve_rush_intercept(global_position, last_seen, _get_target_velocity(), rem_delay, rush_rate)
				if bool(refine.get("valid", false)):
					var pred_point: Vector3 = refine["point"]
					var pred_dir: Vector3 = refine["dir"]
					var pred_dist := _flat(pred_point - global_position).length()
					if pred_dist > 0.05 and _in_court(pred_point, 1.4):
						var pred_end := global_position + pred_dir * pred_dist
						pred_end.y = last_seen.y
						if _sweep_clear(global_position, pred_end, true, true):
							rush_dir = pred_dir
							_rush_lane_end = pred_end
			_face_direction(rush_dir, delta, 12.0)
			_timer -= delta * (1.0 - decay)
			_cap.position.y = absf(sin(_timer * 40)) * 0.08
			if _timer <= 0:
				var lane_length := maxf(0.0, (_rush_lane_end - global_position).dot(rush_dir))
				var end := global_position + rush_dir * lane_length
				end.y = _rush_lane_end.y
				if not _sweep_clear(global_position, end, true, true):
					_enter(Mode.ALIGN)
					_think = 0.0
					return
				_enter(Mode.RUSH)
		Mode.RUSH:
			_rush(delta)
		Mode.SLAM_WINDUP:
			_ground_move(delta)
			_face_direction(_slam_target - global_position, delta, 10.0)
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
				_blind_panic_timer = 0.0
				_enter(Mode.ALIGN)
				_think = 0
				return
			if _blind_panic_timer > 0.0:
				_blind_panic_timer = maxf(0.0, _blind_panic_timer - delta)
				_blind_panic_retarget -= delta
				if _blind_panic_retarget <= 0.0 or _blind_panic_dir.length_squared() <= 0.0001 or is_on_wall() or not _in_court(global_position + _blind_panic_dir * 1.4, 0.5):
					_blind_panic_retarget = _rng.randf_range(0.95, 1.25)
					_blind_panic_dir = _pick_blind_panic_dir(_blind_panic_hint if _rng.randf() < 0.5 else Vector3.ZERO)
				var pdir := _blind_panic_dir
				if PersistentBase.is_in_safe_zone(get_tree(), global_position + pdir * 2.0, 0.5):
					var away_base := PersistentBase.get_safe_zone_repel_dir(get_tree(), global_position)
					if away_base.length_squared() > 0.0001:
						pdir = away_base
						_blind_panic_dir = pdir
				var panic_speed := WALK_SPEED * 1.15 * (1.0 - decay) * effects.get_movement_multiplier()
				velocity.x = pdir.x * panic_speed
				velocity.z = pdir.z * panic_speed
				_face_direction(pdir, delta, 8.0)
				_case.position.y = absf(sin(Time.get_ticks_msec() * 0.011)) * 0.045
				_ground_move(delta)
				return
			var arrived := _walk(delta)
			if mode != Mode.SEARCH:
				return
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
			gravity_motion.slide(self)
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
	_face_direction(rush_dir, dt, 16.0)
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
		if absf(hit.get_normal().y) > 0.63:
			continue
		var body := hit.get_collider()
		# Even a glancing contact with the side of the shell clears a fragile prop.
		if hit.get_normal().dot(rush_dir) > -0.15 and not (body is ResourceNode and body.can_break_with_ram()):
			continue
		if body is ResourceNode:
			if body.remaining_yield <= 0:
				continue
			var broken: Variant = InteractionResolver.resolve(body, {"impact": ResourceNode.RAM_IMPACT}, {"ram": true, "hit_from": before})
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
	if is_inside_tree():
		get_tree().call_group("impact_camera", "shake_impact_at", global_position, strength)

func apply_knockback(impulse: Vector3) -> void:
	var network := _enemy_network()
	if mode == Mode.STONE or hp <= 0.0 or (network != null and network.is_replica()):
		return
	var scaled := impulse * 0.45
	var horiz := Vector2(_knockback_velocity.x + scaled.x, _knockback_velocity.z + scaled.z)
	if horiz.length() > 7.0:
		horiz = horiz.normalized() * 7.0
	_knockback_velocity = Vector3(horiz.x, 0.0, horiz.y)

func launch_from_trap(launch: Vector3) -> void:
	var network := _enemy_network()
	if mode == Mode.STONE or (network != null and network.is_replica()):
		return
	_enter(Mode.AIRBORNE)
	_air_peak = global_position.y
	velocity = launch

func _hit_by_loose_item(body: Node3D) -> void:
	var network := _enemy_network()
	if not body is PhysicalItem or mode == Mode.STONE or hp <= 0 or body.is_claimed or (network != null and network.is_replica()):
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
	return effects.get_responses().merged(InteractionResolver.RESTORATION_RESPONSES).merged(DAMAGE_RESPONSES)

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
				if bool(context.get("direct", true)):
					_trigger_hit_flash()
					_shake(0.28)
				return {"damaged": true, "tool_wear": 2.0}
		return {}
	var result := effects.apply_properties(accepted)
	var dmg_mult := effects.get_damage_taken_multiplier()
	var loss := 0.0
	var pending_recovery := {}
	for channel in InteractionResolver.SIGNED_RESTORATION:
		if not accepted.has(channel):
			continue
		var amount := InteractionResolver.restoration_amount(channel, accepted[channel], MAX_HP)
		if amount < 0.0:
			var before := hp
			hp = maxf(hp + amount * dmg_mult, 0.0)
			result[channel] = hp - before
			loss += maxf(0.0, before - hp)
		elif amount > 0.0:
			pending_recovery[channel] = amount
	for channel in DAMAGE_RESPONSES:
		if not accepted.has(channel):
			continue
		var amount := float(accepted[channel])
		if channel == InteractionResolver.DAMAGE_STRENGTH:
			amount = InteractionResolver.damage_points(amount)
		var before := hp
		hp = maxf(0.0, hp - maxf(amount, 0.0) * dmg_mult)
		result[channel] = before - hp
		loss += result[channel]
	if hp > 0.0 and not pending_recovery.is_empty():
		for channel in pending_recovery:
			var queued := effects.queue_recovery(float(pending_recovery[channel]) / MAX_HP)
			result[channel] = queued * MAX_HP
	if loss <= 0.0:
		return result
	var direct_hit := bool(context.get("direct", true))
	_update_hp_bar_visual()
	if hp <= 0:
		if direct_hit:
			_shake(0.42)
		if network != null:
			network.mark_dead(self)
		_selectable(false)
		set_physics_process(false)
		if is_inside_tree():
			get_tree().call_group("world_particles", "harvest_chips", global_position + Vector3.UP * 0.3, Color("#a5a18e"), 5)
			get_tree().call_group("world_particles", "harvest_chips", global_position + Vector3.UP * 0.45, Color("#4fd6c8"), 4)
			get_tree().call_group("world_particles", "dust", global_position + Vector3.UP * 0.1, 1.55)
			RecipeUnlockManager.claim_first_win("ancient_patroller")
			get_tree().call_group("world_loot_spawners", "spawn_burst_loot", "mat_ancient_core", 1, global_position)
			HuntLoot.spawn(self, "ancient_patroller", _rng)
			var mod: ItemInstance = TreasureChest.roll_enemy_wand_module(1, _rng)
			if mod != null:
				get_tree().call_group("world_loot_spawners", "spawn_burst_loot", mod.item_id, 1, global_position)
		queue_free()
	else:
		if direct_hit:
			_trigger_hit_flash()
			_shake(clampf(0.24 + loss * 0.004, 0.24, 0.36))
		if String(context.get("source", "")) != "燃烧":
			var hit_from: Variant = context.get("hit_from", Vector3.INF)
			var ref_pos: Vector3 = hit_from if hit_from is Vector3 and (hit_from as Vector3).is_finite() else Vector3.INF
			var eff_sight := _effective_sight()
			var attacker_pos := ref_pos if ref_pos.is_finite() else (_player.global_position if is_instance_valid(_player) else Vector3.INF)
			var attacker_dist := global_position.distance_to(attacker_pos) if attacker_pos.is_finite() else INF
			if not _seen or attacker_dist > eff_sight:
				_blind_panic_timer = 5.0
				_blind_panic_retarget = _rng.randf_range(0.95, 1.25)
				_blind_panic_hint = _flat(attacker_pos - global_position).normalized() if attacker_pos.is_finite() else Vector3.ZERO
				_blind_panic_dir = _pick_blind_panic_dir(_blind_panic_hint)
				if mode == Mode.DORMANT:
					_enter(Mode.WAKING, 0.48)
				elif mode not in [Mode.WAKING, Mode.SEARCH, Mode.RUSH, Mode.SLAM_FLIGHT, Mode.AIRBORNE]:
					_start_search()
		if mode == Mode.DORMANT:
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
		if hp > 0.0 and mode != Mode.STONE:
			var healed := effects.advance_recovery(dt) * MAX_HP
			if healed > 0.0 and hp < MAX_HP:
				hp = minf(MAX_HP, hp + healed)
				_update_hp_bar_visual()
		InteractionResolver.apply_damage_points(self, effects.tick(dt), {"source": "燃烧", "direct": false})

func get_hover_info(detailed: bool) -> Dictionary:
	var body := "古代机关"
	if detailed:
		body = "遗迹中仍在运转的古老构装体，躯壳沉重，会沿固定轨迹巡弋并驱逐入侵者。\n机壳 %.0f / %.0f" % [hp, MAX_HP]
		body += "\n击败可得古代核心 ×1、%s，还有机会获得法杖构件。" % HuntLoot.describe("ancient_patroller")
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
	if _player.has_method("get_mass_scaled_impact_velocity"):
		impulse = _player.get_mass_scaled_impact_velocity(impulse)
	InteractionResolver.apply_damage_points(_player, damage, {"source": source, "direct": true})
	if _player.has_method("launch_from_trap"):
		_player.launch_from_trap(impulse)

func enemy_network_id() -> String:
	if _network_spawn.is_empty() and is_inside_tree():
		_network_spawn = str(Vector3i((global_position * 100.0).round()))
	return _network_spawn

func play_death_fx() -> void:
	if not is_inside_tree():
		return
	get_tree().call_group("world_particles", "harvest_chips", global_position + Vector3.UP * 0.3, Color("#a5a18e"), 5)
	get_tree().call_group("world_particles", "harvest_chips", global_position + Vector3.UP * 0.45, Color("#4fd6c8"), 4)
	get_tree().call_group("world_particles", "dust", global_position + Vector3.UP * 0.1, 1.55)
	_shake(0.38)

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
	var prev_hp := hp
	hp = state[3]
	if hp < prev_hp - 0.5:
		_trigger_hit_flash()
	_update_hp_bar_visual()
	if decay != state[4]:
		decay = state[4]
		for material in _shell_materials:
			material.set_shader_parameter("collapse_decay", decay)
	_case.scale = state[5]
	_case.position.y = state[6]
	_cap.position.y = state[7]
	effects.load_strengths(state[8])
