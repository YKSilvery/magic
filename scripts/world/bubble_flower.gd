class_name BubbleFlower
extends CharacterBody3D

const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
const ActorStatusVisuals := preload("res://scripts/visual/actor_status_visuals.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")
const Combustion := preload("res://scripts/interaction/combustion.gd")
const WorldHPBar := preload("res://scripts/visual/world_hp_bar.gd")
const EcoFaction := preload("res://scripts/core/eco_faction.gd")

enum Mode { DORMANT, TRACKING, WINDUP, COOLDOWN, STONE }

const MAX_HP := 95.0
const PERCEPTION_RANGE := 11.5
const DISENGAGE_RANGE := 14.0
const WINDUP_TIME := 0.85
const RECOIL_TIME := 0.28
const COOLDOWN_MIN := 2.4
const COOLDOWN_MAX := 2.8
const DORMANT_CHECK_INTERVAL := 0.25
const HIT_FLASH_DURATION := 0.14

const BOMB_DAMAGE := 9.0
const BOMB_SPLASH_RADIUS := 1.15
const BOMB_SAMPLE := {"bubble_water": 1.0}
const BOMB_FALLBACK_TINT := Color("#66e5ff")
const BOMB_MIN_FLIGHT_TIME := 1.08
const BOMB_MAX_FLIGHT_TIME := 1.78

const BODY_RADIUS := 0.46
const BODY_HEIGHT := 1.28
const HEAD_HEIGHT := 1.02

const DAMAGE_RESPONSES := {
	"impact": 1.0,
	"pick": 0.9,
	"cut": 1.25,
	InteractionResolver.DAMAGE_STRENGTH: 1.0,
}

var effects := StatusEffects.new()
var mode := Mode.DORMANT
var hp := MAX_HP
var decay := 0.0

var _home_local := Vector3.ZERO
var _player: Node3D = null
var _dormant_timer := 0.0
var _mode_timer := 0.0
var _recoil_timer := 0.0
var _idle_phase := 0.0
var _hit_flash := 0.0
var _frost_visual := 0.0
var _wobble_impulse := 0.0
var _last_target_pos := Vector3.INF
var _sampled_target_vel := Vector3.ZERO
var _wet_drip_credit := 0.0
var _wet_world: Node = null
var _flame_interval := 0.0

var _stem_root: Node3D = null
var _head_root: Node3D = null
var _sac_pivot: Node3D = null
var _sac_mesh: MeshInstance3D = null
var _sac_core_mesh: MeshInstance3D = null
var _petal_pivots: Array[Node3D] = []
var _petal_base_pitches: Array[float] = []
var _sac_mat: ShaderMaterial = null
var _sac_core_mat: ShaderMaterial = null
var _shell_materials: Array[ShaderMaterial] = []
var _hp_bar_mesh: MeshInstance3D = null
var _hp_bar_mat: ShaderMaterial = null

var _rng := RandomNumberGenerator.new()
var _network_spawn := ""
var _replica_position := Vector3.INF
var _replica_rotation := 0.0


class BubbleBomb extends "res://scripts/world/enemy_projectile.gd":
	const STEP := 1.0 / 30.0
	const MAX_FLIGHT_TIME := 3.5
	const HIT_MASK := 1 | 2 | 4 | 128
	const SOLID_MASK := 1 | 2 | 128
	const PLAYER_MASK := 4
	const DRIP_INTERVAL := 0.12
	const ORB_RADIUS := 0.22
	const WATER_FUSE_TIME := 1.15
	const WATER_ENTRY_HORIZ_KEEP := 0.55
	const WATER_ENTRY_VERT_KEEP := 0.62
	const WATER_BUOYANCY_ACCEL := 26.0
	const WATER_VERT_DRAG := 2.4
	const WATER_HORIZ_DRAG := 1.85
	const WATER_PLAYER_TOUCH_RADIUS := 0.74

	var _start := Vector3.ZERO
	var _velocity := Vector3.ZERO
	var _landing := Vector3.ZERO
	var _flight_time := 1.0
	var _splash_radius := BOMB_SPLASH_RADIUS
	var _damage := BOMB_DAMAGE
	var _sample: Dictionary = {}
	var _time := 0.0
	var _drip_accum := 0.0
	var _world: WorldController = null
	var _orb_root: Node3D = null
	var _telegraph_ring: MeshInstance3D = null
	var _telegraph_mat: StandardMaterial3D = null
	var _telegraph_fill: MeshInstance3D = null
	var _telegraph_fill_mat: StandardMaterial3D = null
	var _in_water := false
	var _water_time := 0.0
	var _water_fuse := WATER_FUSE_TIME
	var _cur_vel := Vector3.ZERO
	var _was_submerged := false

	func launch_visual(
		start: Vector3,
		velocity: Vector3,
		landing: Vector3,
		flight_time: float,
		splash_radius: float = BOMB_SPLASH_RADIUS
	) -> void:
		launch(null, start, velocity, landing, flight_time, splash_radius, 0.0, {}, true)

	func launch(
		caster: CollisionObject3D,
		start: Vector3,
		velocity: Vector3,
		landing: Vector3,
		flight_time: float,
		splash_radius: float = BOMB_SPLASH_RADIUS,
		damage: float = BOMB_DAMAGE,
		sample: Dictionary = BOMB_SAMPLE,
		visual_only := false
	) -> void:
		setup_shot(caster, visual_only)
		_start = start
		_velocity = velocity
		_landing = landing
		_flight_time = maxf(0.15, flight_time)
		_splash_radius = maxf(0.25, splash_radius)
		_damage = maxf(0.0, damage)
		_sample = sample.duplicate()
		global_position = start
		if is_inside_tree():
			_world = get_tree().get_first_node_in_group("world_controller") as WorldController
		_build_visuals()
		_build_telegraph()

	static func point_at(start: Vector3, velocity: Vector3, time: float) -> Vector3:
		return start + velocity * time + Vector3.DOWN * (0.5 * GameConfig.GRAVITY * time * time)

	func _build_visuals() -> void:
		_orb_root = Node3D.new()
		_orb_root.name = "BubbleOrb"
		add_child(_orb_root)

		var outer := MeshInstance3D.new()
		var outer_sphere := SphereMesh.new()
		outer_sphere.radius = 0.22
		outer_sphere.height = 0.44
		outer_sphere.radial_segments = 12
		outer_sphere.rings = 8
		outer.mesh = outer_sphere
		outer.material_override = ItemMeshBuilder.make_toon_alpha_material(
			Color(0.42, 0.92, 1.0, 0.72),
			Color("#5ef0ff"),
			0.75,
			0.65,
			0.5
		)
		outer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_orb_root.add_child(outer)

		var inner := MeshInstance3D.new()
		var inner_sphere := SphereMesh.new()
		inner_sphere.radius = 0.11
		inner_sphere.height = 0.22
		inner_sphere.radial_segments = 10
		inner_sphere.rings = 6
		inner.mesh = inner_sphere
		inner.material_override = ItemMeshBuilder.make_toon_material(
			Color("#c4fdff"),
			Color("#7cf6ff"),
			1.25,
			0.15,
			0.15
		)
		inner.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_orb_root.add_child(inner)

	func _build_telegraph() -> void:
		if not _landing.is_finite():
			return
		if _world != null and _world.get_water_depth_at(_landing) > 0.0 and _landing.y < WorldController.WATER_LEVEL:
			_landing.y = WorldController.WATER_LEVEL
		_telegraph_ring = MeshInstance3D.new()
		_telegraph_ring.name = "LandingTelegraph"
		_telegraph_ring.top_level = true
		var torus := TorusMesh.new()
		torus.inner_radius = maxf(0.05, _splash_radius - 0.08)
		torus.outer_radius = _splash_radius
		torus.rings = 24
		torus.ring_segments = 8
		_telegraph_ring.mesh = torus
		_telegraph_mat = StandardMaterial3D.new()
		_telegraph_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_telegraph_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_telegraph_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_telegraph_mat.render_priority = 4
		_telegraph_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_telegraph_mat.albedo_color = Color(0.35, 0.94, 1.0, 0.65)
		_telegraph_ring.material_override = _telegraph_mat
		_telegraph_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_telegraph_ring)
		_telegraph_ring.global_position = _landing + Vector3.UP * 0.05
		_telegraph_ring.scale = Vector3(1.0, 0.18, 1.0)

		_telegraph_fill = MeshInstance3D.new()
		_telegraph_fill.name = "LandingTelegraphFill"
		_telegraph_fill.top_level = true
		var disc := CylinderMesh.new()
		disc.top_radius = _splash_radius
		disc.bottom_radius = _splash_radius
		disc.height = 0.02
		disc.radial_segments = 24
		_telegraph_fill.mesh = disc
		_telegraph_fill_mat = StandardMaterial3D.new()
		_telegraph_fill_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_telegraph_fill_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_telegraph_fill_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_telegraph_fill_mat.render_priority = 3
		_telegraph_fill_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_telegraph_fill_mat.albedo_color = Color(0.35, 0.94, 1.0, 0.14)
		_telegraph_fill.material_override = _telegraph_fill_mat
		_telegraph_fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_telegraph_fill)
		_telegraph_fill.global_position = _landing + Vector3.UP * 0.03
		_telegraph_fill.scale = Vector3(0.15, 1.0, 0.15)

	func _physics_process(delta: float) -> void:
		var world_3d := get_world_3d()
		var space := world_3d.direct_space_state if world_3d != null else null
		if _in_water:
			if _step_water(space, delta):
				return
		else:
			var end_time := minf(_time + delta, MAX_FLIGHT_TIME)
			while _time < end_time:
				var prev_time := _time
				_time = minf(_time + STEP, end_time)
				var next := point_at(_start, _velocity, _time)
				if space != null:
					var hit := _contact(space, global_position, next)
					if not hit.is_empty():
						if bool(hit.get("water_entry", false)):
							var entry_t := lerpf(prev_time, _time, clampf(float(hit.get("t", 1.0)), 0.0, 1.0))
							var impact_vel := _velocity + Vector3.DOWN * (GameConfig.GRAVITY * entry_t)
							_enter_water(hit.position, impact_vel)
							var rem := maxf(0.0, end_time - entry_t)
							if rem > 0.0001 and _step_water(space, rem):
								return
							break
						_impact(hit.position)
						return
				elif _world != null and global_position.y > WorldController.WATER_LEVEL and next.y <= WorldController.WATER_LEVEL:
					var frac := (global_position.y - WorldController.WATER_LEVEL) / maxf(0.0001, global_position.y - next.y)
					var surface := global_position.lerp(next, frac)
					if _world.get_water_depth_at(surface) > 0.0:
						var entry_t := lerpf(prev_time, _time, clampf(frac, 0.0, 1.0))
						var impact_vel := _velocity + Vector3.DOWN * (GameConfig.GRAVITY * entry_t)
						_enter_water(surface, impact_vel)
						var rem := maxf(0.0, end_time - entry_t)
						if rem > 0.0001 and _step_water(space, rem):
							return
						break
				global_position = next

		_drip_accum += delta
		if _drip_accum >= DRIP_INTERVAL and is_inside_tree():
			_drip_accum = 0.0
			if not _in_water or global_position.y >= WorldController.WATER_LEVEL - 0.05:
				get_tree().call_group("world_particles", "wet_drip", global_position, 0.08)

		if _orb_root != null:
			var wobble_speed := 22.0 if _in_water else 16.0
			var wobble_amp := 0.16 if _in_water else 0.12
			var wobble := sin((_time + _water_time) * wobble_speed) * wobble_amp
			_orb_root.scale = Vector3(1.0 + wobble, 1.0 - wobble * 0.8, 1.0 + wobble)

		_update_telegraph_visual()

		if not _in_water and _time >= MAX_FLIGHT_TIME:
			_impact(global_position)

	func _enter_water(surface: Vector3, impact_vel: Vector3) -> void:
		_in_water = true
		_water_time = 0.0
		_was_submerged = true
		global_position = surface
		_cur_vel = Vector3(
			impact_vel.x * WATER_ENTRY_HORIZ_KEEP,
			clampf(impact_vel.y * WATER_ENTRY_VERT_KEEP, -5.2, -1.8),
			impact_vel.z * WATER_ENTRY_HORIZ_KEEP
		)
		if is_inside_tree():
			get_tree().call_group("world_particles", "wet_splash", surface, 0.55, 0.45)
			var splash_strength := clampf(0.65 + absf(impact_vel.y) * 0.08, 0.65, 1.15)
			get_tree().call_group("pond_wake", "add_splash", Vector3(surface.x, WorldController.WATER_LEVEL, surface.z), splash_strength, 0.55)

	func _step_water(space: PhysicsDirectSpaceState3D, delta: float) -> bool:
		var remaining := maxf(0.0, delta)
		while remaining > 0.00001:
			var dt := minf(STEP, remaining)
			remaining -= dt
			_water_time += dt

			var depth := _world.get_water_depth_at(global_position) if _world != null else 1.5
			var in_pool := depth > 0.0
			var bottom_y := global_position.y - ORB_RADIUS
			var sub := clampf((WorldController.WATER_LEVEL - bottom_y) / (ORB_RADIUS * 2.0), 0.0, 1.0) if in_pool else 0.0

			# Gravity + upward buoyancy when submerged
			_cur_vel.y += (-GameConfig.GRAVITY + sub * WATER_BUOYANCY_ACCEL) * dt

			# Water drag on vertical & horizontal motion
			if sub > 0.0:
				var h_damp := exp(-WATER_HORIZ_DRAG * sub * dt)
				_cur_vel.x *= h_damp
				_cur_vel.z *= h_damp
				_cur_vel.y *= exp(-WATER_VERT_DRAG * sub * dt)
			else:
				var air_damp := exp(-0.25 * dt)
				_cur_vel.x *= air_damp
				_cur_vel.z *= air_damp

			var next := global_position + _cur_vel * dt

			# 1. Immediate detonation on player contact (ray + proximity overlap)
			if space != null:
				var p_hit := raycast_segment(space, global_position, next, PLAYER_MASK, true)
				if not p_hit.is_empty():
					_impact(p_hit.position)
					return true
			if _touches_player(next):
				_impact(next)
				return true

			# 2. Solid collision: rebound gently off pond bed, detonate on walls/shore/actors
			if space != null:
				var s_hit := raycast_segment(space, global_position, next, SOLID_MASK, true)
				if not s_hit.is_empty():
					var hit_pos: Vector3 = s_hit.position
					var hit_norm: Vector3 = s_hit.normal
					var hit_underwater := _world != null and _world.get_water_depth_at(hit_pos) > 0.0 and hit_pos.y < WorldController.WATER_LEVEL - 0.05
					if hit_underwater and hit_norm.y > 0.55:
						next = hit_pos + Vector3.UP * ORB_RADIUS
						_cur_vel.y = maxf(absf(_cur_vel.y) * 0.35, 1.8)
					else:
						_impact(hit_pos)
						return true

			# Small breach splash when buoyantly popping back through the surface
			var now_submerged := in_pool and next.y < WorldController.WATER_LEVEL
			if _was_submerged and not now_submerged and _cur_vel.y > 0.6 and is_inside_tree():
				var surf := Vector3(next.x, WorldController.WATER_LEVEL, next.z)
				get_tree().call_group("world_particles", "wet_splash", surf, 0.32, 0.22)
				get_tree().call_group("pond_wake", "add_splash", surf, 0.45, 0.40)
			_was_submerged = now_submerged

			global_position = next

			# 3. Fuse expires after bobbing forward in water
			if _water_time >= _water_fuse:
				_impact(global_position)
				return true

		return false

	func _touches_player(pos: Vector3) -> bool:
		if not is_inside_tree():
			return false
		var r2 := WATER_PLAYER_TOUCH_RADIUS * WATER_PLAYER_TOUCH_RADIUS
		var local_player := get_tree().get_first_node_in_group("player") as Node3D
		if is_instance_valid(local_player):
			var dead: bool = local_player is PlayerController and local_player.slime_stats != null and bool(local_player.slime_stats.is_dead)
			if not dead:
				var center := local_player.global_position + Vector3.UP * 0.45
				if pos.distance_squared_to(center) <= r2:
					return true
		for candidate in get_tree().get_nodes_in_group("network_players"):
			if not (candidate is Node3D) or not is_instance_valid(candidate):
				continue
			if candidate.has_method("is_dead") and candidate.is_dead():
				continue
			var center := (candidate as Node3D).global_position + Vector3.UP * 0.45
			if pos.distance_squared_to(center) <= r2:
				return true
		return false

	func _update_telegraph_visual() -> void:
		if _in_water:
			var water_progress := clampf(_water_time / maxf(0.01, _water_fuse), 0.0, 1.0)
			var surf_pos := Vector3(global_position.x, WorldController.WATER_LEVEL, global_position.z)
			if _telegraph_ring != null and is_instance_valid(_telegraph_ring):
				_telegraph_ring.global_position = surf_pos + Vector3.UP * 0.05
			if _telegraph_fill != null and is_instance_valid(_telegraph_fill):
				_telegraph_fill.global_position = surf_pos + Vector3.UP * 0.03
				var fill_scale := lerpf(0.70, 1.0, water_progress)
				_telegraph_fill.scale = Vector3(fill_scale, 1.0, fill_scale)
			var pulse := 0.5 + 0.5 * sin(_water_time * 18.0)
			var ring_col := Color(0.35, 0.94, 1.0, 1.0).lerp(Color(0.85, 0.98, 1.0, 1.0), water_progress * 0.65)
			if _telegraph_mat != null:
				ring_col.a = lerpf(0.75, 0.98, maxf(water_progress, pulse * 0.5))
				_telegraph_mat.albedo_color = ring_col
			if _telegraph_fill_mat != null:
				var fill_col := ring_col
				fill_col.a = lerpf(0.18, 0.38, water_progress) * lerpf(0.85, 1.0, pulse)
				_telegraph_fill_mat.albedo_color = fill_col
		else:
			var progress := clampf(_time / _flight_time, 0.0, 1.0)
			if _telegraph_fill != null and is_instance_valid(_telegraph_fill):
				var fill_scale := lerpf(0.18, 1.0, progress)
				_telegraph_fill.scale = Vector3(fill_scale, 1.0, fill_scale)
			if _telegraph_mat != null:
				_telegraph_mat.albedo_color.a = lerpf(0.45, 0.92, progress)
			if _telegraph_fill_mat != null:
				_telegraph_fill_mat.albedo_color.a = lerpf(0.10, 0.30, progress)

	func _contact(space: PhysicsDirectSpaceState3D, a: Vector3, b: Vector3) -> Dictionary:
		var hit := raycast_segment(space, a, b, HIT_MASK, true)
		var end: Vector3 = hit.get("position", b)
		if _world != null and a.y > WorldController.WATER_LEVEL and end.y <= WorldController.WATER_LEVEL:
			var frac := (a.y - WorldController.WATER_LEVEL) / maxf(0.0001, a.y - end.y)
			var surface := a.lerp(end, frac)
			if _world.get_water_depth_at(surface) > 0.0:
				return {"position": surface, "normal": Vector3.UP, "water_entry": true, "t": frac}
		return hit

	func _impact(at: Vector3) -> void:
		if _visual_only:
			if is_inside_tree():
				get_tree().call_group("impact_camera", "shake_impact_at", at, 0.24)
			queue_free()
			return
		var units := InteractionResolver.Mixture.total(_sample)
		var tint := BOMB_FALLBACK_TINT
		var liquid_effects := InteractionResolver.dose_effects(_sample, {})
		if units > 0.0:
			var weighted_tint := Color(0.0, 0.0, 0.0, 0.0)
			var known_units := 0.0
			for id in _sample:
				var def := ItemDatabase.get_item(id)
				if def != null:
					var u := float(_sample[id])
					weighted_tint += def.color * u
					known_units += u
			if known_units > 0.0:
				tint = weighted_tint / known_units
				tint.a = 1.0
		if liquid_effects.is_empty():
			# Fallback when potion_bubble is not yet registered in ItemDatabase.
			liquid_effects = {"wet": 1.0}
		var effects := liquid_effects.duplicate()
		var min_damage_strength := _damage / GameConfig.DAMAGE_POINTS_PER_FULL_STRENGTH
		effects[InteractionResolver.DAMAGE_STRENGTH] = maxf(
			float(effects.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)),
			min_damage_strength
		)
		var actor_eff := InteractionResolver.actor_effects(effects)
		var area := Combustion.profile(_sample, _splash_radius, effects)
		if is_inside_tree():
			Combustion.burst(self, at, actor_eff, area, get_shooter())
			var fx_units := maxf(units, 1.0)
			var fx_at := at
			var in_pond := _in_water or (_world != null and _world.get_water_depth_at(at) > 0.0 and at.y <= WorldController.WATER_LEVEL + 0.1)
			if in_pond:
				fx_at.y = maxf(fx_at.y, WorldController.WATER_LEVEL + 0.06)
				get_tree().call_group("pond_wake", "add_splash", Vector3(at.x, WorldController.WATER_LEVEL, at.z), 1.35, _splash_radius * 0.65)
			var event := {
				"at": fx_at,
				"tint": tint,
				"units": fx_units * 1.6,
				"wet_radius": _splash_radius,
				"no_shatter": true,
			}
			Combustion.play_vial_fx(get_tree(), event)
			get_tree().call_group("impact_camera", "shake_impact_at", at, 0.24)
			get_tree().call_group("shared_enemy_network", "publish_vial_fx", event)
		queue_free()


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
	_rng.seed = hash(_home_local) ^ 0x42554246

	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = BODY_RADIUS
	cap.height = BODY_HEIGHT
	col.shape = cap
	col.position.y = BODY_HEIGHT * 0.5
	add_child(col)

	_build_visuals()
	_build_hp_bar()

	var sensor := Area3D.new()
	sensor.collision_layer = 0
	sensor.collision_mask = 8
	var touch := CollisionShape3D.new()
	var envelope := CylinderShape3D.new()
	envelope.radius = BODY_RADIUS + 0.22
	envelope.height = BODY_HEIGHT + 0.16
	touch.shape = envelope
	touch.position.y = BODY_HEIGHT * 0.5
	sensor.add_child(touch)
	sensor.body_entered.connect(_hit_by_loose_item)
	add_child(sensor)

	_enter(Mode.DORMANT)


func _build_visuals() -> void:
	var leaf_dark := ItemMeshBuilder.make_toon_material(Color("#24594c"), Color.BLACK, 0.0, 0.12, 0.12)
	var leaf_mid := ItemMeshBuilder.make_toon_material(Color("#327864"), Color.BLACK, 0.0, 0.15, 0.15)
	var stem_mat := ItemMeshBuilder.make_toon_material(Color("#3d8a72"), Color.BLACK, 0.0, 0.15, 0.14)
	var petal_teal := ItemMeshBuilder.make_toon_material(Color("#2db5a6"), Color.BLACK, 0.0, 0.22, 0.22)
	var petal_coral := ItemMeshBuilder.make_toon_material(Color("#ff7d6b"), Color("#ff6b5a"), 0.08, 0.22, 0.25)
	_sac_core_mat = ItemMeshBuilder.make_toon_material(Color("#b6fdff"), Color("#5ef0ff"), 0.85, 0.18, 0.22)
	_sac_mat = ItemMeshBuilder.make_toon_alpha_material(
		Color(0.40, 0.93, 1.0, 0.68),
		Color("#5ef0ff"),
		0.55,
		0.65,
		0.45
	)
	_shell_materials = [leaf_dark, leaf_mid, stem_mat, petal_teal, petal_coral, _sac_core_mat]

	# Leafy calyx base anchored to the shore ground
	var base_root := Node3D.new()
	base_root.name = "CalyxBase"
	add_child(base_root)

	var bulb := MeshInstance3D.new()
	var bulb_mesh := SphereMesh.new()
	bulb_mesh.radius = 0.28
	bulb_mesh.height = 0.34
	bulb_mesh.radial_segments = 10
	bulb_mesh.rings = 6
	bulb.mesh = bulb_mesh
	bulb.position = Vector3(0.0, 0.11, 0.0)
	bulb.material_override = leaf_dark
	base_root.add_child(bulb)

	for i in 6:
		var angle := i * TAU / 6.0 + 0.22
		var leaf_pivot := Node3D.new()
		leaf_pivot.rotation.y = angle
		base_root.add_child(leaf_pivot)

		var leaf := MeshInstance3D.new()
		var leaf_box := SphereMesh.new()
		leaf_box.radius = 0.26
		leaf_box.height = 0.52
		leaf_box.radial_segments = 8
		leaf_box.rings = 6
		leaf.mesh = leaf_box
		leaf.scale = Vector3(0.75, 0.24, 1.48)
		leaf.position = Vector3(0.0, 0.10, -0.34)
		leaf.rotation.x = 0.24
		leaf.material_override = leaf_mid if i % 2 == 0 else leaf_dark
		leaf_pivot.add_child(leaf)

	# Thick curved stem
	_stem_root = Node3D.new()
	_stem_root.name = "StemRoot"
	add_child(_stem_root)

	var seg1 := _make_cylinder(0.145, 0.115, 0.42, stem_mat)
	seg1.position = Vector3(0.0, 0.28, 0.04)
	seg1.rotation.x = 0.22
	_stem_root.add_child(seg1)

	var seg2 := _make_cylinder(0.118, 0.095, 0.44, stem_mat)
	seg2.position = Vector3(0.0, 0.65, 0.08)
	seg2.rotation.x = -0.14
	_stem_root.add_child(seg2)

	var seg3 := _make_cylinder(0.105, 0.135, 0.24, leaf_dark)
	seg3.position = Vector3(0.0, 0.90, 0.02)
	seg3.rotation.x = -0.38
	_stem_root.add_child(seg3)

	# Flower head cradling the bubble-pod sac
	_head_root = Node3D.new()
	_head_root.name = "FlowerHead"
	_head_root.position = Vector3(0.0, HEAD_HEIGHT, -0.04)
	_head_root.rotation.x = -0.28
	_stem_root.add_child(_head_root)

	var cup := _make_cylinder(0.14, 0.24, 0.16, leaf_dark)
	cup.position = Vector3(0.0, -0.04, 0.0)
	_head_root.add_child(cup)

	_petal_pivots.clear()
	_petal_base_pitches.clear()
	for i in 6:
		var angle := i * TAU / 6.0
		var pivot := Node3D.new()
		pivot.rotation.y = angle
		pivot.position = Vector3(0.0, 0.02, 0.0)
		_head_root.add_child(pivot)

		var outer_petal := MeshInstance3D.new()
		var p_mesh := SphereMesh.new()
		p_mesh.radius = 0.22
		p_mesh.height = 0.54
		p_mesh.radial_segments = 8
		p_mesh.rings = 6
		outer_petal.mesh = p_mesh
		outer_petal.scale = Vector3(0.66, 1.0, 0.22)
		outer_petal.position = Vector3(0.0, 0.26, -0.20)
		outer_petal.rotation.x = -0.52
		outer_petal.material_override = petal_teal
		pivot.add_child(outer_petal)

		var coral_tip := MeshInstance3D.new()
		var tip_mesh := SphereMesh.new()
		tip_mesh.radius = 0.14
		tip_mesh.height = 0.34
		tip_mesh.radial_segments = 8
		tip_mesh.rings = 5
		coral_tip.mesh = tip_mesh
		coral_tip.scale = Vector3(0.62, 1.0, 0.24)
		coral_tip.position = Vector3(0.0, 0.42, -0.30)
		coral_tip.rotation.x = -0.78
		coral_tip.material_override = petal_coral
		pivot.add_child(coral_tip)

		var base_pitch := -0.18
		pivot.rotation.x = base_pitch
		_petal_pivots.append(pivot)
		_petal_base_pitches.append(base_pitch)

	# Translucent glowing cyan bubble-pod sac
	_sac_pivot = Node3D.new()
	_sac_pivot.name = "BubbleSacPivot"
	_sac_pivot.position = Vector3(0.0, 0.20, 0.0)
	_head_root.add_child(_sac_pivot)

	_sac_mesh = MeshInstance3D.new()
	_sac_mesh.name = "BubbleSac"
	var sac_sphere := SphereMesh.new()
	sac_sphere.radius = 0.26
	sac_sphere.height = 0.52
	sac_sphere.radial_segments = 14
	sac_sphere.rings = 10
	_sac_mesh.mesh = sac_sphere
	_sac_mesh.material_override = _sac_mat
	_sac_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sac_pivot.add_child(_sac_mesh)

	_sac_core_mesh = MeshInstance3D.new()
	_sac_core_mesh.name = "BubbleSacCore"
	var core_sphere := SphereMesh.new()
	core_sphere.radius = 0.125
	core_sphere.height = 0.25
	core_sphere.radial_segments = 10
	core_sphere.rings = 6
	_sac_core_mesh.mesh = core_sphere
	_sac_core_mesh.material_override = _sac_core_mat
	_sac_core_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sac_pivot.add_child(_sac_core_mesh)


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
	var bar := WorldHPBar.attach(self, Vector3(0.0, BODY_HEIGHT + 0.56, 0.0))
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
	var prev := _frost_visual
	_frost_visual = ActorStatusVisuals.step_frost(_frost_visual, effects, _shell_materials, delta)
	if _sac_mat != null and not is_equal_approx(_frost_visual, prev):
		_sac_mat.set_shader_parameter("frost_amount", _frost_visual)


func _set_sac_glow(albedo: Color, emission: Color, strength: float) -> void:
	if _sac_mat != null:
		_sac_mat.set_shader_parameter("albedo_color", albedo)
		_sac_mat.set_shader_parameter("emission_color", emission)
		_sac_mat.set_shader_parameter("emission_strength", strength)
	if _sac_core_mat != null:
		_sac_core_mat.set_shader_parameter("emission_color", emission)
		_sac_core_mat.set_shader_parameter("emission_strength", strength * 1.35)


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
	if _sac_pivot != null and is_inside_tree():
		return _sac_pivot.global_position
	return global_position + Vector3.UP * (HEAD_HEIGHT + 0.18)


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
		var rv := _flat(target.get_real_velocity())
		if rv.length_squared() > 0.0001:
			return rv
		var v := _flat(target.velocity)
		if v.length_squared() > 0.0001:
			return v
	return _sampled_target_vel


func _landing_floor(at: Vector3) -> Vector3:
	var result := at
	var world_3d := get_world_3d()
	if world_3d != null:
		var high := maxf(global_position.y, at.y) + 4.0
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


func compute_parabolic_launch(start: Vector3, target: Node3D) -> Dictionary:
	var raw_target := target.global_position if is_instance_valid(target) else (global_position - global_transform.basis.z * 5.0)
	var flat_dist := _flat(raw_target - start).length()
	var flight_time := clampf(0.98 + flat_dist * 0.068, BOMB_MIN_FLIGHT_TIME, BOMB_MAX_FLIGHT_TIME)
	var h_vel := _sample_target_horizontal_velocity(target)
	var predicted_pos := raw_target + h_vel * flight_time
	var flat_offset := _flat(predicted_pos - global_position)
	if flat_offset.length() > DISENGAGE_RANGE:
		flat_offset = flat_offset.normalized() * DISENGAGE_RANGE
		predicted_pos = Vector3(global_position.x + flat_offset.x, predicted_pos.y, global_position.z + flat_offset.z)
	var landing := _landing_floor(predicted_pos)
	var disp := landing - start
	var launch_vel := Vector3(
		disp.x / flight_time,
		(disp.y + 0.5 * GameConfig.GRAVITY * flight_time * flight_time) / flight_time,
		disp.z / flight_time
	)
	return {
		"landing": landing,
		"flight_time": flight_time,
		"velocity": launch_vel,
	}


func _fire_bubble_bomb() -> void:
	if not is_inside_tree():
		return
	var start := _muzzle_world_pos()
	var plan := compute_parabolic_launch(start, _player)
	var bomb := BubbleBomb.new()
	var container := get_parent() if get_parent() != null else get_tree().current_scene
	container.add_child(bomb)
	bomb.launch(
		self,
		start,
		plan.velocity,
		plan.landing,
		plan.flight_time,
		BOMB_SPLASH_RADIUS,
		BOMB_DAMAGE,
		BOMB_SAMPLE
	)
	_recoil_timer = RECOIL_TIME
	var network := _enemy_network()
	if network != null and network.has_method("broadcast_projectile_visual"):
		network.broadcast_projectile_visual("bubble_bomb", {
			"start": start,
			"velocity": plan.velocity,
			"landing": plan.landing,
			"flight_time": plan.flight_time,
			"splash_radius": BOMB_SPLASH_RADIUS,
		})
	if network != null and network.has_method("broadcast_combat_event"):
		network.broadcast_combat_event("bubble_flower_fire", global_position, {"id": enemy_network_id()})


func play_fire_recoil() -> void:
	_recoil_timer = RECOIL_TIME


func play_death_fx() -> void:
	if not is_inside_tree():
		return
	get_tree().call_group("world_particles", "harvest_chips", global_position + Vector3.UP * 0.25, Color("#ff8a7a"), 5)
	get_tree().call_group("world_particles", "wet_splash", global_position + Vector3.UP * 0.5, 1.55, 2.0)
	get_tree().call_group("world_particles", "dust", global_position + Vector3.UP * 0.1, 0.95)
	_shake(0.30)


func _enter(next: Mode) -> void:
	mode = next
	match next:
		Mode.DORMANT:
			_dormant_timer = DORMANT_CHECK_INTERVAL
			_last_target_pos = Vector3.INF
			_sampled_target_vel = Vector3.ZERO
			_set_sac_glow(Color(0.36, 0.86, 0.96, 0.62), Color("#46d8ec"), 0.35)
		Mode.TRACKING:
			_mode_timer = 0.35
			_set_sac_glow(Color(0.42, 0.94, 1.0, 0.72), Color("#5ef0ff"), 0.85)
		Mode.WINDUP:
			_mode_timer = WINDUP_TIME
			_set_sac_glow(Color(0.55, 0.98, 1.0, 0.82), Color("#80faff"), 1.65)
		Mode.COOLDOWN:
			_mode_timer = _rng.randf_range(COOLDOWN_MIN, COOLDOWN_MAX)
			_set_sac_glow(Color(0.38, 0.88, 0.98, 0.64), Color("#4de2f2"), 0.55)
		Mode.STONE:
			velocity = Vector3.ZERO
			_set_sac_glow(Color(0.45, 0.45, 0.43, 0.85), Color.BLACK, 0.0)
			_update_hp_bar_visual()


func _animate_flower(delta: float) -> void:
	if _stem_root == null or _head_root == null or _sac_pivot == null:
		return
	_idle_phase += delta
	_recoil_timer = maxf(0.0, _recoil_timer - delta)

	var sway_x := sin(_idle_phase * 1.45) * 0.035
	var sway_z := cos(_idle_phase * 1.15) * 0.03
	var hit_wobble := sin(_idle_phase * 34.0) * 0.14 * _wobble_impulse
	_stem_root.rotation = Vector3(sway_x + hit_wobble, 0.0, sway_z + hit_wobble * 0.6)

	var sac_scale := Vector3.ONE
	var head_pitch := -0.28
	var petal_spread := 0.0
	var sac_jitter := Vector3.ZERO

	match mode:
		Mode.DORMANT:
			var breath := 1.0 + sin(_idle_phase * 1.8) * 0.06
			sac_scale = Vector3(breath, 1.0 + sin(_idle_phase * 1.8 + 0.6) * 0.05, breath)
			head_pitch = -0.14
			petal_spread = 0.24
		Mode.TRACKING:
			var pulse := 1.0 + sin(_idle_phase * 3.2) * 0.08
			sac_scale = Vector3(pulse, 1.0 / sqrt(pulse), pulse)
			head_pitch = -0.32
			petal_spread = -0.05
		Mode.WINDUP:
			var progress := 1.0 - clampf(_mode_timer / WINDUP_TIME, 0.0, 1.0)
			var swell := lerpf(1.0, 1.44, progress * progress)
			var throb := sin(_idle_phase * lerpf(10.0, 24.0, progress)) * lerpf(0.03, 0.09, progress)
			sac_scale = Vector3(swell + throb, swell - throb * 0.6, swell + throb)
			var j_amp := lerpf(0.008, 0.036, progress)
			sac_jitter = Vector3(
				_rng.randf_range(-j_amp, j_amp),
				_rng.randf_range(-j_amp * 0.7, j_amp * 0.7),
				_rng.randf_range(-j_amp, j_amp)
			)
			head_pitch = lerpf(-0.32, -0.52, progress)
			petal_spread = lerpf(-0.08, -0.36, progress)
			_set_sac_glow(
				Color(0.55, 0.98, 1.0, lerpf(0.75, 0.92, progress)),
				Color("#84fbff"),
				lerpf(1.1, 2.45, progress)
			)
		Mode.COOLDOWN:
			if _recoil_timer > 0.0:
				var r_t := _recoil_timer / RECOIL_TIME
				head_pitch = lerpf(-0.28, 0.16, r_t)
				petal_spread = lerpf(0.02, -0.45, r_t)
				var shrink := lerpf(0.74, 0.56, r_t)
				sac_scale = Vector3(shrink, shrink * 1.15, shrink)
			else:
				var regrow := 1.0 - clampf(_mode_timer / COOLDOWN_MAX, 0.0, 1.0)
				var s := lerpf(0.72, 1.0, regrow) + sin(_idle_phase * 2.5) * 0.04
				sac_scale = Vector3.ONE * s
				head_pitch = -0.26
				petal_spread = lerpf(0.08, -0.02, regrow)
		Mode.STONE:
			sac_scale = Vector3.ONE * 0.92
			head_pitch = -0.18
			petal_spread = 0.15

	_head_root.rotation.x = lerpf(_head_root.rotation.x, head_pitch, minf(1.0, delta * 12.0))
	_sac_pivot.scale = _sac_pivot.scale.lerp(sac_scale, minf(1.0, delta * 14.0))
	_sac_pivot.position = Vector3(0.0, 0.20, 0.0) + sac_jitter

	for i in _petal_pivots.size():
		var target_pitch := _petal_base_pitches[i] + petal_spread
		_petal_pivots[i].rotation.x = lerpf(_petal_pivots[i].rotation.x, target_pitch, minf(1.0, delta * 10.0))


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
	return global_position + Vector3(0.0, HEAD_HEIGHT, 0.0) + direction.normalized() * (BODY_RADIUS + clearance)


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
	if _stem_root == null or mode == Mode.STONE:
		return

	_update_wetness(delta)
	if hp > 0.0 and is_inside_tree():
		var grav_strength := effects.get_strength("gravity")
		if grav_strength > 0.01:
			ALCHEMICAL_FORCES.pull_nearby(get_tree(), global_position + Vector3.UP * 0.5, 4.8, 0.9 * grav_strength, delta, self, true)
	if effects.is_paralyzed():
		return
	var rate := maxf(0.05, 1.0 - decay)
	var sight_mult := effects.get_sight_range_multiplier()
	var eff_perception := PERCEPTION_RANGE * sight_mult
	var eff_disengage := DISENGAGE_RANGE * sight_mult

	match mode:
		Mode.DORMANT:
			_dormant_timer -= delta
			if _dormant_timer <= 0.0:
				_dormant_timer = DORMANT_CHECK_INTERVAL
				_player = _find_nearest_player()
				if is_instance_valid(_player) and global_position.distance_to(_player.global_position) <= eff_perception:
					_enter(Mode.TRACKING)

		Mode.TRACKING:
			_player = _find_nearest_player()
			_update_target_velocity_sample(_player, delta)
			if not is_instance_valid(_player) or global_position.distance_to(_player.global_position) > eff_disengage:
				_enter(Mode.DORMANT)
			else:
				var toward := _flat(_player.global_position - global_position)
				if toward.length_squared() > 0.0001:
					rotation.y = lerp_angle(rotation.y, _yaw_from_dir(toward.normalized()), minf(1.0, delta * 6.5))
				_mode_timer -= delta * rate
				if _mode_timer <= 0.0:
					_enter(Mode.WINDUP)

		Mode.WINDUP:
			_player = _find_nearest_player()
			_update_target_velocity_sample(_player, delta)
			if not is_instance_valid(_player) or global_position.distance_to(_player.global_position) > eff_disengage:
				_enter(Mode.DORMANT)
			else:
				var toward := _flat(_player.global_position - global_position)
				if toward.length_squared() > 0.0001:
					rotation.y = lerp_angle(rotation.y, _yaw_from_dir(toward.normalized()), minf(1.0, delta * 8.0))
				_mode_timer -= delta * rate
				if _mode_timer <= 0.0:
					_fire_bubble_bomb()
					_enter(Mode.COOLDOWN)

		Mode.COOLDOWN:
			_player = _find_nearest_player()
			_update_target_velocity_sample(_player, delta)
			if not is_instance_valid(_player) or global_position.distance_to(_player.global_position) > eff_disengage:
				_enter(Mode.DORMANT)
			else:
				var toward := _flat(_player.global_position - global_position)
				if toward.length_squared() > 0.0001:
					rotation.y = lerp_angle(rotation.y, _yaw_from_dir(toward.normalized()), minf(1.0, delta * 4.5))
				_mode_timer -= delta * rate
				if _mode_timer <= 0.0:
					_enter(Mode.WINDUP)

	_animate_flower(delta)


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
	# Rooted plant does not get knocked across the shore; it recoils visually.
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
			_shake(0.34)
		if network != null:
			network.mark_dead(self)
		_selectable(false)
		set_physics_process(false)
		if is_inside_tree():
			get_tree().call_group("world_particles", "harvest_chips", global_position + Vector3.UP * 0.25, Color("#ff8a7a"), 5)
			get_tree().call_group("world_particles", "wet_splash", global_position + Vector3.UP * 0.5, 1.55, 2.0)
			get_tree().call_group("world_particles", "dust", global_position + Vector3.UP * 0.1, 0.95)
			var fruit_count := _rng.randi_range(1, 2)
			get_tree().call_group("world_loot_spawners", "spawn_burst_loot", "mat_bubble_fruit", fruit_count, global_position)
			get_tree().call_group("world_loot_spawners", "spawn_burst_loot", "mat_float_sac", 1, global_position)
		queue_free()
	else:
		if direct_hit:
			_trigger_hit_flash()
			_shake(clampf(0.20 + loss * 0.005, 0.20, 0.32))
		if mode == Mode.DORMANT:
			_player = _find_nearest_player()
			_enter(Mode.TRACKING)
	result["damaged"] = true
	result["tool_wear"] = 2.0
	return result


func tick_status_effects(dt: float) -> void:
	_flame_interval = maxf(0.0, _flame_interval - dt)
	var burning := effects.get_strength(StatusEffects.BURNING)
	if _flame_interval <= 0.0 and burning > 0.0 and hp > 0.0 and is_inside_tree():
		get_tree().call_group("world_particles", "actor_flames", global_position + Vector3.UP * 0.8, 0.50, burning)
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
	var body := "水岸拟态花"
	if detailed:
		body = "看似静谧的水岸畸变植物，靠近时会缓缓转向目标，鼓胀并喷射易爆囊泡。\n花株 %.0f / %.0f" % [hp, MAX_HP]
		var status := effects.describe()
		if not status.is_empty():
			body += "\n" + status
	return {"title": "水泡花", "body": body, "accent": Color("#5ee6e0")}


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
