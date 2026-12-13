class_name FishSchoolField
extends Node3D

const FISH_SHADER := preload("res://shaders/fish_silhouette.gdshader")
const WATER_LEVEL := -0.10

const MIN_SCHOOLS := 95
const MAX_SCHOOLS := 120
const MIN_FISH_PER_SCHOOL := 18
const MAX_FISH_PER_SCHOOL := 28
const SPAWN_MIN_DEPTH := 0.70
const CONTAIN_MIN_DEPTH := 0.60
const HARD_MIN_DEPTH := 0.40

const SEPARATION_RADIUS := 0.72
const NEIGHBOR_RADIUS := 3.6
const AVOID_RADIUS := 4.5
const ACTIVE_SIM_RADIUS := 75.0
const LOOKAHEAD_DIST := 2.5

class School:
	var home: Vector2
	var home_radius: float
	var start_idx: int
	var count: int
	var center: Vector2

var _pond_field = null
var _world_seed: int = 0
var _max_sea_radius: float = 330.0
var _sim_clock: float = 0.0

var _schools: Array[School] = []
var _multimesh_instance: MultiMeshInstance3D = null
var _multimesh: MultiMesh = null

var _pos_xz := PackedVector2Array()
var _vel_xz := PackedVector2Array()
var _y := PackedFloat32Array()
var _target_swim_depth := PackedFloat32Array()
var _scale := PackedFloat32Array()
var _phase := PackedFloat32Array()
var _wag_speed := PackedFloat32Array()
var _base_wag_speed := PackedFloat32Array()
var _shade_var := PackedFloat32Array()
var _panic := PackedFloat32Array()
var _cruise_speed := PackedFloat32Array()
var _burst_speed := PackedFloat32Array()
var _current_speed := PackedFloat32Array()

func setup(pond_field, world_seed: int) -> void:
	_pond_field = pond_field
	_world_seed = world_seed
	_schools.clear()
	_pos_xz.clear()
	_vel_xz.clear()
	_y.clear()
	_target_swim_depth.clear()
	_scale.clear()
	_phase.clear()
	_wag_speed.clear()
	_base_wag_speed.clear()
	_shade_var.clear()
	_panic.clear()
	_cruise_speed.clear()
	_burst_speed.clear()
	_current_speed.clear()

	if _pond_field == null or _pond_field.blocks == null:
		return

	var half_size: float = float(_pond_field.blocks.half_size)
	_max_sea_radius = maxf(60.0, half_size - 16.0)

	var rng := RandomNumberGenerator.new()
	rng.seed = _world_seed ^ 0x5F154B01

	var target_schools := rng.randi_range(MIN_SCHOOLS, MAX_SCHOOLS)
	var school_homes: Array[Vector2] = []

	# 1. Guarantee 8-10 coastal schools distributed evenly around the starting island (r = 34..78 m).
	var coastal_target := rng.randi_range(8, 10)
	var base_ang := rng.randf_range(0.0, TAU)
	for sector in range(coastal_target):
		var ang_lo := base_ang + TAU * float(sector) / float(coastal_target)
		var ang_hi := base_ang + TAU * float(sector + 1) / float(coastal_target)
		var found := _find_school_home(rng, 34.0, 78.0, ang_lo, ang_hi, school_homes, 14.0, 110)
		if found != Vector2.INF:
			school_homes.append(found)

	# Fallback sweep in coastal ring if any sector was blocked by islands.
	var coastal_fallback_attempts := 0
	while school_homes.size() < coastal_target and coastal_fallback_attempts < 240:
		coastal_fallback_attempts += 1
		var found := _find_school_home(rng, 34.0, 78.0, -PI, PI, school_homes, 13.0, 1)
		if found != Vector2.INF:
			school_homes.append(found)

	# 2. Distribute remaining schools across the archipelago channels and open sea.
	var outer_max := maxf(85.0, _max_sea_radius - 10.0)
	var misses := 0
	while school_homes.size() < target_schools and misses < 900:
		var found := _find_school_home(rng, 42.0, outer_max, -PI, PI, school_homes, 18.0, 1)
		if found != Vector2.INF:
			school_homes.append(found)
			misses = 0
		else:
			misses += 1

	# Relax minimum spacing slightly if needed to reach MIN_SCHOOLS.
	misses = 0
	while school_homes.size() < MIN_SCHOOLS and misses < 800:
		var found := _find_school_home(rng, 34.0, outer_max, -PI, PI, school_homes, 13.0, 1)
		if found != Vector2.INF:
			school_homes.append(found)
			misses = 0
		else:
			misses += 1

	var fish_colors: Array[Color] = []

	for home in school_homes:
		var school := School.new()
		school.home = home
		school.home_radius = rng.randf_range(24.0, 36.0)
		school.start_idx = _pos_xz.size()
		school.count = rng.randi_range(MIN_FISH_PER_SCHOOL, MAX_FISH_PER_SCHOOL)
		school.center = home

		var base_heading := Vector2.from_angle(rng.randf_range(0.0, TAU))
		var sum_pos := Vector2.ZERO
		for _f in range(school.count):
			var spawn_pos := _find_fish_spawn_near(rng, home)
			var depth := _depth_at(spawn_pos)
			var heading := base_heading.rotated(rng.randf_range(-0.45, 0.45)).normalized()
			var cruise := rng.randf_range(0.85, 1.30)
			var burst := rng.randf_range(5.2, 6.6)
			var target_d := rng.randf_range(0.16, 0.40)
			var actual_d := clampf(target_d, 0.14, maxf(0.16, depth - 0.14))
			var base_wag := rng.randf_range(4.5, 6.2)

			_pos_xz.append(spawn_pos)
			_vel_xz.append(heading * cruise)
			_y.append(WATER_LEVEL - actual_d)
			_target_swim_depth.append(target_d)
			_scale.append(rng.randf_range(0.36, 0.58))
			_phase.append(rng.randf_range(0.0, TAU))
			_base_wag_speed.append(base_wag)
			_wag_speed.append(base_wag)
			_shade_var.append(rng.randf_range(0.0, 1.0))
			_panic.append(0.0)
			_cruise_speed.append(cruise)
			_burst_speed.append(burst)
			_current_speed.append(cruise)

			var tone := rng.randf_range(0.84, 1.12)
			fish_colors.append(Color(tone * 0.94, tone, tone * 1.04, 1.0))
			sum_pos += spawn_pos

		school.center = sum_pos / float(school.count)
		_schools.append(school)

	_build_multimesh(fish_colors)
	_upload_all_instances()

func get_school_count() -> int:
	return _schools.size()

func get_fish_count() -> int:
	return _pos_xz.size()

func get_school_center(school_idx: int) -> Vector2:
	if school_idx < 0 or school_idx >= _schools.size():
		return Vector2.ZERO
	return _schools[school_idx].center

func get_school_home(school_idx: int) -> Vector2:
	if school_idx < 0 or school_idx >= _schools.size():
		return Vector2.ZERO
	return _schools[school_idx].home

func get_school_fish_range(school_idx: int) -> Vector2i:
	if school_idx < 0 or school_idx >= _schools.size():
		return Vector2i.ZERO
	var s := _schools[school_idx]
	return Vector2i(s.start_idx, s.count)

func get_fish_position(idx: int) -> Vector3:
	if idx < 0 or idx >= _pos_xz.size():
		return Vector3.ZERO
	var p := _pos_xz[idx]
	return Vector3(p.x, _y[idx], p.y)

func get_fish_velocity(idx: int) -> Vector2:
	if idx < 0 or idx >= _vel_xz.size():
		return Vector2.ZERO
	return _vel_xz[idx]

func get_fish_speed(idx: int) -> float:
	if idx < 0 or idx >= _current_speed.size():
		return 0.0
	return _current_speed[idx]

func get_fish_panic(idx: int) -> float:
	if idx < 0 or idx >= _panic.size():
		return 0.0
	return _panic[idx]

func get_multimesh_instance() -> MultiMeshInstance3D:
	return _multimesh_instance

func _physics_process(delta: float) -> void:
	if _schools.is_empty() or _pond_field == null:
		return
	var player_positions: Array[Vector3] = []
	var tree := get_tree()
	if tree != null:
		for group_name in ["player", "network_players"]:
			for node in tree.get_nodes_in_group(group_name):
				if is_instance_valid(node) and node is Node3D:
					var n3 := node as Node3D
					player_positions.append(to_local(n3.global_position))
	step_simulation(delta, player_positions)

func step_simulation(dt: float, player_positions: Array[Vector3]) -> void:
	if _schools.is_empty() or _pond_field == null or dt <= 0.0:
		return
	var step_dt := minf(dt, 0.1)
	_sim_clock += step_dt

	var has_players := not player_positions.is_empty()
	var player_xz := PackedVector2Array()
	if has_players:
		player_xz.resize(player_positions.size())
		for i in range(player_positions.size()):
			player_xz[i] = Vector2(player_positions[i].x, player_positions[i].z)

	var active_r_sq := ACTIVE_SIM_RADIUS * ACTIVE_SIM_RADIUS
	var sep_r_sq := SEPARATION_RADIUS * SEPARATION_RADIUS
	var neigh_r_sq := NEIGHBOR_RADIUS * NEIGHBOR_RADIUS
	var avoid_r_sq := AVOID_RADIUS * AVOID_RADIUS

	for school in _schools:
		if has_players:
			var near_any := false
			for p_xz in player_xz:
				if school.center.distance_squared_to(p_xz) <= active_r_sq:
					near_any = true
					break
			if not near_any:
				continue

		var start := school.start_idx
		var end := start + school.count
		var new_center := Vector2.ZERO

		for i in range(start, end):
			var pos := _pos_xz[i]
			var vel := _vel_xz[i]
			var spd := vel.length()
			var heading := vel / spd if spd > 0.001 else Vector2.RIGHT

			var sep_force := Vector2.ZERO
			var align_sum := Vector2.ZERO
			var coh_sum := Vector2.ZERO
			var neigh_count := 0

			for j in range(start, end):
				if j == i:
					continue
				var diff := pos - _pos_xz[j]
				var d_sq := diff.length_squared()
				if d_sq < neigh_r_sq and d_sq > 0.00001:
					neigh_count += 1
					align_sum += _vel_xz[j]
					coh_sum += _pos_xz[j]
					if d_sq < sep_r_sq:
						var dist := sqrt(d_sq)
						var push := (1.0 - dist / SEPARATION_RADIUS) / dist
						sep_force += diff * push

			var steer := sep_force * 3.4
			if neigh_count > 0:
				var inv_n := 1.0 / float(neigh_count)
				var avg_vel := align_sum * inv_n
				if avg_vel.length_squared() > 0.0001:
					steer += (avg_vel.normalized() - heading) * 1.45
				var avg_pos := coh_sum * inv_n
				var to_center := avg_pos - pos
				if to_center.length_squared() > 0.01:
					steer += to_center.normalized() * minf(to_center.length() / NEIGHBOR_RADIUS, 1.0) * 1.15

			# Gentle sinusoidal wander so cruising schools weave naturally.
			var wander_ang := sin(_sim_clock * 0.75 + _phase[i] * 2.0) * 0.35
			steer += heading.rotated(wander_ang) * 0.35

			# Home-anchor pull keeps schools patrolling their coastal zones.
			var to_home := school.home - pos
			var home_dist := to_home.length()
			if home_dist > school.home_radius:
				var excess := (home_dist - school.home_radius) / maxf(school.home_radius, 1.0)
				steer += (to_home / home_dist) * (1.5 + excess * 2.5)

			# Water & shore containment via forward + side look-ahead probes.
			var shore_steer := _compute_shore_avoidance(pos, heading, school.home)
			steer += shore_steer

			# World rim containment.
			var radial_len := pos.length()
			if radial_len > _max_sea_radius:
				steer += (-pos / radial_len) * (6.0 + (radial_len - _max_sea_radius) * 0.5)

			# Active player avoidance.
			var fleeing := false
			if has_players:
				var flee_vec := Vector2.ZERO
				var max_urgency := 0.0
				for p_xz in player_xz:
					var away := pos - p_xz
					var d_sq := away.length_squared()
					if d_sq < avoid_r_sq:
						fleeing = true
						var dist := sqrt(d_sq)
						var dir_away := away / dist if dist > 0.01 else Vector2.from_angle(_phase[i])
						var urgency := 1.0 - clampf(dist / AVOID_RADIUS, 0.0, 1.0)
						max_urgency = maxf(max_urgency, 0.72 + 0.28 * urgency)
						flee_vec += dir_away * (14.0 + 18.0 * urgency)
				if fleeing:
					steer += flee_vec
					_panic[i] = move_toward(_panic[i], max_urgency, step_dt * 10.0)

			if not fleeing:
				_panic[i] = move_toward(_panic[i], 0.0, step_dt * 0.95)

			var panic_val := _panic[i]
			var target_speed := lerpf(_cruise_speed[i], _burst_speed[i], panic_val)
			var accel_rate := 18.0 if target_speed > _current_speed[i] else 3.2
			_current_speed[i] = move_toward(_current_speed[i], target_speed, step_dt * accel_rate)

			var desired_vel := heading * _current_speed[i] + steer * step_dt
			var desired_dir := desired_vel.normalized() if desired_vel.length_squared() > 0.0001 else heading
			var max_turn := lerpf(3.2, 8.5, maxf(panic_val, clampf(shore_steer.length() * 0.15, 0.0, 1.0))) * step_dt
			var angle_diff := wrapf(heading.angle_to(desired_dir), -PI, PI)
			var new_heading := heading.rotated(clampf(angle_diff, -max_turn, max_turn)).normalized()

			var next_pos := pos + new_heading * (_current_speed[i] * step_dt)
			var next_depth := _depth_at(next_pos)

			# Hard water safety guard so fish never beach onto dry land.
			if next_depth < HARD_MIN_DEPTH:
				var recovered := false
				for rot_deg in [50.0, -50.0, 100.0, -100.0, 150.0, -150.0, 180.0]:
					var alt_dir := new_heading.rotated(deg_to_rad(rot_deg))
					var alt_pos := pos + alt_dir * (_current_speed[i] * step_dt)
					var alt_d := _depth_at(alt_pos)
					if alt_d >= HARD_MIN_DEPTH:
						new_heading = alt_dir
						next_pos = alt_pos
						next_depth = alt_d
						recovered = true
						break
				if not recovered:
					var home_dir := (school.home - pos).normalized() if pos.distance_squared_to(school.home) > 0.01 else -new_heading
					new_heading = home_dir
					var home_step := pos + home_dir * (_current_speed[i] * step_dt)
					var home_d := _depth_at(home_step)
					if home_d >= _depth_at(pos):
						next_pos = home_step
						next_depth = home_d
					else:
						next_pos = pos
						next_depth = _depth_at(pos)

			_pos_xz[i] = next_pos
			_vel_xz[i] = new_heading * _current_speed[i]

			var desired_depth := clampf(_target_swim_depth[i], 0.14, maxf(0.16, next_depth - 0.14))
			var target_y := WATER_LEVEL - desired_depth
			_y[i] = lerpf(_y[i], target_y, clampf(step_dt * 3.5, 0.0, 1.0))

			_wag_speed[i] = lerpf(_base_wag_speed[i], _base_wag_speed[i] * 2.45, panic_val)
			new_center += next_pos

			_update_instance(i, next_pos, new_heading)

		school.center = new_center / float(school.count)

func _compute_shore_avoidance(pos: Vector2, heading: Vector2, home: Vector2) -> Vector2:
	var fwd_pos := pos + heading * LOOKAHEAD_DIST
	var fwd_depth := _depth_at(fwd_pos)
	var cur_depth := _depth_at(pos)
	if fwd_depth >= CONTAIN_MIN_DEPTH and cur_depth >= CONTAIN_MIN_DEPTH:
		return Vector2.ZERO

	var left_dir := heading.rotated(-0.65)
	var right_dir := heading.rotated(0.65)
	var left_depth := _depth_at(pos + left_dir * LOOKAHEAD_DIST)
	var right_depth := _depth_at(pos + right_dir * LOOKAHEAD_DIST)

	var avoid := Vector2.ZERO
	if left_depth > right_depth + 0.05:
		avoid += left_dir * 7.5
	elif right_depth > left_depth + 0.05:
		avoid += right_dir * 7.5
	else:
		var to_home := home - pos
		if to_home.length_squared() > 0.04:
			avoid += to_home.normalized() * 8.0
		else:
			avoid -= heading * 8.0

	if cur_depth < CONTAIN_MIN_DEPTH:
		var back_depth := _depth_at(pos - heading * LOOKAHEAD_DIST)
		if back_depth > cur_depth:
			avoid -= heading * 6.5
	return avoid

func _depth_at(p: Vector2) -> float:
	if _pond_field == null or _pond_field.blocks == null:
		return 0.0
	return float(_pond_field.blocks.depth_at(p))

func _find_school_home(rng: RandomNumberGenerator, r_min: float, r_max: float,
		ang_lo: float, ang_hi: float, existing: Array[Vector2], min_sep: float, attempts: int) -> Vector2:
	if r_max <= r_min:
		return Vector2.INF
	var min_sep_sq := min_sep * min_sep
	for _i in range(attempts):
		var ang := rng.randf_range(ang_lo, ang_hi)
		var dist := sqrt(rng.randf_range(r_min * r_min, r_max * r_max))
		var p := Vector2.from_angle(ang) * dist
		if _depth_at(p) < SPAWN_MIN_DEPTH:
			continue
		# Require open water around the home so the whole school has room to swim.
		if _depth_at(p + Vector2(2.2, 0.0)) < SPAWN_MIN_DEPTH \
				or _depth_at(p + Vector2(-2.2, 0.0)) < SPAWN_MIN_DEPTH \
				or _depth_at(p + Vector2(0.0, 2.2)) < SPAWN_MIN_DEPTH \
				or _depth_at(p + Vector2(0.0, -2.2)) < SPAWN_MIN_DEPTH:
			continue
		var too_close := false
		for other in existing:
			if p.distance_squared_to(other) < min_sep_sq:
				too_close = true
				break
		if not too_close:
			return p
	return Vector2.INF

func _find_fish_spawn_near(rng: RandomNumberGenerator, home: Vector2) -> Vector2:
	for _attempt in range(24):
		var offset := Vector2.from_angle(rng.randf_range(0.0, TAU)) * rng.randf_range(0.35, 3.4)
		var candidate := home + offset
		if _depth_at(candidate) >= SPAWN_MIN_DEPTH:
			return candidate
	return home

func _build_multimesh(fish_colors: Array[Color]) -> void:
	if is_instance_valid(_multimesh_instance):
		_multimesh_instance.queue_free()

	var count := _pos_xz.size()
	_multimesh = MultiMesh.new()
	_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_multimesh.use_colors = true
	_multimesh.use_custom_data = true
	_multimesh.mesh = _build_fish_mesh()
	_multimesh.instance_count = count

	for i in range(count):
		_multimesh.set_instance_color(i, fish_colors[i])

	var mat := ShaderMaterial.new()
	mat.shader = FISH_SHADER

	_multimesh_instance = MultiMeshInstance3D.new()
	_multimesh_instance.name = "FishSilhouetteMultiMesh"
	_multimesh_instance.multimesh = _multimesh
	_multimesh_instance.material_override = mat
	_multimesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_multimesh_instance)

func _upload_all_instances() -> void:
	if _multimesh == null:
		return
	for i in range(_pos_xz.size()):
		var vel := _vel_xz[i]
		var heading := vel.normalized() if vel.length_squared() > 0.0001 else Vector2.RIGHT
		_update_instance(i, _pos_xz[i], heading)

func _update_instance(idx: int, pos_xz: Vector2, heading: Vector2) -> void:
	if _multimesh == null:
		return
	var forward := Vector3(heading.x, 0.0, heading.y)
	if forward.length_squared() < 0.0001:
		forward = Vector3.FORWARD
	var basis := Basis.looking_at(forward, Vector3.UP).scaled(Vector3.ONE * _scale[idx])
	var xform := Transform3D(basis, Vector3(pos_xz.x, _y[idx], pos_xz.y))
	_multimesh.set_instance_transform(idx, xform)
	_multimesh.set_instance_custom_data(
		idx,
		Color(_phase[idx], _wag_speed[idx], _shade_var[idx], 1.0 + _panic[idx] * 0.75)
	)

static func _build_fish_mesh() -> ArrayMesh:
	# Stylized streamlined underwater fish silhouette, unit length (z in [-0.50, +0.50]),
	# nose at -Z (forward for Basis.looking_at), forked tail fin at +Z.
	# UV.x = longitudinal position [0=nose, 1=tail tip], UV.y = fin mask [0=body, 1=fin edge].
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# Spine stations: [z, half_width, half_height]
	var stations: Array[Vector3] = [
		Vector3(-0.50, 0.000, 0.000),
		Vector3(-0.38, 0.092, 0.044),
		Vector3(-0.20, 0.152, 0.072),
		Vector3(-0.02, 0.136, 0.068),
		Vector3(0.14, 0.080, 0.046),
		Vector3(0.28, 0.032, 0.024),
	]

	var add_tri := func(a: Vector3, ua: Vector2, b: Vector3, ub: Vector2, c: Vector3, uc: Vector2) -> void:
		var n := (b - a).cross(c - a)
		if n.length_squared() < 1e-10:
			n = Vector3.UP
		else:
			n = n.normalized()
		st.set_normal(n)
		st.set_uv(ua)
		st.add_vertex(a)
		st.set_normal(n)
		st.set_uv(ub)
		st.add_vertex(b)
		st.set_normal(n)
		st.set_uv(uc)
		st.add_vertex(c)

	# 1. Streamlined diamond/teardrop fish body (4-sided lofted tube).
	for s in range(stations.size() - 1):
		var p0 := stations[s]
		var p1 := stations[s + 1]
		var u0 := clampf(p0.x + 0.50, 0.0, 1.0)
		var u1 := clampf(p1.x + 0.50, 0.0, 1.0)

		var r0: Array[Vector3] = [
			Vector3(0.0, p0.z, p0.x),
			Vector3(p0.y, 0.0, p0.x),
			Vector3(0.0, -p0.z, p0.x),
			Vector3(-p0.y, 0.0, p0.x),
		]
		var r1: Array[Vector3] = [
			Vector3(0.0, p1.z, p1.x),
			Vector3(p1.y, 0.0, p1.x),
			Vector3(0.0, -p1.z, p1.x),
			Vector3(-p1.y, 0.0, p1.x),
		]
		for side in range(4):
			var next_side := (side + 1) % 4
			if s == 0:
				add_tri.call(r0[0], Vector2(u0, 0.0), r1[next_side], Vector2(u1, 0.0), r1[side], Vector2(u1, 0.0))
			else:
				add_tri.call(r0[side], Vector2(u0, 0.0), r0[next_side], Vector2(u0, 0.0), r1[next_side], Vector2(u1, 0.0))
				add_tri.call(r0[side], Vector2(u0, 0.0), r1[next_side], Vector2(u1, 0.0), r1[side], Vector2(u1, 0.0))

	# 2. Forked tail fin (horizontal-fanned with slight V-camber so it reads crisply from above).
	var tail_root := Vector3(0.0, 0.0, 0.24)
	var tail_notch := Vector3(0.0, 0.008, 0.39)
	var tail_l_mid := Vector3(-0.108, 0.014, 0.37)
	var tail_l_tip := Vector3(-0.182, 0.020, 0.50)
	var tail_r_mid := Vector3(0.108, 0.014, 0.37)
	var tail_r_tip := Vector3(0.182, 0.020, 0.50)

	add_tri.call(tail_root, Vector2(0.75, 0.15), tail_l_mid, Vector2(0.87, 0.75), tail_notch, Vector2(0.89, 0.45))
	add_tri.call(tail_l_mid, Vector2(0.87, 0.75), tail_l_tip, Vector2(1.00, 1.00), tail_notch, Vector2(0.89, 0.45))
	add_tri.call(tail_root, Vector2(0.75, 0.15), tail_notch, Vector2(0.89, 0.45), tail_r_mid, Vector2(0.87, 0.75))
	add_tri.call(tail_r_mid, Vector2(0.87, 0.75), tail_notch, Vector2(0.89, 0.45), tail_r_tip, Vector2(1.00, 1.00))

	# Subtle vertical tail keel for low-angle silhouettes.
	var tail_top := Vector3(0.0, 0.095, 0.48)
	var tail_bot := Vector3(0.0, -0.085, 0.48)
	add_tri.call(tail_root, Vector2(0.75, 0.15), tail_top, Vector2(0.98, 1.00), tail_notch, Vector2(0.89, 0.45))
	add_tri.call(tail_root, Vector2(0.75, 0.15), tail_notch, Vector2(0.89, 0.45), tail_bot, Vector2(0.98, 1.00))

	# 3. Swept pectoral fin hints (left & right).
	for sign_x in [-1.0, 1.0]:
		var p_front := Vector3(sign_x * 0.115, -0.008, -0.22)
		var p_back := Vector3(sign_x * 0.105, -0.008, -0.04)
		var p_tip := Vector3(sign_x * 0.255, -0.018, -0.01)
		if sign_x < 0.0:
			add_tri.call(p_front, Vector2(0.28, 0.20), p_tip, Vector2(0.49, 1.00), p_back, Vector2(0.46, 0.25))
		else:
			add_tri.call(p_front, Vector2(0.28, 0.20), p_back, Vector2(0.46, 0.25), p_tip, Vector2(0.49, 1.00))

	# 4. Subtle dorsal silhouette fin ridge.
	var d_front := Vector3(0.0, 0.056, -0.18)
	var d_peak := Vector3(0.0, 0.125, -0.02)
	var d_back := Vector3(0.0, 0.042, 0.10)
	add_tri.call(d_front, Vector2(0.32, 0.20), d_peak, Vector2(0.48, 1.00), d_back, Vector2(0.60, 0.20))

	return st.commit()
