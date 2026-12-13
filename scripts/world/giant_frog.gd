class_name GiantFrog
extends CharacterBody3D

const HuntLoot := preload("res://scripts/data/hunt_loot.gd")
const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")
const EcoFaction := preload("res://scripts/core/eco_faction.gd")
const WorldStimulus := preload("res://scripts/core/world_stimulus.gd")
const WorldHPBar := preload("res://scripts/visual/world_hp_bar.gd")
const WaterPhysics := preload("res://scripts/world/water_physics.gd")

enum Mode {
	DORMANT,
	WANDER,
	FLEE_HOP,
	TONGUE_WINDUP,
	TONGUE_EXTEND,
	TONGUE_PULL,
	TONGUE_RETRACT,
	COOLDOWN,
	STONE,
}

const MAX_HP := 90.0
const ACTIVE_RANGE := 28.0
const SLEEP_RANGE := 34.0
const DORMANT_CHECK_INTERVAL := 0.35
const PERCEPTION_RANGE := 13.0
const FLEE_RADIUS := 3.6
const FLEE_SAFE_DIST := 5.4
const TONGUE_MIN_RANGE := 4.0
const TONGUE_MAX_RANGE := 10.5
const TONGUE_WINDUP_TIME := 0.55
const TONGUE_EXTEND_SPEED := 32.0
const TONGUE_PULL_TIME := 0.16
const TONGUE_RETRACT_SPEED := 38.0
const TONGUE_HIT_RADIUS := 0.85
const TONGUE_COOLDOWN := 3.4
const FLEE_COOLDOWN := 1.45
const HIT_FLASH_DURATION := 0.14

const YANK_HORIZ_SPEED := 11.8
const YANK_UP_SPEED_MIN := 5.8
const YANK_UP_SPEED_MAX := 7.3
const YANK_HIGH_UP_MIN := 8.3
const YANK_HIGH_UP_MAX := 9.2
const YANK_HIGH_ARC_CHANCE := 0.20
const YANK_STATUS_STRENGTH := 0.25

const WANDER_RADIUS := 6.2
const WANDER_HOP_HORIZ := 2.0
const WANDER_HOP_UP := 3.0
const FLEE_HOP_HORIZ := 3.5
const FLEE_HOP_UP := 3.9
const HOP_CROUCH_WANDER := 0.26
const HOP_CROUCH_FLEE := 0.22
const WANDER_IDLE_MIN := 1.45
const WANDER_IDLE_MAX := 2.65

const BODY_WIDTH := 0.85
const BODY_HEIGHT := 0.65
const BODY_RADIUS := 0.42
const WATER_RELATIVE_DENSITY := 0.78

const DAMAGE_RESPONSES := {
	"impact": 1.0,
	"pick": 0.95,
	"cut": 1.1,
	InteractionResolver.DAMAGE_STRENGTH: 1.0,
}

static var _shared_mats: Dictionary = {}

var effects := StatusEffects.new()
var mode: int = Mode.DORMANT
var hp: float = MAX_HP
var decay: float = 0.0
var pond_center: Vector3 = Vector3.INF

var _home_local: Vector3 = Vector3.ZERO
var _target: Node3D = null
var _stuck_target: Node3D = null
var _mode_timer: float = 0.0
var _tongue_cooldown: float = 0.0
var _flee_cooldown: float = 0.0
var _rider_eject_cooldown: float = 0.0
var _dormant_timer: float = 0.0
var _sleep_check_timer: float = 0.5
var _target_scan_timer: float = 0.0
var _using_unique_mats: bool = false
var _item_sensor: Area3D = null
var _idle_wait: float = 0.45
var _crouch_timer: float = 0.0
var _pending_hop_dir: Vector3 = Vector3.ZERO
var _pending_hop_horiz: float = 0.0
var _pending_hop_up: float = 0.0
var _flee_hops_done: int = 0
var _was_airborne: bool = false
var _in_water: bool = false
var _splash_cooldown: float = 0.0
var _land_squash: float = 0.0
var _breath_phase: float = 0.0
var _hit_flash: float = 0.0
var _frost_visual: float = 0.0
var _flame_interval: float = 0.0
var _knockback_velocity: Vector3 = Vector3.ZERO
var _blind_panic_timer: float = 0.0
var _blind_panic_dir: Vector3 = Vector3.ZERO
var _blind_panic_retarget: float = 0.0
var _blind_panic_hint: Vector3 = Vector3.ZERO

var _tongue_dir: Vector3 = Vector3.FORWARD
var _tongue_tip_world: Vector3 = Vector3.ZERO
var _tongue_length: float = 0.0
var _tongue_hit_applied: bool = false

var _body_root: Node3D = null
var _throat_sac: MeshInstance3D = null
var _mouth_pivot: Node3D = null
var _eye_l_pivot: Node3D = null
var _eye_r_pivot: Node3D = null
var _hind_leg_l: Node3D = null
var _hind_leg_r: Node3D = null
var _front_leg_l: Node3D = null
var _front_leg_r: Node3D = null
var _tongue_root: Node3D = null
var _tongue_shaft: MeshInstance3D = null
var _tongue_tip: MeshInstance3D = null
var _throat_mat: ShaderMaterial = null
var _shell_materials: Array[ShaderMaterial] = []
var _hp_bar_mesh: MeshInstance3D = null
var _hp_bar_mat: ShaderMaterial = null

var _rng := RandomNumberGenerator.new()
var _network_spawn := ""
var _replica_position := Vector3.INF
var _replica_rotation := 0.0


func setup(p_home: Vector3 = Vector3.ZERO, p_pond_center: Vector3 = Vector3.INF) -> void:
	EcoFaction.set_faction(self, EcoFaction.FLORA)
	add_to_group("enemies")
	add_to_group("network_enemies")
	add_to_group("collapse_enemies")
	add_to_group("interactables")
	add_to_group("giant_frogs")
	collision_layer = 2 | 16 | 128
	collision_mask = 1 | 2 | 4
	floor_snap_length = 0.25

	if p_home != Vector3.ZERO:
		_home_local = p_home
		if position.is_zero_approx():
			position = p_home
	else:
		_home_local = position

	if p_pond_center.is_finite():
		pond_center = p_pond_center
	elif not pond_center.is_finite():
		pond_center = _home_local

	if is_inside_tree():
		_network_spawn = str(Vector3i((global_position * 100.0).round()))
	_rng.seed = hash(_home_local) ^ 0x46524F47

	# Rounded capsule collider (not a flat-topped box) so yanked players slide off instead of riding on the frog's back.
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.40
	cap.height = 0.74
	col.shape = cap
	col.position.y = cap.height * 0.5
	add_child(col)

	_build_visuals()
	_build_hp_bar()

	_item_sensor = Area3D.new()
	_item_sensor.collision_layer = 0
	_item_sensor.collision_mask = 8
	_item_sensor.monitoring = false
	_item_sensor.monitorable = false
	var touch := CollisionShape3D.new()
	var envelope := BoxShape3D.new()
	envelope.size = Vector3(BODY_WIDTH + 0.24, BODY_HEIGHT + 0.16, BODY_WIDTH + 0.30)
	touch.shape = envelope
	touch.position.y = BODY_HEIGHT * 0.5
	_item_sensor.add_child(touch)
	_item_sensor.body_entered.connect(_hit_by_loose_item)
	add_child(_item_sensor)

	_enter(Mode.DORMANT)
	_dormant_timer = _rng.randf_range(0.02, 0.25)


static func _get_shared_mats() -> Dictionary:
	if _shared_mats.is_empty():
		_shared_mats = {
			"body_green": ItemMeshBuilder.make_toon_material(Color("#4da858"), Color.BLACK, 0.0, 0.18, 0.16),
			"back_dark": ItemMeshBuilder.make_toon_material(Color("#367d40"), Color.BLACK, 0.0, 0.14, 0.14),
			"limb_green": ItemMeshBuilder.make_toon_material(Color("#42964c"), Color.BLACK, 0.0, 0.16, 0.14),
			"web_green": ItemMeshBuilder.make_toon_material(Color("#76ba6a"), Color.BLACK, 0.0, 0.14, 0.12),
			"throat": ItemMeshBuilder.make_toon_material(Color("#dce896"), Color("#eef5a8"), 0.0, 0.22, 0.18),
			"sclera": ItemMeshBuilder.make_toon_material(Color("#f4f2d4"), Color.BLACK, 0.0, 0.28, 0.14),
			"pupil": ItemMeshBuilder.make_toon_material(Color("#181c1e"), Color.BLACK, 0.0, 0.35, 0.08),
			"tongue_shaft": ItemMeshBuilder.make_toon_material(Color("#f27999"), Color("#ff8fab"), 0.12, 0.45, 0.25),
			"tongue_tip": ItemMeshBuilder.make_toon_material(Color("#ff9eb8"), Color("#ffb3c7"), 0.22, 0.52, 0.28),
		}
	return _shared_mats


func _ensure_unique_shell_materials() -> void:
	if _using_unique_mats:
		return
	_using_unique_mats = true
	var cloned: Dictionary = {}
	_shell_materials.clear()
	_clone_mats_recursive(_body_root, cloned)
	if _throat_sac != null and _throat_sac.material_override is ShaderMaterial:
		_throat_mat = _throat_sac.material_override as ShaderMaterial


func _clone_mats_recursive(node: Node, cloned: Dictionary) -> void:
	if node == null:
		return
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.material_override is ShaderMaterial:
			var orig := mi.material_override as ShaderMaterial
			var key := orig.get_instance_id()
			if not cloned.has(key):
				var dup := orig.duplicate() as ShaderMaterial
				cloned[key] = dup
				_shell_materials.append(dup)
			mi.material_override = cloned[key] as ShaderMaterial
	for child in node.get_children():
		_clone_mats_recursive(child, cloned)


func _disable_child_shadows_except_torso(node: Node, torso: MeshInstance3D) -> void:
	if node == null:
		return
	if node is MeshInstance3D and node != torso:
		(node as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for child in node.get_children():
		_disable_child_shadows_except_torso(child, torso)


func _build_visuals() -> void:
	var mats := _get_shared_mats()
	var body_green: ShaderMaterial = mats["body_green"]
	var back_dark: ShaderMaterial = mats["back_dark"]
	var limb_green: ShaderMaterial = mats["limb_green"]
	var web_green: ShaderMaterial = mats["web_green"]
	_throat_mat = mats["throat"]
	var sclera_mat: ShaderMaterial = mats["sclera"]
	var pupil_mat: ShaderMaterial = mats["pupil"]
	var tongue_shaft_mat: ShaderMaterial = mats["tongue_shaft"]
	var tongue_tip_mat: ShaderMaterial = mats["tongue_tip"]
	_shell_materials = []

	_body_root = Node3D.new()
	_body_root.name = "BodyRoot"
	add_child(_body_root)

	# Plump emerald-olive torso (~0.85m wide, ~0.65m tall)
	var torso := MeshInstance3D.new()
	var torso_mesh := SphereMesh.new()
	torso_mesh.radius = 0.40
	torso_mesh.height = 0.52
	torso_mesh.radial_segments = 12
	torso_mesh.rings = 8
	torso.mesh = torso_mesh
	torso.scale = Vector3(1.06, 0.86, 1.12)
	torso.position = Vector3(0.0, 0.29, 0.02)
	torso.material_override = body_green
	_body_root.add_child(torso)

	# Broad snout / upper jaw facing -Z
	var snout := MeshInstance3D.new()
	var snout_mesh := SphereMesh.new()
	snout_mesh.radius = 0.32
	snout_mesh.height = 0.32
	snout_mesh.radial_segments = 10
	snout_mesh.rings = 6
	snout.mesh = snout_mesh
	snout.scale = Vector3(1.12, 0.72, 0.92)
	snout.position = Vector3(0.0, 0.31, -0.26)
	snout.material_override = body_green
	_body_root.add_child(snout)

	# Back ridge spots for chunky frog silhouette
	for spot_spec in [
		[Vector3(0.0, 0.48, 0.10), Vector3(0.16, 0.07, 0.22)],
		[Vector3(-0.18, 0.44, 0.04), Vector3(0.10, 0.06, 0.13)],
		[Vector3(0.18, 0.44, 0.04), Vector3(0.10, 0.06, 0.13)],
	]:
		var spot := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 1.0
		sm.height = 2.0
		sm.radial_segments = 8
		sm.rings = 5
		spot.mesh = sm
		spot.position = spot_spec[0]
		spot.scale = spot_spec[1]
		spot.material_override = back_dark
		_body_root.add_child(spot)

	# Cream-yellow belly
	var belly := MeshInstance3D.new()
	var belly_mesh := SphereMesh.new()
	belly_mesh.radius = 0.33
	belly_mesh.height = 0.36
	belly_mesh.radial_segments = 10
	belly_mesh.rings = 6
	belly.mesh = belly_mesh
	belly.scale = Vector3(1.02, 0.72, 1.02)
	belly.position = Vector3(0.0, 0.19, -0.02)
	belly.material_override = _throat_mat
	_body_root.add_child(belly)

	# Inflatable throat sac (puffs dramatically during TONGUE_WINDUP)
	_throat_sac = MeshInstance3D.new()
	_throat_sac.name = "ThroatSac"
	var sac_mesh := SphereMesh.new()
	sac_mesh.radius = 0.20
	sac_mesh.height = 0.34
	sac_mesh.radial_segments = 10
	sac_mesh.rings = 7
	_throat_sac.mesh = sac_mesh
	_throat_sac.position = Vector3(0.0, 0.20, -0.34)
	_throat_sac.scale = Vector3(1.05, 0.78, 0.92)
	_throat_sac.material_override = _throat_mat
	_body_root.add_child(_throat_sac)

	# Mouth origin for elastic tongue
	_mouth_pivot = Node3D.new()
	_mouth_pivot.name = "MouthPivot"
	_mouth_pivot.position = Vector3(0.0, 0.29, -0.48)
	_body_root.add_child(_mouth_pivot)

	# Two prominent bulging eyes on top of head
	for side in [-1.0, 1.0]:
		var eye_pivot := Node3D.new()
		eye_pivot.position = Vector3(side * 0.20, 0.52, -0.22)
		_body_root.add_child(eye_pivot)

		var mound := MeshInstance3D.new()
		var mound_mesh := SphereMesh.new()
		mound_mesh.radius = 0.125
		mound_mesh.height = 0.24
		mound_mesh.radial_segments = 10
		mound_mesh.rings = 6
		mound.mesh = mound_mesh
		mound.material_override = body_green
		eye_pivot.add_child(mound)

		var sclera := MeshInstance3D.new()
		var sclera_mesh := SphereMesh.new()
		sclera_mesh.radius = 0.098
		sclera_mesh.height = 0.19
		sclera_mesh.radial_segments = 10
		sclera_mesh.rings = 6
		sclera.mesh = sclera_mesh
		sclera.position = Vector3(side * 0.02, 0.02, -0.055)
		sclera.material_override = sclera_mat
		eye_pivot.add_child(sclera)

		var pupil := MeshInstance3D.new()
		var pupil_mesh := SphereMesh.new()
		pupil_mesh.radius = 0.052
		pupil_mesh.height = 0.10
		pupil_mesh.radial_segments = 8
		pupil_mesh.rings = 5
		pupil.mesh = pupil_mesh
		pupil.position = Vector3(side * 0.025, 0.025, -0.115)
		pupil.material_override = pupil_mat
		eye_pivot.add_child(pupil)

		if side < 0.0:
			_eye_l_pivot = eye_pivot
		else:
			_eye_r_pivot = eye_pivot

	# Muscular folded hind legs
	for side in [-1.0, 1.0]:
		var leg := Node3D.new()
		leg.position = Vector3(side * 0.34, 0.18, 0.16)
		_body_root.add_child(leg)

		var thigh := MeshInstance3D.new()
		var thigh_mesh := SphereMesh.new()
		thigh_mesh.radius = 0.17
		thigh_mesh.height = 0.42
		thigh_mesh.radial_segments = 8
		thigh_mesh.rings = 6
		thigh.mesh = thigh_mesh
		thigh.scale = Vector3(0.85, 0.85, 1.15)
		thigh.position = Vector3(side * 0.06, 0.04, 0.04)
		thigh.rotation = Vector3(0.45, side * 0.25, -side * 0.28)
		thigh.material_override = limb_green
		leg.add_child(thigh)

		var foot := MeshInstance3D.new()
		var foot_mesh := BoxMesh.new()
		foot_mesh.size = Vector3(0.22, 0.06, 0.30)
		foot.mesh = foot_mesh
		foot.position = Vector3(side * 0.10, -0.14, -0.04)
		foot.rotation.y = side * 0.32
		foot.material_override = web_green
		leg.add_child(foot)

		if side < 0.0:
			_hind_leg_l = leg
		else:
			_hind_leg_r = leg

	# Front webbed limbs
	for side in [-1.0, 1.0]:
		var fl := Node3D.new()
		fl.position = Vector3(side * 0.26, 0.18, -0.24)
		_body_root.add_child(fl)

		var arm := MeshInstance3D.new()
		var arm_mesh := CylinderMesh.new()
		arm_mesh.top_radius = 0.065
		arm_mesh.bottom_radius = 0.052
		arm_mesh.height = 0.24
		arm_mesh.radial_segments = 8
		arm.mesh = arm_mesh
		arm.position = Vector3(side * 0.03, -0.06, -0.02)
		arm.rotation = Vector3(-0.22, 0.0, side * 0.22)
		arm.material_override = limb_green
		fl.add_child(arm)

		var hand := MeshInstance3D.new()
		var hand_mesh := BoxMesh.new()
		hand_mesh.size = Vector3(0.16, 0.05, 0.18)
		hand.mesh = hand_mesh
		hand.position = Vector3(side * 0.06, -0.16, -0.08)
		hand.rotation.y = -side * 0.28
		hand.material_override = web_green
		fl.add_child(hand)

		if side < 0.0:
			_front_leg_l = fl
		else:
			_front_leg_r = fl

	# Ultra-long elastic tongue (dynamically oriented & scaled in world space)
	_tongue_root = Node3D.new()
	_tongue_root.name = "ElasticTongue"
	_tongue_root.visible = false
	add_child(_tongue_root)

	_tongue_shaft = MeshInstance3D.new()
	_tongue_shaft.name = "TongueShaft"
	var shaft_mesh := CylinderMesh.new()
	shaft_mesh.top_radius = 0.045
	shaft_mesh.bottom_radius = 0.058
	shaft_mesh.height = 1.0
	shaft_mesh.radial_segments = 8
	_tongue_shaft.mesh = shaft_mesh
	_tongue_shaft.rotation.x = PI * 0.5
	_tongue_shaft.material_override = tongue_shaft_mat
	_tongue_root.add_child(_tongue_shaft)

	_tongue_tip = MeshInstance3D.new()
	_tongue_tip.name = "TongueTip"
	var tip_mesh := SphereMesh.new()
	tip_mesh.radius = 0.115
	tip_mesh.height = 0.22
	tip_mesh.radial_segments = 10
	tip_mesh.rings = 6
	_tongue_tip.mesh = tip_mesh
	_tongue_tip.material_override = tongue_tip_mat
	_tongue_tip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_tongue_shaft.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_tongue_root.add_child(_tongue_tip)

	var main_torso := _body_root.get_child(0) as MeshInstance3D if _body_root.get_child_count() > 0 else null
	_disable_child_shadows_except_torso(_body_root, main_torso)


func _build_hp_bar() -> void:
	var bar := WorldHPBar.attach(self, Vector3(0.0, BODY_HEIGHT + 0.52, 0.0))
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
	_ensure_unique_shell_materials()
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
	if target > 0.005 or _frost_visual > 0.005:
		_ensure_unique_shell_materials()
	if _shell_materials.is_empty():
		return
	_frost_visual = move_toward(_frost_visual, target, delta * 3.2)
	if absf(_frost_visual - target) <= 0.001:
		_frost_visual = target
	for material in _shell_materials:
		material.set_shader_parameter("frost_amount", _frost_visual)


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


func _turn_toward(dir: Vector3, speed: float, delta: float) -> void:
	var flat_dir := _flat(dir)
	if flat_dir.length_squared() < 0.0004:
		return
	var target_yaw := _yaw_from_dir(flat_dir.normalized())
	rotation.y = lerp_angle(rotation.y, target_yaw, clampf(speed * delta, 0.0, 1.0))


func _mouth_world_pos() -> Vector3:
	if _mouth_pivot != null and is_inside_tree():
		return _mouth_pivot.global_position
	var fwd := -global_transform.basis.z
	return global_position + Vector3.UP * 0.30 + fwd * 0.45


func _world_node() -> Node:
	return get_tree().get_first_node_in_group("world_controller") if is_inside_tree() else null


func _water_depth_at(pos: Vector3) -> float:
	var w := _world_node()
	if w != null and w.has_method("get_water_depth_at"):
		return float(w.get_water_depth_at(pos))
	return 0.0


func _emit_water_splash(pos: Vector3, strength: float = 0.95, radius: float = 0.55) -> void:
	if not is_inside_tree() or _splash_cooldown > 0.0:
		return
	_splash_cooldown = 0.22
	var surface_pos := Vector3(pos.x, WorldController.WATER_LEVEL, pos.z)
	get_tree().call_group("pond_wake", "add_splash", surface_pos, strength, radius)
	get_tree().call_group("world_particles", "wet_splash", surface_pos + Vector3.UP * 0.08, strength * 0.9, 1.1)
	WorldStimulus.emit(WorldStimulus.SOUND, surface_pos, 11.0, 0.85, 1.2, self)


func _effective_perception() -> float:
	return PERCEPTION_RANGE * effects.get_sight_range_multiplier()


func _pick_blind_panic_dir(hint_dir: Vector3 = Vector3.ZERO) -> Vector3:
	var base_dir := _flat(hint_dir)
	if base_dir.length_squared() > 0.0001:
		base_dir = base_dir.normalized()
		var angle := _rng.randf_range(-0.95, 0.95) if _rng.randf() < 0.55 else _rng.randf_range(-PI, PI)
		return base_dir.rotated(Vector3.UP, angle)
	var angle := _rng.randf_range(0.0, TAU)
	return Vector3(cos(angle), 0.0, sin(angle))


func _find_nearest_hostile() -> Node3D:
	if not is_inside_tree():
		return null
	var best: Node3D = null
	var eff_perception := _effective_perception()
	var best_d2 := eff_perception * eff_perception
	for node in get_tree().get_nodes_in_group("player"):
		if not (node is Node3D) or not is_instance_valid(node):
			continue
		var n3 := node as Node3D
		if EcoFaction.is_ally(self, n3):
			continue
		if n3 is PlayerController and (n3 as PlayerController).slime_stats != null and (n3 as PlayerController).slime_stats.is_dead:
			continue
		if PersistentBase.is_in_safe_zone(get_tree(), n3.global_position):
			continue
		var d2 := _flat(n3.global_position - global_position).length_squared()
		if d2 < best_d2:
			best_d2 = d2
			best = n3
	return best


func _is_grounded_or_floating() -> bool:
	return is_on_floor() or _in_water


func _enter(next_mode: int) -> void:
	mode = next_mode
	_mode_timer = 0.0
	if _item_sensor != null:
		_item_sensor.monitoring = mode != Mode.DORMANT and mode != Mode.STONE
	match mode:
		Mode.DORMANT:
			_stuck_target = null
			_hide_tongue()
			velocity = Vector3.ZERO
			_crouch_timer = 0.0
			_dormant_timer = DORMANT_CHECK_INTERVAL
		Mode.WANDER:
			_stuck_target = null
			_hide_tongue()
			_idle_wait = _rng.randf_range(WANDER_IDLE_MIN, WANDER_IDLE_MAX)
			_crouch_timer = 0.0
		Mode.FLEE_HOP:
			_stuck_target = null
			_hide_tongue()
			_flee_hops_done = 0
			_crouch_timer = 0.0
			_queue_flee_hop()
		Mode.TONGUE_WINDUP:
			_stuck_target = null
			_tongue_hit_applied = false
			_hide_tongue()
			_crouch_timer = 0.0
		Mode.TONGUE_EXTEND:
			_tongue_hit_applied = false
			_tongue_tip_world = _mouth_world_pos()
			_tongue_length = 0.0
			if _tongue_root != null:
				_tongue_root.visible = true
			_update_tongue_mesh()
		Mode.TONGUE_PULL:
			if _tongue_root != null:
				_tongue_root.visible = true
			_update_tongue_mesh()
		Mode.TONGUE_RETRACT:
			_stuck_target = null
			if _tongue_root != null:
				_tongue_root.visible = true
		Mode.COOLDOWN:
			_stuck_target = null
			_hide_tongue()
			_tongue_cooldown = TONGUE_COOLDOWN
			_idle_wait = _rng.randf_range(0.55, 1.05)
			_crouch_timer = 0.0
		Mode.STONE:
			_stuck_target = null
			_hide_tongue()
			velocity = Vector3.ZERO


func _hide_tongue() -> void:
	_tongue_length = 0.0
	if _tongue_root != null:
		_tongue_root.visible = false


func _queue_hop(dir: Vector3, horiz_speed: float, up_speed: float, crouch_time: float) -> void:
	if mode == Mode.DORMANT:
		_enter(Mode.WANDER)
	var flat_dir := _flat(dir)
	if flat_dir.length_squared() < 0.0004:
		flat_dir = -global_transform.basis.z
		flat_dir.y = 0.0
	_pending_hop_dir = flat_dir.normalized()
	_pending_hop_horiz = horiz_speed
	_pending_hop_up = up_speed
	_crouch_timer = maxf(0.02, crouch_time)


func _execute_queued_hop() -> void:
	var dir := _pending_hop_dir
	if dir.length_squared() < 0.0004:
		dir = Vector3(0.0, 0.0, -1.0)
	rotation.y = _yaw_from_dir(dir)
	var move_mult := effects.get_movement_multiplier()
	velocity.x = dir.x * _pending_hop_horiz * move_mult
	velocity.z = dir.z * _pending_hop_horiz * move_mult
	velocity.y = _pending_hop_up * effects.get_jump_vertical_multiplier()
	_was_airborne = true
	_land_squash = -0.28
	if _in_water:
		_emit_water_splash(global_position, 0.72, 0.45)


func _pick_wander_hop_dir() -> Vector3:
	if PersistentBase.is_in_safe_zone(get_tree(), global_position, 0.5):
		var away := PersistentBase.get_safe_zone_repel_dir(get_tree(), global_position)
		if away.length_squared() > 0.001:
			return away.rotated(Vector3.UP, _rng.randf_range(-0.35, 0.35))
	var anchor := pond_center if pond_center.is_finite() else _home_local
	var to_anchor := _flat(anchor - global_position)
	if to_anchor.length() > WANDER_RADIUS:
		return to_anchor.normalized().rotated(Vector3.UP, _rng.randf_range(-0.45, 0.45))
	var angle := _rng.randf_range(0.0, TAU)
	return Vector3(cos(angle), 0.0, sin(angle))


func _pick_flee_dir() -> Vector3:
	var away := Vector3.ZERO
	if is_instance_valid(_target):
		away = _flat(global_position - _target.global_position)
	if away.length_squared() < 0.0004:
		away = -global_transform.basis.z
		away.y = 0.0
	away = away.normalized()

	# Prefer pond edge / water direction if pond_center is known and roughly away from player
	var anchor := pond_center if pond_center.is_finite() else _home_local
	var to_pond := _flat(anchor - global_position)
	if to_pond.length() > 1.2:
		var pond_dir := to_pond.normalized()
		if pond_dir.dot(away) > -0.25:
			away = (away * 0.72 + pond_dir * 0.28).normalized()
	return away


func _queue_flee_hop() -> void:
	var dir := _pick_flee_dir()
	_queue_hop(dir, FLEE_HOP_HORIZ, FLEE_HOP_UP, HOP_CROUCH_FLEE)


func _find_any_player_distance() -> float:
	if not is_inside_tree():
		return INF
	var best_d2 := INF
	for node in get_tree().get_nodes_in_group("player"):
		if not (node is Node3D) or not is_instance_valid(node):
			continue
		var d2 := _flat((node as Node3D).global_position - global_position).length_squared()
		if d2 < best_d2:
			best_d2 = d2
	return sqrt(best_d2) if best_d2 < INF else INF


func _eject_back_rider() -> bool:
	if not is_instance_valid(_target):
		return false
	var diff := _target.global_position - global_position
	var flat_dist := Vector2(diff.x, diff.z).length()
	if flat_dist < BODY_WIDTH * 0.92 and diff.y >= BODY_HEIGHT * 0.48 and diff.y <= BODY_HEIGHT + 0.85:
		if _rider_eject_cooldown <= 0.0:
			_rider_eject_cooldown = 0.35
			var side_dir := _flat(diff)
			if side_dir.length_squared() < 0.001:
				side_dir = _flat(global_transform.basis.x)
			side_dir = side_dir.normalized()
			var nudge := Vector3(side_dir.x * 5.2, 1.8, side_dir.z * 5.2)
			if _target.has_method("launch_from_trap"):
				_target.launch_from_trap(nudge)
			elif _target is CharacterBody3D:
				(_target as CharacterBody3D).velocity = nudge
		# Pause frog movement briefly so it never carries the player away on its back.
		velocity.x = 0.0
		velocity.z = 0.0
		_crouch_timer = 0.0
		return true
	return false


func _physics_process(delta: float) -> void:
	if mode == Mode.STONE or hp <= 0.0:
		return

	var network := _enemy_network()
	if network != null and network.is_replica():
		_step_replica(delta)
		return

	if is_inside_tree():
		var grav_strength := effects.get_strength("gravity")
		if grav_strength > 0.01:
			ALCHEMICAL_FORCES.pull_nearby(get_tree(), global_position + Vector3.UP * 0.5, 4.8, 0.9 * grav_strength, delta, self, true)

	if mode == Mode.DORMANT:
		if _knockback_velocity.length_squared() > 0.0001 or _was_airborne or not is_on_floor():
			_apply_physics_and_water(delta)
		_dormant_timer -= delta
		if _dormant_timer > 0.0:
			return
		_dormant_timer = DORMANT_CHECK_INTERVAL
		if _find_any_player_distance() <= ACTIVE_RANGE:
			_enter(Mode.WANDER)
		return

	_sleep_check_timer -= delta
	if _sleep_check_timer <= 0.0:
		_sleep_check_timer = 0.55
		if (mode == Mode.WANDER or mode == Mode.COOLDOWN) and _is_grounded_or_floating() and _blind_panic_timer <= 0.0:
			if _find_any_player_distance() > SLEEP_RANGE:
				_enter(Mode.DORMANT)
				return

	_breath_phase += delta * 2.8
	_mode_timer += delta
	_tongue_cooldown = maxf(0.0, _tongue_cooldown - delta)
	_flee_cooldown = maxf(0.0, _flee_cooldown - delta)
	_rider_eject_cooldown = maxf(0.0, _rider_eject_cooldown - delta)
	_splash_cooldown = maxf(0.0, _splash_cooldown - delta)
	_land_squash = move_toward(_land_squash, 0.0, delta * 3.2)
	_update_hit_flash(delta)
	_update_frost_visual(delta)
	tick_status_effects(delta)

	if hp <= 0.0 or mode == Mode.STONE:
		return

	if effects.is_paralyzed():
		_crouch_timer = 0.0
		if _is_grounded_or_floating():
			velocity.x = 0.0
			velocity.z = 0.0
		_apply_physics_and_water(delta)
		_update_visual_pose(delta)
		return

	_target_scan_timer -= delta
	if _target_scan_timer <= 0.0 or not is_instance_valid(_target):
		_target_scan_timer = 0.16
		_target = _find_nearest_hostile()
	var target_dist := INF
	if is_instance_valid(_target):
		target_dist = _flat(_target.global_position - global_position).length()

	var rider_on_back := _eject_back_rider()
	if not rider_on_back:
		match mode:
			Mode.WANDER:
				_tick_wander(delta, target_dist)
			Mode.FLEE_HOP:
				_tick_flee_hop(delta, target_dist)
			Mode.TONGUE_WINDUP:
				_tick_tongue_windup(delta, target_dist)
			Mode.TONGUE_EXTEND:
				_tick_tongue_extend(delta)
			Mode.TONGUE_PULL:
				_tick_tongue_pull(delta)
			Mode.TONGUE_RETRACT:
				_tick_tongue_retract(delta)
			Mode.COOLDOWN:
				_tick_cooldown(delta, target_dist)

	_apply_physics_and_water(delta)
	_update_visual_pose(delta)


func _tick_wander(delta: float, target_dist: float) -> void:
	if is_instance_valid(_target):
		_blind_panic_timer = 0.0
		if target_dist < FLEE_RADIUS and _flee_cooldown <= 0.0:
			_enter(Mode.FLEE_HOP)
			return
		if target_dist >= TONGUE_MIN_RANGE and target_dist <= TONGUE_MAX_RANGE and _tongue_cooldown <= 0.0 and _is_grounded_or_floating():
			_enter(Mode.TONGUE_WINDUP)
			return
	elif _blind_panic_timer > 0.0:
		_blind_panic_timer = maxf(0.0, _blind_panic_timer - delta)
		_blind_panic_retarget -= delta
		if _blind_panic_retarget <= 0.0 or _blind_panic_dir.length_squared() <= 0.0001 or is_on_wall():
			_blind_panic_retarget = _rng.randf_range(0.95, 1.25)
			_blind_panic_dir = _pick_blind_panic_dir(_blind_panic_hint if _rng.randf() < 0.5 else Vector3.ZERO)
		if PersistentBase.is_in_safe_zone(get_tree(), global_position + _blind_panic_dir * 2.0, 0.5):
			var away_base := PersistentBase.get_safe_zone_repel_dir(get_tree(), global_position)
			if away_base.length_squared() > 0.0001:
				_blind_panic_dir = away_base
		if _is_grounded_or_floating():
			if _crouch_timer > 0.0:
				_turn_toward(_pending_hop_dir, 14.0, delta)
				_crouch_timer -= delta
				if _crouch_timer <= 0.0:
					_execute_queued_hop()
			else:
				_queue_hop(_blind_panic_dir, FLEE_HOP_HORIZ * 0.92, FLEE_HOP_UP * 0.9, HOP_CROUCH_FLEE)
		return

	_step_rhythmic_hops(delta, WANDER_HOP_HORIZ, WANDER_HOP_UP, HOP_CROUCH_WANDER)


func _tick_cooldown(delta: float, target_dist: float) -> void:
	if is_instance_valid(_target) and target_dist < FLEE_RADIUS and _flee_cooldown <= 0.0:
		_enter(Mode.FLEE_HOP)
		return
	if _tongue_cooldown <= 0.0:
		_enter(Mode.WANDER)
		return
	_step_rhythmic_hops(delta, WANDER_HOP_HORIZ * 0.9, WANDER_HOP_UP * 0.92, HOP_CROUCH_WANDER)


func _step_rhythmic_hops(delta: float, horiz_speed: float, up_speed: float, crouch_time: float) -> void:
	if not _is_grounded_or_floating():
		return
	if _crouch_timer > 0.0:
		_turn_toward(_pending_hop_dir, 10.0, delta)
		_crouch_timer -= delta
		if _crouch_timer <= 0.0:
			_execute_queued_hop()
			_idle_wait = _rng.randf_range(WANDER_IDLE_MIN, WANDER_IDLE_MAX)
	else:
		_idle_wait -= delta
		if _idle_wait <= 0.0:
			_queue_hop(_pick_wander_hop_dir(), horiz_speed, up_speed, crouch_time)


func _tick_flee_hop(delta: float, target_dist: float) -> void:
	if not _is_grounded_or_floating():
		return
	if _crouch_timer > 0.0:
		_turn_toward(_pending_hop_dir, 14.0, delta)
		_crouch_timer -= delta
		if _crouch_timer <= 0.0:
			_flee_hops_done += 1
			_execute_queued_hop()
		return

	# Landed after a flee hop
	if not is_instance_valid(_target):
		_enter(Mode.WANDER)
		return
	if target_dist < FLEE_SAFE_DIST and _flee_hops_done < 2:
		_queue_flee_hop()
		return
	_flee_cooldown = FLEE_COOLDOWN
	if target_dist >= TONGUE_MIN_RANGE and target_dist <= TONGUE_MAX_RANGE and _tongue_cooldown <= 0.0:
		_enter(Mode.TONGUE_WINDUP)
	else:
		_enter(Mode.WANDER)


func _tick_tongue_windup(delta: float, target_dist: float) -> void:
	if not is_instance_valid(_target) or target_dist > TONGUE_MAX_RANGE + 1.5:
		_enter(Mode.WANDER)
		return
	if target_dist < FLEE_RADIUS * 0.72 and _mode_timer < TONGUE_WINDUP_TIME * 0.5:
		_enter(Mode.FLEE_HOP)
		return

	var to_target := _target.global_position - global_position
	_turn_toward(to_target, 12.0, delta)

	if _mode_timer >= TONGUE_WINDUP_TIME:
		var aim_pos := _target.global_position + Vector3.UP * 0.45
		var mouth := _mouth_world_pos()
		var vec := aim_pos - mouth
		_tongue_dir = vec.normalized() if vec.length_squared() > 0.0004 else (-global_transform.basis.z).normalized()
		if is_inside_tree():
			WorldStimulus.emit(WorldStimulus.SOUND, global_position, 10.0, 0.7, 1.0, self)
		_enter(Mode.TONGUE_EXTEND)


func _tick_tongue_extend(delta: float) -> void:
	var mouth := _mouth_world_pos()
	var prev_tip := _tongue_tip_world

	# Light homing toward target while extending so tongue feels snappy & fair
	if is_instance_valid(_target):
		var aim_pos := _target.global_position + Vector3.UP * 0.45
		var desired := (aim_pos - mouth).normalized()
		if desired.dot(_tongue_dir) > 0.55:
			_tongue_dir = _tongue_dir.slerp(desired, clampf(delta * 6.0, 0.0, 1.0)).normalized()

	_tongue_length += TONGUE_EXTEND_SPEED * delta
	_tongue_tip_world = mouth + _tongue_dir * _tongue_length
	_update_tongue_mesh()

	# Segment-to-point hit test so fast 32 m/s tongue never tunnels past the player
	if is_instance_valid(_target) and not EcoFaction.is_ally(self, _target):
		var target_center := _target.global_position + Vector3.UP * 0.42
		var closest := Geometry3D.get_closest_point_to_segment(target_center, prev_tip, _tongue_tip_world)
		if closest.distance_to(target_center) <= TONGUE_HIT_RADIUS:
			_on_tongue_stick(_target, target_center)
			return

	if _tongue_length >= TONGUE_MAX_RANGE:
		_enter(Mode.TONGUE_RETRACT)


func _on_tongue_stick(hit_target: Node3D, stick_point: Vector3) -> void:
	_stuck_target = hit_target
	_tongue_tip_world = stick_point
	_tongue_hit_applied = false

	# Pure harassment: 0 HP damage, just sticky adhesion + wet status
	InteractionResolver.resolve(
		hit_target,
		{StatusEffects.ADHESION: YANK_STATUS_STRENGTH, StatusEffects.WET: YANK_STATUS_STRENGTH},
		{"source": "大青蛙黏舌", "direct": true}
	)
	if is_inside_tree():
		WorldStimulus.emit(WorldStimulus.SOUND, stick_point, 12.0, 0.9, 1.2, self)
		get_tree().call_group("world_particles", "wet_splash", stick_point, 0.75, 0.9)
	_shake(0.24)
	_enter(Mode.TONGUE_PULL)


func _tick_tongue_pull(_delta: float) -> void:
	if not is_instance_valid(_stuck_target):
		_enter(Mode.TONGUE_RETRACT)
		return

	_tongue_tip_world = _stuck_target.global_position + Vector3.UP * 0.42
	_update_tongue_mesh()

	if _mode_timer >= TONGUE_PULL_TIME:
		_fling_stuck_target(_stuck_target)
		_enter(Mode.TONGUE_RETRACT)


func _fling_stuck_target(victim: Node3D) -> void:
	if _tongue_hit_applied or not is_instance_valid(victim):
		return
	_tongue_hit_applied = true

	var to_frog := _flat(global_position - victim.global_position)
	if to_frog.length_squared() < 0.0004:
		to_frog = _flat(global_transform.basis.z)
	to_frog = to_frog.normalized()
	# Slight sideways deflection (~14 deg, cos=0.97) so the yanked player arcs cleanly past the frog's flank
	# instead of landing dead-center on top of the frog's back.
	var flank_sign := 1.0 if _rng.randf() < 0.5 else -1.0
	var launch_dir := to_frog.rotated(Vector3.UP, deg_to_rad(14.0 * flank_sign)).normalized()

	var up_speed: float
	if _rng.randf() < YANK_HIGH_ARC_CHANCE:
		up_speed = _rng.randf_range(YANK_HIGH_UP_MIN, YANK_HIGH_UP_MAX)
	else:
		up_speed = _rng.randf_range(YANK_UP_SPEED_MIN, YANK_UP_SPEED_MAX)

	var launch_vel := Vector3(
		launch_dir.x * YANK_HORIZ_SPEED,
		up_speed,
		launch_dir.z * YANK_HORIZ_SPEED
	)

	if victim.has_method("launch_from_trap"):
		victim.launch_from_trap(launch_vel)
	elif victim.has_method("apply_knockback"):
		victim.apply_knockback(launch_vel)
	elif victim is CharacterBody3D:
		(victim as CharacterBody3D).velocity = launch_vel

	if is_inside_tree():
		WorldStimulus.emit(WorldStimulus.SOUND, global_position, 13.0, 1.0, 1.2, self)
	_shake(0.30)


func _tick_tongue_retract(delta: float) -> void:
	var mouth := _mouth_world_pos()
	var to_mouth := mouth - _tongue_tip_world
	var dist := to_mouth.length()
	var step := TONGUE_RETRACT_SPEED * delta
	if dist <= maxf(0.35, step):
		_hide_tongue()
		_enter(Mode.COOLDOWN)
		return
	_tongue_tip_world += (to_mouth / dist) * step
	_tongue_length = mouth.distance_to(_tongue_tip_world)
	_update_tongue_mesh()


func _update_tongue_mesh() -> void:
	if _tongue_root == null or _tongue_shaft == null or _tongue_tip == null or not is_inside_tree():
		return
	var mouth := _mouth_world_pos()
	var span := _tongue_tip_world - mouth
	var length := span.length()
	if length < 0.02:
		_tongue_shaft.visible = false
		_tongue_tip.global_position = mouth
		return
	_tongue_shaft.visible = true
	var mid := mouth + span * 0.5
	var dir := span / length
	var up_ref := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.96 else Vector3.FORWARD
	var look_basis := Basis.looking_at(dir, up_ref)
	# CylinderMesh axis is local Y; orient local Y along `dir`
	var y_basis := Basis(look_basis.x, dir, look_basis.y)
	_tongue_shaft.global_transform = Transform3D(y_basis, mid)
	_tongue_shaft.scale = Vector3(1.0, length, 1.0)
	_tongue_tip.global_position = _tongue_tip_world


func _apply_physics_and_water(delta: float) -> void:
	var prev_in_water := _in_water
	var depth := _water_depth_at(global_position)
	var submerged := depth > 0.02 and global_position.y <= WorldController.WATER_LEVEL + 0.12
	_in_water = submerged

	if _in_water and not prev_in_water:
		_emit_water_splash(global_position, 0.95, 0.55)
		velocity.y *= 0.45
		velocity.x *= 0.72
		velocity.z *= 0.72

	if _in_water:
		var immersion := WaterPhysics.submerged_fraction(WorldController.WATER_LEVEL, global_position.y, BODY_RADIUS)
		var buoyant_accel := WaterPhysics.buoyancy(GameConfig.GRAVITY, immersion, WATER_RELATIVE_DENSITY) - GameConfig.GRAVITY
		velocity.y += buoyant_accel * delta
		velocity.y *= WaterPhysics.vertical_damping(velocity.y, immersion, delta, velocity.y > 0.0)
		var h_damp := WaterPhysics.horizontal_damping(immersion, delta)
		velocity.x *= h_damp
		velocity.z *= h_damp
	else:
		if not is_on_floor():
			velocity.y -= GameConfig.GRAVITY * delta
		else:
			velocity.x = move_toward(velocity.x, 0.0, 18.0 * delta)
			velocity.z = move_toward(velocity.z, 0.0, 18.0 * delta)

	var pre_kb_vx := velocity.x
	var pre_kb_vz := velocity.z
	var kb_active := _knockback_velocity.length_squared() > 0.0001
	if kb_active:
		velocity.x += _knockback_velocity.x
		velocity.z += _knockback_velocity.z
		var kb_decay := 10.0 if (not is_on_floor() and not _in_water) else 14.0
		_knockback_velocity = _knockback_velocity.move_toward(Vector3.ZERO, kb_decay * delta)

	move_and_slide()

	if kb_active:
		if is_on_wall():
			_knockback_velocity = Vector3.ZERO
			velocity.x = 0.0
			velocity.z = 0.0
		else:
			velocity.x = pre_kb_vx
			velocity.z = pre_kb_vz

	# Check post-move water entry (e.g. hopping across shoreline into pond)
	var post_depth := _water_depth_at(global_position)
	if post_depth > 0.02 and global_position.y <= WorldController.WATER_LEVEL + 0.12:
		if not _in_water or (_was_airborne and velocity.y <= 0.05):
			_emit_water_splash(global_position, 0.95, 0.55)
		_in_water = true

	if _was_airborne and (is_on_floor() or _in_water):
		_was_airborne = false
		_land_squash = 0.28
		if _in_water:
			_emit_water_splash(global_position, 0.95, 0.55)


func _update_visual_pose(_delta: float) -> void:
	if _body_root == null:
		return

	var airborne := not _is_grounded_or_floating()
	var breath := sin(_breath_phase) * 0.035
	var sx := 1.0 + breath + _land_squash * 0.55
	var sy := 1.0 - breath - _land_squash * 0.65
	var sz := 1.0 + breath + _land_squash * 0.45
	var pitch := 0.0

	if _crouch_timer > 0.0:
		sx *= 1.14
		sy *= 0.78
		sz *= 1.10
		pitch = -0.14
	elif airborne:
		sx *= 0.88
		sy *= 1.18
		sz *= 1.12
		pitch = clampf(velocity.y * 0.075, -0.35, 0.42)
	elif mode == Mode.TONGUE_WINDUP:
		var q := clampf(_mode_timer / TONGUE_WINDUP_TIME, 0.0, 1.0)
		pitch = lerpf(0.0, 0.26, q)
		sx *= lerpf(1.0, 1.12, q)
		sy *= lerpf(1.0, 0.92, q)
	elif mode == Mode.TONGUE_EXTEND:
		pitch = -0.16
		sz *= 1.10
	elif mode == Mode.TONGUE_PULL:
		pitch = 0.34
		sy *= 0.92

	_body_root.scale = Vector3(sx, sy, sz)
	_body_root.rotation.x = pitch

	# Throat sac puff animation (dramatic inflate during TONGUE_WINDUP!)
	if _throat_sac != null:
		var sac_scale := Vector3(1.05, 0.78, 0.92)
		var sac_emit := 0.0
		if mode == Mode.TONGUE_WINDUP:
			var q := clampf(_mode_timer / TONGUE_WINDUP_TIME, 0.0, 1.0)
			var throb := sin(_mode_timer * 24.0) * 0.08 * q
			var puff := lerpf(1.0, 2.05, q) + throb
			sac_scale = Vector3(1.05 * puff, 0.88 * puff, 0.96 * puff)
			sac_emit = 0.32 * q
		elif mode == Mode.TONGUE_PULL:
			sac_scale = Vector3(1.35, 1.10, 1.25)
			sac_emit = 0.22
		else:
			var idle_puff := 1.0 + sin(_breath_phase * 1.4) * 0.10
			sac_scale = Vector3(1.05 * idle_puff, 0.78 * idle_puff, 0.92 * idle_puff)
		_throat_sac.scale = sac_scale
		if _throat_mat != null and _using_unique_mats:
			_throat_mat.set_shader_parameter("emission_strength", sac_emit)

	# Hind & front leg stretch during hops
	var hind_pitch := -0.78 if airborne else (0.28 if _crouch_timer > 0.0 else 0.0)
	if _hind_leg_l != null:
		_hind_leg_l.rotation.x = hind_pitch
	if _hind_leg_r != null:
		_hind_leg_r.rotation.x = hind_pitch
	var front_pitch := 0.45 if airborne else 0.0
	if _front_leg_l != null:
		_front_leg_l.rotation.x = front_pitch
	if _front_leg_r != null:
		_front_leg_r.rotation.x = front_pitch


func _step_replica(delta: float) -> void:
	_breath_phase += delta * 2.8
	_update_hit_flash(delta)
	_update_frost_visual(delta)
	if _replica_position.is_finite():
		global_position = global_position.lerp(_replica_position, clampf(delta * 12.0, 0.0, 1.0))
		rotation.y = lerp_angle(rotation.y, _replica_rotation, clampf(delta * 12.0, 0.0, 1.0))
	_update_visual_pose(delta)


func _hit_by_loose_item(body: Node) -> void:
	if body == null or mode == Mode.STONE or hp <= 0.0:
		return
	if body.has_method("get_impact_damage"):
		var dmg := float(body.get_impact_damage())
		if dmg > 0.0:
			take_damage(dmg, {"source": "投掷物", "direct": true})


func _shake(strength: float) -> void:
	if is_inside_tree():
		get_tree().call_group("impact_camera", "shake_impact_at", global_position, strength)


func take_damage(amount: float, context: Dictionary = {}) -> Dictionary:
	var res: Variant = InteractionResolver.apply_damage_points(self, amount, context)
	return res if res is Dictionary else {}


func apply_status_effect(effect_id: String, strength: float, context: Dictionary = {}) -> Dictionary:
	var res: Variant = InteractionResolver.resolve(self, {effect_id: strength}, context)
	return res if res is Dictionary else {}


func apply_knockback(impulse: Vector3) -> void:
	var network := _enemy_network()
	if mode == Mode.STONE or hp <= 0.0 or (network != null and network.is_replica()):
		return
	var horiz := Vector2(_knockback_velocity.x + impulse.x, _knockback_velocity.z + impulse.z)
	if horiz.length() > 13.5:
		horiz = horiz.normalized() * 13.5
	_knockback_velocity = Vector3(horiz.x, 0.0, horiz.y)
	if impulse.y > 1.5:
		velocity.y = clampf(maxf(velocity.y, impulse.y), 0.0, 6.2)
		_was_airborne = true


func get_interaction_responses(_context: Dictionary) -> Dictionary:
	if mode == Mode.STONE or hp <= 0.0:
		return {}
	return effects.get_responses().merged(InteractionResolver.RESTORATION_RESPONSES).merged(DAMAGE_RESPONSES)


func apply_interaction(accepted: Dictionary, context: Dictionary) -> Dictionary:
	if mode == Mode.STONE or hp <= 0.0:
		return {}
	var network := _enemy_network()
	if network != null and network.is_replica():
		network.forward_hit(self, accepted, context)
		for channel in DAMAGE_RESPONSES:
			if float(accepted.get(channel, 0.0)) > 0.0:
				if bool(context.get("direct", true)):
					_trigger_hit_flash()
					_shake(0.22)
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
			_shake(0.32)
		if network != null:
			network.mark_dead(self)
		_hide_tongue()
		_selectable(false)
		set_physics_process(false)
		if is_inside_tree():
			get_tree().call_group("world_particles", "harvest_chips", global_position + Vector3.UP * 0.25, Color("#4da858"), 5)
			get_tree().call_group("world_particles", "wet_splash", global_position + Vector3.UP * 0.35, 1.25, 1.3)
			get_tree().call_group("world_particles", "dust", global_position + Vector3.UP * 0.1, 0.85)
			HuntLoot.spawn(self, "frog", _rng)
			if _rng.randf() < 0.30:
				get_tree().call_group("world_loot_spawners", "spawn_burst_loot", "mat_extension_leaf", 1, global_position)
		queue_free()
	else:
		if direct_hit:
			_trigger_hit_flash()
			_shake(clampf(0.18 + loss * 0.005, 0.18, 0.30))
			# Startled frog immediately tries to hop away if hit up close
			if _target == null:
				_target = _find_nearest_hostile()
			if is_instance_valid(_target) and mode in [Mode.WANDER, Mode.COOLDOWN, Mode.TONGUE_WINDUP]:
				_enter(Mode.FLEE_HOP)
		if String(context.get("source", "")) != "燃烧":
			var hit_from: Variant = context.get("hit_from", Vector3.INF)
			var ref_pos: Vector3 = hit_from if hit_from is Vector3 and (hit_from as Vector3).is_finite() else Vector3.INF
			var eff_perception := _effective_perception()
			var attacker_dist := _flat(ref_pos - global_position).length() if ref_pos.is_finite() else INF
			if not is_instance_valid(_target) or attacker_dist > eff_perception:
				_blind_panic_timer = 5.0
				_blind_panic_retarget = _rng.randf_range(0.95, 1.25)
				_blind_panic_hint = _flat(ref_pos - global_position).normalized() if ref_pos.is_finite() else Vector3.ZERO
				_blind_panic_dir = _pick_blind_panic_dir(_blind_panic_hint)
				if mode == Mode.DORMANT or mode == Mode.COOLDOWN:
					_enter(Mode.WANDER)

	result["damaged"] = true
	result["tool_wear"] = 2.0
	return result


func tick_status_effects(dt: float) -> void:
	_flame_interval = maxf(0.0, _flame_interval - dt)
	var burning := effects.get_strength(StatusEffects.BURNING)
	if _flame_interval <= 0.0 and burning > 0.0 and hp > 0.0 and is_inside_tree():
		get_tree().call_group("world_particles", "actor_flames", global_position + Vector3.UP * 0.55, 0.48, burning)
		_flame_interval = 0.075
	var network := _enemy_network()
	if network == null or not network.is_replica():
		if hp > 0.0 and mode != Mode.STONE:
			var healed := effects.advance_recovery(dt) * MAX_HP
			if healed > 0.0 and hp < MAX_HP:
				hp = minf(MAX_HP, hp + healed)
				_update_hp_bar_visual()
		InteractionResolver.apply_damage_points(self, effects.tick(dt), {"source": "燃烧", "direct": false})


func _mode_label() -> String:
	match mode:
		Mode.WANDER, Mode.COOLDOWN:
			return "池边游荡"
		Mode.FLEE_HOP:
			return "受惊逃跳"
		Mode.TONGUE_WINDUP:
			return "蓄力吐舌"
		Mode.TONGUE_EXTEND, Mode.TONGUE_PULL, Mode.TONGUE_RETRACT:
			return "黏舌拽拉"
		Mode.STONE:
			return "石化"
	return "池边游荡"


func get_hover_info(detailed: bool) -> Dictionary:
	var body := "池塘大青蛙"
	if detailed:
		body = "状态：%s\n生命 %.0f / %.0f\n阵营：与水泡花同属池塘阵营\n靠近时会迅速跳走，保持中远距离则会吐出超长黏舌将目标拽飞，纯粹爱搞恶作剧的池塘原住民。" % [_mode_label(), hp, MAX_HP]
		body += "\n击败可得%s，偶尔还有延展叶。" % HuntLoot.describe("frog")
		var status := effects.describe()
		if not status.is_empty():
			body += "\n" + status
	return {"title": "大青蛙", "body": body, "accent": Color("#59c266")}


func petrify() -> void:
	if mode == Mode.STONE:
		return
	_ensure_unique_shell_materials()
	decay = 1.0
	for material in _shell_materials:
		material.set_shader_parameter("collapse_decay", decay)
	_enter(Mode.STONE)
	collision_layer = 2
	_selectable(false)
	_update_hp_bar_visual()
	remove_from_group("enemies")
	remove_from_group("collapse_enemies")
	set_physics_process(false)


func advance_collapse(dt: float, exposed: bool) -> void:
	var network := _enemy_network()
	if (network != null and network.is_replica()) or not exposed or mode == Mode.STONE or hp <= 0.0:
		return
	_ensure_unique_shell_materials()
	decay = minf(1.0, decay + dt / 7.0)
	for material in _shell_materials:
		material.set_shader_parameter("collapse_decay", decay)
	if decay >= 0.9999:
		petrify()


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
