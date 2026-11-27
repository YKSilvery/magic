class_name PhysicalItem
extends RigidBody3D

signal durability_destroyed(item_id: String, count: int)

var item_id: String = ""
var count: int = 1
var durability: float = 100.0
var contents: Dictionary = {}
var is_claimed: bool = false

var _mesh_instance: MeshInstance3D
var _collision_shape: CollisionShape3D
var _visual_root: Node3D
var _hp_bar_mesh: MeshInstance3D = null
var _hp_bar_mat: ShaderMaterial = null
var _base_half_extents: Vector3 = Vector3(0.2, 0.2, 0.2)
var _vis_base_local_pos: Vector3 = Vector3.ZERO
var _dirt_visual_offset: float = 0.0
var _world_ctrl_cache: WorldController = null

static var _hp_bar_shader: Shader = null

const HP_BAR_FILL_COLOR := Color(0.98, 0.99, 1.0, 1.0)
const HP_BAR_TRACK_COLOR := Color(0.08, 0.10, 0.12, 0.35)
const HP_BAR_SHADOW_COLOR := Color(0.0, 0.0, 0.0, 0.58)

const HP_BAR_SHADER_CODE := """
shader_type spatial;
render_mode unshaded, depth_test_disabled, cull_disabled;

uniform float ratio : hint_range(0.0, 1.0) = 1.0;
uniform vec4 fill_color : source_color = vec4(0.98, 0.99, 1.0, 1.0);
uniform vec4 track_color : source_color = vec4(0.08, 0.10, 0.12, 0.35);
uniform vec4 shadow_color : source_color = vec4(0.0, 0.0, 0.0, 0.58);

void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(
		MAIN_CAM_INV_VIEW_MATRIX[0],
		MAIN_CAM_INV_VIEW_MATRIX[1],
		MAIN_CAM_INV_VIEW_MATRIX[2],
		MODEL_MATRIX[3]
	);
}

void fragment() {
	vec2 uv = UV;
	vec2 bar_min = vec2(0.0, 0.0);
	vec2 bar_max = vec2(0.96, 0.62);
	vec2 sh_min = vec2(0.03, 0.28);
	vec2 sh_max = vec2(0.99, 0.90);

	bool in_bar = (uv.x >= bar_min.x && uv.x <= bar_max.x && uv.y >= bar_min.y && uv.y <= bar_max.y);
	if (in_bar) {
		float inner_x = (uv.x - bar_min.x) / (bar_max.x - bar_min.x);
		if (inner_x <= ratio) {
			ALBEDO = fill_color.rgb;
			ALPHA = fill_color.a;
		} else {
			ALBEDO = track_color.rgb;
			ALPHA = track_color.a;
		}
	} else {
		bool in_shadow = (uv.x >= sh_min.x && uv.x <= sh_max.x && uv.y >= sh_min.y && uv.y <= sh_max.y);
		if (in_shadow) {
			ALBEDO = shadow_color.rgb;
			ALPHA = shadow_color.a;
		} else {
			discard;
		}
	}
}
"""

func setup_from_instance(inst: ItemInstance) -> void:
	item_id = inst.item_id
	count = inst.count
	durability = inst.durability
	contents = inst.contents.duplicate(true)
	_build_visuals_and_physics()

func setup_raw(p_item_id: String, p_count: int, p_durability: float = 100.0) -> void:
	item_id = p_item_id
	count = maxi(p_count, 1)
	durability = clampf(p_durability, 0.0, 100.0)
	contents = {}
	_build_visuals_and_physics()

func to_item_instance() -> ItemInstance:
	return ItemInstance.new(item_id, count, durability, contents)

func get_def() -> ItemDefinition:
	return ItemDatabase.get_item(item_id)

func get_total_mass() -> float:
	var def := get_def()
	var base_m := (def.mass_kg * float(count)) if def != null else 0.5
	for cid in contents.keys():
		var cdef := ItemDatabase.get_item(String(cid))
		if cdef != null:
			base_m += cdef.mass_kg * float(contents[cid])
	return base_m

func get_total_volume() -> float:
	var def := get_def()
	return (def.volume_units * float(count)) if def != null else 0.5

func get_world_aabb() -> AABB:
	var half := _base_half_extents
	var center := global_position
	return AABB(center - half, half * 2.0)

func update_count(new_count: int) -> void:
	count = new_count
	if count <= 0:
		is_claimed = true
		queue_free()
		return
	_refresh_scale_and_mass()

func apply_durability_decay(amount: float) -> void:
	if is_claimed or amount <= 0.0:
		return
	durability = maxf(0.0, durability - amount)
	_update_hp_bar_visual()
	if durability <= 0.001:
		is_claimed = true
		durability_destroyed.emit(item_id, count)
		queue_free()

func consume_craft_durability(amount: float) -> bool:
	if is_claimed or amount <= 0.0:
		return false
	durability = maxf(0.0, durability - amount)
	_update_hp_bar_visual()
	if durability <= 0.001:
		_spawn_break_debris()
		is_claimed = true
		durability_destroyed.emit(item_id, count)
		queue_free()
		return true
	return false

func _update_hp_bar_visual() -> void:
	if _hp_bar_mesh == null or not is_instance_valid(_hp_bar_mesh):
		return
	_hp_bar_mesh.visible = (durability < 99.9 and durability > 0.001)
	if _hp_bar_mat != null:
		_hp_bar_mat.set_shader_parameter("ratio", clampf(durability / 100.0, 0.0, 1.0))

func _build_hp_bar() -> void:
	if _hp_bar_mesh == null or not is_instance_valid(_hp_bar_mesh):
		var existing := get_node_or_null("HPBar3D") as MeshInstance3D
		if existing != null:
			_hp_bar_mesh = existing
		else:
			_hp_bar_mesh = MeshInstance3D.new()
			_hp_bar_mesh.name = "HPBar3D"
			add_child(_hp_bar_mesh)
	_hp_bar_mesh.position = Vector3(0.0, _base_half_extents.y * 2.0 + 0.45, 0.0)
	_hp_bar_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var q := QuadMesh.new()
	q.size = Vector2(1.04, 0.12)
	_hp_bar_mesh.mesh = q
	if _hp_bar_shader == null:
		_hp_bar_shader = Shader.new()
		_hp_bar_shader.code = HP_BAR_SHADER_CODE
	_hp_bar_mat = ShaderMaterial.new()
	_hp_bar_mat.shader = _hp_bar_shader
	_hp_bar_mat.set_shader_parameter("ratio", clampf(durability / 100.0, 0.0, 1.0))
	_hp_bar_mat.set_shader_parameter("fill_color", HP_BAR_FILL_COLOR)
	_hp_bar_mat.set_shader_parameter("track_color", HP_BAR_TRACK_COLOR)
	_hp_bar_mat.set_shader_parameter("shadow_color", HP_BAR_SHADOW_COLOR)
	_hp_bar_mesh.material_override = _hp_bar_mat
	_hp_bar_mesh.visible = (durability < 99.9)

func _spawn_break_debris() -> void:
	var parent := get_parent()
	if parent == null or not is_inside_tree():
		return
	var def := get_def()
	var base_col := def.color if def != null else Color(0.58, 0.42, 0.28)
	var origin := global_position + Vector3(0.0, _base_half_extents.y, 0.0)
	for i in range(10):
		var chunk := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(
			randf_range(0.09, 0.22),
			randf_range(0.06, 0.14),
			randf_range(0.09, 0.22)
		)
		chunk.mesh = bm
		var cmat := StandardMaterial3D.new()
		cmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		cmat.albedo_color = base_col.lightened(randf_range(-0.15, 0.15))
		cmat.roughness = 0.85
		chunk.material_override = cmat
		parent.add_child(chunk)
		chunk.global_position = origin + Vector3(
			randf_range(-0.25, 0.25),
			randf_range(-0.1, 0.25),
			randf_range(-0.25, 0.25)
		)
		chunk.rotation = Vector3(randf_range(0.0, TAU), randf_range(0.0, TAU), randf_range(0.0, TAU))
		var ang := (float(i) / 10.0) * TAU + randf_range(-0.25, 0.25)
		var dist := randf_range(0.85, 1.85)
		var end_pos := origin + Vector3(cos(ang) * dist, randf_range(0.25, 1.05), sin(ang) * dist)
		var end_rot := chunk.rotation + Vector3(randf_range(-6.0, 6.0), randf_range(-6.0, 6.0), randf_range(-6.0, 6.0))
		var dur := randf_range(0.42, 0.65)
		var tw := chunk.create_tween()
		tw.set_parallel(true)
		tw.tween_property(chunk, "global_position", end_pos, dur).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.tween_property(chunk, "rotation", end_rot, dur)
		tw.tween_property(chunk, "scale", Vector3.ONE * 0.15, dur).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_property(cmat, "albedo_color:a", 0.0, dur).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.chain().tween_callback(chunk.queue_free)

func get_interact_prompt() -> String:
	var def := get_def()
	var nm := def.display_name if def != null else item_id
	if def != null and not def.can_pick_up:
		if item_id == "simple_workbench":
			return "使用 %s" % nm
		return "%s（不可拾取）" % nm
	return "拾取 %s ×%d" % [nm, count]

func get_hover_info(detailed: bool, cargo_status: String = "") -> Dictionary:
	var def := get_def()
	var nm := def.display_name if def != null else item_id
	var accent := def.color if def != null else Color.WHITE
	var dur_lbl := def.get_durability_label() if def != null else "耐久"
	if def != null and not def.can_pick_up:
		if not detailed:
			return {
				"title": "%s" % nm,
				"body": "%s | %s %d%%" % [("左键制作（不可拾取）" if item_id == "simple_workbench" else "不可拾取"), dur_lbl, int(round(durability))],
				"accent": accent,
			}
		var station_lines := [
			"%s：%.1f%%" % [dur_lbl, durability],
			"属性：不可拾取（固定放置于地面）",
			"总质量：%.2f kg" % get_total_mass(),
			"说明：%s" % def.description,
		]
		if not cargo_status.is_empty():
			station_lines.append("飞船判定：%s" % cargo_status)
		return {"title": "%s" % nm, "body": "\n".join(station_lines), "accent": accent}
	var content_str := ""
	if def != null and def.is_container:
		var tmp := to_item_instance()
		content_str = " | 盛装：%s" % tmp.get_contents_summary()
	if not detailed:
		return {
			"title": "%s ×%d" % [nm, count],
			"body": "左键吸收 | %s %d%%%s" % [dur_lbl, int(round(durability)), content_str],
			"accent": accent,
		}
	var lines := [
		"数量：%d | %s：%d%%" % [count, dur_lbl, int(round(durability))],
		"总质量：%.2f kg" % get_total_mass(),
	]
	if def != null and def.is_container:
		var tmp2 := to_item_instance()
		lines.append("容器内容 (%.1f / %.1f)：%s" % [tmp2.get_contents_total_units(), def.container_capacity, tmp2.get_contents_summary()])
	if def != null:
		lines.append("说明：%s" % def.description)
	if not cargo_status.is_empty():
		lines.append("飞船判定：%s" % cargo_status)
	return {"title": "%s ×%d（物理物品）" % [nm, count], "body": "\n".join(lines), "accent": accent}

func _build_visuals_and_physics() -> void:
	add_to_group("physical_items")
	add_to_group("interactables")
	collision_layer = (1 << 3) | (1 << 4)
	collision_mask = (1 << 0) | (1 << 1) | (1 << 2) | (1 << 3)
	can_sleep = true
	linear_damp = 0.6
	angular_damp = 1.2
	continuous_cd = true

	var mat := PhysicsMaterial.new()
	mat.friction = 0.75
	mat.bounce = 0.12
	physics_material_override = mat

	_mesh_instance = get_node_or_null("MeshInstance3D") as MeshInstance3D
	if _mesh_instance == null:
		_mesh_instance = MeshInstance3D.new()
		_mesh_instance.name = "MeshInstance3D"
		add_child(_mesh_instance)

	_collision_shape = get_node_or_null("CollisionShape3D") as CollisionShape3D
	if _collision_shape == null:
		_collision_shape = CollisionShape3D.new()
		_collision_shape.name = "CollisionShape3D"
		add_child(_collision_shape)

	_refresh_scale_and_mass()

	var def := get_def()
	if def != null and not def.can_pick_up:
		lock_rotation = true
		mass = 12.0
		_build_hp_bar()
		_update_hp_bar_visual()

func _refresh_scale_and_mass() -> void:
	var def := get_def()
	if def == null:
		return
	var total_vol := maxf(0.15, get_total_volume())
	var s := clampf(pow(total_vol, 1.0 / 3.0) * 0.65, 0.28, 1.25)
	mass = clampf(get_total_mass(), 0.1, 200.0)

	var vis_scale := clampf(s * 2.1, 0.88, 2.55)
	_mesh_instance.mesh = null
	var old_vis := get_node_or_null("RichItemVisual")
	if old_vis != null:
		old_vis.queue_free()
	var vis := ItemMeshBuilder.build_item_visual(item_id, vis_scale)
	vis.name = "RichItemVisual"

	# Compute exact visual bounds so CollisionShape3D bottom sits flush with visual bottom
	# (eliminates floating items & detached shadows regardless of item shape or tumble orientation).
	var vis_aabb := ItemMeshBuilder.compute_local_aabb(vis, true)
	var vis_size := vis_aabb.size if vis_aabb.size != Vector3.ZERO else Vector3(s, s, s)
	var col_w := maxf(vis_size.x, 0.12)
	var col_h := maxf(vis_size.y, 0.10)
	var col_d := maxf(vis_size.z, 0.12)
	var col_r := maxf(maxf(col_w, col_d) * 0.5, 0.07)

	var shape: Shape3D
	match def.shape_type:
		"cylinder", "bottle":
			var cs := CylinderShape3D.new()
			cs.radius = col_r
			cs.height = col_h
			cs.margin = 0.004
			shape = cs
			_base_half_extents = Vector3(cs.radius, cs.height * 0.5, cs.radius)
		"sphere":
			var sr := maxf(col_h * 0.5, 0.07)
			var ss := SphereShape3D.new()
			ss.radius = sr
			ss.margin = 0.004
			shape = ss
			_base_half_extents = Vector3(sr, sr, sr)
		_:
			var bs := BoxShape3D.new()
			bs.size = Vector3(col_w, col_h, col_d)
			bs.margin = 0.004
			shape = bs
			_base_half_extents = bs.size * 0.5

	var vis_center_x := vis_aabb.position.x + vis_aabb.size.x * 0.5
	var vis_center_z := vis_aabb.position.z + vis_aabb.size.z * 0.5
	_vis_base_local_pos = Vector3(-vis_center_x, -_base_half_extents.y - vis_aabb.position.y, -vis_center_z)
	_dirt_visual_offset = 0.0
	vis.position = _vis_base_local_pos
	_visual_root = vis
	add_child(vis)
	_collision_shape.shape = shape


func _physics_process(delta: float) -> void:
	if _visual_root == null or not is_instance_valid(_visual_root):
		return
	var target_offset := _compute_dirt_ground_offset()
	if sleeping and absf(_dirt_visual_offset - target_offset) < 0.0005:
		return
	var blend := clampf(delta * 16.0, 0.0, 1.0)
	_dirt_visual_offset = lerpf(_dirt_visual_offset, target_offset, blend)
	if absf(_dirt_visual_offset - target_offset) < 0.0005:
		_dirt_visual_offset = target_offset
	var local_down := global_transform.basis.inverse() * Vector3(0.0, _dirt_visual_offset, 0.0)
	_visual_root.position = _vis_base_local_pos + local_down


func _compute_dirt_ground_offset() -> float:
	if not is_inside_tree():
		return 0.0
	var gp := global_position
	# Inside ship interior or on doorway ramp: rests on solid metal floor/ramp (no dirt recess)
	if absf(gp.x) < 4.35 and absf(gp.z) < 4.35:
		return 0.0
	if absf(gp.x) < 1.85 and gp.z >= 2.5 and gp.z <= 5.2:
		return 0.0
	# Only recess when grounded / nearly resting (don't shift mid-air tossed items)
	if not sleeping and absf(linear_velocity.y) > 0.85:
		return 0.0
	var wc := _get_world_controller()
	if wc == null:
		return 0.0
	if wc.get_turf_at(gp) == TurfMap.TurfType.DIRT:
		return -wc.get_grass_step_height()
	return 0.0


func _get_world_controller() -> WorldController:
	if _world_ctrl_cache != null and is_instance_valid(_world_ctrl_cache):
		return _world_ctrl_cache
	if not is_inside_tree():
		return null
	var nodes := get_tree().get_nodes_in_group("world_controller")
	if not nodes.is_empty() and nodes[0] is WorldController:
		_world_ctrl_cache = nodes[0] as WorldController
		return _world_ctrl_cache
	return null
