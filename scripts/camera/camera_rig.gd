@tool
class_name CameraRig
extends Node3D

const OVERSCAN_PX: int = 2
const CLUSTER_TILE_PX: int = 32
const OCCLUDER_FADE_ALPHA: float = 0.28
const OCCLUDER_FADE_DURATION: float = 0.28
const FOLLOW_DISTANCE := 28.0
const VIEW_FAR := 120.0
const WALK_SURFACE_MASK := 1 << 11 # Visible panels that project movement clicks onto a floor.
const MASONRY_HEADROOM := 19.0
const ShakeFXScript := preload("res://scripts/visual/shake_fx.gd")

var camera: Camera3D
var target: Node3D
var persistent_base: PersistentBase
var cargo_tracker: CargoTracker

var yaw_angle: float = deg_to_rad(35.0)
var _yaw_velocity: float = 0.0
var pitch_deg: float = GameConfig.CAMERA_PITCH_DEG
var base_ortho_size: float = GameConfig.CAMERA_ORTHO_SIZE
var rotate_speed_mult: float = 1.0
var pixel_snap_enabled: bool = true
var current_overscan_px: Vector2 = compute_overscan_px(true)
var subpixel_offset: Vector2 = Vector2.ZERO
var display_material: ShaderMaterial
var _bound_viewport: SubViewport
var _outline_viewport: SubViewport
var _outline_camera: Camera3D
var _occluded_meshes: Dictionary = {}
var _sun_light: DirectionalLight3D
var _sun_shadow_distance := 0.0
var _shake_fx: RefCounted = null
var _current_shake_offset: Vector2 = Vector2.ZERO

func _ensure_shake_fx() -> RefCounted:
	if _shake_fx == null:
		_shake_fx = ShakeFXScript.new()
	return _shake_fx

func add_camera_shake(intensity: float, duration: float, frequency: float = 20.0, decay_power: float = 1.8) -> void:
	_ensure_shake_fx().call("add_impulse", intensity, duration, frequency, decay_power, Vector2.ZERO)

# Local impacts are measured at the player, independently of camera zoom and follow lag.
func shake_at(source: Vector3, amplitude: float, duration: float, frequency := 22.0, decay := 1.8, reach := 24.0) -> void:
	if not is_instance_valid(target):
		return
	var distance := target.global_position.distance_to(source)
	var weight := 1.0 - smoothstep(1.0, reach, distance)
	if weight > 0.001:
		add_camera_shake(amplitude * weight * weight, duration * lerpf(0.3, 1.0, weight), frequency, decay)

func shake_impact_at(source: Vector3, strength: float) -> void:
	var power := clampf(strength, 0.0, 2.0)
	shake_at(source, 0.52 * power, 0.19 + power * 0.29, lerpf(24, 16, power * 0.5), 1.65, 16.0 + 8.0 * power)

func set_continuous_camera_shake(channel: String, intensity: float, frequency: float = 22.0) -> void:
	_ensure_shake_fx().call("set_continuous", channel, intensity, frequency)

func set_continuous_shake_at(channel: String, source: Vector3, intensity: float, frequency: float = 22.0, reach: float = 34.0) -> void:
	if intensity <= 0.0001 or not is_instance_valid(target):
		set_continuous_camera_shake(channel, 0.0, frequency)
		return
	var distance := target.global_position.distance_to(source)
	var weight := 1.0 - smoothstep(2.0, maxf(reach, 4.0), distance)
	if weight > 0.001:
		set_continuous_camera_shake(channel, intensity * weight * weight, frequency)
	else:
		set_continuous_camera_shake(channel, 0.0, frequency)

func clear_camera_shakes() -> void:
	if _shake_fx != null:
		_shake_fx.call("clear_all")
	_current_shake_offset = Vector2.ZERO
	_apply_camera_transform()

func set_pitch_deg(p_deg: float) -> void:
	pitch_deg = clampf(p_deg, 20.0, 70.0)
	_apply_camera_transform()

func set_base_ortho_size(p_size: float) -> void:
	base_ortho_size = maxf(p_size, 1.0)
	_sync_viewport_and_ortho_size()
	_apply_camera_transform()

static func compute_overscan_px(with_overscan: bool = true) -> Vector2:
	# Godot 4 Forward+ divides the viewport into 32x32 light-cluster tiles.
	# With an orthographic camera, a non-multiple-of-32 SubViewport produces
	# misaligned partial edge tiles where OmniLight3D lights abruptly clip
	# and flicker in rectangular blocks near the viewport edges.
	# Padding 480x270 -> 512x288 (overscan 16x9) keeps exact 16:9 square
	# texels while aligning both dimensions cleanly to 32px cluster tiles.
	if not with_overscan:
		return Vector2.ZERO
	var min_pad := OVERSCAN_PX * 2
	var target_w := int(ceili(float(GameConfig.RENDER_WIDTH + min_pad) / float(CLUSTER_TILE_PX))) * CLUSTER_TILE_PX
	var target_h := int(ceili(float(GameConfig.RENDER_HEIGHT + min_pad) / float(CLUSTER_TILE_PX))) * CLUSTER_TILE_PX
	return Vector2(
		float(target_w - GameConfig.RENDER_WIDTH) * 0.5,
		float(target_h - GameConfig.RENDER_HEIGHT) * 0.5
	)

func set_pixel_snap_enabled(enabled: bool) -> void:
	pixel_snap_enabled = enabled
	current_overscan_px = compute_overscan_px(not Engine.is_editor_hint())
	_sync_viewport_and_ortho_size()
	_apply_camera_transform()

func bind_display(p_viewport: SubViewport, p_display_mat: ShaderMaterial) -> void:
	_bound_viewport = p_viewport
	display_material = p_display_mat
	current_overscan_px = compute_overscan_px(not Engine.is_editor_hint())
	_sync_viewport_and_ortho_size()
	_apply_camera_transform()

func bind_sun_light(light: DirectionalLight3D) -> void:
	_sun_light = light
	if _sun_light != null:
		_sun_shadow_distance = _sun_light.directional_shadow_max_distance
	_apply_camera_transform()

func bind_outline_mask(p_viewport: SubViewport, p_camera: Camera3D) -> void:
	_outline_viewport = p_viewport
	_outline_camera = p_camera
	sync_outline_mask_camera()

func sync_outline_mask_camera() -> void:
	if camera == null or _outline_viewport == null or _outline_camera == null:
		return
	if not is_instance_valid(_outline_viewport) or not is_instance_valid(_outline_camera):
		return
	var target_size := _bound_viewport.size if (_bound_viewport != null and is_instance_valid(_bound_viewport)) else get_effective_viewport_size()
	if _outline_viewport.size != target_size:
		_outline_viewport.size = target_size
	_outline_camera.projection = camera.projection
	_outline_camera.keep_aspect = camera.keep_aspect
	_outline_camera.size = camera.size
	_outline_camera.near = camera.near
	_outline_camera.far = camera.far
	_outline_camera.h_offset = camera.h_offset
	_outline_camera.v_offset = camera.v_offset
	_outline_camera.global_transform = camera.global_transform

func get_effective_viewport_size() -> Vector2i:
	return Vector2i(
		GameConfig.RENDER_WIDTH + int(roundf(current_overscan_px.x)) * 2,
		GameConfig.RENDER_HEIGHT + int(roundf(current_overscan_px.y)) * 2
	)

func get_texel_world_size() -> float:
	return base_ortho_size / float(GameConfig.RENDER_HEIGHT)

func get_effective_ortho_size() -> float:
	return base_ortho_size * float(GameConfig.RENDER_HEIGHT + int(roundf(current_overscan_px.y)) * 2) / float(GameConfig.RENDER_HEIGHT)

static func compute_snapped_camera_state(unsnapped_pos: Vector3, cam_basis: Basis, texel_size: float) -> Dictionary:
	if texel_size <= 0.000001:
		return {"snapped_pos": unsnapped_pos, "subpixel_offset": Vector2.ZERO}
	var right := cam_basis.x.normalized()
	var up := cam_basis.y.normalized()
	var back := cam_basis.z.normalized()
	var proj_x := unsnapped_pos.dot(right)
	var proj_y := unsnapped_pos.dot(up)
	var proj_z := unsnapped_pos.dot(back)
	var snapped_x := roundf(proj_x / texel_size) * texel_size
	var snapped_y := roundf(proj_y / texel_size) * texel_size
	var snapped_pos := right * snapped_x + up * snapped_y + back * proj_z
	var rx := (proj_x - snapped_x) / texel_size
	var ry := (proj_y - snapped_y) / texel_size
	return {
		"snapped_pos": snapped_pos,
		"subpixel_offset": Vector2(rx, ry),
	}

func _sync_viewport_and_ortho_size() -> void:
	var vp := _bound_viewport
	if vp == null and get_parent() is SubViewport:
		vp = get_parent() as SubViewport
	if vp != null and not Engine.is_editor_hint():
		var target_size := get_effective_viewport_size()
		if vp.size != target_size:
			vp.size = target_size
	if camera != null:
		camera.size = get_effective_ortho_size()
	if display_material != null:
		display_material.set_shader_parameter("visible_size", Vector2(float(GameConfig.RENDER_WIDTH), float(GameConfig.RENDER_HEIGHT)))
		display_material.set_shader_parameter("overscan_px", current_overscan_px)
		display_material.set_shader_parameter("subpixel_offset", subpixel_offset)
	sync_outline_mask_camera()

func _ready() -> void:
	camera = get_node_or_null("OrthoCamera") as Camera3D
	if camera == null:
		camera = Camera3D.new()
		camera.name = "OrthoCamera"
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.size = GameConfig.CAMERA_ORTHO_SIZE
		camera.near = 0.5
		camera.far = VIEW_FAR
		camera.current = true
		add_child(camera)
	base_ortho_size = camera.size if camera.size > 0.0 else GameConfig.CAMERA_ORTHO_SIZE
	camera.current = true
	current_overscan_px = compute_overscan_px(not Engine.is_editor_hint())
	_sync_viewport_and_ortho_size()
	_apply_camera_transform()

func setup(p_target: Node3D, p_base: PersistentBase, p_tracker: CargoTracker) -> void:
	add_to_group("impact_camera")
	target = p_target
	persistent_base = p_base
	cargo_tracker = p_tracker
	if target != null:
		global_position = target.global_position

var developer_console_open := false

func _is_text_input_focused() -> bool:
	var vp := get_viewport()
	if vp == null:
		return false
	var focus := vp.gui_get_focus_owner()
	return focus is LineEdit or focus is TextEdit

func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	var rot_input := 0.0
	if not developer_console_open and not _is_text_input_focused():
		if Input.is_key_pressed(KEY_Q):
			rot_input -= 1.0
		if Input.is_key_pressed(KEY_E):
			rot_input += 1.0
	_step_yaw_rotation(rot_input, delta)

	if target != null and is_instance_valid(target):
		global_position = global_position.lerp(target.global_position, clampf(GameConfig.CAMERA_FOLLOW_SMOOTH * delta, 0.0, 1.0))

	if _shake_fx != null and bool(_shake_fx.call("is_active")):
		_current_shake_offset = _shake_fx.call("update", delta)
	else:
		_current_shake_offset = Vector2.ZERO

	_apply_camera_transform()
	_update_roof_and_occluders(delta)

func _step_yaw_rotation(rot_input: float, delta: float) -> void:
	var target_vel := rot_input * GameConfig.CAMERA_ROTATE_SPEED * rotate_speed_mult
	var smooth_rate := 12.0 if absf(rot_input) > 0.01 else 9.0
	_yaw_velocity = lerpf(_yaw_velocity, target_vel, 1.0 - exp(-smooth_rate * maxf(delta, 0.0)))
	if absf(rot_input) <= 0.01 and absf(_yaw_velocity) < 0.002:
		_yaw_velocity = 0.0
	if absf(_yaw_velocity) > 0.0:
		yaw_angle += _yaw_velocity * maxf(delta, 0.0)

func _apply_camera_transform() -> void:
	if camera == null:
		return
	var pitch := deg_to_rad(pitch_deg)
	var horiz := cos(pitch) * FOLLOW_DISTANCE
	var vert := sin(pitch) * FOLLOW_DISTANCE
	var offset := Vector3(sin(yaw_angle) * horiz, vert, cos(yaw_angle) * horiz)
	var focus := global_position + Vector3(0.0, 0.4, 0.0)
	camera.position = offset
	camera.look_at(focus, Vector3.UP)

	# An orthographic camera can move along its view axis without changing
	# framing. Place the near plane above tall masonry even at the bottom of
	# the frame, where a low viewing angle otherwise cuts through the roof.
	var back := camera.global_basis.z
	var view_up := camera.global_basis.y
	var half_frame := get_effective_ortho_size() * 0.5
	var near_distance := (MASONRY_HEADROOM + half_frame * view_up.y) / back.y + camera.near
	var extra_depth := maxf(near_distance - camera.global_position.distance_to(focus), 0.0)
	var unsnapped_world := camera.global_position + back * extra_depth
	camera.far = VIEW_FAR + extra_depth
	if is_instance_valid(_sun_light):
		_sun_light.directional_shadow_max_distance = _sun_shadow_distance + extra_depth

	if _current_shake_offset.length_squared() > 0.0:
		var cam_basis := camera.global_transform.basis
		unsnapped_world += cam_basis.x * _current_shake_offset.x + cam_basis.y * _current_shake_offset.y

	if pixel_snap_enabled and not Engine.is_editor_hint():
		var state := compute_snapped_camera_state(unsnapped_world, camera.global_transform.basis, get_texel_world_size())
		camera.global_position = state["snapped_pos"]
		subpixel_offset = state["subpixel_offset"]
	else:
		camera.global_position = unsnapped_world
		subpixel_offset = Vector2.ZERO

	if display_material != null:
		display_material.set_shader_parameter("subpixel_offset", subpixel_offset)
	sync_outline_mask_camera()

func _update_roof_and_occluders(delta: float = 0.016) -> void:
	if target == null or not is_instance_valid(target):
		return

	if persistent_base != null and cargo_tracker != null:
		persistent_base.set_roof_transparent(cargo_tracker.is_player_inside_ship(target))

	var space := get_world_3d().direct_space_state
	if space == null:
		return

	var cam_pos := camera.global_position - camera.global_basis.z * camera.near
	var player_pos := target.global_position + Vector3(0, 0.45, 0)
	var hit_meshes: Dictionary = {}
	# A clear sight line through a doorway can still leave the interior covered.
	var overhead := space.intersect_ray(PhysicsRayQueryParameters3D.create(
		player_pos, player_pos + Vector3.UP * 4.0, WALK_SURFACE_MASK))
	if not overhead.is_empty() and overhead.collider.has_meta("cutaway_roof"):
		hit_meshes[overhead.collider.get_meta("occluder_mesh")] = true

	var exclude: Array[RID] = []
	for _step in range(8):
		var query := PhysicsRayQueryParameters3D.create(cam_pos, player_pos, (1 << 5), exclude)
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			break
		var collider = hit["collider"]
		exclude.append(hit["rid"])
		if collider is Node and collider.has_meta("occluder_mesh"):
			var mi = collider.get_meta("occluder_mesh")
			if mi is MeshInstance3D:
				hit_meshes[mi] = true

	for mi in hit_meshes.keys():
		if not _occluded_meshes.has(mi):
			_set_mesh_occluded(mi, true)
			_occluded_meshes[mi] = true

	var to_restore: Array = []
	for mi in _occluded_meshes.keys():
		if not hit_meshes.has(mi):
			to_restore.append(mi)
	for mi in to_restore:
		if is_instance_valid(mi):
			_set_mesh_occluded(mi, false)
		_occluded_meshes.erase(mi)

func _set_mesh_occluded(mi: MeshInstance3D, occluded: bool) -> void:
	set_mesh_camera_fade(mi, occluded, mi.get_meta("occluder_alpha", OCCLUDER_FADE_ALPHA))

# Applies camera-only transparency/semi-transparency to a MeshInstance3D WITHOUT
# affecting its cast shadow in the world. A lazy SHADOWS_ONLY sibling proxy keeps
# casting the exact solid (un-faded) shadow while the camera-facing mesh fades.
static func set_mesh_camera_fade(mi: MeshInstance3D, faded: bool, alpha_val: float = 0.28) -> void:
	if mi == null or not is_instance_valid(mi):
		return
	if faded:
		if not mi.has_meta("_camera_fade_state"):
			var surface_materials: Dictionary[int, Material] = {}
			var original_override := mi.material_override
			var original_shadow := mi.cast_shadow
			if original_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				var proxy := _ensure_shadow_proxy(mi)
				if proxy != null:
					proxy.transform = mi.transform
					proxy.visible = true
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			if original_override != null:
				mi.material_override = original_override.duplicate() as Material
			elif mi.mesh != null:
				for surface in mi.mesh.get_surface_count():
					var active_material := mi.get_active_material(surface)
					if active_material == null:
						continue
					surface_materials[surface] = mi.get_surface_override_material(surface)
					mi.set_surface_override_material(surface, active_material.duplicate() as Material)
			mi.set_meta("_camera_fade_state", {
				"material": original_override,
				"surfaces": surface_materials,
				"shadow": original_shadow,
			})
		_apply_fade_to_mesh_materials(mi, true, alpha_val)
	elif mi.has_meta("_camera_fade_state"):
		var state: Dictionary = mi.get_meta("_camera_fade_state")
		mi.material_override = state["material"]
		for surface in state["surfaces"]:
			mi.set_surface_override_material(surface, state["surfaces"][surface])
		mi.cast_shadow = state["shadow"]
		mi.remove_meta("_camera_fade_state")
		if mi.has_meta("_shadow_proxy"):
			var proxy = mi.get_meta("_shadow_proxy")
			if proxy is MeshInstance3D and is_instance_valid(proxy):
				(proxy as MeshInstance3D).visible = false

static func _ensure_shadow_proxy(mi: MeshInstance3D) -> MeshInstance3D:
	if mi.has_meta("_shadow_proxy"):
		var existing = mi.get_meta("_shadow_proxy")
		if existing is MeshInstance3D and is_instance_valid(existing):
			return existing as MeshInstance3D
	var parent := mi.get_parent()
	if parent == null or mi.mesh == null:
		return null
	var proxy := MeshInstance3D.new()
	proxy.name = mi.name + "_ShadowProxy"
	proxy.mesh = mi.mesh
	proxy.transform = mi.transform
	proxy.layers = mi.layers
	proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	if mi.material_override != null:
		proxy.material_override = _make_opaque_shadow_mat(mi.material_override)
	for s in range(mi.mesh.get_surface_count()):
		var smat := mi.get_surface_override_material(s)
		if smat != null:
			proxy.set_surface_override_material(s, _make_opaque_shadow_mat(smat))
	parent.add_child(proxy)
	mi.set_meta("_shadow_proxy", proxy)
	return proxy

static func _make_opaque_shadow_mat(mat: Material) -> Material:
	var dup := mat.duplicate() as Material
	if dup is ShaderMaterial:
		(dup as ShaderMaterial).set_shader_parameter("alpha_override", 1.0)
	elif dup is StandardMaterial3D:
		var sm := dup as StandardMaterial3D
		sm.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
		sm.albedo_color.a = 1.0
	return dup

static func _apply_fade_to_mesh_materials(mi: MeshInstance3D, faded: bool, alpha_val: float) -> void:
	if mi.material_override != null:
		_apply_occluded_to_material(mi.material_override, faded, alpha_val)
	if mi.mesh != null:
		for s in range(mi.mesh.get_surface_count()):
			var smat := mi.get_surface_override_material(s)
			if smat != null:
				_apply_occluded_to_material(smat, faded, alpha_val)

static func _apply_occluded_to_material(mat: Material, occluded: bool, alpha_val: float = 0.28) -> void:
	if mat is StandardMaterial3D:
		var sm := mat as StandardMaterial3D
		if occluded:
			sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			sm.albedo_color.a = alpha_val
		else:
			sm.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
			sm.albedo_color.a = 1.0
	elif mat is ShaderMaterial:
		var shm := mat as ShaderMaterial
		shm.set_shader_parameter("alpha_override", alpha_val if occluded else 1.0)

func raycast_from_viewport_pos(vp_pos: Vector2, collision_mask: int, include_areas: bool = false) -> Dictionary:
	var space := get_world_3d().direct_space_state
	if space == null or camera == null:
		return {}
	var origin := camera.project_ray_origin(vp_pos)
	var dir := camera.project_ray_normal(vp_pos)
	var query := PhysicsRayQueryParameters3D.create(origin, origin + dir * (camera.far - camera.near), collision_mask)
	query.collide_with_areas = include_areas
	query.collide_with_bodies = true
	var exclude: Array[RID] = []
	for _attempt in range(8):
		if not exclude.is_empty():
			query.exclude = exclude
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			return hit
		var col: Variant = hit.get("collider")
		if col is CollisionObject3D and (col.is_in_group("world_air_wall") or col.name == "CircularBoundary"):
			exclude.append((col as CollisionObject3D).get_rid())
			continue
		if collision_mask & WALK_SURFACE_MASK and col.has_meta("walk_surface"):
			var panel := col.get_meta("occluder_mesh") as MeshInstance3D
			if _occluded_meshes.has(panel) or not panel.is_visible_in_tree():
				exclude.append(hit.rid)
				continue
		return hit
	return {}

func raycast_walk_target(vp_pos: Vector2, radius: float) -> Dictionary:
	var hit := raycast_from_viewport_pos(vp_pos, 1 | WALK_SURFACE_MASK)
	if not hit.is_empty() and hit.collider.has_meta("walk_surface"):
		var project: Callable = hit.collider.get_meta("walk_surface")
		hit.position = project.call(hit, radius)
	return hit

# Clicks and tooltips select the same nearest interactable along the mouse ray.
func raycast_interactable(vp_pos: Vector2) -> Dictionary:
	var hit := raycast_from_viewport_pos(vp_pos, (1 << 4) | WALK_SURFACE_MASK)
	return {} if not hit.is_empty() and hit.collider.has_meta("walk_surface") else hit

func raycast_hover_frontmost(vp_pos: Vector2) -> Dictionary:
	var picked := raycast_interactable(vp_pos)
	if not picked.is_empty():
		return picked
	# The player and hazard areas also have inspection-only tooltips.
	# Mask includes Ground(1), Walls(2), Player(3), PhysicalItems(4), Interactables/Hazards(5)
	var mask := (1 << 0) | (1 << 1) | (1 << 2) | (1 << 3) | (1 << 4)
	return raycast_from_viewport_pos(vp_pos, mask | WALK_SURFACE_MASK, true)

func raycast_horizontal_plane(vp_pos: Vector2, plane_y: float) -> Vector3:
	if camera == null:
		return Vector3.ZERO
	var origin := camera.project_ray_origin(vp_pos)
	var dir := camera.project_ray_normal(vp_pos)
	if absf(dir.y) < 0.0001:
		return global_position
	var t := (plane_y - origin.y) / dir.y
	if t < 0.0:
		return global_position
	return origin + dir * t
