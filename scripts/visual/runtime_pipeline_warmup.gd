extends RefCounted

const TreasureChest := preload("res://scripts/world/treasure_chest.gd")
const WorldHPBar := preload("res://scripts/visual/world_hp_bar.gd")
const GroundTelegraph := preload("res://scripts/visual/ground_telegraph.gd")

# Render real material/mesh combinations in the gameplay viewport. Resource
# loading alone does not submit a draw or compile its D3D12 pipeline.
static func prepare(parent: Node3D, origin: Vector3, beacons: LootBeaconController,
		outline_mask_viewport: SubViewport, lab_only := false) -> void:
	if DisplayServer.get_name() == "headless" or not is_instance_valid(parent):
		return
	var rig := Node3D.new()
	rig.name = "ShaderPrewarmRig"
	parent.add_child(rig)
	rig.global_position = origin + Vector3.UP * 0.45
	if lab_only:
		# Ctrl is available before the first expedition. Keep its sample subpixel.
		rig.scale = Vector3.ONE * 0.001
	beacons.prewarm_visuals(rig)
	if not lab_only:
		var marker := GroundTelegraph.new(rig, 0.25)
		marker.place(null, rig.global_position)
		marker.paint(Color(1, 0.4, 0.1, 0.5), Color(1, 0.3, 0.1, 0.2), 0.5)
		_add_world_visuals(rig, outline_mask_viewport)
		TreasureChest.prewarm_loot_visuals(rig)
		HarvestableProp.HangingPackFX.attach(rig)
		WaystoneLantern.prewarm_visuals(rig)
		OldTent.prewarm_visuals(rig)
		for id in ResourceNode.MagicResourceArt.OUTER_MODELS:
			ResourceNode.MagicResourceArt.build_outer(rig, id).scale = Vector3.ONE * 0.02
		var altar := preload("res://scripts/world/experimental_altar.gd").build_visual()
		altar.scale = Vector3.ONE * 0.02
		rig.add_child(altar)
		var pack := ItemMeshBuilder.build_item_visual("old_backpack", 0.02)
		rig.add_child(pack)
		for source: MeshInstance3D in [altar, pack.find_child("Satchel", true, false)]:
			var remnant := MeshInstance3D.new()
			remnant.mesh = source.mesh
			remnant.material_override = TreasureChest.Dissolve.surface(source)
			rig.add_child(remnant)
			remnant.global_transform = source.global_transform
		rig.add_child(ItemMeshBuilder.build_item_visual("distiller", 0.04, true))
	# Keep the previews alive across render submission, then remove them
	# before the loading overlay is hidden.
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	if is_instance_valid(rig):
		rig.hide()
		rig.queue_free()


static func _add_world_visuals(rig: Node3D, outline_mask_viewport: SubViewport) -> void:
	# 1. Prewarm felled tree stump + upper trunk/canopy (wood_rings_cut + bark + foliage + shadow pass)
	var vcount := StylizedTreeLibrary.get_variant_count()
	for v in range(vcount):
		var parts := StylizedTreeLibrary.create_felled_tree_parts(
			v, 1.0, Color(0.42, 0.76, 0.42), Color(0.68, 0.88, 0.44)
		)
		var stump_mi := parts.get("stump_mi", null) as MeshInstance3D
		var upper_mi := parts.get("upper_mi", null) as MeshInstance3D
		if stump_mi != null:
			stump_mi.scale = Vector3.ONE * 0.02
			stump_mi.extra_cull_margin = 100.0
			rig.add_child(stump_mi)
		if upper_mi != null:
			upper_mi.scale = Vector3.ONE * 0.02
			upper_mi.extra_cull_margin = 100.0
			rig.add_child(upper_mi)

	# 2. Prewarm WorldHPBar overhead HP bar shader
	var hp_quad := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(0.05, 0.05)
	hp_quad.mesh = qm
	hp_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hp_quad.material_override = WorldHPBar.create_material()
	hp_quad.extra_cull_margin = 100.0
	rig.add_child(hp_quad)

	# 3. Prewarm HarvestableProp shared falling leaf shader, WorldParticles harvest_chips &
	#    impact_dust MultiMesh pipelines, unshaded alpha FX, and item cel shaders.
	var leaf_mi := MeshInstance3D.new()
	leaf_mi.mesh = HarvestableProp.get_leaf_quad_mesh()
	leaf_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	leaf_mi.material_override = HarvestableProp.get_shared_leaf_material()
	leaf_mi.set_instance_shader_parameter("leaf_tint", Color(0.45, 0.78, 0.42, 0.85))
	leaf_mi.scale = Vector3.ONE * 0.02
	leaf_mi.extra_cull_margin = 100.0
	rig.add_child(leaf_mi)

	var chip_box := BoxMesh.new()
	chip_box.size = Vector3.ONE * 0.02
	var chip_mat := StandardMaterial3D.new()
	chip_mat.vertex_color_use_as_albedo = true
	chip_mat.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
	chip_mat.roughness = 1.0
	chip_box.material = chip_mat
	var chip_mm := MultiMesh.new()
	chip_mm.transform_format = MultiMesh.TRANSFORM_3D
	chip_mm.use_colors = true
	chip_mm.mesh = chip_box
	chip_mm.instance_count = 1
	chip_mm.visible_instance_count = 1
	chip_mm.set_instance_transform(0, Transform3D.IDENTITY)
	chip_mm.set_instance_color(0, Color(0.65, 0.48, 0.30, 1.0))
	var chip_mmi := MultiMeshInstance3D.new()
	chip_mmi.multimesh = chip_mm
	chip_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	chip_mmi.extra_cull_margin = 100.0
	rig.add_child(chip_mmi)

	var dust_sh := load("res://shaders/impact_dust.gdshader") as Shader
	if dust_sh != null:
		var dust_quad := QuadMesh.new()
		dust_quad.size = Vector2(0.02, 0.02)
		var dust_mat := ShaderMaterial.new()
		dust_mat.shader = dust_sh
		dust_quad.material = dust_mat
		var dust_mm := MultiMesh.new()
		dust_mm.transform_format = MultiMesh.TRANSFORM_3D
		dust_mm.use_colors = true
		dust_mm.use_custom_data = true
		dust_mm.mesh = dust_quad
		dust_mm.instance_count = 1
		dust_mm.visible_instance_count = 1
		dust_mm.set_instance_transform(0, Transform3D.IDENTITY)
		dust_mm.set_instance_color(0, Color(0.80, 0.75, 0.65, 1.0))
		dust_mm.set_instance_custom_data(0, Color(0.25, 0.5, 0.0, 0.0))
		var dust_mmi := MultiMeshInstance3D.new()
		dust_mmi.multimesh = dust_mm
		dust_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		dust_mmi.extra_cull_margin = 100.0
		rig.add_child(dust_mmi)

	var fx_quad := MeshInstance3D.new()
	fx_quad.mesh = qm
	fx_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var fx_mat := StandardMaterial3D.new()
	fx_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fx_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	fx_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fx_mat.albedo_color = Color(0.5, 0.78, 0.42, 0.5)
	fx_quad.material_override = fx_mat
	fx_quad.extra_cull_margin = 100.0
	rig.add_child(fx_quad)

	for item_mat in [
		ItemMeshBuilder.make_toon_material(Color(0.8, 0.8, 0.8)),
		ItemMeshBuilder.make_toon_alpha_material(Color(0.75, 0.92, 1.0, 0.45)),
	]:
		var imi := MeshInstance3D.new()
		imi.mesh = qm
		imi.material_override = item_mat
		imi.extra_cull_margin = 100.0
		rig.add_child(imi)

	# 4. Prewarm Layer 20 silhouette outline shaders on OutlineMaskViewport
	if outline_mask_viewport != null and is_instance_valid(outline_mask_viewport):
		var out_sh := load("res://shaders/white_outline.gdshader") as Shader
		var out_fol_sh := load("res://shaders/white_outline_foliage.gdshader") as Shader
		for sh in [out_sh, out_fol_sh]:
			if sh == null:
				continue
			var omi := MeshInstance3D.new()
			omi.mesh = qm
			omi.layers = 1 << 19
			omi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var omat := ShaderMaterial.new()
			omat.shader = sh
			omat.render_priority = 60
			omi.material_override = omat
			omi.extra_cull_margin = 100.0
			rig.add_child(omi)
		outline_mask_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
