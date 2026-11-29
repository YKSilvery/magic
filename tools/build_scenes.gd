extends SceneTree

# Builds and saves all editable .tres and .tscn scenes so the project has a proper,
# editor-visible multi-scene hierarchy instead of runtime-only generation.

var _collapse_shader: Shader
var _step := 0

func _process(_delta: float) -> bool:
	if _step > 0:
		return false
	_step += 1

	ItemDatabase.ensure_init()
	_collapse_shader = load("res://shaders/collapse_world.gdshader") as Shader

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://assets/themes"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://assets/materials"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://scenes/base"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://scenes/player"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://scenes/camera"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://scenes/world"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://scenes/ui"))

	_save_terrain_materials()
	_save_pixel_ui_theme()
	_save_persistent_base_scene()
	_save_player_scene()
	_save_camera_rig_scene()
	_save_hazard_zone_scene()
	_save_world_a_scene()
	_save_world_b_scene()
	_save_hud_scene()
	_save_main_scene()

	print("All scenes and pixel UI theme generated successfully!")
	quit(0)
	return true

func _set_owner_recursive(node: Node, root_owner: Node) -> void:
	for c in node.get_children():
		c.owner = root_owner
		if c.scene_file_path.is_empty():
			_set_owner_recursive(c, root_owner)

func _pack_and_save(root: Node, path: String) -> void:
	_set_owner_recursive(root, root)
	var ps := PackedScene.new()
	var err := ps.pack(root)
	if err != OK:
		push_error("Failed to pack %s: %d" % [path, err])
		return
	err = ResourceSaver.save(ps, path)
	if err != OK:
		push_error("Failed to save %s: %d" % [path, err])
	else:
		print("Saved: ", path)
	root.queue_free()

func _save_terrain_materials() -> void:
	for is_a in [true, false]:
		var tm := TurfMap.new()
		tm.generate(779340 if is_a else 884210, is_a)
		var mat := TurfMap.create_default_material_preset(is_a)
		TurfMap.apply_turf_map_to_material(mat, tm)
		var path := "res://assets/materials/terrain_turf_world_a.tres" if is_a else "res://assets/materials/terrain_turf_world_b.tres"
		ResourceSaver.save(mat, path)
		print("Saved: ", path)

# ==============================================================================
# 1. Crisp Pixel-Style Native UI Theme (no SubViewport pixel filter on text!)
# ==============================================================================
func _save_pixel_ui_theme() -> void:
	var theme := Theme.new()
	var pixel_font: Font = load("res://assets/fonts/pixel_zh.ttf") as Font
	if pixel_font is FontFile:
		var ff := pixel_font as FontFile
		ff.antialiasing = TextServer.FONT_ANTIALIASING_NONE
		ff.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
		ff.hinting = TextServer.HINTING_NONE
		ff.oversampling = 1.0
		# The project theme loads before the editor's first import of the source TTF.
		var native_font := "res://assets/fonts/pixel_zh.res"
		if ResourceSaver.save(ff, native_font, ResourceSaver.FLAG_COMPRESS) == OK:
			pixel_font = ResourceLoader.load(native_font, "FontFile", ResourceLoader.CACHE_MODE_REPLACE)
	if pixel_font != null:
		theme.default_font = pixel_font
	else:
		var fallback := SystemFont.new()
		fallback.font_names = PackedStringArray(["SF Mono", "Menlo", "Monaco", "PingFang SC", "STHeiti", "monospace"])
		fallback.antialiasing = TextServer.FONT_ANTIALIASING_NONE
		fallback.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
		theme.default_font = fallback
	theme.default_font_size = 16

	var panel_sb := StyleBoxFlat.new()
	panel_sb.bg_color = Color(0.08, 0.10, 0.14, 0.92)
	panel_sb.border_color = Color(0.45, 0.60, 0.78, 0.96)
	panel_sb.set_border_width_all(3)
	panel_sb.set_corner_radius_all(0)
	panel_sb.content_margin_left = 14
	panel_sb.content_margin_right = 14
	panel_sb.content_margin_top = 10
	panel_sb.content_margin_bottom = 10
	theme.set_stylebox("panel", "PanelContainer", panel_sb)

	var btn_normal := StyleBoxFlat.new()
	btn_normal.bg_color = Color(0.14, 0.18, 0.26, 0.96)
	btn_normal.border_color = Color(0.48, 0.65, 0.84, 0.96)
	btn_normal.set_border_width_all(2)
	btn_normal.set_corner_radius_all(0)
	btn_normal.content_margin_left = 10
	btn_normal.content_margin_right = 10
	btn_normal.content_margin_top = 6
	btn_normal.content_margin_bottom = 6

	var btn_hover := btn_normal.duplicate() as StyleBoxFlat
	btn_hover.bg_color = Color(0.22, 0.30, 0.42, 0.98)
	btn_hover.border_color = Color(0.68, 0.88, 1.0, 1.0)

	var btn_pressed := btn_normal.duplicate() as StyleBoxFlat
	btn_pressed.bg_color = Color(0.10, 0.14, 0.20, 1.0)
	btn_pressed.border_color = Color(0.95, 0.85, 0.35, 1.0)

	var btn_disabled := btn_normal.duplicate() as StyleBoxFlat
	btn_disabled.bg_color = Color(0.10, 0.11, 0.14, 0.7)
	btn_disabled.border_color = Color(0.26, 0.28, 0.34, 0.7)

	theme.set_stylebox("normal", "Button", btn_normal)
	theme.set_stylebox("hover", "Button", btn_hover)
	theme.set_stylebox("pressed", "Button", btn_pressed)
	theme.set_stylebox("disabled", "Button", btn_disabled)
	theme.set_color("font_color", "Label", Color(0.93, 0.96, 1.0))
	theme.set_color("font_color", "Button", Color(0.94, 0.97, 1.0))

	ResourceSaver.save(theme, "res://assets/themes/pixel_ui_theme.tres")
	print("Saved: res://assets/themes/pixel_ui_theme.tres")

# ==============================================================================
# 2. PersistentBase (Ship) Scene
# ==============================================================================
func _save_persistent_base_scene() -> void:
	var root := PersistentBase.new()
	root.name = "PersistentBase"

	var hw := GameConfig.SHIP_HALF_W
	var hd := GameConfig.SHIP_HALF_D
	var h := GameConfig.SHIP_HEIGHT
	var wall_t := 0.26

	var metal_shader := load("res://shaders/light_metal_base.gdshader") as Shader

	var floor_mat := ShaderMaterial.new()
	floor_mat.shader = metal_shader
	floor_mat.set_shader_parameter("albedo_color", Color(0.76, 0.82, 0.89, 1.0))
	floor_mat.set_shader_parameter("seam_color", Color(0.56, 0.66, 0.78, 1.0))
	floor_mat.set_shader_parameter("panel_scale", 0.85)
	floor_mat.set_shader_parameter("seam_strength", 0.42)
	floor_mat.set_shader_parameter("metallic_sheen", 0.55)

	var wall_mat := ShaderMaterial.new()
	wall_mat.shader = metal_shader
	wall_mat.set_shader_parameter("albedo_color", Color(0.85, 0.90, 0.95, 1.0))
	wall_mat.set_shader_parameter("seam_color", Color(0.62, 0.72, 0.84, 1.0))
	wall_mat.set_shader_parameter("panel_scale", 0.7)
	wall_mat.set_shader_parameter("seam_strength", 0.36)
	wall_mat.set_shader_parameter("metallic_sheen", 0.68)

	var trim_mat := ShaderMaterial.new()
	trim_mat.shader = metal_shader
	trim_mat.set_shader_parameter("albedo_color", Color(0.70, 0.78, 0.88, 1.0))
	trim_mat.set_shader_parameter("seam_color", Color(0.50, 0.60, 0.74, 1.0))
	trim_mat.set_shader_parameter("panel_scale", 1.2)
	trim_mat.set_shader_parameter("seam_strength", 0.30)
	trim_mat.set_shader_parameter("metallic_sheen", 0.82)

	var roof_mat := ShaderMaterial.new()
	roof_mat.shader = metal_shader
	roof_mat.set_shader_parameter("albedo_color", Color(0.89, 0.93, 0.97, 1.0))
	roof_mat.set_shader_parameter("seam_color", Color(0.68, 0.76, 0.86, 1.0))
	roof_mat.set_shader_parameter("panel_scale", 0.6)
	roof_mat.set_shader_parameter("seam_strength", 0.34)
	roof_mat.set_shader_parameter("metallic_sheen", 0.72)

	_add_box_body(root, "ShipFloor", Vector3(0, -0.05, 0), Vector3(hw * 2.0 + 0.5, 0.22, hd * 2.0 + 0.5), floor_mat, (1 << 0))
	_add_box_body(root, "WallNorth", Vector3(0, h * 0.5, -hd), Vector3(hw * 2.0 + wall_t, h, wall_t), wall_mat.duplicate(), (1 << 1) | (1 << 5))
	_add_box_body(root, "WallWest", Vector3(-hw, h * 0.5, 0), Vector3(wall_t, h, hd * 2.0), wall_mat.duplicate(), (1 << 1) | (1 << 5))
	_add_box_body(root, "WallEast", Vector3(hw, h * 0.5, 0), Vector3(wall_t, h, hd * 2.0), wall_mat.duplicate(), (1 << 1) | (1 << 5))

	var door_half := 1.0
	var seg_w := hw - door_half
	_add_box_body(root, "WallSouthL", Vector3(-door_half - seg_w * 0.5, h * 0.5, hd), Vector3(seg_w, h, wall_t), wall_mat.duplicate(), (1 << 1) | (1 << 5))
	_add_box_body(root, "WallSouthR", Vector3(door_half + seg_w * 0.5, h * 0.5, hd), Vector3(seg_w, h, wall_t), wall_mat.duplicate(), (1 << 1) | (1 << 5))

	# Metallic architectural corner columns, base skirt & doorway arch
	for cx_sign in [-1.0, 1.0]:
		for cz_sign in [-1.0, 1.0]:
			var col_mi := MeshInstance3D.new()
			col_mi.name = "CornerPillar_%s_%s" % ["E" if cx_sign > 0 else "W", "S" if cz_sign > 0 else "N"]
			var cbm := BoxMesh.new()
			cbm.size = Vector3(0.42, h + 0.16, 0.42)
			col_mi.mesh = cbm
			col_mi.position = Vector3(cx_sign * (hw + 0.04), h * 0.5 + 0.04, cz_sign * (hd + 0.04))
			col_mi.material_override = trim_mat
			root.add_child(col_mi)

	var lintel_mi := MeshInstance3D.new()
	lintel_mi.name = "DoorLintel"
	var lbm := BoxMesh.new()
	lbm.size = Vector3(door_half * 2.0 + 0.55, 0.30, wall_t + 0.16)
	lintel_mi.mesh = lbm
	lintel_mi.position = Vector3(0.0, h - 0.15, hd)
	lintel_mi.material_override = trim_mat
	root.add_child(lintel_mi)

	var step_mi := MeshInstance3D.new()
	step_mi.name = "EntryRamp"
	var sbm := BoxMesh.new()
	sbm.size = Vector3(door_half * 2.0 + 0.4, 0.12, 0.75)
	step_mi.mesh = sbm
	step_mi.position = Vector3(0.0, 0.0, hd + 0.42)
	step_mi.material_override = trim_mat
	root.add_child(step_mi)

	# Roof on Layer 6 only (occluder) so it never blocks mouse hover/clicks inside ship!
	_add_box_body(root, "Roof", Vector3(0, h + 0.12, 0), Vector3(hw * 2.0 + 0.65, 0.24, hd * 2.0 + 0.65), roof_mat, (1 << 5))

	# Door barrier (locked during warp countdown)
	var door := StaticBody3D.new()
	door.name = "DoorBarrier"
	door.position = Vector3(0, 1.2, hd)
	door.collision_layer = 0
	door.collision_mask = 0
	var dc := CollisionShape3D.new()
	dc.name = "CollisionShape3D"
	var dbs := BoxShape3D.new()
	dbs.size = Vector3(door_half * 2.0 + 0.1, 2.4, 0.25)
	dc.shape = dbs
	door.add_child(dc)
	var dmi := MeshInstance3D.new()
	dmi.name = "MeshInstance3D"
	var dbm := BoxMesh.new()
	dbm.size = Vector3(door_half * 2.0 + 0.1, 2.4, 0.18)
	dmi.mesh = dbm
	var dmat := StandardMaterial3D.new()
	dmat.albedo_color = Color(0.25, 0.85, 1.0, 0.55)
	dmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dmat.emission_enabled = true
	dmat.emission = Color(0.2, 0.85, 1.0) * 1.1
	dmi.material_override = dmat
	dmi.visible = false
	door.add_child(dmi)
	root.add_child(door)

	# Alchemy Station
	var alch := StaticBody3D.new()
	alch.name = "AlchemyStation"
	alch.position = Vector3(-1.45, 0.55, -1.45)
	alch.collision_layer = (1 << 1) | (1 << 4)
	alch.collision_mask = 0
	var ac := CollisionShape3D.new()
	ac.name = "CollisionShape3D"
	var abs_shape := BoxShape3D.new()
	abs_shape.size = Vector3(1.15, 1.1, 1.15)
	ac.shape = abs_shape
	alch.add_child(ac)
	var ami := MeshInstance3D.new()
	ami.name = "TableMesh"
	var abm := BoxMesh.new()
	abm.size = Vector3(1.1, 0.9, 1.1)
	ami.mesh = abm
	var amat := StandardMaterial3D.new()
	amat.albedo_color = Color(0.45, 0.28, 0.62)
	amat.emission_enabled = true
	amat.emission = Color(0.35, 0.18, 0.55) * 0.4
	ami.material_override = amat
	alch.add_child(ami)
	var pot := MeshInstance3D.new()
	pot.name = "CauldronMesh"
	var pm := CylinderMesh.new()
	pm.top_radius = 0.34
	pm.bottom_radius = 0.28
	pm.height = 0.45
	pot.mesh = pm
	pot.position = Vector3(0, 0.65, 0)
	var pmat := StandardMaterial3D.new()
	pmat.albedo_color = Color(0.22, 0.92, 0.72)
	pmat.emission_enabled = true
	pmat.emission = Color(0.18, 0.85, 0.65) * 0.7
	pot.material_override = pmat
	alch.add_child(pot)
	root.add_child(alch)

	# Warp Core
	var core := StaticBody3D.new()
	core.name = "WarpCore"
	core.position = Vector3(1.45, 0.65, -1.45)
	core.collision_layer = (1 << 1) | (1 << 4)
	core.collision_mask = 0
	var wc := CollisionShape3D.new()
	wc.name = "CollisionShape3D"
	var wcs := CylinderShape3D.new()
	wcs.radius = 0.62
	wcs.height = 1.4
	wc.shape = wcs
	core.add_child(wc)
	var wmi := MeshInstance3D.new()
	wmi.name = "CorePillarMesh"
	var wcm := CylinderMesh.new()
	wcm.top_radius = 0.46
	wcm.bottom_radius = 0.58
	wcm.height = 1.35
	wmi.mesh = wcm
	var wmat := StandardMaterial3D.new()
	wmat.albedo_color = Color(0.18, 0.68, 0.92)
	wmat.emission_enabled = true
	wmat.emission = Color(0.15, 0.75, 1.0) * 0.95
	wmi.material_override = wmat
	core.add_child(wmi)
	root.add_child(core)

	# Cargo zone border strip
	var border_mat := StandardMaterial3D.new()
	border_mat.albedo_color = Color(0.95, 0.78, 0.22)
	border_mat.emission_enabled = true
	border_mat.emission = Color(0.95, 0.75, 0.15) * 0.35
	var strip := MeshInstance3D.new()
	strip.name = "CargoThresholdStrip"
	var sm := BoxMesh.new()
	sm.size = Vector3(2.2, 0.03, 0.12)
	strip.mesh = sm
	strip.position = Vector3(0, 0.06, hd - 0.18)
	strip.material_override = border_mat
	root.add_child(strip)

	_pack_and_save(root, "res://scenes/base/persistent_base.tscn")

# ==============================================================================
# 3. Player (Slime) Scene
# ==============================================================================
func _save_player_scene() -> void:
	var root := PlayerController.new()
	root.name = "Player"
	root.collision_layer = (1 << 2)
	root.collision_mask = (1 << 0) | (1 << 1)
	root.floor_max_angle = deg_to_rad(46.0)
	root.floor_snap_length = 0.25

	var col := CollisionShape3D.new()
	col.name = "CollisionShape3D"
	var sph := SphereShape3D.new()
	sph.resource_local_to_scene = true
	sph.radius = GameConfig.SLIME_BASE_RADIUS
	col.shape = sph
	col.position = Vector3(0, GameConfig.SLIME_BASE_RADIUS, 0)
	root.add_child(col)

	var vroot := Node3D.new()
	vroot.name = "VisualRoot"
	root.add_child(vroot)

	var body := MeshInstance3D.new()
	body.name = "BodyMesh"
	var sm := SphereMesh.new()
	sm.radius = GameConfig.SLIME_BASE_RADIUS
	sm.height = GameConfig.SLIME_BASE_RADIUS * 1.85
	body.mesh = sm
	body.position = Vector3(0, GameConfig.SLIME_BASE_RADIUS * 0.88, 0)
	var bmat := StandardMaterial3D.new()
	bmat.albedo_color = Color(0.28, 0.88, 0.62, 0.90)
	bmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bmat.roughness = 0.2
	bmat.emission_enabled = true
	bmat.emission = Color(0.14, 0.55, 0.36) * 0.35
	body.material_override = bmat
	vroot.add_child(body)

	# Transparent materials don't write to the shadow map in Godot 4;
	# add an invisible shadow-only caster inside VisualRoot so the slime casts
	# a crisp directional shadow that squashes/stretches with its movement.
	var shadow_caster := MeshInstance3D.new()
	shadow_caster.name = "ShadowCaster"
	var sc_mesh := SphereMesh.new()
	sc_mesh.radius = GameConfig.SLIME_BASE_RADIUS * 0.94
	sc_mesh.height = GameConfig.SLIME_BASE_RADIUS * 1.72
	shadow_caster.mesh = sc_mesh
	shadow_caster.position = Vector3(0, GameConfig.SLIME_BASE_RADIUS * 0.86, 0)
	shadow_caster.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	vroot.add_child(shadow_caster)

	var eye_mat := StandardMaterial3D.new()
	eye_mat.albedo_color = Color(0.06, 0.10, 0.12)
	for side in [-1.0, 1.0]:
		var eye := MeshInstance3D.new()
		eye.name = "EyeL" if side < 0 else "EyeR"
		var es := SphereMesh.new()
		es.radius = 0.065
		es.height = 0.13
		eye.mesh = es
		eye.material_override = eye_mat
		eye.position = Vector3(side * 0.14, 0.44, 0.34)
		vroot.add_child(eye)

	var arrow := Node3D.new()
	arrow.name = "ChargeArrow"
	arrow.visible = false
	var amat := StandardMaterial3D.new()
	amat.albedo_color = Color(1.0, 0.85, 0.22)
	amat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var shaft := MeshInstance3D.new()
	shaft.name = "Shaft"
	var sbm := BoxMesh.new()
	sbm.size = Vector3(0.18, 0.06, 1.0)
	shaft.mesh = sbm
	shaft.material_override = amat
	arrow.add_child(shaft)
	var head := MeshInstance3D.new()
	head.name = "Head"
	var hpm := PrismMesh.new()
	hpm.size = Vector3(0.42, 0.42, 0.08)
	head.mesh = hpm
	head.rotation_degrees = Vector3(90, 0, 0)
	head.material_override = amat
	arrow.add_child(head)
	root.add_child(arrow)

	var marker := MeshInstance3D.new()
	marker.name = "MoveMarker"
	var mm := CylinderMesh.new()
	mm.top_radius = 0.25
	mm.bottom_radius = 0.25
	mm.height = 0.04
	marker.mesh = mm
	var mmat := StandardMaterial3D.new()
	mmat.albedo_color = Color(0.95, 0.95, 0.35, 0.85)
	mmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	marker.material_override = mmat
	marker.visible = false
	marker.top_level = true
	root.add_child(marker)

	var path_dots := MultiMeshInstance3D.new()
	path_dots.name = "PathDots"
	path_dots.top_level = true
	path_dots.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	path_dots.visible = false
	var pd_mm := MultiMesh.new()
	pd_mm.transform_format = MultiMesh.TRANSFORM_3D
	var pd_mesh := CylinderMesh.new()
	pd_mesh.top_radius = 0.11
	pd_mesh.bottom_radius = 0.11
	pd_mesh.height = 0.03
	pd_mesh.radial_segments = 12
	pd_mm.mesh = pd_mesh
	pd_mm.instance_count = PlayerController.PATH_DOT_MAX_COUNT
	pd_mm.visible_instance_count = 0
	path_dots.multimesh = pd_mm
	var pd_mat := StandardMaterial3D.new()
	pd_mat.albedo_color = Color(1.0, 0.94, 0.45, 0.90)
	pd_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	pd_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	path_dots.material_override = pd_mat
	root.add_child(path_dots)

	var nav := NavigationAgent3D.new()
	nav.name = "NavigationAgent3D"
	nav.path_desired_distance = 0.85
	nav.target_desired_distance = 0.65
	nav.path_max_distance = 1.5
	root.add_child(nav)

	_pack_and_save(root, "res://scenes/player/player.tscn")

# ==============================================================================
# 4. CameraRig Scene
# ==============================================================================
func _save_camera_rig_scene() -> void:
	var root := CameraRig.new()
	root.name = "CameraRig"

	var cam := Camera3D.new()
	cam.name = "OrthoCamera"
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = GameConfig.CAMERA_ORTHO_SIZE
	cam.near = 0.5
	cam.far = 120.0
	cam.current = true
	var pitch := deg_to_rad(GameConfig.CAMERA_PITCH_DEG)
	var yaw := deg_to_rad(35.0)
	var dist := 28.0
	cam.position = Vector3(sin(yaw) * cos(pitch) * dist, sin(pitch) * dist, cos(yaw) * cos(pitch) * dist)
	cam.transform = cam.transform.looking_at(Vector3(0, 0.4, 0), Vector3.UP)
	root.add_child(cam)

	_pack_and_save(root, "res://scenes/camera/camera_rig.tscn")

# ==============================================================================
# 5. HazardZone Prefab Scene
# ==============================================================================
func _save_hazard_zone_scene() -> void:
	var hz := HazardZone.new()
	hz.name = "HazardZone"
	hz.collision_layer = (1 << 4)
	hz.collision_mask = (1 << 2)
	hz.monitoring = true
	hz.monitorable = true

	var col := CollisionShape3D.new()
	col.name = "CollisionShape3D"
	var cyl := CylinderShape3D.new()
	cyl.radius = 2.2
	cyl.height = 1.6
	col.shape = cyl
	col.position = Vector3(0, 0.8, 0)
	hz.add_child(col)

	var disc := MeshInstance3D.new()
	disc.name = "WarningDisc"
	var cm := CylinderMesh.new()
	cm.top_radius = 2.2
	cm.bottom_radius = 2.2
	cm.height = 0.08
	disc.mesh = cm
	disc.position = Vector3(0, 0.04, 0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.88, 0.18, 0.28, 0.72)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.emission_enabled = true
	mat.emission = Color(0.95, 0.2, 0.25) * 0.75
	disc.material_override = mat
	hz.add_child(disc)

	for i in range(4):
		var ang := float(i) * TAU / 4.0
		var post := MeshInstance3D.new()
		post.name = "WarningPost_%d" % i
		var bm := BoxMesh.new()
		bm.size = Vector3(0.16, 0.8, 0.16)
		post.mesh = bm
		post.position = Vector3(cos(ang) * 2.05, 0.4, sin(ang) * 2.05)
		var pmat := StandardMaterial3D.new()
		pmat.albedo_color = Color(0.98, 0.75, 0.15)
		pmat.emission_enabled = true
		pmat.emission = Color(0.98, 0.55, 0.1) * 0.35
		post.material_override = pmat
		hz.add_child(post)

	_pack_and_save(hz, "res://scenes/world/hazard_zone.tscn")

# ==============================================================================
# 6. World A (菌林) & World B (晶原遗迹) Scenes
# ==============================================================================
func _save_world_a_scene() -> void:
	var def := WorldDefinition.create_world_a()
	var w := _build_editable_world(def, true)
	_pack_and_save(w, "res://scenes/world/world_a.tscn")

func _save_world_b_scene() -> void:
	var def := WorldDefinition.create_world_b()
	var w := _build_editable_world(def, false)
	_pack_and_save(w, "res://scenes/world/world_b.tscn")

func _build_editable_world(def: WorldDefinition, is_world_a: bool) -> Node3D:
	var root := Node3D.new()
	root.name = "WorldA_FungalForest" if is_world_a else "WorldB_CrystalRuins"

	var nav_region := NavigationRegion3D.new()
	nav_region.name = "NavRegion"
	var nav_mesh := NavigationMesh.new()
	nav_mesh.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nav_mesh.geometry_collision_mask = (1 << 0) | (1 << 1)
	nav_mesh.cell_size = 0.25
	nav_mesh.cell_height = 0.25
	nav_mesh.agent_radius = 0.5
	nav_mesh.agent_height = 1.25
	nav_mesh.agent_max_climb = 0.5
	nav_mesh.agent_max_slope = 45.0
	nav_region.navigation_mesh = nav_mesh
	root.add_child(nav_region)

	var resources_grp := Node3D.new()
	resources_grp.name = "Resources"
	root.add_child(resources_grp)

	var hazards_grp := Node3D.new()
	hazards_grp.name = "Hazards"
	root.add_child(hazards_grp)

	var world_items := Node3D.new()
	world_items.name = "WorldItems"
	root.add_child(world_items)

	var tm_preview := TurfMap.new()
	tm_preview.generate(779340 if is_world_a else 884210, is_world_a)
	var ground_mat := TurfMap.build_terrain_material(tm_preview, is_world_a)
	var accent_mat := _make_collapse_mat(def.accent_color)
	var rock_mat := _make_collapse_mat(def.ground_color.darkened(0.28))

	var hz_scene := load("res://scenes/world/hazard_zone.tscn") as PackedScene

	if is_world_a:
		_add_box_body(nav_region, "Ground", Vector3(0, -0.2, 0), Vector3(52.0, 0.4, 52.0), ground_mat, (1 << 0))

		# Elevated plateaus
		_add_box_body(nav_region, "PlateauNE", Vector3(11.0, 0.7, -9.0), Vector3(8.0, 1.4, 8.0), accent_mat, (1 << 0))
		_add_box_body(nav_region, "PlateauNE_Step", Vector3(6.8, 0.35, -8.0), Vector3(2.2, 0.7, 3.0), accent_mat, (1 << 0))
		_add_box_body(nav_region, "PlateauSW", Vector3(-11.0, 1.1, 10.0), Vector3(7.5, 2.2, 7.5), accent_mat, (1 << 0))

		# Glowing fungal forest props (occludable)
		var mush_positions := [
			Vector3(-8.5, 0, -5.0), Vector3(9.0, 0, 5.5), Vector3(-5.0, 0, 12.0),
			Vector3(4.5, 0, -13.5), Vector3(-14.5, 0, -10.5), Vector3(15.0, 0, -2.0),
			Vector3(-2.5, 0, -10.0), Vector3(11.5, 0, 12.5),
		]
		for i in range(mush_positions.size()):
			var p: Vector3 = mush_positions[i]
			_add_mushroom_prop(nav_region, "GiantMushroom_%d" % i, p, 2.6 + float(i % 3) * 0.7)

		# Resources
		var nodes := [
			["Crystal_1", "mat_crystal", 4, Vector3(6.5, 0, 2.8), Vector2(0, -1)],
			["Crystal_2", "mat_crystal", 4, Vector3(-7.2, 0, 3.5), Vector2(0.7, -0.7)],
			["Crystal_3", "mat_crystal", 5, Vector3(11.5, 1.4, -9.5), Vector2(0, -1)],
			["Crystal_4", "mat_crystal", 4, Vector3(-10.5, 2.2, 10.5), Vector2(-0.6, -0.8)],
			["Resin_1", "mat_resin", 4, Vector3(4.2, 0, 7.5), Vector2(1, 0)],
			["Resin_2", "mat_resin", 4, Vector3(-6.0, 0, -7.2), Vector2(-1, 0)],
			["Resin_3", "mat_resin", 4, Vector3(13.0, 0, 7.0), Vector2(0, -1)],
			["Gel_1", "mat_gel", 3, Vector3(2.8, 0, 5.2), Vector2(0, -1)],
			["Gel_2", "mat_gel", 3, Vector3(-4.5, 0, 7.8), Vector2(0, -1)],
			["Gel_3", "mat_gel", 3, Vector3(9.2, 1.4, -7.2), Vector2(0, -1)],
			["Moss_1", "mat_moss", 4, Vector3(-3.0, 0, 9.5), Vector2(0, -1)],
			["Moss_2", "mat_moss", 4, Vector3(8.5, 0, -3.5), Vector2(0, -1)],
			["Moss_3", "mat_moss", 4, Vector3(-12.5, 0, -3.0), Vector2(0, -1)],
		]
		for spec in nodes:
			_add_resource_node(resources_grp, spec[0], spec[1], spec[2], spec[3], spec[4])

		# Hazards
		var hz1 := hz_scene.instantiate() as HazardZone
		hz1.name = "SporeHazard_East"
		hz1.zone_name = "腐蚀孢子区"
		hz1.position = Vector3(8.0, 0, 9.5)
		hazards_grp.add_child(hz1)

		var hz2 := hz_scene.instantiate() as HazardZone
		hz2.name = "SporeHazard_West"
		hz2.zone_name = "腐蚀孢子区"
		hz2.position = Vector3(-9.5, 0, -1.5)
		hazards_grp.add_child(hz2)
	else:
		# World B: Crystal Ruins with jump islands over chasm
		_add_box_body(nav_region, "MainIsland", Vector3(0, -0.2, 0), Vector3(17.0, 0.4, 17.0), ground_mat, (1 << 0))
		_add_box_body(nav_region, "BridgeNorth", Vector3(0, -0.2, -13.5), Vector3(7.0, 0.4, 7.0), accent_mat, (1 << 0))
		_add_box_body(nav_region, "IslandEast", Vector3(14.5, 0.3, 0), Vector3(7.5, 1.0, 7.5), accent_mat, (1 << 0))
		_add_box_body(nav_region, "IslandWest", Vector3(-14.5, 0.6, 2.0), Vector3(7.5, 1.6, 7.5), accent_mat, (1 << 0))
		_add_box_body(nav_region, "IslandSouth", Vector3(0, 0.1, 14.2), Vector3(8.0, 0.6, 7.0), accent_mat, (1 << 0))
		_add_box_body(nav_region, "HighAltarNE", Vector3(11.5, 1.2, -11.5), Vector3(6.5, 2.4, 6.5), rock_mat, (1 << 0))

		# Ruin pillars
		var pillars := [
			Vector3(-6.2, 0, -6.2), Vector3(6.2, 0, -6.2), Vector3(-6.2, 0, 6.2), Vector3(6.2, 0, 6.2),
			Vector3(14.5, 0.8, -2.5), Vector3(-14.5, 1.4, -0.5),
		]
		for i in range(pillars.size()):
			var pp: Vector3 = pillars[i]
			_add_box_body(nav_region, "RuinPillar_%d" % i, pp + Vector3(0, 2.0, 0), Vector3(1.1, 4.0, 1.1), rock_mat.duplicate(), (1 << 1) | (1 << 5))

		var b_nodes := [
			["Crystal_B1", "mat_crystal", 5, Vector3(14.5, 0.8, 0.5), Vector2(0, -1)],
			["Crystal_B2", "mat_crystal", 5, Vector3(11.5, 2.4, -11.5), Vector2(0, -1)],
			["Crystal_B3", "mat_crystal", 4, Vector3(0.0, 0.4, 14.5), Vector2(0, -1)],
			["Resin_B1", "mat_resin", 4, Vector3(-14.5, 1.4, 2.2), Vector2(1, 0)],
			["Resin_B2", "mat_resin", 4, Vector3(0.0, 0.0, -13.5), Vector2(0, -1)],
			["Gel_B1", "mat_gel", 3, Vector3(5.2, 0.0, 4.5), Vector2(0, -1)],
			["Moss_B1", "mat_moss", 4, Vector3(-5.2, 0.0, 4.5), Vector2(0, -1)],
		]
		for spec in b_nodes:
			_add_resource_node(resources_grp, spec[0], spec[1], spec[2], spec[3], spec[4])

		var hz := hz_scene.instantiate() as HazardZone
		hz.name = "CrystalCrackHazard"
		hz.zone_name = "晶能裂隙"
		hz.position = Vector3(-5.5, 0, -2.0)
		hazards_grp.add_child(hz)

	# Bake NavMesh from the entire world subtree (including Resources + temporary PersistentBase walls/consoles!)
	var temp_base := (load("res://scenes/base/persistent_base.tscn") as PackedScene).instantiate() as Node3D
	var door_bar := temp_base.get_node_or_null("DoorBarrier")
	if door_bar != null:
		temp_base.remove_child(door_bar)
		door_bar.free()
	root.add_child(temp_base)

	self.root.add_child(root)
	var source_geo := NavigationMeshSourceGeometryData3D.new()
	NavigationServer3D.parse_source_geometry_data(nav_mesh, source_geo, root)
	NavigationServer3D.bake_from_source_geometry_data(nav_mesh, source_geo)
	self.root.remove_child(root)

	root.remove_child(temp_base)
	temp_base.free()
	return root

func _add_resource_node(parent: Node3D, node_name: String, item_id: String, yld: int, pos: Vector3, pull_dir: Vector2) -> void:
	var rn := ResourceNode.new()
	rn.name = node_name
	rn.item_id = item_id
	rn.max_yield = yld
	rn.pull_direction = pull_dir
	rn.position = pos
	rn.collision_layer = (1 << 1) | (1 << 4)
	rn.collision_mask = 0

	var col := CollisionShape3D.new()
	col.name = "CollisionShape3D"
	var cyl := CylinderShape3D.new()
	cyl.radius = 0.55
	cyl.height = 1.1
	col.shape = cyl
	col.position = Vector3(0, 0.55, 0)
	rn.add_child(col)

	var mroot := Node3D.new()
	mroot.name = "MeshRoot"
	rn.add_child(mroot)
	rn.build_meshes_into(mroot, item_id, null)
	parent.add_child(rn)

func _add_mushroom_prop(parent: Node3D, pname: String, pos: Vector3, height: float) -> void:
	var body := StaticBody3D.new()
	body.name = pname
	body.position = pos
	body.collision_layer = (1 << 1) | (1 << 5)
	body.collision_mask = 0

	var col := CollisionShape3D.new()
	col.name = "CollisionShape3D"
	var cyl := CylinderShape3D.new()
	cyl.radius = 0.45
	cyl.height = height
	col.shape = cyl
	col.position = Vector3(0, height * 0.5, 0)
	body.add_child(col)

	var stem := MeshInstance3D.new()
	stem.name = "StemMesh"
	var sm := CylinderMesh.new()
	sm.top_radius = 0.34
	sm.bottom_radius = 0.48
	sm.height = height
	stem.mesh = sm
	stem.position = Vector3(0, height * 0.5, 0)
	stem.material_override = _make_collapse_mat(Color(0.55, 0.52, 0.46))
	body.add_child(stem)

	var cap := MeshInstance3D.new()
	cap.name = "OccluderMesh"
	var cm := CylinderMesh.new()
	cm.top_radius = 0.45
	cm.bottom_radius = 1.55
	cm.height = 0.72
	cap.mesh = cm
	cap.position = Vector3(0, height + 0.15, 0)
	cap.material_override = _make_collapse_mat(Color(0.24, 0.62, 0.52))
	body.add_child(cap)
	parent.add_child(body)

func _add_box_body(parent: Node3D, bname: String, pos: Vector3, sz: Vector3, mat: Material, layer: int) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = bname
	body.position = pos
	body.collision_layer = layer
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	col.name = "CollisionShape3D"
	var bs := BoxShape3D.new()
	bs.size = sz
	col.shape = bs
	body.add_child(col)
	var mi := MeshInstance3D.new()
	mi.name = "MeshInstance3D"
	var bm := BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.material_override = mat
	body.add_child(mi)
	parent.add_child(body)
	return body

func _make_collapse_mat(col: Color) -> ShaderMaterial:
	var sm := ShaderMaterial.new()
	sm.shader = _collapse_shader
	sm.set_shader_parameter("albedo_color", col)
	return sm

# ==============================================================================
# 7. HUD Scene (Editable in 2D Editor)
# ==============================================================================
func _save_hud_scene() -> void:
	var hud := GameHUD.new()
	hud.name = "HUD"
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud._build_ui()
	_pack_and_save(hud, "res://scenes/ui/hud.tscn")

# ==============================================================================
# 8. Main Scene (Composing all subscenes into a clean, visible scene tree!)
# ==============================================================================
func _save_main_scene() -> void:
	var root := GameRoot.new()
	root.name = "Main"

	# DisplayLayer (CanvasLayer 0): Letterbox + Pixelated 640x360 SubViewport Display
	var disp_layer := CanvasLayer.new()
	disp_layer.name = "DisplayLayer"
	disp_layer.layer = 0
	root.add_child(disp_layer)

	var bg := ColorRect.new()
	bg.name = "LetterboxBG"
	bg.color = Color(0.05, 0.06, 0.09)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	disp_layer.add_child(bg)

	var pixel_disp := TextureRect.new()
	pixel_disp.name = "PixelWorldDisplay"
	pixel_disp.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pixel_disp.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	pixel_disp.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pixel_disp.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	pixel_disp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	disp_layer.add_child(pixel_disp)

	# 3D Scene directly under Main (Node3D) so it is 100% visible & editable in Godot 3D Editor!
	var sun := DirectionalLight3D.new()
	sun.name = "SunLight"
	sun.rotation_degrees = Vector3(-34.0, -48.0, 0.0)
	sun.shadow_enabled = true
	sun.shadow_bias = 0.03
	sun.directional_shadow_max_distance = 48.0
	sun.light_color = Color(1.0, 0.98, 0.92)
	sun.light_energy = 1.0
	root.add_child(sun)

	var wenv := WorldEnvironment.new()
	wenv.name = "WorldEnv"
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.42, 0.68, 0.84)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.52, 0.80, 0.96)
	env.ambient_light_energy = 0.45
	wenv.environment = env
	root.add_child(wenv)

	var art_ctrl := ArtStyleController.new()
	art_ctrl.name = "ArtStyleController"
	art_ctrl.grass_color_ramp = TurfMap.create_default_grass_gradient(true)
	art_ctrl.dirt_color_ramp = TurfMap.create_default_dirt_gradient(true)
	root.add_child(art_ctrl)

	var world_container := Node3D.new()
	world_container.name = "WorldContainer"
	root.add_child(world_container)

	var base := (load("res://scenes/base/persistent_base.tscn") as PackedScene).instantiate()
	base.name = "PersistentBase"
	root.add_child(base)

	var cargo := Node3D.new()
	cargo.name = "PersistentCargo"
	root.add_child(cargo)

	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	player.name = "Player"
	player.position = Vector3(0, 0.15, 0.8)
	root.add_child(player)

	# WorldViewport (640x360, own_world_3d = false) renders the shared 3D scene via its CameraRig
	var vp := SubViewport.new()
	vp.name = "WorldViewport"
	vp.size = Vector2i(GameConfig.RENDER_WIDTH, GameConfig.RENDER_HEIGHT)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.use_taa = false
	vp.use_debanding = false
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	vp.own_world_3d = false
	root.add_child(vp)

	var cam_rig := (load("res://scenes/camera/camera_rig.tscn") as PackedScene).instantiate()
	cam_rig.name = "CameraRig"
	vp.add_child(cam_rig)

	# Systems
	var systems := Node.new()
	systems.name = "Systems"
	root.add_child(systems)

	var s_clock := SimulationClock.new(); s_clock.name = "SimulationClock"; systems.add_child(s_clock)
	var s_stats := SlimeStats.new(); s_stats.name = "SlimeStats"; systems.add_child(s_stats)
	var s_inv := Inventory.new(); s_inv.name = "Inventory"; systems.add_child(s_inv)
	var s_cargo := CargoTracker.new(); s_cargo.name = "CargoTracker"; systems.add_child(s_cargo)
	var s_wctrl := WorldController.new(); s_wctrl.name = "WorldController"; systems.add_child(s_wctrl)
	var s_col := CollapseController.new(); s_col.name = "CollapseController"; systems.add_child(s_col)
	var s_warp := WarpController.new(); s_warp.name = "WarpController"; systems.add_child(s_warp)
	var s_int := InteractionController.new(); s_int.name = "InteractionController"; systems.add_child(s_int)
	var s_sfx := AudioSynth.new(); s_sfx.name = "AudioSynth"; systems.add_child(s_sfx)

	# UILayer (CanvasLayer 10): Native-resolution crisp pixel-font UI (NO pixel filter!)
	var ui_layer := CanvasLayer.new()
	ui_layer.name = "UILayer"
	ui_layer.layer = 10
	root.add_child(ui_layer)

	var hud := (load("res://scenes/ui/hud.tscn") as PackedScene).instantiate()
	hud.name = "HUD"
	ui_layer.add_child(hud)

	var modal_center := CenterContainer.new()
	modal_center.name = "ModalCenter"
	modal_center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	modal_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_layer.add_child(modal_center)

	var core_ui := CoreUI.new(); core_ui.name = "CoreUI"; core_ui.visible = false; modal_center.add_child(core_ui)
	var esc_ui := EscMenu.new(); esc_ui.name = "EscMenu"; esc_ui.visible = false; modal_center.add_child(esc_ui)

	# Fullscreen-scale panels & minigames directly under UILayer so they fill ~94% of the screen!
	var inv_ui := InventoryUI.new(); inv_ui.name = "InventoryUI"; inv_ui.visible = false; ui_layer.add_child(inv_ui)
	var brew_ui := BrewingMinigame.new(); brew_ui.name = "BrewingMinigame"; brew_ui.visible = false; ui_layer.add_child(brew_ui)
	var craft_ui := CraftingMinigame.new(); craft_ui.name = "CraftingMinigame"; craft_ui.visible = false; ui_layer.add_child(craft_ui)

	var dbg := DebugMenu.new()
	dbg.name = "DebugMenu"
	dbg.position = Vector2(12, 130)
	dbg.visible = false
	ui_layer.add_child(dbg)

	var tip := HoverTooltip.new()
	tip.name = "HoverTooltip"
	tip.visible = false
	ui_layer.add_child(tip)

	var load_scr := WorldLoadingScreen.new()
	load_scr.name = "WorldLoadingScreen"
	load_scr.visible = false
	ui_layer.add_child(load_scr)

	_pack_and_save(root, "res://scenes/main.tscn")
