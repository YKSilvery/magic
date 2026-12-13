class_name AncientLaserPillar
extends StaticBody3D

const HuntLoot := preload("res://scripts/data/hunt_loot.gd")
const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
const ActorStatusVisuals := preload("res://scripts/visual/actor_status_visuals.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")
const WorldHPBar := preload("res://scripts/visual/world_hp_bar.gd")
const EcoFaction := preload("res://scripts/core/eco_faction.gd")
const WorldStimulus := preload("res://scripts/core/world_stimulus.gd")
const Combustion := preload("res://scripts/interaction/combustion.gd")
const TreasureChest := preload("res://scripts/world/treasure_chest.gd")
const LASER_BEAM_SHADER := preload("res://shaders/laser_beam.gdshader")
const PILLAR_STONE_SHADER := preload("res://shaders/ancient_pillar_stone.gdshader")

enum Mode { SEALED, WAKING, IDLE_NIGHT, AIMING, FIRING, COOLDOWN, STONE }

const MAX_HP := 240.0
const ACTIVE_RANGE := 32.0
const DETECT_RANGE := 15.0
const LASER_RANGE := 42.0
const NIGHT_WAKE_DAYLIGHT := 0.38
const DAY_SEAL_DAYLIGHT := 0.42
const UNFOLD_SPEED := 1.45
const WAKING_DURATION := 0.72
const AIM_DURATION := 1.25
const AIM_LOCK_LAST := 0.28
const FIRE_DURATION := 2.4
const COOLDOWN_DURATION := 2.0
const LASER_DAMAGE := 15.0
const LASER_BURN_STRENGTH := 0.45
const LASER_KNOCKBACK := 5.4
const LASER_HIT_COOLDOWN := 0.50
const FIRE_TRACK_MAX_SPEED := 4.45     # > GameConfig.BASE_GROUND_SPEED (4.0 m/s) to pressure normal walking
const FIRE_TRACK_STIFFNESS := 6.5      # 2nd-order spring gain (softer, heavier tracking)
const FIRE_TRACK_DAMPING := 1.85       # underdamped (zeta ~0.36) so lateral jukes overshoot & curve back cleanly
const FIRE_TRACK_MAX_ACCEL := 6.2      # weighty finite acceleration for tangible beam inertia
const FIRE_BLIND_THRESHOLD := 0.25     # blind strength that breaks laser target lock
const FIRE_BLIND_DRIFT_ACCEL := 4.4    # erratic drift when blinded
const GROUND_BURN_SPACING := 0.75
const GROUND_BURN_INTERVAL := 0.20
const GROUND_BURN_RADIUS := 0.78
const GROUND_BURN_STRENGTH := 0.42
const GROUND_BURN_DURATION := 2.2
const GROUND_BURN_TICK_INTERVAL := 0.25
const MAX_ACTIVE_BURN_PATCHES := 16
const PILLAR_HEIGHT := 2.64
const PILLAR_WIDTH := 0.86
const EMITTER_HEIGHT := 1.77
const SHELL_LIFT_HEIGHT := 0.78
const HIT_FLASH_DURATION := 0.14
const SCAN_INTERVAL := 0.22
const TURRET_TURN_SPEED := 5.2
const GROUND_AIM_HEIGHT := 0.08
const GROUND_PROBE_UP := 0.5
const GROUND_PROBE_DOWN := 6.0
# Guarded-chest mechanism: a disturbed chest sends energy down its trench and wakes the pillar by day.
const MECHANISM_RESEAL_DELAY := 12.0   # day-awake pillar reseals after no player is within ACTIVE_RANGE this long
const MECHANISM_FALLBACK_PULSE := 1.8  # wake delay when no trench is linked

const DAMAGE_RESPONSES := {
	"impact": 0.85,
	"pick": 1.2,
	"cut": 0.25,
	InteractionResolver.DAMAGE_STRENGTH: 1.0,
}

# Shared static meshes across all pillar instances.
static var _shared_lower_z_mesh: ArrayMesh = null
static var _shared_upper_z_mesh: ArrayMesh = null
static var _shared_crystal_mesh: ArrayMesh = null
static var _shared_plinth_bottom_mesh: ArrayMesh = null
static var _shared_plinth_mid_mesh: ArrayMesh = null
static var _shared_plinth_groove_mesh: BoxMesh = null
static var _shared_corner_foot_mesh: ArrayMesh = null
static var _shared_corner_foot_broken_mesh: ArrayMesh = null
static var _shared_cap_collar_mesh: BoxMesh = null
static var _shared_cap_mid_mesh: ArrayMesh = null
static var _shared_cap_top_mesh: ArrayMesh = null
static var _shared_cap_finial_mesh: ArrayMesh = null
static var _shared_rubble_a_mesh: ArrayMesh = null
static var _shared_rubble_b_mesh: ArrayMesh = null
static var _shared_moss_a_mesh: ArrayMesh = null
static var _shared_moss_b_mesh: ArrayMesh = null
static var _shared_flute_mesh: BoxMesh = null
static var _shared_seam_horiz_mesh: BoxMesh = null
static var _shared_seam_diag_mesh: BoxMesh = null
static var _shared_seam_side_mesh: BoxMesh = null
static var _shared_spine_mesh: CylinderMesh = null
static var _shared_collar_ring_mesh: CylinderMesh = null
static var _shared_ring_mesh: TorusMesh = null
static var _shared_bezel_mesh: CylinderMesh = null
static var _shared_aim_beam_mesh: CylinderMesh = null
static var _shared_laser_inner_mesh: CylinderMesh = null
static var _shared_laser_outer_mesh: CylinderMesh = null
static var _shared_laser_halo_mesh: CylinderMesh = null
static var _shared_flare_sphere_mesh: SphereMesh = null

var effects := StatusEffects.new()
var mode: Mode = Mode.SEALED
var hp: float = MAX_HP
var decay: float = 0.0

var _is_setup := false
var _unfold_t: float = 0.0
var _mode_timer: float = 0.0
var _scan_timer: float = 0.0
var _hit_flash: float = 0.0
var _frost_visual: float = 0.0
var _clank_shake: float = 0.0
var _flame_interval: float = 0.0
var _spark_interval: float = 0.0
var _stimulus_interval: float = 0.0
var _pulse_phase: float = 0.0
var _crystal_spin: float = 0.0
var _beam_length: float = LASER_RANGE
var _aim_dir: Vector3 = Vector3.FORWARD
var _aim_locked: bool = false
var _aim_flicker_on: bool = false
var _aim_flicker_timer: float = 0.0
var _fade_flicker_on: bool = false
var _fade_flicker_timer: float = 0.0
var _target: Node3D = null
var _beam_focus_pos: Vector3 = Vector3.ZERO
var _beam_focus_vel: Vector3 = Vector3.ZERO
var _blind_drift_phase: float = 0.0
var _hit_targets: Dictionary = {}
var _has_last_burn_pos: bool = false
var _last_burn_pos: Vector3 = Vector3.ZERO
var _ground_burn_timer: float = 0.0
var _burn_patch_tick_timer: float = 0.0
var _burn_patches: Array[Dictionary] = []
var _rng := RandomNumberGenerator.new()

var _guard_chest: Node3D = null
var _guard_cage: Node3D = null
var _guard_trench: Node3D = null
var _guard_spent := false
var _guard_cage_disturbed := false
var _guard_pulse_pending := false
var _guard_pulse_timer := 0.0
var _mechanism_awake := false
var _mechanism_absent_timer := 0.0

var _pillar_root: Node3D = null
var _shell_lower: Node3D = null
var _shell_upper: Node3D = null
var _core_root: Node3D = null
var _turret: Node3D = null
var _focus_crystal: MeshInstance3D = null
var _emitter_ring_outer: MeshInstance3D = null
var _emitter_ring_inner: MeshInstance3D = null
var _core_light: OmniLight3D = null
var _impact_light: OmniLight3D = null
var _aim_beam: MeshInstance3D = null
var _laser_outer: MeshInstance3D = null
var _laser_inner: MeshInstance3D = null
var _laser_halo: MeshInstance3D = null
var _muzzle_flare: MeshInstance3D = null
var _impact_flare: MeshInstance3D = null
var _hp_bar_mesh: MeshInstance3D = null
var _hp_bar_mat: ShaderMaterial = null

var _core_mat: ShaderMaterial = null
var _seam_mat: ShaderMaterial = null
var _aim_beam_mat: ShaderMaterial = null
var _laser_outer_mat: ShaderMaterial = null
var _laser_inner_mat: ShaderMaterial = null
var _laser_halo_mat: ShaderMaterial = null
var _flare_mat: ShaderMaterial = null
var _shell_materials: Array[ShaderMaterial] = []


func _ready() -> void:
	if not _is_setup:
		setup()


func setup() -> void:
	if _is_setup:
		return
	_is_setup = true

	EcoFaction.set_faction(self, EcoFaction.ANCIENT)
	add_to_group("ancient_laser_pillars")
	add_to_group("network_enemies")
	add_to_group("enemies")
	add_to_group("collapse_enemies")
	add_to_group("interactables")

	collision_layer = 2 | 16 | 128
	collision_mask = 1

	_rng.seed = hash(position) ^ 0x5A4C5350
	_pulse_phase = _rng.randf() * TAU

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(PILLAR_WIDTH, PILLAR_HEIGHT, PILLAR_WIDTH)
	col.shape = box
	col.position.y = PILLAR_HEIGHT * 0.5
	add_child(col)

	_ensure_shared_meshes()
	_build_visuals()
	_build_hp_bar()
	_build_loose_item_sensor()

	var is_night := DayNightController.current_daylight < NIGHT_WAKE_DAYLIGHT
	if is_night:
		_unfold_t = 0.0
		_enter(Mode.WAKING)
	else:
		_unfold_t = 0.0
		_enter(Mode.SEALED)
	_apply_unfold_visuals(0.0)


static func _ensure_shared_meshes() -> void:
	if _shared_lower_z_mesh != null:
		return

	var hw := PILLAR_WIDTH * 0.5
	var hd := PILLAR_WIDTH * 0.5
	var y0 := 0.36
	var y_low := 1.04
	var y_high := 1.72
	var y_top := 2.36
	var ramp_x := 0.22

	# Lower shell: clamped y = clamp(x, min, max) ramp profile along the top edge,
	# with crisp angular weathered chips along the outer edges.
	var lower_poly := PackedVector2Array([
		Vector2(-hw + 0.025, y0),
		Vector2(hw - 0.035, y0),
		Vector2(hw, y0 + 0.06),
		Vector2(hw, 0.52),
		Vector2(hw - 0.045, 0.58),
		Vector2(hw, 0.65),
		Vector2(hw, 1.14),
		Vector2(hw - 0.075, 1.24),
		Vector2(hw - 0.055, 1.38),
		Vector2(hw, 1.47),
		Vector2(hw, y_high),
		Vector2(ramp_x, y_high),
		Vector2(-ramp_x, y_low),
		Vector2(-hw, y_low),
		Vector2(-hw, 0.78),
		Vector2(-hw + 0.065, 0.70),
		Vector2(-hw + 0.045, 0.58),
		Vector2(-hw, 0.50),
	])
	_shared_lower_z_mesh = _build_extruded_poly_mesh(lower_poly, -hd, hd)

	# Upper shell (lid): complementary clamped-ramp underside so it lifts straight vertically,
	# with a weathered chip on the upper-left edge and a chipped top-right shoulder.
	var upper_poly := PackedVector2Array([
		Vector2(-hw + 0.045, y_top),
		Vector2(-hw, y_top - 0.07),
		Vector2(-hw, 2.06),
		Vector2(-hw + 0.075, 1.96),
		Vector2(-hw + 0.050, 1.82),
		Vector2(-hw, 1.74),
		Vector2(-hw, y_low),
		Vector2(-ramp_x, y_low),
		Vector2(ramp_x, y_high),
		Vector2(hw, y_high),
		Vector2(hw, 2.14),
		Vector2(hw - 0.075, 2.26),
		Vector2(hw - 0.090, y_top),
	])
	_shared_upper_z_mesh = _build_extruded_poly_mesh(upper_poly, -hd, hd)

	_shared_crystal_mesh = _build_octahedron_mesh(0.17, 0.30)

	# Weathered, chipped-corner stepped plinth slabs (CW in XZ when viewed from +Y)
	_shared_plinth_bottom_mesh = _build_chipped_slab_mesh(PackedVector2Array([
		Vector2(-0.54, -0.58),
		Vector2(0.46, -0.58),
		Vector2(0.58, -0.44),
		Vector2(0.58, 0.42),
		Vector2(0.38, 0.56), # Chipped front-right corner
		Vector2(-0.46, 0.58),
		Vector2(-0.58, 0.46),
		Vector2(-0.58, -0.42),
	]), 0.0, 0.16, 0.96)

	_shared_plinth_mid_mesh = _build_chipped_slab_mesh(PackedVector2Array([
		Vector2(-0.42, -0.49), # Chipped back-left corner
		Vector2(0.44, -0.49),
		Vector2(0.49, -0.40),
		Vector2(0.49, 0.42),
		Vector2(0.40, 0.49),
		Vector2(-0.44, 0.49),
		Vector2(-0.49, 0.36),
		Vector2(-0.49, -0.34),
	]), 0.16, 0.32, 0.95)

	_shared_plinth_groove_mesh = BoxMesh.new()
	_shared_plinth_groove_mesh.size = Vector3(0.80, 0.05, 0.80)

	# Intact chamfered corner buttress foot + broken stub variant
	_shared_corner_foot_mesh = _build_chipped_slab_mesh(PackedVector2Array([
		Vector2(-0.09, -0.11),
		Vector2(0.09, -0.11),
		Vector2(0.11, -0.08),
		Vector2(0.11, 0.09),
		Vector2(0.07, 0.11),
		Vector2(-0.10, 0.11),
		Vector2(-0.11, 0.07),
		Vector2(-0.11, -0.08),
	]), 0.0, 0.28, 0.86)

	_shared_corner_foot_broken_mesh = _build_chipped_slab_mesh(PackedVector2Array([
		Vector2(-0.08, -0.09),
		Vector2(0.06, -0.09),
		Vector2(0.09, -0.02),
		Vector2(0.05, 0.08),
		Vector2(-0.09, 0.08),
		Vector2(-0.10, 0.01),
	]), 0.0, 0.15, 0.72)

	# Weathered stepped crown cap (rides on upper lid; bold broken corner on front-right)
	_shared_cap_collar_mesh = BoxMesh.new()
	_shared_cap_collar_mesh.size = Vector3(0.78, 0.05, 0.78)

	_shared_cap_mid_mesh = _build_chipped_slab_mesh(PackedVector2Array([
		Vector2(-0.46, -0.51),
		Vector2(0.46, -0.51),
		Vector2(0.51, -0.43),
		Vector2(0.51, 0.20), # Dramatic broken front-right cornice corner
		Vector2(0.24, 0.49),
		Vector2(-0.44, 0.51),
		Vector2(-0.51, 0.43),
		Vector2(-0.51, -0.41),
	]), 2.41, 2.54, 1.03)

	_shared_cap_top_mesh = _build_chipped_slab_mesh(PackedVector2Array([
		Vector2(-0.24, -0.38), # Broken back-left corner
		Vector2(0.34, -0.38),
		Vector2(0.38, -0.31),
		Vector2(0.38, 0.32),
		Vector2(0.30, 0.38),
		Vector2(-0.34, 0.38),
		Vector2(-0.38, 0.30),
		Vector2(-0.38, -0.22),
	]), 2.54, 2.63, 0.92)

	_shared_cap_finial_mesh = _build_chipped_slab_mesh(PackedVector2Array([
		Vector2(-0.15, -0.17),
		Vector2(0.14, -0.17),
		Vector2(0.17, -0.11),
		Vector2(0.15, 0.14),
		Vector2(0.08, 0.17),
		Vector2(-0.16, 0.16),
		Vector2(-0.17, 0.09),
	]), 2.63, 2.71, 0.80)

	# Fallen angular stone rubble chunks around the plinth
	_shared_rubble_a_mesh = _build_chipped_slab_mesh(PackedVector2Array([
		Vector2(-0.11, -0.09),
		Vector2(0.08, -0.11),
		Vector2(0.13, 0.02),
		Vector2(0.04, 0.11),
		Vector2(-0.10, 0.08),
	]), 0.0, 0.11, 0.62)

	_shared_rubble_b_mesh = _build_chipped_slab_mesh(PackedVector2Array([
		Vector2(-0.08, -0.07),
		Vector2(0.07, -0.08),
		Vector2(0.09, 0.04),
		Vector2(-0.02, 0.09),
		Vector2(-0.09, 0.03),
	]), 0.0, 0.075, 0.55)

	# Organic faceted moss cushions
	_shared_moss_a_mesh = _build_chipped_slab_mesh(PackedVector2Array([
		Vector2(-0.14, -0.11),
		Vector2(0.10, -0.13),
		Vector2(0.16, 0.01),
		Vector2(0.08, 0.12),
		Vector2(-0.11, 0.11),
		Vector2(-0.15, 0.02),
	]), 0.0, 0.048, 0.72)

	_shared_moss_b_mesh = _build_chipped_slab_mesh(PackedVector2Array([
		Vector2(-0.09, -0.08),
		Vector2(0.08, -0.09),
		Vector2(0.11, 0.03),
		Vector2(0.02, 0.10),
		Vector2(-0.10, 0.06),
	]), 0.0, 0.038, 0.68)

	# Horizontal weathered bronze trim collar band
	_shared_flute_mesh = BoxMesh.new()
	_shared_flute_mesh.size = Vector3(0.46, 0.055, PILLAR_WIDTH + 0.04)

	# Seam accent strips matching the exact clamped-ramp profile on all 4 faces
	var shelf_len := hw - ramp_x
	_shared_seam_horiz_mesh = BoxMesh.new()
	_shared_seam_horiz_mesh.size = Vector3(shelf_len + 0.015, 0.036, 0.022)

	var diag_len := Vector2(2.0 * ramp_x, y_high - y_low).length()
	_shared_seam_diag_mesh = BoxMesh.new()
	_shared_seam_diag_mesh.size = Vector3(diag_len + 0.025, 0.036, 0.022)

	_shared_seam_side_mesh = BoxMesh.new()
	_shared_seam_side_mesh.size = Vector3(0.022, 0.036, PILLAR_WIDTH + 0.012)

	# Internal mechanical core
	_shared_spine_mesh = CylinderMesh.new()
	_shared_spine_mesh.top_radius = 0.11
	_shared_spine_mesh.bottom_radius = 0.15
	_shared_spine_mesh.height = 1.75
	_shared_spine_mesh.radial_segments = 8

	_shared_collar_ring_mesh = CylinderMesh.new()
	_shared_collar_ring_mesh.top_radius = 0.24
	_shared_collar_ring_mesh.bottom_radius = 0.24
	_shared_collar_ring_mesh.height = 0.08
	_shared_collar_ring_mesh.radial_segments = 8

	_shared_ring_mesh = TorusMesh.new()
	_shared_ring_mesh.inner_radius = 0.21
	_shared_ring_mesh.outer_radius = 0.27
	_shared_ring_mesh.rings = 14
	_shared_ring_mesh.ring_segments = 8

	_shared_bezel_mesh = CylinderMesh.new()
	_shared_bezel_mesh.top_radius = 0.13
	_shared_bezel_mesh.bottom_radius = 0.17
	_shared_bezel_mesh.height = 0.15
	_shared_bezel_mesh.radial_segments = 8

	# Multi-layer glowing laser beam meshes (cylinder aligned along local +Y, height = 1.0)
	_shared_aim_beam_mesh = CylinderMesh.new()
	_shared_aim_beam_mesh.top_radius = 0.048
	_shared_aim_beam_mesh.bottom_radius = 0.048
	_shared_aim_beam_mesh.height = 1.0
	_shared_aim_beam_mesh.radial_segments = 10

	_shared_laser_inner_mesh = CylinderMesh.new()
	_shared_laser_inner_mesh.top_radius = 0.055
	_shared_laser_inner_mesh.bottom_radius = 0.055
	_shared_laser_inner_mesh.height = 1.0
	_shared_laser_inner_mesh.radial_segments = 10

	_shared_laser_outer_mesh = CylinderMesh.new()
	_shared_laser_outer_mesh.top_radius = 0.16
	_shared_laser_outer_mesh.bottom_radius = 0.16
	_shared_laser_outer_mesh.height = 1.0
	_shared_laser_outer_mesh.radial_segments = 12

	_shared_laser_halo_mesh = CylinderMesh.new()
	_shared_laser_halo_mesh.top_radius = 0.38
	_shared_laser_halo_mesh.bottom_radius = 0.38
	_shared_laser_halo_mesh.height = 1.0
	_shared_laser_halo_mesh.radial_segments = 12

	_shared_flare_sphere_mesh = SphereMesh.new()
	_shared_flare_sphere_mesh.radius = 0.42
	_shared_flare_sphere_mesh.height = 0.84
	_shared_flare_sphere_mesh.radial_segments = 14
	_shared_flare_sphere_mesh.rings = 10


static func _build_extruded_poly_mesh(
		poly: PackedVector2Array,
		z_back: float,
		z_front: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var idx := Geometry2D.triangulate_polygon(poly)
	for t in range(0, idx.size(), 3):
		var i0: int = idx[t]
		var i1: int = idx[t + 1]
		var i2: int = idx[t + 2]
		var a2: Vector2 = poly[i0]
		var b2: Vector2 = poly[i1]
		var c2: Vector2 = poly[i2]
		# Ensure CCW order (a2 -> b2 -> c2) in 2D XY before emitting front/back faces
		if (b2.x - a2.x) * (c2.y - a2.y) - (b2.y - a2.y) * (c2.x - a2.x) < 0.0:
			var tmp := b2
			b2 = c2
			c2 = tmp

		# Front face (+Z), CW winding when viewed from +Z (Godot front-facing)
		st.set_normal(Vector3.BACK)
		st.add_vertex(Vector3(a2.x, a2.y, z_front))
		st.set_normal(Vector3.BACK)
		st.add_vertex(Vector3(c2.x, c2.y, z_front))
		st.set_normal(Vector3.BACK)
		st.add_vertex(Vector3(b2.x, b2.y, z_front))

		# Back face (-Z), CW winding when viewed from -Z
		st.set_normal(Vector3.FORWARD)
		st.add_vertex(Vector3(a2.x, a2.y, z_back))
		st.set_normal(Vector3.FORWARD)
		st.add_vertex(Vector3(b2.x, b2.y, z_back))
		st.set_normal(Vector3.FORWARD)
		st.add_vertex(Vector3(c2.x, c2.y, z_back))

	# Side walls around perimeter, CW winding when viewed from outside
	var count := poly.size()
	for i in count:
		var a2: Vector2 = poly[i]
		var b2: Vector2 = poly[(i + 1) % count]
		var edge := b2 - a2
		var n := Vector3(edge.y, -edge.x, 0.0).normalized()
		var af := Vector3(a2.x, a2.y, z_front)
		var bf := Vector3(b2.x, b2.y, z_front)
		var ab := Vector3(a2.x, a2.y, z_back)
		var bb := Vector3(b2.x, b2.y, z_back)

		st.set_normal(n)
		st.add_vertex(af)
		st.set_normal(n)
		st.add_vertex(bf)
		st.set_normal(n)
		st.add_vertex(bb)

		st.set_normal(n)
		st.add_vertex(af)
		st.set_normal(n)
		st.add_vertex(bb)
		st.set_normal(n)
		st.add_vertex(ab)

	return st.commit()


static func _build_chipped_slab_mesh(
		rim: PackedVector2Array,
		y_bot: float,
		y_top: float,
		top_scale: float = 0.96) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var count := rim.size()
	var center_xz := Vector2.ZERO
	for p in rim:
		center_xz += p
	center_xz /= float(max(count, 1))

	var c_top := Vector3(center_xz.x, y_top, center_xz.y)
	var c_bot := Vector3(center_xz.x, y_bot, center_xz.y)

	for i in count:
		var p: Vector2 = rim[i]
		var q: Vector2 = rim[(i + 1) % count]
		var pt := center_xz + (p - center_xz) * top_scale
		var qt := center_xz + (q - center_xz) * top_scale

		var a_top := Vector3(pt.x, y_top, pt.y)
		var b_top := Vector3(qt.x, y_top, qt.y)
		var a_bot := Vector3(p.x, y_bot, p.y)
		var b_bot := Vector3(q.x, y_bot, q.y)

		# Top face (+Y)
		st.set_normal(Vector3.UP)
		st.add_vertex(c_top)
		st.set_normal(Vector3.UP)
		st.add_vertex(a_top)
		st.set_normal(Vector3.UP)
		st.add_vertex(b_top)

		# Bottom face (-Y)
		st.set_normal(Vector3.DOWN)
		st.add_vertex(c_bot)
		st.set_normal(Vector3.DOWN)
		st.add_vertex(b_bot)
		st.set_normal(Vector3.DOWN)
		st.add_vertex(a_bot)

		# Side wall (CW from outside; exact normal accounts for bevel/taper)
		var n := (b_top - a_top).cross(a_bot - a_top).normalized()
		st.set_normal(n)
		st.add_vertex(a_top)
		st.set_normal(n)
		st.add_vertex(a_bot)
		st.set_normal(n)
		st.add_vertex(b_bot)

		st.set_normal(n)
		st.add_vertex(a_top)
		st.set_normal(n)
		st.add_vertex(b_bot)
		st.set_normal(n)
		st.add_vertex(b_top)

	return st.commit()


static func _build_octahedron_mesh(radius: float, half_height: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := Vector3(0.0, half_height, 0.0)
	var bot := Vector3(0.0, -half_height, 0.0)
	var ring: Array[Vector3] = [
		Vector3(radius, 0.0, 0.0),
		Vector3(0.0, 0.0, radius),
		Vector3(-radius, 0.0, 0.0),
		Vector3(0.0, 0.0, -radius),
	]
	for i in 4:
		var a := ring[i]
		var b := ring[(i + 1) % 4]
		var n_top := (b - top).cross(a - top).normalized()
		st.set_normal(n_top)
		st.add_vertex(top)
		st.set_normal(n_top)
		st.add_vertex(a)
		st.set_normal(n_top)
		st.add_vertex(b)

		var n_bot := (a - bot).cross(b - bot).normalized()
		st.set_normal(n_bot)
		st.add_vertex(bot)
		st.set_normal(n_bot)
		st.add_vertex(b)
		st.set_normal(n_bot)
		st.add_vertex(a)
	return st.commit()


func _make_beam_material(
		core_color: Color,
		glow_color: Color,
		intensity: float,
		falloff_power: float,
		core_bias: float,
		scroll_speed: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = LASER_BEAM_SHADER
	# Draw above pond_surface (render_priority = 2) so beams & flares never sink behind water.
	mat.render_priority = 5
	mat.set_shader_parameter("core_color", core_color)
	mat.set_shader_parameter("glow_color", glow_color)
	mat.set_shader_parameter("intensity", intensity)
	mat.set_shader_parameter("falloff_power", falloff_power)
	mat.set_shader_parameter("core_bias", core_bias)
	mat.set_shader_parameter("scroll_speed", scroll_speed)
	mat.set_shader_parameter("beam_length", 8.0)
	mat.set_shader_parameter("alpha_scale", 1.0)
	return mat


func _make_stone_material(
		light_col: Color,
		dark_col: Color,
		crevice_col: Color,
		moss_amt: float,
		crack_str: float,
		grime_h: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = PILLAR_STONE_SHADER
	mat.set_shader_parameter("stone_light", light_col)
	mat.set_shader_parameter("stone_dark", dark_col)
	mat.set_shader_parameter("crevice_color", crevice_col)
	mat.set_shader_parameter("moss_amount", moss_amt)
	mat.set_shader_parameter("crack_strength", crack_str)
	mat.set_shader_parameter("grime_height", grime_h)
	return mat


func _build_visuals() -> void:
	# Weathered ancient stone palette unified with AncientPatroller & ruin stonework.
	var stone := _make_stone_material(
		Color("#b3ae99"), Color("#7d7868"), Color("#3e3a32"), 0.45, 0.72, 0.58
	)
	var pale := _make_stone_material(
		Color("#c6c2a8"), Color("#918c78"), Color("#4a453c"), 0.58, 0.65, 0.20
	)
	var dark := _make_stone_material(
		Color("#746e5f"), Color("#4f4a3f"), Color("#2c2924"), 0.35, 0.55, 0.45
	)
	var moss := ItemMeshBuilder.make_toon_material(Color("#6f844c"), Color.BLACK, 0.0, 0.0, 0.0)
	var bronze := ItemMeshBuilder.make_toon_material(Color("#7c684a"), Color.BLACK, 0.0, 0.16, 0.10)
	_seam_mat = ItemMeshBuilder.make_toon_material(Color("#4a4339"), Color("#ff2e3b"), 0.0, 0.0, 0.0)
	_core_mat = ItemMeshBuilder.make_toon_material(Color("#d92b3a"), Color("#ff2e3b"), 0.0, 0.30, 0.22)
	_shell_materials = [stone, pale, moss, dark, bronze, _seam_mat]

	_pillar_root = Node3D.new()
	add_child(_pillar_root)

	# Weathered chipped-corner stepped plinth base (anchored to ground)
	_add_piece(_pillar_root, _shared_plinth_bottom_mesh, Vector3.ZERO, stone, true)
	_add_piece(_pillar_root, _shared_plinth_mid_mesh, Vector3.ZERO, pale, true)
	_add_piece(_pillar_root, _shared_plinth_groove_mesh, Vector3(0.0, 0.345, 0.0), dark, false)

	# 3 intact chamfered corner buttresses + 1 broken stub on front-right (+X, +Z)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var is_broken: bool = sx > 0.0 and sz > 0.0
			_add_piece(
				_pillar_root,
				_shared_corner_foot_broken_mesh if is_broken else _shared_corner_foot_mesh,
				Vector3(sx * 0.44, 0.0, sz * 0.44),
				dark,
				true
			)

	# Fallen stone rubble chunks scattered around the broken corners of the plinth
	var r1 := _add_piece(_pillar_root, _shared_rubble_a_mesh, Vector3(0.64, 0.0, 0.46), stone, true)
	r1.rotation.y = 0.55
	var r2 := _add_piece(_pillar_root, _shared_rubble_b_mesh, Vector3(0.50, 0.0, 0.66), pale, true)
	r2.rotation.y = -0.82
	var r3 := _add_piece(_pillar_root, _shared_rubble_b_mesh, Vector3(-0.62, 0.0, -0.38), dark, true)
	r3.rotation.y = 1.25
	var r4 := _add_piece(_pillar_root, _shared_rubble_b_mesh, Vector3(-0.56, 0.0, 0.52), stone, true)
	r4.rotation.y = -0.35

	# Lower shell (stays anchored to the plinth)
	_shell_lower = Node3D.new()
	_pillar_root.add_child(_shell_lower)
	_add_piece(_shell_lower, _shared_lower_z_mesh, Vector3.ZERO, stone, true)

	# Weathered bronze horizontal trim strap on lower base (asymmetric/broken on one side)
	var hw := PILLAR_WIDTH * 0.5
	_add_piece(_shell_lower, _shared_flute_mesh, Vector3(-0.14, 0.46, 0.0), bronze, false)

	# Upper shell / lid (lifts straight vertically on wake) + chipped crown cap + organic moss
	_shell_upper = Node3D.new()
	_pillar_root.add_child(_shell_upper)
	_add_piece(_shell_upper, _shared_upper_z_mesh, Vector3.ZERO, pale, true)
	_add_piece(_shell_upper, _shared_cap_collar_mesh, Vector3(0.0, 2.385, 0.0), dark, false)
	_add_piece(_shell_upper, _shared_cap_mid_mesh, Vector3.ZERO, stone, true)
	_add_piece(_shell_upper, _shared_cap_top_mesh, Vector3.ZERO, pale, true)
	var finial := _add_piece(_shell_upper, _shared_cap_finial_mesh, Vector3.ZERO, bronze, true)
	finial.rotation.y = 0.08
	# Weathered bronze trim strap near upper crown
	_add_piece(_shell_upper, _shared_flute_mesh, Vector3(0.12, 2.26, 0.0), bronze, false)

	# Organic moss cushions perched on the weathered crown and plinth ledges
	var m1 := _add_piece(_shell_upper, _shared_moss_a_mesh, Vector3(-0.22, 2.62, 0.16), moss, false)
	m1.rotation.y = 0.42
	var m2 := _add_piece(_shell_upper, _shared_moss_b_mesh, Vector3(0.20, 2.62, -0.18), moss, false)
	m2.rotation.y = -0.65
	var m3 := _add_piece(_shell_upper, _shared_moss_b_mesh, Vector3(0.32, 2.53, 0.26), moss, false)
	m3.rotation.y = 1.10
	var m4 := _add_piece(_pillar_root, _shared_moss_b_mesh, Vector3(-0.40, 0.31, 0.34), moss, false)
	m4.rotation.y = 0.28

	# Crisp recessed clamped-ramp seam strips on front (+Z), back (-Z), and side (-X/+X) faces
	var ramp_x := 0.22
	var y_low := 1.04
	var y_high := 1.72
	var diag_angle := atan2(y_high - y_low, 2.0 * ramp_x)
	var seam_z := hw + 0.004
	for z_sign in [-1.0, 1.0]:
		var zpos: float = z_sign * seam_z
		# Left flat shelf at y_low
		_add_piece(_shell_lower, _shared_seam_horiz_mesh, Vector3((-hw - ramp_x) * 0.5, y_low, zpos), _seam_mat, false)
		# Rising y=x diagonal across [-ramp_x, +ramp_x]
		var diag_piece := _add_piece(_shell_lower, _shared_seam_diag_mesh, Vector3(0.0, (y_low + y_high) * 0.5, zpos), _seam_mat, false)
		diag_piece.rotation.z = diag_angle
		# Right flat shelf at y_high
		_add_piece(_shell_lower, _shared_seam_horiz_mesh, Vector3((hw + ramp_x) * 0.5, y_high, zpos), _seam_mat, false)
	# Side face horizontal seam caps (-X at y_low, +X at y_high)
	_add_piece(_shell_lower, _shared_seam_side_mesh, Vector3(-hw - 0.004, y_low, 0.0), _seam_mat, false)
	_add_piece(_shell_lower, _shared_seam_side_mesh, Vector3(hw + 0.004, y_high, 0.0), _seam_mat, false)

	# Internal mechanical / crystal laser core (revealed when upper lid lifts vertically)
	_core_root = Node3D.new()
	_pillar_root.add_child(_core_root)
	_add_piece(_core_root, _shared_spine_mesh, Vector3(0.0, 1.24, 0.0), bronze, false)
	_add_piece(_core_root, _shared_collar_ring_mesh, Vector3(0.0, 1.38, 0.0), dark, false)
	_add_piece(_core_root, _shared_collar_ring_mesh, Vector3(0.0, 2.16, 0.0), dark, false)

	_turret = Node3D.new()
	_turret.position = Vector3(0.0, EMITTER_HEIGHT, 0.0)
	_core_root.add_child(_turret)

	_emitter_ring_outer = _add_piece(_turret, _shared_ring_mesh, Vector3.ZERO, bronze, false)
	_emitter_ring_outer.rotation.x = PI * 0.5
	_emitter_ring_inner = _add_piece(_turret, _shared_ring_mesh, Vector3.ZERO, dark, false)
	_emitter_ring_inner.scale = Vector3.ONE * 0.72

	var bezel := _add_piece(_turret, _shared_bezel_mesh, Vector3(0.0, 0.0, -0.22), bronze, false)
	bezel.rotation.x = PI * 0.5

	_focus_crystal = _add_piece(_turret, _shared_crystal_mesh, Vector3.ZERO, _core_mat, false)

	# Red OmniLight3D for nighttime core glow (flares brightly when aiming/firing)
	_core_light = OmniLight3D.new()
	_core_light.position = Vector3(0.0, EMITTER_HEIGHT, 0.0)
	_core_light.light_color = Color("#ff2b3a")
	_core_light.omni_range = 4.6
	_core_light.omni_attenuation = 1.4
	_core_light.light_energy = 0.0
	_core_light.shadow_enabled = false
	_core_light.visible = false
	_core_root.add_child(_core_light)

	# Dynamic impact OmniLight3D at laser hit point
	_impact_light = OmniLight3D.new()
	_impact_light.light_color = Color("#ff4a2e")
	_impact_light.omni_range = 4.5
	_impact_light.omni_attenuation = 1.35
	_impact_light.light_energy = 0.0
	_impact_light.shadow_enabled = false
	_impact_light.visible = false
	_pillar_root.add_child(_impact_light)

	# Glowing additive aiming telegraph beam
	_aim_beam_mat = _make_beam_material(
		Color(1.0, 0.85, 0.78, 1.0),
		Color(1.0, 0.12, 0.18, 1.0),
		1.55,
		1.8,
		0.42,
		10.0
	)
	_aim_beam = _add_piece(_pillar_root, _shared_aim_beam_mesh, Vector3.ZERO, _aim_beam_mat, false)
	_aim_beam.visible = false

	# 3-layer glowing additive firing laser (white-hot core + crimson plasma + wide bloom halo)
	_laser_inner_mat = _make_beam_material(
		Color(1.0, 0.99, 0.92, 1.0),
		Color(1.0, 0.45, 0.25, 1.0),
		3.2,
		1.15,
		0.72,
		24.0
	)
	_laser_inner = _add_piece(_pillar_root, _shared_laser_inner_mesh, Vector3.ZERO, _laser_inner_mat, false)
	_laser_inner.visible = false

	_laser_outer_mat = _make_beam_material(
		Color(1.0, 0.72, 0.52, 1.0),
		Color(1.0, 0.08, 0.14, 1.0),
		2.35,
		2.2,
		0.34,
		18.0
	)
	_laser_outer = _add_piece(_pillar_root, _shared_laser_outer_mesh, Vector3.ZERO, _laser_outer_mat, false)
	_laser_outer.visible = false

	_laser_halo_mat = _make_beam_material(
		Color(1.0, 0.28, 0.20, 1.0),
		Color(1.0, 0.04, 0.10, 1.0),
		1.25,
		3.5,
		0.14,
		12.0
	)
	_laser_halo = _add_piece(_pillar_root, _shared_laser_halo_mesh, Vector3.ZERO, _laser_halo_mat, false)
	_laser_halo.visible = false

	# Additive muzzle & impact glow flare orbs
	_flare_mat = _make_beam_material(
		Color(1.0, 0.98, 0.90, 1.0),
		Color(1.0, 0.14, 0.16, 1.0),
		2.6,
		2.4,
		0.48,
		0.0
	)
	_muzzle_flare = _add_piece(_pillar_root, _shared_flare_sphere_mesh, Vector3(0.0, EMITTER_HEIGHT, 0.0), _flare_mat, false)
	_muzzle_flare.visible = false

	_impact_flare = _add_piece(_pillar_root, _shared_flare_sphere_mesh, Vector3.ZERO, _flare_mat, false)
	_impact_flare.visible = false


func _add_piece(parent: Node3D, mesh: Mesh, pos: Vector3, material: Material, cast_shadow: bool) -> MeshInstance3D:
	var piece := MeshInstance3D.new()
	piece.mesh = mesh
	piece.material_override = material
	piece.position = pos
	piece.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if cast_shadow
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	parent.add_child(piece)
	return piece


func _build_hp_bar() -> void:
	var bar := WorldHPBar.attach(self, Vector3(0.0, PILLAR_HEIGHT + 0.56, 0.0))
	_hp_bar_mesh = bar.mesh
	_hp_bar_mat = bar.material
	_update_hp_bar_visual()


func _build_loose_item_sensor() -> void:
	var sensor := Area3D.new()
	sensor.collision_layer = 0
	sensor.collision_mask = 8
	var touch := CollisionShape3D.new()
	var envelope := BoxShape3D.new()
	envelope.size = Vector3(PILLAR_WIDTH + 0.34, PILLAR_HEIGHT + 0.16, PILLAR_WIDTH + 0.34)
	touch.shape = envelope
	touch.position.y = PILLAR_HEIGHT * 0.5
	sensor.add_child(touch)
	sensor.body_entered.connect(_hit_by_loose_item)
	add_child(sensor)


func _update_hp_bar_visual() -> void:
	if _hp_bar_mesh == null or not is_instance_valid(_hp_bar_mesh):
		return
	var show_bar := mode != Mode.SEALED and mode != Mode.STONE and hp > 0.0 and hp < MAX_HP - 0.001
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


func _trigger_sealed_clank() -> void:
	_clank_shake = 0.16
	if is_inside_tree():
		var hit_pos := global_position + Vector3.UP * EMITTER_HEIGHT
		get_tree().call_group("world_particles", "harvest_chips", hit_pos, Color("#c0bda2"), 3)
		_shake(0.12)


func _enter(next: Mode) -> void:
	mode = next
	_mode_timer = 0.0
	if next == Mode.SEALED or next == Mode.STONE:
		_target = null
		_aim_locked = false
		_hide_beams()
	elif next == Mode.WAKING:
		_hide_beams()
		if is_inside_tree():
			get_tree().call_group("world_particles", "dust", global_position + Vector3.UP * 0.2, 0.85)
	elif next == Mode.IDLE_NIGHT:
		_hide_beams()
		_aim_locked = false
	elif next == Mode.AIMING:
		_aim_locked = false
		_aim_flicker_on = false
		_aim_flicker_timer = 0.0
		_hide_beams()
	elif next == Mode.FIRING:
		_hit_targets.clear()
		_has_last_burn_pos = false
		_ground_burn_timer = 0.0
		_stimulus_interval = 0.6
		_aim_beam.visible = false
		var muzzle := _get_muzzle_world_pos()
		var init_dist := clampf(_beam_length, 1.5, LASER_RANGE)
		if _is_valid_living_target(_target):
			init_dist = clampf(muzzle.distance_to(_get_target_aim_point(_target)), 1.5, LASER_RANGE)
		_beam_focus_pos = muzzle + _aim_dir * init_dist
		_beam_focus_vel = Vector3.ZERO
		_blind_drift_phase = _rng.randf_range(0.0, TAU)
		WorldStimulus.emit(WorldStimulus.SOUND, muzzle, 16.0, 0.95, 1.4, self)
		WorldStimulus.emit(WorldStimulus.HAZARD, muzzle, 14.0, 1.0, 1.0, self)
		_shake(0.28)
	elif next == Mode.COOLDOWN:
		_aim_beam.visible = false
		_fade_flicker_on = false
		_fade_flicker_timer = _rng.randf_range(0.014, 0.028)
	_update_hp_bar_visual()


func _hide_firing_beams() -> void:
	if _laser_outer != null:
		_laser_outer.visible = false
	if _laser_inner != null:
		_laser_inner.visible = false
	if _laser_halo != null:
		_laser_halo.visible = false
	if _muzzle_flare != null:
		_muzzle_flare.visible = false
	if _impact_flare != null:
		_impact_flare.visible = false
	if _impact_light != null:
		_impact_light.visible = false
		_impact_light.light_energy = 0.0


func _hide_beams() -> void:
	if _aim_beam != null:
		_aim_beam.visible = false
	_hide_firing_beams()


func _update_frost_visual(delta: float) -> void:
	var prev := _frost_visual
	_frost_visual = ActorStatusVisuals.step_frost(_frost_visual, effects, _shell_materials, delta)
	if _core_mat != null and not is_equal_approx(_frost_visual, prev):
		_core_mat.set_shader_parameter("frost_amount", _frost_visual)


# --- Guarded chest mechanism -------------------------------------------------

func link_guarded_chest(chest: Node3D, trench: Node3D = null) -> void:
	_guard_chest = chest
	_guard_trench = trench
	add_to_group("guarded_chest_pillars")
	if chest != null and is_instance_valid(chest):
		if chest.has_signal("opened") and not chest.is_connected("opened", _on_guard_chest_opened):
			chest.connect("opened", _on_guard_chest_opened)
		var cage := chest.get_node_or_null("DryThornCage")
		if cage != null and cage.has_signal("disturbed"):
			_guard_cage = cage
			_guard_cage_disturbed = bool(cage.get("was_disturbed"))
			if not cage.is_connected("disturbed", _on_guard_cage_disturbed):
				cage.connect("disturbed", _on_guard_cage_disturbed)
		if bool(chest.get("is_open")):
			_guard_spent = true
	if trench != null and trench.has_signal("pulse_arrived") and not trench.is_connected("pulse_arrived", _on_guard_pulse_arrived):
		trench.connect("pulse_arrived", _on_guard_pulse_arrived)


func has_guarded_chest() -> bool:
	return _guard_chest != null


func get_guarded_chest() -> Node3D:
	return _guard_chest if is_instance_valid(_guard_chest) else null


func get_guard_trench() -> Node3D:
	return _guard_trench if is_instance_valid(_guard_trench) else null


func is_mechanism_awake() -> bool:
	return _mechanism_awake


func is_guard_pulse_pending() -> bool:
	return _guard_pulse_pending


func _on_guard_cage_disturbed(_cage: Node) -> void:
	_guard_cage_disturbed = true
	trigger_guard_mechanism()


# Opening the lid is the trigger only when no thorn disturbance already fired one.
func _on_guard_chest_opened() -> void:
	if not _guard_cage_disturbed:
		trigger_guard_mechanism()
	_guard_spent = true


func _on_guard_pulse_arrived(_trench: Node) -> void:
	awaken_by_mechanism()


# Starts the energy pulse from the chest toward this pillar. Returns false when ignored
# (chest already opened, pulse already running, pillar already awake or destroyed).
func trigger_guard_mechanism() -> bool:
	if _guard_spent or _guard_pulse_pending or mode == Mode.STONE or hp <= 0.0:
		return false
	if mode != Mode.SEALED:
		return false
	_guard_pulse_pending = true
	var trench := get_guard_trench()
	if trench != null and trench.has_method("start_pulse"):
		trench.call("start_pulse")
	else:
		_guard_pulse_timer = MECHANISM_FALLBACK_PULSE
	return true


func awaken_by_mechanism() -> void:
	_guard_pulse_pending = false
	_guard_pulse_timer = 0.0
	if mode != Mode.SEALED or hp <= 0.0:
		return
	_mechanism_awake = true
	_mechanism_absent_timer = 0.0
	_set_trench_energized(true)
	_enter(Mode.WAKING)
	_shake(0.24)


func _end_mechanism_wake() -> void:
	_mechanism_awake = false
	_mechanism_absent_timer = 0.0
	_set_trench_energized(false)


func _set_trench_energized(on: bool) -> void:
	var trench := get_guard_trench()
	if trench != null and trench.has_method("set_energized"):
		trench.call("set_energized", on)


func enemy_network_id() -> String:
	return "pillar:" + str(Vector3i((global_position * 100.0).round()))


func enemy_network_state() -> Array:
	return [mode, hp, _unfold_t, _aim_dir, _beam_length, _aim_locked and mode == Mode.AIMING,
		_laser_inner.visible, _mechanism_awake, effects.snapshot_strengths()]


func apply_enemy_network_state(state: Array) -> void:
	mode = state[0]
	if hp > state[1]:
		_trigger_hit_flash()
	hp = state[1]
	_unfold_t = state[2]
	_aim_dir = state[3]
	_beam_length = state[4]
	_mechanism_awake = state[7]
	_guard_pulse_pending = false
	effects.load_strengths(state[8])
	_update_hp_bar_visual()
	_hide_beams()
	_orient_turret_toward(_aim_dir)
	if state[5]:
		_position_beam(_aim_beam, _aim_dir, _beam_length)
		_style_aim_beam()
		_aim_beam.visible = true
	if state[6]:
		_show_firing_beam(_get_muzzle_world_pos() + _aim_dir * _beam_length, true)


func _physics_process(delta: float) -> void:
	if mode == Mode.STONE or hp <= 0.0:
		return

	var network := _enemy_network()
	if network != null and network.is_replica():
		_update_hit_flash(delta)
		_update_frost_visual(delta)
		_pulse_phase += delta * 3.0
		_apply_unfold_visuals(delta)
		return

	if _guard_pulse_pending and get_guard_trench() == null:
		_guard_pulse_timer -= delta
		if _guard_pulse_timer <= 0.0:
			awaken_by_mechanism()

	_update_hit_flash(delta)
	_update_frost_visual(delta)
	_update_clank_shake(delta)
	_step_burn_patches(delta)
	tick_status_effects(delta)
	if hp <= 0.0:
		return
	if is_inside_tree():
		var grav_strength := effects.get_strength("gravity")
		if grav_strength > 0.01:
			ALCHEMICAL_FORCES.pull_nearby(get_tree(), global_position + Vector3.UP * 0.5, 4.8, 0.9 * grav_strength, delta, self, true)
	if effects.is_paralyzed():
		_hide_beams()
		return

	_pulse_phase = fposmod(_pulse_phase + delta * 3.0, TAU)
	var daylight := DayNightController.current_daylight

	# Night takes over a mechanism wake: normal day/night rules apply from here on.
	if _mechanism_awake and daylight < NIGHT_WAKE_DAYLIGHT:
		_end_mechanism_wake()

	# Day/night hysteresis transitions
	if mode == Mode.SEALED:
		if daylight < NIGHT_WAKE_DAYLIGHT and _within_active_range():
			_enter(Mode.WAKING)
		else:
			_unfold_t = maxf(0.0, _unfold_t - UNFOLD_SPEED * delta)
			_apply_unfold_visuals(delta)
			return
	elif daylight >= DAY_SEAL_DAYLIGHT and not _mechanism_awake:
		_enter(Mode.SEALED)
		_unfold_t = maxf(0.0, _unfold_t - UNFOLD_SPEED * delta)
		_apply_unfold_visuals(delta)
		return

	# A chest-triggered day wake keeps cycling until every player has left ACTIVE_RANGE for a while.
	if _mechanism_awake:
		if _within_active_range():
			_mechanism_absent_timer = 0.0
		else:
			_mechanism_absent_timer += delta
			if _mechanism_absent_timer >= MECHANISM_RESEAL_DELAY:
				_end_mechanism_wake()
				if daylight >= DAY_SEAL_DAYLIGHT:
					_enter(Mode.SEALED)
					_apply_unfold_visuals(delta)
					return

	# Sleep cheaply when far from all players (unless finishing an active firing/retracting phase)
	if mode == Mode.IDLE_NIGHT and not _within_active_range():
		_unfold_t = minf(1.0, _unfold_t + UNFOLD_SPEED * delta)
		_apply_unfold_visuals(delta)
		return

	_unfold_t = minf(1.0, _unfold_t + UNFOLD_SPEED * delta)
	_mode_timer += delta

	match mode:
		Mode.WAKING:
			if _unfold_t >= 0.99 and _mode_timer >= WAKING_DURATION:
				_enter(Mode.IDLE_NIGHT)
		Mode.IDLE_NIGHT:
			_scan_timer -= delta
			if _scan_timer <= 0.0:
				_scan_timer = SCAN_INTERVAL
				if effects.get_strength(StatusEffects.BLIND) >= FIRE_BLIND_THRESHOLD:
					_target = null
				else:
					_target = _find_nearest_hostile()
				if _target != null:
					_init_aim_direction(_target)
					_enter(Mode.AIMING)
		Mode.AIMING:
			_step_aiming(delta)
		Mode.FIRING:
			_step_firing(delta)
		Mode.COOLDOWN:
			_step_cooldown(delta)

	_apply_unfold_visuals(delta)


func _within_active_range() -> bool:
	if not is_inside_tree():
		return true
	var players := _gather_players()
	if players.is_empty():
		return true
	var max_sq := ACTIVE_RANGE * ACTIVE_RANGE
	for p in players:
		if global_position.distance_squared_to(p.global_position) <= max_sq:
			return true
	return false


func _gather_players() -> Array[Node3D]:
	var out: Array[Node3D] = []
	if not is_inside_tree():
		return out
	for grp in ["player", "network_players"]:
		for n in get_tree().get_nodes_in_group(grp):
			if n is Node3D and is_instance_valid(n) and not (n in out):
				out.append(n)
	return out


func _is_hostile_target(node: Node3D) -> bool:
	if node == null or not is_instance_valid(node) or node == self:
		return false
	if node.is_in_group("player") or node.is_in_group("network_players"):
		return true
	if EcoFaction.is_hostile(self, node):
		return true
	return false


func _is_valid_living_target(node: Node3D) -> bool:
	if not _is_hostile_target(node):
		return false
	var target_hp: Variant = node.get("hp")
	if target_hp is float or target_hp is int:
		if float(target_hp) <= 0.0:
			return false
	var stats: Variant = node.get("slime_stats")
	if stats is Object and is_instance_valid(stats) and bool(stats.get("is_dead")):
		return false
	return true


func _is_damageable_actor(obj: Object) -> bool:
	if obj == null or not (obj is Node3D) or not is_instance_valid(obj):
		return false
	var n := obj as Node3D
	return n.has_method("apply_interaction") or n.is_in_group("player") or n.is_in_group("network_players")


func _find_nearest_hostile(max_range: float = DETECT_RANGE) -> Node3D:
	if not is_inside_tree():
		return null
	var best: Node3D = null
	var eff_detect := max_range * effects.get_sight_range_multiplier()
	var best_sq := eff_detect * eff_detect
	var checked: Dictionary = {}
	for grp in ["player", "network_players", "enemies", "creatures", "fauna", "flora"]:
		for n in get_tree().get_nodes_in_group(grp):
			if not (n is Node3D) or not is_instance_valid(n):
				continue
			var nid := n.get_instance_id()
			if checked.has(nid):
				continue
			checked[nid] = true
			var n3 := n as Node3D
			if not _is_valid_living_target(n3):
				continue
			if PersistentBase.is_in_safe_zone(get_tree(), n3.global_position):
				continue
			var dsq := global_position.distance_squared_to(n3.global_position)
			if dsq <= best_sq:
				best_sq = dsq
				best = n3
	return best


func _is_flying_target(target: Node3D) -> bool:
	if target == null or not is_instance_valid(target):
		return false
	if (
		target.is_in_group("flying_enemies")
		or target.is_in_group("flying_creatures")
		or target.is_in_group("frost_bats")
		or target.is_in_group("night_bats")
		or target.is_in_group("crystal_floatstones")
	):
		return true
	if target.has_method("is_flying") and bool(target.call("is_flying")):
		return true
	if target is CharacterBody3D and (target as CharacterBody3D).motion_mode == CharacterBody3D.MOTION_MODE_FLOATING:
		return true
	var hover_h: Variant = target.get("_hover_height")
	if hover_h != null and float(hover_h) > 0.25:
		return true
	var const_hover: Variant = target.get("HOVER_HEIGHT")
	if const_hover != null and float(const_hover) > 0.25:
		return true
	return false


func _get_target_aim_point(target: Node3D) -> Vector3:
	if target == null or not is_instance_valid(target):
		return Vector3.ZERO
	if _is_flying_target(target):
		for child in target.get_children():
			if child is CollisionShape3D:
				var col := child as CollisionShape3D
				if not col.disabled and col.shape != null:
					return col.global_position
		return target.global_position
	var pos := target.global_position
	if is_inside_tree() and get_world_3d() != null:
		var space := get_world_3d().direct_space_state
		if space != null:
			var exclude: Array[RID] = [get_rid()]
			if target is CollisionObject3D:
				exclude.append((target as CollisionObject3D).get_rid())
			var query := PhysicsRayQueryParameters3D.create(
				pos + Vector3.UP * GROUND_PROBE_UP,
				pos - Vector3.UP * GROUND_PROBE_DOWN,
				1,
				exclude
			)
			query.collide_with_areas = false
			query.collide_with_bodies = true
			var hit := space.intersect_ray(query)
			if not hit.is_empty():
				var ground_pos: Vector3 = hit["position"]
				return Vector3(pos.x, ground_pos.y + GROUND_AIM_HEIGHT, pos.z)
	return pos + Vector3.UP * GROUND_AIM_HEIGHT


func _get_muzzle_world_pos() -> Vector3:
	return global_position + Vector3.UP * EMITTER_HEIGHT


func _init_aim_direction(target: Node3D) -> void:
	var diff := _get_target_aim_point(target) - _get_muzzle_world_pos()
	if diff.length_squared() > 0.0001:
		_aim_dir = diff.normalized()
	else:
		_aim_dir = Vector3.FORWARD


func _style_aim_beam() -> void:
	_aim_beam_mat.set_shader_parameter("beam_length", _beam_length)
	_aim_beam_mat.set_shader_parameter("intensity", 2.6)
	_aim_beam_mat.set_shader_parameter("alpha_scale", 0.96)
	_aim_beam.scale = Vector3(1.45, _beam_length, 1.45)


func _step_aiming(delta: float) -> void:
	var lock_start := AIM_DURATION - AIM_LOCK_LAST
	var blind_str := effects.get_strength(StatusEffects.BLIND)
	if blind_str >= FIRE_BLIND_THRESHOLD:
		_target = null
	if _mode_timer < lock_start:
		if blind_str < FIRE_BLIND_THRESHOLD:
			if not _is_valid_living_target(_target):
				_target = _find_nearest_hostile()
				if _target == null:
					_enter(Mode.IDLE_NIGHT)
					return
			var dist := global_position.distance_to(_target.global_position)
			if dist > DETECT_RANGE * effects.get_sight_range_multiplier() + 2.5:
				_target = null
				_enter(Mode.IDLE_NIGHT)
				return
			var desired := (_get_target_aim_point(_target) - _get_muzzle_world_pos()).normalized()
			if desired.length_squared() > 0.0001:
				_aim_dir = _aim_dir.slerp(desired, clampf(TURRET_TURN_SPEED * delta, 0.0, 1.0)).normalized()
	else:
		if not _aim_locked:
			_aim_locked = true
			_aim_flicker_on = true
			_aim_flicker_timer = _rng.randf_range(0.015, 0.032)

	_orient_turret_toward(_aim_dir)
	var progress := clampf(_mode_timer / AIM_DURATION, 0.0, 1.0)
	var pulse := 0.55 + 0.45 * sin(_mode_timer * (14.0 + progress * 22.0))

	# Charging glow orb at the muzzle
	if _muzzle_flare != null:
		_muzzle_flare.visible = true
		_muzzle_flare.global_position = _get_muzzle_world_pos()
		var charge_s := lerpf(0.22, 0.72, progress) * (1.22 if _aim_locked else (0.90 + 0.14 * pulse))
		_muzzle_flare.scale = Vector3.ONE * charge_s
		_flare_mat.set_shader_parameter("intensity", lerpf(1.2, 2.4, progress))
		_flare_mat.set_shader_parameter("alpha_scale", lerpf(0.45, 0.92, progress))

	# Show the aiming telegraph line only after tracking stops and the shot is locked,
	# flickering in via ultra-fast random on/off toggles before holding solid right before fire.
	if _aim_locked:
		var lock_elapsed := maxf(0.0, _mode_timer - lock_start)
		var lock_t := clampf(lock_elapsed / maxf(AIM_LOCK_LAST, 0.001), 0.0, 1.0)
		var hit := _raycast_beam(_aim_dir)
		_beam_length = float(hit["distance"])
		_position_beam(_aim_beam, _aim_dir, _beam_length)

		if lock_t >= 0.72:
			_aim_flicker_on = true
		else:
			_aim_flicker_timer -= delta
			if _aim_flicker_timer <= 0.0:
				_aim_flicker_on = not _aim_flicker_on
				var base_dt := lerpf(0.016, 0.028, lock_t) if _aim_flicker_on else lerpf(0.026, 0.012, lock_t)
				_aim_flicker_timer = base_dt * _rng.randf_range(0.65, 1.35)

		_aim_beam.visible = _aim_flicker_on
		if _aim_flicker_on:
			_style_aim_beam()
		if _impact_flare != null:
			if _aim_flicker_on and hit["hit"]:
				_impact_flare.visible = true
				_impact_flare.global_position = hit["position"]
				_impact_flare.scale = Vector3.ONE * 0.52
			else:
				_impact_flare.visible = false
	else:
		_aim_beam.visible = false
		if _impact_flare != null:
			_impact_flare.visible = false

	if _mode_timer >= AIM_DURATION:
		_enter(Mode.FIRING)


func _steer_firing_beam(delta: float) -> void:
	var muzzle := _get_muzzle_world_pos()
	var track_mult := clampf(effects.get_movement_multiplier(), 0.25, 1.35)
	var blind_str := effects.get_strength(StatusEffects.BLIND)

	if blind_str >= FIRE_BLIND_THRESHOLD:
		# Blinded pillar loses target lock and drifts erratically with damped inertia.
		_target = null
		_blind_drift_phase += delta * 2.5
		var horiz := Vector3(_aim_dir.x, 0.0, _aim_dir.z)
		var right := Vector3(-horiz.z, 0.0, horiz.x).normalized() if horiz.length_squared() > 0.0001 else Vector3.RIGHT
		var wander_accel := (right * sin(_blind_drift_phase) + Vector3.UP * (cos(_blind_drift_phase * 1.3) * 0.22)) * (FIRE_BLIND_DRIFT_ACCEL * clampf(blind_str, 0.35, 1.0))
		_beam_focus_vel += (wander_accel - _beam_focus_vel * (FIRE_TRACK_DAMPING * 0.85)) * delta
		var blind_max_spd := FIRE_TRACK_MAX_SPEED * 0.45 * track_mult
		if _beam_focus_vel.length_squared() > blind_max_spd * blind_max_spd:
			_beam_focus_vel = _beam_focus_vel.normalized() * blind_max_spd
		_beam_focus_pos += _beam_focus_vel * delta
	else:
		var sight_range := LASER_RANGE * effects.get_sight_range_multiplier()
		var nearest := _find_nearest_hostile(sight_range)
		if nearest != null:
			_target = nearest
		elif not _is_valid_living_target(_target) or muzzle.distance_to(_get_target_aim_point(_target)) > sight_range:
			_target = null

		if _target != null:
			var target_pos := _get_target_aim_point(_target)
			var err := target_pos - _beam_focus_pos
			var desired_accel := err * (FIRE_TRACK_STIFFNESS * track_mult) - _beam_focus_vel * FIRE_TRACK_DAMPING
			var max_accel := FIRE_TRACK_MAX_ACCEL * track_mult
			if desired_accel.length_squared() > max_accel * max_accel:
				desired_accel = desired_accel.normalized() * max_accel
			_beam_focus_vel += desired_accel * delta
			var max_spd := FIRE_TRACK_MAX_SPEED * track_mult
			if _beam_focus_vel.length_squared() > max_spd * max_spd:
				_beam_focus_vel = _beam_focus_vel.normalized() * max_spd
			_beam_focus_pos += _beam_focus_vel * delta
		else:
			# No valid target in sight: smoothly damp residual momentum.
			_beam_focus_vel = _beam_focus_vel.move_toward(Vector3.ZERO, FIRE_TRACK_MAX_ACCEL * delta)
			_beam_focus_pos += _beam_focus_vel * delta

	var to_focus := _beam_focus_pos - muzzle
	var fdist := to_focus.length()
	if fdist < 1.2:
		to_focus = _aim_dir * 1.2
		_beam_focus_pos = muzzle + to_focus
		fdist = 1.2
	elif fdist > LASER_RANGE:
		to_focus = to_focus * (LASER_RANGE / fdist)
		_beam_focus_pos = muzzle + to_focus
		fdist = LASER_RANGE
	_aim_dir = to_focus / fdist


func _maybe_spawn_ground_burn(hit: Dictionary, delta: float) -> void:
	_ground_burn_timer = maxf(0.0, _ground_burn_timer - delta)
	if not bool(hit.get("hit", false)) or not is_inside_tree():
		return
	var collider: Object = hit.get("collider", null)
	if collider != null and _is_damageable_actor(collider):
		return
	var normal: Vector3 = hit.get("normal", Vector3.UP)
	if normal.y < 0.45:
		return
	var hit_pos: Vector3 = hit["position"]
	var moved_far := (not _has_last_burn_pos) or (hit_pos.distance_squared_to(_last_burn_pos) >= GROUND_BURN_SPACING * GROUND_BURN_SPACING)
	if not moved_far and _ground_burn_timer > 0.0:
		return
	_spawn_ground_burn_patch(hit_pos)


func _spawn_ground_burn_patch(pos: Vector3) -> void:
	_last_burn_pos = pos
	_has_last_burn_pos = true
	_ground_burn_timer = GROUND_BURN_INTERVAL
	if not is_inside_tree():
		return
	var tree := get_tree()
	if get_world_3d() != null:
		Combustion.burst(
			self,
			pos,
			{StatusEffects.BURNING: GROUND_BURN_STRENGTH},
			{"radius": GROUND_BURN_RADIUS, "explosive": false, "burning": true},
			self
		)
	else:
		tree.call_group("world_particles", "combustion_burst", pos, GROUND_BURN_RADIUS, false)
	tree.call_group("world_particles", "ember_ash", pos, GROUND_BURN_RADIUS, 0.8)
	tree.call_group("world_particles", "actor_flames", pos, GROUND_BURN_RADIUS * 0.55, 0.75, false)
	WorldStimulus.emit(WorldStimulus.HAZARD, pos, 5.5, 0.65, 0.8, self)
	if _burn_patches.size() >= MAX_ACTIVE_BURN_PATCHES:
		_burn_patches.pop_front()
	_burn_patches.append({
		"pos": pos,
		"age": 0.0,
		"radius": GROUND_BURN_RADIUS,
	})


func _step_burn_patches(delta: float) -> void:
	if _burn_patches.is_empty():
		return
	for i in range(_burn_patches.size() - 1, -1, -1):
		var patch := _burn_patches[i]
		var age: float = float(patch["age"]) + delta
		if age >= GROUND_BURN_DURATION:
			_burn_patches.remove_at(i)
		else:
			patch["age"] = age
	if _burn_patches.is_empty() or not is_inside_tree():
		return
	_burn_patch_tick_timer -= delta
	if _burn_patch_tick_timer > 0.0:
		return
	_burn_patch_tick_timer = GROUND_BURN_TICK_INTERVAL
	var tree := get_tree()
	var checked: Dictionary = {}
	for grp in ["player", "network_players", "enemies", "creatures", "fauna", "flora"]:
		for n in tree.get_nodes_in_group(grp):
			if not (n is Node3D) or not is_instance_valid(n):
				continue
			var nid := n.get_instance_id()
			if checked.has(nid):
				continue
			checked[nid] = true
			var n3 := n as Node3D
			if not _is_valid_living_target(n3):
				continue
			var npos := n3.global_position
			for patch in _burn_patches:
				var ppos: Vector3 = patch["pos"]
				var r: float = float(patch["radius"])
				var dx := npos.x - ppos.x
				var dz := npos.z - ppos.z
				var dy := absf(npos.y - ppos.y)
				if dx * dx + dz * dz <= r * r and dy <= 1.1:
					if n3.is_in_group("network_players"):
						var network := _enemy_network()
						if network != null and network.has_method("strike_player"):
							network.strike_player(n3, 0.0, Vector3.ZERO, "古代激光焦痕", {StatusEffects.BURNING: GROUND_BURN_STRENGTH * 0.65})
					else:
						InteractionResolver.resolve(n3, {StatusEffects.BURNING: GROUND_BURN_STRENGTH * 0.65}, {
							"source": "古代激光焦痕",
							"direct": false,
							"hit_from": ppos,
						})
					break


func _show_firing_beam(hit_pos: Vector3, hit_surface: bool) -> void:
	_position_beam(_laser_inner, _aim_dir, _beam_length)
	_position_beam(_laser_outer, _aim_dir, _beam_length)
	_position_beam(_laser_halo, _aim_dir, _beam_length)

	var shimmer := 0.94 + 0.14 * sin(_mode_timer * 54.0)
	var halo_pulse := 1.0 + 0.18 * sin(_mode_timer * 32.0)
	_laser_inner.scale = Vector3(shimmer, _beam_length, shimmer)
	_laser_outer.scale = Vector3(shimmer * 1.05, _beam_length, shimmer * 1.05)
	_laser_halo.scale = Vector3(halo_pulse, _beam_length, halo_pulse)

	_laser_inner_mat.set_shader_parameter("beam_length", _beam_length)
	_laser_inner_mat.set_shader_parameter("alpha_scale", 1.0)
	_laser_outer_mat.set_shader_parameter("beam_length", _beam_length)
	_laser_outer_mat.set_shader_parameter("alpha_scale", 1.0)
	_laser_halo_mat.set_shader_parameter("beam_length", _beam_length)
	_laser_halo_mat.set_shader_parameter("alpha_scale", 0.92)

	_laser_inner.visible = true
	_laser_outer.visible = true
	_laser_halo.visible = true

	# Blazing muzzle and impact flares + dynamic impact light
	var flare_pulse := 1.0 + 0.16 * sin(_mode_timer * 60.0)
	_flare_mat.set_shader_parameter("intensity", 3.2)
	_flare_mat.set_shader_parameter("alpha_scale", 1.0)
	if _muzzle_flare != null:
		_muzzle_flare.visible = true
		_muzzle_flare.global_position = _get_muzzle_world_pos()
		_muzzle_flare.scale = Vector3.ONE * (1.15 * flare_pulse)
	if _impact_flare != null:
		_impact_flare.visible = true
		_impact_flare.global_position = hit_pos
		_impact_flare.scale = Vector3.ONE * ((1.45 if hit_surface else 0.75) * flare_pulse)
	if _impact_light != null:
		_impact_light.visible = true
		_impact_light.global_position = hit_pos - _aim_dir * 0.25
		_impact_light.light_energy = 3.2 * shimmer


func _step_firing(delta: float) -> void:
	_steer_firing_beam(delta)
	_orient_turret_toward(_aim_dir)
	var hit := _raycast_beam(_aim_dir)
	_beam_length = float(hit["distance"])
	var hit_pos: Vector3 = hit["position"]
	var collider: Object = hit["collider"]

	_show_firing_beam(hit_pos, hit["hit"])

	# Tick per-target hit cooldowns
	for tid in _hit_targets.keys():
		var rem: float = float(_hit_targets[tid]) - delta
		if rem <= 0.0:
			_hit_targets.erase(tid)
		else:
			_hit_targets[tid] = rem

	# Impact sparks/scorch
	_spark_interval -= delta
	if _spark_interval <= 0.0 and hit["hit"] and is_inside_tree():
		_spark_interval = 0.08
		get_tree().call_group("world_particles", "actor_flames", hit_pos, 0.28, 0.65, false)
		get_tree().call_group("world_particles", "harvest_chips", hit_pos, Color("#ff6b4a"), 2)

	# Sustain roaring laser sound/hazard stimuli for nearby AI during the sweep
	_stimulus_interval -= delta
	if _stimulus_interval <= 0.0:
		_stimulus_interval = 0.6
		var muzzle := _get_muzzle_world_pos()
		WorldStimulus.emit(WorldStimulus.SOUND, muzzle, 16.0, 0.85, 1.2, self)
		WorldStimulus.emit(WorldStimulus.HAZARD, hit_pos, 10.0, 0.9, 1.0, self)

	# Continuous ground-burning trail along swept terrain/floor
	_maybe_spawn_ground_burn(hit, delta)

	# Damage & knockback on living/damageable collider
	if _is_damageable_actor(collider):
		var col_node := collider as Node3D
		if not EcoFaction.is_ally(self, col_node):
			var tid := col_node.get_instance_id()
			if not _hit_targets.has(tid):
				_hit_targets[tid] = LASER_HIT_COOLDOWN
				_strike_target(col_node, hit_pos)

	if _mode_timer >= FIRE_DURATION:
		_enter(Mode.COOLDOWN)


func _step_cooldown(delta: float) -> void:
	var fade_time := 0.26
	if _mode_timer < fade_time:
		var t := clampf(_mode_timer / fade_time, 0.0, 1.0)
		var f := 1.0 - t
		_fade_flicker_timer -= delta
		if _fade_flicker_timer <= 0.0:
			_fade_flicker_on = not _fade_flicker_on
			# Rapid random toggle: ON bursts shrink while OFF gaps widen as the beam sputters out.
			var base_dt := lerpf(0.028, 0.011, t) if _fade_flicker_on else lerpf(0.013, 0.036, t)
			_fade_flicker_timer = base_dt * _rng.randf_range(0.65, 1.35)

		if _fade_flicker_on:
			var width_scale := lerpf(0.45, 1.0, f)
			var alpha := lerpf(0.55, 1.0, f)
			_position_beam(_laser_inner, _aim_dir, _beam_length)
			_position_beam(_laser_outer, _aim_dir, _beam_length)
			_position_beam(_laser_halo, _aim_dir, _beam_length)
			_laser_inner.scale = Vector3(width_scale, _beam_length, width_scale)
			_laser_outer.scale = Vector3(width_scale, _beam_length, width_scale)
			_laser_halo.scale = Vector3(lerpf(0.55, 1.0, f), _beam_length, lerpf(0.55, 1.0, f))
			_laser_inner_mat.set_shader_parameter("alpha_scale", alpha)
			_laser_outer_mat.set_shader_parameter("alpha_scale", alpha)
			_laser_halo_mat.set_shader_parameter("alpha_scale", alpha * 0.92)
			_laser_inner.visible = true
			_laser_outer.visible = true
			_laser_halo.visible = true
			_flare_mat.set_shader_parameter("alpha_scale", alpha)
			if _muzzle_flare != null:
				_muzzle_flare.visible = true
				_muzzle_flare.scale = Vector3.ONE * (1.15 * width_scale)
			if _impact_flare != null:
				_impact_flare.visible = true
				_impact_flare.scale = Vector3.ONE * (1.25 * width_scale)
			if _impact_light != null:
				_impact_light.visible = true
				_impact_light.light_energy = 3.2 * alpha
		else:
			_hide_firing_beams()
	else:
		_hide_firing_beams()

	if _mode_timer >= COOLDOWN_DURATION:
		_enter(Mode.IDLE_NIGHT)


func _raycast_beam(dir: Vector3) -> Dictionary:
	var origin := _get_muzzle_world_pos()
	var end := origin + dir * LASER_RANGE
	if not is_inside_tree() or get_world_3d() == null:
		return {"hit": false, "distance": LASER_RANGE, "position": end, "collider": null}
	var space := get_world_3d().direct_space_state
	if space == null:
		return {"hit": false, "distance": LASER_RANGE, "position": end, "collider": null}
	var query := PhysicsRayQueryParameters3D.create(origin, end, 1 | 2 | 4, [get_rid()])
	query.collide_with_areas = false
	query.collide_with_bodies = true
	var res := space.intersect_ray(query)
	if res.is_empty():
		return {"hit": false, "distance": LASER_RANGE, "position": end, "normal": Vector3.UP, "collider": null}
	var hit_pos: Vector3 = res["position"]
	return {
		"hit": true,
		"distance": maxf(0.15, origin.distance_to(hit_pos)),
		"position": hit_pos,
		"normal": res.get("normal", Vector3.UP),
		"collider": res.get("collider", null),
	}


func _orient_turret_toward(dir: Vector3) -> void:
	if _turret == null:
		return
	var flat_dir := Vector3(dir.x, 0.0, dir.z)
	if flat_dir.length_squared() > 0.0001:
		var world_yaw := atan2(-flat_dir.x, -flat_dir.z)
		_turret.rotation.y = world_yaw - global_rotation.y


func _position_beam(beam: MeshInstance3D, dir: Vector3, length: float) -> void:
	if beam == null:
		return
	var origin := _get_muzzle_world_pos()
	var mid := origin + dir * (length * 0.5)
	var up_ref := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	var x_axis := up_ref.cross(dir).normalized()
	var z_axis := x_axis.cross(dir).normalized()
	# CylinderMesh is aligned along local +Y
	var world_basis := Basis(x_axis, dir.normalized(), z_axis)
	beam.global_transform = Transform3D(world_basis, mid)


func _strike_target(target: Node3D, hit_pos: Vector3) -> void:
	var horiz := Vector3(_aim_dir.x, 0.0, _aim_dir.z)
	if horiz.length_squared() < 0.0001:
		horiz = Vector3.FORWARD
	else:
		horiz = horiz.normalized()
	var impulse := horiz * LASER_KNOCKBACK + Vector3.UP * 2.2

	if target.is_in_group("network_players"):
		var network := _enemy_network()
		if network != null and network.has_method("strike_player"):
			network.strike_player(target, LASER_DAMAGE, impulse, "古代机关石柱激光", {StatusEffects.BURNING: LASER_BURN_STRENGTH})
			return

	if target.has_method("get_mass_scaled_impact_velocity"):
		impulse = target.get_mass_scaled_impact_velocity(impulse)
	InteractionResolver.resolve(target, {
		InteractionResolver.DAMAGE_STRENGTH: LASER_DAMAGE / GameConfig.DAMAGE_POINTS_PER_FULL_STRENGTH,
		StatusEffects.BURNING: LASER_BURN_STRENGTH,
	}, {
		"source": "古代机关石柱激光",
		"direct": true,
		"hit_from": _get_muzzle_world_pos(),
	})
	if target.has_method("launch_from_trap"):
		target.launch_from_trap(impulse)
	elif target.has_method("launch_from_explosion"):
		target.launch_from_explosion(impulse)
	WorldStimulus.emit(WorldStimulus.HAZARD, hit_pos, 8.0, 0.85, 0.9, self)
	if is_inside_tree():
		get_tree().call_group("world_particles", "combustion_burst", hit_pos, 0.55, false)


func _apply_unfold_visuals(delta: float) -> void:
	var s := _unfold_t * _unfold_t * (3.0 - 2.0 * _unfold_t)

	# Lift upper lid straight vertically along Y while lower shell remains anchored
	if _shell_upper != null:
		_shell_upper.position = Vector3(0.0, SHELL_LIFT_HEIGHT * s, 0.0)
	if _shell_lower != null:
		_shell_lower.position = Vector3.ZERO

	# Spin internal focus crystal & emitter rings when unfolded
	var spin_rate := 0.8
	if mode == Mode.AIMING:
		spin_rate = 3.2 + (_mode_timer / AIM_DURATION) * 5.0
	elif mode == Mode.FIRING:
		spin_rate = 11.0
	elif mode == Mode.COOLDOWN:
		spin_rate = 1.6
	_crystal_spin = fposmod(_crystal_spin + delta * spin_rate * s, TAU)

	if _focus_crystal != null:
		_focus_crystal.rotation = Vector3(_crystal_spin * 0.5, _crystal_spin, 0.0)
		var c_scale := lerpf(0.70, 1.0 + (0.16 if mode == Mode.FIRING else 0.0), s)
		_focus_crystal.scale = Vector3.ONE * c_scale
	if _emitter_ring_outer != null:
		_emitter_ring_outer.rotation.z = _crystal_spin * 0.45
	if _emitter_ring_inner != null:
		_emitter_ring_inner.rotation.y = -_crystal_spin * 0.75

	# Core emissive glow & dynamic red OmniLight3D
	var glow := 0.0
	var light_energy := 0.0
	if s > 0.02 and mode != Mode.STONE:
		var idle_pulse := 0.85 + 0.15 * sin(_pulse_phase)
		if mode == Mode.AIMING:
			var prog := clampf(_mode_timer / AIM_DURATION, 0.0, 1.0)
			glow = lerpf(1.4, 3.0, prog) * s
			light_energy = lerpf(0.95, 2.2, prog) * s
		elif mode == Mode.FIRING:
			glow = 4.2 * s
			light_energy = 3.4 * s
		elif mode == Mode.COOLDOWN:
			var cool := clampf(_mode_timer / COOLDOWN_DURATION, 0.0, 1.0)
			glow = lerpf(2.0, 0.95, cool) * s
			light_energy = lerpf(1.4, 0.65, cool) * s
		else:
			glow = 1.0 * idle_pulse * s
			light_energy = 0.65 * idle_pulse * s

	if _core_mat != null:
		_core_mat.set_shader_parameter("emission_strength", glow)
	if _seam_mat != null:
		_seam_mat.set_shader_parameter("emission_strength", 0.25 * s if mode != Mode.STONE else 0.0)
	if _core_light != null:
		_core_light.visible = light_energy > 0.01
		_core_light.light_energy = light_energy


func _update_clank_shake(delta: float) -> void:
	if _pillar_root == null:
		return
	if _clank_shake > 0.0:
		_clank_shake = maxf(0.0, _clank_shake - delta)
		var amp := (_clank_shake / 0.16) * 0.032
		_pillar_root.position = Vector3(sin(_clank_shake * 95.0) * amp, 0.0, cos(_clank_shake * 80.0) * amp)
	else:
		_pillar_root.position = Vector3.ZERO


func _hit_by_loose_item(body: Node3D) -> void:
	var network := _enemy_network()
	if network != null and network.is_replica():
		return
	if not (body is PhysicalItem) or mode == Mode.STONE or hp <= 0.0 or body.is_claimed:
		return
	var center := global_position + Vector3.UP * EMITTER_HEIGHT
	var towards := (center - body.global_position).normalized()
	var closing: float = body.linear_velocity.dot(towards)
	if closing < 2.4:
		return
	var force: float = body.get_total_mass() * closing
	if force < 0.6:
		return
	if mode == Mode.SEALED:
		_trigger_sealed_clank()
		return
	InteractionResolver.apply_damage_points(self, clampf(force * 8.0, 3.0, 26.0), {"source": "投掷物"})


func take_damage(amount: float, context: Dictionary = {}) -> Dictionary:
	if mode == Mode.SEALED:
		if amount > 0.0:
			_trigger_sealed_clank()
		return {}
	if mode == Mode.STONE or hp <= 0.0:
		return {}
	var res: Variant = InteractionResolver.apply_damage_points(self, amount, context)
	return res if res is Dictionary else {}


func get_interaction_responses(_context: Dictionary) -> Dictionary:
	if mode == Mode.SEALED or mode == Mode.STONE or hp <= 0.0:
		return {}
	return effects.get_responses().merged(InteractionResolver.RESTORATION_RESPONSES).merged(DAMAGE_RESPONSES)


func apply_interaction(accepted: Dictionary, context: Dictionary) -> Dictionary:
	if mode == Mode.SEALED:
		var tried_damage := false
		for channel in DAMAGE_RESPONSES:
			if float(accepted.get(channel, 0.0)) > 0.0:
				tried_damage = true
				break
		if tried_damage and bool(context.get("direct", true)):
			_trigger_sealed_clank()
		return {}
	if mode == Mode.STONE or hp <= 0.0:
		return {}

	var network := _enemy_network()
	if network != null and network.is_replica():
		network.forward_hit(self, accepted, context)
		return {"damaged": true, "tool_wear": 2.0}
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
		_on_destroyed(direct_hit)
	else:
		if direct_hit:
			_trigger_hit_flash()
			_shake(clampf(0.20 + loss * 0.004, 0.20, 0.34))
	result["damaged"] = true
	result["tool_wear"] = 2.0
	return result


func _on_destroyed(direct_hit: bool) -> void:
	var network := _enemy_network()
	if network != null:
		network.mark_dead(self)
	_end_mechanism_wake()
	_guard_pulse_pending = false
	_hide_beams()
	if _core_light != null:
		_core_light.visible = false
	if direct_hit:
		_shake(0.42)
	set_collision_layer_value(5, false)
	remove_from_group("interactables")
	remove_from_group("enemies")
	remove_from_group("collapse_enemies")
	set_physics_process(false)
	if is_inside_tree():
		var burst_pos := global_position + Vector3.UP * EMITTER_HEIGHT
		get_tree().call_group("world_particles", "harvest_chips", burst_pos, Color("#a5a18e"), 6)
		get_tree().call_group("world_particles", "harvest_chips", burst_pos + Vector3.UP * 0.2, Color("#7c684a"), 4)
		get_tree().call_group("world_particles", "harvest_chips", burst_pos, Color("#ff3b4a"), 4)
		get_tree().call_group("world_particles", "dust", global_position + Vector3.UP * 0.2, 1.45)
		HuntLoot.spawn(self, "pillar", _rng)
		if _rng.randf() < 0.30:
			if _rng.randf() < 0.50:
				get_tree().call_group("world_loot_spawners", "spawn_burst_loot", "mat_ancient_core", 1, global_position)
			else:
				var mod: ItemInstance = TreasureChest.roll_enemy_wand_module(1, _rng)
				if mod != null:
					get_tree().call_group("world_loot_spawners", "spawn_burst_loot", mod.item_id, 1, global_position)
	queue_free()


func tick_status_effects(dt: float) -> void:
	var network := _enemy_network()
	if network != null and network.is_replica():
		return
	_flame_interval = maxf(0.0, _flame_interval - dt)
	var burning := effects.get_strength(StatusEffects.BURNING)
	if _flame_interval <= 0.0 and burning > 0.0 and hp > 0.0 and mode != Mode.SEALED and is_inside_tree():
		get_tree().call_group("world_particles", "actor_flames", global_position + Vector3.UP * EMITTER_HEIGHT, 0.65, burning)
		_flame_interval = 0.075
	if hp > 0.0 and mode != Mode.SEALED and mode != Mode.STONE:
		var healed := effects.advance_recovery(dt) * MAX_HP
		if healed > 0.0 and hp < MAX_HP:
			hp = minf(MAX_HP, hp + healed)
			_update_hp_bar_visual()
	var tick_dmg := effects.tick(dt)
	if tick_dmg > 0.0 and mode != Mode.SEALED and mode != Mode.STONE:
		InteractionResolver.apply_damage_points(self, tick_dmg, {"source": "燃烧", "direct": false})


func advance_collapse(dt: float, exposed: bool) -> void:
	if not exposed or mode == Mode.STONE or hp <= 0.0:
		return
	decay = minf(1.0, decay + dt / 7.0)
	for material in _shell_materials:
		material.set_shader_parameter("collapse_decay", decay)
	if decay >= 0.9999:
		_end_mechanism_wake()
		_guard_pulse_pending = false
		_enter(Mode.STONE)
		_apply_unfold_visuals(0.0)
		collision_layer = 2
		remove_from_group("enemies")
		remove_from_group("collapse_enemies")
		remove_from_group("interactables")
		set_physics_process(false)


func apply_collapse_exposure(dt: float, exposed: bool) -> void:
	advance_collapse(dt, exposed)


func get_hover_info(detailed: bool) -> Dictionary:
	if mode == Mode.STONE:
		var stone_body := "已石化的古代机关石柱"
		if detailed:
			stone_body = "被坍缩侵蚀而彻底石化的古代机关石柱，已失去运转能力。"
		return {"title": "古代机关石柱", "body": stone_body, "accent": Color("#8b8577")}

	if mode == Mode.SEALED:
		var sealed_body := "白昼休眠中，闭合石壳无法破坏"
		if detailed:
			sealed_body = "白昼休眠中，闭合石壳无法破坏。\n石柱表面刻有严丝合缝的Z字形闭合缝隙，待夜幕降临便会沿缝展开，露出内部的猩红激光核心。"
			sealed_body += "\n夜间拆毁可得%s。附近若有机械残骸，白天也能用镐回收零件。" % HuntLoot.describe("pillar")
		if _guard_pulse_pending:
			sealed_body += "\n导能沟槽中的能量正涌向石柱！"
		elif _guard_chest != null and not _guard_spent:
			sealed_body += "\n基座的导能沟槽一直延伸到附近的宝箱，惊动宝箱恐怕会唤醒它。"
		return {"title": "古代机关石柱", "body": sealed_body, "accent": Color("#d8ba7e")}

	var night_body := "被宝箱导能唤醒的古代激光机关" if _mechanism_awake else "夜间苏醒的古代激光机关"
	if detailed:
		night_body = "石壳已沿Z字缝隙展开，内部猩红激光核心正在搜寻并锁定入侵者，趁其运转或冷却时可将其击毁。\n机壳 %.0f / %.0f" % [hp, MAX_HP]
		night_body += "\n拆毁可得%s。也可绕行寻找机械残骸。" % HuntLoot.describe("pillar")
		var status := effects.describe()
		if not status.is_empty():
			night_body += "\n" + status
	return {"title": "古代机关石柱", "body": night_body, "accent": Color("#e8525a")}


func _shake(strength: float) -> void:
	if is_inside_tree():
		get_tree().call_group("impact_camera", "shake_impact_at", global_position, strength)


func _enemy_network() -> Node:
	return get_tree().get_first_node_in_group("shared_enemy_network") if is_inside_tree() else null
