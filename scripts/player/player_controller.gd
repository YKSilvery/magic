class_name PlayerController
extends CharacterBody3D

const WaterPhysics := preload("res://scripts/world/water_physics.gd")
const SlimeAnimator := preload("res://scripts/visual/slime_animator.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")

signal interact_target_reached(target: Node3D)
signal interaction_depth_blocked
signal jumped(charge_q: float)
signal landed(fall_damage: float)
signal position_reset()
signal fell_to_kill_plane(damage: float)
signal attack_anim_played(target_world_pos: Vector3)

enum MoveState { IDLE, MOVING, CHARGING, AIRBORNE }

# Layer 7 contains only the inside faces of the shoreline, extended above the lip.
const SUNKEN_BANK_LAYER := 7
const SHORE_JUMP_AGILITY := 0.35
const CARGO_PUSH_RESPONSE := 3.0
const PondBlocks := preload("res://scripts/world/pond_blocks.gd")
const BUN_HEIGHT_PER_RADIUS := 1.54
const PATH_DOT_SPACING := 0.58
const PATH_DOT_START_OFFSET := 0.42
const PATH_DOT_END_MARGIN := 0.30
const PATH_DOT_MAX_COUNT := 260
const UNGROUNDED_AIRBORNE_DELAY := 0.14
const MAX_PLANT_LAUNCH_VY := 11.8
const MAX_PLANT_LAUNCH_H := 7.5
const MAX_TRAP_LAUNCH_VY := 13.5
const MAX_TRAP_LAUNCH_H := 12.0
const ATTACK_ANIM_DURATION := 0.28
const HIT_FLASH_DURATION := 0.14
const EYE_L_BASE_POS := Vector3(-0.145, 0.35, 0.392)
const EYE_R_BASE_POS := Vector3(0.145, 0.35, 0.392)
const DEFAULT_SLIME_COLOR := Color("#78e692")
const APPEARANCE_SETTINGS_PATH := "user://settings.cfg"

@export_group("Slime Animation")
@export_range(1.0, 60.0, 1.0) var anim_posterize_fps: float = 8.0
@export_range(0.5, 8.0, 0.1) var idle_breath_speed: float = 2.6
@export_range(0.0, 0.2, 0.005) var idle_breath_amp: float = 0.055

var state: MoveState = MoveState.IDLE
var slime_color: Color = DEFAULT_SLIME_COLOR
var slime_stats: SlimeStats
var inventory: Inventory
var camera_rig: CameraRig
var nav_agent: NavigationAgent3D

const HeldItem := preload("res://scripts/visual/held_item.gd")
var _held_item: HeldItem
var _visual_root: Node3D
var _body_mesh: MeshInstance3D
var _body_material: ShaderMaterial
var _shadow_caster: MeshInstance3D
var _eye_l: MeshInstance3D
var _eye_r: MeshInstance3D
var _col_shape: CollisionShape3D
var _charge_arrow: Node3D
var _charge_shaft: MeshInstance3D
var _charge_head: MeshInstance3D
var _charge_core_mat: ShaderMaterial
var _charge_glow_mat: ShaderMaterial
var _move_marker: MeshInstance3D
var _move_marker_mat: ShaderMaterial
var _path_dots: MultiMeshInstance3D
var _world_controller: WorldController = null
var _art_style_controller: ArtStyleController = null

var _require_exact_goal := false
var _requested_move_target := Vector3.ZERO
var _move_target_pos: Vector3 = Vector3.ZERO
var _nav_waypoints: PackedVector3Array = PackedVector3Array()
var _nav_wp_idx: int = 0
var _path_dot_positions: PackedVector3Array = PackedVector3Array()
var _path_dot_consumed_idx: int = 0
var _stuck_timer: float = 0.0
var _last_progress_pos: Vector3 = Vector3.ZERO
var _charge_time: float = 0.0
var _charge_elapsed: float = 0.0
var _charge_cancelled: bool = false
var _aim_dir: Vector3 = Vector3(0, 0, 1)
var _pending_interact_target: Node3D = null
var _pending_interact_reach := 0.0
var _last_safe_pos: Vector3 = Vector3(0, 0.2, 0.8)
var _air_peak_y: float = 0.0
var _air_launch_base_y: float = 0.0
var _was_on_floor: bool = true
var _ungrounded_time: float = 0.0
var _jelly_squash: float = 0.0
var _walk_bob: float = 0.0
var _anim_clock: float = 0.0
var _last_anim_step: int = -1
var _anim_force_snap: bool = true
var _attack_anim_active: bool = false
var _attack_anim_time: float = 0.0
var _animator := SlimeAnimator.new()
var _casting_wand: bool = false
var _visual_ground_y_offset: float = 0.0
var _move_marker_breath_time: float = 0.0
var _hit_flash: float = 0.0
var _frost_visual: float = 0.0

var _water_density: float = SlimeStats.GEL_RELATIVE_DENSITY
var _refresh_water_path: bool = false
var _wet_drip_credit := 0.0
var _immersion_time := 0.0
var _wet_mesh: Mesh
var _wet_vertices := PackedVector3Array()
# Fraction of the buoyant gel body below the local waterline.
var _immersion: float = 0.0
var _surface_float: bool = false
var _paddling_ashore: bool = false
var _shore_jump := false
var _stroke_speed := 0.0
var _external_knockback: Vector3 = Vector3.ZERO
var gravity_motion := AlchemicalForces.GravityMotion.new()

var input_locked_by_ui: bool = false
var physics_frozen: bool = false

func _ready() -> void:
	add_to_group("player")
	NavigationServer3D.map_changed.connect(_on_navigation_map_changed)
	collision_layer = (1 << 2)
	# Loose items collide with the Slime from their side, so they can be pushed without becoming footholds.
	# Include layer 2 (1 << 2) so the local player physically collides with RemoteSlime peers.
	collision_mask = (1 << 0) | (1 << 1) | (1 << 2)
	set_collision_mask_value(PhysicalItem.PUSHABLE_CARGO_LAYER, true)
	floor_max_angle = deg_to_rad(46.0)
	floor_snap_length = 0.25

	if get_node_or_null("VisualRoot") != null:
		_bind_existing_scene_nodes()
	else:
		_build_slime_visuals()
		_build_charge_arrow()
		_build_nav_agent()
	set_slime_color(_load_slime_color_from_settings(), false)
	_held_item = HeldItem.new()
	_held_item.attach(_body_mesh)
	add_child(_held_item)
	_refresh_held_item()
	_ensure_path_dots()
	_configure_move_marker_visuals()
	_configure_charge_arrow_visuals()
	_animator.bind(_body_mesh, _shadow_caster, _eye_l, _eye_r)
	_animator.posterize_fps = anim_posterize_fps
	_animator.idle_breath_speed = idle_breath_speed
	_animator.idle_breath_amp = idle_breath_amp
	_anim_force_snap = true
	_step_posterized_animation(0.0)

func _bind_existing_scene_nodes() -> void:
	_col_shape = get_node_or_null("CollisionShape3D") as CollisionShape3D
	_visual_root = get_node_or_null("VisualRoot") as Node3D
	if _visual_root != null:
		_body_mesh = _visual_root.get_node_or_null("BodyMesh") as MeshInstance3D
		_shadow_caster = _visual_root.get_node_or_null("ShadowCaster") as MeshInstance3D
		_apply_bun_shape_and_toon_visuals()
	_charge_arrow = get_node_or_null("ChargeArrow") as Node3D
	if _charge_arrow != null:
		_charge_arrow.visible = false
		_charge_shaft = _charge_arrow.get_node_or_null("Shaft") as MeshInstance3D
		_charge_head = _charge_arrow.get_node_or_null("Head") as MeshInstance3D
	_move_marker = get_node_or_null("MoveMarker") as MeshInstance3D
	if _move_marker != null:
		_move_marker.visible = false
		_move_marker.top_level = true
	nav_agent = get_node_or_null("NavigationAgent3D") as NavigationAgent3D
	if nav_agent == null:
		_build_nav_agent()
	else:
		nav_agent.path_desired_distance = 0.85
		nav_agent.target_desired_distance = 0.65

func _ensure_path_dots() -> void:
	_path_dots = get_node_or_null("PathDots") as MultiMeshInstance3D
	if _path_dots == null:
		_path_dots = MultiMeshInstance3D.new()
		_path_dots.name = "PathDots"
		add_child(_path_dots)
	_path_dots.top_level = true
	_path_dots.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_path_dots.visible = false

	var dot_mesh := PlaneMesh.new()
	dot_mesh.size = Vector2(0.36, 0.36)
	var mm := _path_dots.multimesh
	if mm == null:
		mm = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.instance_count = PATH_DOT_MAX_COUNT
		mm.visible_instance_count = 0
		_path_dots.multimesh = mm
	mm.mesh = dot_mesh

	var mat := _create_world_glow_material(0)
	mat.set_shader_parameter("glow_color", Color(1.0, 1.0, 1.0, 1.0))
	mat.set_shader_parameter("core_radius", 0.34)
	mat.set_shader_parameter("edge_softness", 0.05)
	mat.set_shader_parameter("core_alpha", 0.96)
	mat.set_shader_parameter("glow_strength", 0.44)
	_path_dots.material_override = mat

func _configure_move_marker_visuals() -> void:
	if _move_marker == null:
		return
	var ring_mesh := PlaneMesh.new()
	ring_mesh.size = Vector2(0.86, 0.86)
	_move_marker.mesh = ring_mesh
	_move_marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_move_marker.top_level = true
	_move_marker.scale = Vector3.ONE

	_move_marker_mat = _create_world_glow_material(1)
	_move_marker_mat.set_shader_parameter("glow_color", Color(1.0, 1.0, 1.0, 1.0))
	_move_marker_mat.set_shader_parameter("ring_radius", 0.56)
	_move_marker_mat.set_shader_parameter("ring_thickness", 0.085)
	_move_marker_mat.set_shader_parameter("edge_softness", 0.035)
	_move_marker_mat.set_shader_parameter("core_alpha", 0.96)
	_move_marker_mat.set_shader_parameter("glow_strength", 0.46)
	_move_marker_mat.set_shader_parameter("glow_falloff", 5.0)
	_move_marker_mat.set_shader_parameter("pulse_alpha", 1.0)
	_move_marker.material_override = _move_marker_mat

func _configure_charge_arrow_visuals() -> void:
	if _charge_arrow == null:
		return
	_charge_core_mat = _create_world_glow_material(2)
	# Draw after pond_surface (render_priority 2) so the jump arrow stays visible in water,
	# while remaining below navigation indicators (48/49) and the outline-mask clear (50).
	_charge_core_mat.render_priority = 47
	_charge_core_mat.set_shader_parameter("glow_color", Color(1.0, 1.0, 1.0, 1.0))
	_charge_core_mat.set_shader_parameter("core_alpha", 0.96)
	_charge_core_mat.set_shader_parameter("glow_strength", 1.0)
	_charge_core_mat.set_shader_parameter("pulse_alpha", 1.0)

	_charge_glow_mat = _create_world_glow_material(2)
	_charge_glow_mat.render_priority = 46
	_charge_glow_mat.set_shader_parameter("glow_color", Color(1.0, 1.0, 1.0, 1.0))
	_charge_glow_mat.set_shader_parameter("core_alpha", 0.22)
	_charge_glow_mat.set_shader_parameter("glow_strength", 0.44)
	_charge_glow_mat.set_shader_parameter("pulse_alpha", 1.0)

	if _charge_shaft != null:
		_charge_shaft.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_charge_shaft.material_override = _charge_core_mat
		var shaft_glow := _charge_shaft.get_node_or_null("ShaftGlow") as MeshInstance3D
		if shaft_glow == null:
			shaft_glow = MeshInstance3D.new()
			shaft_glow.name = "ShaftGlow"
			_charge_shaft.add_child(shaft_glow)
		shaft_glow.mesh = _charge_shaft.mesh
		shaft_glow.scale = Vector3(1.55, 1.65, 1.04)
		shaft_glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		shaft_glow.material_override = _charge_glow_mat

	if _charge_head != null:
		_charge_head.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_charge_head.material_override = _charge_core_mat
		var head_glow := _charge_head.get_node_or_null("HeadGlow") as MeshInstance3D
		if head_glow == null:
			head_glow = MeshInstance3D.new()
			head_glow.name = "HeadGlow"
			_charge_head.add_child(head_glow)
		head_glow.mesh = _charge_head.mesh
		head_glow.scale = Vector3(1.26, 1.24, 1.75)
		head_glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		head_glow.material_override = _charge_glow_mat

static func _create_world_glow_material(p_shape_mode: int) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	if p_shape_mode == 2:
		mat.shader = preload("res://shaders/ui_world_glow.gdshader")
	else:
		mat.shader = preload("res://shaders/navigation_glow.gdshader")
		# Draw after transparent world geometry. The outline-mask viewport clears at 50.
		mat.render_priority = 48 + p_shape_mode
	mat.set_shader_parameter("shape_mode", p_shape_mode)
	return mat

func _resolve_world_refs() -> void:
	if not is_inside_tree():
		return
	var parent := get_parent()
	if parent == null:
		return
	if _world_controller == null or not is_instance_valid(_world_controller):
		_world_controller = parent.get_node_or_null("Systems/WorldController") as WorldController
		if _world_controller != null:
			_world_controller.world_loaded.connect(_on_water_world_loaded)
	if _art_style_controller == null or not is_instance_valid(_art_style_controller):
		_art_style_controller = parent.get_node_or_null("ArtStyleController") as ArtStyleController

func _get_visual_ground_y_offset_at(wx: float, wz: float) -> float:
	if absf(wx) < GameConfig.SHIP_HALF_W and absf(wz) < GameConfig.SHIP_HALF_D:
		return 0.0
	_resolve_world_refs()
	if _world_controller == null or not is_instance_valid(_world_controller):
		return 0.0
	if _world_controller.get_turf_at(Vector3(wx, 0.0, wz)) == TurfMap.TurfType.DIRT:
		var step_h: float = 0.06
		if _world_controller.art_style != null:
			step_h = _world_controller.art_style.grass_step_height
		elif _art_style_controller != null:
			step_h = _art_style_controller.grass_step_height
		return -step_h
	return 0.0

func setup(p_stats: SlimeStats, p_inv: Inventory, p_cam: CameraRig) -> void:
	if inventory != null and inventory.main_hand_changed.is_connected(_refresh_held_item):
		inventory.main_hand_changed.disconnect(_refresh_held_item)
	slime_stats = p_stats
	inventory = p_inv
	camera_rig = p_cam
	if not slime_stats.mass_changed.is_connected(_on_mass_changed):
		slime_stats.mass_changed.connect(_on_mass_changed)
	if not slime_stats.direct_damage_taken.is_connected(_on_direct_damage_taken):
		slime_stats.direct_damage_taken.connect(_on_direct_damage_taken)
	if inventory != null and not inventory.inventory_changed.is_connected(_update_water_density):
		inventory.inventory_changed.connect(_update_water_density)
	if inventory != null:
		inventory.main_hand_changed.connect(_refresh_held_item)
	_refresh_held_item()
	_update_water_density()
	_apply_size_from_mass()

func animate_wand_cast(direction: Vector3) -> void:
	_casting_wand = true
	if _visual_root != null and Vector2(direction.x, direction.z).length_squared() > 0.0001:
		_visual_root.rotation.y = atan2(direction.x, direction.z)
	play_attack_anim()

func get_wand_aim_direction() -> Vector3:
	if camera_rig != null and camera_rig.camera != null and is_inside_tree():
		var root_vp := get_tree().root
		if root_vp != null:
			var win_rect := root_vp.get_visible_rect()
			var mouse_pos := root_vp.get_mouse_position()
			if win_rect.size.x > 0.0 and win_rect.size.y > 0.0 and win_rect.has_point(mouse_pos):
				var vp_pos := mouse_pos
				if camera_rig.camera.get_viewport() != root_vp:
					var display_rect := win_rect
					var scene := get_tree().current_scene
					if scene != null:
						var wd: Variant = scene.get("world_display")
						if wd is Control and is_instance_valid(wd):
							var r := (wd as Control).get_global_rect()
							if r.size.x > 0.0 and r.size.y > 0.0:
								display_rect = r
					var rel := (mouse_pos - display_rect.position) / display_rect.size
					var ov: Vector2 = camera_rig.current_overscan_px
					var sp: Vector2 = camera_rig.subpixel_offset
					vp_pos = Vector2(
						ov.x + rel.x * float(GameConfig.RENDER_WIDTH) + sp.x,
						ov.y + rel.y * float(GameConfig.RENDER_HEIGHT) - sp.y
					)
				var aim_pt := camera_rig.raycast_horizontal_plane(vp_pos, global_position.y)
				var dir := Vector3(aim_pt.x - global_position.x, 0.0, aim_pt.z - global_position.z)
				if dir.length_squared() > 0.0004:
					return dir.normalized()
	var yaw := get_movement_facing_yaw()
	var facing := Vector3(sin(yaw), 0.0, cos(yaw))
	if facing.length_squared() > 0.0001:
		return facing.normalized()
	return _aim_dir.normalized() if _aim_dir.length_squared() > 0.0001 else Vector3(0.0, 0.0, 1.0)

func _refresh_held_item(_item: ItemInstance = null) -> void:
	if is_instance_valid(_held_item) and _held_item.is_inside_tree():
		var item := inventory.main_hand_item if inventory != null else null
		_held_item.show_item(item.item_id if item != null else "")

func get_body_height() -> float:
	var body_scale := slime_stats.get_size_scale() if slime_stats != null else 1.0
	return GameConfig.SLIME_BASE_RADIUS * BUN_HEIGHT_PER_RADIUS * body_scale

func can_float_in_water() -> bool:
	return _water_density < 1.0

func _update_water_density() -> void:
	var could_float := can_float_in_water()
	var load_mass := inventory.get_water_effective_mass() if inventory != null else 0.0
	_water_density = slime_stats.get_relative_water_density(load_mass)
	if can_float_in_water():
		set_collision_mask_value(SUNKEN_BANK_LAYER, false)
	if could_float != can_float_in_water():
		_refresh_water_path = true

func get_hover_info(detailed: bool) -> Dictionary:
	if slime_stats == null or inventory == null:
		return {"title": "Slime", "body": "", "accent": Color(0.28, 0.88, 0.62)}
	var carry_w := inventory.get_total_mass()
	var wmax := inventory.get_max_carry_mass()
	var mob := slime_stats.get_total_move_mult(carry_w)
	if not detailed:
		return {
			"title": "Slime（主角）",
			"body": "质量 %.1f kg | 负重 %.1f / %.1f kg" % [
				slime_stats.mass, carry_w, wmax
			],
			"accent": Color(0.28, 0.88, 0.62),
		}
	var body := "质量（生命） %.1f kg\n携带负重：%.2f / %.1f kg（体积无限）\n当前机动倍率：%.2f×" % [
		slime_stats.mass, carry_w, wmax, mob,
	]
	var status := slime_stats.effects.describe()
	if not status.is_empty():
		body += "\n" + status
	return {"title": "Slime（主角状态详情）", "body": body, "accent": Color(0.28, 0.88, 0.62)}


func reset_position(pos: Vector3 = Vector3(0, 0.15, 0.8)) -> void:
	global_position = pos
	position_reset.emit()
	velocity = Vector3.ZERO
	_external_knockback = Vector3.ZERO
	state = MoveState.IDLE
	_pending_interact_target = null
	_move_target_pos = pos
	gravity_motion.take()
	_nav_waypoints.clear()
	_nav_wp_idx = 0
	_stuck_timer = 0.0
	_ungrounded_time = 0.0
	_charge_time = 0.0
	_charge_cancelled = false
	_visual_ground_y_offset = 0.0
	_move_marker_breath_time = 0.0
	_hit_flash = 0.0
	_frost_visual = 0.0
	if _body_material != null:
		_body_material.set_shader_parameter("hit_flash", 0.0)
		_body_material.set_shader_parameter("frost_amount", 0.0)
	_attack_anim_active = false
	_casting_wand = false
	_attack_anim_time = 0.0
	_jelly_squash = 0.0
	_anim_force_snap = true
	_animator.reset()
	if _charge_arrow != null:
		_charge_arrow.visible = false
	if _move_marker != null:
		_move_marker.visible = false
		_move_marker.scale = Vector3.ONE
	_clear_path_dots()
	_reset_water_contact()
	_last_safe_pos = pos
	_air_peak_y = pos.y
	_air_launch_base_y = pos.y
	_apply_size_from_mass()

func get_interaction_responses(context: Dictionary) -> Dictionary:
	return slime_stats.get_interaction_responses(context) if slime_stats != null else {}

func apply_interaction(result: Dictionary, context: Dictionary) -> Variant:
	return slime_stats.apply_interaction(result, context)

func receive_direct_damage(amount: float, source: String) -> void:
	InteractionResolver.apply_damage_points(self, amount, {"direct": true, "source": source})

func stop_movement() -> void:
	_pending_interact_target = null
	_nav_waypoints.clear()
	_nav_wp_idx = 0
	_stuck_timer = 0.0
	if _move_marker != null:
		_move_marker.visible = false
	_clear_path_dots()
	if state == MoveState.MOVING:
		state = MoveState.IDLE
	if is_on_floor() or _immersion > 0.0:
		velocity.x = 0.0
		velocity.z = 0.0
	if nav_agent != null:
		nav_agent.target_position = global_position

func cancel_charge() -> void:
	if state == MoveState.CHARGING:
		state = MoveState.IDLE
		_charge_time = 0.0
		_charge_cancelled = true
		if _charge_arrow != null:
			_charge_arrow.visible = false

func _on_water_world_loaded(_world: WorldDefinition) -> void:
	_reset_water_contact()

func _reset_water_contact() -> void:
	_immersion_time = 0.0
	if slime_stats != null:
		slime_stats.effects.set_wet_contact(false)
	_immersion = 0.0
	_surface_float = false
	_paddling_ashore = false
	_shore_jump = false
	_stroke_speed = 0.0
	set_collision_mask_value(SUNKEN_BANK_LAYER, false)

func _nav_ground_point(nav_map: RID, pos: Vector3) -> Vector3:
	# Project a surface click vertically onto the submerged navmesh to preserve its XZ.
	if is_instance_valid(_world_controller) and _world_controller.get_water_depth_at(pos) > 0.0:
		var column := Vector3(pos.x, WorldController.WATER_LEVEL, pos.z)
		var hit := NavigationServer3D.map_get_closest_point_to_segment(nav_map, column + Vector3.UP * 4.0, column + Vector3.DOWN * 5.0, true)
		if _horiz_dist(hit, pos) < 0.02:
			return hit
	return pos

func _compute_nav_waypoints(target_pos: Vector3) -> void:
	_query_nav_waypoints(target_pos)
	if get_collision_mask_value(SUNKEN_BANK_LAYER):
		_end_path_at_bank()

func _end_path_at_bank() -> void:
	var previous := global_position
	for i in range(_nav_wp_idx, _nav_waypoints.size()):
		var next := _nav_waypoints[i]
		var length := _horiz_dist(previous, next)
		# Subdivide long nav segments so an intervening strip of land also blocks the path.
		var samples := maxi(1, ceili(length / 0.25))
		for j in range(1, samples + 1):
			var progress := float(j) / samples
			if _world_controller.get_water_depth_at(previous.lerp(next, progress)) > 0.0:
				continue
			var clearance := _col_shape.position.y + length / samples
			var last_wet := previous.lerp(next, maxf(progress - clearance / maxf(length, 0.001), 0.0))
			_move_target_pos = Vector3(last_wet.x, _world_controller.get_ground_height_at(last_wet), last_wet.z)
			_nav_waypoints.resize(i + 1)
			_nav_waypoints[i] = _move_target_pos
			_pending_interact_target = null
			return
		previous = next

func _query_nav_waypoints(target_pos: Vector3) -> void:
	_nav_waypoints.clear()
	_nav_wp_idx = 0
	if nav_agent != null and nav_agent.is_inside_tree():
		var nav_map := nav_agent.get_navigation_map()
		if nav_map.is_valid():
			_resolve_world_refs()
			if _pending_interact_target == null and _has_clear_level_walk(target_pos):
				_move_target_pos = target_pos
				_nav_waypoints = PackedVector3Array([global_position, target_pos])
				_nav_wp_idx = 1
				return
			var start_pt := NavigationServer3D.map_get_closest_point(nav_map, _nav_ground_point(nav_map, global_position))
			var end_pt := NavigationServer3D.map_get_closest_point(nav_map, _nav_ground_point(nav_map, target_pos))
			if _pending_interact_target == null and _horiz_dist(end_pt, target_pos) <= 5.0:
				_move_target_pos = Vector3(end_pt.x, _sample_ground_y(end_pt.x, end_pt.z, target_pos.y), end_pt.z)
			var queried := NavigationServer3D.map_get_path(nav_map, start_pt, end_pt, true)
			if queried.size() >= 2:
				_nav_waypoints = _smooth_nav_path(nav_map, queried)
				# A deliberate interaction point can lie just inside an eroded mesh edge.
				if _require_exact_goal and _horiz_dist(_nav_waypoints[-1], target_pos) <= 0.85:
					_nav_waypoints.append(target_pos)
					_move_target_pos = target_pos
				_nav_wp_idx = 1
				# Skip any initial waypoint already horizontally at our feet
				while _nav_wp_idx < _nav_waypoints.size() - 1 and _horiz_dist(global_position, _nav_waypoints[_nav_wp_idx]) <= 0.30:
					_nav_wp_idx += 1
				return
	_nav_waypoints.append(global_position)
	_nav_waypoints.append(target_pos)
	_nav_wp_idx = 1

# Pull polygon-corridor paths tight using line-of-sight checks against the baked
# navmesh, live obstacle colliders (doors/gates/unbaked props), and water bounds.
func _smooth_nav_path(nav_map: RID, raw_path: PackedVector3Array) -> PackedVector3Array:
	if raw_path.size() <= 2:
		return raw_path

	# 1. Remove duplicate / near-zero-length jitter waypoints.
	var cleaned := PackedVector3Array()
	cleaned.append(raw_path[0])
	for i in range(1, raw_path.size() - 1):
		if _horiz_dist(cleaned[cleaned.size() - 1], raw_path[i]) >= 0.05:
			cleaned.append(raw_path[i])
	var last_pt := raw_path[raw_path.size() - 1]
	if _horiz_dist(cleaned[cleaned.size() - 1], last_pt) >= 0.02 or cleaned.size() == 1:
		cleaned.append(last_pt)
	else:
		cleaned[cleaned.size() - 1] = last_pt
	if cleaned.size() <= 2:
		return cleaned

	# 1b. Collapse nearly-collinear intermediate points so string-pulling runs on corners.
	var corners := PackedVector3Array([cleaned[0]])
	for i in range(1, cleaned.size() - 1):
		var a := corners[corners.size() - 1]
		var b := cleaned[i]
		var c := cleaned[i + 1]
		var ac := Vector2(c.x - a.x, c.z - a.z)
		var ac_len := ac.length()
		if ac_len > 0.001:
			var ab := Vector2(b.x - a.x, b.z - a.z)
			var perp := absf(ab.cross(ac)) / ac_len
			var proj := ab.dot(ac) / ac_len
			if perp <= 0.04 and proj >= 0.0 and proj <= ac_len:
				continue
		corners.append(b)
	corners.append(cleaned[cleaned.size() - 1])
	if corners.size() <= 2:
		return corners

	# 2. Backward-greedy line-of-sight string-pulling across waypoints.
	var pulled := PackedVector3Array([corners[0]])
	var anchor := 0
	while anchor < corners.size() - 1:
		var furthest := anchor + 1
		for candidate in range(corners.size() - 1, anchor + 1, -1):
			if _has_clear_nav_segment(nav_map, corners[anchor], corners[candidate]):
				furthest = candidate
				break
		pulled.append(corners[furthest])
		anchor = furthest

	# 3. Tighten any remaining wide dogleg corners around obstacles.
	if pulled.size() >= 3:
		for i in range(1, pulled.size() - 1):
			pulled[i] = _tighten_nav_corner(nav_map, pulled[i - 1], pulled[i], pulled[i + 1])
		# Re-run a quick pass in case corner tightening opened a direct line of sight.
		var final_pts := PackedVector3Array([pulled[0]])
		var idx := 0
		while idx < pulled.size() - 1:
			var best := idx + 1
			for cand in range(pulled.size() - 1, idx + 1, -1):
				if _has_clear_nav_segment(nav_map, pulled[idx], pulled[cand]):
					best = cand
					break
			final_pts.append(pulled[best])
			idx = best
		pulled = final_pts

	return pulled

func _tighten_nav_corner(nav_map: RID, a: Vector3, b: Vector3, c: Vector3) -> Vector3:
	var ab := Vector2(b.x - a.x, b.z - a.z)
	var bc := Vector2(c.x - b.x, c.z - b.z)
	if ab.length() < 0.4 or bc.length() < 0.4:
		return b
	var ac := Vector2(c.x - a.x, c.z - a.z)
	var ac_len_sq := ac.length_squared()
	if ac_len_sq < 0.01:
		return b
	var t_proj := clampf(ab.dot(ac) / ac_len_sq, 0.1, 0.9)
	var target := a.lerp(c, t_proj)
	if _horiz_dist(b, target) < 0.35:
		return b
	var has_wc := is_instance_valid(_world_controller)
	var keep_dry := has_wc and _world_controller.get_water_depth_at(a) <= 0.0 and _world_controller.get_water_depth_at(b) <= 0.0 and _world_controller.get_water_depth_at(c) <= 0.0
	var best_pt := b
	var lo := 0.0
	var hi := 1.0
	for _iter in 3:
		var mid := (lo + hi) * 0.5
		var cand := b.lerp(target, mid)
		if keep_dry and _world_controller.get_water_depth_at(cand) > 0.0:
			hi = mid
			continue
		var hit := NavigationServer3D.map_get_closest_point_to_segment(
			nav_map,
			Vector3(cand.x, cand.y + 1.5, cand.z),
			Vector3(cand.x, cand.y - 1.5, cand.z),
			true
		)
		if _horiz_dist(hit, cand) <= 0.08 and _has_clear_nav_segment(nav_map, a, hit) and _has_clear_nav_segment(nav_map, hit, c):
			best_pt = hit
			lo = mid
		else:
			hi = mid
	return best_pt

func _has_clear_nav_segment(nav_map: RID, a: Vector3, b: Vector3) -> bool:
	var dist := _horiz_dist(a, b)
	if dist <= 0.10:
		return true
	var has_wc := is_instance_valid(_world_controller)
	var keep_dry := has_wc and _world_controller.get_water_depth_at(a) <= 0.0 and _world_controller.get_water_depth_at(b) <= 0.0
	var space := get_world_3d().direct_space_state if is_inside_tree() else null
	var exclude: Array[RID] = [get_rid()]
	if _pending_interact_target is CollisionObject3D and is_instance_valid(_pending_interact_target):
		exclude.append((_pending_interact_target as CollisionObject3D).get_rid())
	var probe_shape: SphereShape3D = null
	var probe_query: PhysicsShapeQueryParameters3D = null
	var probe_r := 0.36
	if _col_shape != null and _col_shape.shape is SphereShape3D:
		probe_r = clampf((_col_shape.shape as SphereShape3D).radius * 0.90, 0.36, 0.46)
	if space != null:
		probe_shape = SphereShape3D.new()
		probe_shape.radius = probe_r
		probe_query = PhysicsShapeQueryParameters3D.new()
		probe_query.shape = probe_shape
		probe_query.collision_mask = (1 << 1)
		probe_query.exclude = exclude

	var steps := maxi(2, ceili(dist / 0.5))
	var step_d := dist / float(steps)
	var max_dy := maxf(0.45, step_d * 1.05)
	var prev_pt := a
	var prev_y := a.y
	for i in range(1, steps + 1):
		var t := float(i) / float(steps)
		var p := a.lerp(b, t)
		if keep_dry and _world_controller.get_water_depth_at(p) > 0.0:
			return false
		var hit := NavigationServer3D.map_get_closest_point_to_segment(
			nav_map,
			Vector3(p.x, prev_y + 1.5, p.z),
			Vector3(p.x, prev_y - 1.5, p.z),
			true
		)
		if _horiz_dist(hit, p) > 0.08:
			return false
		if absf(hit.y - prev_y) > max_dy:
			return false
		if space != null:
			var ray_from := Vector3(prev_pt.x, prev_y + 0.35, prev_pt.z)
			var ray_to := Vector3(hit.x, hit.y + 0.35, hit.z)
			var ray := PhysicsRayQueryParameters3D.create(ray_from, ray_to, (1 << 1), exclude)
			if not space.intersect_ray(ray).is_empty():
				return false
			if i < steps:
				probe_query.transform = Transform3D(Basis.IDENTITY, Vector3(hit.x, hit.y + 0.38, hit.z))
				if not space.intersect_shape(probe_query, 1).is_empty():
					return false
		prev_pt = hit
		prev_y = hit.y
	return true

# A nearby level walk can be shorter than the route through baked polygon corners.
# Check support along the segment and sweep the actual Slime collider for clearance.
func _has_clear_level_walk(goal: Vector3) -> bool:
	var start := global_position
	var distance := _horiz_dist(start, goal)
	if not is_instance_valid(_world_controller) or distance > 16.0 or absf(start.y - goal.y) > 0.16:
		return false
	var space := get_world_3d().direct_space_state
	var steps := maxi(1, ceili(distance / 0.4))
	for i in range(steps + 1):
		var foot := start.lerp(goal, float(i) / steps)
		if _world_controller.get_water_depth_at(foot) > 0.0:
			return false
		var ray := PhysicsRayQueryParameters3D.create(foot + Vector3.UP * 0.18, foot + Vector3.DOWN * 0.18, 1)
		if space.intersect_ray(ray).is_empty():
			return false
	var sweep := PhysicsShapeQueryParameters3D.new()
	sweep.shape = _col_shape.shape
	sweep.transform = _col_shape.global_transform.translated(Vector3.UP * 0.05)
	sweep.collision_mask = 3
	if not space.intersect_shape(sweep, 1).is_empty():
		return false
	sweep.motion = goal - start
	return space.cast_motion(sweep)[0] >= 1.0

func _sample_ground_y(wx: float, wz: float, fallback_y: float) -> float:
	if not is_inside_tree():
		return fallback_y
	var space := get_world_3d().direct_space_state
	if space == null:
		return fallback_y
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(wx, fallback_y + 0.40, wz),
		Vector3(wx, fallback_y - 5.0, wz),
		(1 << 0)
	)
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		return (hit["position"] as Vector3).y
	return fallback_y

func _path_display_height(pos: Vector3) -> float:
	_resolve_world_refs()
	if is_instance_valid(_world_controller):
		var depth := _world_controller.get_water_depth_at(pos)
		if depth > 0.0:
			return WorldController.WATER_LEVEL if can_float_in_water() else WorldController.WATER_LEVEL - depth
	return _sample_ground_y(pos.x, pos.z, pos.y) + _get_visual_ground_y_offset_at(pos.x, pos.z)

func _update_move_marker_position(pos: Vector3) -> void:
	if _move_marker != null:
		_move_marker.global_position = Vector3(pos.x, _path_display_height(pos) + 0.05, pos.z)

func _on_navigation_map_changed(map: RID) -> void:
	if state != MoveState.MOVING or nav_agent == null or nav_agent.get_navigation_map() != map:
		return
	var goal := _get_interact_target_point(_pending_interact_target) if is_instance_valid(_pending_interact_target) else _requested_move_target
	_move_target_pos = goal
	_compute_nav_waypoints(goal)
	_update_move_marker_position(_move_target_pos)
	_rebuild_path_dots_from_waypoints()

func is_paralyzed() -> bool:
	return slime_stats != null and slime_stats.effects.is_paralyzed()

func command_move_to(world_pos: Vector3, require_exact_goal := false) -> void:
	if slime_stats != null and slime_stats.is_dead:
		return
	if is_paralyzed():
		return
	if state == MoveState.CHARGING or state == MoveState.AIRBORNE:
		return
	_pending_interact_target = null
	_require_exact_goal = require_exact_goal
	_requested_move_target = world_pos
	_move_target_pos = world_pos
	_stuck_timer = 0.0
	_last_progress_pos = global_position
	_compute_nav_waypoints(world_pos)
	state = MoveState.MOVING
	if _move_marker != null:
		_update_move_marker_position(_move_target_pos)
		_move_marker_breath_time = 0.0
		_move_marker.scale = Vector3.ONE
		_move_marker.visible = true
	_rebuild_path_dots_from_waypoints()

func get_interact_reach(target: Node3D) -> float:
	var bonus := 0.0
	if target != null and is_instance_valid(target) and target.has_meta("interact_radius_bonus"):
		bonus = float(target.get_meta("interact_radius_bonus", 0.0))
	return GameConfig.INTERACT_DISTANCE + bonus

func _get_interact_target_point(target: Node3D) -> Vector3:
	if target == null or not is_instance_valid(target):
		return Vector3.ZERO
	if target is FallenTreeLog:
		var fl := target as FallenTreeLog
		var a := Vector2(fl.global_position.x, fl.global_position.z)
		var d_xz := Vector2(fl.fall_dir.x, fl.fall_dir.z)
		if d_xz.length_squared() < 0.0001:
			d_xz = Vector2(1.0, 0.0)
		else:
			d_xz = d_xz.normalized()
		var b := a + d_xz * fl.log_length
		var p := Vector2(global_position.x, global_position.z)
		var ab := b - a
		var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
		var closest := a + ab * t
		return Vector3(closest.x, fl.global_position.y, closest.y)
	return target.global_position

func can_reach_resource_depth(resource: ResourceNode) -> bool:
	_resolve_world_refs()
	if not is_instance_valid(_world_controller):
		return true
	var target := resource.global_position
	var target_depth := minf(_world_controller.get_water_depth_at(target), WorldController.WATER_LEVEL - target.y)
	if target_depth <= PondBlocks.STEP_HEIGHT + 0.0001:
		return true
	var actor_depth := 0.0
	if not _surface_float and _world_controller.get_water_depth_at(global_position) > 0.0:
		actor_depth = maxf(0.0, WorldController.WATER_LEVEL - global_position.y)
	return target_depth - actor_depth <= PondBlocks.STEP_HEIGHT + 0.05

func command_interact_with(target: Node3D, reach_override := 0.0) -> void:
	if slime_stats != null and slime_stats.is_dead:
		return
	if is_paralyzed():
		return
	if state == MoveState.CHARGING or state == MoveState.AIRBORNE:
		return
	if target == null or not is_instance_valid(target):
		return
	if target is ResourceNode and not can_reach_resource_depth(target):
		stop_movement()
		interaction_depth_blocked.emit()
		return
	var tgt_p := _get_interact_target_point(target)
	var dist := _horiz_dist(global_position, tgt_p)
	if dist <= (reach_override if reach_override > 0.0 else get_interact_reach(target)):
		stop_movement()
		interact_target_reached.emit(target)
		return
	_pending_interact_target = target
	_pending_interact_reach = reach_override
	_require_exact_goal = false
	_requested_move_target = tgt_p
	_move_target_pos = tgt_p
	_stuck_timer = 0.0
	_last_progress_pos = global_position
	_compute_nav_waypoints(tgt_p)
	state = MoveState.MOVING
	if _move_marker != null:
		_update_move_marker_position(_move_target_pos)
		_move_marker_breath_time = 0.0
		_move_marker.scale = Vector3.ONE
		_move_marker.visible = true
	_rebuild_path_dots_from_waypoints()

func handle_space_pressed(aim_world_pos: Vector3) -> void:
	if input_locked_by_ui or (slime_stats != null and slime_stats.is_dead) or is_paralyzed():
		return
	if state == MoveState.AIRBORNE or not (is_on_floor() or _surface_float):
		return
	stop_movement()
	state = MoveState.CHARGING
	_charge_time = 0.0
	_charge_elapsed = 0.0
	_charge_cancelled = false
	_update_aim_from_world_pos(aim_world_pos)
	if _charge_arrow != null:
		_charge_arrow.visible = true
		_update_charge_arrow_visual()

func handle_space_released() -> void:
	if _charge_cancelled:
		_charge_cancelled = false
		return
	if state != MoveState.CHARGING:
		return
	if is_paralyzed():
		if _charge_arrow != null:
			_charge_arrow.visible = false
		state = MoveState.IDLE
		return
	if _charge_arrow != null:
		_charge_arrow.visible = false
	var q := clampf(
		(_charge_time - GameConfig.JUMP_CHARGE_MIN) / maxf(GameConfig.JUMP_CHARGE_MAX - GameConfig.JUMP_CHARGE_MIN, 0.01),
		0.0,
		1.0
	)
	var carry_w := inventory.get_total_mass() if inventory != null else 0.0
	var h_mult := slime_stats.get_jump_h_mult(carry_w) if slime_stats != null else 1.0
	var v_mult := slime_stats.get_jump_v_mult(carry_w) if slime_stats != null else 1.0

	var h_speed := (GameConfig.JUMP_H_BASE + GameConfig.JUMP_H_CHARGE * q) * h_mult
	var v_speed := (GameConfig.JUMP_V_BASE + GameConfig.JUMP_V_CHARGE * q) * v_mult

	# Water resists the initial stroke as well as subsequent motion through it.
	h_speed *= lerpf(1.0, 0.74, _immersion)
	v_speed *= lerpf(1.0, 0.78, _immersion)
	# A charged push from the bed can clear a one-block submerged step.
	_stroke_speed = 0.0
	if _immersion > 0.0 and is_on_floor():
		var jump_ability := slime_stats.effects.get_effective_jump_ability() if slime_stats != null else 0.0
		var depth := _world_controller.get_water_depth_at(global_position)
		# Keep the loaded shore jump gated at the same dose as the movement curve changes.
		var required_ability := SlimeStats.StatusEffects.mobility_response(SHORE_JUMP_AGILITY)
		_shore_jump = not can_float_in_water() and jump_ability + 0.000001 >= required_ability and is_equal_approx(depth, PondBlocks.STEP_HEIGHT)
		if _shore_jump:
			set_collision_mask_value(SUNKEN_BANK_LAYER, false)
		if _immersion >= 0.98 or _shore_jump:
			_stroke_speed = h_speed
			v_speed = maxf(v_speed, lerpf(1.4, maxf(1.4, 4.4 + 4.0 * jump_ability), q))
	_begin_airborne(Vector3(_aim_dir.x * h_speed, v_speed, _aim_dir.z * h_speed))
	jumped.emit(q)

func launch_from_explosion(impulse: Vector3) -> void:
	launch_from_trap(impulse)

func apply_knockback(impulse: Vector3) -> void:
	if physics_frozen or (slime_stats != null and slime_stats.is_dead):
		return
	if not impulse.is_finite() or impulse.is_zero_approx():
		return
	var base_vel := velocity
	if is_on_floor() and base_vel.y < 0.0:
		base_vel.y = 0.0
	var new_vel := base_vel + impulse
	if impulse.y > 0.35 or (not is_on_floor() and new_vel.y > 0.35):
		var capped := _clamp_launch_velocity(new_vel, MAX_TRAP_LAUNCH_VY, MAX_TRAP_LAUNCH_H)
		stop_movement()
		cancel_charge()
		_stroke_speed = 0.0
		_external_knockback = Vector3.ZERO
		_begin_airborne(capped)
		return
	velocity = new_vel
	if state == MoveState.MOVING or state == MoveState.IDLE:
		_external_knockback.x += impulse.x
		_external_knockback.z += impulse.z

func launch_from_plant(base_velocity: Vector3) -> void:
	var scaled := get_mass_scaled_impact_velocity(base_velocity)
	launch_from_trap(_clamp_launch_velocity(scaled, MAX_PLANT_LAUNCH_VY, MAX_PLANT_LAUNCH_H))

func get_mass_scaled_impact_velocity(base_velocity: Vector3) -> Vector3:
	var body_mass := slime_stats.mass if slime_stats != null else GameConfig.SLIME_INITIAL_MASS
	var cargo_mass := inventory.get_total_mass() if inventory != null else 0.0
	return mass_scaled_impact_velocity(base_velocity, body_mass + cargo_mass)

static func mass_scaled_impact_velocity(base_velocity: Vector3, total_mass: float) -> Vector3:
	var reference_mass := GameConfig.SLIME_INITIAL_MASS
	return base_velocity * (reference_mass / maxf(reference_mass * 0.5, total_mass))

static func _clamp_launch_velocity(raw_velocity: Vector3, max_vy: float, max_h: float) -> Vector3:
	var horiz := Vector2(raw_velocity.x, raw_velocity.z)
	if horiz.length() > max_h:
		horiz = horiz.normalized() * max_h
	return Vector3(horiz.x, clampf(raw_velocity.y, 0.0, max_vy), horiz.y)

func launch_from_trap(launch_velocity: Vector3) -> void:
	if (slime_stats != null and slime_stats.is_dead) or launch_velocity.y <= 0.0:
		return
	var capped := _clamp_launch_velocity(launch_velocity, MAX_TRAP_LAUNCH_VY, MAX_TRAP_LAUNCH_H)
	if state == MoveState.AIRBORNE:
		# Cap re-launches while already airborne so consecutive triggers cannot stack height above the single-launch ceiling.
		var max_rise := (capped.y * capped.y) / (2.0 * GameConfig.GRAVITY)
		var ceiling_y := _air_launch_base_y + max_rise
		var remaining_rise := maxf(0.0, ceiling_y - global_position.y)
		var max_allowed_vy := sqrt(2.0 * GameConfig.GRAVITY * remaining_rise)
		capped.y = minf(capped.y, max_allowed_vy)
		if capped.y <= 0.01 and velocity.y >= 0.0:
			capped.y = velocity.y
	stop_movement()
	cancel_charge()
	_stroke_speed = 0.0
	_begin_airborne(capped)

func _begin_airborne(initial_velocity: Vector3) -> void:
	var was_airborne := state == MoveState.AIRBORNE
	if not was_airborne:
		_air_launch_base_y = global_position.y
	velocity = initial_velocity
	state = MoveState.AIRBORNE
	_ungrounded_time = UNGROUNDED_AIRBORNE_DELAY
	_air_peak_y = maxf(_air_peak_y, global_position.y) if was_airborne else global_position.y
	_jelly_squash = -0.32
	_anim_force_snap = true

func update_charge_aim(aim_world_pos: Vector3) -> void:
	if state == MoveState.CHARGING:
		_update_aim_from_world_pos(aim_world_pos)

func _update_aim_from_world_pos(aim_world_pos: Vector3) -> void:
	var d := Vector3(aim_world_pos.x - global_position.x, 0.0, aim_world_pos.z - global_position.z)
	if d.length() > 0.05:
		_aim_dir = d.normalized()

var _flame_interval := 0.0

func _process(delta: float) -> void:
	_flame_interval = maxf(0.0, _flame_interval - delta)
	if _flame_interval <= 0.0 and slime_stats != null and not slime_stats.is_dead:
		var burning := slime_stats.effects.get_strength("burning")
		if burning > 0.0:
			var height := get_body_height()
			get_tree().call_group("world_particles", "actor_flames", global_position + Vector3.UP * height * 0.65, height * 0.42, burning)
			_flame_interval = 0.075
	if _move_marker != null and _move_marker.visible:
		_move_marker_breath_time += delta
		var wave := sin(_move_marker_breath_time * 4.2)
		var breath_scale := 1.0 + wave * 0.14
		_move_marker.scale = Vector3(breath_scale, 1.0, breath_scale)
		if _move_marker_mat != null:
			_move_marker_mat.set_shader_parameter("pulse_alpha", 0.92 + wave * 0.08)

	_update_hit_flash(delta)
	_update_frost_visual(delta)
	_step_posterized_animation(delta)

func _on_direct_damage_taken(_amount: float, _source: String) -> void:
	trigger_hit_flash()

func trigger_hit_flash() -> void:
	_hit_flash = HIT_FLASH_DURATION
	if _body_material != null:
		_body_material.set_shader_parameter("hit_flash", 1.0)

func _update_hit_flash(delta: float) -> void:
	if _hit_flash <= 0.0:
		return
	_hit_flash = maxf(0.0, _hit_flash - delta)
	var strength := clampf(_hit_flash / HIT_FLASH_DURATION, 0.0, 1.0)
	if _body_material != null:
		_body_material.set_shader_parameter("hit_flash", strength)

func _update_frost_visual(delta: float) -> void:
	if _body_material == null:
		return
	var target := clampf(slime_stats.effects.get_strength("frost"), 0.0, 1.0) if slime_stats != null and not slime_stats.is_dead else 0.0
	if absf(target - _frost_visual) <= 0.0005:
		return
	_frost_visual = move_toward(_frost_visual, target, delta * 3.2)
	if absf(_frost_visual - target) <= 0.001:
		_frost_visual = target
	_body_material.set_shader_parameter("frost_amount", _frost_visual)

func set_physics_frozen(frozen: bool) -> void:
	physics_frozen = frozen
	if frozen:
		velocity = Vector3.ZERO
		_external_knockback = Vector3.ZERO
		state = MoveState.IDLE
		_pending_interact_target = null
		_nav_waypoints.clear()
		_nav_wp_idx = 0
		_ungrounded_time = 0.0
		_air_peak_y = global_position.y
		_air_launch_base_y = global_position.y
		if _charge_arrow != null:
			_charge_arrow.visible = false
		if _move_marker != null:
			_move_marker.visible = false
		_clear_path_dots()


func _physics_process(delta: float) -> void:
	if physics_frozen:
		velocity = Vector3.ZERO
		_ungrounded_time = 0.0
		_air_peak_y = global_position.y
		_air_launch_base_y = global_position.y
		return
	if slime_stats != null and slime_stats.is_dead:
		slime_stats.effects.set_wet_contact(false)
		if _charge_arrow != null:
			_charge_arrow.visible = false
		if _move_marker != null:
			_move_marker.visible = false
		_clear_path_dots()
		return

	if _refresh_water_path:
		_refresh_water_path = false
		if state == MoveState.MOVING:
			_update_move_marker_position(_move_target_pos)
			_rebuild_path_dots_from_waypoints()
	if _update_water_physics(delta):
		_ungrounded_time = 0.0
	elif not is_on_floor():
		_ungrounded_time += delta
		velocity.y -= GameConfig.GRAVITY * delta
		if global_position.y > _air_peak_y:
			_air_peak_y = global_position.y
		# Only switch to AIRBORNE after sustained ungrounded time (prevents 1-frame Jolt sphere jitter cancelling clicks)
		if state != MoveState.AIRBORNE and _ungrounded_time >= UNGROUNDED_AIRBORNE_DELAY and not _following_water_path():
			_clear_path_dots()
			if _move_marker != null:
				_move_marker.visible = false
			state = MoveState.AIRBORNE
	else:
		_ungrounded_time = 0.0
		# Small downward stick force keeps sphere collider locked to flat ground and small steps
		if state != MoveState.AIRBORNE and velocity.y <= 0.0:
			velocity.y = -0.5

	if is_paralyzed():
		if state == MoveState.CHARGING:
			if _charge_arrow != null:
				_charge_arrow.visible = false
			state = MoveState.IDLE
		elif state == MoveState.MOVING:
			stop_movement()

	match state:
		MoveState.CHARGING:
			velocity.x = 0.0
			velocity.z = 0.0
			_charge_elapsed += delta
			_charge_time = minf(_charge_time + delta, GameConfig.JUMP_CHARGE_MAX)
			_update_charge_arrow_visual()
		MoveState.AIRBORNE:
			pass
		MoveState.MOVING:
			_process_navigation(delta)
		MoveState.IDLE:
			if _external_knockback.length_squared() > 0.0001:
				velocity.x = _external_knockback.x
				velocity.z = _external_knockback.z
				_external_knockback.x = move_toward(_external_knockback.x, 0.0, 12.0 * delta)
				_external_knockback.z = move_toward(_external_knockback.z, 0.0, 12.0 * delta)
			else:
				velocity.x = move_toward(velocity.x, 0.0, 18.0 * delta)
				velocity.z = move_toward(velocity.z, 0.0, 18.0 * delta)

	_paddle_over_bank_lip()
	var hvel := Vector2(velocity.x, velocity.z)
	var pre_slide_vy := velocity.y
	_update_movement_facing()

	gravity_motion.slide(self)
	_external_knockback = AlchemicalForces.resolve_wall_impact(self, _external_knockback)
	if state == MoveState.AIRBORNE and velocity.y > maxf(pre_slide_vy, 0.0):
		velocity.y = maxf(pre_slide_vy, 0.0)
	if state == MoveState.MOVING and get_slide_collision_count() > 0:
		_push_cargo(Vector3(hvel.x, 0.0, hvel.y), delta)

	var now_on_floor := is_on_floor()
	if now_on_floor or state != MoveState.AIRBORNE:
		_shore_jump = false
	if now_on_floor:
		_ungrounded_time = 0.0
		if state == MoveState.AIRBORNE:
			var drop_h := _air_peak_y - global_position.y
			var fall_dmg := 0.0
			if drop_h > GameConfig.FALL_DAMAGE_HEIGHT_THRESHOLD and not _is_in_prep_lab():
				fall_dmg = (drop_h - GameConfig.FALL_DAMAGE_HEIGHT_THRESHOLD) * GameConfig.FALL_DAMAGE_PER_METER
				var impact := InteractionResolver.apply_damage_points(self, fall_dmg, {"direct": true, "source": "高处坠落"})
				fall_dmg = float(impact.get(InteractionResolver.DAMAGE_STRENGTH, 0.0))
			_jelly_squash = clampf(0.22 + drop_h * 0.08, 0.18, 0.42)
			_anim_force_snap = true
			state = MoveState.IDLE
			velocity.x = 0.0
			velocity.z = 0.0
			if drop_h > 0.32 and _immersion < 0.1:
				get_tree().call_group("world_particles", "dust", global_position, clampf(drop_h * 0.35, 0.15, 1.65))
			landed.emit(fall_dmg)
		if global_position.y > -1.0:
			_last_safe_pos = global_position
		_air_peak_y = global_position.y
		_air_launch_base_y = global_position.y
	_was_on_floor = now_on_floor

	if global_position.y < GameConfig.KILL_PLANE_Y:
		_handle_kill_plane()

	if state == MoveState.MOVING:
		# Local avoidance can move the body away from the previously sampled line.
		if _path_dot_consumed_idx < _path_dot_positions.size() and _horiz_dist(global_position, _path_dot_positions[_path_dot_consumed_idx]) > PATH_DOT_SPACING * 2.0:
			_rebuild_path_dots_from_waypoints()
		else:
			_update_visible_path_dots()

	_update_jelly_animation(delta)
	_update_wetness(delta)
	if slime_stats != null:
		var grav_strength := slime_stats.effects.get_strength("gravity")
		if grav_strength > 0.01:
			ALCHEMICAL_FORCES.pull_nearby(get_tree(), global_position + Vector3.UP * 0.45, 5.2, 0.85 * grav_strength, delta, self, true, self)

# A kinematic walker has no simulated mass. Limit its shove to a finite
# impulse per physics step so a heavy platform takes more effort to move.
func _push_cargo(walk_velocity: Vector3, delta: float) -> void:
	for i in get_slide_collision_count():
		var contact := get_slide_collision(i)
		var cargo := contact.get_collider() as PhysicalItem
		if cargo == null or cargo.is_claimed or absf(contact.get_normal().y) > 0.65:
			continue
		var normal := contact.get_normal()
		var direction := Vector3(-normal.x, 0.0, -normal.z).normalized()
		var closing_speed := (walk_velocity - cargo.linear_velocity).dot(direction)
		if closing_speed > 0.0:
			var body_mass := slime_stats.mass if slime_stats != null else GameConfig.SLIME_INITIAL_MASS
			var impulse := minf(cargo.mass * closing_speed, body_mass * CARGO_PUSH_RESPONSE * closing_speed * delta)
			if cargo.freeze:
				if cargo.network_item_id > 0 and not multiplayer.is_server():
					get_tree().call_group("shared_items", "request_push", cargo, direction * impulse)
				continue
			cargo.apply_central_impulse(direction * impulse)
			return

func _update_wetness(delta: float) -> void:
	if slime_stats == null:
		return
	var radius := GameConfig.SLIME_BASE_RADIUS * slime_stats.get_size_scale()
	var contact := is_instance_valid(_world_controller) and _world_controller.is_touching_water(global_position, radius * 0.55)
	slime_stats.effects.set_wet_contact(contact)
	if contact and inventory != null and _world_controller.get_water_depth_at(global_position) > 0.0:
		_immersion_time += delta
		if _immersion_time >= Inventory.IMMERSION_INTERVAL:
			_immersion_time = fmod(_immersion_time, Inventory.IMMERSION_INTERVAL)
			_fill_immersed_vessels()
	else:
		_immersion_time = 0.0
	var strength := slime_stats.effects.get_strength("wet")
	if strength <= 0.0:
		_wet_drip_credit = 0.0
		return
	_wet_drip_credit += 14.0 * strength * delta
	if _wet_drip_credit >= 1.0:
		_wet_drip_credit -= 1.0
		get_tree().call_group("world_particles", "wet_drip_from", self)

# The support point of the deformed mesh gives a vertical drop column outside
# the entire current silhouette, including charge squash and attack tilt.
func wet_drip_origin(direction: Vector3, clearance: float) -> Vector3:
	if _body_mesh == null or _body_mesh.mesh == null:
		return Vector3.INF
	if _wet_mesh != _body_mesh.mesh:
		_wet_mesh = _body_mesh.mesh
		_wet_vertices = _wet_mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var body := _body_mesh.global_transform
	var axis := body.basis.transposed() * direction
	var farthest := -INF
	var side := Vector3.ZERO
	for vertex in _wet_vertices:
		var support := axis.dot(vertex)
		if support > farthest:
			farthest = support
			side = vertex
	var origin := body.origin + direction * (farthest + clearance)
	origin.y = (body * side).y
	return origin

func blocks_wet_drip(point: Vector3, clearance: float) -> bool:
	if _body_mesh == null:
		return false
	var transform := _body_mesh.global_transform
	var hit := transform.affine_inverse() * point
	var scale := transform.basis.get_scale().abs()
	var side_gap := clearance / maxf(0.001, minf(scale.x, scale.z))
	var height_gap := clearance / maxf(0.001, scale.y)
	var height := GameConfig.SLIME_BASE_RADIUS * BUN_HEIGHT_PER_RADIUS
	if hit.y < -height_gap or hit.y > height + height_gap:
		return false
	var belly := height * 0.28
	var y := clampf(belly, hit.y - height_gap, hit.y + height_gap)
	var cross_section := 0.0
	if y < belly:
		var n := pow(clampf(1.0 - y / belly, 0.0, 1.0), 3.4 / 2.0)
		cross_section = pow(sqrt(1.0 - n * n), 2.0 / 3.4)
	else:
		var n := clampf((y - belly) / (height - belly), 0.0, 1.0)
		cross_section = sqrt(1.0 - n * n) * (1.0 - 0.14 * n * n)
	return Vector2(hit.x, hit.z).length() <= GameConfig.SLIME_BASE_RADIUS * 1.14 * cross_section + side_gap

func _fill_immersed_vessels() -> void:
	var plan := inventory.immersion_plan()
	if plan.is_empty():
		return
	var units := inventory.immersion_demand(plan)
	if units <= 0.0001:
		return
	if not multiplayer.is_server() and _world_controller.get_spring_at(global_position) != null:
		get_tree().call_group("shared_fixtures", "request_immersion", plan, units)
		return
	inventory.fill_immersed(plan, _world_controller.draw_map_liquid(global_position, units))

func _update_water_physics(delta: float) -> bool:
	_resolve_world_refs()
	_immersion = 0.0
	_surface_float = false
	if not is_instance_valid(_world_controller) or slime_stats == null:
		return false
	var depth := _world_controller.get_water_depth_at(global_position)
	if depth <= 0.0:
		return false

	var draft := GameConfig.SLIME_BASE_RADIUS * slime_stats.get_size_scale()
	_immersion = WaterPhysics.submerged_fraction(WorldController.WATER_LEVEL, global_position.y, draft)
	if _immersion <= 0.0:
		return false
	# Activate only after entering the water. Keep it on during rock landings
	# and jumps, including the airborne part of a stroke near the bank.
	if not _shore_jump and not can_float_in_water() and not get_collision_mask_value(SUNKEN_BANK_LAYER):
		set_collision_mask_value(SUNKEN_BANK_LAYER, true)
		if state == MoveState.MOVING:
			_end_path_at_bank()
			_update_move_marker_position(_move_target_pos)
			_rebuild_path_dots_from_waypoints()
	# Net weight after displacement. Resistance opposes motion on both the rise and the descent.
	var buoyant_accel := WaterPhysics.buoyancy(GameConfig.GRAVITY, _immersion, _water_density) - GameConfig.GRAVITY
	# Keep very small differences around neutral density perceptible in a short pond crossing.
	if _water_density > 1.0:
		buoyant_accel = minf(buoyant_accel, -0.9)
	elif can_float_in_water() and global_position.y < WorldController.WATER_LEVEL - draft - 0.12:
		buoyant_accel = maxf(buoyant_accel, 0.9)
	velocity.y += buoyant_accel * delta
	# Stronger resistance on fast entry cushions plunges. Steady bottom travel stays responsive.
	velocity.y *= WaterPhysics.vertical_damping(velocity.y, _immersion, delta, state == MoveState.AIRBORNE and velocity.y > 0.0)
	_surface_float = can_float_in_water() and depth > draft * _water_density and global_position.y >= WorldController.WATER_LEVEL - draft - 0.12
	if state == MoveState.AIRBORNE:
		if _stroke_speed > 0.0 and velocity.y > 0.0:
			# Sustain the kicked direction over the lip after colliding with a vertical riser.
			_stroke_speed *= exp(-0.50 * _immersion * delta)
			velocity.x = _aim_dir.x * _stroke_speed
			velocity.z = _aim_dir.z * _stroke_speed
		else:
			var drag := WaterPhysics.horizontal_damping(_immersion, delta)
			velocity.x *= drag
			velocity.z *= drag
		if velocity.y <= 0.0 and _immersion >= 0.6:
			state = MoveState.IDLE
			_jelly_squash = 0.15
			_anim_force_snap = true
			landed.emit(0.0)
	return true

func _following_water_path() -> bool:
	if state != MoveState.MOVING or not is_instance_valid(_world_controller):
		return false
	# Maintain the clicked path while stepping off a low pond rim, or while
	# the buoyant body clears the last few centimetres of the waterline.
	return _paddling_ashore or (global_position.y <= WorldController.WATER_LEVEL + 0.36 and _world_controller.get_water_depth_at(global_position) > 0.0)

func _paddle_over_bank_lip() -> void:
	var was_paddling := _paddling_ashore
	_paddling_ashore = false
	if state != MoveState.MOVING or not can_float_in_water() or not (_surface_float or was_paddling):
		return
	var direction := Vector3(velocity.x, 0.0, velocity.z).normalized()
	if direction == Vector3.ZERO or _world_controller.get_water_depth_at(global_position) <= 0.0:
		return
	var ahead := global_position + direction * (_col_shape.position.y + 0.20)
	if _world_controller.get_water_depth_at(ahead) > 0.0:
		return
	var ground := _world_controller.get_ground_height_at(ahead)
	if ground > WorldController.WATER_LEVEL + 0.40:
		return
	# Lift the character with a stroke only at the land/water contact. Its
	# sphere still sweeps against the shelf, rocks and overhangs in move_and_slide.
	_paddling_ashore = true
	velocity.y = maxf(velocity.y, clampf((ground + 0.07 - global_position.y) * 8.0, 0.0, 2.5))

func get_navigation_move_speed() -> float:
	var carry_w := inventory.get_total_mass() if inventory != null else 0.0
	var speed := GameConfig.BASE_GROUND_SPEED * (slime_stats.get_total_move_mult(carry_w) if slime_stats != null else 1.0)
	speed *= lerpf(1.0, 0.65, _immersion)
	if inventory != null and _immersion > 0.0 and (_surface_float or _paddling_ashore or can_float_in_water()):
		speed *= inventory.get_water_surface_speed_mult()
	return speed

func _process_navigation(delta: float) -> void:
	if _pending_interact_target != null:
		if not is_instance_valid(_pending_interact_target):
			stop_movement()
			return
		if _pending_interact_target is ResourceNode and not can_reach_resource_depth(_pending_interact_target):
			stop_movement()
			interaction_depth_blocked.emit()
			return
		var tgt_pt := _get_interact_target_point(_pending_interact_target)
		var dist_t := _horiz_dist(global_position, tgt_pt)
		if dist_t <= (_pending_interact_reach if _pending_interact_reach > 0.0 else get_interact_reach(_pending_interact_target)):
			var tgt := _pending_interact_target
			stop_movement()
			interact_target_reached.emit(tgt)
			return
		if _horiz_dist(_move_target_pos, tgt_pt) > 0.35:
			_move_target_pos = tgt_pt
			_compute_nav_waypoints(_move_target_pos)
			_rebuild_path_dots_from_waypoints()
			if _move_marker != null:
				_update_move_marker_position(_move_target_pos)

	var dist_goal := _horiz_dist(global_position, _move_target_pos)
	# A normal stopping radius can leave the player on the bank of a small pool.
	if dist_goal <= (0.06 if _require_exact_goal else 0.28):
		if _pending_interact_target != null and is_instance_valid(_pending_interact_target):
			var tgt2 := _pending_interact_target
			stop_movement()
			interact_target_reached.emit(tgt2)
			return
		stop_movement()
		return

	# Advance along XZ waypoints (immune to NavMesh vertical voxel height offset)
	while _nav_wp_idx < _nav_waypoints.size() - 1 and _horiz_dist(global_position, _nav_waypoints[_nav_wp_idx]) <= 0.38:
		_nav_wp_idx += 1

	var steer_pt := _move_target_pos
	if _nav_wp_idx < _nav_waypoints.size():
		steer_pt = _nav_waypoints[_nav_wp_idx]

	var dir := Vector3(steer_pt.x - global_position.x, 0.0, steer_pt.z - global_position.z)
	if dir.length() < 0.05:
		if _nav_wp_idx < _nav_waypoints.size() - 1:
			_nav_wp_idx += 1
			return
		stop_movement()
		return

	var speed := get_navigation_move_speed()
	if _require_exact_goal:
		speed = minf(speed, dist_goal / delta)
	dir = _apply_local_obstacle_avoidance(dir.normalized(), dist_goal)
	velocity.x = dir.x * speed + _external_knockback.x
	velocity.z = dir.z * speed + _external_knockback.z
	_external_knockback.x = move_toward(_external_knockback.x, 0.0, 18.0 * delta)
	_external_knockback.z = move_toward(_external_knockback.z, 0.0, 18.0 * delta)
	_walk_bob += delta * maxf(speed * 2.4, 3.0)

	# Stuck detection so blocked clicks stop cleanly instead of sliding forever
	if _horiz_dist(global_position, _last_progress_pos) > 0.08:
		_last_progress_pos = global_position
		_stuck_timer = 0.0
	else:
		_stuck_timer += delta
		if _stuck_timer > 0.70:
			stop_movement()

func _apply_local_obstacle_avoidance(desired_dir: Vector3, dist_to_goal: float) -> Vector3:
	if dist_to_goal <= 0.55 or not is_inside_tree():
		return desired_dir
	var space := get_world_3d().direct_space_state
	if space == null:
		return desired_dir

	var probe_len := minf(1.15, dist_to_goal - 0.15)
	if probe_len <= 0.35:
		return desired_dir

	var origin := global_position + Vector3(0.0, 0.30, 0.0)
	var mask := (1 << 1)
	var exclude: Array[RID] = [get_rid()]
	if _pending_interact_target is CollisionObject3D and is_instance_valid(_pending_interact_target):
		exclude.append((_pending_interact_target as CollisionObject3D).get_rid())

	var q_fwd := PhysicsRayQueryParameters3D.create(origin, origin + desired_dir * probe_len, mask, exclude)
	var hit_fwd := space.intersect_ray(q_fwd)
	if hit_fwd.is_empty():
		return desired_dir

	# Forward path has a small collider; probe left and right whiskers to smoothly sidestep it
	for angle_deg in [38.0, 72.0]:
		var rad := deg_to_rad(angle_deg)
		var dir_l := desired_dir.rotated(Vector3.UP, rad)
		var dir_r := desired_dir.rotated(Vector3.UP, -rad)
		var hit_l := space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin + dir_l * probe_len, mask, exclude))
		var hit_r := space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin + dir_r * probe_len, mask, exclude))
		if hit_l.is_empty() and hit_r.is_empty():
			# Pick the side closer to the obstacle's tangent / away from hit normal
			var n: Vector3 = hit_fwd["normal"]
			n.y = 0.0
			return dir_l if dir_l.dot(n) >= dir_r.dot(n) else dir_r
		elif hit_l.is_empty():
			return dir_l
		elif hit_r.is_empty():
			return dir_r

	return desired_dir

func _clear_path_dots() -> void:
	_path_dot_positions.clear()
	_path_dot_consumed_idx = 0
	if _path_dots == null:
		return
	_path_dots.visible = false
	if _path_dots.multimesh != null:
		_path_dots.multimesh.visible_instance_count = 0

func _get_active_path_points() -> PackedVector3Array:
	var pts := PackedVector3Array()
	pts.append(global_position)
	if _nav_waypoints.size() >= 2 and _nav_wp_idx < _nav_waypoints.size():
		for i in range(_nav_wp_idx, _nav_waypoints.size()):
			var wp := _nav_waypoints[i]
			pts.append(wp)
	else:
		pts.append(_move_target_pos)
	return pts

func _rebuild_path_dots_from_waypoints() -> void:
	_path_dot_positions.clear()
	_path_dot_consumed_idx = 0
	if _path_dots == null or _path_dots.multimesh == null or state != MoveState.MOVING:
		_clear_path_dots()
		return

	var pts := _get_active_path_points()
	if pts.size() < 2:
		_clear_path_dots()
		return

	var total_len := 0.0
	for i in range(pts.size() - 1):
		total_len += _horiz_dist(pts[i], pts[i + 1])

	if total_len <= PATH_DOT_START_OFFSET + PATH_DOT_END_MARGIN:
		_clear_path_dots()
		return

	var next_sample_dist := PATH_DOT_START_OFFSET
	var max_sample_dist := total_len - PATH_DOT_END_MARGIN
	var accum := 0.0

	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var seg_len := _horiz_dist(a, b)
		if seg_len <= 0.001:
			continue
		while next_sample_dist <= accum + seg_len and next_sample_dist <= max_sample_dist and _path_dot_positions.size() < PATH_DOT_MAX_COUNT:
			var t := (next_sample_dist - accum) / seg_len
			var p := a.lerp(b, t)
			var ground_y := _path_display_height(p)
			_path_dot_positions.append(Vector3(p.x, ground_y + 0.05, p.z))
			next_sample_dist += PATH_DOT_SPACING
		accum += seg_len
		if _path_dot_positions.size() >= PATH_DOT_MAX_COUNT:
			break

	_update_visible_path_dots()

func _update_visible_path_dots() -> void:
	if _path_dots == null or _path_dots.multimesh == null:
		return
	if state != MoveState.MOVING or _path_dot_positions.is_empty():
		_path_dots.visible = false
		_path_dots.multimesh.visible_instance_count = 0
		return

	# Consume dots that the player has reached or passed, keeping remaining dots fixed in world space
	var total := _path_dot_positions.size()
	while _path_dot_consumed_idx < total:
		var dot_p := _path_dot_positions[_path_dot_consumed_idx]
		if _horiz_dist(global_position, dot_p) <= PATH_DOT_SPACING * 0.4:
			_path_dot_consumed_idx += 1
		elif _path_dot_consumed_idx + 1 < total:
			var next_p := _path_dot_positions[_path_dot_consumed_idx + 1]
			var seg := Vector2(next_p.x - dot_p.x, next_p.z - dot_p.z)
			var to_player := Vector2(global_position.x - dot_p.x, global_position.z - dot_p.z)
			if seg.length_squared() > 0.001 and to_player.dot(seg) > 0.0 and _horiz_dist(global_position, next_p) < _horiz_dist(global_position, dot_p):
				_path_dot_consumed_idx += 1
			else:
				break
		else:
			break

	var mm := _path_dots.multimesh
	var remaining := total - _path_dot_consumed_idx
	if remaining <= 0:
		_path_dots.visible = false
		mm.visible_instance_count = 0
		return

	for i in range(remaining):
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, _path_dot_positions[_path_dot_consumed_idx + i]))
	mm.visible_instance_count = remaining
	_path_dots.visible = true

func _is_in_prep_lab() -> bool:
	var root_node := get_tree().get_first_node_in_group("portal_travel") if get_tree() != null else null
	return root_node != null and bool(root_node.get("in_prep_lab"))

func _handle_kill_plane() -> void:
	if slime_stats == null or slime_stats.is_dead:
		return
	if _is_in_prep_lab():
		fell_to_kill_plane.emit(0.0)
		global_position = Vector3(0.0, 0.35, 4.2)
		position_reset.emit()
		_reset_water_contact()
		velocity = Vector3.ZERO
		_external_knockback = Vector3.ZERO
		state = MoveState.IDLE
		_ungrounded_time = 0.0
		_clear_path_dots()
		_air_peak_y = global_position.y
		return
	var impact := InteractionResolver.apply_damage_points(self, GameConfig.KILL_PLANE_MASS_PENALTY, {"direct": true, "source": "坠入深渊"})
	fell_to_kill_plane.emit(float(impact.get(InteractionResolver.DAMAGE_STRENGTH, 0.0)))
	if not slime_stats.is_dead:
		global_position = _last_safe_pos + Vector3(0, 0.25, 0)
		position_reset.emit()
		_reset_water_contact()
		velocity = Vector3.ZERO
		_external_knockback = Vector3.ZERO
		state = MoveState.IDLE
		_ungrounded_time = 0.0
		_clear_path_dots()
		_air_peak_y = global_position.y

func _on_mass_changed(_new_m: float, _old_m: float) -> void:
	_apply_size_from_mass()
	_update_water_density()

func _apply_size_from_mass() -> void:
	if _col_shape == null or slime_stats == null:
		return
	var sc := slime_stats.get_size_scale()
	var r := GameConfig.SLIME_BASE_RADIUS * sc
	var sphere := _col_shape.shape as SphereShape3D
	if sphere != null:
		sphere.radius = r
	_col_shape.position.y = r
	if _visual_root != null:
		_visual_root.scale = Vector3.ONE * sc

func get_movement_facing_yaw() -> float:
	if state == MoveState.CHARGING:
		return atan2(_aim_dir.x, _aim_dir.z)
	if Vector2(velocity.x, velocity.z).length_squared() > 0.15 * 0.15:
		return atan2(velocity.x, velocity.z)
	return _visual_root.rotation.y if _visual_root != null else 0.0

func _update_movement_facing() -> void:
	if _visual_root != null and not _casting_wand:
		_visual_root.rotation.y = get_movement_facing_yaw()

func _update_jelly_animation(delta: float) -> void:
	if _visual_root == null:
		return
	var base_sc := slime_stats.get_size_scale() if slime_stats != null else 1.0
	var target_ground_y: float = 0.0
	if is_on_floor() and state != MoveState.AIRBORNE:
		target_ground_y = _get_visual_ground_y_offset_at(global_position.x, global_position.z)
	_visual_ground_y_offset = lerpf(_visual_ground_y_offset, target_ground_y, minf(1.0, delta * 18.0))
	_visual_root.position = Vector3(0.0, _visual_ground_y_offset, 0.0)
	_visual_root.scale = Vector3.ONE * base_sc

func _compute_anim_mode() -> int:
	if state == MoveState.CHARGING:
		return SlimeAnimator.AnimMode.CHARGING
	if state == MoveState.AIRBORNE:
		return SlimeAnimator.AnimMode.AIRBORNE
	if _surface_float:
		return SlimeAnimator.AnimMode.SURFACE_FLOAT
	var horiz_speed := Vector2(velocity.x, velocity.z).length()
	if state == MoveState.MOVING or horiz_speed >= 0.08:
		return SlimeAnimator.AnimMode.MOVING
	return SlimeAnimator.AnimMode.IDLE


func get_network_anim_state() -> int:
	var mode := _compute_anim_mode()
	var charge_q := clampf(_charge_time / GameConfig.JUMP_CHARGE_MAX, 0.0, 1.0) if mode == SlimeAnimator.AnimMode.CHARGING else 0.0
	return (mode & 0x7) | (roundi(charge_q * 100.0) << 3)


func _step_posterized_animation(delta: float) -> void:
	if _body_mesh == null:
		return
	if _animator.body_mesh != _body_mesh:
		_animator.bind(_body_mesh, _shadow_caster, _eye_l, _eye_r)
	_animator.posterize_fps = anim_posterize_fps
	_animator.idle_breath_speed = idle_breath_speed
	_animator.idle_breath_amp = idle_breath_amp
	_animator.jelly_squash = _jelly_squash
	_animator.walk_phase = _walk_bob
	if _anim_force_snap:
		_animator.force_snap = true
		_anim_force_snap = false

	var mode := _compute_anim_mode()
	var horiz_speed := Vector2(velocity.x, velocity.z).length()
	var charge_q := clampf(_charge_time / GameConfig.JUMP_CHARGE_MAX, 0.0, 1.0) if mode == SlimeAnimator.AnimMode.CHARGING else 0.0
	_animator.set_motion_state(mode, horiz_speed, velocity.y, charge_q)

	var attack_finished := _animator.step(delta, false)
	_anim_clock = _animator.anim_clock
	_last_anim_step = _animator.last_anim_step
	_jelly_squash = _animator.jelly_squash
	_attack_anim_active = _animator.attack_active
	_attack_anim_time = _animator.attack_time
	if attack_finished and _casting_wand:
		_casting_wand = false
		_update_movement_facing()

func _apply_posterized_pose(q_time: float) -> void:
	if _body_mesh == null:
		return
	if _animator.body_mesh != _body_mesh:
		_animator.bind(_body_mesh, _shadow_caster, _eye_l, _eye_r)
	_animator.posterize_fps = anim_posterize_fps
	_animator.idle_breath_speed = idle_breath_speed
	_animator.idle_breath_amp = idle_breath_amp
	_animator.jelly_squash = _jelly_squash
	_animator.walk_phase = _walk_bob
	var mode := _compute_anim_mode()
	var horiz_speed := Vector2(velocity.x, velocity.z).length()
	var charge_q := clampf(_charge_time / GameConfig.JUMP_CHARGE_MAX, 0.0, 1.0) if mode == SlimeAnimator.AnimMode.CHARGING else 0.0
	_animator.set_motion_state(mode, horiz_speed, velocity.y, charge_q)
	_animator._apply_posterized_pose(q_time)

static func apply_attack_pose(body: Node3D, shadow: Node3D, left_eye: Node3D, right_eye: Node3D, elapsed: float) -> void:
	SlimeAnimator.apply_attack_pose(body, shadow, left_eye, right_eye, elapsed)

static func apply_walk_pose(body: Node3D, shadow: Node3D, left_eye: Node3D, right_eye: Node3D, phase: float, squash: float = 0.0) -> void:
	SlimeAnimator.apply_walk_pose(body, shadow, left_eye, right_eye, phase, squash)

static func apply_slime_pose(body: Node3D, shadow: Node3D, left_eye: Node3D, right_eye: Node3D, body_scale: Vector3, body_rot: Vector3, local_offset: Vector3, eye_squint_y: float) -> void:
	SlimeAnimator.apply_slime_pose(body, shadow, left_eye, right_eye, body_scale, body_rot, local_offset, eye_squint_y)

func play_attack_anim(target_world_pos: Vector3 = Vector3.ZERO) -> void:
	if not _casting_wand and target_world_pos != Vector3.ZERO:
		var dir := target_world_pos - global_position
		dir.y = 0.0
		if dir.length() > 0.01:
			dir = dir.normalized()
			if _visual_root != null:
				_visual_root.rotation.y = atan2(dir.x, dir.z)
	# Avoid double-restarting on the exact same strike frame if both interaction_controller and game_root invoke it
	if _animator.attack_active and _animator.attack_time < 0.02:
		return
	if _animator.body_mesh != _body_mesh and _body_mesh != null:
		_animator.bind(_body_mesh, _shadow_caster, _eye_l, _eye_r)
	_animator.posterize_fps = anim_posterize_fps
	_animator.trigger_attack()
	_attack_anim_active = _animator.attack_active
	_attack_anim_time = _animator.attack_time
	_jelly_squash = _animator.jelly_squash
	_last_anim_step = _animator.last_anim_step
	_anim_force_snap = false
	attack_anim_played.emit(target_world_pos)

func animate_melee_sweep(direction: Vector3) -> void:
	if _held_item != null:
		_held_item.begin_sweep()
	play_attack_anim(global_position + direction)

func play_attack_lunge(target_world_pos: Vector3) -> void:
	play_attack_anim(target_world_pos)

func _update_charge_arrow_visual() -> void:
	if _charge_arrow == null or _charge_shaft == null or _charge_head == null:
		return
	var q := clampf(
		(_charge_time - GameConfig.JUMP_CHARGE_MIN) / maxf(GameConfig.JUMP_CHARGE_MAX - GameConfig.JUMP_CHARGE_MIN, 0.01),
		0.0,
		1.0
	)
	var arrow_len := lerpf(0.6, 2.8, q)
	_charge_arrow.position.y = _visual_ground_y_offset
	_charge_arrow.rotation.y = atan2(_aim_dir.x, _aim_dir.z)
	var shake_x := 0.0
	var shake_z := 0.0
	if q >= 0.999:
		shake_x = sin(_charge_elapsed * 52.0) * 0.034
		shake_z = cos(_charge_elapsed * 39.0) * 0.024
	_charge_shaft.scale = Vector3(1.0, 1.0, arrow_len)
	_charge_shaft.position = Vector3(shake_x, 0.14, arrow_len * 0.5 + 0.3 + shake_z)
	_charge_head.position = Vector3(shake_x, 0.14, arrow_len + 0.42 + shake_z)
	if _charge_core_mat != null:
		_charge_core_mat.set_shader_parameter("pulse_alpha", lerpf(0.92, 1.0, q))
	if _charge_glow_mat != null:
		var glow_pulse := lerpf(0.72, 1.25, q) + sin(_charge_elapsed * 9.0) * 0.10 * q
		_charge_glow_mat.set_shader_parameter("pulse_alpha", glow_pulse)

func _build_slime_visuals() -> void:
	_col_shape = CollisionShape3D.new()
	_col_shape.name = "CollisionShape3D"
	var sph := SphereShape3D.new()
	sph.radius = GameConfig.SLIME_BASE_RADIUS
	_col_shape.shape = sph
	_col_shape.position = Vector3(0, GameConfig.SLIME_BASE_RADIUS, 0)
	add_child(_col_shape)

	_visual_root = Node3D.new()
	_visual_root.name = "VisualRoot"
	add_child(_visual_root)

	_body_mesh = MeshInstance3D.new()
	_body_mesh.name = "BodyMesh"
	_visual_root.add_child(_body_mesh)

	_shadow_caster = MeshInstance3D.new()
	_shadow_caster.name = "ShadowCaster"
	_shadow_caster.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	_visual_root.add_child(_shadow_caster)

	var eye_mat := StandardMaterial3D.new()
	eye_mat.albedo_color = Color(0.06, 0.10, 0.12, 1.0)
	eye_mat.roughness = 0.25
	for side_cfg in [["EyeL", -0.145], ["EyeR", 0.145]]:
		var eye := MeshInstance3D.new()
		eye.name = String(side_cfg[0])
		var em := SphereMesh.new()
		em.radius = 0.058
		em.height = 0.116
		eye.mesh = em
		eye.position = Vector3(float(side_cfg[1]), 0.35, 0.392)
		eye.material_override = eye_mat
		_visual_root.add_child(eye)

	_apply_bun_shape_and_toon_visuals()

	_move_marker = MeshInstance3D.new()
	_move_marker.name = "MoveMarker"
	_move_marker.visible = false
	_move_marker.top_level = true
	_move_marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_move_marker)

func _apply_bun_shape_and_toon_visuals() -> void:
	if _visual_root == null:
		return
	var bun_mesh := build_slime_bun_mesh(GameConfig.SLIME_BASE_RADIUS)
	if _body_mesh != null:
		_body_mesh.mesh = bun_mesh
		_body_mesh.position = Vector3.ZERO
		if _body_mesh.material_override is ShaderMaterial and ((_body_mesh.material_override as ShaderMaterial).shader != null) and (_body_mesh.material_override as ShaderMaterial).shader.resource_path.ends_with("slime_toon.gdshader"):
			_body_material = (_body_mesh.material_override as ShaderMaterial).duplicate() as ShaderMaterial
		else:
			_body_material = _create_slime_toon_material()
		_body_mesh.material_override = _body_material
		apply_slime_color_to_material(_body_material, slime_color)

	if _shadow_caster != null:
		_shadow_caster.mesh = build_slime_bun_mesh(GameConfig.SLIME_BASE_RADIUS * 0.95, 20, 6, 10)
		_shadow_caster.position = Vector3.ZERO
		_shadow_caster.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY

	# Keep eyes snugly nestled on the front face of the plump bun silhouette
	_eye_l = _visual_root.get_node_or_null("EyeL") as MeshInstance3D
	if _eye_l != null:
		_eye_l.position = EYE_L_BASE_POS
	_eye_r = _visual_root.get_node_or_null("EyeR") as MeshInstance3D
	if _eye_r != null:
		_eye_r.position = EYE_R_BASE_POS

func get_slime_color() -> Color:
	return slime_color

func set_slime_color(color: Color, save_to_settings: bool = true) -> void:
	slime_color = Color(clampf(color.r, 0.0, 1.0), clampf(color.g, 0.0, 1.0), clampf(color.b, 0.0, 1.0), 1.0)
	if _body_material != null:
		apply_slime_color_to_material(_body_material, slime_color)
	if save_to_settings:
		_save_slime_color_to_settings(slime_color)

func set_slime_base_color(col: Color) -> void:
	if _body_material != null:
		apply_slime_color_to_material(_body_material, col)

static func apply_slime_color_to_material(mat: ShaderMaterial, color: Color) -> void:
	if mat == null:
		return
	var base := Color(clampf(color.r, 0.0, 1.0), clampf(color.g, 0.0, 1.0), clampf(color.b, 0.0, 1.0), 1.0)
	var top_tint := Color.from_hsv(
		base.h,
		clampf(base.s * 0.78, 0.0, 1.0),
		clampf(base.v + 0.14, 0.18, 1.0),
		1.0
	)
	var bottom_tint := Color.from_hsv(
		fposmod(base.h + 0.025, 1.0),
		clampf(base.s * 1.12, 0.0, 1.0),
		clampf(base.v * 0.78, 0.05, 1.0),
		1.0
	)
	var shadow_tint := Color.from_hsv(
		fposmod(base.h + 0.045, 1.0),
		clampf(base.s * 1.08 + 0.06, 0.0, 0.92),
		clampf(base.v * 0.58, 0.06, 0.85),
		1.0
	)
	var ground_bounce := Color.from_hsv(
		fposmod(base.h - 0.03, 1.0),
		clampf(base.s * 0.95, 0.0, 1.0),
		clampf(base.v * 0.92 + 0.05, 0.14, 1.0),
		1.0
	)
	var rim := Color.from_hsv(
		base.h,
		clampf(base.s * 0.35, 0.0, 0.45),
		clampf(maxf(base.v + 0.25, 0.72), 0.72, 1.0),
		1.0
	)
	var sky := Color(0.86, 0.94, 1.0, 1.0).lerp(rim, 0.35)
	mat.set_shader_parameter("base_color", base)
	mat.set_shader_parameter("top_gradient_tint", top_tint)
	mat.set_shader_parameter("bottom_gradient_tint", bottom_tint)
	mat.set_shader_parameter("shadow_tint", shadow_tint)
	mat.set_shader_parameter("ground_bounce_color", ground_bounce)
	mat.set_shader_parameter("rim_color", rim)
	mat.set_shader_parameter("sky_tint", sky)

static func _load_slime_color_from_settings() -> Color:
	var cfg := ConfigFile.new()
	if cfg.load(APPEARANCE_SETTINGS_PATH) != OK:
		return DEFAULT_SLIME_COLOR
	var raw := str(cfg.get_value("appearance", "slime_color", "")).strip_edges()
	if not raw.is_empty() and Color.html_is_valid(raw):
		return Color.html(raw)
	return DEFAULT_SLIME_COLOR

static func _save_slime_color_to_settings(color: Color) -> void:
	var cfg := ConfigFile.new()
	cfg.load(APPEARANCE_SETTINGS_PATH)
	cfg.set_value("appearance", "slime_color", "#" + color.to_html(false))
	cfg.save(APPEARANCE_SETTINGS_PATH)

static func _create_slime_toon_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/slime_toon.gdshader") as Shader
	mat.set_shader_parameter("shadow_hue_shift", 0.58)
	mat.set_shader_parameter("terminator", 0.08)
	mat.set_shader_parameter("softness", 0.032)
	mat.set_shader_parameter("ground_bounce_color", Color(0.56, 0.86, 0.34, 1.0))
	mat.set_shader_parameter("ground_bounce_strength", 0.36)
	mat.set_shader_parameter("sky_tint", Color(0.76, 0.96, 1.0, 1.0))
	mat.set_shader_parameter("rim_color", Color(0.84, 1.0, 0.90, 1.0))
	mat.set_shader_parameter("rim_strength", 0.42)
	mat.set_shader_parameter("spec_strength", 0.72)
	mat.set_shader_parameter("hit_flash", 0.0)
	mat.set_shader_parameter("frost_amount", 0.0)
	return mat

# Procedural gravity-settled steamed-bun / dome ArrayMesh ("馒头形"):
# - Flattened, softly-rounded resting bottom sitting flush on y = 0.0
# - Plump wider lower-middle belly pulled gently outward by gravity
# - Smoothly curved, slightly narrower rounded dome top
# - Clean smooth outward normals & UV.y running 0.0 (bottom) -> 1.0 (crown)
static func build_slime_bun_mesh(base_radius: float = GameConfig.SLIME_BASE_RADIUS, radial_segs: int = 28, bot_rings: int = 8, top_rings: int = 12) -> ArrayMesh:
	var r_max: float = base_radius * 1.14
	var total_h: float = base_radius * BUN_HEIGHT_PER_RADIUS
	var h_bot: float = total_h * 0.28
	var h_top: float = total_h - h_bot
	var bot_exp: float = 2.0 / 3.4

	# Build 2D revolved profile points (r, y) from bottom center (0, 0) to top apex (0, total_h)
	var prof_r: PackedFloat32Array = PackedFloat32Array()
	var prof_y: PackedFloat32Array = PackedFloat32Array()

	for i in range(bot_rings):
		var t: float = float(i) / float(bot_rings)
		var phi: float = lerpf(-PI * 0.5, 0.0, t)
		var c: float = maxf(cos(phi), 0.0)
		var s: float = maxf(-sin(phi), 0.0)
		prof_r.append(r_max * pow(c, bot_exp) if i > 0 else 0.0)
		prof_y.append(h_bot * (1.0 - pow(s, bot_exp)) if i > 0 else 0.0)

	for i in range(top_rings + 1):
		var t: float = float(i) / float(top_rings)
		var phi: float = lerpf(0.0, PI * 0.5, t)
		var c: float = maxf(cos(phi), 0.0)
		var s: float = sin(phi)
		var r_val: float = r_max * c * (1.0 - 0.14 * s * s) if i < top_rings else 0.0
		var y_val: float = h_bot + h_top * s if i < top_rings else total_h
		prof_r.append(r_val)
		prof_y.append(y_val)

	var ring_count: int = prof_r.size()
	var prof_nr: PackedFloat32Array = PackedFloat32Array()
	var prof_ny: PackedFloat32Array = PackedFloat32Array()
	prof_nr.resize(ring_count)
	prof_ny.resize(ring_count)

	for i in range(ring_count):
		if i == 0:
			prof_nr[i] = 0.0
			prof_ny[i] = -1.0
		elif i == ring_count - 1:
			prof_nr[i] = 0.0
			prof_ny[i] = 1.0
		else:
			var dr: float = prof_r[i + 1] - prof_r[i - 1]
			var dy: float = prof_y[i + 1] - prof_y[i - 1]
			var n2 := Vector2(dy, -dr).normalized()
			prof_nr[i] = n2.x
			prof_ny[i] = n2.y

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	var stride: int = radial_segs + 1
	for i in range(ring_count):
		var r_val: float = prof_r[i]
		var y_val: float = prof_y[i]
		var nr: float = prof_nr[i]
		var ny: float = prof_ny[i]
		var v_coord: float = clampf(y_val / maxf(total_h, 0.0001), 0.0, 1.0)
		for s in range(stride):
			var u_coord: float = float(s) / float(radial_segs)
			var ang: float = u_coord * TAU
			var ca: float = cos(ang)
			var sa: float = sin(ang)
			verts.append(Vector3(r_val * ca, y_val, r_val * sa))
			norms.append(Vector3(nr * ca, ny, nr * sa).normalized())
			uvs.append(Vector2(u_coord, v_coord))

	for i in range(ring_count - 1):
		var row0: int = i * stride
		var row1: int = (i + 1) * stride
		for s in range(radial_segs):
			var i00: int = row0 + s
			var i01: int = row0 + s + 1
			var i10: int = row1 + s
			var i11: int = row1 + s + 1
			if i > 0:
				indices.append(i00)
				indices.append(i01)
				indices.append(i11)
			if i < ring_count - 2:
				indices.append(i00)
				indices.append(i11)
				indices.append(i10)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _build_charge_arrow() -> void:
	_charge_arrow = Node3D.new()
	_charge_arrow.name = "ChargeArrow"
	_charge_arrow.visible = false
	_charge_shaft = MeshInstance3D.new()
	_charge_shaft.name = "Shaft"
	var bm := BoxMesh.new()
	bm.size = Vector3(0.18, 0.06, 1.0)
	_charge_shaft.mesh = bm
	_charge_shaft.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_charge_arrow.add_child(_charge_shaft)
	_charge_head = MeshInstance3D.new()
	_charge_head.name = "Head"
	var pm := PrismMesh.new()
	pm.size = Vector3(0.42, 0.42, 0.08)
	_charge_head.mesh = pm
	_charge_head.rotation_degrees = Vector3(90, 0, 0)
	_charge_head.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_charge_arrow.add_child(_charge_head)
	add_child(_charge_arrow)

func _build_nav_agent() -> void:
	nav_agent = NavigationAgent3D.new()
	nav_agent.name = "NavigationAgent3D"
	nav_agent.path_desired_distance = 0.3
	nav_agent.target_desired_distance = 0.3
	nav_agent.path_max_distance = 1.5
	add_child(nav_agent)

func _horiz_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
