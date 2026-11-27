class_name WorldBuilder
extends RefCounted

static func build_world(def: WorldDefinition) -> Node3D:
	var root := Node3D.new()
	root.name = "World_" + def.id

	var items_container := Node3D.new()
	items_container.name = "WorldItems"
	root.add_child(items_container)

	var nav_region := NavigationRegion3D.new()
	nav_region.name = "NavRegion"
	root.add_child(nav_region)

	var shader := load("res://shaders/collapse_world.gdshader") as Shader

	if def.id == "world_a":
		_build_world_a(nav_region, root, def, shader)
	else:
		_build_world_b(nav_region, root, def, shader)

	# Bake NavigationMesh synchronously so pathfinding works immediately on frame 1
	var nav_mesh := NavigationMesh.new()
	nav_mesh.agent_radius = 0.5
	nav_mesh.agent_height = 1.25
	nav_mesh.agent_max_climb = 0.5
	nav_mesh.agent_max_slope = 42.0
	nav_mesh.cell_size = 0.25
	nav_mesh.cell_height = 0.25
	nav_mesh.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nav_mesh.geometry_collision_mask = (1 << 0) | (1 << 1)
	nav_region.navigation_mesh = nav_mesh
	return root

static func _make_world_mat(shader: Shader, col: Color) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	m.set_shader_parameter("albedo_color", col)
	return m

static func _add_box(
	parent: Node3D,
	bname: String,
	pos: Vector3,
	sz: Vector3,
	mat: Material,
	layer: int = (1 << 0),
	occludable: bool = false,
	rot_deg: Vector3 = Vector3.ZERO
) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = bname
	body.position = pos
	body.rotation_degrees = rot_deg
	body.collision_layer = layer | ((1 << 5) if occludable else 0)
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = sz
	col.shape = bs
	body.add_child(col)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.material_override = mat.duplicate() if occludable else mat
	if occludable:
		body.add_to_group("occluders")
		body.set_meta("occluder_mesh", mi)
	body.add_child(mi)
	parent.add_child(body)
	return body

static func _add_resource(parent: Node3D, pos: Vector3, item_id: String, yield_amt: int, pull_dir: Vector2) -> void:
	var rn := ResourceNode.new()
	rn.position = pos
	rn.setup(item_id, yield_amt, pull_dir)
	parent.add_child(rn)

static func _add_fungal_tree(parent: Node3D, pos: Vector3, height: float, cap_r: float, stem_mat: Material, cap_mat: Material) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	body.collision_layer = (1 << 1) | (1 << 5)
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	var cs := CylinderShape3D.new()
	cs.radius = 0.35
	cs.height = height
	col.shape = cs
	col.position = Vector3(0, height * 0.5, 0)
	body.add_child(col)

	var stem := MeshInstance3D.new()
	var scm := CylinderMesh.new()
	scm.top_radius = 0.25
	scm.bottom_radius = 0.38
	scm.height = height
	stem.mesh = scm
	stem.position = Vector3(0, height * 0.5, 0)
	stem.material_override = stem_mat.duplicate()
	body.add_child(stem)

	var cap := MeshInstance3D.new()
	var ccm := CylinderMesh.new()
	ccm.top_radius = cap_r * 0.35
	ccm.bottom_radius = cap_r
	ccm.height = 0.9
	cap.mesh = ccm
	cap.position = Vector3(0, height + 0.3, 0)
	cap.material_override = cap_mat.duplicate()
	body.add_child(cap)

	body.add_to_group("occluders")
	body.set_meta("occluder_mesh", cap)
	parent.add_child(body)

static func _build_world_a(nav: Node3D, root: Node3D, def: WorldDefinition, shader: Shader) -> void:
	var gmat := _make_world_mat(shader, def.ground_color)
	var rmat := _make_world_mat(shader, def.rock_color)
	var amat := _make_world_mat(shader, def.accent_color)
	var stem_mat := _make_world_mat(shader, Color(0.58, 0.52, 0.44))

	# Main 40x40 ground (top at y=0.0)
	_add_box(nav, "GroundMain", Vector3(0, -0.5, 0), Vector3(40.0, 1.0, 40.0), gmat, (1 << 0), false)

	# Perimeter low ridge markers (leave south-west gap small or enclosed except test pit? Keep safe rim)
	_add_box(nav, "RimN", Vector3(0, 0.6, -20.2), Vector3(40.8, 1.2, 0.6), rmat, (1 << 1), true)
	_add_box(nav, "RimS", Vector3(0, 0.6, 20.2), Vector3(40.8, 1.2, 0.6), rmat, (1 << 1), true)
	_add_box(nav, "RimE", Vector3(20.2, 0.6, 0), Vector3(0.6, 1.2, 40.8), rmat, (1 << 1), true)
	_add_box(nav, "RimW", Vector3(-20.2, 0.6, 0), Vector3(0.6, 1.2, 40.8), rmat, (1 << 1), true)

	# Low jumpable wall & bypassable obstacle east of ship
	_add_box(nav, "LowWall1", Vector3(7.5, 0.42, 3.0), Vector3(0.7, 0.84, 5.5), rmat, (1 << 1), false)

	# Ramp + elevated platform north-east (can walk up ramp OR jump onto platform from south)
	_add_box(nav, "PlateauNE", Vector3(10.5, 0.55, -7.5), Vector3(6.5, 1.1, 6.5), rmat, (1 << 0), false)
	_add_box(nav, "RampNE", Vector3(5.6, 0.25, -7.5), Vector3(3.6, 0.22, 2.4), rmat, (1 << 0), false, Vector3(0, 0, 18.0))
	# Stepping stone platform jumpable from PlateauNE (gap ~2.2m)
	_add_box(nav, "JumpIslandNE", Vector3(10.5, 0.65, -14.8), Vector3(3.6, 1.3, 3.6), amat, (1 << 0), false)

	# Decorative fungal trees (occluders)
	_add_fungal_tree(nav, Vector3(-6.5, 0, 6.5), 3.0, 1.8, stem_mat, amat)
	_add_fungal_tree(nav, Vector3(6.2, 0, 9.2), 3.2, 2.0, stem_mat, amat)
	_add_fungal_tree(nav, Vector3(-9.5, 0, -5.5), 3.4, 2.1, stem_mat, amat)
	_add_fungal_tree(nav, Vector3(2.8, 0, 6.2), 2.8, 1.5, stem_mat, amat) # Near ship south path to test occlusion!

	# Red hazard zones disabled in generated worlds

	# --- Resources (MVP requirement: >=12 mat_crystal, >=8 mat_resin near base, plus gel & moss) ---
	# 16 units of mat_crystal
	_add_resource(root, Vector3(4.8, 0, 4.5), "mat_crystal", 4, Vector2(0, -1))
	_add_resource(root, Vector3(-4.8, 0, 5.2), "mat_crystal", 4, Vector2(0.7, -0.7))
	_add_resource(root, Vector3(5.5, 0, -2.5), "mat_crystal", 4, Vector2(-0.7, -0.7))
	_add_resource(root, Vector3(11.0, 1.1, -7.5), "mat_crystal", 4, Vector2(0, -1))

	# 12 units of mat_resin
	_add_resource(root, Vector3(-3.8, 0, 8.0), "mat_resin", 4, Vector2(1, 0))
	_add_resource(root, Vector3(3.2, 0, 9.5), "mat_resin", 4, Vector2(-1, 0))
	_add_resource(root, Vector3(-6.8, 0, -2.2), "mat_resin", 4, Vector2(0, 1))

	# 6 units of mat_gel (mass recovery)
	_add_resource(root, Vector3(-12.5, 0, 7.5), "mat_gel", 3, Vector2(0, -1))
	_add_resource(root, Vector3(12.0, 0, 5.0), "mat_gel", 3, Vector2(0, -1))

	# 6 units of mat_moss (jump potion material)
	_add_resource(root, Vector3(10.5, 1.3, -14.8), "mat_moss", 3, Vector2(0, -1))
	_add_resource(root, Vector3(-5.5, 0, -9.5), "mat_moss", 3, Vector2(0.6, -0.8))

static func _build_world_b(nav: Node3D, root: Node3D, def: WorldDefinition, shader: Shader) -> void:
	var gmat := _make_world_mat(shader, def.ground_color)
	var rmat := _make_world_mat(shader, def.rock_color)
	var amat := _make_world_mat(shader, def.accent_color)

	# Main ground split to include a real fall chasm on the far west (x < -12) for fall-damage/kill-plane testing
	_add_box(nav, "GroundMainB", Vector3(3.0, -0.5, 0), Vector3(30.0, 1.0, 38.0), gmat, (1 << 0), false)
	# Far west island across chasm (gap ~2.4m, jumpable)
	_add_box(nav, "WestIslandB", Vector3(-16.5, -0.5, 0), Vector3(4.2, 1.0, 14.0), rmat, (1 << 0), false)

	# Normal jump stepping platforms to the east (gap ~2.3m, height 0.9m)
	_add_box(nav, "StepPlatform1", Vector3(8.5, 0.45, 4.0), Vector3(4.0, 0.9, 4.0), rmat, (1 << 0), false)
	_add_box(nav, "StepPlatform2", Vector3(13.8, 0.85, 4.0), Vector3(3.6, 1.7, 3.6), amat, (1 << 0), false)

	# Bonus high/far platform to the north: easiest with Jump Potion or light load! (gap ~3.4m, height +1.35m)
	_add_box(nav, "LaunchPadN", Vector3(0, 0.35, -7.2), Vector3(4.5, 0.7, 4.0), rmat, (1 << 0), false)
	_add_box(nav, "RampLaunchN", Vector3(0, 0.14, -4.5), Vector3(2.4, 0.18, 2.2), rmat, (1 << 0), false, Vector3(-16.0, 0, 0))
	_add_box(nav, "BonusPlatformN", Vector3(0, 0.95, -14.2), Vector3(4.8, 1.9, 4.4), amat, (1 << 0), false)

	# Crystal spires (occluders)
	for spire_pos in [Vector3(-6.0, 0, 6.0), Vector3(5.5, 0, 9.5), Vector3(-6.5, 0, -6.0), Vector3(8.5, 0, -7.0)]:
		_add_box(nav, "CrystalSpire", spire_pos + Vector3(0, 2.0, 0), Vector3(1.1, 4.0, 1.1), amat, (1 << 1), true, Vector3(5, 25, -4))

	# Red hazard zones disabled in generated worlds

	# World B resources (bonus rewards on platforms)
	_add_resource(root, Vector3(0, 1.9, -14.2), "mat_crystal", 5, Vector2(0, -1))
	_add_resource(root, Vector3(13.8, 1.7, 4.0), "mat_gel", 4, Vector2(0, -1))
	_add_resource(root, Vector3(-16.5, 0, 0), "mat_moss", 4, Vector2(1, 0))
	_add_resource(root, Vector3(-5.0, 0, 8.5), "mat_resin", 4, Vector2(0, -1))
	_add_resource(root, Vector3(5.2, 0, -5.0), "mat_crystal", 4, Vector2(-0.7, -0.7))
