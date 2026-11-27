extends SceneTree

var passed: int = 0
var failed: int = 0
var _ran: bool = false

func _assert(cond: bool, msg: String) -> void:
	if cond:
		passed += 1
		print("[PASS] ", msg)
	else:
		failed += 1
		printerr("[FAIL] ", msg)

func _process(_delta: float) -> bool:
	if _ran:
		return true
	_ran = true

	# 1. Stylized shaders & fresh shadow global uniforms
	for spath in [
		"res://shaders/collapse_world.gdshader",
		"res://shaders/foliage_canopy.gdshader",
		"res://shaders/grass_blade.gdshader",
		"res://shaders/light_metal_base.gdshader",
	]:
		var sh := load(spath) as Shader
		_assert(sh != null and not sh.code.is_empty(), "Shader loaded: " + spath)

	var wa := WorldDefinition.create_world_a(123456)
	var wb := WorldDefinition.create_world_b(123456)
	_assert(wa.shadow_dark_color.s >= 0.45 and wa.shadow_light_color.s >= 0.35, "World A uses fresh saturated shadow colors (not dull grey)")
	_assert(wb.shadow_dark_color.s >= 0.45 and wb.shadow_light_color.s >= 0.35, "World B uses fresh saturated shadow colors (not dull grey)")

	# 2. Light-metal PersistentBase scene
	var base_scene := load("res://scenes/base/persistent_base.tscn") as PackedScene
	var base := base_scene.instantiate() as PersistentBase
	root.add_child(base)
	var floor_mi := base.get_node("ShipFloor/MeshInstance3D") as MeshInstance3D
	var wall_mi := base.get_node("WallNorth/MeshInstance3D") as MeshInstance3D
	_assert(floor_mi.material_override is ShaderMaterial and (floor_mi.material_override as ShaderMaterial).shader.resource_path.ends_with("light_metal_base.gdshader"), "Base floor uses light_metal_base shader")
	_assert(wall_mi.material_override is ShaderMaterial and ((wall_mi.material_override as ShaderMaterial).get_shader_parameter("albedo_color") as Color).v > 0.85, "Base walls are light-colored metal")
	_assert(base.get_node_or_null("CornerPillar_E_S") != null and base.get_node_or_null("DoorLintel") != null and base.get_node_or_null("EntryRamp") != null, "Base has metallic pillars, lintel, and entry ramp")
	base.set_roof_transparent(true)
	_assert(base.roof_material is ShaderMaterial and float((base.roof_material as ShaderMaterial).get_shader_parameter("alpha_override")) < 0.5, "Base roof transparency switches shader alpha_override")
	base.queue_free()

	# 3. StylizedTreeLibrary (CC0 Quaternius trees + unified spherical canopy normals)
	StylizedTreeLibrary.ensure_loaded()
	_assert(StylizedTreeLibrary.get_variant_count() == 2, "StylizedTreeLibrary loaded 2 CC0 Quaternius tree variants")
	var tree_mi := StylizedTreeLibrary.create_tree_mesh_instance(0, 4.5, Color(0.32, 0.72, 0.40), Color(0.62, 0.88, 0.42))
	_assert(tree_mi.mesh != null and tree_mi.mesh.get_surface_count() >= 2, "Tree mesh has separate trunk and canopy surfaces")
	var leaf_mat := tree_mi.get_surface_override_material(1) as ShaderMaterial
	_assert(leaf_mat != null and leaf_mat.shader.resource_path.ends_with("foliage_canopy.gdshader"), "Tree canopy surface uses foliage_canopy shader")
	# Verify leaf normals are unified outward from canopy dome center
	var mdt := MeshDataTool.new()
	mdt.create_from_surface(tree_mi.mesh, 1)
	var canopy_c: Vector3 = leaf_mat.get_shader_parameter("canopy_center")
	var dot_sum := 0.0
	var vcount := mdt.get_vertex_count()
	for i in range(vcount):
		var v := mdt.get_vertex(i)
		var radial := v - canopy_c
		var expected := (radial + Vector3(0.0, 0.35 * maxf(radial.length(), 0.25), 0.0)).normalized()
		dot_sum += mdt.get_vertex_normal(i).dot(expected)
	var avg_align := dot_sum / maxf(float(vcount), 1.0)
	_assert(vcount > 100 and avg_align > 0.99, "Tree canopy normals unified smoothly (avg alignment = %.4f)" % avg_align)
	tree_mi.free()

	# 4. BiomeWorldGenerator + GrassField distance culling
	var container := Node3D.new()
	root.add_child(container)
	var gen := BiomeWorldGenerator.new()
	gen.configure(wa, 123456)
	var world_node := gen.build_world_sync(container, null, false)
	var grass := world_node.get_node_or_null("GrassField") as GrassField
	_assert(grass != null and grass.total_instances > 1000, "GrassField populated across world (%d tufts)" % (grass.total_instances if grass != null else 0))
	grass.update_visibility(Vector3.ZERO)
	var vis_origin := grass.get_visible_chunk_count()
	var total_chunks := grass.get_total_chunk_count()
	_assert(vis_origin > 0 and vis_origin < total_chunks / 2, "GrassField culls distant chunks (%d/%d visible at origin)" % [vis_origin, total_chunks])
	grass.update_visibility(Vector3(WorldDefinition.WORLD_RADIUS - 0.5, 0.0, 0.0))
	var vis_corner := grass.get_visible_chunk_count()
	_assert(vis_corner > 0 and vis_corner < vis_origin, "GrassField updates visible chunks as player moves (%d visible at the circular edge)" % vis_corner)
	container.queue_free()

	print("=== Art Overhaul Verification: %d passed, %d failed ===" % [passed, failed])
	quit(0 if failed == 0 else 1)
	return true
