extends CharacterBody3D

const HuntLoot := preload("res://scripts/data/hunt_loot.gd")
const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")
const FloatstoneBoltScript := preload("res://scripts/world/floatstone_bolt.gd")
const WorldHPBar := preload("res://scripts/visual/world_hp_bar.gd")

enum Mode { DORMANT, WAKING, ENGAGE, WINDUP, COOLDOWN, RETURN, STONE }

const MAX_HP := 150.0
const BOLT_DAMAGE := 12.0
const BOLT_BURNING := 0.42
const BOLT_SPEED := FloatstoneBoltScript.BOLT_SPEED
const BOLT_RANGE := FloatstoneBoltScript.BOLT_RANGE
const PERCEPTION_RANGE := 12.0
const SIGHT_RANGE := 18.0
const MAX_LEASH_RANGE := 16.0
const PREFERRED_MIN_DIST := 3.6
const PREFERRED_MAX_DIST := 5.2
const MAX_MOVE_SPEED := 2.85
const MOVE_ACCEL := 4.2
const WINDUP_TIME := 0.95
const WAKING_TIME := 0.65
const FIRE_COOLDOWN := 3.05
const BURST_FOLLOWUP_CHANCE := 0.12
const BURST_INTERVAL := 0.72
const MAX_BURST_SHOTS := 2
const HOVER_HEIGHT := 1.25
const RECOIL_IMPULSE := 3.0
const RECOIL_DECAY := 6.5
const HIT_FLASH_DURATION := 0.14
const DORMANT_CHECK_INTERVAL := 0.25

const OCTA_RADIUS := 0.52
const PLATE_THICKNESS := 0.055
const BASE_FACE_OFFSET := 0.075
const DORMANT_FACE_OFFSET := 0.030
const WINDUP_FACE_AMP := 0.072
const WINDUP_SQUARE_MIN_HZ := 9.0
const WINDUP_SQUARE_MAX_HZ := 15.0
const WINDUP_SHAKE_MIN := 0.022
const WINDUP_SHAKE_MAX := 0.068
const BODY_HALF := 0.54
const BODY_HEIGHT := 1.12

const DAMAGE_RESPONSES := {
	"impact": 1.0,
	"pick": 1.2,
	"cut": 0.75,
	InteractionResolver.DAMAGE_STRENGTH: 1.0,
}

var effects := StatusEffects.new()
var gravity_motion := AlchemicalForces.GravityMotion.new()
var mode := Mode.DORMANT
var hp := MAX_HP
var decay := 0.0

var _home_local := Vector3.ZERO
var _player: Node3D = null
var _dormant_timer := 0.0
var _mode_timer := 0.0
var _fire_cooldown := 0.0
var _burst_shots_fired := 0
var _burst_pending := false
var _returning_from_leash := false
var _hover_height := 0.0
var _move_vel := Vector3.ZERO
var _recoil_vel := Vector3.ZERO
var _knockback_velocity := Vector3.ZERO
var _blind_panic_timer := 0.0
var _blind_panic_dir := Vector3.ZERO
var _blind_panic_retarget := 0.0
var _blind_panic_hint := Vector3.ZERO
var _strafe_sign := 1.0
var _idle_phase := 0.0
var _windup_phase := 0.0
var _face_offset := DORMANT_FACE_OFFSET
var _last_target_pos := Vector3.INF
var _sampled_target_vel := Vector3.ZERO
var _wet_drip_credit := 0.0
var _wet_world: Node = null
var _flame_interval := 0.0
var _hit_flash := 0.0
var _frost_visual := 0.0

var _body_root: Node3D = null
var _face_meshes: Array[MeshInstance3D] = []
var _face_normals: Array[Vector3] = []
var _core_mesh: MeshInstance3D = null
var _core_mat: ShaderMaterial = null
var _shell_materials: Array[ShaderMaterial] = []
var _hp_bar_mesh: MeshInstance3D = null
var _hp_bar_mat: ShaderMaterial = null

var _rng := RandomNumberGenerator.new()
var _network_spawn := ""
var _replica_position := Vector3.INF
var _replica_rotation := 0.0

func setup(p_home_local: Vector3 = Vector3.INF) -> void:
	add_to_group("enemies")
	add_to_group("flying_enemies")
	add_to_group("network_enemies")
	add_to_group("collapse_enemies")
	add_to_group("interactables")
	collision_layer = 2 | 16 | 128
	collision_mask = 1 | 2 | 4
	_home_local = position if not p_home_local.is_finite() else p_home_local
	if is_inside_tree():
		_network_spawn = str(Vector3i((global_position * 100.0).round()))
	_rng.seed = hash(_home_local) ^ 0x464C4F54
	_strafe_sign = 1.0 if _rng.randf() < 0.5 else -1.0

	var col := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = BODY_HALF
	col.shape = sphere
	col.position.y = OCTA_RADIUS + 0.06
	add_child(col)

	_build_visuals()
	_build_hp_bar()

	var sensor := Area3D.new()
	sensor.collision_layer = 0
	sensor.collision_mask = 8
	var touch := CollisionShape3D.new()
	var envelope := SphereShape3D.new()
	envelope.radius = BODY_HALF + 0.22
	touch.shape = envelope
	touch.position.y = OCTA_RADIUS + 0.06
	sensor.add_child(touch)
	sensor.body_entered.connect(_hit_by_loose_item)
	add_child(sensor)

	_enter(Mode.DORMANT)

func _build_visuals() -> void:
	# Match AncientPatroller's weathered stone palette with a matte finish (zero specular/rim).
	var stone_pale := ItemMeshBuilder.make_toon_material(Color("#c0bda2"), Color.BLACK, 0.0, 0.0, 0.0)
	var stone_mid := ItemMeshBuilder.make_toon_material(Color("#a5a18e"), Color.BLACK, 0.0, 0.0, 0.0)
	var stone_dark := ItemMeshBuilder.make_toon_material(Color("#655f52"), Color.BLACK, 0.0, 0.0, 0.0)
	_core_mat = ItemMeshBuilder.make_toon_material(Color("#ffaa44"), Color("#ff9933"), 0.35, 0.0, 0.05)
	_shell_materials = [stone_pale, stone_mid, stone_dark, _core_mat]

	_body_root = Node3D.new()
	_body_root.name = "BodyRoot"
	_body_root.position = Vector3(0.0, OCTA_RADIUS + 0.06, 0.0)
	add_child(_body_root)

	# Glowing inner crystal core exposed through the gaps between the 8 faces
	_core_mesh = MeshInstance3D.new()
	_core_mesh.name = "CrystalCore"
	_core_mesh.mesh = _build_octahedron_core_mesh(OCTA_RADIUS * 0.46)
	_core_mesh.material_override = _core_mat
	_core_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_body_root.add_child(_core_mesh)

	# 8 distinct triangular plates forming a separated octahedron shell
	var r := OCTA_RADIUS
	var v_top := Vector3(0.0, r, 0.0)
	var v_bot := Vector3(0.0, -r, 0.0)
	var v_px := Vector3(r, 0.0, 0.0)
	var v_nx := Vector3(-r, 0.0, 0.0)
	var v_pz := Vector3(0.0, 0.0, r)
	var v_nz := Vector3(0.0, 0.0, -r)

	var faces: Array[Array] = [
		[v_top, v_pz, v_px],
		[v_top, v_px, v_nz],
		[v_top, v_nz, v_nx],
		[v_top, v_nx, v_pz],
		[v_bot, v_px, v_pz],
		[v_bot, v_nz, v_px],
		[v_bot, v_nx, v_nz],
		[v_bot, v_pz, v_nx],
	]

	_face_meshes.clear()
	_face_normals.clear()
	for i in faces.size():
		var tri: Array = faces[i]
		var a: Vector3 = tri[0]
		var b: Vector3 = tri[1]
		var c: Vector3 = tri[2]
		var normal := ((a + b + c) / 3.0).normalized()
		var face_mesh := MeshInstance3D.new()
		face_mesh.name = "OctaFace_%d" % i
		face_mesh.mesh = _build_face_plate_mesh(a, b, c, normal, PLATE_THICKNESS)
		if i < 4:
			face_mesh.material_override = stone_pale if i % 2 == 0 else stone_mid
		else:
			face_mesh.material_override = stone_mid if i % 2 == 0 else stone_dark
		face_mesh.position = normal * DORMANT_FACE_OFFSET
		_body_root.add_child(face_mesh)
		_face_meshes.append(face_mesh)
		_face_normals.append(normal)

static func _build_face_plate_mesh(a: Vector3, b: Vector3, c: Vector3, normal: Vector3, thickness: float) -> ArrayMesh:
	# Slightly shrink each triangular plate toward its centroid so seams are crisp.
	var centroid := (a + b + c) / 3.0
	var oa := centroid.lerp(a, 0.92)
	var ob := centroid.lerp(b, 0.92)
	var oc := centroid.lerp(c, 0.92)
	var ia := oa - normal * thickness
	var ib := ob - normal * thickness
	var ic := oc - normal * thickness

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_push_oriented_tri(st, oa, ob, oc, normal)
	_push_oriented_tri(st, ia, ib, ic, -normal)
	_push_side_quad(st, oa, ob, ib, ia, centroid)
	_push_side_quad(st, ob, oc, ic, ib, centroid)
	_push_side_quad(st, oc, oa, ia, ic, centroid)
	return st.commit()

static func _build_octahedron_core_mesh(radius: float) -> ArrayMesh:
	var v_top := Vector3(0.0, radius, 0.0)
	var v_bot := Vector3(0.0, -radius, 0.0)
	var v_px := Vector3(radius, 0.0, 0.0)
	var v_nx := Vector3(-radius, 0.0, 0.0)
	var v_pz := Vector3(0.0, 0.0, radius)
	var v_nz := Vector3(0.0, 0.0, -radius)
	var faces: Array[Array] = [
		[v_top, v_pz, v_px],
		[v_top, v_px, v_nz],
		[v_top, v_nz, v_nx],
		[v_top, v_nx, v_pz],
		[v_bot, v_px, v_pz],
		[v_bot, v_nz, v_px],
		[v_bot, v_nx, v_nz],
		[v_bot, v_pz, v_nx],
	]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for tri in faces:
		var a: Vector3 = tri[0]
		var b: Vector3 = tri[1]
		var c: Vector3 = tri[2]
		var n := ((a + b + c) / 3.0).normalized()
		_push_oriented_tri(st, a, b, c, n)
	return st.commit()

static func _push_oriented_tri(st: SurfaceTool, p0: Vector3, p1: Vector3, p2: Vector3, desired_normal: Vector3) -> void:
	# Godot front-faces are clockwise when viewed from outside: (p2 - p0).cross(p1 - p0) points outward.
	var n := desired_normal.normalized()
	var cw_normal := (p2 - p0).cross(p1 - p0)
	st.set_normal(n)
	if cw_normal.dot(n) >= 0.0:
		st.add_vertex(p0)
		st.add_vertex(p1)
		st.add_vertex(p2)
	else:
		st.add_vertex(p0)
		st.add_vertex(p2)
		st.add_vertex(p1)

static func _push_side_quad(st: SurfaceTool, o0: Vector3, o1: Vector3, i1: Vector3, i0: Vector3, ref_center: Vector3) -> void:
	var quad_center := (o0 + o1 + i1 + i0) * 0.25
	var outward := (quad_center - ref_center).normalized()
	_push_oriented_tri(st, o0, o1, i1, outward)
	_push_oriented_tri(st, o0, i1, i0, outward)

func _build_hp_bar() -> void:
	var bar := WorldHPBar.attach(self, Vector3(0.0, BODY_HEIGHT + 0.55, 0.0))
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

func _set_core_glow(color: Color, emission_strength: float) -> void:
	if _core_mat == null:
		return
	_core_mat.set_shader_parameter("albedo_color", color)
	_core_mat.set_shader_parameter("emission_color", color)
	_core_mat.set_shader_parameter("emission_strength", emission_strength)

func _selectable(on: bool) -> void:
	set_collision_layer_value(5, on)
	if on and not is_in_group("interactables"):
		add_to_group("interactables")
	elif not on and is_in_group("interactables"):
		remove_from_group("interactables")

func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)

func _yaw_from_dir(dir: Vector3) -> float:
	return atan2(-dir.x, -dir.z)

func _home_world() -> Vector3:
	var parent := get_parent()
	if parent is Node3D:
		return parent.to_global(_home_local)
	return _home_local

func _find_nearest_player() -> Node3D:
	var best_node: Node3D = null
	var best_d2 := INF
	if not is_inside_tree():
		return null
	var local_player := get_tree().get_first_node_in_group("player") as Node3D
	if is_instance_valid(local_player):
		var alive := true
		if local_player is PlayerController and local_player.slime_stats != null and local_player.slime_stats.is_dead:
			alive = false
		if alive and not PersistentBase.is_in_safe_zone(get_tree(), local_player.global_position):
			best_node = local_player
			best_d2 = global_position.distance_squared_to(local_player.global_position)
	for candidate in get_tree().get_nodes_in_group("network_players"):
		if not is_instance_valid(candidate) or not candidate.visible:
			continue
		if PersistentBase.is_in_safe_zone(get_tree(), candidate.global_position):
			continue
		var d2 := global_position.distance_squared_to(candidate.global_position)
		if d2 < best_d2:
			best_d2 = d2
			best_node = candidate
	return best_node

func _sample_ground_y() -> float:
	var world := get_world_3d()
	if world != null:
		var origin := global_position + Vector3.UP * 1.4
		var query := PhysicsRayQueryParameters3D.create(origin, global_position + Vector3.DOWN * 8.0, 1 | 2, [get_rid()])
		var hit := world.direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			return hit.position.y
	return _home_world().y

func _has_line_of_sight(target: Node3D) -> bool:
	if not is_instance_valid(target):
		return false
	var world := get_world_3d()
	if world == null:
		return true
	var start := _body_root.global_position if _body_root != null else global_position + Vector3.UP * 0.6
	var end := target.global_position + Vector3.UP * 0.45
	var exclude: Array[RID] = [get_rid()]
	if target is CollisionObject3D:
		exclude.append(target.get_rid())
	var query := PhysicsRayQueryParameters3D.create(start, end, 1 | 2, exclude)
	return world.direct_space_state.intersect_ray(query).is_empty()

func _update_target_velocity_sample(target: Node3D, delta: float) -> void:
	if not is_instance_valid(target):
		_last_target_pos = Vector3.INF
		_sampled_target_vel = Vector3.ZERO
		return
	if _last_target_pos.is_finite() and delta > 0.0001:
		var inst_vel := _flat(target.global_position - _last_target_pos) / delta
		_sampled_target_vel = _sampled_target_vel.lerp(inst_vel, minf(1.0, delta * 12.0))
	else:
		_sampled_target_vel = Vector3.ZERO
	_last_target_pos = target.global_position

func _sample_target_horizontal_velocity(target: Node3D) -> Vector3:
	if not is_instance_valid(target):
		return Vector3.ZERO
	if target is CharacterBody3D:
		var v := _flat(target.velocity)
		if v.length_squared() > 0.0001:
			return v
		var rv := _flat(target.get_real_velocity())
		if rv.length_squared() > 0.0001:
			return rv
	return _sampled_target_vel

func compute_predicted_aim_point(target: Node3D, origin: Vector3) -> Vector3:
	var target_pos := target.global_position + Vector3.UP * 0.45
	var dist := origin.distance_to(target_pos)
	var flight_time := clampf(dist / BOLT_SPEED, 0.0, 1.35)
	var h_vel := _sample_target_horizontal_velocity(target)
	return target_pos + h_vel * flight_time * 0.85

func _home_distance() -> float:
	return _flat(global_position - _home_world()).length()

func _finish_shot_and_schedule_next() -> void:
	_burst_shots_fired += 1
	if _burst_shots_fired < MAX_BURST_SHOTS and _rng.randf() < BURST_FOLLOWUP_CHANCE:
		_burst_pending = true
	else:
		_burst_pending = false
		_burst_shots_fired = 0
	_enter(Mode.COOLDOWN)

func _enter(next: Mode) -> void:
	mode = next
	match next:
		Mode.DORMANT:
			_dormant_timer = DORMANT_CHECK_INTERVAL
			_move_vel = Vector3.ZERO
			_recoil_vel = Vector3.ZERO
			_last_target_pos = Vector3.INF
			_sampled_target_vel = Vector3.ZERO
			_burst_shots_fired = 0
			_burst_pending = false
			_returning_from_leash = false
			_set_core_glow(Color("#8c6238"), 0.25)
		Mode.WAKING:
			_mode_timer = WAKING_TIME
			_fire_cooldown = 0.65
			_burst_shots_fired = 0
			_burst_pending = false
			_set_core_glow(Color("#ffaa44"), 1.35)
		Mode.ENGAGE:
			_burst_shots_fired = 0
			_burst_pending = false
			_set_core_glow(Color("#ffaa44"), 1.45)
		Mode.WINDUP:
			_mode_timer = WINDUP_TIME
			_windup_phase = 0.0
			_burst_shots_fired = 0
			_burst_pending = false
			_set_core_glow(Color("#ff9d3b"), 2.2)
		Mode.COOLDOWN:
			if _burst_pending:
				_mode_timer = BURST_INTERVAL
				_set_core_glow(Color("#ffb044"), 2.15)
			else:
				_mode_timer = FIRE_COOLDOWN
				_strafe_sign = -_strafe_sign if _rng.randf() < 0.45 else _strafe_sign
				_set_core_glow(Color("#e88c38"), 1.05)
		Mode.RETURN:
			_burst_shots_fired = 0
			_burst_pending = false
			_set_core_glow(Color("#c98842"), 0.75)
		Mode.STONE:
			_move_vel = Vector3.ZERO
			_recoil_vel = Vector3.ZERO
			velocity = Vector3.ZERO
			_burst_shots_fired = 0
			_burst_pending = false
			_returning_from_leash = false
			_set_core_glow(Color("#5a574d"), 0.0)
			_apply_face_offsets(DORMANT_FACE_OFFSET)
			_update_hp_bar_visual()

func _apply_face_offsets(offset: float) -> void:
	_face_offset = offset
	for i in _face_meshes.size():
		_face_meshes[i].position = _face_normals[i] * offset

func _animate_shell(delta: float) -> void:
	if mode == Mode.DORMANT and ActorStatusVisuals.outside_view(self):
		return
	if _body_root == null:
		return
	_idle_phase += delta
	var bob := 0.0
	if mode != Mode.DORMANT and mode != Mode.STONE:
		bob = sin(_idle_phase * 2.4) * 0.08
		_body_root.rotation.y += delta * (1.8 if mode == Mode.WINDUP else 0.55)
	var base_body_pos := Vector3(0.0, OCTA_RADIUS + 0.06 + bob, 0.0)

	if mode == Mode.WINDUP:
		var progress := 1.0 - clampf(_mode_timer / WINDUP_TIME, 0.0, 1.0)
		var freq_hz := lerpf(WINDUP_SQUARE_MIN_HZ, WINDUP_SQUARE_MAX_HZ, progress)
		_windup_phase += delta * freq_hz
		# Crisp rapid square-wave in/out motion for all 8 outer plates
		var sq := 1.0 if fposmod(_windup_phase, 1.0) < 0.5 else -1.0
		var amp := lerpf(0.032, WINDUP_FACE_AMP, progress)
		var off := maxf(0.012, BASE_FACE_OFFSET + sq * amp)
		_apply_face_offsets(off)
		# Whole-body vibration signaling active charge state
		var shake_amp := lerpf(WINDUP_SHAKE_MIN, WINDUP_SHAKE_MAX, progress)
		var shake := Vector3(
			_rng.randf_range(-1.0, 1.0),
			_rng.randf_range(-0.85, 0.85),
			_rng.randf_range(-1.0, 1.0)
		) * shake_amp
		_body_root.position = base_body_pos + shake
		_set_core_glow(Color("#ffb84d").lerp(Color("#fff0a8"), progress * 0.45), lerpf(1.6, 3.8, progress))
		if _core_mesh != null:
			var core_scale := 1.0 + 0.22 * progress + 0.08 * sq
			_core_mesh.scale = Vector3.ONE * core_scale
	elif mode == Mode.COOLDOWN and _burst_pending:
		# Subtle rapid vibration + square-wave readiness while queuing a burst follow-up
		_windup_phase += delta * WINDUP_SQUARE_MAX_HZ
		var sq := 1.0 if fposmod(_windup_phase, 1.0) < 0.5 else -1.0
		_apply_face_offsets(maxf(0.015, BASE_FACE_OFFSET + sq * 0.038))
		var shake := Vector3(
			_rng.randf_range(-1.0, 1.0),
			_rng.randf_range(-0.7, 0.7),
			_rng.randf_range(-1.0, 1.0)
		) * 0.028
		_body_root.position = base_body_pos + shake
		if _core_mesh != null:
			_core_mesh.scale = Vector3.ONE * (1.14 + 0.06 * sq)
	else:
		_body_root.position = base_body_pos
		var target_off := DORMANT_FACE_OFFSET if mode == Mode.DORMANT else (BASE_FACE_OFFSET + sin(_idle_phase * 2.1) * 0.006)
		var next_off := lerpf(_face_offset, target_off, minf(1.0, delta * 8.0))
		_apply_face_offsets(next_off)
		if _core_mesh != null:
			_core_mesh.scale = _core_mesh.scale.lerp(Vector3.ONE, minf(1.0, delta * 8.0))

func _fire_bolt() -> void:
	if not is_instance_valid(_player) or not is_inside_tree():
		return
	var origin := _body_root.global_position if _body_root != null else global_position + Vector3.UP * (OCTA_RADIUS + 0.06)
	var aim_point := compute_predicted_aim_point(_player, origin)
	var shot_dir := (aim_point - origin).normalized()
	if shot_dir.length_squared() < 0.0001:
		shot_dir = Vector3.FORWARD

	var bolt := FloatstoneBoltScript.new()
	bolt.name = "FloatstoneBolt"
	var host := get_parent() if get_parent() != null else get_tree().current_scene
	if host == null:
		host = get_tree().root
	host.add_child(bolt)
	var bolt_start := origin + shot_dir * (OCTA_RADIUS + 0.14)
	bolt.launch(self, bolt_start, shot_dir, BOLT_DAMAGE, BOLT_BURNING, BOLT_SPEED, BOLT_RANGE)
	var network := _enemy_network()
	if network != null and network.has_method("broadcast_projectile_visual"):
		network.broadcast_projectile_visual("floatstone_bolt", {
			"start": bolt_start,
			"direction": shot_dir,
			"speed": BOLT_SPEED,
			"max_range": BOLT_RANGE,
		})

	# Crisp backward recoil away from the shot direction
	var flat_shot := _flat(shot_dir)
	if flat_shot.length_squared() > 0.0001:
		_recoil_vel = -flat_shot.normalized() * RECOIL_IMPULSE
	else:
		_recoil_vel = Vector3.BACK * RECOIL_IMPULSE
	_apply_face_offsets(BASE_FACE_OFFSET + 0.055)

func _pick_blind_panic_dir(hint_dir: Vector3 = Vector3.ZERO) -> Vector3:
	var base_dir := _flat(hint_dir)
	if base_dir.length_squared() > 0.0001:
		base_dir = base_dir.normalized()
		var angle := _rng.randf_range(-0.95, 0.95) if _rng.randf() < 0.55 else _rng.randf_range(-PI, PI)
		return base_dir.rotated(Vector3.UP, angle)
	var angle := _rng.randf_range(0.0, TAU)
	return Vector3(sin(angle), 0.0, cos(angle))

func _apply_hover_movement(delta: float, target_hover: float) -> void:
	_hover_height = lerpf(_hover_height, target_hover, minf(1.0, delta * 5.5))
	var ground_y := _sample_ground_y()
	var desired_y := ground_y + _hover_height
	var vert_vel := clampf((desired_y - global_position.y) * 6.5, -5.5, 5.5)

	_recoil_vel = _recoil_vel.move_toward(Vector3.ZERO, RECOIL_DECAY * delta)
	_knockback_velocity = _knockback_velocity.move_toward(Vector3.ZERO, 16.0 * delta)
	var total_horiz := _move_vel + _recoil_vel + Vector3(_knockback_velocity.x, 0.0, _knockback_velocity.z)
	velocity = Vector3(total_horiz.x, vert_vel + _knockback_velocity.y, total_horiz.z)
	gravity_motion.slide(self)

func _get_world_controller() -> Node:
	if is_instance_valid(_wet_world):
		return _wet_world
	if is_inside_tree():
		_wet_world = get_tree().get_first_node_in_group("world_controller")
	return _wet_world

func _update_wetness(delta: float) -> void:
	var world := _get_world_controller()
	var contact := is_instance_valid(world) and world.has_method("is_touching_water") and bool(world.is_touching_water(global_position, BODY_HALF))
	effects.set_wet_contact(contact)
	var strength := effects.get_strength("wet")
	if strength <= 0.0:
		_wet_drip_credit = 0.0
		return
	_wet_drip_credit += 10.0 * strength * delta
	if _wet_drip_credit >= 1.0:
		_wet_drip_credit -= 1.0
		get_tree().call_group("world_particles", "wet_drip_from", self)

func wet_drip_origin(direction: Vector3, clearance: float) -> Vector3:
	return global_position + Vector3(0.0, OCTA_RADIUS + 0.06, 0.0) + direction.normalized() * (BODY_HALF + clearance)

func blocks_wet_drip(point: Vector3, clearance: float) -> bool:
	var center := global_position + Vector3(0.0, OCTA_RADIUS + 0.06, 0.0)
	return center.distance_to(point) <= BODY_HALF + clearance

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
			_mode_timer = maxf(0.0, _mode_timer - delta * maxf(0.05, 1.0 - decay))
			_update_wetness(delta)
		_animate_shell(delta)
		return
	_replica_position = Vector3.INF
	if _body_root == null or mode == Mode.STONE:
		return

	_update_wetness(delta)
	if effects.is_paralyzed():
		_move_vel = Vector3.ZERO
		velocity = Vector3.ZERO
		if not gravity_motion.impulse.is_zero_approx():
			gravity_motion.slide(self)
		return
	var agility := (1.0 - decay) * effects.get_movement_multiplier()
	var sight_mult := effects.get_sight_range_multiplier()
	var eff_perception := PERCEPTION_RANGE * sight_mult
	var eff_sight := SIGHT_RANGE * sight_mult

	match mode:
		Mode.DORMANT:
			_dormant_timer -= delta
			if _dormant_timer <= 0.0:
				_dormant_timer = DORMANT_CHECK_INTERVAL
				_player = _find_nearest_player()
				if is_instance_valid(_player) and global_position.distance_to(_player.global_position) <= eff_perception:
					_blind_panic_timer = 0.0
					_enter(Mode.WAKING)
					_animate_shell(delta)
					return
			_move_vel = _move_vel.move_toward(Vector3.ZERO, MOVE_ACCEL * delta)
			_apply_hover_movement(delta, 0.0)

		Mode.WAKING:
			_player = _find_nearest_player()
			_update_target_velocity_sample(_player, delta)
			if is_instance_valid(_player):
				var toward := _flat(_player.global_position - global_position)
				if toward.length_squared() > 0.0001:
					rotation.y = lerp_angle(rotation.y, _yaw_from_dir(toward.normalized()), minf(1.0, delta * 6.0))
			_mode_timer -= delta * (1.0 - decay)
			var wake_t := 1.0 - clampf(_mode_timer / WAKING_TIME, 0.0, 1.0)
			var eased := 1.0 - pow(1.0 - wake_t, 3.0)
			_move_vel = _move_vel.move_toward(Vector3.ZERO, MOVE_ACCEL * delta)
			_apply_hover_movement(delta, HOVER_HEIGHT * eased)
			if _mode_timer <= 0.0:
				_enter(Mode.ENGAGE)

		Mode.ENGAGE:
			if _home_distance() > MAX_LEASH_RANGE or PersistentBase.is_in_safe_zone(get_tree(), global_position, 0.5):
				_returning_from_leash = true
				_enter(Mode.RETURN)
				_animate_shell(delta)
				return
			_player = _find_nearest_player()
			_update_target_velocity_sample(_player, delta)
			if not is_instance_valid(_player) or global_position.distance_to(_player.global_position) > eff_sight:
				_enter(Mode.RETURN)
				_animate_shell(delta)
				return
			var to_player := _flat(_player.global_position - global_position)
			var dist := to_player.length()
			var dir := to_player.normalized() if dist > 0.0001 else Vector3.FORWARD
			rotation.y = lerp_angle(rotation.y, _yaw_from_dir(dir), minf(1.0, delta * 5.5))

			var strafe := dir.rotated(Vector3.UP, PI * 0.5 * _strafe_sign)
			var desired_vel := Vector3.ZERO
			if dist > PREFERRED_MAX_DIST:
				desired_vel = dir * (MAX_MOVE_SPEED * agility)
			elif dist < PREFERRED_MIN_DIST:
				desired_vel = (-dir * 0.72 + strafe * 0.50).normalized() * (MAX_MOVE_SPEED * 0.65 * agility)
			else:
				desired_vel = strafe * (MAX_MOVE_SPEED * 0.25 * agility)

			_move_vel = _move_vel.move_toward(desired_vel, MOVE_ACCEL * agility * delta)
			_apply_hover_movement(delta, HOVER_HEIGHT)

			_fire_cooldown = maxf(0.0, _fire_cooldown - delta * (1.0 - decay))
			if _fire_cooldown <= 0.0 and dist <= PREFERRED_MAX_DIST + 0.8 and _has_line_of_sight(_player):
				_enter(Mode.WINDUP)

		Mode.WINDUP:
			if _home_distance() > MAX_LEASH_RANGE:
				_returning_from_leash = true
				_enter(Mode.RETURN)
				_animate_shell(delta)
				return
			_player = _find_nearest_player()
			_update_target_velocity_sample(_player, delta)
			if not is_instance_valid(_player) or global_position.distance_to(_player.global_position) > eff_sight:
				_enter(Mode.RETURN)
				_animate_shell(delta)
				return
			var to_player := _flat(_player.global_position - global_position)
			if to_player.length_squared() > 0.0001:
				rotation.y = lerp_angle(rotation.y, _yaw_from_dir(to_player.normalized()), minf(1.0, delta * 6.8))
			_move_vel = _move_vel.move_toward(Vector3.ZERO, MOVE_ACCEL * 1.4 * delta)
			_apply_hover_movement(delta, HOVER_HEIGHT)
			_mode_timer -= delta * (1.0 - decay)
			if _mode_timer <= 0.0:
				_fire_bolt()
				_finish_shot_and_schedule_next()

		Mode.COOLDOWN:
			if _home_distance() > MAX_LEASH_RANGE:
				_returning_from_leash = true
				_enter(Mode.RETURN)
				_animate_shell(delta)
				return
			_player = _find_nearest_player()
			_update_target_velocity_sample(_player, delta)
			if not is_instance_valid(_player) or global_position.distance_to(_player.global_position) > eff_sight:
				_enter(Mode.RETURN)
				_animate_shell(delta)
				return
			var to_player := _flat(_player.global_position - global_position)
			var dist := to_player.length()
			var dir := to_player.normalized() if dist > 0.0001 else Vector3.FORWARD
			rotation.y = lerp_angle(rotation.y, _yaw_from_dir(dir), minf(1.0, delta * 5.2))

			var strafe := dir.rotated(Vector3.UP, PI * 0.5 * _strafe_sign)
			var desired_vel := Vector3.ZERO
			if _burst_pending:
				desired_vel = strafe * (MAX_MOVE_SPEED * 0.18 * agility)
			elif dist > PREFERRED_MAX_DIST:
				desired_vel = dir * (MAX_MOVE_SPEED * agility)
			elif dist < PREFERRED_MIN_DIST:
				desired_vel = (-dir * 0.72 + strafe * 0.50).normalized() * (MAX_MOVE_SPEED * 0.65 * agility)
			else:
				desired_vel = strafe * (MAX_MOVE_SPEED * 0.30 * agility)

			_move_vel = _move_vel.move_toward(desired_vel, MOVE_ACCEL * agility * delta)
			_apply_hover_movement(delta, HOVER_HEIGHT)
			_mode_timer -= delta * (1.0 - decay)
			if _mode_timer <= 0.0:
				if _burst_pending:
					if dist <= PREFERRED_MAX_DIST + 1.5 and _has_line_of_sight(_player):
						_fire_bolt()
						_finish_shot_and_schedule_next()
					else:
						_burst_pending = false
						_burst_shots_fired = 0
						_fire_cooldown = 0.0
						_enter(Mode.ENGAGE)
				else:
					_fire_cooldown = 0.0
					_enter(Mode.ENGAGE)

		Mode.RETURN:
			var home := _home_world()
			var to_home := _flat(home - global_position)
			var home_dist := to_home.length()
			if not _returning_from_leash and home_dist <= MAX_LEASH_RANGE * 0.85:
				_player = _find_nearest_player()
				if is_instance_valid(_player) and global_position.distance_to(_player.global_position) <= eff_perception:
					_blind_panic_timer = 0.0
					_enter(Mode.ENGAGE)
					_animate_shell(delta)
					return
			if _blind_panic_timer > 0.0 and not _returning_from_leash:
				_blind_panic_timer = maxf(0.0, _blind_panic_timer - delta)
				_blind_panic_retarget -= delta
				if _blind_panic_retarget <= 0.0 or _blind_panic_dir.length_squared() <= 0.0001 or is_on_wall():
					_blind_panic_retarget = _rng.randf_range(0.95, 1.25)
					_blind_panic_dir = _pick_blind_panic_dir(_blind_panic_hint if _rng.randf() < 0.5 else Vector3.ZERO)
				var pdir := _blind_panic_dir
				if home_dist > MAX_LEASH_RANGE * 0.85 and to_home.length_squared() > 0.0001:
					pdir = to_home.normalized()
					_blind_panic_dir = pdir
				elif PersistentBase.is_in_safe_zone(get_tree(), global_position + pdir * 2.0, 0.5):
					var away_base := PersistentBase.get_safe_zone_repel_dir(get_tree(), global_position)
					if away_base.length_squared() > 0.0001:
						pdir = away_base
						_blind_panic_dir = pdir
				rotation.y = lerp_angle(rotation.y, _yaw_from_dir(pdir), minf(1.0, delta * 6.5))
				_move_vel = _move_vel.move_toward(pdir * (MAX_MOVE_SPEED * 0.9 * agility), MOVE_ACCEL * agility * delta)
				_apply_hover_movement(delta, HOVER_HEIGHT)
			elif home_dist > 1.2:
				var dir := to_home.normalized()
				rotation.y = lerp_angle(rotation.y, _yaw_from_dir(dir), minf(1.0, delta * 5.0))
				_move_vel = _move_vel.move_toward(dir * (MAX_MOVE_SPEED * agility), MOVE_ACCEL * agility * delta)
				_apply_hover_movement(delta, HOVER_HEIGHT)
			else:
				_move_vel = _move_vel.move_toward(Vector3.ZERO, MOVE_ACCEL * 1.5 * delta)
				_apply_hover_movement(delta, 0.0)
				if _hover_height <= 0.06:
					_hover_height = 0.0
					_enter(Mode.DORMANT)

	_animate_shell(delta)

func _hit_by_loose_item(body: Node3D) -> void:
	var network := _enemy_network()
	if not body is PhysicalItem or mode == Mode.STONE or hp <= 0.0 or body.is_claimed or (network != null and network.is_replica()):
		return
	var center := global_position + Vector3.UP * (OCTA_RADIUS + 0.06)
	var towards := (center - body.global_position).normalized()
	var closing: float = body.linear_velocity.dot(towards)
	if closing < 2.4:
		return
	var force: float = body.get_total_mass() * closing
	if force >= 0.6:
		InteractionResolver.apply_damage_points(self, clampf(force * 8.0, 3.0, 30.0), {"source": "投掷物"})

func apply_knockback(impulse: Vector3) -> void:
	var network := _enemy_network()
	if mode == Mode.STONE or hp <= 0.0 or (network != null and network.is_replica()):
		return
	var scaled := impulse * 0.75
	var horiz := Vector2(_knockback_velocity.x + scaled.x, _knockback_velocity.z + scaled.z)
	if horiz.length() > 10.5:
		horiz = horiz.normalized() * 10.5
	var vy := clampf(_knockback_velocity.y + scaled.y * 0.65, -4.0, 4.0)
	_knockback_velocity = Vector3(horiz.x, vy, horiz.y)

func launch_from_explosion(impulse: Vector3) -> void:
	var network := _enemy_network()
	if mode == Mode.STONE or (network != null and network.is_replica()):
		return
	_recoil_vel += _flat(impulse) * 0.75

func launch_from_trap(launch: Vector3) -> void:
	launch_from_explosion(launch)

func _shake(strength: float) -> void:
	if is_inside_tree():
		get_tree().call_group("impact_camera", "shake_impact_at", global_position, strength)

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
					_shake(0.26)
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
	if hp <= 0.0:
		if direct_hit:
			_shake(0.38)
		if network != null:
			network.mark_dead(self)
		_selectable(false)
		set_physics_process(false)
		if is_inside_tree():
			var burst_pos := global_position + Vector3.UP * (_hover_height * 0.5)
			get_tree().call_group("world_particles", "harvest_chips", burst_pos, Color("#66e5ff"), 5)
			get_tree().call_group("world_particles", "harvest_chips", burst_pos + Vector3.UP * 0.15, Color("#b57aff"), 4)
			get_tree().call_group("world_particles", "combustion_burst", burst_pos + Vector3.UP * 0.5, 1.15, false)
			get_tree().call_group("world_particles", "dust", global_position + Vector3.UP * 0.2, 1.2)
			if RecipeUnlockManager.claim_first_win("crystal_floatstone") or _rng.randf() < 0.25:
				get_tree().call_group("world_loot_spawners", "spawn_burst_loot", "mat_ancient_core", 1, global_position)
			if RecipeUnlockManager.current_layer >= 2:
				RecipeUnlockManager.claim_first_win("archipelago_floatstone")
			HuntLoot.spawn(self, "crystal_floatstone", _rng)
		queue_free()
	else:
		if direct_hit:
			_trigger_hit_flash()
			_shake(clampf(0.22 + loss * 0.005, 0.22, 0.36))
		var hit_from: Variant = context.get("hit_from", Vector3.INF)
		var ref_pos: Vector3 = hit_from if hit_from is Vector3 and (hit_from as Vector3).is_finite() else Vector3.INF
		var nearest := _find_nearest_player()
		var attacker_pos := ref_pos if ref_pos.is_finite() else (nearest.global_position if is_instance_valid(nearest) else Vector3.INF)
		var attacker_dist := global_position.distance_to(attacker_pos) if attacker_pos.is_finite() else INF
		var eff_sight := SIGHT_RANGE * effects.get_sight_range_multiplier()
		var eff_perception := PERCEPTION_RANGE * effects.get_sight_range_multiplier()
		var out_of_sight := attacker_dist > eff_sight or (mode in [Mode.DORMANT, Mode.RETURN] and attacker_dist > eff_perception)
		if String(context.get("source", "")) != "燃烧" and out_of_sight:
			_blind_panic_timer = 5.0
			_blind_panic_retarget = _rng.randf_range(0.95, 1.25)
			_blind_panic_hint = _flat(attacker_pos - global_position).normalized() if attacker_pos.is_finite() else Vector3.ZERO
			_blind_panic_dir = _pick_blind_panic_dir(_blind_panic_hint)
			_returning_from_leash = false
			if mode == Mode.DORMANT:
				_enter(Mode.RETURN)
		elif mode == Mode.DORMANT:
			_player = nearest
			_enter(Mode.WAKING)
	result["damaged"] = true
	result["tool_wear"] = 2.0
	return result

func tick_status_effects(dt: float) -> void:
	if _flame_interval <= 0.0 and effects.is_inactive():
		return
	_flame_interval = maxf(0.0, _flame_interval - dt)
	var burning := effects.get_strength(StatusEffects.BURNING)
	if _flame_interval <= 0.0 and burning > 0.0 and hp > 0.0 and is_inside_tree():
		get_tree().call_group("world_particles", "actor_flames", global_position + Vector3.UP * (OCTA_RADIUS + 0.1), 0.55, burning)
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
	var body := "古代浮游晶石"
	if detailed:
		body = "悬浮于低空的结晶异体，受惊苏醒后会与目标拉开距离，凝聚并齐射锐利晶刺。\n晶壳 %.0f / %.0f" % [hp, MAX_HP]
		body += "\n击败可得%s。首胜必掉古代核心，之后有 25%% 概率掉落。" % HuntLoot.describe("crystal_floatstone")
		var status := effects.describe()
		if not status.is_empty():
			body += "\n" + status
	return {"title": "晶能浮石", "body": body, "accent": Color("#e8a84c")}

func advance_collapse(dt: float, exposed: bool) -> void:
	var network := _enemy_network()
	if (network != null and network.is_replica()) or not exposed or mode == Mode.STONE or hp <= 0.0:
		return
	decay = minf(1.0, decay + dt / 7.0)
	for material in _shell_materials:
		material.set_shader_parameter("collapse_decay", decay)
	if decay >= 0.9999:
		_enter(Mode.STONE)
		velocity = Vector3.ZERO
		collision_layer = 2
		_selectable(false)
		remove_from_group("enemies")
		remove_from_group("collapse_enemies")
		set_physics_process(false)

func apply_collapse_exposure(dt: float, exposed: bool) -> void:
	advance_collapse(dt, exposed)

func _enemy_network() -> Node:
	return get_tree().get_first_node_in_group("shared_enemy_network") if is_inside_tree() else null

func enemy_network_id() -> String:
	if _network_spawn.is_empty() and is_inside_tree():
		_network_spawn = str(Vector3i((global_position * 100.0).round()))
	return _network_spawn

func play_death_fx() -> void:
	if not is_inside_tree():
		return
	var burst_pos := global_position + Vector3.UP * (_hover_height * 0.5)
	get_tree().call_group("world_particles", "harvest_chips", burst_pos, Color("#66e5ff"), 5)
	get_tree().call_group("world_particles", "harvest_chips", burst_pos + Vector3.UP * 0.15, Color("#b57aff"), 4)
	get_tree().call_group("world_particles", "combustion_burst", burst_pos + Vector3.UP * 0.5, 1.15, false)
	get_tree().call_group("world_particles", "dust", global_position + Vector3.UP * 0.2, 1.2)
	_shake(0.32)

func enemy_network_state() -> Array:
	return [global_position, rotation.y, mode, hp, decay, _hover_height, _face_offset, effects.snapshot_strengths(), _burst_pending]

func apply_enemy_network_state(state: Array) -> void:
	if not _replica_position.is_finite() or global_position.distance_squared_to(state[0]) > 8.0 * 8.0:
		global_position = state[0]
		rotation.y = state[1]
	_replica_position = state[0]
	_replica_rotation = state[1]
	if mode != state[2]:
		_player = null
		_enter(state[2])
		if mode == Mode.STONE:
			collision_layer = 2
			_selectable(false)
	var prev_hp := hp
	hp = state[3]
	if hp < prev_hp - 0.5:
		_trigger_hit_flash()
	_update_hp_bar_visual()
	if decay != state[4]:
		decay = state[4]
		for material in _shell_materials:
			material.set_shader_parameter("collapse_decay", decay)
	_hover_height = state[5]
	if mode != Mode.WINDUP and mode != Mode.COOLDOWN:
		_apply_face_offsets(state[6])
	effects.load_strengths(state[7])
	if state.size() > 8:
		_burst_pending = bool(state[8])
