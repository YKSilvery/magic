class_name FrostBat
extends CharacterBody3D

const HuntLoot := preload("res://scripts/data/hunt_loot.gd")
const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")
const EcoFaction := preload("res://scripts/core/eco_faction.gd")
const WorldHPBar := preload("res://scripts/visual/world_hp_bar.gd")

enum Mode {
	DORMANT,
	WANDER,
	SWOOP,
	MELEE_WINDUP,
	MELEE_STRIKE,
	MELEE_RECOVER,
	DASH_WINDUP,
	DASH_RUSH,
	DASH_RECOVER,
	RETREAT,
	STONE,
}

const MAX_HP := 70.0
const HOVER_HEIGHT := 0.82
const BOB_AMPLITUDE := 0.10
const BOB_FREQ := 3.6
const COLLIDER_RADIUS := 0.34
const POSTERIZE_FPS := 14.0

const ACTIVE_RANGE := 28.0
const SLEEP_RANGE := 34.0
const AGGRO_RANGE := 13.0
const AGGRO_LEASH_RANGE := 17.5
const DORMANT_CHECK_INTERVAL := 0.55
const WANDER_SPEED := 1.65
const WANDER_RADIUS := 7.5
const WANDER_TIME_MIN := 2.2
const WANDER_TIME_MAX := 4.4
const WANDER_PAUSE_MIN := 0.5
const WANDER_PAUSE_MAX := 1.3
const SWOOP_SPEED := 2.8
const ORBIT_SPEED := 1.85

const MELEE_TRIGGER_RANGE := 3.0
const MELEE_HIT_RANGE := 2.25
const MELEE_WINDUP_TIME := 0.58
const MELEE_STRIKE_TIME := 0.20
const MELEE_RECOVER_TIME := 0.80
const MELEE_COOLDOWN := 2.6
const MELEE_LUNGE_SPEED := 5.0
const MELEE_DAMAGE := 10.0
const MELEE_FROST := 0.45

const DASH_MIN_RANGE := 3.8
const DASH_MAX_RANGE := 10.5
const DASH_WINDUP_TIME := 0.74
const DASH_PEAK_SPEED := 9.8
const DASH_ACCEL_TIME := 0.10
const DASH_DRIVE_TIME := 0.26
const DASH_DRAG := 2.4
const DASH_RUSH_TIME := 1.05
const DASH_RECOVER_TIME := 0.90
const DASH_COOLDOWN := 7.2
const DASH_HIT_RADIUS := 1.25
const DASH_DAMAGE := 12.0
const DASH_FROST := 0.55

const WATER_LINGER_DURATION := 3.2
const WATER_LOSE_INTEREST_COOLDOWN := 6.5
const WATER_HOVER_EXTRA := 0.35
const WATER_STANDOFF_RADIUS := 3.6
const WATER_MIN_CLEARANCE := 0.38

const DAWN_RETREAT_DAYLIGHT := 0.44
const RETREAT_DURATION := 2.2
const RETREAT_CLIMB_SPEED := 6.5

const HIT_FLASH_DURATION := 0.14
const DAMAGE_RESPONSES := {
	"impact": 1.0,
	"pick": 1.0,
	"cut": 1.0,
	InteractionResolver.DAMAGE_STRENGTH: 1.0,
}

static var _shared_sphere: SphereMesh = null
static var _shared_box: BoxMesh = null
static var _shared_ear_mesh: ArrayMesh = null
static var _shared_fang_mesh: ArrayMesh = null
static var _shared_tail_mesh: ArrayMesh = null
static var _shared_wing_inner_l: ArrayMesh = null
static var _shared_wing_inner_r: ArrayMesh = null
static var _shared_wing_outer_l: ArrayMesh = null
static var _shared_wing_outer_r: ArrayMesh = null
static var _shared_mats: Dictionary = {}

var effects := StatusEffects.new()
var gravity_motion := AlchemicalForces.GravityMotion.new()
var mode: Mode = Mode.WANDER
var hp: float = MAX_HP
var network_spawn := ""
var _replica_position := Vector3.INF
var decay: float = 0.0
var ignore_daylight_despawn: bool = false
var dash_dir: Vector3 = Vector3.FORWARD

var _is_setup: bool = false
var _home_local: Vector3 = Vector3.ZERO
var _fallback_ground_y: float = 0.0
var _player: Node3D = null
var _world_controller: Node = null
var _attack_dir: Vector3 = Vector3.FORWARD
var _retreat_dir: Vector3 = Vector3.FORWARD
var _base_repel_timer: float = 0.0
var _base_repel_dir: Vector3 = Vector3.FORWARD
var _mode_timer: float = 0.0
var _dormant_timer: float = 0.0
var _wander_target: Vector3 = Vector3.INF
var _wander_pause: float = 0.0
var _melee_cooldown: float = 0.0
var _dash_cooldown: float = 0.0
var _dash_time: float = 0.0
var _strike_hit: bool = false
var _dash_hit: bool = false
var _water_linger_timer: float = 0.0
var _water_bored_cooldown: float = 0.0
var _water_disengaged: bool = false
var _water_wander_dir: Vector3 = Vector3.FORWARD
var _orbit_sign: float = 1.0
var _orbit_phase: float = 0.0
var _bob_phase: float = 0.0
var _flap_phase: float = 0.0
var _anim_clock: float = 0.0
var _last_posterize_step: int = -1
var _hit_flash: float = 0.0
var _knockback_timer: float = 0.0
var _knockback_velocity: Vector3 = Vector3.ZERO
var _blind_panic_timer: float = 0.0
var _blind_panic_dir: Vector3 = Vector3.ZERO
var _blind_panic_retarget: float = 0.0
var _blind_panic_hint: Vector3 = Vector3.ZERO
var _flame_interval: float = 0.0
var _dash_trail_timer: float = 0.0
var _using_unique_mats: bool = false
var _telegraph_flare_active: bool = false

var _body_root: Node3D = null
var _wing_l_inner: Node3D = null
var _wing_r_inner: Node3D = null
var _wing_l_outer: Node3D = null
var _wing_r_outer: Node3D = null
var _mesh_slots: Array[Dictionary] = []
var _shell_materials: Array[ShaderMaterial] = []
var _eye_meshes: Array[MeshInstance3D] = []
var _wing_mem_meshes: Array[MeshInstance3D] = []
var _crystal_meshes: Array[MeshInstance3D] = []
var _hp_bar_mesh: MeshInstance3D = null
var _hp_bar_mat: ShaderMaterial = null
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	if not _is_setup:
		setup()


func _get_species_group() -> String:
	return "frost_bats"


func _get_variant_mats() -> Dictionary:
	return _get_shared_mats()


func _get_attack_status_id() -> String:
	return "frost"


func _get_immune_status_id() -> String:
	return "frost"


func _get_melee_damage() -> float:
	return MELEE_DAMAGE


func _get_melee_status_amount() -> float:
	return MELEE_FROST


func _get_melee_source_name() -> String:
	return "寒霜蝙蝠扑咬"


func _get_dash_damage() -> float:
	return DASH_DAMAGE


func _get_dash_status_amount() -> float:
	return DASH_FROST


func _get_dash_source_name() -> String:
	return "寒霜蝙蝠俯冲"


func _get_dash_trail_color() -> Color:
	return Color("#8ee4ff")


func _get_death_chip_colors() -> Array[Color]:
	return [Color("#8ee4ff"), Color("#2f3c52")]


func _get_drop_item_id() -> String:
	return "mat_night_frost_fruit"


func setup() -> void:
	if _is_setup:
		return
	_is_setup = true

	add_to_group(_get_species_group())
	add_to_group("creatures")
	add_to_group("network_enemies")
	add_to_group("enemies")
	add_to_group("flying_enemies")
	add_to_group("collapse_enemies")
	add_to_group("interactables")
	EcoFaction.set_faction(self, EcoFaction.FAUNA)

	collision_layer = 2 | 16 | 128
	collision_mask = 1 | 2 | 4
	motion_mode = CharacterBody3D.MOTION_MODE_FLOATING

	_home_local = position
	_fallback_ground_y = maxf(0.0, global_position.y - HOVER_HEIGHT) if is_inside_tree() else maxf(0.0, position.y - HOVER_HEIGHT)
	_rng.seed = hash(position) ^ 0x46424154
	_orbit_sign = 1.0 if _rng.randf() < 0.5 else -1.0
	_bob_phase = _rng.randf_range(0.0, TAU)
	_flap_phase = _rng.randf_range(0.0, TAU)

	var col := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = COLLIDER_RADIUS
	col.shape = sphere
	col.position = Vector3.ZERO
	add_child(col)

	_build_visuals()
	_build_hp_bar()

	var sensor := Area3D.new()
	sensor.collision_layer = 0
	sensor.collision_mask = 8
	var touch := CollisionShape3D.new()
	var touch_shape := SphereShape3D.new()
	touch_shape.radius = 0.62
	touch.shape = touch_shape
	sensor.add_child(touch)
	sensor.body_entered.connect(_hit_by_loose_item)
	add_child(sensor)

	_enter(Mode.SWOOP)


static func _get_shared_sphere() -> SphereMesh:
	if _shared_sphere == null:
		_shared_sphere = SphereMesh.new()
		_shared_sphere.radius = 1.0
		_shared_sphere.height = 2.0
		_shared_sphere.radial_segments = 12
		_shared_sphere.rings = 8
	return _shared_sphere


static func _get_shared_box() -> BoxMesh:
	if _shared_box == null:
		_shared_box = BoxMesh.new()
		_shared_box.size = Vector3.ONE
	return _shared_box


static func _build_pyramid_mesh(half_w: float, half_d: float, height: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tip := Vector3(0.0, height, 0.0)
	var b0 := Vector3(-half_w, 0.0, -half_d)
	var b1 := Vector3(half_w, 0.0, -half_d)
	var b2 := Vector3(half_w, 0.0, half_d)
	var b3 := Vector3(-half_w, 0.0, half_d)
	# Godot front-facing winding is CW when viewed from outside
	var faces := [
		[tip, b0, b1],
		[tip, b1, b2],
		[tip, b2, b3],
		[tip, b3, b0],
		[b0, b2, b1],
		[b0, b3, b2],
	]
	for tri in faces:
		var a: Vector3 = tri[0]
		var b: Vector3 = tri[1]
		var c: Vector3 = tri[2]
		var n := (c - a).cross(b - a).normalized()
		st.set_normal(n)
		st.add_vertex(a)
		st.set_normal(n)
		st.add_vertex(b)
		st.set_normal(n)
		st.add_vertex(c)
	return st.commit()


static func _build_double_sided_sheet(verts: Array[Vector3], tris: Array[Vector3i], flip_winding: bool) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half_thick := 0.004
	for tri in tris:
		var a: Vector3 = verts[tri.x]
		var b: Vector3 = verts[tri.z if flip_winding else tri.y]
		var c: Vector3 = verts[tri.y if flip_winding else tri.z]
		var n := (b - a).cross(c - a).normalized()
		if n.y < 0.0:
			var tmp := b
			b = c
			c = tmp
			n = -n
		# Top face
		var off := n * half_thick
		st.set_normal(n)
		st.add_vertex(a + off)
		st.set_normal(n)
		st.add_vertex(b + off)
		st.set_normal(n)
		st.add_vertex(c + off)
		# Bottom face (reversed winding, opposite normal)
		st.set_normal(-n)
		st.add_vertex(a - off)
		st.set_normal(-n)
		st.add_vertex(c - off)
		st.set_normal(-n)
		st.add_vertex(b - off)
	return st.commit()


static func _ensure_shared_bat_meshes() -> void:
	if _shared_ear_mesh != null:
		return
	_shared_ear_mesh = _build_pyramid_mesh(0.044, 0.028, 0.165)
	_shared_fang_mesh = _build_pyramid_mesh(0.011, 0.010, 0.036)

	var tail_verts: Array[Vector3] = [
		Vector3(-0.055, 0.0, 0.0),
		Vector3(0.055, 0.0, 0.0),
		Vector3(0.0, -0.02, 0.105),
	]
	_shared_tail_mesh = _build_double_sided_sheet(tail_verts, [Vector3i(0, 1, 2)], false)

	for side in [-1.0, 1.0]:
		var s: float = side
		var flip := s < 0.0
		var inner_verts: Array[Vector3] = [
			Vector3(0.0, 0.0, 0.0),
			Vector3(s * 0.185, 0.030, -0.045),
			Vector3(s * 0.175, -0.025, 0.165),
			Vector3(s * 0.090, -0.020, 0.115),
			Vector3(0.0, -0.085, 0.125),
		]
		var inner_tris: Array[Vector3i] = [
			Vector3i(0, 1, 3),
			Vector3i(1, 2, 3),
			Vector3i(0, 3, 4),
		]
		var inner_mesh := _build_double_sided_sheet(inner_verts, inner_tris, flip)

		var outer_verts: Array[Vector3] = [
			Vector3(0.0, 0.0, 0.0),
			Vector3(s * 0.315, 0.025, -0.025),
			Vector3(s * 0.210, -0.010, 0.095),
			Vector3(s * 0.235, -0.025, 0.215),
			Vector3(s * 0.120, -0.022, 0.165),
			Vector3(s * 0.072, -0.032, 0.255),
			Vector3(-s * 0.010, -0.055, 0.210),
		]
		var outer_tris: Array[Vector3i] = [
			Vector3i(0, 1, 2),
			Vector3i(0, 2, 3),
			Vector3i(0, 3, 4),
			Vector3i(0, 4, 5),
			Vector3i(0, 5, 6),
		]
		var outer_mesh := _build_double_sided_sheet(outer_verts, outer_tris, flip)

		if s < 0.0:
			_shared_wing_inner_l = inner_mesh
			_shared_wing_outer_l = outer_mesh
		else:
			_shared_wing_inner_r = inner_mesh
			_shared_wing_outer_r = outer_mesh


static func _get_shared_mats() -> Dictionary:
	if _shared_mats.is_empty():
		_shared_mats = {
			"body": ItemMeshBuilder.make_toon_material(Color("#2f3c52"), Color.BLACK, 0.0, 0.22, 0.28),
			"body_dark": ItemMeshBuilder.make_toon_material(Color("#1e2738"), Color.BLACK, 0.0, 0.18, 0.22),
			"wing_mem": ItemMeshBuilder.make_toon_alpha_material(Color(0.557, 0.894, 1.0, 0.82), Color("#8ee4ff"), 0.35, 0.35, 0.42),
			"wing_mem_flare": ItemMeshBuilder.make_toon_alpha_material(Color(0.72, 0.96, 1.0, 0.92), Color("#b8f8ff"), 1.65, 0.45, 0.52),
			"crystal": ItemMeshBuilder.make_toon_material(Color("#d6f6ff"), Color("#8ee4ff"), 0.85, 0.65, 0.45),
			"crystal_flare": ItemMeshBuilder.make_toon_material(Color("#ecfdff"), Color("#b8f8ff"), 2.35, 0.75, 0.55),
			"eye": ItemMeshBuilder.make_toon_material(Color("#b8f8ff"), Color("#b8f8ff"), 1.6, 0.10, 0.20),
			"eye_flare": ItemMeshBuilder.make_toon_material(Color("#e8feff"), Color("#b8f8ff"), 3.2, 0.10, 0.20),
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
			var base_mat := mi.material_override as ShaderMaterial
			var mat := base_mat.duplicate() as ShaderMaterial
			cloned[key] = mat
			_shell_materials.append(mat)
		mi.material_override = cloned[key] as ShaderMaterial


func _build_visuals() -> void:
	_ensure_shared_bat_meshes()
	var mats := _get_variant_mats()
	var body_mat: ShaderMaterial = mats["body"]
	var dark_mat: ShaderMaterial = mats["body_dark"]
	var wing_mem_mat: ShaderMaterial = mats["wing_mem"]
	var crystal_mat: ShaderMaterial = mats["crystal"]
	var eye_mat: ShaderMaterial = mats["eye"]

	_mesh_slots.clear()
	_shell_materials.clear()
	_eye_meshes.clear()
	_wing_mem_meshes.clear()
	_crystal_meshes.clear()

	_body_root = Node3D.new()
	_body_root.name = "BodyRoot"
	add_child(_body_root)

	# Compact, slightly upright-tilted bat torso (roughly player-sized silhouette)
	var torso := _add_sphere(_body_root, Vector3(0.0, -0.015, 0.02), Vector3(0.115, 0.135, 0.135), body_mat, "body", true)
	torso.rotation.x = 0.26
	# Fluffy darker chest tuft
	_add_sphere(_body_root, Vector3(0.0, -0.035, -0.055), Vector3(0.090, 0.082, 0.082), dark_mat, "body_dark", false)

	# Distinct round bat head tucked high in front
	_add_sphere(_body_root, Vector3(0.0, 0.108, -0.092), Vector3(0.105, 0.095, 0.098), body_mat, "body", false)
	# Short upturned bat snout
	_add_sphere(_body_root, Vector3(0.0, 0.082, -0.178), Vector3(0.048, 0.034, 0.042), dark_mat, "body_dark", false)

	for side in [-1.0, 1.0]:
		# Large pointed triangular bat ears with bright frost inner-ear facet
		var ear := _add_mesh(_body_root, _shared_ear_mesh, Vector3(side * 0.068, 0.165, -0.082), dark_mat, "body_dark", false)
		ear.rotation.z = side * -0.42
		ear.rotation.x = -0.14
		var inner_ear := _add_mesh(_body_root, _shared_ear_mesh, Vector3(side * 0.069, 0.168, -0.095), crystal_mat, "crystal", false)
		inner_ear.scale = Vector3(0.56, 0.72, 0.45)
		inner_ear.rotation.z = side * -0.42
		inner_ear.rotation.x = -0.14
		_crystal_meshes.append(inner_ear)

		# Glowing pale-cyan eyes
		var eye := _add_sphere(_body_root, Vector3(side * 0.052, 0.118, -0.176), Vector3(0.026, 0.024, 0.020), eye_mat, "eye", false)
		_eye_meshes.append(eye)

		# Tiny frost fangs under snout
		var fang := _add_mesh(_body_root, _shared_fang_mesh, Vector3(side * 0.025, 0.064, -0.195), crystal_mat, "crystal", false)
		fang.rotation.x = PI
		_crystal_meshes.append(fang)

		# Tiny tucked bat feet/claws dangling beneath rump
		var foot := _add_box(_body_root, Vector3(side * 0.042, -0.142, 0.048), Vector3(0.026, 0.052, 0.026), dark_mat, "body_dark", false)
		foot.rotation.x = 0.25

	# Small pointed triangular tail membrane (uropatagium)
	var tail := _add_mesh(_body_root, _shared_tail_mesh, Vector3(0.0, -0.105, 0.088), dark_mat, "body_dark", false)
	tail.rotation.x = -0.35

	# Articulated scalloped left and right bat wings
	var wing_l := _build_wing(-1.0, dark_mat, wing_mem_mat, crystal_mat)
	_wing_l_inner = wing_l["inner"]
	_wing_l_outer = wing_l["outer"]
	_body_root.add_child(_wing_l_inner)

	var wing_r := _build_wing(1.0, dark_mat, wing_mem_mat, crystal_mat)
	_wing_r_inner = wing_r["inner"]
	_wing_r_outer = wing_r["outer"]
	_body_root.add_child(_wing_r_inner)


func _build_wing(side: float, arm_mat: ShaderMaterial, mem_mat: ShaderMaterial, crystal_mat: ShaderMaterial) -> Dictionary:
	var inner := Node3D.new()
	inner.name = "WingInner_L" if side < 0.0 else "WingInner_R"
	inner.position = Vector3(side * 0.095, 0.042, -0.008)

	var wrist_pos := Vector3(side * 0.185, 0.030, -0.045)
	# Leading upper-arm bone spar
	_add_bone(inner, Vector3.ZERO, wrist_pos, 0.024, arm_mat, "body_dark")
	# Scalloped inner wing membrane
	var inner_mem_mesh := _shared_wing_inner_l if side < 0.0 else _shared_wing_inner_r
	var inner_mem := _add_mesh(inner, inner_mem_mesh, Vector3.ZERO, mem_mat, "wing_mem", false)
	_wing_mem_meshes.append(inner_mem)

	# Classic bat wrist thumb-claw (tiny frost spike pointing forward/up)
	var claw := _add_mesh(inner, _shared_fang_mesh, wrist_pos + Vector3(0.0, 0.012, -0.015), crystal_mat, "crystal", false)
	claw.scale = Vector3(1.15, 1.35, 1.15)
	claw.rotation.x = -0.65
	_crystal_meshes.append(claw)

	# Outer articulated bat hand (3 radiating finger bones + 2 scalloped bays)
	var outer := Node3D.new()
	outer.name = "WingOuter_L" if side < 0.0 else "WingOuter_R"
	outer.position = wrist_pos
	inner.add_child(outer)

	var outer_mem_mesh := _shared_wing_outer_l if side < 0.0 else _shared_wing_outer_r
	var outer_mem := _add_mesh(outer, outer_mem_mesh, Vector3.ZERO, mem_mat, "wing_mem", false)
	_wing_mem_meshes.append(outer_mem)

	var finger1_tip := Vector3(side * 0.315, 0.025, -0.025)
	var finger2_tip := Vector3(side * 0.235, -0.025, 0.215)
	var finger3_tip := Vector3(side * 0.072, -0.032, 0.255)
	_add_bone(outer, Vector3.ZERO, finger1_tip, 0.020, arm_mat, "body_dark")
	_add_bone(outer, Vector3.ZERO, finger2_tip, 0.015, arm_mat, "body_dark")
	_add_bone(outer, Vector3.ZERO, finger3_tip, 0.013, arm_mat, "body_dark")

	# Crisp frost-crystal wingtip barb at Finger 1 tip
	var tip_crystal := _add_mesh(outer, _shared_fang_mesh, finger1_tip, crystal_mat, "crystal", false)
	tip_crystal.scale = Vector3(1.1, 1.45, 1.1)
	tip_crystal.rotation.z = side * -1.45
	_crystal_meshes.append(tip_crystal)

	return {"inner": inner, "outer": outer}


func _add_mesh(
	parent: Node3D,
	mesh: Mesh,
	pos: Vector3,
	material: Material,
	mat_key: String = "",
	casts_shadow: bool = false
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if casts_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	if not mat_key.is_empty():
		_mesh_slots.append({"mesh": mi, "key": mat_key})
	return mi


func _add_bone(
	parent: Node3D,
	a: Vector3,
	b: Vector3,
	thickness: float,
	material: Material,
	mat_key: String = ""
) -> MeshInstance3D:
	var diff := b - a
	var length := diff.length()
	if length < 0.0001:
		return null
	var mi := _add_box(parent, (a + b) * 0.5, Vector3(thickness, length, thickness), material, mat_key, false)
	var dir := diff / length
	var up_ref := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	var x_axis := up_ref.cross(dir).normalized()
	var z_axis := x_axis.cross(dir).normalized()
	mi.basis = Basis(x_axis * thickness, dir * length, z_axis * thickness)
	return mi


func _add_sphere(
	parent: Node3D,
	pos: Vector3,
	radii: Vector3,
	material: Material,
	mat_key: String = "",
	casts_shadow: bool = false
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = _get_shared_sphere()
	mi.scale = radii
	mi.position = pos
	mi.material_override = material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if casts_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	if not mat_key.is_empty():
		_mesh_slots.append({"mesh": mi, "key": mat_key})
	return mi


func _add_box(
	parent: Node3D,
	pos: Vector3,
	size: Vector3,
	material: Material,
	mat_key: String = "",
	casts_shadow: bool = false
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = _get_shared_box()
	mi.scale = size
	mi.position = pos
	mi.material_override = material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if casts_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	if not mat_key.is_empty():
		_mesh_slots.append({"mesh": mi, "key": mat_key})
	return mi


func _set_telegraph_flare(active: bool) -> void:
	if _telegraph_flare_active == active:
		return
	_telegraph_flare_active = active
	if _using_unique_mats:
		for mi in _eye_meshes:
			var mat := mi.material_override as ShaderMaterial
			if mat != null:
				mat.set_shader_parameter("emission_strength", 3.2 if active else 1.6)
		for mi in _wing_mem_meshes:
			var mat := mi.material_override as ShaderMaterial
			if mat != null:
				mat.set_shader_parameter("emission_strength", 1.65 if active else 0.35)
		for mi in _crystal_meshes:
			var mat := mi.material_override as ShaderMaterial
			if mat != null:
				mat.set_shader_parameter("emission_strength", 2.35 if active else 0.85)
		return
	var mats := _get_variant_mats()
	var eye_mat: ShaderMaterial = mats["eye_flare"] if active else mats["eye"]
	var mem_mat: ShaderMaterial = mats["wing_mem_flare"] if active else mats["wing_mem"]
	var cry_mat: ShaderMaterial = mats["crystal_flare"] if active else mats["crystal"]
	for mi in _eye_meshes:
		if is_instance_valid(mi):
			mi.material_override = eye_mat
	for mi in _wing_mem_meshes:
		if is_instance_valid(mi):
			mi.material_override = mem_mat
	for mi in _crystal_meshes:
		if is_instance_valid(mi):
			mi.material_override = cry_mat


func _build_hp_bar() -> void:
	var bar := WorldHPBar.attach(self, Vector3(0.0, 0.52, 0.0))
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


func _shake(strength: float) -> void:
	if is_inside_tree():
		get_tree().call_group("impact_camera", "shake_impact_at", global_position, strength)


func _selectable(enabled: bool) -> void:
	set_collision_layer_value(5, enabled)
	if enabled:
		if not is_in_group("interactables"):
			add_to_group("interactables")
	elif is_in_group("interactables"):
		remove_from_group("interactables")


static func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)


static func _yaw_from_dir(dir: Vector3) -> float:
	return atan2(-dir.x, -dir.z)


static func dash_distance(t: float) -> float:
	var accel := clampf(t, 0.0, DASH_ACCEL_TIME)
	var drive := clampf(t - DASH_ACCEL_TIME, 0.0, DASH_DRIVE_TIME)
	var coast := maxf(0.0, t - DASH_ACCEL_TIME - DASH_DRIVE_TIME)
	return DASH_PEAK_SPEED * (0.5 * accel * accel / DASH_ACCEL_TIME + drive + (1.0 - exp(-DASH_DRAG * coast)) / DASH_DRAG)


func _get_world_controller() -> Node:
	if not is_instance_valid(_world_controller) and is_inside_tree():
		_world_controller = get_tree().get_first_node_in_group("world_controller")
	return _world_controller


func _sample_ground_y(world_pos: Vector3) -> float:
	var world := _get_world_controller()
	if is_instance_valid(world) and world.has_method("get_ground_height_at"):
		return float(world.get_ground_height_at(world_pos))
	if is_inside_tree():
		var space := get_world_3d().direct_space_state
		if space != null:
			var from := Vector3(world_pos.x, world_pos.y + 4.0, world_pos.z)
			var to := Vector3(world_pos.x, world_pos.y - 10.0, world_pos.z)
			var query := PhysicsRayQueryParameters3D.create(from, to, 1, [get_rid()])
			var hit := space.intersect_ray(query)
			if not hit.is_empty():
				return float((hit["position"] as Vector3).y)
	return _fallback_ground_y


func _sample_water_depth(world_pos: Vector3) -> float:
	var world := _get_world_controller()
	if is_instance_valid(world) and world.has_method("get_water_depth_at"):
		return float(world.get_water_depth_at(world_pos))
	return 0.0


func _is_over_water(world_pos: Vector3) -> bool:
	return _sample_water_depth(world_pos) > 0.05


func _is_target_in_water(target: Node3D) -> bool:
	if not is_instance_valid(target):
		return false
	if not _is_over_water(target.global_position):
		return false
	return target.global_position.y <= WorldController.WATER_LEVEL + 0.35


func _sample_hover_floor_y(world_pos: Vector3) -> float:
	var ground_y := _sample_ground_y(world_pos)
	if _sample_water_depth(world_pos) > 0.0:
		return maxf(ground_y, WorldController.WATER_LEVEL)
	return ground_y


func _enforce_above_water() -> void:
	if _is_over_water(global_position):
		var min_y := WorldController.WATER_LEVEL + WATER_MIN_CLEARANCE
		if global_position.y < min_y:
			global_position.y = min_y
			if velocity.y < 0.0:
				velocity.y = 0.0


func _pick_dry_wander_dir(from_pos: Vector3, avoid_pos: Vector3) -> Vector3:
	var away := _flat(from_pos - avoid_pos)
	var base_dir := away.normalized() if away.length_squared() > 0.001 else Vector3.FORWARD
	var best_dir := base_dir
	var best_score := -INF
	for i in 8:
		var ang := (float(i) / 8.0) * TAU
		var cand := Vector3(cos(ang), 0.0, sin(ang))
		var p_near := from_pos + cand * 4.5
		var p_far := from_pos + cand * 9.0
		var score := cand.dot(base_dir) * 1.2
		if not _is_over_water(p_near):
			score += 2.5
		if not _is_over_water(p_far):
			score += 2.5
		if score > best_score:
			best_score = score
			best_dir = cand
	return best_dir


func _home_world() -> Vector3:
	var parent := get_parent_node_3d()
	return parent.to_global(_home_local) if parent != null else _home_local


func _find_nearest_player(origin: Vector3 = Vector3.INF) -> Node3D:
	var ref_pos := origin if origin.is_finite() else global_position
	var best_node: Node3D = null
	var best_d2 := INF
	if not is_inside_tree():
		return null
	var local_player := get_tree().get_first_node_in_group("player") as Node3D
	if is_instance_valid(local_player):
		var alive := true
		if local_player is PlayerController and local_player.slime_stats != null and local_player.slime_stats.is_dead:
			alive = false
		if alive:
			best_node = local_player
			best_d2 = ref_pos.distance_squared_to(local_player.global_position)
	for candidate in get_tree().get_nodes_in_group("network_players"):
		if not is_instance_valid(candidate) or not candidate.visible:
			continue
		var d2 := ref_pos.distance_squared_to(candidate.global_position)
		if d2 < best_d2:
			best_d2 = d2
			best_node = candidate
	return best_node


func _enter(next: Mode) -> void:
	mode = next
	_last_posterize_step = -1
	if _body_root != null:
		_body_root.position = Vector3.ZERO
	match next:
		Mode.DORMANT:
			velocity = Vector3.ZERO
			_dormant_timer = DORMANT_CHECK_INTERVAL
			_wander_target = Vector3.INF
			_set_telegraph_flare(false)
		Mode.WANDER:
			_mode_timer = 0.0
			_wander_target = Vector3.INF
			_wander_pause = _rng.randf_range(WANDER_PAUSE_MIN, WANDER_PAUSE_MAX) * 0.5
			_set_telegraph_flare(false)
		Mode.SWOOP:
			_mode_timer = 0.0
			_set_telegraph_flare(false)
		Mode.MELEE_WINDUP:
			_mode_timer = MELEE_WINDUP_TIME
			_strike_hit = false
			if is_instance_valid(_player):
				var toward := _flat(_player.global_position - global_position)
				if toward.length_squared() > 0.0001:
					_attack_dir = toward.normalized()
					rotation.y = _yaw_from_dir(_attack_dir)
			_set_telegraph_flare(true)
		Mode.MELEE_STRIKE:
			_mode_timer = MELEE_STRIKE_TIME
			_strike_hit = false
			_melee_cooldown = MELEE_COOLDOWN
			_set_telegraph_flare(true)
		Mode.MELEE_RECOVER:
			_mode_timer = MELEE_RECOVER_TIME
			_set_telegraph_flare(false)
		Mode.DASH_WINDUP:
			_mode_timer = DASH_WINDUP_TIME
			_dash_hit = false
			if is_instance_valid(_player):
				var toward := _flat(_player.global_position - global_position)
				if toward.length_squared() > 0.0001:
					dash_dir = toward.normalized()
					rotation.y = _yaw_from_dir(dash_dir)
			_set_telegraph_flare(true)
		Mode.DASH_RUSH:
			_dash_time = 0.0
			_dash_hit = false
			_dash_trail_timer = 0.0
			_dash_cooldown = DASH_COOLDOWN
			_set_telegraph_flare(true)
		Mode.DASH_RECOVER:
			_mode_timer = DASH_RECOVER_TIME
			_set_telegraph_flare(false)
		Mode.RETREAT:
			_mode_timer = RETREAT_DURATION
			_set_telegraph_flare(false)
			var away := Vector3.FORWARD
			if is_instance_valid(_player):
				var diff := _flat(global_position - _player.global_position)
				if diff.length_squared() > 0.0001:
					away = diff.normalized()
			_retreat_dir = away
			rotation.y = _yaw_from_dir(_retreat_dir)
		Mode.STONE:
			velocity = Vector3.ZERO
			_set_telegraph_flare(false)
			_update_hp_bar_visual()


func _hover_velocity_y(delta: float, extra_offset: float = 0.0) -> float:
	_bob_phase += delta * BOB_FREQ
	var floor_y := _sample_hover_floor_y(global_position)
	var water_pad := WATER_HOVER_EXTRA if _is_over_water(global_position) else 0.0
	var target_y := floor_y + HOVER_HEIGHT + water_pad + sin(_bob_phase) * BOB_AMPLITUDE + extra_offset
	return clampf((target_y - global_position.y) * 6.5, -5.5, 5.5)


func _effective_aggro_range() -> float:
	return AGGRO_RANGE * effects.get_sight_range_multiplier()


func _effective_leash_range() -> float:
	return AGGRO_LEASH_RANGE * effects.get_sight_range_multiplier()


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
		if not _is_over_water(global_position + cand * 2.5):
			return cand
	var fallback_angle := _rng.randf_range(0.0, TAU)
	return Vector3(sin(fallback_angle), 0.0, cos(fallback_angle))


func _enemy_network() -> Node:
	return get_tree().get_first_node_in_group("shared_enemy_network") if is_inside_tree() else null


func enemy_network_id() -> String:
	if network_spawn.is_empty():
		network_spawn = "bat:%d" % get_instance_id()
	return network_spawn


func enemy_network_state() -> Array:
	return [global_position, rotation.y, mode, hp, effects.snapshot_strengths()]


func apply_enemy_network_state(state: Array) -> void:
	_replica_position = state[0]
	if global_position.distance_squared_to(_replica_position) > 36.0:
		global_position = _replica_position
	if mode != state[2]:
		_enter(state[2])
	rotation.y = state[1]
	if hp > state[3]:
		_trigger_hit_flash()
	hp = state[3]
	effects.load_strengths(state[4])
	_update_hp_bar_visual()


func _physics_process(delta: float) -> void:
	_update_hit_flash(delta)
	if _body_root == null or mode == Mode.STONE or hp <= 0.0:
		return
	ALCHEMICAL_FORCES.emit_actor_gravity(self, effects.get_strength("gravity"), delta)
	var network := _enemy_network()
	if network != null and network.is_replica():
		if _replica_position.is_finite():
			global_position = global_position.lerp(_replica_position, minf(1.0, delta * 14.0))
		_animate_wings(delta)
		return

	_melee_cooldown = maxf(0.0, _melee_cooldown - delta)
	_dash_cooldown = maxf(0.0, _dash_cooldown - delta)
	_water_bored_cooldown = maxf(0.0, _water_bored_cooldown - delta)
	_base_repel_timer = maxf(0.0, _base_repel_timer - delta)

	if not ignore_daylight_despawn and mode != Mode.RETREAT and DayNightController.current_daylight >= DAWN_RETREAT_DAYLIGHT:
		_enter(Mode.RETREAT)

	if _knockback_velocity.length_squared() > 0.0001 and mode != Mode.RETREAT:
		var prev_vel := velocity
		velocity = _knockback_velocity
		move_and_slide()
		_knockback_velocity = AlchemicalForces.resolve_wall_impact(self, _knockback_velocity)
		_enforce_above_water()
		velocity = prev_vel
		_knockback_velocity = _knockback_velocity.move_toward(Vector3.ZERO, 14.0 * delta)

	if _knockback_timer > 0.0 and mode != Mode.RETREAT:
		_knockback_timer = maxf(0.0, _knockback_timer - delta)
		velocity = velocity.lerp(Vector3.ZERO, minf(1.0, delta * 5.0))
		gravity_motion.slide(self)
		_enforce_above_water()
		_animate_wings(delta)
		return

	if effects.is_paralyzed():
		velocity = Vector3.ZERO
		if not gravity_motion.impulse.is_zero_approx():
			gravity_motion.slide(self)
		return

	var agility := maxf(0.2, (1.0 - decay) * effects.get_movement_multiplier())

	match mode:
		Mode.DORMANT:
			_step_dormant(delta)
			return
		Mode.WANDER:
			_step_wander(delta, agility)
		Mode.SWOOP:
			_step_swoop(delta, agility)
		Mode.MELEE_WINDUP:
			_step_melee_windup(delta)
		Mode.MELEE_STRIKE:
			_step_melee_strike(delta, agility)
		Mode.MELEE_RECOVER:
			_step_recover(delta, MELEE_RECOVER_TIME)
		Mode.DASH_WINDUP:
			_step_dash_windup(delta)
		Mode.DASH_RUSH:
			_step_dash_rush(delta, agility)
		Mode.DASH_RECOVER:
			_step_recover(delta, DASH_RECOVER_TIME)
		Mode.RETREAT:
			_step_retreat(delta)

	_animate_wings(delta)


func _trigger_base_repel() -> void:
	_base_repel_timer = 3.2
	var away := PersistentBase.get_safe_zone_repel_dir(get_tree(), global_position)
	_base_repel_dir = away if away.length_squared() > 0.001 else Vector3.BACK
	var new_home_world := global_position + _base_repel_dir * 10.5
	var parent := get_parent_node_3d()
	_home_local = parent.to_local(new_home_world) if parent != null else new_home_world
	_enter(Mode.WANDER)
	_wander_target = new_home_world
	_mode_timer = 3.6


func _step_dormant(delta: float) -> void:
	if not gravity_motion.impulse.is_zero_approx():
		gravity_motion.slide(self)
	_dormant_timer -= delta
	if _dormant_timer > 0.0:
		return
	_dormant_timer = DORMANT_CHECK_INTERVAL
	if PersistentBase.is_in_safe_zone(get_tree(), global_position, 0.5):
		_trigger_base_repel()
		return
	_player = _find_nearest_player()
	if not is_instance_valid(_player):
		return
	var dist := _flat(_player.global_position - global_position).length()
	var player_protected := PersistentBase.is_in_safe_zone(get_tree(), _player.global_position)
	if dist <= _effective_aggro_range() and not player_protected and _base_repel_timer <= 0.0 and not (_water_disengaged and _water_bored_cooldown > 0.0):
		_enter(Mode.SWOOP)
	elif dist <= ACTIVE_RANGE:
		_enter(Mode.WANDER)


func _pick_wander_target() -> Vector3:
	var anchor := _home_world()
	for _attempt in 10:
		var ang := _rng.randf_range(0.0, TAU)
		var r := _rng.randf_range(2.2, WANDER_RADIUS)
		var cand := Vector3(anchor.x + cos(ang) * r, global_position.y, anchor.z + sin(ang) * r)
		if not _is_over_water(cand):
			return cand
	var dry_dir := _pick_dry_wander_dir(global_position, anchor)
	return global_position + dry_dir * 4.5


func _step_wander(delta: float, agility: float) -> void:
	if _base_repel_timer <= 0.0 and PersistentBase.is_in_safe_zone(get_tree(), global_position, 0.5):
		_trigger_base_repel()
	if _base_repel_timer > 0.0:
		var repel_speed := ORBIT_SPEED * agility
		velocity.x = lerpf(velocity.x, _base_repel_dir.x * repel_speed, minf(1.0, delta * 4.5))
		velocity.z = lerpf(velocity.z, _base_repel_dir.z * repel_speed, minf(1.0, delta * 4.5))
		velocity.y = _hover_velocity_y(delta)
		rotation.y = lerp_angle(rotation.y, _yaw_from_dir(_base_repel_dir), minf(1.0, delta * 5.0))
		gravity_motion.slide(self)
		_enforce_above_water()
		return
	_player = _find_nearest_player()
	if not is_instance_valid(_player) and _blind_panic_timer <= 0.0:
		_enter(Mode.DORMANT)
		return
	var dist := _flat(_player.global_position - global_position).length() if is_instance_valid(_player) else INF
	if dist > SLEEP_RANGE and _blind_panic_timer <= 0.0:
		_enter(Mode.DORMANT)
		return
	var player_in_water := _is_target_in_water(_player) if is_instance_valid(_player) else false
	if not player_in_water:
		_water_linger_timer = 0.0
		_water_disengaged = false
	var player_protected := PersistentBase.is_in_safe_zone(get_tree(), _player.global_position) if is_instance_valid(_player) else true
	if dist <= _effective_aggro_range() and not player_protected and not (player_in_water and _water_disengaged) and _water_bored_cooldown <= 0.0:
		_blind_panic_timer = 0.0
		_enter(Mode.SWOOP)
		return
	if _blind_panic_timer > 0.0:
		_blind_panic_timer = maxf(0.0, _blind_panic_timer - delta)
		_blind_panic_retarget -= delta
		if _blind_panic_retarget <= 0.0 or _blind_panic_dir.length_squared() <= 0.0001 or is_on_wall() or _is_over_water(global_position + _blind_panic_dir * 2.0):
			_blind_panic_retarget = _rng.randf_range(0.95, 1.25)
			_blind_panic_dir = _pick_blind_panic_dir(_blind_panic_hint if _rng.randf() < 0.5 else Vector3.ZERO)
		var pdir := _blind_panic_dir
		if PersistentBase.is_in_safe_zone(get_tree(), global_position + pdir * 2.0, 0.5):
			var away_base := PersistentBase.get_safe_zone_repel_dir(get_tree(), global_position)
			if away_base.length_squared() > 0.0001:
				pdir = away_base
				_blind_panic_dir = pdir
		var panic_speed := SWOOP_SPEED * 0.9 * agility
		velocity.x = lerpf(velocity.x, pdir.x * panic_speed, minf(1.0, delta * 6.0))
		velocity.z = lerpf(velocity.z, pdir.z * panic_speed, minf(1.0, delta * 6.0))
		velocity.y = _hover_velocity_y(delta)
		rotation.y = lerp_angle(rotation.y, _yaw_from_dir(pdir), minf(1.0, delta * 7.5))
		gravity_motion.slide(self)
		_enforce_above_water()
		return

	if _wander_target.is_finite():
		var to_target := _flat(_wander_target - global_position)
		_mode_timer -= delta
		if to_target.length() <= 0.85 or _mode_timer <= 0.0 or _is_over_water(_wander_target):
			_wander_target = Vector3.INF
			_wander_pause = _rng.randf_range(WANDER_PAUSE_MIN, WANDER_PAUSE_MAX)
		else:
			var move_dir := to_target.normalized()
			var speed := WANDER_SPEED * agility
			velocity.x = lerpf(velocity.x, move_dir.x * speed, minf(1.0, delta * 3.8))
			velocity.z = lerpf(velocity.z, move_dir.z * speed, minf(1.0, delta * 3.8))
			velocity.y = _hover_velocity_y(delta)
			rotation.y = lerp_angle(rotation.y, _yaw_from_dir(move_dir), minf(1.0, delta * 4.2))
			gravity_motion.slide(self)
			_enforce_above_water()
			return

	_wander_pause -= delta
	if _wander_pause <= 0.0:
		_wander_target = _pick_wander_target()
		_mode_timer = _rng.randf_range(WANDER_TIME_MIN, WANDER_TIME_MAX)
	velocity.x = lerpf(velocity.x, 0.0, minf(1.0, delta * 4.5))
	velocity.z = lerpf(velocity.z, 0.0, minf(1.0, delta * 4.5))
	velocity.y = _hover_velocity_y(delta)
	gravity_motion.slide(self)
	_enforce_above_water()


func _step_swoop(delta: float, agility: float) -> void:
	_player = _find_nearest_player()
	if not is_instance_valid(_player):
		_enter(Mode.WANDER)
		return
	if PersistentBase.is_in_safe_zone(get_tree(), global_position, 0.6) or PersistentBase.is_in_safe_zone(get_tree(), _player.global_position):
		_trigger_base_repel()
		return
	var flat_diff := _flat(_player.global_position - global_position)
	var dist := flat_diff.length()
	if dist > SLEEP_RANGE:
		_enter(Mode.DORMANT)
		return
	if dist > _effective_leash_range():
		var parent := get_parent_node_3d()
		_home_local = parent.to_local(global_position) if parent != null else global_position
		_enter(Mode.WANDER)
		return

	var player_in_water := _is_target_in_water(_player)
	if player_in_water:
		# FrostBats fear water: never dive or attack into water.
		# Linger cautiously above the surface briefly, then lose interest and fly off to dry land.
		if not _water_disengaged:
			_water_linger_timer += delta
			if _water_linger_timer >= WATER_LINGER_DURATION:
				_water_disengaged = true
				_water_linger_timer = 0.0
				_water_bored_cooldown = WATER_LOSE_INTEREST_COOLDOWN
				_water_wander_dir = _pick_dry_wander_dir(global_position, _player.global_position)
				var new_home_world := global_position + _water_wander_dir * 8.0
				var parent := get_parent_node_3d()
				_home_local = parent.to_local(new_home_world) if parent != null else new_home_world
			else:
				var toward := flat_diff.normalized() if dist > 0.001 else Vector3.FORWARD
				_orbit_phase += delta * 1.4
				var tangent := Vector3(-toward.z, 0.0, toward.x) * _orbit_sign
				var radial_bias := clampf((dist - WATER_STANDOFF_RADIUS) * 0.45, -0.75, 0.75)
				var dir := (tangent + toward * radial_bias).normalized()
				var speed := ORBIT_SPEED * agility
				velocity.x = lerpf(velocity.x, dir.x * speed, minf(1.0, delta * 5.0))
				velocity.z = lerpf(velocity.z, dir.z * speed, minf(1.0, delta * 5.0))
				velocity.y = _hover_velocity_y(delta, WATER_HOVER_EXTRA)
				rotation.y = lerp_angle(rotation.y, _yaw_from_dir(toward), minf(1.0, delta * 6.0))
				gravity_motion.slide(self)
				_enforce_above_water()
				return
		if _water_disengaged and _water_bored_cooldown > 0.0:
			var speed := ORBIT_SPEED * agility
			velocity.x = lerpf(velocity.x, _water_wander_dir.x * speed, minf(1.0, delta * 4.0))
			velocity.z = lerpf(velocity.z, _water_wander_dir.z * speed, minf(1.0, delta * 4.0))
			velocity.y = _hover_velocity_y(delta)
			rotation.y = lerp_angle(rotation.y, _yaw_from_dir(_water_wander_dir), minf(1.0, delta * 4.5))
			gravity_motion.slide(self)
			_enforce_above_water()
			return
		_enter(Mode.WANDER)
		return

	_water_linger_timer = 0.0
	_water_disengaged = false
	if dist <= MELEE_TRIGGER_RANGE and _melee_cooldown <= 0.0:
		_enter(Mode.MELEE_WINDUP)
		return
	if dist >= DASH_MIN_RANGE and dist <= DASH_MAX_RANGE and _dash_cooldown <= 0.0:
		_enter(Mode.DASH_WINDUP)
		return

	var toward := flat_diff.normalized() if dist > 0.001 else Vector3.FORWARD
	_orbit_phase += delta * 1.6
	var tangent := Vector3(-toward.z, 0.0, toward.x) * _orbit_sign
	var dir: Vector3
	var speed: float
	if _melee_cooldown > 0.0 and dist < 4.2:
		# Circle cautiously while melee attack is on cooldown instead of hugging player.
		var radial := clampf((dist - 3.6) * 0.5, -0.65, 0.45)
		dir = (tangent + toward * radial).normalized()
		speed = ORBIT_SPEED * agility
	else:
		var weave := sin(_orbit_phase) * 0.25
		dir = (toward + tangent * (0.28 + weave)).normalized()
		speed = SWOOP_SPEED * agility
	velocity.x = lerpf(velocity.x, dir.x * speed, minf(1.0, delta * 5.2))
	velocity.z = lerpf(velocity.z, dir.z * speed, minf(1.0, delta * 5.2))
	velocity.y = _hover_velocity_y(delta)
	rotation.y = lerp_angle(rotation.y, _yaw_from_dir(toward), minf(1.0, delta * 7.0))
	gravity_motion.slide(self)
	_enforce_above_water()


func _step_melee_windup(delta: float) -> void:
	if PersistentBase.is_in_safe_zone(get_tree(), global_position, 0.6) or (is_instance_valid(_player) and PersistentBase.is_in_safe_zone(get_tree(), _player.global_position)):
		_trigger_base_repel()
		return
	if _is_target_in_water(_player):
		_enter(Mode.SWOOP)
		return
	if is_instance_valid(_player):
		var toward := _flat(_player.global_position - global_position)
		if toward.length_squared() > 0.0001:
			_attack_dir = toward.normalized()
	rotation.y = lerp_angle(rotation.y, _yaw_from_dir(_attack_dir), minf(1.0, delta * 10.0))
	_mode_timer -= delta * (1.0 - decay)
	var progress := 1.0 - clampf(_mode_timer / MELEE_WINDUP_TIME, 0.0, 1.0)
	# Slight pullback hover before snapping forward.
	velocity.x = -_attack_dir.x * 1.05 * (1.0 - progress)
	velocity.z = -_attack_dir.z * 1.05 * (1.0 - progress)
	velocity.y = _hover_velocity_y(delta, 0.14 * progress)
	gravity_motion.slide(self)
	_enforce_above_water()
	if _mode_timer <= 0.0:
		_enter(Mode.MELEE_STRIKE)


func _step_melee_strike(delta: float, agility: float) -> void:
	rotation.y = _yaw_from_dir(_attack_dir)
	var speed := MELEE_LUNGE_SPEED * agility
	velocity.x = _attack_dir.x * speed
	velocity.z = _attack_dir.z * speed
	velocity.y = _hover_velocity_y(delta, -0.06)
	gravity_motion.slide(self)
	_enforce_above_water()
	if not _strike_hit:
		_check_melee_hit()
	_mode_timer -= delta * (1.0 - decay)
	if _mode_timer <= 0.0:
		_enter(Mode.MELEE_RECOVER)


func _check_melee_hit() -> void:
	if not is_instance_valid(_player):
		return
	var diff := _player.global_position - global_position
	var flat_diff := _flat(diff)
	var dist := flat_diff.length()
	if dist > MELEE_HIT_RANGE or absf(diff.y) > 1.65:
		return
	if dist > 0.45 and flat_diff.normalized().dot(_attack_dir) < 0.45:
		return
	_strike_hit = true
	var impulse := _attack_dir * 3.8 + Vector3.UP * 2.4
	_strike_current_player(_get_melee_damage(), _get_melee_status_amount(), impulse, _get_melee_source_name())
	_shake(0.28)


func _step_dash_windup(delta: float) -> void:
	if PersistentBase.is_in_safe_zone(get_tree(), global_position, 0.6) or (is_instance_valid(_player) and PersistentBase.is_in_safe_zone(get_tree(), _player.global_position)):
		_trigger_base_repel()
		return
	if _is_target_in_water(_player):
		_enter(Mode.SWOOP)
		return
	if is_instance_valid(_player):
		var toward := _flat(_player.global_position - global_position)
		if toward.length_squared() > 0.0001:
			dash_dir = toward.normalized()
	rotation.y = lerp_angle(rotation.y, _yaw_from_dir(dash_dir), minf(1.0, delta * 12.0))
	_mode_timer -= delta * (1.0 - decay)
	var progress := 1.0 - clampf(_mode_timer / DASH_WINDUP_TIME, 0.0, 1.0)
	velocity.x = lerpf(velocity.x, -dash_dir.x * 0.85, minf(1.0, delta * 7.0))
	velocity.z = lerpf(velocity.z, -dash_dir.z * 0.85, minf(1.0, delta * 7.0))
	velocity.y = _hover_velocity_y(delta, 0.10 * progress)
	gravity_motion.slide(self)
	_enforce_above_water()
	if _mode_timer <= 0.0:
		_enter(Mode.DASH_RUSH)


func _step_dash_rush(delta: float, agility: float) -> void:
	rotation.y = _yaw_from_dir(dash_dir)
	var next := minf(DASH_RUSH_TIME, _dash_time + delta * agility)
	var speed := (dash_distance(next) - dash_distance(_dash_time)) / maxf(delta, 0.0001)
	_dash_time = next

	velocity.x = dash_dir.x * speed
	velocity.z = dash_dir.z * speed
	velocity.y = _hover_velocity_y(delta, -0.04)

	var before := global_position
	gravity_motion.slide(self)
	_enforce_above_water()

	_dash_trail_timer -= delta
	if _dash_trail_timer <= 0.0 and speed > 4.0 and is_inside_tree():
		_dash_trail_timer = 0.075
		get_tree().call_group("world_particles", "harvest_chips", global_position - dash_dir * 0.35, _get_dash_trail_color(), 1)

	if speed > 0.0 and not _dash_hit and is_instance_valid(_player):
		var closest := Geometry3D.get_closest_point_to_segment(_player.global_position, before, global_position) if before != global_position else global_position
		var offset := _player.global_position - closest
		if _flat(offset).length() <= DASH_HIT_RADIUS and absf(offset.y) <= 1.65:
			_dash_hit = true
			var strength := clampf(speed / (DASH_PEAK_SPEED * agility), 0.35, 1.0)
			var impulse := dash_dir * lerpf(3.2, 6.2, strength) + Vector3.UP * lerpf(1.8, 3.6, strength)
			_strike_current_player(_get_dash_damage(), _get_dash_status_amount(), impulse, _get_dash_source_name())
			_shake(lerpf(0.26, 0.55, strength))

	for i in get_slide_collision_count():
		var hit := get_slide_collision(i)
		if hit.get_collider() == _player:
			continue
		if absf(hit.get_normal().y) < 0.60 and hit.get_normal().dot(dash_dir) < -0.25:
			_enter(Mode.DASH_RECOVER)
			return

	if _dash_time >= DASH_RUSH_TIME:
		_enter(Mode.DASH_RECOVER)


func _step_recover(delta: float, _duration: float) -> void:
	velocity.x = lerpf(velocity.x, 0.0, minf(1.0, delta * 7.5))
	velocity.z = lerpf(velocity.z, 0.0, minf(1.0, delta * 7.5))
	velocity.y = _hover_velocity_y(delta)
	gravity_motion.slide(self)
	_enforce_above_water()
	_mode_timer -= delta * (1.0 - decay)
	if _mode_timer <= 0.0:
		_enter(Mode.SWOOP)


func _step_retreat(delta: float) -> void:
	_mode_timer -= delta
	velocity = Vector3(_retreat_dir.x * 3.2, RETREAT_CLIMB_SPEED, _retreat_dir.z * 3.2)
	global_position += (velocity + gravity_motion.drift_velocity(velocity, delta)) * delta
	if _mode_timer <= 0.0:
		var network := _enemy_network()
		if network != null:
			network.mark_dead(self)
		queue_free()


func _animate_wings(delta: float) -> void:
	if _body_root == null or _wing_l_inner == null or _wing_r_inner == null:
		return
	if mode == Mode.STONE:
		return

	# Advance animation clock and posterize time to stepped frames (snappy bat wingbeats, never mushy gliding).
	var freq := 23.0
	match mode:
		Mode.WANDER:
			freq = 19.0
		Mode.SWOOP:
			freq = 23.0
		Mode.MELEE_WINDUP, Mode.DASH_WINDUP:
			freq = 32.0
		Mode.MELEE_RECOVER, Mode.DASH_RECOVER:
			freq = 20.0
		Mode.RETREAT:
			freq = 30.0
		_:
			freq = 24.0
	_flap_phase = fposmod(_flap_phase + delta * freq, TAU)
	_anim_clock += delta
	var step_idx := int(floor(_anim_clock * POSTERIZE_FPS))
	if step_idx == _last_posterize_step:
		return
	_last_posterize_step = step_idx

	var target_pitch := 0.0
	var inner_z := 0.0
	var inner_y := 0.0
	var outer_z := 0.0
	var body_bob_y := 0.0
	var body_jitter_x := 0.0

	match mode:
		Mode.WANDER:
			var s_in := sin(_flap_phase)
			var s_out := sin(_flap_phase - 0.85)
			inner_z = 0.06 + s_in * 0.94
			outer_z = s_out * 0.76
			inner_y = -0.05 + cos(_flap_phase) * 0.14
			target_pitch = -0.03 + s_in * 0.08
			body_bob_y = -s_in * 0.040
		Mode.SWOOP:
			# Wide, high-frequency vertical stroke (+66 deg up to -58 deg down)
			var s_in := sin(_flap_phase)
			var s_out := sin(_flap_phase - 0.85)
			inner_z = 0.08 + s_in * 1.08
			outer_z = s_out * 0.86
			inner_y = -0.06 + cos(_flap_phase) * 0.16
			target_pitch = -0.06 + s_in * 0.10
			body_bob_y = -s_in * 0.048
		Mode.MELEE_WINDUP:
			var p := 1.0 - clampf(_mode_timer / MELEE_WINDUP_TIME, 0.0, 1.0)
			var flutter := sin(_flap_phase)
			target_pitch = lerpf(0.05, 0.42, p)
			inner_z = lerpf(0.25, 0.88, p) + flutter * 0.42
			inner_y = lerpf(-0.12, -0.45, p)
			outer_z = -0.25 + flutter * 0.35
			body_bob_y = -flutter * 0.028
		Mode.MELEE_STRIKE:
			target_pitch = -0.36
			inner_z = -0.78
			inner_y = 0.42
			outer_z = -0.45
		Mode.DASH_WINDUP:
			var p := 1.0 - clampf(_mode_timer / DASH_WINDUP_TIME, 0.0, 1.0)
			var flutter := sin(_flap_phase)
			target_pitch = lerpf(0.02, 0.26, p)
			inner_z = lerpf(0.35, 1.02, p) + flutter * 0.36
			inner_y = lerpf(-0.18, -0.52, p)
			outer_z = -0.30 + flutter * 0.32
			body_jitter_x = sin(_flap_phase * 2.0) * 0.024 * p
		Mode.DASH_RUSH:
			target_pitch = -0.34
			inner_z = -0.18
			inner_y = -0.85
			outer_z = -0.52
		Mode.MELEE_RECOVER, Mode.DASH_RECOVER:
			var s_in := sin(_flap_phase)
			var s_out := sin(_flap_phase - 0.80)
			inner_z = 0.05 + s_in * 0.92
			outer_z = s_out * 0.72
			inner_y = -0.08 + cos(_flap_phase) * 0.12
			target_pitch = 0.06
			body_bob_y = -s_in * 0.036
		Mode.RETREAT:
			var s_in := sin(_flap_phase)
			var s_out := sin(_flap_phase - 0.85)
			inner_z = 0.12 + s_in * 1.18
			outer_z = s_out * 0.92
			inner_y = -0.14 + cos(_flap_phase) * 0.18
			target_pitch = 0.48
			body_bob_y = -s_in * 0.055

	# Snap directly on each posterized step (no frame-blending smoothing)
	_body_root.position.x = body_jitter_x
	_body_root.position.y = body_bob_y
	_body_root.rotation.x = target_pitch
	# Left wing (side = -1): positive Z raises tip when negated; mirror right wing (side = +1).
	_wing_l_inner.rotation.z = -inner_z
	_wing_r_inner.rotation.z = inner_z
	_wing_l_inner.rotation.y = -inner_y
	_wing_r_inner.rotation.y = inner_y
	if _wing_l_outer != null and _wing_r_outer != null:
		_wing_l_outer.rotation.z = -outer_z
		_wing_r_outer.rotation.z = outer_z


func _strike_current_player(damage: float, status_amount: float, impulse: Vector3, source: String) -> void:
	if not is_instance_valid(_player):
		return
	if _player.is_in_group("network_players"):
		var network := get_tree().get_first_node_in_group("shared_enemy_network") if is_inside_tree() else null
		if network != null and network.has_method("strike_player"):
			network.strike_player(_player, damage, impulse, source, {_get_attack_status_id(): status_amount})
		return
	if _player.has_method("get_mass_scaled_impact_velocity"):
		impulse = _player.get_mass_scaled_impact_velocity(impulse)
	InteractionResolver.apply_damage_points(_player, damage, {"source": source, "direct": true})
	var status_id := _get_attack_status_id()
	if status_amount > 0.0 and not status_id.is_empty():
		InteractionResolver.resolve(_player, {status_id: status_amount}, {"source": source, "direct": true})
	if _player.has_method("launch_from_trap"):
		_player.launch_from_trap(impulse)


func _hit_by_loose_item(body: Node3D) -> void:
	var network := _enemy_network()
	if network != null and network.is_replica():
		return
	if not body is PhysicalItem or mode == Mode.STONE or hp <= 0.0 or body.is_claimed:
		return
	var towards := (global_position - body.global_position).normalized()
	var closing: float = body.linear_velocity.dot(towards)
	if closing < 2.2:
		return
	var force: float = body.get_total_mass() * closing
	if force >= 0.5:
		InteractionResolver.apply_damage_points(self, clampf(force * 8.0, 3.0, 30.0), {"source": "投掷物"})


func apply_knockback(impulse: Vector3) -> void:
	if mode == Mode.STONE or hp <= 0.0:
		return
	var scaled := impulse * 1.2
	var horiz := Vector2(_knockback_velocity.x + scaled.x, _knockback_velocity.z + scaled.z)
	if horiz.length() > 15.0:
		horiz = horiz.normalized() * 15.0
	var vy := clampf(_knockback_velocity.y + scaled.y, -5.5, 5.5)
	_knockback_velocity = Vector3(horiz.x, vy, horiz.y)


func launch_from_explosion(impulse: Vector3) -> void:
	if mode == Mode.STONE or hp <= 0.0:
		return
	velocity = impulse
	_knockback_timer = 0.28


func launch_from_trap(launch: Vector3) -> void:
	launch_from_explosion(launch)


func get_interaction_responses(_context: Dictionary) -> Dictionary:
	if mode == Mode.STONE or hp <= 0.0:
		return {}
	var responses := effects.get_responses().merged(InteractionResolver.RESTORATION_RESPONSES).merged(DAMAGE_RESPONSES)
	var immune_id := _get_immune_status_id()
	if not immune_id.is_empty():
		responses.erase(immune_id)
	return responses


func apply_interaction(accepted: Dictionary, context: Dictionary) -> Dictionary:
	if mode == Mode.STONE or hp <= 0.0:
		return {}
	var network := _enemy_network()
	if network != null and network.is_replica():
		network.forward_hit(self, accepted, context)
		return {"damaged": true, "tool_wear": 2.0}
	var filtered := accepted.duplicate()
	var immune_id := _get_immune_status_id()
	if not immune_id.is_empty():
		filtered.erase(immune_id)
	var result := effects.apply_properties(filtered)
	var dmg_mult := effects.get_damage_taken_multiplier()
	var loss := 0.0
	var pending_recovery := {}
	for channel in InteractionResolver.SIGNED_RESTORATION:
		if not filtered.has(channel):
			continue
		var amount := InteractionResolver.restoration_amount(channel, filtered[channel], MAX_HP)
		if amount < 0.0:
			var before := hp
			hp = maxf(hp + amount * dmg_mult, 0.0)
			result[channel] = hp - before
			loss += maxf(0.0, before - hp)
		elif amount > 0.0:
			pending_recovery[channel] = amount
	for channel in DAMAGE_RESPONSES:
		if not filtered.has(channel):
			continue
		var amount := float(filtered[channel])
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
		_selectable(false)
		set_physics_process(false)
		if is_inside_tree():
			var chip_colors := _get_death_chip_colors()
			if chip_colors.size() >= 1:
				get_tree().call_group("world_particles", "harvest_chips", global_position, chip_colors[0], 5)
			if chip_colors.size() >= 2:
				get_tree().call_group("world_particles", "harvest_chips", global_position, chip_colors[1], 4)
			get_tree().call_group("world_particles", "dust", global_position, 0.9)
			var drop_id := _get_drop_item_id()
			if drop_id == "mat_night_frost_fruit":
				HuntLoot.spawn(self, "frost_bat", _rng)
			else:
				get_tree().call_group("world_loot_spawners", "spawn_burst_loot", drop_id, 1, global_position)
		queue_free()
	else:
		if direct_hit:
			_trigger_hit_flash()
			_shake(clampf(0.20 + loss * 0.005, 0.20, 0.30))
		var hit_from: Variant = context.get("hit_from", Vector3.INF)
		var ref_pos: Vector3 = hit_from if hit_from is Vector3 and (hit_from as Vector3).is_finite() else Vector3.INF
		_player = _find_nearest_player(ref_pos)
		var eff_leash := _effective_leash_range()
		var eff_aggro := _effective_aggro_range()
		if mode == Mode.DORMANT or mode == Mode.WANDER:
			if is_instance_valid(_player) and _flat(_player.global_position - global_position).length() <= eff_leash:
				_enter(Mode.SWOOP)
			elif mode == Mode.DORMANT:
				_enter(Mode.WANDER)
		if String(context.get("source", "")) != "燃烧":
			var attacker_pos := ref_pos if ref_pos.is_finite() else (_player.global_position if is_instance_valid(_player) else Vector3.INF)
			var attacker_dist := _flat(attacker_pos - global_position).length() if attacker_pos.is_finite() else INF
			var out_of_sight := attacker_dist > eff_leash or (mode in [Mode.DORMANT, Mode.WANDER] and attacker_dist > eff_aggro)
			if out_of_sight:
				_blind_panic_timer = 5.0
				_blind_panic_retarget = _rng.randf_range(0.95, 1.25)
				_blind_panic_hint = _flat(attacker_pos - global_position).normalized() if attacker_pos.is_finite() else Vector3.ZERO
				_blind_panic_dir = _pick_blind_panic_dir(_blind_panic_hint)
				if mode == Mode.DORMANT:
					_enter(Mode.WANDER)

	result["damaged"] = true
	result["tool_wear"] = 1.5
	return result


func tick_status_effects(dt: float) -> void:
	var network := _enemy_network()
	if network != null and network.is_replica():
		return
	_flame_interval = maxf(0.0, _flame_interval - dt)
	var burning := effects.get_strength(StatusEffects.BURNING)
	if _flame_interval <= 0.0 and burning > 0.0 and hp > 0.0 and is_inside_tree():
		get_tree().call_group("world_particles", "actor_flames", global_position + Vector3.UP * 0.25, 0.48, burning)
		_flame_interval = 0.075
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


func get_hover_info(detailed: bool = false) -> Dictionary:
	var body := "夜间寒霜掠食者"
	if detailed:
		body = "仅在夜晚出没的低空飞行掠食者，免疫冰霜，擅长扑咬与高速俯冲并附带霜寒效果，黎明时会升空撤离。\n体力 %.0f / %.0f" % [hp, MAX_HP]
		body += "\n击败可得%s。也可采摘夜间绽放的夜霜果。" % HuntLoot.describe("frost_bat")
		var status := effects.describe()
		if not status.is_empty():
			body += "\n" + status
	return {
		"title": "寒霜蝙蝠",
		"body": body,
		"accent": Color("#8ee4ff"),
	}
