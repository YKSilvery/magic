class_name FallenTreeLog
extends "res://scripts/world/world_fixture.gd"

signal impact_landed(log_node: FallenTreeLog, rect_origin: Vector3, fall_dir: Vector3, length: float, half_width: float, damage: float)
signal depleted(log_node: FallenTreeLog)

const ShakeFXScript := preload("res://scripts/visual/shake_fx.gd")

const PHYSICAL_IMPACT_DAMAGE: float = 28.0
const IMPACT_HALF_WIDTH: float = 1.15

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

var fall_dir: Vector3 = Vector3(1.0, 0.0, 0.0)
var log_length: float = 4.5
var cut_radius: float = 0.35
var is_falling: bool = true
var is_depleted: bool = false
var max_hp: float = 60.0
var current_hp: float = 60.0

var _warning_left := 0.0
var _fall_angle: float = 0.0
var _angular_vel: float = 0.65
var _pivot_root: Node3D = null
var _mesh_root: Node3D = null
var _col_shape: CollisionShape3D = null
var _hp_bar_mesh: MeshInstance3D = null
var _hp_bar_mat: ShaderMaterial = null
var _shake_fx: RefCounted = null
var _shake_was_active: bool = false

static var _hp_bar_shader: Shader = null

func _ready() -> void:
	_ensure_nodes()
	if not is_in_group("fallen_tree_logs"):
		add_to_group("fallen_tree_logs")

func _ensure_nodes() -> void:
	if _pivot_root == null or not is_instance_valid(_pivot_root):
		var existing_pivot := get_node_or_null("PivotRoot") as Node3D
		if existing_pivot != null:
			_pivot_root = existing_pivot
		else:
			_pivot_root = Node3D.new()
			_pivot_root.name = "PivotRoot"
			add_child(_pivot_root)

	if _mesh_root == null or not is_instance_valid(_mesh_root):
		var existing_mesh := _pivot_root.get_node_or_null("MeshRoot") as Node3D
		if existing_mesh != null:
			_mesh_root = existing_mesh
		else:
			_mesh_root = Node3D.new()
			_mesh_root.name = "MeshRoot"
			_pivot_root.add_child(_mesh_root)

	if _col_shape == null or not is_instance_valid(_col_shape):
		var existing_col := get_node_or_null("CollisionShape3D") as CollisionShape3D
		if existing_col != null:
			_col_shape = existing_col
		else:
			_col_shape = CollisionShape3D.new()
			_col_shape.name = "CollisionShape3D"
			_col_shape.disabled = true
			add_child(_col_shape)

	_build_hp_bar()

static func get_hp_bar_shader() -> Shader:
	if _hp_bar_shader == null:
		_hp_bar_shader = Shader.new()
		_hp_bar_shader.code = HP_BAR_SHADER_CODE
	return _hp_bar_shader

func _build_hp_bar() -> void:
	if _hp_bar_mesh == null or not is_instance_valid(_hp_bar_mesh):
		var existing := get_node_or_null("HPBar3D") as MeshInstance3D
		if existing != null:
			_hp_bar_mesh = existing
		else:
			_hp_bar_mesh = MeshInstance3D.new()
			_hp_bar_mesh.name = "HPBar3D"
			add_child(_hp_bar_mesh)
	_hp_bar_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if _hp_bar_mesh.mesh == null:
		var q := QuadMesh.new()
		q.size = Vector2(1.04, 0.12)
		_hp_bar_mesh.mesh = q
	var bar_sh := get_hp_bar_shader()
	if _hp_bar_mat == null:
		_hp_bar_mat = ShaderMaterial.new()
		_hp_bar_mat.shader = bar_sh
		_hp_bar_mat.set_shader_parameter("ratio", 1.0)
		_hp_bar_mat.set_shader_parameter("fill_color", HP_BAR_FILL_COLOR)
		_hp_bar_mat.set_shader_parameter("track_color", HP_BAR_TRACK_COLOR)
		_hp_bar_mat.set_shader_parameter("shadow_color", HP_BAR_SHADOW_COLOR)
		_hp_bar_mesh.material_override = _hp_bar_mat
	if is_depleted or is_falling or current_hp >= max_hp - 0.001:
		_hp_bar_mesh.visible = false

func setup_fallen_tree(
		p_upper_mi: MeshInstance3D,
		p_fall_dir: Vector3,
		p_length: float,
		p_cut_radius: float,
		p_yaw_deg: float = 0.0) -> void:
	_ensure_nodes()

	var flat_dir := Vector3(p_fall_dir.x, 0.0, p_fall_dir.z)
	if flat_dir.length_squared() < 0.0001:
		fall_dir = Vector3(1.0, 0.0, 0.0)
	else:
		fall_dir = flat_dir.normalized()

	log_length = maxf(p_length, 1.5)
	cut_radius = maxf(p_cut_radius, 0.18)
	is_falling = true
	is_depleted = false
	max_hp = 60.0
	current_hp = 60.0
	_fall_angle = 0.0
	_angular_vel = 0.65

	collision_layer = 0
	collision_mask = 0
	_col_shape.disabled = true
	_pivot_root.basis = Basis.IDENTITY
	_hp_bar_mesh.visible = false

	for child in _mesh_root.get_children():
		child.queue_free()

	if p_upper_mi != null:
		if p_upper_mi.get_parent() != null and p_upper_mi.get_parent() != _mesh_root:
			p_upper_mi.get_parent().remove_child(p_upper_mi)
		p_upper_mi.rotation_degrees = Vector3(0.0, p_yaw_deg, 0.0)
		_mesh_root.add_child(p_upper_mi)

func warn_and_drop() -> void:
	_warning_left = 0.32
	_angular_vel = 4.3

func _process(delta: float) -> void:
	if is_falling and _warning_left > 0.0:
		_warning_left = maxf(0.0, _warning_left - delta)
		_pivot_root.basis = Basis(Vector3.UP.cross(fall_dir), sin(_warning_left * 70.0) * 0.033)
		return
	if is_falling:
		_angular_vel += 4.6 * delta
		_fall_angle += _angular_vel * delta
		var axis := Vector3.UP.cross(fall_dir)
		if axis.length_squared() < 0.0001:
			axis = Vector3(0.0, 0.0, -1.0)
		else:
			axis = axis.normalized()

		if _fall_angle >= PI * 0.5:
			_fall_angle = PI * 0.5
			_pivot_root.basis = Basis(axis, PI * 0.5)
			is_falling = false
			_on_landed()
		else:
			_pivot_root.basis = Basis(axis, _fall_angle)

	if _shake_fx != null and _mesh_root != null and is_instance_valid(_mesh_root):
		if bool(_shake_fx.call("is_active")):
			var off: Vector2 = _shake_fx.call("update", delta)
			_mesh_root.position = Vector3(off.x * 0.75, 0.0, off.y * 0.75)
			_mesh_root.rotation.x = off.y * 0.25
			_mesh_root.rotation.z = -off.x * 0.25
			_shake_was_active = true
		elif _shake_was_active:
			_mesh_root.position = Vector3.ZERO
			_mesh_root.rotation.x = 0.0
			_mesh_root.rotation.z = 0.0
			_shake_was_active = false

func _on_landed() -> void:
	collision_layer = (1 << 1) | (1 << 4)
	collision_mask = 0

	var box := BoxShape3D.new()
	box.size = Vector3(
		maxf(0.85, cut_radius * 2.4),
		maxf(0.75, cut_radius * 2.2),
		log_length * 0.85
	)
	_col_shape.shape = box
	_col_shape.position = fall_dir * (log_length * 0.45) + Vector3(0.0, cut_radius * 0.4, 0.0)
	_col_shape.basis = Basis.looking_at(fall_dir, Vector3.UP)
	_col_shape.disabled = false
	notify_navigation_changed()

	if _hp_bar_mesh != null and is_instance_valid(_hp_bar_mesh):
		_hp_bar_mesh.position = fall_dir * (log_length * 0.45) + Vector3(0.0, 1.45, 0.0)

	if not is_in_group("interactables"):
		add_to_group("interactables")
	set_meta("interact_type", "fallen_tree")
	set_meta("interact_radius_bonus", 1.2)

	var origin := global_position if is_inside_tree() else position
	impact_landed.emit(self, origin, fall_dir, log_length, IMPACT_HALF_WIDTH, PHYSICAL_IMPACT_DAMAGE)

static func is_point_in_impact_rect(
		pt: Vector3,
		rect_origin: Vector3,
		p_fall_dir: Vector3,
		p_length: float,
		p_half_width: float) -> bool:
	var dir_xz := Vector2(p_fall_dir.x, p_fall_dir.z)
	if dir_xz.length() < 0.001:
		dir_xz = Vector2(1.0, 0.0)
	else:
		dir_xz = dir_xz.normalized()
	var perp_xz := Vector2(-dir_xz.y, dir_xz.x)
	var d := Vector2(pt.x - rect_origin.x, pt.z - rect_origin.z)
	var along := d.dot(dir_xz)
	var side := absf(d.dot(perp_xz))
	return along >= -0.35 and along <= p_length + 0.5 and side <= p_half_width

func is_interactable() -> bool:
	return not is_depleted and not is_falling and not is_collapsed_disabled

func _on_collapse_changed() -> void:
	if is_collapsed_disabled and _hp_bar_mesh != null and is_instance_valid(_hp_bar_mesh):
		_hp_bar_mesh.visible = false

func get_hover_info(detailed: bool) -> Dictionary:
	if is_collapsed_disabled:
		return {
			"title": "倒伏的树干",
			"body": "已被空间褪色覆盖，无法劈砍。",
			"accent": Color(0.58, 0.56, 0.66),
		}
	var body := "主手装备能劈砍的工具，劈开后可得到朽木。"
	if detailed:
		var pct := int(round(clampf(current_hp / maxf(max_hp, 1.0), 0.0, 1.0) * 100.0))
		body += "\n剩余耐久：%d%%" % pct
		if not is_depleted:
			body += "\n掉落 " + ItemInstance.get_inspection_drop("mat_wood", GameConfig.HARVEST_DROP_MIN, GameConfig.HARVEST_DROP_MAX)
	return {
		"title": "倒伏的树干",
		"body": body,
		"accent": Color(0.72, 0.56, 0.36),
	}

func trigger_hit_shake(intensity: float = 0.12, duration: float = 0.24, hit_dir: Vector3 = Vector3.ZERO) -> void:
	if _shake_fx == null:
		_shake_fx = ShakeFXScript.new()
	var dir_2d := Vector2(hit_dir.x, hit_dir.z)
	if dir_2d.length_squared() > 0.0001:
		dir_2d = dir_2d.normalized()
	else:
		dir_2d = Vector2.ZERO
	_shake_fx.call("add_impulse", intensity, duration, 26.0, 1.8, dir_2d)
	_shake_was_active = true

func get_interaction_responses(_context: Dictionary) -> Dictionary:
	if is_depleted or is_falling or is_collapsed_disabled:
		return {}
	return {"cut": 1.0}

func apply_tool_attack(damage: float, held_item: ItemInstance, hit_from: Vector3 = Vector3.ZERO) -> Dictionary:
	if is_depleted or is_falling or is_collapsed_disabled:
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
		"prop_kind": "fallen_tree",
		"tool_wear": 0.0,
	}

func play_harvest_contact(hit_from: Vector3) -> void:
	var my_pos := global_position if is_inside_tree() else position
	trigger_hit_shake(0.12, 0.24, my_pos - hit_from)

func apply_interaction(result: Dictionary, context: Dictionary) -> Dictionary:
	var hit_from: Vector3 = context.get("hit_from", Vector3.ZERO)
	play_harvest_contact(hit_from)
	var damage := float(result["cut"])
	if _hp_bar_mesh == null or not is_instance_valid(_hp_bar_mesh):
		_build_hp_bar()

	current_hp = maxf(0.0, current_hp - damage)
	_hp_bar_mesh.visible = true
	if _hp_bar_mat != null:
		_hp_bar_mat.set_shader_parameter("ratio", clampf(current_hp / maxf(max_hp, 1.0), 0.0, 1.0))

	if current_hp <= 0.001:
		is_depleted = true
		notify_navigation_changed()
		_hp_bar_mesh.visible = false
		collision_layer = 0
		collision_mask = 0
		if _col_shape != null and is_instance_valid(_col_shape):
			_col_shape.disabled = true
		if is_in_group("interactables"):
			remove_from_group("interactables")
		depleted.emit(self)
		queue_free()
		return {
			"hit": true,
			"damaged": true,
			"depleted": true,
			"dropped": GameConfig.roll_harvest_drops(),
			"item_id": "mat_wood",
			"tool_wear": 4.0,
		}

	return {
		"hit": true,
		"damaged": true,
		"depleted": false,
		"dropped": 0,
		"item_id": "mat_wood",
		"tool_wear": 4.0,
	}
