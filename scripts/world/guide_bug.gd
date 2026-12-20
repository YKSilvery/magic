class_name GuideBug
extends CharacterBody3D

const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
const EcoFaction := preload("res://scripts/core/eco_faction.gd")
const WorldStimulus := preload("res://scripts/core/world_stimulus.gd")
const WaterPhysics := preload("res://scripts/world/water_physics.gd")
const WorldHPBar := preload("res://scripts/visual/world_hp_bar.gd")

enum Mode { DORMANT, WANDER, SCURRY, STARTLED_GUIDE, PERCH_AT_RESOURCE, STONE }

const MAX_HP := 25.0
const ACTIVE_RANGE := 26.0
const SLEEP_RANGE := 32.0
const DORMANT_CHECK_INTERVAL := 0.35
const STARTLE_RADIUS := 4.8
const PERCH_RESTARTLE_RADIUS := 4.2
const RESOURCE_SELF_EXCLUSION_RADIUS := 3.5
const RESOURCE_PLAYER_EXCLUSION_RADIUS := 4.5
const STIMULUS_RADIUS := 14.0
const SCENT_RADIUS := 12.0
const GUIDE_SEARCH_RADIUS := 42.0
const FLOCK_COHESION_RADIUS := 5.5
const FLOCK_SEPARATION_RADIUS := 0.72
const FLOCK_CONTAGION_RADIUS := 6.8
const PERCH_ARRIVAL_DIST := 2.0
const FLEE_SAFE_DIST := 11.5
const FLEE_NO_TARGET_TIME := 3.4
const FLEE_MAX_TIME := 16.0
const PERCH_MIN_TIME := 4.5
const PERCH_MAX_TIME := 7.0

const WANDER_HOME_RADIUS := 3.4
const SCURRY_SPEED := 2.35
const FLEE_SPEED := 4.25
const PERCH_ORBIT_SPEED := 1.85
const CALM_TURN_RATE := 6.5
const GUIDE_TURN_RATE := 5.5

const GUIDE_BLEND_START := 0.35
const GUIDE_BLEND_END := 1.45
const WEAVE_AMPLITUDE := 0.36
const DETOUR_CLEARANCE := 3.8
const DETOUR_MAX_THREAT_DIST := 8.5

const HIT_FLASH_DURATION := 0.14
const BODY_BASE_Y := 0.10
const BODY_HEIGHT := 0.30
const BODY_HALF_X := 0.20
const BODY_HALF_Z := 0.24
const WATER_RELATIVE_DENSITY := 0.78

const RARE_RESOURCE_IDS := [
	ResourceNode.GRAVITY_STONE, ResourceNode.PURIFICATION_LEAF,
	"mat_crystal",
	"mat_ancient_core",
	"mat_metal",
	"mat_parts",
	"extension_leaf",
	"mat_extension_leaf",
	"adhesive_fruit",
	"mat_adhesive_fruit",
	"mat_flame_petal",
	"mat_night_frost_fruit",
]

const DAMAGE_RESPONSES := {
	"impact": 1.0,
	"pick": 1.0,
	"cut": 1.0,
	InteractionResolver.DAMAGE_STRENGTH: 1.0,
}

static var _next_flock_id: int = 1
static var _shared_sphere: SphereMesh = null
static var _shared_box: BoxMesh = null
static var _shared_mats: Dictionary = {}

var effects := StatusEffects.new()
var gravity_motion := AlchemicalForces.GravityMotion.new()
var mode: Mode = Mode.DORMANT
var hp: float = MAX_HP
var decay: float = 0.0
var flock_id: int = 0

# Optional test/script override for additional candidate rare resource targets.
var extra_guide_targets: Array[Node3D] = []

var _home_local: Vector3 = Vector3.ZERO
var _heading: Vector3 = Vector3.FORWARD
var _current_speed: float = 0.0
var _state_timer: float = 0.0
var _flee_elapsed: float = 0.0
var _perch_grace: float = 0.0
var _scurry_target: Vector3 = Vector3.INF
var _threat_pos: Vector3 = Vector3.INF
var _threat_node: Node3D = null
var _guide_target: Node3D = null

var _weave_phase: float = 0.0
var _weave_freq: float = 4.2
var _detour_sign: float = 1.0
var _avoid_turn_sign: float = 1.0
var _perch_orbit_sign: float = 1.0
var _perch_orbit_radius: float = 1.35

var _walk_phase: float = 0.0
var _idle_phase: float = 0.0
var _lantern_pulse_phase: float = 0.0
var _hit_flash: float = 0.0
var _frost_visual: float = 0.0
var _knockback_airborne: bool = false
var _wet_drip_credit: float = 0.0
var _wet_world: Node = null
var _flame_interval: float = 0.0
var _is_setup: bool = false
var _dormant_timer: float = 0.0
var _sleep_check_timer: float = 0.5
var _startle_check_timer: float = 0.0
var _flock_steer_timer: float = 0.0
var _cached_flock_steer: Vector3 = Vector3.ZERO
var _using_unique_mats: bool = false
var _guiding_visual_active: bool = false
var _item_sensor: Area3D = null
var _mesh_slots: Array[Dictionary] = []

var _body_root: Node3D = null
var _antenna_l: Node3D = null
var _antenna_r: Node3D = null
var _lantern_pivot: Node3D = null
var _lantern_bulb: MeshInstance3D = null
var _lantern_halo: MeshInstance3D = null
var _lantern_mat: ShaderMaterial = null
var _lantern_halo_mat: ShaderMaterial = null
var _shell_materials: Array[ShaderMaterial] = []
var _legs: Array[Node3D] = []
var _leg_meta: Array[Dictionary] = []
var _hp_bar_mesh: MeshInstance3D = null
var _hp_bar_mat: ShaderMaterial = null

var _rng := RandomNumberGenerator.new()


static func spawn_flock(
	parent: Node3D,
	center: Vector3,
	count: int = -1,
	rng: RandomNumberGenerator = null
) -> Array:
	var local_rng := rng
	if local_rng == null:
		local_rng = RandomNumberGenerator.new()
		local_rng.randomize()
	var n := count if count > 0 else local_rng.randi_range(3, 5)
	var fid := _next_flock_id
	_next_flock_id += 1
	var spawned: Array = []
	var bug_script: GDScript = load("res://scripts/world/guide_bug.gd")
	var base_angle := local_rng.randf_range(0.0, TAU)
	for i in n:
		var bug: CharacterBody3D = bug_script.new()
		bug.name = "GuideBug_%d_%d" % [fid, i]
		var ang := base_angle + (TAU * float(i) / float(maxi(n, 1))) + local_rng.randf_range(-0.35, 0.35)
		var dist := local_rng.randf_range(0.5, 1.6)
		var offset := Vector3(cos(ang) * dist, 0.0, sin(ang) * dist)
		bug.position = center + offset
		if parent != null:
			parent.add_child(bug)
		bug.call("setup", center, fid)
		spawned.append(bug)
	return spawned


func setup(home: Vector3 = Vector3.INF, p_flock_id: int = 0) -> void:
	if _is_setup:
		if home.is_finite():
			_home_local = home
		if p_flock_id > 0:
			flock_id = p_flock_id
		return
	_is_setup = true

	EcoFaction.set_faction(self, EcoFaction.FAUNA)
	add_to_group("guide_bugs")
	add_to_group("creatures")
	add_to_group("enemies")
	add_to_group("collapse_enemies")
	add_to_group("interactables")

	collision_layer = 2 | 16 | 128
	collision_mask = 1 | 2
	floor_snap_length = 0.30

	flock_id = p_flock_id
	_home_local = home if home.is_finite() else position
	_rng.seed = hash(position) ^ hash(p_flock_id) ^ 0x47554944
	var init_yaw := _rng.randf_range(0.0, TAU)
	_heading = Vector3(cos(init_yaw), 0.0, sin(init_yaw)).normalized()
	rotation.y = _yaw_from_dir(_heading)
	_lantern_pulse_phase = _rng.randf_range(0.0, TAU)
	_weave_phase = _rng.randf_range(0.0, TAU)
	_weave_freq = _rng.randf_range(3.6, 5.0)
	_avoid_turn_sign = 1.0 if _rng.randf() < 0.5 else -1.0
	_perch_orbit_sign = 1.0 if _rng.randf() < 0.5 else -1.0

	var col := CollisionShape3D.new()
	col.name = "BodyCollider"
	var box := BoxShape3D.new()
	# Generous enough for reliable cursor hover & selection at 512x288 while keeping footprint compact.
	box.size = Vector3(BODY_HALF_X * 2.0, BODY_HEIGHT, BODY_HALF_Z * 2.0)
	col.shape = box
	col.position.y = BODY_HEIGHT * 0.5
	add_child(col)

	_build_visuals()
	_build_hp_bar()

	_item_sensor = Area3D.new()
	_item_sensor.name = "ItemTouchSensor"
	_item_sensor.collision_layer = 0
	_item_sensor.collision_mask = 8
	_item_sensor.monitoring = false
	_item_sensor.monitorable = false
	var touch := CollisionShape3D.new()
	var envelope := BoxShape3D.new()
	envelope.size = Vector3(0.56, 0.44, 0.62)
	touch.shape = envelope
	touch.position.y = 0.22
	_item_sensor.add_child(touch)
	_item_sensor.body_entered.connect(_hit_by_loose_item)
	add_child(_item_sensor)

	_enter(Mode.DORMANT)
	_dormant_timer = _rng.randf_range(0.02, 0.25)


static func _get_shared_sphere() -> SphereMesh:
	if _shared_sphere == null:
		_shared_sphere = SphereMesh.new()
		_shared_sphere.radius = 1.0
		_shared_sphere.height = 2.0
		_shared_sphere.radial_segments = 10
		_shared_sphere.rings = 5
	return _shared_sphere


static func _get_shared_box() -> BoxMesh:
	if _shared_box == null:
		_shared_box = BoxMesh.new()
		_shared_box.size = Vector3.ONE
	return _shared_box


static func _get_shared_mats() -> Dictionary:
	if _shared_mats.is_empty():
		_shared_mats = {
			"carapace": ItemMeshBuilder.make_toon_material(Color("#e8c468"), Color.BLACK, 0.0, 0.0, 0.14),
			"carapace_mark": ItemMeshBuilder.make_toon_material(Color("#544032"), Color.BLACK, 0.0, 0.0, 0.10),
			"chitin": ItemMeshBuilder.make_toon_material(Color("#362b23"), Color.BLACK, 0.0, 0.0, 0.08),
			"eye": ItemMeshBuilder.make_toon_material(Color("#201a16"), Color.BLACK, 0.0, 0.12, 0.06),
			"lantern_calm": ItemMeshBuilder.make_toon_material(Color("#9ef7ff"), Color("#9ef7ff"), 0.95, 0.0, 0.25),
			"lantern_guide": ItemMeshBuilder.make_toon_material(Color("#c4fc9d"), Color("#c4fc9d"), 3.2, 0.0, 0.25),
			"halo_calm": ItemMeshBuilder.make_toon_alpha_material(Color(0.62, 0.97, 1.0, 0.18), Color("#9ef7ff"), 0.7, 0.0, 0.15),
			"halo_guide": ItemMeshBuilder.make_toon_alpha_material(Color(0.84, 1.0, 0.48, 0.42), Color("#d8ff72"), 2.2, 0.0, 0.15),
		}
	return _shared_mats


func _ensure_unique_shell_materials() -> void:
	if _using_unique_mats:
		return
	_using_unique_mats = true
	var cloned: Dictionary = {}
	_shell_materials.clear()
	for slot in _mesh_slots:
		var mi := slot["mesh"] as MeshInstance3D
		var key := String(slot["key"])
		if not is_instance_valid(mi):
			continue
		if not cloned.has(key):
			var mat := (mi.material_override as ShaderMaterial).duplicate() as ShaderMaterial
			cloned[key] = mat
			_shell_materials.append(mat)
		mi.material_override = cloned[key] as ShaderMaterial
	if cloned.has("lantern"):
		_lantern_mat = cloned["lantern"] as ShaderMaterial


func _build_visuals() -> void:
	var mats := _get_shared_mats()
	var carapace: ShaderMaterial = mats["carapace"]
	var carapace_mark: ShaderMaterial = mats["carapace_mark"]
	var chitin: ShaderMaterial = mats["chitin"]
	var eye_mat: ShaderMaterial = mats["eye"]
	_lantern_mat = mats["lantern_calm"]
	_lantern_halo_mat = mats["halo_calm"]
	_shell_materials = []
	_mesh_slots.clear()

	_body_root = Node3D.new()
	_body_root.name = "BodyRoot"
	_body_root.position = Vector3(0.0, BODY_BASE_Y, 0.0)
	add_child(_body_root)

	# Plump oval carapace (~0.32m long, warm amber/cream-gold). Only main carapace casts shadow.
	_add_sphere(_body_root, Vector3(0.0, 0.06, 0.015), Vector3(0.132, 0.092, 0.158), carapace, "carapace", true)
	# Dark slate-brown dorsal markings for silhouette readability at 512x288.
	_add_box(_body_root, Vector3(0.0, 0.142, 0.02), Vector3(0.032, 0.018, 0.235), carapace_mark, "carapace_mark", false)
	_add_box(_body_root, Vector3(0.0, 0.088, -0.025), Vector3(0.245, 0.024, 0.038), carapace_mark, "carapace_mark", false)
	_add_box(_body_root, Vector3(0.0, 0.084, 0.075), Vector3(0.215, 0.022, 0.032), carapace_mark, "carapace_mark", false)

	# Cute compact head.
	_add_sphere(_body_root, Vector3(0.0, 0.036, -0.142), Vector3(0.072, 0.056, 0.062), chitin, "chitin", false)
	for side in [-1.0, 1.0]:
		_add_sphere(_body_root, Vector3(side * 0.044, 0.052, -0.184), Vector3(0.022, 0.022, 0.022), eye_mat, "eye", false)

	# Two tiny bobbing antennae.
	_antenna_l = _build_antenna(-1.0, chitin, carapace)
	_antenna_r = _build_antenna(1.0, chitin, carapace)
	_body_root.add_child(_antenna_l)
	_body_root.add_child(_antenna_r)

	# Glowing tail lantern / spore-bulb mounted on rear abdomen.
	_lantern_pivot = Node3D.new()
	_lantern_pivot.name = "TailLantern"
	_lantern_pivot.position = Vector3(0.0, 0.062, 0.165)
	_body_root.add_child(_lantern_pivot)
	_add_box(_lantern_pivot, Vector3(0.0, 0.008, 0.022), Vector3(0.028, 0.024, 0.048), chitin, "chitin", false)
	_lantern_bulb = _add_sphere(_lantern_pivot, Vector3(0.0, 0.018, 0.066), Vector3(0.054, 0.048, 0.064), _lantern_mat, "lantern", false)
	_lantern_halo = _add_sphere(_lantern_pivot, Vector3(0.0, 0.018, 0.066), Vector3(0.084, 0.076, 0.096), _lantern_halo_mat, "", false)

	# 6 fast-scurrying tiny legs (alternating insect tripod gait).
	_legs.clear()
	_leg_meta.clear()
	var leg_z := [-0.085, 0.015, 0.105]
	var pair_wave := [0.0, 0.35, 0.70]
	for idx in leg_z.size():
		for side_idx in 2:
			var side := -1.0 if side_idx == 0 else 1.0
			var leg_pivot := Node3D.new()
			var base_pos := Vector3(side * 0.115, 0.012, leg_z[idx])
			leg_pivot.position = base_pos
			_body_root.add_child(leg_pivot)
			var femur := _add_box(leg_pivot, Vector3(side * 0.042, 0.006, 0.0), Vector3(0.084, 0.024, 0.024), chitin, "chitin", false)
			femur.rotation.z = side * 0.26
			var tibia := _add_box(leg_pivot, Vector3(side * 0.082, -0.048, 0.0), Vector3(0.024, 0.098, 0.024), chitin, "chitin", false)
			tibia.rotation.z = side * 0.16
			_legs.append(leg_pivot)
			var tripod_b := ((idx + side_idx) % 2) == 1
			_leg_meta.append({
				"node": leg_pivot,
				"side": side,
				"pair": idx,
				"phase": (PI if tripod_b else 0.0) + pair_wave[idx],
				"base_pos": base_pos,
			})


func _build_antenna(side: float, stalk_mat: Material, tip_mat: Material) -> Node3D:
	var pivot := Node3D.new()
	pivot.position = Vector3(side * 0.036, 0.068, -0.175)
	var stalk := _add_box(pivot, Vector3(side * 0.018, 0.028, -0.044), Vector3(0.016, 0.016, 0.096), stalk_mat, "chitin", false)
	stalk.rotation.x = 0.48
	stalk.rotation.y = side * 0.30
	_add_sphere(pivot, Vector3(side * 0.034, 0.056, -0.088), Vector3(0.018, 0.018, 0.018), tip_mat, "carapace", false)
	return pivot


func _add_sphere(
	parent: Node3D,
	pos: Vector3,
	radii: Vector3,
	material: Material,
	mat_key: String = "",
	casts_shadow: bool = false
) -> MeshInstance3D:
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.mesh = _get_shared_sphere()
	mesh_inst.scale = radii
	mesh_inst.position = pos
	mesh_inst.material_override = material
	mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if casts_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mesh_inst)
	if not mat_key.is_empty():
		_mesh_slots.append({"mesh": mesh_inst, "key": mat_key})
	return mesh_inst


func _add_box(
	parent: Node3D,
	pos: Vector3,
	size: Vector3,
	material: Material,
	mat_key: String = "",
	casts_shadow: bool = false
) -> MeshInstance3D:
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.mesh = _get_shared_box()
	mesh_inst.scale = size
	mesh_inst.position = pos
	mesh_inst.material_override = material
	mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if casts_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mesh_inst)
	if not mat_key.is_empty():
		_mesh_slots.append({"mesh": mesh_inst, "key": mat_key})
	return mesh_inst


func _build_hp_bar() -> void:
	var bar := WorldHPBar.attach(self, Vector3(0.0, BODY_HEIGHT + 0.34, 0.0))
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


func _set_home_world(world_pos: Vector3) -> void:
	var parent := get_parent()
	if parent is Node3D:
		_home_local = parent.to_local(world_pos)
	else:
		_home_local = world_pos


func _set_lantern_visual_state(guiding: bool) -> void:
	if _guiding_visual_active == guiding and _lantern_mat != null:
		return
	_guiding_visual_active = guiding
	var mats := _get_shared_mats()
	if _using_unique_mats and _lantern_mat != null:
		var col := Color("#c4fc9d") if guiding else Color("#9ef7ff")
		_lantern_mat.set_shader_parameter("albedo_color", col)
		_lantern_mat.set_shader_parameter("emission_color", col)
		_lantern_mat.set_shader_parameter("emission_strength", 3.2 if guiding else 0.95)
	else:
		_lantern_mat = mats["lantern_guide"] if guiding else mats["lantern_calm"]
		if _lantern_bulb != null:
			_lantern_bulb.material_override = _lantern_mat
	_lantern_halo_mat = mats["halo_guide"] if guiding else mats["halo_calm"]
	if _lantern_halo != null:
		_lantern_halo.material_override = _lantern_halo_mat


func _enter(next: Mode) -> void:
	mode = next
	if _item_sensor != null:
		_item_sensor.monitoring = next != Mode.DORMANT and next != Mode.STONE
	match next:
		Mode.DORMANT:
			velocity = Vector3.ZERO
			_current_speed = 0.0
			_dormant_timer = DORMANT_CHECK_INTERVAL
			_set_lantern_visual_state(false)
		Mode.WANDER:
			_state_timer = _rng.randf_range(0.45, 1.35)
			_scurry_target = Vector3.INF
			_set_lantern_visual_state(false)
		Mode.SCURRY:
			_state_timer = _rng.randf_range(0.85, 1.95)
			_pick_scurry_target()
			_set_lantern_visual_state(false)
		Mode.STARTLED_GUIDE:
			_flee_elapsed = 0.0
			_state_timer = FLEE_MAX_TIME
			_weave_phase = _rng.randf_range(0.0, TAU)
			_weave_freq = _rng.randf_range(3.8, 5.2)
			_choose_detour_sign()
			_set_lantern_visual_state(true)
		Mode.PERCH_AT_RESOURCE:
			_state_timer = _rng.randf_range(PERCH_MIN_TIME, PERCH_MAX_TIME)
			_perch_grace = 0.45
			_perch_orbit_radius = _rng.randf_range(1.15, 1.75)
			_set_lantern_visual_state(true)
			if is_instance_valid(_guide_target):
				_set_home_world(_guide_target.global_position)
		Mode.STONE:
			velocity = Vector3.ZERO
			_current_speed = 0.0
			_set_lantern_visual_state(false)
			_update_hp_bar_visual()


func startle_from(threat_pos: Vector3, threat_node: Node3D = null, propagate_to_flock: bool = true) -> void:
	if mode == Mode.STONE or hp <= 0.0:
		return
	var prev_target: Node3D = _guide_target if mode == Mode.PERCH_AT_RESOURCE else null
	_threat_pos = threat_pos
	_threat_node = threat_node
	_guide_target = find_nearest_rare_resource(prev_target, threat_pos)
	if mode != Mode.STARTLED_GUIDE:
		_enter(Mode.STARTLED_GUIDE)
	else:
		# Already guiding: refresh threat position without resetting smooth blend progress abruptly.
		_state_timer = maxf(_state_timer, 6.0)
	if propagate_to_flock and flock_id > 0 and is_inside_tree():
		_notify_flock_startled(threat_pos, threat_node, _guide_target)


func on_flockmate_startled(threat_pos: Vector3, threat_node: Node3D, shared_target: Node3D = null) -> void:
	if mode == Mode.STONE or hp <= 0.0 or mode == Mode.STARTLED_GUIDE:
		return
	var prev_target: Node3D = _guide_target if mode == Mode.PERCH_AT_RESOURCE else null
	_threat_pos = threat_pos
	_threat_node = threat_node
	if is_instance_valid(shared_target) and _is_valid_rare_target(shared_target) and _is_guide_candidate_allowed(shared_target, prev_target, threat_pos):
		_guide_target = shared_target
	else:
		_guide_target = find_nearest_rare_resource(prev_target, threat_pos)
	_enter(Mode.STARTLED_GUIDE)


func _notify_flock_startled(threat_pos: Vector3, threat_node: Node3D, shared_target: Node3D) -> void:
	for node in get_tree().get_nodes_in_group("guide_bugs"):
		if node == self or not is_instance_valid(node) or node.get_script() != get_script():
			continue
		if int(node.get("flock_id")) != flock_id or int(node.get("mode")) == Mode.STONE or int(node.get("mode")) == Mode.STARTLED_GUIDE:
			continue
		if global_position.distance_to((node as Node3D).global_position) <= FLOCK_CONTAGION_RADIUS:
			node.call("on_flockmate_startled", threat_pos, threat_node, shared_target)


func _choose_detour_sign() -> void:
	if not is_instance_valid(_guide_target) or not _threat_pos.is_finite():
		_detour_sign = 1.0 if _rng.randf() < 0.5 else -1.0
		return
	var away := _flat(global_position - _threat_pos)
	var to_res := _flat(_guide_target.global_position - global_position)
	if away.length_squared() < 0.0001 or to_res.length_squared() < 0.0001:
		_detour_sign = 1.0 if _rng.randf() < 0.5 else -1.0
		return
	var cross_y := away.normalized().cross(to_res.normalized()).y
	if absf(cross_y) > 0.12:
		_detour_sign = 1.0 if cross_y >= 0.0 else -1.0
	else:
		_detour_sign = 1.0 if _rng.randf() < 0.5 else -1.0


func _prop_is_true(node: Node, prop: StringName) -> bool:
	return node.get(prop) == true


func _is_guide_candidate_allowed(node: Node3D, exclude_node: Node3D, threat_pos: Vector3) -> bool:
	if node == exclude_node:
		return false
	var cand_pos := node.global_position
	if _flat(cand_pos - global_position).length() < RESOURCE_SELF_EXCLUSION_RADIUS:
		return false
	if threat_pos.is_finite() and _flat(cand_pos - threat_pos).length() < RESOURCE_PLAYER_EXCLUSION_RADIUS:
		return false
	return true


func find_nearest_rare_resource(exclude_node: Node3D = null, threat_pos: Vector3 = Vector3.INF) -> Node3D:
	if not is_inside_tree():
		return null
	var tree := get_tree()
	var origin := global_position
	var max_d2 := GUIDE_SEARCH_RADIUS * GUIDE_SEARCH_RADIUS

	var best_tier := 999
	var best_d2 := INF
	var best_node: Node3D = null

	# Tier 1: Unopened TreasureChest
	for node in tree.get_nodes_in_group("treasure_chests"):
		if not (node is Node3D) or not _is_valid_chest(node) or not _is_guide_candidate_allowed(node as Node3D, exclude_node, threat_pos):
			continue
		var d2 := origin.distance_squared_to((node as Node3D).global_position)
		if d2 <= max_d2 and (1 < best_tier or (1 == best_tier and d2 < best_d2)):
			best_tier = 1
			best_d2 = d2
			best_node = node as Node3D

	# Tier 2: CognitionAltar / SmallRuinPOI
	if best_tier > 2:
		for grp in ["cognition_altars", "small_ruin_poi"]:
			for node in tree.get_nodes_in_group(grp):
				if not (node is Node3D) or not _is_valid_poi(node) or not _is_guide_candidate_allowed(node as Node3D, exclude_node, threat_pos):
					continue
				var d2 := origin.distance_squared_to((node as Node3D).global_position)
				if d2 <= max_d2 and (2 < best_tier or (2 == best_tier and d2 < best_d2)):
					best_tier = 2
					best_d2 = d2
					best_node = node as Node3D

	for node in tree.get_nodes_in_group("resource_nodes"):
		if not (node is Node3D) or not _is_valid_resource_node(node) or not _is_guide_candidate_allowed(node as Node3D, exclude_node, threat_pos):
			continue
		var tier := 3
		if not _is_rare_resource_node(node):
			continue
		if tier > best_tier:
			continue
		var d2 := origin.distance_squared_to((node as Node3D).global_position)
		if d2 <= max_d2 and (tier < best_tier or (tier == best_tier and d2 < best_d2)):
			best_tier = tier
			best_d2 = d2
			best_node = node as Node3D

	# Optional extra injected targets (for custom world hooks or tests).
	for node in extra_guide_targets:
		if not is_instance_valid(node) or not _is_valid_rare_target(node) or not _is_guide_candidate_allowed(node, exclude_node, threat_pos):
			continue
		var tier := _classify_target_tier(node)
		if tier > best_tier:
			continue
		var d2 := origin.distance_squared_to(node.global_position)
		if d2 <= max_d2 and (tier < best_tier or (tier == best_tier and d2 < best_d2)):
			best_tier = tier
			best_d2 = d2
			best_node = node

	return best_node


func _classify_target_tier(node: Node) -> int:
	if node.is_in_group("treasure_chests"):
		return 1
	if node.is_in_group("cognition_altars") or node.is_in_group("small_ruin_poi"):
		return 2
	return 3


func _is_valid_chest(node: Node) -> bool:
	if not is_instance_valid(node) or not node.is_inside_tree():
		return false
	if node is Node3D and not (node as Node3D).visible:
		return false
	if _prop_is_true(node, &"is_open"):
		return false
	if _prop_is_true(node, &"is_collapsed_disabled"):
		return false
	return true


func _is_valid_poi(node: Node) -> bool:
	if not is_instance_valid(node) or not node.is_inside_tree():
		return false
	if node is Node3D and not (node as Node3D).visible:
		return false
	if _prop_is_true(node, &"is_collapsed_disabled"):
		return false
	return true


func _is_valid_resource_node(node: Node) -> bool:
	if not is_instance_valid(node) or not node.is_inside_tree():
		return false
	if node is Node3D and not (node as Node3D).visible:
		return false
	if _prop_is_true(node, &"is_collapsed_disabled"):
		return false
	if node.has_method("is_harvestable"):
		return bool(node.call("is_harvestable"))
	var rem: Variant = node.get("remaining_yield")
	if rem != null and int(rem) <= 0:
		return false
	return true


func _is_rare_resource_node(node: Node) -> bool:
	var raw_id: Variant = node.get("item_id")
	return raw_id != null and str(raw_id) in RARE_RESOURCE_IDS


func _is_valid_rare_target(node: Node) -> bool:
	if not is_instance_valid(node) or not node.is_inside_tree():
		return false
	if node.is_in_group("treasure_chests"):
		return _is_valid_chest(node)
	if node.is_in_group("cognition_altars") or node.is_in_group("small_ruin_poi"):
		return _is_valid_poi(node)
	if node.is_in_group("resource_nodes"):
		return _is_valid_resource_node(node) and _is_rare_resource_node(node)
	if node is Node3D and not (node as Node3D).visible:
		return false
	if _prop_is_true(node, &"is_open") or _prop_is_true(node, &"is_collapsed_disabled"):
		return false
	return true


func _find_nearest_player() -> Node3D:
	if not is_inside_tree():
		return null
	var best_node: Node3D = null
	var best_d2 := INF
	var local_player := get_tree().get_first_node_in_group("player") as Node3D
	if is_instance_valid(local_player):
		var alive := true
		if local_player is PlayerController and local_player.slime_stats != null and local_player.slime_stats.is_dead:
			alive = false
		if alive:
			best_node = local_player
			best_d2 = global_position.distance_squared_to(local_player.global_position)
	for candidate in get_tree().get_nodes_in_group("network_players"):
		if not is_instance_valid(candidate) or not (candidate is Node3D) or not (candidate as Node3D).visible:
			continue
		var d2 := global_position.distance_squared_to((candidate as Node3D).global_position)
		if d2 < best_d2:
			best_d2 = d2
			best_node = candidate as Node3D
	return best_node


func _check_startle_triggers(radius_override: float = -1.0) -> bool:
	var startle_r := radius_override if radius_override > 0.0 else STARTLE_RADIUS
	var player := _find_nearest_player()
	if is_instance_valid(player):
		var dist := _flat(player.global_position - global_position).length()
		if dist <= startle_r:
			startle_from(player.global_position, player, true)
			return true
	var stim := WorldStimulus.nearest(global_position, STIMULUS_RADIUS, [WorldStimulus.SOUND, WorldStimulus.HAZARD])
	if not stim.is_empty():
		var raw_src: Variant = stim.get("source", null)
		var src: Node3D = raw_src as Node3D if (is_instance_valid(raw_src) and raw_src is Node3D) else null
		startle_from(stim["position"] as Vector3, src, true)
		return true
	return false


func _flock_steering() -> Vector3:
	if flock_id <= 0 or not is_inside_tree():
		return Vector3.ZERO
	var cohesion_sum := Vector3.ZERO
	var cohesion_count := 0
	var separation := Vector3.ZERO
	for node in get_tree().get_nodes_in_group("guide_bugs"):
		if node == self or not is_instance_valid(node) or node.get_script() != get_script():
			continue
		if int(node.get("flock_id")) != flock_id or int(node.get("mode")) == Mode.STONE:
			continue
		var mate_pos := (node as Node3D).global_position
		var diff := _flat(mate_pos - global_position)
		var dist := diff.length()
		if dist < 0.001 or dist > FLOCK_COHESION_RADIUS:
			continue
		cohesion_sum += mate_pos
		cohesion_count += 1
		if dist < FLOCK_SEPARATION_RADIUS:
			separation -= (diff / dist) * ((FLOCK_SEPARATION_RADIUS - dist) / FLOCK_SEPARATION_RADIUS)
	var steer := separation * 1.45
	if cohesion_count > 0:
		var center := cohesion_sum / float(cohesion_count)
		var to_center := _flat(center - global_position)
		if to_center.length() > 1.35:
			steer += to_center.normalized() * 0.45
	return steer


func _pick_scurry_target() -> void:
	var scent := WorldStimulus.nearest(global_position, SCENT_RADIUS, [WorldStimulus.SCENT])
	if not scent.is_empty():
		var scent_pos := scent["position"] as Vector3
		var to_scent := _flat(scent_pos - global_position)
		var dist := to_scent.length()
		if dist > 0.75:
			var step_dist := minf(dist - 0.5, _rng.randf_range(1.4, 2.8))
			var cand := global_position + to_scent.normalized() * step_dist
			if not _is_water_at(cand):
				_scurry_target = cand
				return
	var home := _home_world()
	for _attempt in 8:
		var ang := _rng.randf_range(0.0, TAU)
		var r := _rng.randf_range(0.8, WANDER_HOME_RADIUS)
		var cand := home + Vector3(cos(ang) * r, 0.0, sin(ang) * r)
		if not _is_water_at(cand) and not _is_water_at(global_position.lerp(cand, 0.5)):
			_scurry_target = cand
			return
	_scurry_target = home


func _compute_guide_desired_dir() -> Vector3:
	var active_threat := _threat_pos
	if is_instance_valid(_threat_node) and _threat_node.is_inside_tree():
		active_threat = _threat_node.global_position
		_threat_pos = active_threat

	var away_vec := _flat(global_position - active_threat) if active_threat.is_finite() else _heading
	var away_dir := away_vec.normalized() if away_vec.length_squared() > 0.0001 else _heading

	var has_target := is_instance_valid(_guide_target) and _is_valid_rare_target(_guide_target)
	if not has_target:
		# Gentle organic weave while fleeing away from threat.
		var weave_only := sin(_flee_elapsed * _weave_freq + _weave_phase) * (WEAVE_AMPLITUDE * 0.85)
		return away_dir.rotated(Vector3.UP, weave_only).normalized()

	var to_res_vec := _flat(_guide_target.global_position - global_position)
	var res_dist := to_res_vec.length()
	var to_res_dir := to_res_vec / maxf(res_dist, 0.001)

	# Smoothly curve around the player/threat if it lies between the bug and the rare resource.
	var guided_dir := to_res_dir
	if active_threat.is_finite():
		var bug_to_threat := _flat(active_threat - global_position)
		var threat_dist := bug_to_threat.length()
		var along := bug_to_threat.dot(to_res_dir)
		if along > -0.4 and along < res_dist and threat_dist < DETOUR_MAX_THREAT_DIST:
			var perp_vec := bug_to_threat - to_res_dir * along
			var perp_dist := perp_vec.length()
			if perp_dist < DETOUR_CLEARANCE:
				var clearance_ratio := 1.0 - clampf(perp_dist / DETOUR_CLEARANCE, 0.0, 1.0)
				var proximity_ratio := 1.0 - clampf(threat_dist / DETOUR_MAX_THREAT_DIST, 0.0, 1.0)
				var side_vec := Vector3(-to_res_dir.z, 0.0, to_res_dir.x) * _detour_sign
				var detour_strength := clearance_ratio * (0.65 + 0.85 * proximity_ratio)
				guided_dir = (to_res_dir + side_vec * detour_strength).normalized()

	# Smooth angular blend from 100% away_dir -> guided_dir over GUIDE_BLEND_START..GUIDE_BLEND_END.
	var guide_blend := smoothstep(GUIDE_BLEND_START, GUIDE_BLEND_END, _flee_elapsed)
	var raw_angle := away_dir.signed_angle_to(guided_dir, Vector3.UP)
	if absf(raw_angle) > PI * 0.80:
		raw_angle = _detour_sign * absf(raw_angle)
	var blended_dir := away_dir.rotated(Vector3.UP, raw_angle * guide_blend).normalized()

	# Organic perpendicular weave that tapers cleanly to zero as the bug approaches the resource.
	var dist_taper := clampf((res_dist - PERCH_ARRIVAL_DIST) / 4.5, 0.0, 1.0)
	var weave_angle := sin(_flee_elapsed * _weave_freq + _weave_phase) * WEAVE_AMPLITUDE * dist_taper
	var final_dir := blended_dir.rotated(Vector3.UP, weave_angle)

	# Keep flockmates loosely spaced while fleeing together.
	var flock_sep := _flock_steering() * 0.22
	if flock_sep.length_squared() > 0.0001:
		final_dir = (final_dir + flock_sep).normalized()
	return final_dir.normalized()


func _steer_heading(desired_dir: Vector3, turn_rate: float, delta: float) -> void:
	if desired_dir.length_squared() <= 0.0001:
		return
	var target_dir := desired_dir.normalized()
	var diff_angle := _heading.signed_angle_to(target_dir, Vector3.UP)
	var max_step := turn_rate * delta
	_heading = _heading.rotated(Vector3.UP, clampf(diff_angle, -max_step, max_step)).normalized()
	rotation.y = _yaw_from_dir(_heading)


func _physics_process(delta: float) -> void:
	if not _is_setup:
		return
	_update_hit_flash(delta)
	_update_frost_visual(delta)
	if mode == Mode.STONE or hp <= 0.0:
		return

	AlchemicalForces.emit_actor_gravity(self, effects.get_strength("gravity"), delta)
	if mode == Mode.DORMANT:
		if not gravity_motion.impulse.is_zero_approx():
			velocity.x = 0.0
			velocity.z = 0.0
			_ground_move(delta)
		# Fast O(1) wakeup check for active sound/hazard stimuli (skips immediately when bus is empty).
		if not WorldStimulus._entries.is_empty():
			var stim := WorldStimulus.nearest(global_position, STIMULUS_RADIUS, [WorldStimulus.SOUND, WorldStimulus.HAZARD])
			if not stim.is_empty():
				var raw_src: Variant = stim.get("source", null)
				var src: Node3D = raw_src as Node3D if (is_instance_valid(raw_src) and raw_src is Node3D) else null
				startle_from(stim["position"] as Vector3, src, true)
				return
		_dormant_timer -= delta
		if _dormant_timer > 0.0:
			return
		_dormant_timer = DORMANT_CHECK_INTERVAL
		var near_player := _find_nearest_player()
		if is_instance_valid(near_player):
			var d := _flat(near_player.global_position - global_position).length()
			if d <= STARTLE_RADIUS:
				startle_from(near_player.global_position, near_player, true)
			elif d <= ACTIVE_RANGE:
				_enter(Mode.WANDER)
		return

	# Periodically sleep again when no player is nearby (outside active guiding).
	_sleep_check_timer -= delta
	if _sleep_check_timer <= 0.0:
		_sleep_check_timer = 0.55
		if mode == Mode.WANDER or mode == Mode.SCURRY:
			var p := _find_nearest_player()
			if not is_instance_valid(p) or _flat(p.global_position - global_position).length() > SLEEP_RANGE:
				_enter(Mode.DORMANT)
				return

	_update_wetness(delta)
	if effects.is_paralyzed():
		_current_speed = 0.0
		velocity.x = 0.0
		velocity.z = 0.0
		_ground_move(delta)
		_animate_body(delta, 0.0)
		return
	var agility := (1.0 - decay) * effects.get_movement_multiplier()
	_startle_check_timer -= delta

	match mode:
		Mode.WANDER:
			var startled := false
			if _startle_check_timer <= 0.0:
				_startle_check_timer = 0.10
				startled = _check_startle_triggers()
			if not startled:
				_state_timer -= delta * (1.0 - decay)
				_current_speed = lerpf(_current_speed, 0.0, minf(1.0, delta * 9.0))
				velocity.x = _heading.x * _current_speed
				velocity.z = _heading.z * _current_speed
				if _state_timer <= 0.0:
					_enter(Mode.SCURRY)

		Mode.SCURRY:
			var startled := false
			if _startle_check_timer <= 0.0:
				_startle_check_timer = 0.10
				startled = _check_startle_triggers()
			if not startled:
				_state_timer -= delta * (1.0 - decay)
				var to_goal := _flat(_scurry_target - global_position) if _scurry_target.is_finite() else Vector3.ZERO
				var goal_dist := to_goal.length()
				if goal_dist <= 0.35 or _state_timer <= 0.0:
					_enter(Mode.WANDER)
				else:
					var desired := to_goal / goal_dist
					_flock_steer_timer -= delta
					if _flock_steer_timer <= 0.0:
						_flock_steer_timer = 0.18
						_cached_flock_steer = _flock_steering()
					if _cached_flock_steer.length_squared() > 0.0001:
						desired = (desired + _cached_flock_steer * 0.55).normalized()
					desired = _steer_avoid_water(desired, 1.1)
					if desired.length_squared() > 0.0001:
						_steer_heading(desired, CALM_TURN_RATE, delta)
						var target_spd := SCURRY_SPEED * agility * clampf(goal_dist / 0.8, 0.35, 1.0)
						_current_speed = lerpf(_current_speed, target_spd, minf(1.0, delta * 8.0))
					else:
						_current_speed = lerpf(_current_speed, 0.0, minf(1.0, delta * 8.0))
						_enter(Mode.WANDER)
					velocity.x = _heading.x * _current_speed
					velocity.z = _heading.z * _current_speed

		Mode.STARTLED_GUIDE:
			_flee_elapsed += delta
			_state_timer -= delta * (1.0 - decay)

			var active_threat := _threat_pos
			if is_instance_valid(_threat_node) and _threat_node.is_inside_tree():
				active_threat = _threat_node.global_position

			# Re-acquire rare resource if previous one was depleted/opened mid-flight,
			# or if the player is already standing right on top of it.
			if _guide_target != null and not _is_valid_rare_target(_guide_target):
				_guide_target = find_nearest_rare_resource(_guide_target, active_threat)
			elif is_instance_valid(_guide_target) and active_threat.is_finite() and _flat(_guide_target.global_position - active_threat).length() < PERCH_RESTARTLE_RADIUS:
				_guide_target = find_nearest_rare_resource(_guide_target, active_threat)

			var has_target := is_instance_valid(_guide_target) and _is_valid_rare_target(_guide_target)
			var res_dist := _flat(_guide_target.global_position - global_position).length() if has_target else INF

			if has_target and _flee_elapsed >= 0.45 and res_dist <= PERCH_ARRIVAL_DIST:
				_enter(Mode.PERCH_AT_RESOURCE)
			elif not has_target and (_flee_elapsed >= FLEE_NO_TARGET_TIME or (active_threat.is_finite() and _flat(global_position - active_threat).length() >= FLEE_SAFE_DIST)):
				_set_home_world(global_position)
				_enter(Mode.WANDER)
			elif _state_timer <= 0.0:
				_set_home_world(global_position)
				_enter(Mode.WANDER)
			else:
				var desired := _compute_guide_desired_dir()
				desired = _steer_avoid_water(desired, 1.35)
				if desired.length_squared() > 0.0001:
					_steer_heading(desired, GUIDE_TURN_RATE, delta)
				var approach_factor := clampf((res_dist - 0.6) / 2.2, 0.55, 1.0) if has_target else 1.0
				var target_spd := FLEE_SPEED * agility * approach_factor
				_current_speed = lerpf(_current_speed, target_spd, minf(1.0, delta * 6.5))
				velocity.x = _heading.x * _current_speed
				velocity.z = _heading.z * _current_speed

		Mode.PERCH_AT_RESOURCE:
			_perch_grace = maxf(0.0, _perch_grace - delta)
			_state_timer -= delta * (1.0 - decay)
			if _perch_grace <= 0.0 and _check_startle_triggers(PERCH_RESTARTLE_RADIUS):
				pass
			elif not is_instance_valid(_guide_target) or not _is_valid_rare_target(_guide_target) or _state_timer <= 0.0:
				_enter(Mode.WANDER)
			else:
				# Circle excitedly around the rare resource so the player notices it immediately.
				var to_res := _flat(_guide_target.global_position - global_position)
				var dist := to_res.length()
				var radial := (to_res / maxf(dist, 0.001)) if dist > 0.001 else _heading
				var tangent := Vector3(-radial.z, 0.0, radial.x) * _perch_orbit_sign
				var radial_err := clampf((dist - _perch_orbit_radius) * 0.85, -0.75, 0.75)
				var desired := (tangent + radial * radial_err).normalized()
				desired = _steer_avoid_water(desired, 1.0)
				if desired.length_squared() > 0.0001:
					_steer_heading(desired, CALM_TURN_RATE, delta)
				var target_spd := PERCH_ORBIT_SPEED * agility
				_current_speed = lerpf(_current_speed, target_spd, minf(1.0, delta * 7.0))
				velocity.x = _heading.x * _current_speed
				velocity.z = _heading.z * _current_speed

	_ground_move(delta)
	_animate_body(delta, Vector2(velocity.x, velocity.z).length())


func _animate_body(delta: float, speed: float) -> void:
	_idle_phase += delta
	_lantern_pulse_phase += delta * (7.5 if mode in [Mode.STARTLED_GUIDE, Mode.PERCH_AT_RESOURCE] else 2.6)

	# Tail lantern glow: swap shared materials only on state change, animate halo scale smoothly.
	var guiding_glow := mode in [Mode.STARTLED_GUIDE, Mode.PERCH_AT_RESOURCE]
	_set_lantern_visual_state(guiding_glow)
	var pulse := 0.5 + 0.5 * sin(_lantern_pulse_phase)
	if _lantern_halo != null:
		var halo_scale := (1.22 + pulse * 0.24) if guiding_glow else (0.92 + pulse * 0.12)
		_lantern_halo.scale = Vector3(0.084, 0.076, 0.096) * halo_scale
	if _lantern_pivot != null:
		_lantern_pivot.rotation.x = sin(_idle_phase * (10.0 if guiding_glow else 3.2)) * (0.14 if guiding_glow else 0.05)

	# Bobbing antennae.
	var ant_freq := 14.0 if guiding_glow else 4.2
	var ant_amp := 0.22 if guiding_glow else 0.09
	if _antenna_l != null:
		_antenna_l.rotation.x = sin(_idle_phase * ant_freq) * ant_amp
	if _antenna_r != null:
		_antenna_r.rotation.x = sin(_idle_phase * ant_freq + 1.2) * ant_amp

	# Alternating tripod leg scurry.
	if _leg_meta.is_empty():
		return
	if speed <= 0.08:
		var blend := minf(1.0, delta * 10.0)
		for meta in _leg_meta:
			var leg: Node3D = meta.node
			var base_pos: Vector3 = meta.base_pos
			leg.rotation.y = lerpf(leg.rotation.y, 0.0, blend)
			leg.rotation.z = lerpf(leg.rotation.z, 0.0, blend)
			leg.position.y = lerpf(leg.position.y, base_pos.y, blend)
		if _body_root != null:
			_body_root.position.y = lerpf(_body_root.position.y, BODY_BASE_Y + sin(_idle_phase * 3.0) * 0.005, blend)
			_body_root.rotation.z = lerpf(_body_root.rotation.z, 0.0, blend)
		return

	_walk_phase += delta * (speed * 9.5 + 4.5)
	var amp_scale := clampf(speed / FLEE_SPEED, 0.55, 1.35)
	for meta in _leg_meta:
		var leg: Node3D = meta.node
		var side: float = meta.side
		var phase: float = _walk_phase + float(meta.phase)
		var base_pos: Vector3 = meta.base_pos
		var swing := sin(phase)
		var lift := maxf(0.0, cos(phase))
		leg.rotation.y = side * swing * 0.42 * amp_scale
		leg.rotation.z = side * lift * 0.36 * amp_scale
		leg.position.y = base_pos.y + lift * 0.024 * amp_scale
	if _body_root != null:
		_body_root.position.y = BODY_BASE_Y + absf(sin(_walk_phase)) * 0.015 * amp_scale
		_body_root.rotation.z = sin(_walk_phase) * 0.065 * amp_scale


func _get_world_controller() -> Node:
	if not is_instance_valid(_wet_world) and is_inside_tree():
		_wet_world = get_tree().get_first_node_in_group("world_controller")
	return _wet_world


func _is_water_at(world_pos: Vector3) -> bool:
	var world := _get_world_controller()
	return is_instance_valid(world) and world.has_method("get_water_depth_at") and float(world.get_water_depth_at(world_pos)) > 0.0


func _steer_avoid_water(desired_dir: Vector3, probe_dist: float = 1.2) -> Vector3:
	if desired_dir.length_squared() <= 0.0001:
		return Vector3.ZERO
	var dir := desired_dir.normalized()
	if not is_instance_valid(_get_world_controller()):
		return dir
	if _is_water_at(global_position):
		var best_dir := Vector3.ZERO
		var best_dist := INF
		for i in 12:
			var ang := float(i) * (TAU / 12.0)
			var cand := Vector3(cos(ang), 0.0, sin(ang))
			for dist in [1.0, 2.0, 3.5]:
				if not _is_water_at(global_position + cand * dist):
					if dist < best_dist:
						best_dist = dist
						best_dir = cand
					break
		return best_dir if best_dir.length_squared() > 0.0001 else dir
	var near_wet := _is_water_at(global_position + dir * 0.55)
	var far_wet := _is_water_at(global_position + dir * probe_dist)
	if not near_wet and not far_wet:
		return dir
	for deg in [35.0, 70.0, 105.0, 140.0]:
		for sign_idx in 2:
			var s := _avoid_turn_sign if sign_idx == 0 else -_avoid_turn_sign
			var cand := dir.rotated(Vector3.UP, deg_to_rad(deg * s))
			if not _is_water_at(global_position + cand * 0.55) and not _is_water_at(global_position + cand * probe_dist):
				_avoid_turn_sign = s
				return cand
	return Vector3.ZERO


func _ground_move(delta: float) -> void:
	var in_water := _is_water_at(global_position) and global_position.y < WorldController.WATER_LEVEL
	if in_water:
		var immersion := WaterPhysics.submerged_fraction(WorldController.WATER_LEVEL, global_position.y, BODY_HEIGHT)
		velocity.y += (WaterPhysics.buoyancy(GameConfig.GRAVITY, immersion, WATER_RELATIVE_DENSITY) - GameConfig.GRAVITY) * delta
		velocity.y *= WaterPhysics.vertical_damping(velocity.y, immersion, delta)
		var h_damp := WaterPhysics.horizontal_damping(immersion, delta)
		velocity.x *= h_damp
		velocity.z *= h_damp
		_knockback_airborne = false
		gravity_motion.slide(self)
		return
	if _knockback_airborne:
		velocity.y -= GameConfig.GRAVITY * delta
		gravity_motion.slide(self)
		if is_on_floor() and velocity.y <= 0.0:
			_knockback_airborne = false
		return
	velocity.y = -0.45 if is_on_floor() else velocity.y - GameConfig.GRAVITY * delta
	gravity_motion.slide(self)


func _update_wetness(delta: float) -> void:
	var world := _get_world_controller()
	var contact := is_instance_valid(world) and world.has_method("is_touching_water") and bool(world.is_touching_water(global_position, BODY_HALF_X))
	effects.set_wet_contact(contact)
	var strength := effects.get_strength("wet")
	if strength <= 0.0:
		_wet_drip_credit = 0.0
		return
	_wet_drip_credit += 8.0 * strength * delta
	if _wet_drip_credit >= 1.0:
		_wet_drip_credit -= 1.0
		if is_inside_tree():
			get_tree().call_group("world_particles", "wet_drip_from", self)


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


func _hit_by_loose_item(body: Node3D) -> void:
	if not (body is PhysicalItem) or mode == Mode.STONE or hp <= 0.0 or body.is_claimed:
		return
	var towards := (global_position + Vector3.UP * 0.25 - body.global_position).normalized()
	var closing: float = body.linear_velocity.dot(towards)
	if closing < 2.2:
		return
	var force: float = body.get_total_mass() * closing
	if force >= 0.45:
		InteractionResolver.apply_damage_points(self, clampf(force * 7.5, 3.0, 25.0), {
			"source": "投掷物",
			"hit_from": body.global_position,
		})


func launch_from_explosion(impulse: Vector3) -> void:
	if mode == Mode.STONE:
		return
	velocity = impulse
	_knockback_airborne = true


func launch_from_trap(launch: Vector3) -> void:
	launch_from_explosion(launch)


func take_damage(amount: float, hit_from: Vector3 = Vector3.INF) -> void:
	if amount <= 0.0 or mode == Mode.STONE or hp <= 0.0:
		return
	InteractionResolver.apply_damage_points(self, amount, {
		"source": "受击",
		"direct": true,
		"hit_from": hit_from,
	})


func get_interaction_responses(_context: Dictionary) -> Dictionary:
	if mode == Mode.STONE or hp <= 0.0:
		return {}
	return effects.get_responses().merged(InteractionResolver.RESTORATION_RESPONSES).merged(DAMAGE_RESPONSES)


func apply_interaction(accepted: Dictionary, context: Dictionary) -> Dictionary:
	if mode == Mode.STONE or hp <= 0.0:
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
		_selectable(false)
		set_physics_process(false)
		if is_inside_tree():
			get_tree().call_group("world_particles", "harvest_chips", global_position, Color("#e8c468"), 4)
			get_tree().call_group("world_particles", "dust", global_position + Vector3.UP * 0.12, 0.7)
			var drop_id := "mat_crystal" if _rng.randf() < 0.25 else "mat_gel"
			get_tree().call_group("world_loot_spawners", "spawn_burst_loot", drop_id, 1, global_position)
		queue_free()
	else:
		if direct_hit:
			_trigger_hit_flash()
		var hit_from: Variant = context.get("hit_from", Vector3.INF)
		var threat_origin := hit_from as Vector3 if (hit_from is Vector3 and (hit_from as Vector3).is_finite()) else Vector3.INF
		var nearest_p := _find_nearest_player()
		if not threat_origin.is_finite():
			threat_origin = nearest_p.global_position if is_instance_valid(nearest_p) else (global_position - _heading * 2.0)
		startle_from(threat_origin, nearest_p, true)

	result["damaged"] = true
	result["tool_wear"] = 1.0
	return result


func tick_status_effects(dt: float) -> void:
	_flame_interval = maxf(0.0, _flame_interval - dt)
	var burning := effects.get_strength(StatusEffects.BURNING)
	if _flame_interval <= 0.0 and burning > 0.0 and hp > 0.0 and is_inside_tree():
		get_tree().call_group("world_particles", "actor_flames", global_position + Vector3.UP * 0.35, 0.35, burning)
		_flame_interval = 0.085
	if hp > 0.0 and mode != Mode.STONE:
		var healed := effects.advance_recovery(dt) * MAX_HP
		if healed > 0.0 and hp < MAX_HP:
			hp = minf(MAX_HP, hp + healed)
			_update_hp_bar_visual()
	InteractionResolver.apply_damage_points(self, effects.tick(dt), {"source": "燃烧", "direct": false})


func advance_collapse(dt: float, exposed: bool) -> void:
	if not exposed or mode == Mode.STONE or hp <= 0.0:
		return
	_ensure_unique_shell_materials()
	decay = minf(1.0, decay + dt / 6.0)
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


func _mode_label() -> String:
	match mode:
		Mode.WANDER:
			return "结群觅食"
		Mode.SCURRY:
			return "四处乱窜"
		Mode.STARTLED_GUIDE:
			return "受惊引路中"
		Mode.PERCH_AT_RESOURCE:
			return "停驻在稀有资源旁"
		Mode.STONE:
			return "已石化"
	return "结群觅食"


func get_hover_info(detailed: bool = false) -> Dictionary:
	var state_text := _mode_label()
	var body := state_text
	if detailed:
		body = "状态：%s\n体力 %.0f / %.0f\n成群活动的胆小小虫，受惊后会先避开惊扰源，再沿着蜿蜒路线逃向附近最近的稀有资源或宝箱，可跟随其荧光尾灯寻宝。" % [state_text, hp, MAX_HP]
		var status := effects.describe()
		if not status.is_empty():
			body += "\n" + status
	return {
		"title": "寻宝小虫",
		"body": body,
		"accent": Color("#e8c468"),
	}
