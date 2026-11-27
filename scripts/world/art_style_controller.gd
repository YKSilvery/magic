@tool
class_name ArtStyleController
extends Node3D

# ==============================================================================
# Live Editor & Runtime Art Style Controller (@tool)
# - Runs directly inside the Godot 3D Editor to show a live tilemap terrain,
#   sun/shadow lighting, and camera-angle preview.
# - Exposes key art style parameters (@export) so you can tune Color Ramps,
#   tile size, breakup size, micro-noise, 1-2px lip shadow, sun angle, shadow
#   colors, and camera pitch directly in the Inspector with instant feedback.
# ==============================================================================

@export_group("Tilemap Turf")
@export var preview_in_editor: bool = true:
	set(v):
		preview_in_editor = v
		_refresh_all(true)

@export var turf_seed: int = 779340:
	set(v):
		turf_seed = v
		_refresh_all(true)

@export_range(0.4, 4.0, 0.05) var tile_size: float = 1.25:
	set(v):
		tile_size = v
		_refresh_all(true)

@export_range(0.01, 0.20, 0.005) var field_scale: float = 0.055:
	set(v):
		field_scale = v
		_refresh_all(true)

@export_range(0.05, 0.70, 0.01) var dirt_threshold: float = 0.28:
	set(v):
		dirt_threshold = v
		_refresh_all(true)

@export_group("Color Ramps")
@export var grass_color_ramp: Gradient:
	set(v):
		if grass_color_ramp != null and grass_color_ramp.changed.is_connected(_on_gradient_changed):
			grass_color_ramp.changed.disconnect(_on_gradient_changed)
		grass_color_ramp = v
		if grass_color_ramp != null and not grass_color_ramp.changed.is_connected(_on_gradient_changed):
			grass_color_ramp.changed.connect(_on_gradient_changed)
		_refresh_all(false)

@export var dirt_color_ramp: Gradient:
	set(v):
		if dirt_color_ramp != null and dirt_color_ramp.changed.is_connected(_on_gradient_changed):
			dirt_color_ramp.changed.disconnect(_on_gradient_changed)
		dirt_color_ramp = v
		if dirt_color_ramp != null and not dirt_color_ramp.changed.is_connected(_on_gradient_changed):
			dirt_color_ramp.changed.connect(_on_gradient_changed)
		_refresh_all(false)

@export_group("Breakup & Pixel Grid")
@export_range(2.0, 20.0, 0.5) var world_pixel_density: float = 8.0:
	set(v):
		world_pixel_density = v
		_refresh_all(false)

@export_range(0.05, 2.0, 0.02) var edge_noise_scale: float = 0.62:
	set(v):
		edge_noise_scale = v
		_refresh_all(true)

@export_range(0.0, 1.5, 0.02) var edge_breakup_strength: float = 0.68:
	set(v):
		edge_breakup_strength = v
		_refresh_all(true)

@export_range(0.5, 8.0, 0.1) var hf_breakup_scale: float = 3.8:
	set(v):
		hf_breakup_scale = v
		_refresh_all(true)

@export_range(0.0, 1.0, 0.02) var hf_island_strength: float = 0.48:
	set(v):
		hf_island_strength = v
		_refresh_all(true)

@export_group("Micro Noise")
@export_range(0.0, 0.20, 0.004) var micro_noise_strength: float = 0.032:
	set(v):
		micro_noise_strength = v
		_refresh_all(false)

@export_range(2.0, 20.0, 0.5) var micro_noise_scale: float = 8.0:
	set(v):
		micro_noise_scale = v
		_refresh_all(false)

@export_range(0.02, 0.80, 0.02) var micro_mask_scale: float = 0.16:
	set(v):
		micro_mask_scale = v
		_refresh_all(false)

@export_range(0.0, 0.95, 0.02) var micro_mask_threshold: float = 0.48:
	set(v):
		micro_mask_threshold = v
		_refresh_all(false)

@export_group("Grass Elevation Step")
@export_range(0.0, 0.45, 0.01) var grass_step_height: float = 0.06:
	set(v):
		grass_step_height = v
		_refresh_all(true)

@export_range(0.0, 1.5, 0.05) var grass_edge_fringe: float = 0.90:
	set(v):
		grass_edge_fringe = v
		_refresh_all(true)

@export_range(0.2, 1.0, 0.02) var side_wall_shade: float = 0.84:
	set(v):
		side_wall_shade = v
		_refresh_all(false)

@export var side_wall_tint: Color = Color(0.88, 0.90, 0.80, 1.0):
	set(v):
		side_wall_tint = v
		_refresh_all(false)

@export_range(0.0, 1.0, 0.02) var side_wall_dirt_blend: float = 0.52:
	set(v):
		side_wall_dirt_blend = v
		_refresh_all(false)

@export_range(0.0, 1.0, 0.02) var side_wall_light_wrap: float = 0.68:
	set(v):
		side_wall_light_wrap = v
		_refresh_all(false)

@export_group("Object Grass Fringe")
@export var fringe_enabled: bool = true:
	set(v):
		fringe_enabled = v
		_refresh_fringe()

@export_range(0.06, 0.35, 0.01) var fringe_height: float = 0.18:
	set(v):
		fringe_height = v
		_refresh_fringe()

@export_range(6.0, 24.0, 1.0) var fringe_density: float = 14.0:
	set(v):
		fringe_density = v
		_refresh_fringe()

@export_group("Lighting & Shadows")
@export_range(-75.0, -15.0, 1.0) var sun_pitch_deg: float = -34.0:
	set(v):
		sun_pitch_deg = v
		_refresh_lighting()

@export_range(-180.0, 180.0, 1.0) var sun_yaw_deg: float = -48.0:
	set(v):
		sun_yaw_deg = v
		_refresh_lighting()

@export var sun_color: Color = Color(1.0, 0.98, 0.92, 1.0):
	set(v):
		sun_color = v
		_refresh_lighting()

@export_range(0.5, 2.0, 0.05) var sun_energy: float = 1.0:
	set(v):
		sun_energy = v
		_refresh_lighting()

@export var shadow_dark_color: Color = Color(0.30, 0.56, 0.82, 1.0):
	set(v):
		shadow_dark_color = v
		_refresh_lighting()

@export var shadow_light_color: Color = Color(0.52, 0.80, 0.96, 1.0):
	set(v):
		shadow_light_color = v
		_refresh_lighting()

@export_group("Camera")
@export_range(22.0, 65.0, 1.0) var camera_pitch_deg: float = 38.0:
	set(v):
		camera_pitch_deg = v
		_refresh_camera()

var _preview_mesh: MeshInstance3D
var _preview_turf_map: TurfMap
var _preview_mat: ShaderMaterial
var _runtime_terrain_mat: ShaderMaterial
var _runtime_fringe_mat: ShaderMaterial
var _runtime_fringe_node: Node3D
var _grass_ramp_tex: GradientTexture1D
var _dirt_ramp_tex: GradientTexture1D

func _ready() -> void:
	_ensure_default_gradients()
	_refresh_lighting()
	_refresh_camera()
	if Engine.is_editor_hint():
		# Defer so sibling nodes (WorldContainer/WorldA_FungalForest, SunLight, WorldEnv, CameraRig)
		# are guaranteed to be inside the tree before we bind the live preview material.
		call_deferred("_deferred_editor_init")
	else:
		_cleanup_editor_preview()

func _deferred_editor_init() -> void:
	if not is_inside_tree() or not Engine.is_editor_hint():
		return
	_refresh_lighting()
	_refresh_camera()
	_ensure_editor_preview()
	_refresh_all(true)

func _ensure_default_gradients() -> void:
	if grass_color_ramp == null:
		grass_color_ramp = TurfMap.create_default_grass_gradient(true)
	if dirt_color_ramp == null:
		dirt_color_ramp = TurfMap.create_default_dirt_gradient(true)
	if _grass_ramp_tex == null:
		_grass_ramp_tex = TurfMap.wrap_gradient_texture(grass_color_ramp)
	else:
		_grass_ramp_tex.gradient = grass_color_ramp
	if _dirt_ramp_tex == null:
		_dirt_ramp_tex = TurfMap.wrap_gradient_texture(dirt_color_ramp)
	else:
		_dirt_ramp_tex.gradient = dirt_color_ramp

func _on_gradient_changed() -> void:
	_refresh_all(false)

func bind_runtime_terrain_material(mat: ShaderMaterial) -> void:
	_runtime_terrain_mat = mat
	apply_to_material(_runtime_terrain_mat)

func bind_runtime_fringe(mat: ShaderMaterial, embedder: Node3D = null) -> void:
	_runtime_fringe_mat = mat
	_runtime_fringe_node = embedder
	_refresh_fringe()

func apply_to_fringe_material(mat: ShaderMaterial) -> void:
	if mat == null:
		return
	_ensure_default_gradients()
	mat.set_shader_parameter("tile_size", tile_size)
	mat.set_shader_parameter("dirt_threshold", dirt_threshold)
	mat.set_shader_parameter("world_pixel_density", world_pixel_density)
	mat.set_shader_parameter("edge_noise_scale", edge_noise_scale)
	mat.set_shader_parameter("edge_breakup_strength", edge_breakup_strength)
	mat.set_shader_parameter("hf_breakup_scale", hf_breakup_scale)
	mat.set_shader_parameter("hf_island_strength", hf_island_strength)
	mat.set_shader_parameter("grass_color_ramp", _grass_ramp_tex)
	mat.set_shader_parameter("blade_density", fringe_density)
	mat.set_shader_parameter("height_scale", clampf(fringe_height / 0.18, 0.25, 2.5))

func _refresh_fringe() -> void:
	if _runtime_fringe_node != null and is_instance_valid(_runtime_fringe_node):
		_runtime_fringe_node.visible = fringe_enabled
	if _runtime_fringe_mat != null:
		apply_to_fringe_material(_runtime_fringe_mat)

func apply_to_material(mat: ShaderMaterial) -> void:
	if mat == null:
		return
	_ensure_default_gradients()
	mat.set_shader_parameter("tile_size", tile_size)
	mat.set_shader_parameter("dirt_threshold", dirt_threshold)
	mat.set_shader_parameter("world_pixel_density", world_pixel_density)
	mat.set_shader_parameter("edge_noise_scale", edge_noise_scale)
	mat.set_shader_parameter("edge_breakup_strength", edge_breakup_strength)
	mat.set_shader_parameter("hf_breakup_scale", hf_breakup_scale)
	mat.set_shader_parameter("hf_island_strength", hf_island_strength)
	mat.set_shader_parameter("micro_noise_strength", micro_noise_strength)
	mat.set_shader_parameter("micro_noise_scale", micro_noise_scale)
	mat.set_shader_parameter("micro_mask_scale", micro_mask_scale)
	mat.set_shader_parameter("micro_mask_threshold", micro_mask_threshold)
	mat.set_shader_parameter("side_wall_shade", side_wall_shade)
	mat.set_shader_parameter("side_wall_tint", side_wall_tint)
	mat.set_shader_parameter("side_wall_dirt_blend", side_wall_dirt_blend)
	mat.set_shader_parameter("side_wall_light_wrap", side_wall_light_wrap)
	mat.set_shader_parameter("grass_color_ramp", _grass_ramp_tex)
	mat.set_shader_parameter("dirt_color_ramp", _dirt_ramp_tex)

func apply_lighting_to(sun: DirectionalLight3D, wenv: WorldEnvironment) -> void:
	if sun != null:
		sun.rotation_degrees = Vector3(sun_pitch_deg, sun_yaw_deg, 0.0)
		sun.light_color = sun_color
		sun.light_energy = sun_energy
		sun.shadow_enabled = true
		sun.shadow_bias = 0.03
		sun.directional_shadow_max_distance = 48.0
	if wenv != null and wenv.environment != null:
		wenv.environment.ambient_light_color = shadow_light_color
	RenderingServer.global_shader_parameter_set("world_shadow_dark", shadow_dark_color)
	RenderingServer.global_shader_parameter_set("world_shadow_light", shadow_light_color)

func _ensure_editor_preview() -> void:
	if not Engine.is_editor_hint():
		return
	if _preview_mat == null:
		_preview_mat = TurfMap.create_default_material_preset(true)

	# If Main has any terrain meshes under WorldContainer, bind them too
	var bound_existing := _bind_editor_world_terrain_meshes()
	_preview_mesh = get_node_or_null("__EditorPreviewTerrain") as MeshInstance3D

	if bound_existing or not preview_in_editor:
		if _preview_mesh != null:
			_preview_mesh.visible = false
		return

	if _preview_mesh == null:
		_preview_mesh = MeshInstance3D.new()
		_preview_mesh.name = "__EditorPreviewTerrain"
		_preview_mesh.position = Vector3(-36.0, 0.0, -36.0)
		_preview_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(_preview_mesh)
		# Explicitly leave owner = null so this preview mesh is never serialized into main.tscn!
		_preview_mesh.owner = null
	_preview_mesh.visible = true
	_preview_mesh.material_override = _preview_mat

func _bind_editor_world_terrain_meshes() -> bool:
	var parent_n := get_parent()
	if parent_n == null:
		return false
	var wc := parent_n.get_node_or_null("WorldContainer")
	if wc == null:
		return false
	var count := _apply_preview_mat_recursive(wc)
	return count > 0

func _apply_preview_mat_recursive(node: Node) -> int:
	var count := 0
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		var mat := mi.material_override
		var is_turf_shader := (mat is ShaderMaterial and (mat as ShaderMaterial).shader != null and (mat as ShaderMaterial).shader.resource_path.ends_with("terrain_turf.gdshader"))
		var is_ground_body := (mi.get_parent() != null and mi.get_parent().name == "Ground")
		if is_turf_shader or is_ground_body:
			mi.material_override = _preview_mat
			count += 1
	for child in node.get_children():
		count += _apply_preview_mat_recursive(child)
	return count

func _cleanup_editor_preview() -> void:
	var existing := get_node_or_null("__EditorPreviewTerrain")
	if existing != null:
		existing.queue_free()
	_preview_mesh = null

func _refresh_all(rebuild_turf: bool) -> void:
	if not is_inside_tree():
		return
	_ensure_default_gradients()

	if Engine.is_editor_hint():
		_ensure_editor_preview()
		if preview_in_editor and _preview_mat != null:
			if rebuild_turf or _preview_turf_map == null:
				_preview_turf_map = TurfMap.new()
				_preview_turf_map.edge_noise_scale = edge_noise_scale
				_preview_turf_map.edge_breakup_strength = edge_breakup_strength
				_preview_turf_map.hf_breakup_scale = hf_breakup_scale
				_preview_turf_map.hf_island_strength = hf_island_strength
				_preview_turf_map.grass_edge_fringe = grass_edge_fringe
				_preview_turf_map.generate(turf_seed, true, tile_size, field_scale, dirt_threshold)
				if _preview_mesh != null:
					_preview_mesh.mesh = _preview_turf_map.build_stepped_terrain_mesh(-36.0, -36.0, 72.0, 72.0, grass_step_height)
			TurfMap.apply_turf_map_to_material(_preview_mat, _preview_turf_map)
			apply_to_material(_preview_mat)

	if _runtime_terrain_mat != null:
		apply_to_material(_runtime_terrain_mat)
	_refresh_fringe()

func _refresh_lighting() -> void:
	if not is_inside_tree():
		return
	var parent_n := get_parent()
	if parent_n == null:
		return
	var sun := parent_n.get_node_or_null("SunLight") as DirectionalLight3D
	var wenv := parent_n.get_node_or_null("WorldEnv") as WorldEnvironment
	apply_lighting_to(sun, wenv)

func _refresh_camera() -> void:
	if not is_inside_tree():
		return
	var parent_n := get_parent()
	if parent_n == null:
		return
	var cam_rig := parent_n.get_node_or_null("WorldViewport/CameraRig")
	if cam_rig == null:
		cam_rig = parent_n.get_node_or_null("CameraRig")
	if cam_rig != null and cam_rig.has_method("set_pitch_deg"):
		cam_rig.call("set_pitch_deg", camera_pitch_deg)
