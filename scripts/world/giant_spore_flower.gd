class_name GiantSporeFlower
extends CharacterBody3D

const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
const ActorStatusVisuals := preload("res://scripts/visual/actor_status_visuals.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")
const WorldHPBar := preload("res://scripts/visual/world_hp_bar.gd")
const EcoFaction := preload("res://scripts/core/eco_faction.gd")
const TreasureChestScript := preload("res://scripts/world/treasure_chest.gd")
const RemoteSlime := preload("res://scripts/net/remote_slime.gd")

enum Mode {
	DORMANT,
	TRACKING,
	VOLLEY_WINDUP,
	SLAM_WINDUP,
	SLAM_DROP,
	SLAM_RECOVER,
	COOLDOWN,
	STONE,
}

const MAX_HP := 195.0
const BODY_RADIUS := 0.68
const BODY_HEIGHT := 1.15
const CROWN_REST_Y := 0.50
const AGGRO_RANGE := 16.0
const DISENGAGE_RANGE := 19.0
const DORMANT_CHECK_INTERVAL := 0.25
const HIT_FLASH_DURATION := 0.14

# Attack 1: High-Arc Spore Mortar Carpet-Bombing (Mid / Long Range)
const VOLLEY_MIN_RANGE := 2.6
const VOLLEY_MAX_RANGE := 15.5
const VOLLEY_WINDUP_TIME := 0.55
const VOLLEY_COOLDOWN := 2.8
const VOLLEY_RECOIL_TIME := 0.26
const VOLLEY_PELLET_COUNT := 7
const PELLET_FLIGHT_TIME_MIN := 1.35
const PELLET_FLIGHT_TIME_MAX := 1.75
const PELLET_MAX_LEAD_DISTANCE := 7.0
const PELLET_MORTAR_GRAVITY := GameConfig.GRAVITY * 1.35
const PELLET_CENTER_JITTER_MAX := 0.5
const PELLET_RING_RADIUS_MIN := 1.8
const PELLET_RING_RADIUS_MAX := 4.8
const PELLET_SPLASH_RADIUS := 1.10
const PELLET_DAMAGE := 9.0
const PELLET_ADHESION := 0.45
const PELLET_BLIND := 0.50
const PELLET_MULTI_HIT_WINDOW := 0.25
const PELLET_MULTI_HIT_SCALE := 0.35

# Attack 2: Fast Close-Range Ground Slam
const SLAM_TRIGGER_RADIUS := 2.6
const SLAM_RADIUS := 2.65
const SLAM_WINDUP_TIME := 0.70
const SLAM_LIFT_DURATION := 0.27
const SLAM_LIFT_HEIGHT := 1.25
const SLAM_DROP_TIME := 0.10
const SLAM_DAMAGE := 22.0
const SLAM_ADHESION := 0.30
const SLAM_RECOVER_TIME := 0.85
const SLAM_COOLDOWN := 2.4
const SLAM_KNOCKBACK_HORIZ := 6.8
const SLAM_KNOCKBACK_UP := 3.4

# Death loot
const WAND_MODULE_DROP_CHANCE := 0.35
const DEATH_SAC_MIN := 1
const DEATH_SAC_MAX := 2
# Hit loot: every point of damage has a chance to shake a sac loose. Over one
# full health bar the expected yield is HIT_SAC_BUDGET, so a kill averages
# HIT_SAC_BUDGET + 1.5 = 4 sacs (two mortar batches or one scatter module).
# Damage counted toward hit loot is capped at MAX_HP so healing the flower
# can't farm extra sacs.
const HIT_SAC_BUDGET := 2.5

const DAMAGE_RESPONSES := {
	"impact": 1.0,
	"pick": 0.85,
	"cut": 1.25,
	"burning": 1.35,
	InteractionResolver.DAMAGE_STRENGTH: 1.0,
}

var effects := StatusEffects.new()
var mode: int = Mode.DORMANT
var hp: float = MAX_HP
var decay: float = 0.0

var _home_local := Vector3.ZERO
var _player: Node3D = null
var _dormant_timer := 0.0
var _mode_timer := 0.0
var _volley_cooldown := 0.0
var _slam_cooldown := 0.0
var _recoil_timer := 0.0
var _idle_phase := 0.0
var _hit_flash := 0.0
var _frost_visual := 0.0
var _wobble_impulse := 0.0
var _spore_dust_timer := 0.0
var _wet_drip_credit := 0.0
var _wet_world: Node = null
var _flame_interval := 0.0

var _base_root: Node3D = null
var _stem_mesh: MeshInstance3D = null
var _crown_root: Node3D = null
var _throat_pivot: Node3D = null
var _throat_core_mesh: MeshInstance3D = null
var _petal_pivots: Array[Node3D] = []
var _petal_base_pitches: Array[float] = []
var _root_pivots: Array[Node3D] = []
var _root_anchors: Array[Vector3] = []
var _root_attach_offsets: Array[Vector3] = []
var _throat_mat: ShaderMaterial = null
var _rim_mat: ShaderMaterial = null
var _shell_materials: Array[ShaderMaterial] = []
var _slam_ring: MeshInstance3D = null
var _slam_ring_mat: StandardMaterial3D = null
var _slam_fill: MeshInstance3D = null
var _slam_fill_mat: ShaderMaterial = null
var _slam_telegraph_baked_pos := Vector3.INF
var _hp_bar_mesh: MeshInstance3D = null
var _hp_bar_mat: ShaderMaterial = null

static var _telegraph_fill_shader: Shader = null

static func _get_telegraph_fill_shader() -> Shader:
	if _telegraph_fill_shader == null:
		_telegraph_fill_shader = Shader.new()
		_telegraph_fill_shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;
uniform vec4 tint_color : source_color = vec4(0.95, 0.24, 0.14, 0.22);
uniform float fill_progress = 1.0;
void fragment() {
	if (UV.x > fill_progress) {
		discard;
	}
	ALBEDO = tint_color.rgb;
	ALPHA = tint_color.a;
}
"""
	return _telegraph_fill_shader

static func sample_telegraph_surface_y(world: Node, wx: float, wz: float, fallback_y: float) -> float:
	var y := fallback_y
	if world != null and is_instance_valid(world):
		var probe := Vector3(wx, fallback_y, wz)
		if world.has_method("get_ground_height_at"):
			y = float(world.get_ground_height_at(probe))
		if world.has_method("get_water_depth_at") and float(world.get_water_depth_at(probe)) > 0.0 and y < WorldController.WATER_LEVEL:
			y = WorldController.WATER_LEVEL
	return y

static func build_conforming_ring_mesh(
	world: Node,
	center: Vector3,
	outer_radius: float,
	band_width: float,
	y_offset: float = 0.11,
	segments: int = 36
) -> ArrayMesh:
	var inner_r := maxf(0.05, outer_radius - band_width)
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	verts.resize((segments + 1) * 2)
	uvs.resize((segments + 1) * 2)
	for i in range(segments + 1):
		var t := float(i) / float(segments)
		var angle := t * TAU
		var ca := cos(angle)
		var sa := sin(angle)
		var ix := ca * inner_r
		var iz := sa * inner_r
		var ox := ca * outer_radius
		var oz := sa * outer_radius
		var iy := sample_telegraph_surface_y(world, center.x + ix, center.z + iz, center.y) - center.y + y_offset
		var oy := sample_telegraph_surface_y(world, center.x + ox, center.z + oz, center.y) - center.y + y_offset
		verts[i * 2] = Vector3(ix, iy, iz)
		verts[i * 2 + 1] = Vector3(ox, oy, oz)
		uvs[i * 2] = Vector2(0.0, t)
		uvs[i * 2 + 1] = Vector2(1.0, t)
	indices.resize(segments * 6)
	for i in range(segments):
		var a := i * 2
		var b := a + 1
		var c := a + 2
		var d := a + 3
		indices[i * 6] = a
		indices[i * 6 + 1] = b
		indices[i * 6 + 2] = c
		indices[i * 6 + 3] = b
		indices[i * 6 + 4] = d
		indices[i * 6 + 5] = c
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

static func build_conforming_disc_mesh(
	world: Node,
	center: Vector3,
	outer_radius: float,
	y_offset: float = 0.07,
	segments: int = 36,
	rings: int = 4
) -> ArrayMesh:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	var stride := segments + 1
	verts.resize((rings + 1) * stride)
	uvs.resize((rings + 1) * stride)
	for r_idx in range(rings + 1):
		var r_norm := float(r_idx) / float(rings)
		var r := outer_radius * r_norm
		for s_idx in range(stride):
			var t := float(s_idx) / float(segments)
			var angle := t * TAU
			var dx := cos(angle) * r
			var dz := sin(angle) * r
			var dy := sample_telegraph_surface_y(world, center.x + dx, center.z + dz, center.y) - center.y + y_offset
			var idx := r_idx * stride + s_idx
			verts[idx] = Vector3(dx, dy, dz)
			uvs[idx] = Vector2(r_norm, t)
	indices.resize(rings * segments * 6)
	var out_i := 0
	for r_idx in range(rings):
		for s_idx in range(segments):
			var a := r_idx * stride + s_idx
			var b := (r_idx + 1) * stride + s_idx
			var c := a + 1
			var d := b + 1
			indices[out_i] = a
			indices[out_i + 1] = b
			indices[out_i + 2] = c
			indices[out_i + 3] = b
			indices[out_i + 4] = d
			indices[out_i + 5] = c
			out_i += 6
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

var _rng := RandomNumberGenerator.new()
var _hit_loot_damage := 0.0
var _network_spawn := ""
var _replica_position := Vector3.INF
var _replica_rotation := 0.0


class SporePellet extends "res://scripts/world/enemy_projectile.gd":
	const STEP := 1.0 / 30.0
	const MAX_FLIGHT_TIME := 3.5
	const HIT_MASK := 1 | 2 | 4 | 128
	const PLAYER_TOUCH_RADIUS := 0.52
	const TRAIL_INTERVAL := 0.26

	var _start := Vector3.ZERO
	var _velocity := Vector3.ZERO
	var _landing := Vector3.INF
	var _flight_time := 1.5
	var _splash_radius := PELLET_SPLASH_RADIUS
	var _damage := PELLET_DAMAGE
	var _adhesion := PELLET_ADHESION
	var _blind := PELLET_BLIND
	var _volley_hits: Dictionary = {}
	var _time := 0.0
	var _trail_accum := 0.0
	var _world: Node = null
	var _orb_root: Node3D = null
	var _telegraph_ring: MeshInstance3D = null
	var _telegraph_mat: StandardMaterial3D = null
	var _telegraph_fill: MeshInstance3D = null
	var _telegraph_fill_mat: ShaderMaterial = null

	func launch_visual(
		start: Vector3,
		velocity: Vector3,
		landing: Vector3 = Vector3.INF,
		flight_time: float = 1.5,
		splash_radius: float = PELLET_SPLASH_RADIUS
	) -> void:
		launch(null, start, velocity, landing, flight_time, splash_radius, 0.0, 0.0, 0.0, {}, true)

	func launch(
		caster: CollisionObject3D,
		start: Vector3,
		velocity: Vector3,
		landing: Vector3 = Vector3.INF,
		flight_time: float = 1.5,
		splash_radius: float = PELLET_SPLASH_RADIUS,
		damage: float = PELLET_DAMAGE,
		adhesion: float = PELLET_ADHESION,
		blind: float = PELLET_BLIND,
		volley_hits: Dictionary = {},
		visual_only := false
	) -> void:
		setup_shot(caster, visual_only)
		_start = start
		_velocity = velocity
		_landing = landing
		_flight_time = maxf(0.15, flight_time)
		_splash_radius = maxf(0.25, splash_radius)
		_damage = maxf(0.0, damage)
		_adhesion = maxf(0.0, adhesion)
		_blind = maxf(0.0, blind)
		_volley_hits = volley_hits
		global_position = start
		if is_inside_tree():
			_world = get_tree().get_first_node_in_group("world_controller")
		_build_visuals()
		_build_telegraph()

	static func point_at(start: Vector3, velocity: Vector3, time: float) -> Vector3:
		return start + velocity * time + Vector3.DOWN * (0.5 * PELLET_MORTAR_GRAVITY * time * time)

	func _build_visuals() -> void:
		_orb_root = Node3D.new()
		_orb_root.name = "SporePelletVisual"
		add_child(_orb_root)

		var outer := MeshInstance3D.new()
		var outer_sphere := SphereMesh.new()
		outer_sphere.radius = 0.19
		outer_sphere.height = 0.38
		outer_sphere.radial_segments = 10
		outer_sphere.rings = 6
		outer.mesh = outer_sphere
		outer.material_override = ItemMeshBuilder.make_toon_alpha_material(
			Color(0.86, 0.24, 0.42, 0.76),
			Color("#e85874"),
			0.75,
			0.35,
			0.35
		)
		outer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_orb_root.add_child(outer)

		var core := MeshInstance3D.new()
		var core_sphere := SphereMesh.new()
		core_sphere.radius = 0.11
		core_sphere.height = 0.22
		core_sphere.radial_segments = 8
		core_sphere.rings = 5
		core.mesh = core_sphere
		core.material_override = ItemMeshBuilder.make_toon_material(
			Color("#f0c69a"),
			Color("#f5b878"),
			1.20,
			0.2,
			0.2
		)
		core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_orb_root.add_child(core)

	func _build_telegraph() -> void:
		if not _landing.is_finite():
			return
		_landing.y = GiantSporeFlower.sample_telegraph_surface_y(_world, _landing.x, _landing.z, _landing.y)

		_telegraph_ring = MeshInstance3D.new()
		_telegraph_ring.name = "LandingTelegraph"
		_telegraph_ring.top_level = true
		_telegraph_ring.mesh = GiantSporeFlower.build_conforming_ring_mesh(_world, _landing, _splash_radius, 0.13, 0.11, 32)
		_telegraph_mat = StandardMaterial3D.new()
		_telegraph_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_telegraph_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_telegraph_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_telegraph_mat.render_priority = 4
		_telegraph_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_telegraph_mat.albedo_color = Color(0.92, 0.22, 0.48, 0.55)
		_telegraph_ring.material_override = _telegraph_mat
		_telegraph_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_telegraph_ring)
		_telegraph_ring.global_position = _landing
		_telegraph_ring.global_rotation = Vector3.ZERO

		_telegraph_fill = MeshInstance3D.new()
		_telegraph_fill.name = "LandingTelegraphFill"
		_telegraph_fill.top_level = true
		_telegraph_fill.mesh = GiantSporeFlower.build_conforming_disc_mesh(_world, _landing, _splash_radius, 0.07, 32, 4)
		_telegraph_fill_mat = ShaderMaterial.new()
		_telegraph_fill_mat.shader = GiantSporeFlower._get_telegraph_fill_shader()
		_telegraph_fill_mat.render_priority = 3
		_telegraph_fill_mat.set_shader_parameter("tint_color", Color(0.88, 0.18, 0.44, 0.10))
		_telegraph_fill_mat.set_shader_parameter("fill_progress", 0.16)
		_telegraph_fill.material_override = _telegraph_fill_mat
		_telegraph_fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_telegraph_fill)
		_telegraph_fill.global_position = _landing
		_telegraph_fill.global_rotation = Vector3.ZERO

	func _update_telegraph_visual() -> void:
		var progress := clampf(_time / _flight_time, 0.0, 1.0)
		var pulse := 0.5 + 0.5 * sin(_time * 20.0)
		var urgent := clampf((progress - 0.65) / 0.35, 0.0, 1.0)
		if _telegraph_mat != null:
			var ring_col := Color(0.92, 0.22, 0.48, 1.0).lerp(Color(1.0, 0.32, 0.56, 1.0), progress * 0.7)
			ring_col.a = clampf(lerpf(0.45, 0.94, progress) + urgent * pulse * 0.08, 0.0, 0.98)
			_telegraph_mat.albedo_color = ring_col
		if _telegraph_fill_mat != null:
			var fill_col := Color(0.88, 0.18, 0.44, 1.0).lerp(Color(0.98, 0.26, 0.50, 1.0), progress * 0.6)
			fill_col.a = clampf(lerpf(0.10, 0.30, progress) * lerpf(1.0, 0.85 + 0.25 * pulse, urgent), 0.0, 0.38)
			_telegraph_fill_mat.set_shader_parameter("tint_color", fill_col)
			_telegraph_fill_mat.set_shader_parameter("fill_progress", lerpf(0.16, 1.0, progress))

	func _physics_process(delta: float) -> void:
		if not is_inside_tree():
			return
		var world_3d := get_world_3d()
		var space := world_3d.direct_space_state if world_3d != null else null
		var end_time := minf(_time + delta, MAX_FLIGHT_TIME)
		while _time < end_time:
			_time = minf(_time + STEP, end_time)
			var prev_pos := global_position
			var next_pos := point_at(_start, _velocity, _time)

			# Check direct mid-air player contact first.
			if not _visual_only:
				var touched := _check_player_touch(prev_pos, next_pos)
				if touched != null:
					_explode(next_pos)
					return

			# Check water surface contact.
			if _world != null and prev_pos.y > WorldController.WATER_LEVEL and next_pos.y <= WorldController.WATER_LEVEL:
				var frac := (prev_pos.y - WorldController.WATER_LEVEL) / maxf(0.0001, prev_pos.y - next_pos.y)
				var surface := prev_pos.lerp(next_pos, frac)
				if _world.get_water_depth_at(surface) > 0.0:
					_explode(surface)
					return

			if space != null:
				var hit := raycast_segment(space, prev_pos, next_pos, HIT_MASK)
				if not hit.is_empty():
					var hit_pos: Vector3 = hit.get("position", next_pos)
					_explode(hit_pos)
					return

			global_position = next_pos

			if _landing.is_finite() and _time >= _flight_time + 0.04:
				_explode(_landing)
				return

		if _orb_root != null:
			var pulse := 1.0 + sin(_time * 18.0) * 0.12
			_orb_root.scale = Vector3(pulse, 1.0 / sqrt(pulse), pulse)
			_orb_root.rotate_y(delta * 7.5)
			_orb_root.rotate_x(delta * 4.8)

		_trail_accum += delta
		if _trail_accum >= TRAIL_INTERVAL:
			_trail_accum = 0.0
			var cur_vel := _velocity + Vector3.DOWN * (PELLET_MORTAR_GRAVITY * _time)
			get_tree().call_group("world_particles", "dust", global_position, 0.13, -cur_vel * 0.04)

		_update_telegraph_visual()

		if _time >= MAX_FLIGHT_TIME:
			_explode(_landing if _landing.is_finite() else global_position)

	func _check_player_touch(from_pos: Vector3, to_pos: Vector3) -> Node3D:
		var seg := to_pos - from_pos
		var seg_len_sq := seg.length_squared()
		var candidates: Array[Node] = []
		var local_player := get_tree().get_first_node_in_group("player")
		if is_instance_valid(local_player):
			candidates.append(local_player)
		for net_p in get_tree().get_nodes_in_group("network_players"):
			if is_instance_valid(net_p) and net_p.visible:
				candidates.append(net_p)
		var shooter := get_shooter()
		for raw in candidates:
			var target := raw as Node3D
			if target == null or target == shooter:
				continue
			if target is PlayerController and target.slime_stats != null and target.slime_stats.is_dead:
				continue
			if PersistentBase.is_in_safe_zone(get_tree(), target.global_position):
				continue
			var center := target.global_position + Vector3.UP * 0.55
			var t := 0.0
			if seg_len_sq > 0.00001:
				t = clampf((center - from_pos).dot(seg) / seg_len_sq, 0.0, 1.0)
			var closest := from_pos + seg * t
			if closest.distance_to(center) <= PLAYER_TOUCH_RADIUS:
				return target
		return null

	func _collect_splash_targets(at: Vector3) -> Array[Node3D]:
		var targets: Array[Node3D] = []
		if not is_inside_tree():
			return targets
		var candidates: Array[Node] = []
		var local_player := get_tree().get_first_node_in_group("player")
		if is_instance_valid(local_player):
			candidates.append(local_player)
		for net_p in get_tree().get_nodes_in_group("network_players"):
			if is_instance_valid(net_p) and net_p.visible:
				candidates.append(net_p)
		var shooter := get_shooter()
		for raw in candidates:
			var target := raw as Node3D
			if target == null or target == shooter:
				continue
			if target is PlayerController and target.slime_stats != null and target.slime_stats.is_dead:
				continue
			if PersistentBase.is_in_safe_zone(get_tree(), target.global_position):
				continue
			var flat_delta := Vector2(target.global_position.x - at.x, target.global_position.z - at.z)
			var dy := absf((target.global_position.y + 0.5) - at.y)
			if flat_delta.length() <= _splash_radius and dy <= 1.85:
				targets.append(target)
		return targets

	func _explode(at: Vector3) -> void:
		if not _visual_only and is_inside_tree():
			var targets := _collect_splash_targets(at)
			for target in targets:
				_apply_hit_to_actor(target)
		_burst_fx(at)
		queue_free()

	func _apply_hit_to_actor(target: Node3D) -> void:
		if not is_instance_valid(target):
			return
		var now_sec := Time.get_ticks_msec() * 0.001
		var target_key := target.get_instance_id()
		var eff_damage := _damage
		if _volley_hits.has(target_key):
			var last_hit := float(_volley_hits[target_key])
			if now_sec - last_hit <= PELLET_MULTI_HIT_WINDOW:
				eff_damage *= PELLET_MULTI_HIT_SCALE
		_volley_hits[target_key] = now_sec

		if target.is_in_group("network_players"):
			var network := get_tree().get_first_node_in_group("shared_enemy_network")
			if network != null and network.has_method("strike_player"):
				network.strike_player(
					target,
					eff_damage,
					Vector3.ZERO,
					"巨型孢子花",
					{
						StatusEffects.ADHESION: _adhesion,
						StatusEffects.BLIND: _blind,
					}
				)
		else:
			var props := {
				InteractionResolver.DAMAGE_STRENGTH: eff_damage / GameConfig.DAMAGE_POINTS_PER_FULL_STRENGTH,
				StatusEffects.ADHESION: _adhesion,
				StatusEffects.BLIND: _blind,
			}
			InteractionResolver.resolve(target, props, {"source": "巨型孢子花", "direct": true})

	func _burst_fx(at: Vector3) -> void:
		if not is_inside_tree():
			return
		get_tree().call_group("world_particles", "harvest_chips", at + Vector3.UP * 0.12, Color("#f0c69a"), 3)
		get_tree().call_group("world_particles", "harvest_chips", at + Vector3.UP * 0.10, Color("#c93c50"), 2)
		get_tree().call_group("world_particles", "dust", at + Vector3.UP * 0.08, 0.34)
		get_tree().call_group("impact_camera", "shake_impact_at", at, 0.14)


func setup(p_home: Vector3 = Vector3.ZERO) -> void:
	add_to_group("enemies")
	add_to_group("network_enemies")
	add_to_group("collapse_enemies")
	add_to_group("interactables")
	EcoFaction.set_faction(self, EcoFaction.FLORA)
	collision_layer = 2 | 16 | 128
	collision_mask = 1 | 2 | 4
	if p_home != Vector3.ZERO:
		_home_local = p_home
		if position.is_zero_approx():
			position = p_home
	else:
		_home_local = position
	if is_inside_tree():
		_network_spawn = str(Vector3i((global_position * 100.0).round()))
	_rng.seed = hash(_home_local) ^ 0x53504F52

	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = BODY_RADIUS
	cap.height = maxf(BODY_RADIUS * 2.0 + 0.05, BODY_HEIGHT)
	col.shape = cap
	col.position.y = cap.height * 0.5
	add_child(col)

	_build_visuals()
	_build_slam_telegraph()
	_build_hp_bar()

	var sensor := Area3D.new()
	sensor.collision_layer = 0
	sensor.collision_mask = 8
	var touch := CollisionShape3D.new()
	var envelope := CylinderShape3D.new()
	envelope.radius = BODY_RADIUS + 0.28
	envelope.height = BODY_HEIGHT + 0.35
	touch.shape = envelope
	touch.position.y = envelope.height * 0.5
	sensor.add_child(touch)
	sensor.body_entered.connect(_hit_by_loose_item)
	add_child(sensor)

	_enter(Mode.DORMANT)


func _build_visuals() -> void:
	var root_dark := ItemMeshBuilder.make_toon_material(Color("#394624"), Color.BLACK, 0.0, 0.14, 0.12)
	var stem_olive := ItemMeshBuilder.make_toon_material(Color("#4e5e32"), Color.BLACK, 0.0, 0.16, 0.14)
	var petal_crimson := ItemMeshBuilder.make_toon_material(Color("#c93c50"), Color("#8e2034"), 0.06, 0.22, 0.22)
	var spot_cream := ItemMeshBuilder.make_toon_material(Color("#f0c69a"), Color("#e8b482"), 0.08, 0.18, 0.18)
	_rim_mat = ItemMeshBuilder.make_toon_material(Color("#e06a6e"), Color("#c94652"), 0.12, 0.24, 0.24)
	_throat_mat = ItemMeshBuilder.make_toon_material(Color("#4a1826"), Color("#7a1f34"), 0.22, 0.15, 0.15)
	var core_spore_mat := ItemMeshBuilder.make_toon_material(Color("#f0c69a"), Color("#f28f52"), 0.65, 0.2, 0.22)

	_shell_materials = [
		root_dark,
		stem_olive,
		petal_crimson,
		spot_cream,
		_rim_mat,
		_throat_mat,
		core_spore_mat,
	]

	_base_root = Node3D.new()
	_base_root.name = "SporeFlowerRoot"
	add_child(_base_root)

	# Basal mound anchoring the stem into the soil.
	var base_mound := _make_cylinder(0.56, 0.34, 0.22, root_dark)
	base_mound.position.y = 0.10
	_base_root.add_child(base_mound)

	# Gnarled central stem that visibly stretches when lifting the crown.
	_stem_mesh = _make_cylinder(0.26, 0.22, 1.0, stem_olive)
	_stem_mesh.name = "GnarledStem"
	_stem_mesh.position.y = CROWN_REST_Y * 0.5
	_stem_mesh.scale = Vector3(1.0, CROWN_REST_Y, 1.0)
	_base_root.add_child(_stem_mesh)

	# 5 radiating gnarled ground roots anchored around the base.
	_root_pivots.clear()
	_root_anchors.clear()
	_root_attach_offsets.clear()
	for i in 5:
		var angle := (TAU * float(i) / 5.0) + 0.18
		var dir := Vector3(cos(angle), 0.0, sin(angle))
		var anchor := dir * 0.96 + Vector3(0.0, 0.03, 0.0)
		var attach_offset := dir * 0.22
		_root_anchors.append(anchor)
		_root_attach_offsets.append(attach_offset)

		var root_pivot := Node3D.new()
		root_pivot.name = "GroundRoot_%d" % i
		root_pivot.position = anchor
		_base_root.add_child(root_pivot)

		# Root shaft lies along +Y of pivot so look_at / basis alignment stretches it cleanly.
		var shaft := _make_cylinder(0.11, 0.085, 1.0, stem_olive if (i % 2 == 0) else root_dark)
		shaft.position.y = 0.5
		root_pivot.add_child(shaft)

		# Knobby root foot planted on the ground.
		var foot := MeshInstance3D.new()
		var foot_sphere := SphereMesh.new()
		foot_sphere.radius = 0.13
		foot_sphere.height = 0.16
		foot_sphere.radial_segments = 8
		foot_sphere.rings = 5
		foot.mesh = foot_sphere
		foot.scale = Vector3(1.35, 0.62, 1.15)
		foot.material_override = root_dark
		root_pivot.add_child(foot)

		_root_pivots.append(root_pivot)

	# Blossom crown root (always faces straight up like a mortar; lifts vertically during slam).
	_crown_root = Node3D.new()
	_crown_root.name = "BlossomCrown"
	_crown_root.position = Vector3(0.0, CROWN_REST_Y, 0.0)
	_base_root.add_child(_crown_root)

	# Calyx cup under the blossom.
	var calyx := _make_cylinder(0.28, 0.52, 0.26, stem_olive)
	calyx.position.y = -0.08
	_crown_root.add_child(calyx)

	# Fleshy raised rim surrounding the dark plum throat.
	var rim := MeshInstance3D.new()
	rim.name = "FleshyRim"
	var rim_torus := TorusMesh.new()
	rim_torus.inner_radius = 0.25
	rim_torus.outer_radius = 0.44
	rim_torus.rings = 18
	rim_torus.ring_segments = 10
	rim.mesh = rim_torus
	rim.scale = Vector3(1.0, 0.72, 1.0)
	rim.position.y = 0.14
	rim.material_override = _rim_mat
	_crown_root.add_child(rim)

	# Dark plum center throat recess.
	var throat_bowl := _make_cylinder(0.24, 0.30, 0.18, _throat_mat)
	throat_bowl.position.y = 0.09
	_crown_root.add_child(throat_bowl)

	# Pulsing central spore cluster inside the throat.
	_throat_pivot = Node3D.new()
	_throat_pivot.name = "SporeThroatPivot"
	_throat_pivot.position = Vector3(0.0, 0.15, 0.0)
	_crown_root.add_child(_throat_pivot)

	_throat_core_mesh = MeshInstance3D.new()
	var core_mesh := SphereMesh.new()
	core_mesh.radius = 0.18
	core_mesh.height = 0.22
	core_mesh.radial_segments = 12
	core_mesh.rings = 7
	_throat_core_mesh.mesh = core_mesh
	_throat_core_mesh.material_override = core_spore_mat
	_throat_pivot.add_child(_throat_core_mesh)

	for s_idx in 5:
		var sa := TAU * float(s_idx) / 5.0
		var pod := MeshInstance3D.new()
		var pod_mesh := SphereMesh.new()
		pod_mesh.radius = 0.065
		pod_mesh.height = 0.11
		pod_mesh.radial_segments = 8
		pod_mesh.rings = 5
		pod.mesh = pod_mesh
		pod.position = Vector3(cos(sa) * 0.14, 0.04, sin(sa) * 0.14)
		pod.material_override = core_spore_mat
		_throat_pivot.add_child(pod)

	# 6 wide overlapping spotted crimson petals (crown diameter ~1.55m).
	_petal_pivots.clear()
	_petal_base_pitches.clear()
	for i in 6:
		var angle := TAU * float(i) / 6.0
		var ring_holder := Node3D.new()
		ring_holder.rotation.y = angle
		ring_holder.position.y = 0.08 + (0.025 if (i % 2 == 0) else -0.015)
		_crown_root.add_child(ring_holder)

		var pivot := Node3D.new()
		pivot.name = "PetalPivot_%d" % i
		pivot.position = Vector3(0.0, 0.0, -0.34)
		ring_holder.add_child(pivot)

		# Wide fleshy crimson petal lobe.
		var petal := MeshInstance3D.new()
		var petal_mesh := SphereMesh.new()
		petal_mesh.radius = 0.34
		petal_mesh.height = 0.68
		petal_mesh.radial_segments = 12
		petal_mesh.rings = 8
		petal.mesh = petal_mesh
		petal.scale = Vector3(1.08, 0.24, 1.15)
		petal.position = Vector3(0.0, 0.02, -0.22)
		petal.material_override = petal_crimson
		pivot.add_child(petal)

		# Pale cream/peach spots across the upper surface of the petal.
		var spot_offsets := [
			[Vector3(0.0, 0.095, -0.18), Vector3(0.11, 0.032, 0.095)],
			[Vector3(-0.15, 0.088, -0.26), Vector3(0.075, 0.028, 0.075)],
			[Vector3(0.14, 0.086, -0.30), Vector3(0.082, 0.028, 0.070)],
			[Vector3(-0.04, 0.074, -0.42), Vector3(0.068, 0.024, 0.062)],
		]
		for spot_spec in spot_offsets:
			var spot := MeshInstance3D.new()
			var spot_mesh := SphereMesh.new()
			spot_mesh.radius = 1.0
			spot_mesh.height = 2.0
			spot_mesh.radial_segments = 8
			spot_mesh.rings = 5
			spot.mesh = spot_mesh
			spot.position = spot_spec[0]
			spot.scale = spot_spec[1]
			spot.material_override = spot_cream
			pivot.add_child(spot)

		var base_pitch := -0.10 if (i % 2 == 0) else -0.16
		pivot.rotation.x = base_pitch
		_petal_pivots.append(pivot)
		_petal_base_pitches.append(base_pitch)

	_update_root_stretches(CROWN_REST_Y)


func _build_slam_telegraph() -> void:
	_slam_ring = MeshInstance3D.new()
	_slam_ring.name = "SlamTelegraphRing"
	_slam_ring.top_level = true
	_slam_ring_mat = StandardMaterial3D.new()
	_slam_ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_slam_ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_slam_ring_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_slam_ring_mat.render_priority = 4
	_slam_ring_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_slam_ring_mat.albedo_color = Color(0.95, 0.28, 0.18, 0.72)
	_slam_ring.material_override = _slam_ring_mat
	_slam_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_slam_ring.visible = false
	add_child(_slam_ring)

	_slam_fill = MeshInstance3D.new()
	_slam_fill.name = "SlamTelegraphFill"
	_slam_fill.top_level = true
	_slam_fill_mat = ShaderMaterial.new()
	_slam_fill_mat.shader = _get_telegraph_fill_shader()
	_slam_fill_mat.render_priority = 3
	_slam_fill_mat.set_shader_parameter("tint_color", Color(0.95, 0.26, 0.16, 0.16))
	_slam_fill_mat.set_shader_parameter("fill_progress", 0.35)
	_slam_fill.material_override = _slam_fill_mat
	_slam_fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_slam_fill.visible = false
	add_child(_slam_fill)
	_slam_telegraph_baked_pos = Vector3.INF


func _refresh_slam_telegraph_geometry() -> void:
	if _slam_ring == null or _slam_fill == null or not is_inside_tree():
		return
	var center := global_position
	if _slam_telegraph_baked_pos.is_finite() and _slam_telegraph_baked_pos.distance_squared_to(center) <= 0.0025:
		return
	var world := get_tree().get_first_node_in_group("world_controller")
	center.y = sample_telegraph_surface_y(world, center.x, center.z, center.y)
	_slam_ring.mesh = build_conforming_ring_mesh(world, center, SLAM_RADIUS, 0.16, 0.11, 40)
	_slam_ring.global_position = center
	_slam_ring.global_rotation = Vector3.ZERO
	_slam_fill.mesh = build_conforming_disc_mesh(world, center, SLAM_RADIUS, 0.07, 40, 4)
	_slam_fill.global_position = center
	_slam_fill.global_rotation = Vector3.ZERO
	_slam_telegraph_baked_pos = global_position


func _make_cylinder(bottom_r: float, top_r: float, height: float, mat: Material) -> MeshInstance3D:
	var inst := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.bottom_radius = bottom_r
	cyl.top_radius = top_r
	cyl.height = height
	cyl.radial_segments = 10
	inst.mesh = cyl
	inst.material_override = mat
	return inst


func _build_hp_bar() -> void:
	var bar := WorldHPBar.attach(self, Vector3(0.0, BODY_HEIGHT + 0.72, 0.0))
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
	_wobble_impulse = 1.0
	for material in _shell_materials:
		material.set_shader_parameter("hit_flash", 1.0)


func _update_hit_flash(delta: float) -> void:
	_wobble_impulse = maxf(0.0, _wobble_impulse - delta * 4.5)
	if _hit_flash <= 0.0:
		return
	_hit_flash = maxf(0.0, _hit_flash - delta)
	var strength := clampf(_hit_flash / HIT_FLASH_DURATION, 0.0, 1.0)
	for material in _shell_materials:
		material.set_shader_parameter("hit_flash", strength)


func _update_frost_visual(delta: float) -> void:
	_frost_visual = ActorStatusVisuals.step_frost(_frost_visual, effects, _shell_materials, delta)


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


func _muzzle_world_pos() -> Vector3:
	if _throat_pivot != null and is_inside_tree():
		return _throat_pivot.global_position + Vector3.UP * 0.14
	return global_position + Vector3.UP * (CROWN_REST_Y + 0.28)


func _attack_speed_multiplier() -> float:
	var speed := 1.0
	var agility := effects.get_strength(StatusEffects.AGILITY)
	if agility > 0.0:
		speed *= lerpf(1.0, 1.35, agility)
	var frost := effects.get_strength(StatusEffects.FROST)
	if frost > 0.0:
		speed *= lerpf(1.0, StatusEffects.FROST_MOBILITY_MULT, frost)
	return maxf(0.25, speed)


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


func _collect_targets_in_slam_radius() -> Array[Node3D]:
	var targets: Array[Node3D] = []
	if not is_inside_tree():
		return targets
	var local_player := get_tree().get_first_node_in_group("player") as Node3D
	if is_instance_valid(local_player):
		var alive := true
		if local_player is PlayerController and local_player.slime_stats != null and local_player.slime_stats.is_dead:
			alive = false
		if alive and not PersistentBase.is_in_safe_zone(get_tree(), local_player.global_position):
			var flat_dist := _flat(local_player.global_position - global_position).length()
			var dy := absf(local_player.global_position.y - global_position.y)
			if flat_dist <= SLAM_RADIUS and dy <= 2.4:
				targets.append(local_player)
	for candidate in get_tree().get_nodes_in_group("network_players"):
		if not is_instance_valid(candidate) or not candidate.visible:
			continue
		if PersistentBase.is_in_safe_zone(get_tree(), candidate.global_position):
			continue
		var flat_dist := _flat(candidate.global_position - global_position).length()
		var dy := absf(candidate.global_position.y - global_position.y)
		if flat_dist <= SLAM_RADIUS and dy <= 2.4:
			targets.append(candidate as Node3D)
	return targets


func _landing_floor(at: Vector3) -> Vector3:
	var result := at
	var world_3d := get_world_3d()
	if world_3d != null:
		var high := maxf(global_position.y, at.y) + 5.0
		var low := minf(global_position.y, at.y) - 6.0
		var query := PhysicsRayQueryParameters3D.create(
			Vector3(at.x, high, at.z),
			Vector3(at.x, low, at.z),
			1 | 2,
			[get_rid()]
		)
		var hit := world_3d.direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			result = hit.position
	var world := get_tree().get_first_node_in_group("world_controller") as WorldController if is_inside_tree() else null
	if world != null and world.get_water_depth_at(result) > 0.0 and result.y < WorldController.WATER_LEVEL:
		result.y = WorldController.WATER_LEVEL
	return result


func _fire_spore_volley() -> void:
	if not is_inside_tree():
		return
	var start := _muzzle_world_pos()
	var center_pos := _player.global_position if is_instance_valid(_player) else (global_position - global_transform.basis.z * 7.5)
	var target_velocity := _get_volley_target_velocity()
	var container := get_parent() if get_parent() != null else get_tree().current_scene
	var shared_hits := {}
	var network := _enemy_network()
	var volley_payload: Array[Dictionary] = []

	var ring_count := maxi(0, VOLLEY_PELLET_COUNT - 1)
	var base_angle := _rng.randf() * TAU
	var sector := TAU / float(maxi(1, ring_count))

	for i in VOLLEY_PELLET_COUNT:
		var raw_target := center_pos
		var flight_time := PELLET_FLIGHT_TIME_MIN
		if i == 0:
			# 1 center shell near the predicted position (jitter <= 0.5m).
			var c_angle := _rng.randf() * TAU
			var c_radius := _rng.randf_range(0.0, PELLET_CENTER_JITTER_MAX)
			raw_target = center_pos + Vector3(cos(c_angle) * c_radius, 0.0, sin(c_angle) * c_radius)
			flight_time = _rng.randf_range(PELLET_FLIGHT_TIME_MIN, PELLET_FLIGHT_TIME_MIN + 0.14)
		else:
			# 6 ring shells scattered organically around the player with navigable safe gaps.
			var k := i - 1
			var angle := base_angle + sector * float(k) + _rng.randf_range(-0.24, 0.24)
			var r_min := PELLET_RING_RADIUS_MIN if (k % 2 == 0) else lerpf(PELLET_RING_RADIUS_MIN, PELLET_RING_RADIUS_MAX, 0.45)
			var r_max := lerpf(PELLET_RING_RADIUS_MIN, PELLET_RING_RADIUS_MAX, 0.58) if (k % 2 == 0) else PELLET_RING_RADIUS_MAX
			var radius := _rng.randf_range(r_min, r_max)
			raw_target = center_pos + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
			var stagger_frac := float(k) / float(maxi(1, ring_count - 1))
			flight_time = clampf(
				lerpf(PELLET_FLIGHT_TIME_MIN + 0.06, PELLET_FLIGHT_TIME_MAX, stagger_frac) + _rng.randf_range(-0.05, 0.05),
				PELLET_FLIGHT_TIME_MIN,
				PELLET_FLIGHT_TIME_MAX
			)

		# Commit each aim point at launch so its ground warning stays accurate.
		raw_target += (target_velocity * flight_time).limit_length(PELLET_MAX_LEAD_DISTANCE)
		# Keep landing points within reasonable range and away from the flower's own stem.
		var flat_from_flower := _flat(raw_target - global_position)
		var dist_from_flower := flat_from_flower.length()
		if dist_from_flower < 1.25:
			var push_dir := flat_from_flower.normalized() if dist_from_flower > 0.001 else Vector3(cos(base_angle + float(i)), 0.0, sin(base_angle + float(i)))
			raw_target = Vector3(global_position.x + push_dir.x * 1.25, raw_target.y, global_position.z + push_dir.z * 1.25)
		elif dist_from_flower > DISENGAGE_RANGE + 2.0:
			var clamped := flat_from_flower.normalized() * (DISENGAGE_RANGE + 2.0)
			raw_target = Vector3(global_position.x + clamped.x, raw_target.y, global_position.z + clamped.z)

		var landing := _landing_floor(raw_target)
		var disp := landing - start
		var vel := Vector3(
			disp.x / flight_time,
			(disp.y + 0.5 * PELLET_MORTAR_GRAVITY * flight_time * flight_time) / flight_time,
			disp.z / flight_time
		)

		var pellet := SporePellet.new()
		container.add_child(pellet)
		pellet.launch(
			self,
			start,
			vel,
			landing,
			flight_time,
			PELLET_SPLASH_RADIUS,
			PELLET_DAMAGE,
			PELLET_ADHESION,
			PELLET_BLIND,
			shared_hits
		)

		volley_payload.append({
			"start": start,
			"velocity": vel,
			"landing": landing,
			"flight_time": flight_time,
			"splash_radius": PELLET_SPLASH_RADIUS,
		})

	if network != null and network.has_method("broadcast_projectile_visual"):
		network.broadcast_projectile_visual("spore_flower_volley", {
			"origin": start,
			"pellets": volley_payload,
		})

	_recoil_timer = VOLLEY_RECOIL_TIME
	_volley_cooldown = VOLLEY_COOLDOWN / _attack_speed_multiplier()
	get_tree().call_group("world_particles", "harvest_chips", start, Color("#f0c69a"), 3)
	get_tree().call_group("world_particles", "dust", start, 0.38)
	if network != null and network.has_method("broadcast_combat_event"):
		network.broadcast_combat_event("spore_flower_fire", global_position, {"id": enemy_network_id()})

func _get_volley_target_velocity() -> Vector3:
	if not is_instance_valid(_player):
		return Vector3.ZERO
	if _player is CharacterBody3D:
		return _flat((_player as CharacterBody3D).get_real_velocity())
	if _player is RemoteSlime:
		return _flat((_player as RemoteSlime).velocity)
	return Vector3.ZERO


func _execute_slam_impact() -> void:
	if not is_inside_tree():
		return
	var targets := _collect_targets_in_slam_radius()
	var network := _enemy_network()
	for target in targets:
		var out_vec := _flat(target.global_position - global_position)
		var out_dir := out_vec.normalized() if out_vec.length_squared() > 0.0001 else Vector3.FORWARD
		var impulse := out_dir * SLAM_KNOCKBACK_HORIZ + Vector3.UP * SLAM_KNOCKBACK_UP
		if target.is_in_group("network_players"):
			if network != null and network.has_method("strike_player"):
				network.strike_player(
					target,
					SLAM_DAMAGE,
					impulse,
					"巨型孢子花震击",
					{StatusEffects.ADHESION: SLAM_ADHESION}
				)
		else:
			var props := {
				InteractionResolver.DAMAGE_STRENGTH: SLAM_DAMAGE / GameConfig.DAMAGE_POINTS_PER_FULL_STRENGTH,
				StatusEffects.ADHESION: SLAM_ADHESION,
			}
			InteractionResolver.resolve(target, props, {"source": "巨型孢子花震击", "direct": true})
			var scaled_impulse := impulse
			if target.has_method("get_mass_scaled_impact_velocity"):
				scaled_impulse = target.get_mass_scaled_impact_velocity(impulse)
			if target.has_method("launch_from_trap"):
				target.launch_from_trap(scaled_impulse)

	_slam_cooldown = SLAM_COOLDOWN / _attack_speed_multiplier()
	play_slam_fx()
	if network != null and network.has_method("broadcast_combat_event"):
		network.broadcast_combat_event("spore_flower_slam", global_position, {"id": enemy_network_id()})


func play_fire_recoil() -> void:
	_recoil_timer = VOLLEY_RECOIL_TIME
	if is_inside_tree():
		var start := _muzzle_world_pos()
		get_tree().call_group("world_particles", "harvest_chips", start, Color("#f0c69a"), 3)
		get_tree().call_group("world_particles", "dust", start, 0.36)


func play_slam_fx() -> void:
	if not is_inside_tree():
		return
	_shake(0.85)
	get_tree().call_group("world_particles", "landing_dust_burst", global_position + Vector3.UP * 0.08, SLAM_RADIUS, 1.45)
	get_tree().call_group("world_particles", "dust", global_position + Vector3.UP * 0.12, 1.35)
	get_tree().call_group("world_particles", "harvest_chips", global_position + Vector3.UP * 0.25, Color("#f0c69a"), 8)
	get_tree().call_group("world_particles", "harvest_chips", global_position + Vector3.UP * 0.20, Color("#c93c50"), 6)


func play_death_fx() -> void:
	if not is_inside_tree():
		return
	get_tree().call_group("world_particles", "harvest_chips", global_position + Vector3.UP * 0.35, Color("#c93c50"), 8)
	get_tree().call_group("world_particles", "harvest_chips", global_position + Vector3.UP * 0.45, Color("#f0c69a"), 6)
	get_tree().call_group("world_particles", "dust", global_position + Vector3.UP * 0.12, 1.35)
	_shake(0.42)


func _enter(next: int) -> void:
	mode = next
	var spd := _attack_speed_multiplier()
	match next:
		Mode.DORMANT:
			_dormant_timer = DORMANT_CHECK_INTERVAL
			_set_telegraph_visible(false)
		Mode.TRACKING:
			_mode_timer = 0.25
			_set_telegraph_visible(false)
		Mode.VOLLEY_WINDUP:
			_mode_timer = VOLLEY_WINDUP_TIME / spd
			_spore_dust_timer = 0.0
			_set_telegraph_visible(false)
		Mode.SLAM_WINDUP:
			# Keep exact slam windup timing readable for melee counterplay (only frost/agility shifts slightly).
			_mode_timer = SLAM_WINDUP_TIME
			_set_telegraph_visible(true)
		Mode.SLAM_DROP:
			_mode_timer = SLAM_DROP_TIME
			_set_telegraph_visible(true)
		Mode.SLAM_RECOVER:
			_mode_timer = SLAM_RECOVER_TIME
			_set_telegraph_visible(false)
		Mode.COOLDOWN:
			_mode_timer = maxf(0.45, minf(_volley_cooldown, _slam_cooldown if _slam_cooldown > 0.0 else 0.45))
			_set_telegraph_visible(false)
		Mode.STONE:
			velocity = Vector3.ZERO
			_set_telegraph_visible(false)
			_update_hp_bar_visual()


func _set_telegraph_visible(on: bool) -> void:
	if on:
		_refresh_slam_telegraph_geometry()
	if _slam_ring != null:
		_slam_ring.visible = on
	if _slam_fill != null:
		_slam_fill.visible = on


func _update_root_stretches(crown_y: float) -> void:
	var stem_attach_y := maxf(0.18, crown_y * 0.58)
	for i in _root_pivots.size():
		var pivot := _root_pivots[i]
		var anchor := _root_anchors[i]
		var attach_pt := _root_attach_offsets[i] + Vector3(0.0, stem_attach_y, 0.0)
		var span := attach_pt - anchor
		var dist := maxf(0.15, span.length())
		var dir := span / dist
		var ref_x := Vector3.RIGHT if absf(dir.dot(Vector3.RIGHT)) < 0.9 else Vector3.FORWARD
		var side := dir.cross(ref_x).normalized()
		var forward := side.cross(dir).normalized()
		var thickness := clampf(1.0 / sqrt(maxf(0.65, dist / 0.82)), 0.72, 1.18)
		pivot.transform.basis = Basis(
			side * thickness,
			dir * dist,
			forward * thickness
		)


func _animate_flower(delta: float) -> void:
	if _base_root == null or _crown_root == null or _stem_mesh == null or _throat_pivot == null:
		return
	_idle_phase += delta
	_recoil_timer = maxf(0.0, _recoil_timer - delta)

	var target_crown_y := CROWN_REST_Y
	var target_crown_scale := Vector3.ONE
	var target_petal_spread := 0.0
	var target_throat_scale := Vector3.ONE
	var jitter := Vector3.ZERO
	var throat_glow := 0.22

	var sway_x := sin(_idle_phase * 1.35) * 0.022
	var sway_z := cos(_idle_phase * 1.05) * 0.020
	var hit_wobble := sin(_idle_phase * 32.0) * 0.13 * _wobble_impulse

	match mode:
		Mode.DORMANT:
			var breath := sin(_idle_phase * 1.6) * 0.035
			target_crown_y = CROWN_REST_Y + breath
			target_petal_spread = 0.14
			target_throat_scale = Vector3.ONE * (0.94 + breath)
			throat_glow = 0.18

		Mode.TRACKING, Mode.COOLDOWN:
			var pulse := sin(_idle_phase * 2.8) * 0.045
			target_crown_y = CROWN_REST_Y + 0.04 + pulse
			target_petal_spread = -0.04
			target_throat_scale = Vector3(1.0 + pulse, 1.0 - pulse * 0.5, 1.0 + pulse)
			throat_glow = 0.35
			if _recoil_timer > 0.0:
				var r_t := _recoil_timer / VOLLEY_RECOIL_TIME
				# Skyward mortar blast recoil: press crown down and puff petals/throat outward.
				target_crown_y -= 0.14 * r_t
				target_petal_spread = lerpf(-0.04, -0.34, r_t)
				target_crown_scale = Vector3(1.0 + 0.14 * r_t, 1.0 - 0.18 * r_t, 1.0 + 0.14 * r_t)
				target_throat_scale = Vector3(1.0 + 0.22 * r_t, 1.0 - 0.24 * r_t, 1.0 + 0.22 * r_t)

		Mode.VOLLEY_WINDUP:
			var total := maxf(0.1, VOLLEY_WINDUP_TIME / _attack_speed_multiplier())
			var progress := 1.0 - clampf(_mode_timer / total, 0.0, 1.0)
			# Stay facing straight up while contracting the throat and cupping petals skyward.
			target_crown_y = CROWN_REST_Y + lerpf(0.04, 0.14, progress)
			var squeeze := sin(_idle_phase * lerpf(12.0, 26.0, progress)) * 0.06
			target_throat_scale = Vector3(
				lerpf(1.0, 1.38, progress) + squeeze,
				lerpf(1.0, 0.72, progress) - squeeze * 0.5,
				lerpf(1.0, 1.38, progress) + squeeze
			)
			target_petal_spread = lerpf(0.02, 0.26, progress)
			throat_glow = lerpf(0.45, 1.65, progress)
			var j_amp := lerpf(0.008, 0.028, progress)
			jitter = Vector3(
				_rng.randf_range(-j_amp, j_amp),
				_rng.randf_range(-j_amp * 0.5, j_amp * 0.5),
				_rng.randf_range(-j_amp, j_amp)
			)
			_spore_dust_timer -= delta
			if _spore_dust_timer <= 0.0 and is_inside_tree():
				_spore_dust_timer = 0.22
				get_tree().call_group("world_particles", "dust", _muzzle_world_pos(), 0.18)

		Mode.SLAM_WINDUP:
			var elapsed := clampf(SLAM_WINDUP_TIME - _mode_timer, 0.0, SLAM_WINDUP_TIME)
			if elapsed <= SLAM_LIFT_DURATION:
				var lift_t := clampf(elapsed / SLAM_LIFT_DURATION, 0.0, 1.0)
				var eased := 1.0 - pow(1.0 - lift_t, 2.2)
				target_crown_y = CROWN_REST_Y + SLAM_LIFT_HEIGHT * eased
				target_petal_spread = lerpf(-0.04, 0.52, eased)
				target_crown_scale = Vector3(lerpf(1.0, 0.86, eased), lerpf(1.0, 1.24, eased), lerpf(1.0, 0.86, eased))
				_update_slam_telegraph_visual(lerpf(0.35, 1.0, eased), lerpf(0.35, 0.78, eased), false)
			else:
				var shudder_t := clampf((elapsed - SLAM_LIFT_DURATION) / maxf(0.01, SLAM_WINDUP_TIME - SLAM_LIFT_DURATION), 0.0, 1.0)
				target_crown_y = CROWN_REST_Y + SLAM_LIFT_HEIGHT + sin(_idle_phase * 42.0) * 0.04
				target_petal_spread = 0.55 + sin(_idle_phase * 38.0) * 0.06
				target_crown_scale = Vector3(0.86, 1.26, 0.86)
				var amp := lerpf(0.025, 0.065, shudder_t)
				jitter = Vector3(
					_rng.randf_range(-amp, amp),
					_rng.randf_range(-amp * 0.5, amp * 0.5),
					_rng.randf_range(-amp, amp)
				)
				var pulse_alpha := 0.70 + sin(_idle_phase * 28.0) * 0.22
				_update_slam_telegraph_visual(1.0, pulse_alpha, true)
			throat_glow = 1.45

		Mode.SLAM_DROP:
			var drop_t := 1.0 - clampf(_mode_timer / SLAM_DROP_TIME, 0.0, 1.0)
			var drop_ease := drop_t * drop_t
			target_crown_y = lerpf(CROWN_REST_Y + SLAM_LIFT_HEIGHT, CROWN_REST_Y - 0.16, drop_ease)
			target_petal_spread = lerpf(0.52, -0.32, drop_ease)
			target_crown_scale = Vector3(lerpf(0.86, 1.24, drop_ease), lerpf(1.26, 0.62, drop_ease), lerpf(0.86, 1.24, drop_ease))
			throat_glow = 1.9
			_update_slam_telegraph_visual(1.02, 0.95, true)

		Mode.SLAM_RECOVER:
			var rec_t := 1.0 - clampf(_mode_timer / SLAM_RECOVER_TIME, 0.0, 1.0)
			var ease_out := 1.0 - pow(1.0 - rec_t, 2.0)
			target_crown_y = lerpf(CROWN_REST_Y - 0.16, CROWN_REST_Y, ease_out)
			target_petal_spread = lerpf(-0.32, -0.02, ease_out)
			target_crown_scale = Vector3(lerpf(1.22, 1.0, ease_out), lerpf(0.64, 1.0, ease_out), lerpf(1.22, 1.0, ease_out))
			throat_glow = lerpf(0.6, 0.25, ease_out)

		Mode.STONE:
			target_crown_y = CROWN_REST_Y
			target_petal_spread = 0.10
			throat_glow = 0.0

	var lerp_rate := 24.0 if mode in [Mode.SLAM_WINDUP, Mode.SLAM_DROP] else 11.0
	var cur_y := lerpf(_crown_root.position.y, target_crown_y, minf(1.0, delta * lerp_rate))
	_crown_root.position = Vector3(jitter.x, cur_y + jitter.y, jitter.z)
	_crown_root.rotation.x = lerpf(_crown_root.rotation.x, sway_x + hit_wobble, minf(1.0, delta * 12.0))
	_crown_root.rotation.z = lerpf(_crown_root.rotation.z, sway_z + hit_wobble * 0.6, minf(1.0, delta * 12.0))
	_crown_root.scale = _crown_root.scale.lerp(target_crown_scale, minf(1.0, delta * 14.0))

	_throat_pivot.scale = _throat_pivot.scale.lerp(target_throat_scale, minf(1.0, delta * 14.0))
	if _throat_mat != null:
		_throat_mat.set_shader_parameter("emission_strength", throat_glow)

	# Stretch & thin/bulge the gnarled central stem to match the crown height.
	var stem_h := maxf(0.18, cur_y)
	var stem_thick := clampf(sqrt(CROWN_REST_Y / stem_h), 0.66, 1.32)
	_stem_mesh.position.y = stem_h * 0.5
	_stem_mesh.scale = Vector3(stem_thick, stem_h, stem_thick)
	_update_root_stretches(cur_y)

	for i in _petal_pivots.size():
		var target_pitch := _petal_base_pitches[i] + target_petal_spread
		_petal_pivots[i].rotation.x = lerpf(_petal_pivots[i].rotation.x, target_pitch, minf(1.0, delta * 14.0))


func _update_slam_telegraph_visual(scale_mult: float, alpha: float, apex_shudder: bool) -> void:
	if _slam_ring == null or _slam_fill == null:
		return
	var progress := clampf(scale_mult, 0.1, 1.0)
	if _slam_ring_mat != null:
		var col := Color(1.0, 0.30, 0.16, clampf(alpha, 0.0, 0.95)) if apex_shudder else Color(0.92, 0.34, 0.18, clampf(alpha, 0.0, 0.85))
		_slam_ring_mat.albedo_color = col
	if _slam_fill_mat != null:
		var fill_a := clampf(alpha * (0.28 if apex_shudder else 0.18), 0.0, 0.34)
		_slam_fill_mat.set_shader_parameter("tint_color", Color(0.95, 0.24, 0.14, fill_a))
		_slam_fill_mat.set_shader_parameter("fill_progress", progress)


func _update_wetness(delta: float) -> void:
	if _wet_world == null and is_inside_tree():
		_wet_world = get_tree().get_first_node_in_group("world_controller")
	var depth := 0.0
	if is_instance_valid(_wet_world):
		depth = _wet_world.get_water_depth_at(global_position)
	effects.set_wet_contact(depth > 0.0)
	if depth > 0.0:
		effects.stack(StatusEffects.WET, delta / 1.5)
	var wet := effects.get_strength(StatusEffects.WET)
	if depth > 0.0 or wet <= 0.0:
		_wet_drip_credit = 0.0
		return
	_wet_drip_credit += wet * 4.0 * delta
	while _wet_drip_credit >= 1.0:
		_wet_drip_credit -= 1.0
		get_tree().call_group("world_particles", "wet_drip_from", self)


func wet_drip_origin(direction: Vector3, clearance: float) -> Vector3:
	var crown_y := _crown_root.position.y if _crown_root != null else CROWN_REST_Y
	return global_position + Vector3(0.0, crown_y + 0.15, 0.0) + direction.normalized() * (BODY_RADIUS + clearance)


func blocks_wet_drip(point: Vector3, clearance: float) -> bool:
	var center := global_position + Vector3(0.0, BODY_HEIGHT * 0.5, 0.0)
	return center.distance_to(point) <= BODY_RADIUS + clearance


func _physics_process(delta: float) -> void:
	_update_hit_flash(delta)
	_update_frost_visual(delta)
	var network := _enemy_network()
	if network != null and network.is_replica():
		if _replica_position.is_finite():
			global_position = global_position.lerp(_replica_position, 1.0 - exp(-15.0 * delta))
			rotation.y = lerp_angle(rotation.y, _replica_rotation, 1.0 - exp(-15.0 * delta))
		if mode != Mode.STONE:
			var r_rate := maxf(0.05, 1.0 - decay)
			_mode_timer = maxf(0.0, _mode_timer - delta * r_rate)
			_update_wetness(delta)
		_animate_flower(delta)
		return

	_replica_position = Vector3.INF
	if _base_root == null or mode == Mode.STONE:
		return

	_update_wetness(delta)
	if hp > 0.0 and is_inside_tree():
		var grav_strength := effects.get_strength("gravity")
		if grav_strength > 0.01:
			ALCHEMICAL_FORCES.pull_nearby(get_tree(), global_position + Vector3.UP * 0.6, 5.2, 0.9 * grav_strength, delta, self, true)
	if effects.is_paralyzed():
		_animate_flower(delta * 0.15)
		return

	_step_attack_cycle(delta, maxf(0.05, 1.0 - decay))
	_animate_flower(delta)


func _step_attack_cycle(delta: float, rate: float) -> void:
	var spd := _attack_speed_multiplier()
	_volley_cooldown = maxf(0.0, _volley_cooldown - delta * rate * spd)
	_slam_cooldown = maxf(0.0, _slam_cooldown - delta * rate * spd)

	var sight_mult := effects.get_sight_range_multiplier()
	var eff_aggro := AGGRO_RANGE * sight_mult
	var eff_disengage := DISENGAGE_RANGE * sight_mult

	match mode:
		Mode.DORMANT:
			_dormant_timer -= delta
			if _dormant_timer <= 0.0:
				_dormant_timer = DORMANT_CHECK_INTERVAL
				_player = _find_nearest_player()
				if is_instance_valid(_player) and _flat(_player.global_position - global_position).length() <= eff_aggro:
					_enter(Mode.TRACKING)

		Mode.TRACKING:
			_player = _find_nearest_player()
			if not is_instance_valid(_player) or _flat(_player.global_position - global_position).length() > eff_disengage:
				_enter(Mode.DORMANT)
			else:
				var toward := _flat(_player.global_position - global_position)
				var dist := toward.length()
				if dist > 0.001:
					rotation.y = lerp_angle(rotation.y, _yaw_from_dir(toward / dist), minf(1.0, delta * 6.5))
				_mode_timer -= delta * rate
				if _mode_timer <= 0.0:
					if dist <= SLAM_TRIGGER_RADIUS and _slam_cooldown <= 0.0:
						_enter(Mode.SLAM_WINDUP)
					elif dist > VOLLEY_MIN_RANGE and dist <= minf(VOLLEY_MAX_RANGE, eff_aggro) and _volley_cooldown <= 0.0:
						_enter(Mode.VOLLEY_WINDUP)
					elif dist <= SLAM_TRIGGER_RADIUS and _volley_cooldown <= 0.0 and _slam_cooldown > 0.8:
						_enter(Mode.VOLLEY_WINDUP)

		Mode.VOLLEY_WINDUP:
			_player = _find_nearest_player()
			if not is_instance_valid(_player) or _flat(_player.global_position - global_position).length() > eff_disengage:
				_enter(Mode.DORMANT)
			else:
				var toward := _flat(_player.global_position - global_position)
				if toward.length_squared() > 0.0001:
					rotation.y = lerp_angle(rotation.y, _yaw_from_dir(toward.normalized()), minf(1.0, delta * 8.5))
				_mode_timer -= delta * rate
				if _mode_timer <= 0.0:
					_fire_spore_volley()
					_enter(Mode.COOLDOWN)

		Mode.SLAM_WINDUP:
			_mode_timer -= delta * rate
			if _mode_timer <= 0.0:
				_enter(Mode.SLAM_DROP)

		Mode.SLAM_DROP:
			_mode_timer -= delta
			if _mode_timer <= 0.0:
				_execute_slam_impact()
				_enter(Mode.SLAM_RECOVER)

		Mode.SLAM_RECOVER:
			_mode_timer -= delta * rate
			if _mode_timer <= 0.0:
				_enter(Mode.TRACKING)

		Mode.COOLDOWN:
			_player = _find_nearest_player()
			if not is_instance_valid(_player) or _flat(_player.global_position - global_position).length() > eff_disengage:
				_enter(Mode.DORMANT)
			else:
				var toward := _flat(_player.global_position - global_position)
				var dist := toward.length()
				if dist > 0.001:
					rotation.y = lerp_angle(rotation.y, _yaw_from_dir(toward / dist), minf(1.0, delta * 4.5))
				# Allow immediate close-range slam if player rushes in while slam is off cooldown.
				if dist <= SLAM_TRIGGER_RADIUS and _slam_cooldown <= 0.0:
					_enter(Mode.SLAM_WINDUP)
				else:
					_mode_timer -= delta * rate
					if _mode_timer <= 0.0:
						_enter(Mode.TRACKING)


func _hit_by_loose_item(body: Node3D) -> void:
	var network := _enemy_network()
	if not (body is PhysicalItem) or mode == Mode.STONE or hp <= 0.0 or body.is_claimed or (network != null and network.is_replica()):
		return
	var center := global_position + Vector3.UP * (BODY_HEIGHT * 0.5)
	var towards := (center - body.global_position).normalized()
	var closing: float = body.linear_velocity.dot(towards)
	if closing < 2.4:
		return
	var force: float = body.get_total_mass() * closing
	if force >= 0.6:
		InteractionResolver.apply_damage_points(self, clampf(force * 8.0, 3.0, 30.0), {"source": "投掷物"})


func launch_from_explosion(_impulse: Vector3) -> void:
	# Deeply rooted flora does not fly away; it shudders visually.
	_wobble_impulse = 1.0


func launch_from_trap(launch: Vector3) -> void:
	launch_from_explosion(launch)


func _shake(strength: float) -> void:
	if is_inside_tree():
		get_tree().call_group("impact_camera", "shake_impact_at", global_position, strength)


func take_damage(amount: float, context: Dictionary = {}) -> Dictionary:
	var res: Variant = InteractionResolver.apply_damage_points(self, amount, context)
	return res if res is Dictionary else {}


func apply_status_effect(effect_id: String, strength: float, context: Dictionary = {}) -> Dictionary:
	var res: Variant = InteractionResolver.resolve(self, {effect_id: strength}, context)
	return res if res is Dictionary else {}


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
			if channel == StatusEffects.BURNING:
				continue
			if float(accepted.get(channel, 0.0)) > 0.0:
				if bool(context.get("direct", true)):
					_trigger_hit_flash()
					_shake(0.24)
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
		if channel == StatusEffects.BURNING or not accepted.has(channel):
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
	if is_inside_tree():
		_spawn_hit_drops(loss)
	if hp <= 0.0:
		if direct_hit:
			_shake(0.42)
		if network != null:
			network.mark_dead(self)
		_selectable(false)
		_set_telegraph_visible(false)
		set_physics_process(false)
		if is_inside_tree():
			play_death_fx()
			_spawn_death_drops()
		queue_free()
	else:
		if direct_hit:
			_trigger_hit_flash()
			_shake(clampf(0.20 + loss * 0.005, 0.20, 0.34))
		if mode == Mode.DORMANT:
			_player = _find_nearest_player()
			_enter(Mode.TRACKING)

	result["damaged"] = true
	result["tool_wear"] = 2.0
	return result


# Returns how many sacs a hit of `loss` damage shakes loose and advances the
# capped damage tally. Expected value is exactly loss / MAX_HP * HIT_SAC_BUDGET.
func roll_hit_sac_count(loss: float) -> int:
	var counted := clampf(loss, 0.0, maxf(0.0, MAX_HP - _hit_loot_damage))
	_hit_loot_damage += counted
	var expected := counted / MAX_HP * HIT_SAC_BUDGET
	var count := floori(expected)
	if _rng.randf() < expected - float(count):
		count += 1
	return count


func _spawn_hit_drops(loss: float) -> void:
	var count := roll_hit_sac_count(loss)
	if count <= 0:
		return
	get_tree().call_group("world_loot_spawners", "spawn_burst_loot", "mat_spore_sac", count, global_position + Vector3.UP * 0.35)
	get_tree().call_group("world_particles", "harvest_chips", global_position + Vector3.UP * 0.6, Color("#c9d86a"), 3)


func _spawn_death_drops() -> void:
	RecipeUnlockManager.claim_first_win("giant_spore_flower")
	var sac_count := _rng.randi_range(DEATH_SAC_MIN, DEATH_SAC_MAX)
	get_tree().call_group("world_loot_spawners", "spawn_burst_loot", "mat_spore_sac", sac_count, global_position)
	if _rng.randf() < WAND_MODULE_DROP_CHANCE:
		var wand_mod := TreasureChestScript.roll_enemy_wand_module(1, _rng)
		if wand_mod != null:
			var spawner := get_tree().get_first_node_in_group("world_loot_spawners")
			if spawner != null and spawner.has_method("spawn_physical_item"):
				var angle := _rng.randf() * TAU
				var dir := Vector3(cos(angle), 0.0, sin(angle))
				var drop: PhysicalItem = spawner.spawn_physical_item(wand_mod, global_position + Vector3.UP * 0.45, dir)
				if drop != null:
					drop.linear_velocity = dir * 1.8 + Vector3.UP * 3.5


func _tick_damage(dt: float) -> float:
	return effects.tick(dt)


func tick_status_effects(dt: float) -> void:
	_flame_interval = maxf(0.0, _flame_interval - dt)
	var burning := effects.get_strength(StatusEffects.BURNING)
	if _flame_interval <= 0.0 and burning > 0.0 and hp > 0.0 and is_inside_tree():
		get_tree().call_group("world_particles", "actor_flames", global_position + Vector3.UP * 0.75, 0.68, burning)
		_flame_interval = 0.075
	var network := _enemy_network()
	if network == null or not network.is_replica():
		if hp > 0.0 and mode != Mode.STONE:
			var healed := effects.advance_recovery(dt) * MAX_HP
			if healed > 0.0 and hp < MAX_HP:
				hp = minf(MAX_HP, hp + healed)
				_update_hp_bar_visual()
		var status_dmg := _tick_damage(dt)
		if burning > 0.0 and status_dmg > 0.0:
			status_dmg *= float(DAMAGE_RESPONSES.get("burning", 1.35))
		InteractionResolver.apply_damage_points(self, status_dmg, {"source": "燃烧", "direct": false})


func get_hover_info(detailed: bool) -> Dictionary:
	var body := "肉质巨型孢子花"
	if detailed:
		body = "扎根林地的巨型肉质畸变花株，远距离会朝天喷吐高抛致盲黏附孢子迫击弹幕，近身则会骤然抬升花冠猛砸地面。\n花株 %.0f / %.0f" % [hp, MAX_HP]
		var status := effects.describe()
		if not status.is_empty():
			body += "\n" + status
	return {"title": "巨型孢子花", "body": body, "accent": Color("#e06a6e")}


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


func enemy_network_state() -> Array:
	return [global_position, rotation.y, mode, hp, decay, effects.snapshot_strengths()]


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
	effects.load_strengths(state[5])
