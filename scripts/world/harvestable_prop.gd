class_name HarvestableProp
extends "res://scripts/world/world_fixture.gd"

signal depleted(prop: HarvestableProp)
signal tree_felled(prop: HarvestableProp, fall_dir: Vector3, fallen_log: FallenTreeLog)

const ShakeFXScript := preload("res://scripts/visual/shake_fx.gd")
const HangingPackFX := preload("res://scripts/visual/hanging_pack_fx.gd")
const WorldHPBar := preload("res://scripts/visual/world_hp_bar.gd")
const WorldStimulus := preload("res://scripts/core/world_stimulus.gd")

@export var prop_kind: String = "tree" # "tree" or "rock"
@export var prop_height: float = 5.5
@export var leaf_color: Color = Color(0.38, 0.76, 0.42)
@export var leaf_tip_color: Color = Color(0.68, 0.88, 0.44)

var guaranteed_branch := false
var hanging_backpack: Node3D
var _backpack_shape: CollisionShape3D
var unstable := false
var max_hp: float = 80.0
var current_hp: float = 80.0
var is_depleted: bool = false
var interact_radius_bonus: float = 0.0

var _mesh_root: Node3D = null
var _hp_bar_mesh: MeshInstance3D = null
var _hp_bar_mat: ShaderMaterial = null
var _leaf_fx_root: Node3D = null
var _active_leaves: Array[Dictionary] = []

var _shake_fx: RefCounted = null
var _shake_was_active: bool = false

static var _hp_bar_shader: Shader = null
static var _leaf_quad_mesh: QuadMesh = null
static var _leaf_shader: Shader = null
static var _leaf_material: ShaderMaterial = null

const LEAF_SHADER_CODE := """
shader_type spatial;
render_mode diffuse_toon, cull_disabled;

instance uniform vec4 leaf_tint : source_color = vec4(0.38, 0.76, 0.42, 1.0);

void fragment() {
	ALBEDO = leaf_tint.rgb;
	ROUGHNESS = 0.95;
	ALPHA = leaf_tint.a;
}
"""

static func get_leaf_quad_mesh() -> QuadMesh:
	if _leaf_quad_mesh == null:
		_leaf_quad_mesh = QuadMesh.new()
		_leaf_quad_mesh.size = Vector2(0.16, 0.11)
	return _leaf_quad_mesh

static func get_shared_leaf_material() -> ShaderMaterial:
	if _leaf_shader == null:
		_leaf_shader = Shader.new()
		_leaf_shader.code = LEAF_SHADER_CODE
	if _leaf_material == null:
		_leaf_material = ShaderMaterial.new()
		_leaf_material.shader = _leaf_shader
	return _leaf_material

const HP_BAR_FILL_COLOR := WorldHPBar.FILL_COLOR
const HP_BAR_TRACK_COLOR := WorldHPBar.TRACK_COLOR
const HP_BAR_SHADOW_COLOR := WorldHPBar.SHADOW_COLOR

func _ready() -> void:
	_ensure_mesh_root()
	_build_hp_bar()
	if not is_in_group("harvestable_props"):
		add_to_group("harvestable_props")
	if not is_depleted and not is_in_group("interactables"):
		add_to_group("interactables")
	if not has_meta("interact_type"):
		set_meta("interact_type", "world_prop")
	if not has_meta("interact_radius_bonus"):
		set_meta("interact_radius_bonus", interact_radius_bonus)

func _ensure_mesh_root() -> Node3D:
	if _mesh_root == null or not is_instance_valid(_mesh_root):
		var existing := get_node_or_null("MeshRoot") as Node3D
		if existing != null:
			_mesh_root = existing
		else:
			_mesh_root = Node3D.new()
			_mesh_root.name = "MeshRoot"
			add_child(_mesh_root)
	return _mesh_root

func attach_visual_mesh(mi: MeshInstance3D) -> void:
	if mi == null:
		return
	var root := _ensure_mesh_root()
	if mi.get_parent() != null and mi.get_parent() != root:
		mi.get_parent().remove_child(mi)
	if mi.get_parent() != root:
		root.add_child(mi)

func setup_prop(
	p_kind: String,
	p_height: float,
	p_radius_bonus: float = 0.0,
	p_leaf_color: Color = Color(0.38, 0.76, 0.42),
	p_leaf_tip: Color = Color(0.68, 0.88, 0.44)
) -> void:
	prop_kind = p_kind
	prop_height = maxf(p_height, 0.5)
	interact_radius_bonus = maxf(p_radius_bonus, 0.0)
	leaf_color = p_leaf_color
	leaf_tip_color = p_leaf_tip
	max_hp = 80.0
	current_hp = 80.0
	is_depleted = false

	if not is_in_group("interactables"):
		add_to_group("interactables")
	set_meta("interact_type", "world_prop")
	set_meta("interact_radius_bonus", interact_radius_bonus)

	_ensure_mesh_root()
	_build_hp_bar()

func hang_backpack(yaw: float) -> void:
	if prop_kind != "tree" or hanging_backpack != null or is_in_group("backpack_trees"):
		return
	add_to_group("backpack_trees")
	var branch := Node3D.new()
	branch.rotation.y = yaw
	branch.position.y = clampf(prop_height * 0.38, 1.9, 2.6)
	_ensure_mesh_root().add_child(branch)
	var bark := ItemMeshBuilder.make_toon_material(Color("#805c40"))
	ItemMeshBuilder._rod(branch, Vector3(0, -0.31, 0), Vector3(0, 0.02, 0.83), 0.105, 0.048, bark)
	ItemMeshBuilder._rod(branch, Vector3(0, 0.02, 0.83), Vector3(0.03, 0.18, 0.91), 0.05, 0.021, bark)
	hanging_backpack = ItemMeshBuilder.build_world_visual("old_backpack")
	branch.add_child(hanging_backpack)
	# Top of the branch passes through the inside of the strap, 0.832 m above the base.
	hanging_backpack.position = Vector3(0, 0.04 - 0.832, 0.74)
	HangingPackFX.attach(hanging_backpack)
	# The pouch protrudes past the trunk. Clicking it still targets the supporting tree.
	var box := BoxShape3D.new()
	box.size = Vector3(0.54, 0.46, 0.315)
	_backpack_shape = CollisionShape3D.new()
	_backpack_shape.shape = box
	_backpack_shape.transform = _mesh_root.transform * branch.transform * hanging_backpack.transform.translated_local(Vector3.UP * 0.23)
	add_child(_backpack_shape)

func release_backpack(spawn: bool) -> void:
	if hanging_backpack == null:
		return
	var pose := hanging_backpack.global_transform
	hanging_backpack.hide()
	hanging_backpack.queue_free()
	hanging_backpack = null
	_backpack_shape.disabled = true
	_backpack_shape.queue_free()
	_backpack_shape = null
	# The host replicates the loose body. Replaying a cut only removes the hanging model.
	if not spawn or not is_inside_tree() or not multiplayer.is_server():
		return
	var world := get_tree().get_first_node_in_group("world_controller") as WorldController
	if world == null:
		return
	var body := PhysicalItem.new()
	world.get_world_items_parent().add_child(body)
	body.setup_raw("old_backpack", 1)
	body.place_at_visual_transform(pose)
	get_tree().call_group("shared_items", "notify_spawn_burst")

func make_unstable() -> void:
	if prop_kind != "tree" or unstable:
		return
	unstable = true
	_mesh_root.rotation.z = 0.055
	# Exposed root splinters mark the weak side of an otherwise ordinary trunk.
	var bark := ItemMeshBuilder.make_toon_material(Color("#81634c"))
	for i in 3:
		var splinter := BoxMesh.new()
		splinter.size = Vector3(0.09, prop_height * 0.12, 0.10)
		var chip := MeshInstance3D.new()
		chip.mesh = splinter
		chip.material_override = bark
		chip.position = Vector3((i - 1) * 0.12, prop_height * 0.09, 0.22)
		chip.rotation.z = (i - 1) * 0.39
		_mesh_root.add_child(chip)

func _build_hp_bar() -> void:
	var bar := WorldHPBar.attach(self, Vector3(0.0, minf(prop_height + 0.55, 5.2), 0.0))
	_hp_bar_mesh = bar.mesh
	_hp_bar_mat = bar.material
	if is_depleted or current_hp >= max_hp - 0.001:
		_hp_bar_mesh.visible = false

func is_interactable() -> bool:
	return not is_depleted and not is_collapsed_disabled

func _on_collapse_changed() -> void:
	if is_collapsed_disabled and _hp_bar_mesh != null and is_instance_valid(_hp_bar_mesh):
		_hp_bar_mesh.visible = false

func get_hover_info(detailed: bool) -> Dictionary:
	if is_collapsed_disabled:
		var cname := "树桩" if prop_kind == "stump" else ("树木" if prop_kind == "tree" else "岩石")
		return {
			"title": cname,
			"body": "已被空间褪色覆盖，无法交互。",
			"accent": Color(0.58, 0.56, 0.66),
		}
	if prop_kind == "stump":
		var stump_body := "被砍断后残留的树桩，截面上留有清晰的年轮。"
		if detailed:
			stump_body += "\n木质已渐趋干裂，根系仍深深抓附于泥土之中。"
		return {
			"title": "树桩",
			"body": stump_body,
			"accent": Color(0.68, 0.54, 0.38),
		}
	if prop_kind == "tree":
		var body := "主手装备能劈砍的工具即可砍伐。"
		if hanging_backpack != null:
			body += "\n树枝上挂着一只旧背包。"
		if detailed:
			body += "\n纹理疏松的林地乔木，枝冠间蕴含着蓬勃生机与古老枝脉。"
			if guaranteed_branch:
				body += "\n细看之下，枝梢间似有一截形态尤为匀称的枝条。"
			body += "\n树干倾倒后仍可继续劈开。"
		return {"title": "树木", "body": body, "accent": Color(0.45, 0.86, 0.48)}
	var body := "使用镐敲碎。"
	if detailed and not is_depleted:
		body += "\n结构致密坚硬的天然岩块，表层风化粗糙，需借重击方能震裂。"
	return {"title": "岩石", "body": body, "accent": Color(0.76, 0.78, 0.82)}


func trigger_hit_shake(intensity: float = 0.14, duration: float = 0.28, hit_dir: Vector3 = Vector3.ZERO) -> void:
	set_process(true)
	if _shake_fx == null:
		_shake_fx = ShakeFXScript.new()
	var dir_2d := Vector2(hit_dir.x, hit_dir.z)
	if dir_2d.length_squared() > 0.0001:
		dir_2d = dir_2d.normalized()
	else:
		dir_2d = Vector2.ZERO
	_shake_fx.call("add_impulse", intensity, duration, 26.0, 1.8, dir_2d)
	_shake_was_active = true

func get_active_leaf_count() -> int:
	return _active_leaves.size()

func _spawn_falling_leaves(count: int = 12) -> void:
	set_process(true)
	if count <= 0:
		return
	if _leaf_fx_root == null or not is_instance_valid(_leaf_fx_root):
		_leaf_fx_root = Node3D.new()
		_leaf_fx_root.name = "LeafFXRoot"
		add_child(_leaf_fx_root)
	var quad_mesh := get_leaf_quad_mesh()
	var shared_mat := get_shared_leaf_material()

	for _i in range(count):
		var mi := MeshInstance3D.new()
		mi.mesh = quad_mesh
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.material_override = shared_mat

		var tint := leaf_color.lerp(leaf_tip_color, randf())
		tint.a = 1.0
		mi.set_instance_shader_parameter("leaf_tint", tint)

		var ang := randf_range(0.0, TAU)
		var r := randf_range(0.45, 1.85)
		var start_y := prop_height * randf_range(0.58, 0.88)
		mi.position = Vector3(cos(ang) * r, start_y, sin(ang) * r)
		mi.rotation = Vector3(
			randf_range(0.0, TAU),
			randf_range(0.0, TAU),
			randf_range(0.0, TAU)
		)
		_leaf_fx_root.add_child(mi)

		_active_leaves.append({
			"node": mi,
			"tint": tint,
			"state": "falling",
			"age": 0.0,
			"vy": -randf_range(1.1, 2.0),
			"drift_x": cos(ang) * randf_range(0.12, 0.42),
			"drift_z": sin(ang) * randf_range(0.12, 0.42),
			"flutter_amp": randf_range(0.35, 0.85),
			"flutter_freq": randf_range(2.2, 4.4),
			"phase": randf_range(0.0, TAU),
			"spin": Vector3(
				randf_range(-2.6, 2.6),
				randf_range(-2.2, 2.2),
				randf_range(-2.6, 2.6)
			),
			"rest_time": randf_range(0.8, 1.5),
			"fade_time": 1.2,
			"landed_elapsed": 0.0,
		})

func _update_leaves(delta: float) -> void:
	if _active_leaves.is_empty():
		return
	var keep: Array[Dictionary] = []
	for leaf in _active_leaves:
		var mi: MeshInstance3D = leaf["node"] as MeshInstance3D
		if mi == null or not is_instance_valid(mi):
			continue
		var state := String(leaf["state"])
		if state == "falling":
			var age := float(leaf["age"]) + delta
			leaf["age"] = age
			var freq := float(leaf["flutter_freq"])
			var phase := float(leaf["phase"])
			var famp := float(leaf["flutter_amp"])
			var fx := sin(age * freq + phase) * famp
			var fz := cos(age * freq * 0.83 + phase * 1.3) * famp
			var pos := mi.position
			pos.x += (float(leaf["drift_x"]) + fx) * delta
			pos.z += (float(leaf["drift_z"]) + fz) * delta
			pos.y += float(leaf["vy"]) * delta
			if pos.y <= 0.04:
				pos.y = 0.03
				mi.position = pos
				mi.rotation = Vector3(-PI * 0.5, mi.rotation.y, 0.0)
				leaf["state"] = "landed"
				leaf["landed_elapsed"] = 0.0
			else:
				mi.position = pos
				var spin: Vector3 = leaf["spin"]
				mi.rotation += spin * delta
			keep.append(leaf)
		else:
			var elapsed := float(leaf["landed_elapsed"]) + delta
			leaf["landed_elapsed"] = elapsed
			var rest_t := float(leaf["rest_time"])
			var fade_t := float(leaf["fade_time"])
			if elapsed >= rest_t + fade_t:
				mi.queue_free()
				continue
			if elapsed > rest_t:
				var p := clampf((elapsed - rest_t) / maxf(fade_t, 0.001), 0.0, 1.0)
				var col: Color = leaf["tint"]
				col.a = 1.0 - p
				mi.set_instance_shader_parameter("leaf_tint", col)
				mi.scale = Vector3.ONE * lerpf(1.0, 0.72, p)
			keep.append(leaf)
	_active_leaves = keep

func _process(delta: float) -> void:
	if _shake_fx != null and _mesh_root != null and is_instance_valid(_mesh_root):
		if bool(_shake_fx.call("is_active")):
			var off: Vector2 = _shake_fx.call("update", delta)
			var tilt_scale := 0.35 if prop_kind == "tree" else 0.55
			_mesh_root.position = Vector3(off.x, 0.0, off.y)
			_mesh_root.rotation.x = off.y * tilt_scale
			_mesh_root.rotation.z = -off.x * tilt_scale
			_shake_was_active = true
		elif _shake_was_active:
			_mesh_root.position = Vector3.ZERO
			_mesh_root.rotation.x = 0.0
			_mesh_root.rotation.z = 0.0
			_shake_was_active = false

	_update_leaves(delta)
	if not _shake_was_active and _active_leaves.is_empty():
		set_process(false)

func get_interaction_responses(_context: Dictionary) -> Dictionary:
	if is_depleted or is_collapsed_disabled:
		return {}
	if prop_kind == "rock":
		return {"pick": 1.0}
	if prop_kind != "tree":
		return {}
	return {"cut": 1.0, "impact": 1.0, "pick": 1.0} if unstable else {"cut": 1.0}

func apply_tool_attack(damage: float, held_item: ItemInstance, hit_from: Vector3 = Vector3.ZERO) -> Dictionary:
	if is_depleted or is_collapsed_disabled:
		return {
			"hit": false,
			"damaged": false,
			"depleted": is_depleted,
			"dropped": 0,
			"item_id": "",
		}

	var result: Variant = InteractionResolver.strike(self, held_item, hit_from, damage)
	if result is Dictionary:
		return result
	if _hp_bar_mesh != null and is_instance_valid(_hp_bar_mesh):
		_hp_bar_mesh.visible = false
	return {
		"hit": true,
		"damaged": false,
		"depleted": false,
		"dropped": 0,
		"item_id": "",
		"prop_kind": prop_kind,
		"tool_wear": 0.0,
	}

func play_harvest_contact(hit_from: Vector3) -> void:
	var my_pos := global_position if is_inside_tree() else position
	trigger_hit_shake(0.14, 0.28, my_pos - hit_from)
	WorldStimulus.emit(WorldStimulus.SOUND, my_pos, 11.0, 0.9, 1.4, self)

	if prop_kind == "tree":
		_spawn_falling_leaves(12)

func apply_interaction(result: Dictionary, context: Dictionary) -> Dictionary:
	var hit_from: Vector3 = context.get("hit_from", Vector3.ZERO)
	play_harvest_contact(hit_from)
	var my_pos := global_position if is_inside_tree() else position
	if unstable:
		var actor := get_tree().get_first_node_in_group("player") as Node3D if is_inside_tree() else null
		return _fell_tree(my_pos, actor.global_position if is_instance_valid(actor) and not context.get("shared_harvest", false) else hit_from, result.has("cut"))
	var damage := float(result.pick) if prop_kind == "rock" else float(result.cut)
	if _hp_bar_mesh == null or not is_instance_valid(_hp_bar_mesh):
		_build_hp_bar()

	current_hp = maxf(0.0, current_hp - damage)
	_hp_bar_mesh.visible = true
	if _hp_bar_mat != null:
		_hp_bar_mat.set_shader_parameter("ratio", clampf(current_hp / maxf(max_hp, 1.0), 0.0, 1.0))

	if prop_kind == "rock":
		is_depleted = current_hp <= 0.001
		if is_depleted:
			notify_navigation_changed()
			collision_layer = 0
			hide()
			queue_free()
		return {"hit": true, "damaged": true, "depleted": is_depleted, "item_id": "mat_pebble",
			"dropped": GameConfig.roll_rock_pebbles() if is_depleted else 0,
			"tool_wear": 3.0, "prop_kind": "rock"}
	if current_hp <= 0.001:
		return _fell_tree(my_pos, hit_from, true)

	return {
		"hit": true,
		"damaged": true,
		"depleted": false,
		"dropped": 0,
		"item_id": "mat_wood",
		"prop_kind": prop_kind,
		"tool_wear": 5.0,
	}

func _fell_tree(my_pos: Vector3, hit_from: Vector3, cut: bool) -> Dictionary:
	var fall_dir := Vector3(my_pos.x - hit_from.x, 0.0, my_pos.z - hit_from.z)
	if unstable:
		fall_dir = -fall_dir
	if fall_dir.length_squared() < 0.0001:
		fall_dir = Vector3(1.0, 0.0, 0.0)
	else:
		fall_dir = fall_dir.normalized()

	var orig_yaw_deg := 0.0
	var has_meta := false
	var variant_idx := 0
	var target_height := prop_height
	var l_tint := leaf_color
	var lt_tint := leaf_tip_color
	var b_tint := Color(0.84, 0.72, 0.60, 1.0)

	var root := _ensure_mesh_root()
	for child in root.get_children():
		if child is MeshInstance3D:
			var mi := child as MeshInstance3D
			orig_yaw_deg = mi.rotation_degrees.y
			if mi.has_meta("tree_variant_idx"):
				has_meta = true
				variant_idx = int(mi.get_meta("tree_variant_idx"))
				target_height = float(mi.get_meta("tree_target_height", prop_height))
				l_tint = Color(mi.get_meta("tree_leaf_tint", leaf_color))
				lt_tint = Color(mi.get_meta("tree_leaf_tip_tint", leaf_tip_color))
				b_tint = Color(mi.get_meta("tree_bark_tint", b_tint))
			break

	var parts: Dictionary = {}
	if has_meta and StylizedTreeLibrary.get_variant_count() > 0:
		parts = StylizedTreeLibrary.create_felled_tree_parts(variant_idx, target_height, l_tint, lt_tint, b_tint)

	if parts.is_empty():
		parts = _build_fallback_felled_tree_parts(target_height, b_tint)

	var stump_mi: MeshInstance3D = parts["stump_mi"]
	var upper_mi: MeshInstance3D = parts["upper_mi"]
	var cut_height_world: float = float(parts["cut_height_world"])
	var upper_length_world: float = float(parts["upper_length_world"])
	var cut_radius_world: float = float(parts["cut_radius_world"])

	release_backpack(true)
	for child in root.get_children():
		child.queue_free()

	if stump_mi != null:
		stump_mi.rotation_degrees = Vector3(0.0, orig_yaw_deg, 0.0)
		root.add_child(stump_mi)
	root.visible = true

	notify_navigation_changed()
	_shrink_collision_to_stump(cut_height_world, cut_radius_world)
	collision_layer = (1 << 1) | (1 << 4)
	if not is_in_group("interactables"):
		add_to_group("interactables")

	prop_kind = "stump"
	is_depleted = true
	if _hp_bar_mesh != null and is_instance_valid(_hp_bar_mesh):
		_hp_bar_mesh.visible = false

	var fallen_log := FallenTreeLog.new()
	fallen_log.name = "%s_FallenLog" % name
	var parent_node := get_parent()
	if parent_node != null:
		parent_node.add_child(fallen_log)
	if fallen_log.is_inside_tree():
		fallen_log.global_position = my_pos + Vector3(0.0, cut_height_world, 0.0)
	else:
		fallen_log.position = my_pos + Vector3(0.0, cut_height_world, 0.0)
	fallen_log.setup_fallen_tree(upper_mi, fall_dir, upper_length_world, cut_radius_world, orig_yaw_deg)

	if unstable:
		fallen_log.warn_and_drop()
	_spawn_falling_leaves(18)
	tree_felled.emit(self, fall_dir, fallen_log)
	depleted.emit(self)

	return {
		"hit": true,
		"damaged": true,
		"depleted": true,
		"dropped": int(guaranteed_branch or (cut and randf() < GameConfig.PERFECT_BRANCH_CHANCE)),
		"extra_drops": {"perfect_seed": 1} if randf() < GameConfig.PERFECT_SEED_CHANCE else {},
		"item_id": "perfect_branch",
		"prop_kind": "tree",
		"tool_wear": 5.0,
		"fall_dir": fall_dir,
		"fallen_log": fallen_log,
	}

func _shrink_collision_to_stump(stump_height: float, stump_radius: float) -> void:
	for child in get_children():
		if child is CollisionShape3D:
			var cs := child as CollisionShape3D
			var cyl := cs.shape as CylinderShape3D
			if cyl != null:
				var new_cyl := cyl.duplicate() as CylinderShape3D
				new_cyl.height = maxf(stump_height, 0.3)
				cs.shape = new_cyl
			else:
				var new_cyl := CylinderShape3D.new()
				new_cyl.height = maxf(stump_height, 0.3)
				new_cyl.radius = maxf(stump_radius, 0.25)
				cs.shape = new_cyl
			cs.position = Vector3(cs.position.x, maxf(stump_height, 0.3) * 0.5, cs.position.z)
			break

func _build_fallback_felled_tree_parts(target_height: float, bark_tint: Color) -> Dictionary:
	var cut_h := maxf(target_height * 0.14, 0.45)
	var upper_len := maxf(target_height - cut_h, 1.5)
	var radius := clampf(target_height * 0.06, 0.22, 0.55)

	var bark_mat := ShaderMaterial.new()
	bark_mat.shader = StylizedTreeLibrary.get_bark_shader()
	bark_mat.set_shader_parameter("albedo_color", bark_tint)

	var cap_mat := StylizedTreeLibrary.get_shared_cap_material()
	if cap_mat == null:
		cap_mat = ShaderMaterial.new()
		cap_mat.shader = StylizedTreeLibrary.get_cap_shader()

	var stump_mesh := ArrayMesh.new()
	stump_mesh.add_surface_from_arrays(
		Mesh.PRIMITIVE_TRIANGLES,
		StylizedTreeLibrary._build_cylinder_arrays(Vector2.ZERO, 0.0, cut_h, radius, 14)
	)
	stump_mesh.add_surface_from_arrays(
		Mesh.PRIMITIVE_TRIANGLES,
		StylizedTreeLibrary._build_cut_cap_arrays(Vector2.ZERO, cut_h, radius, true, 16)
	)
	var stump_mi := MeshInstance3D.new()
	stump_mi.name = "StumpMesh"
	stump_mi.mesh = stump_mesh
	stump_mi.set_surface_override_material(0, bark_mat)
	stump_mi.set_surface_override_material(1, cap_mat)

	var upper_mesh := ArrayMesh.new()
	upper_mesh.add_surface_from_arrays(
		Mesh.PRIMITIVE_TRIANGLES,
		StylizedTreeLibrary._build_cylinder_arrays(Vector2.ZERO, 0.0, upper_len, radius * 0.92, 14)
	)
	upper_mesh.add_surface_from_arrays(
		Mesh.PRIMITIVE_TRIANGLES,
		StylizedTreeLibrary._build_cut_cap_arrays(Vector2.ZERO, 0.0, radius * 0.92, false, 16)
	)
	var upper_mi := MeshInstance3D.new()
	upper_mi.name = "UpperTreeMesh"
	upper_mi.mesh = upper_mesh
	upper_mi.set_surface_override_material(0, bark_mat)
	upper_mi.set_surface_override_material(1, cap_mat)

	return {
		"stump_mi": stump_mi,
		"upper_mi": upper_mi,
		"cut_height_world": cut_h,
		"upper_length_world": upper_len,
		"cut_radius_world": radius,
	}
