class_name ResourceNode
extends "res://scripts/world/world_fixture.gd"

signal depleted(node: ResourceNode)

const MagicResourceArt := preload("res://scripts/world/magic_resource_art.gd")

@export var item_id: String = "mat_crystal"
@export var max_yield: int = 4
@export var pull_direction: Vector2 = Vector2(0, -1)
@export var random_yaw: bool = true

# Each entry describes the node's accepted properties, independent of tool identity.
const DEPOSITS := {
	"mat_bubble_fruit": {"name": "水泡果", "hint": "潜近池底植株后左键采集，可捣成泡泡水", "responses": {"impact": 1.0}},
	"mat_crystal": {"name": "辉能晶簇", "hint": "使用镐力至少 12 的工具开采", "responses": {"pick": {"minimum": 12.0}}},
	"mat_metal": {"name": "金属矿脉", "hint": "使用镐力至少 18 的工具开采", "responses": {"pick": {"minimum": 18.0}}},
	"mat_parts": {"name": "古代机械残骸", "hint": "使用锤力至少 20 的工具拆解", "responses": {"hammer": {"minimum": 20.0}}},
	"mat_fiber": {"name": "魔法荆棘", "contact_damage": 4.0, "hint": "赤手接触会刺伤；镐力或锤力达到 12 可安全采集",
		"responses": {"pick": {"minimum": 12.0}, "hammer": {"minimum": 12.0}, "impact": 0.5}},
}

var visual_yaw: float = -1.0
var remaining_yield: int = 4
var max_hp: float = 80.0
var current_hp: float = 80.0
var required_pulls: int = 3

const ShakeFXScript := preload("res://scripts/visual/shake_fx.gd")

var _mesh_root: Node3D
var _hp_bar_mesh: MeshInstance3D
var _hp_bar_mat: ShaderMaterial
var _has_interacted: bool = false
var _shake_fx: RefCounted = null
var _shake_was_active: bool = false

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

func _ready() -> void:
	ItemDatabase.ensure_init()
	remaining_yield = maxi(max_yield, 1)
	max_hp = _calc_max_hp(item_id, remaining_yield)
	current_hp = max_hp
	_has_interacted = false
	if pull_direction.length() > 0.01:
		pull_direction = pull_direction.normalized()
	else:
		pull_direction = Vector2(0, -1)
	required_pulls = 3 if item_id == "mat_crystal" else 2
	add_to_group("resource_nodes")
	add_to_group("interactables")
	collision_layer = (1 << 1) | (1 << 4)
	if item_id == "mat_bubble_fruit":
		collision_layer = 1 << 4 # Allow swimming through the plant while retaining click targeting.
	collision_mask = 0
	_bind_or_build_visuals()
	_build_hp_bar()
	_update_hp_bar()

func _process(delta: float) -> void:
	if _shake_fx == null or _mesh_root == null or not is_instance_valid(_mesh_root):
		return
	if bool(_shake_fx.call("is_active")):
		var off: Vector2 = _shake_fx.call("update", delta)
		_mesh_root.position = Vector3(off.x, 0.0, off.y)
		_mesh_root.rotation.x = off.y * 0.65
		_mesh_root.rotation.z = -off.x * 0.65
		_shake_was_active = true
	elif _shake_was_active:
		_mesh_root.position = Vector3.ZERO
		_mesh_root.rotation.x = 0.0
		_mesh_root.rotation.z = 0.0
		_shake_was_active = false

func trigger_hit_shake(intensity: float = 0.14, duration: float = 0.24, hit_dir: Vector3 = Vector3.ZERO) -> void:
	if _shake_fx == null:
		_shake_fx = ShakeFXScript.new()
	var dir_2d := Vector2(hit_dir.x, hit_dir.z)
	if dir_2d.length_squared() > 0.0001:
		dir_2d = dir_2d.normalized()
	else:
		dir_2d = Vector2.ZERO
	_shake_fx.call("add_impulse", intensity, duration, 28.0, 1.8, dir_2d)
	_shake_was_active = true

func _calc_max_hp(p_item_id: String, p_yield: int) -> float:
	var hp_per_unit := 20.0
	if p_item_id == "mat_crystal":
		hp_per_unit = 30.0
	elif p_item_id == "mat_wood":
		hp_per_unit = 25.0
	return float(maxi(p_yield, 1)) * hp_per_unit

func setup(p_item_id: String, p_yield: int, p_pull_dir: Vector2 = Vector2(0, -1)) -> void:
	item_id = p_item_id
	max_yield = maxi(p_yield, 1)
	remaining_yield = max_yield
	max_hp = _calc_max_hp(p_item_id, max_yield)
	current_hp = max_hp
	_has_interacted = false
	pull_direction = p_pull_dir.normalized() if p_pull_dir.length() > 0.01 else Vector2(0, -1)
	required_pulls = 3 if p_item_id == "mat_crystal" else 2
	_bind_or_build_visuals()
	_build_hp_bar()
	_update_hp_bar()

func set_visual_yaw(yaw_rad: float) -> void:
	visual_yaw = wrapf(yaw_rad, 0.0, TAU)
	if _mesh_root != null and is_instance_valid(_mesh_root):
		_mesh_root.rotation.y = visual_yaw

func is_harvestable() -> bool:
	return remaining_yield > 0 and current_hp > 0.001 and not is_collapsed_disabled

func _on_collapse_changed() -> void:
	_update_hp_bar()

func harvest_hint() -> String:
	return DEPOSITS.get(item_id, {}).get("hint", "左键靠近并采集")

func get_interaction_responses(context: Dictionary) -> Dictionary:
	if not is_harvestable():
		return {}
	if context.get("ram", false) and item_id not in ["mat_crystal", "mat_metal"]:
		return {"impact": 1.0}
	return DEPOSITS.get(item_id, {}).get("responses", {"impact": 1.0})

func apply_harvest_attack(damage: float, attacker_pos: Vector3 = Vector3.ZERO) -> Dictionary:
	var result: Variant = InteractionResolver.strike(self, null, attacker_pos, maxf(1.0, damage))
	if result is Dictionary:
		return result
	return {"hit": false, "dropped": 0, "hp": current_hp, "max_hp": max_hp, "depleted": not is_harvestable()}

func play_harvest_contact(hit_from: Vector3) -> void:
	var at := global_position if is_inside_tree() else position
	trigger_hit_shake(0.14, 0.24, at - hit_from)

func apply_interaction(result: Dictionary, context: Dictionary) -> Dictionary:
	var attacker_pos: Vector3 = context.get("hit_from", Vector3.ZERO)
	var dmg := float(result.values().max())
	var tool_contact := result.has("hammer") or result.has("pick")
	var profile: Dictionary = DEPOSITS.get(item_id, {})
	var recoil := 0.0 if tool_contact or context.get("ram", false) else float(profile.get("contact_damage", 0.0))
	_has_interacted = true
	current_hp = maxf(0.0, current_hp - dmg)
	var burst_dropped := 0
	var is_now_depleted := current_hp <= 0.001
	if is_now_depleted:
		burst_dropped = GameConfig.roll_harvest_drops()
		consume_yield(remaining_yield)
	else:
		play_harvest_contact(attacker_pos)
		_update_hp_bar()

	return {
		"hit": true,
		"tool_wear": 2.0 if tool_contact else 0.0,
		"contact_damage": recoil,
		"contact_source": profile.get("name", ""),
		"damage": dmg,
		"dropped": burst_dropped,
		"hp": current_hp,
		"max_hp": max_hp,
		"depleted": is_now_depleted,
	}

func consume_yield(amount: int) -> int:
	var taken := mini(amount, remaining_yield)
	if taken > 0:
		_has_interacted = true
	if taken > 0 and taken == remaining_yield and (collision_layer & (1 << 1)) != 0:
		notify_navigation_changed()
	remaining_yield -= taken
	if remaining_yield <= 0:
		current_hp = 0.0
	_update_visual_scale()
	_update_hp_bar()
	if remaining_yield <= 0:
		depleted.emit(self)
		if is_inside_tree():
			call_deferred("queue_free")
	return taken

func get_interact_prompt() -> String:
	var def := ItemDatabase.get_item(item_id)
	var nm: String = DEPOSITS.get(item_id, {}).get("name", def.display_name if def != null else item_id)
	if is_collapsed_disabled:
		return "%s [已褪色失效]" % nm
	if remaining_yield <= 0:
		return "%s [已耗尽]" % nm
	return "攻击采集 %s (血量 %d/%d)" % [nm, int(ceil(current_hp)), int(round(max_hp))]

func get_hover_info(detailed: bool) -> Dictionary:
	var def := ItemDatabase.get_item(item_id)
	var nm: String = DEPOSITS.get(item_id, {}).get("name", def.display_name if def != null else item_id)
	var accent := def.color if def != null else Color.CYAN
	if is_collapsed_disabled:
		return {"title": nm, "body": "已褪色失效（无法采集）", "accent": accent}
	if not is_harvestable():
		return {"title": nm, "body": "已采空", "accent": accent}

	var lines := PackedStringArray([harvest_hint(), "资源血量 %d / %d" % [ceili(current_hp), roundi(max_hp)]])
	if detailed and def != null:
		lines.append("掉落 %s ×%d–%d" % [def.display_name, GameConfig.HARVEST_DROP_MIN, GameConfig.HARVEST_DROP_MAX])
		lines.append("每件掉落重 %s" % ItemInstance.format_weight(def.mass_kg))
	return {"title": nm, "body": "\n".join(lines), "accent": accent}

func _build_hp_bar() -> void:
	if _hp_bar_mesh == null or not is_instance_valid(_hp_bar_mesh):
		var existing := get_node_or_null("HPBar3D") as MeshInstance3D
		if existing != null:
			_hp_bar_mesh = existing
		else:
			_hp_bar_mesh = MeshInstance3D.new()
			_hp_bar_mesh.name = "HPBar3D"
			add_child(_hp_bar_mesh)
	_hp_bar_mesh.position = Vector3(0.0, 1.48, 0.0)
	_hp_bar_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var q := QuadMesh.new()
	q.size = Vector2(1.04, 0.12)
	_hp_bar_mesh.mesh = q
	if _hp_bar_shader == null:
		_hp_bar_shader = Shader.new()
		_hp_bar_shader.code = HP_BAR_SHADER_CODE
	_hp_bar_mat = ShaderMaterial.new()
	_hp_bar_mat.shader = _hp_bar_shader
	_hp_bar_mat.set_shader_parameter("ratio", 1.0)
	_hp_bar_mat.set_shader_parameter("fill_color", HP_BAR_FILL_COLOR)
	_hp_bar_mat.set_shader_parameter("track_color", HP_BAR_TRACK_COLOR)
	_hp_bar_mat.set_shader_parameter("shadow_color", HP_BAR_SHADOW_COLOR)
	_hp_bar_mesh.material_override = _hp_bar_mat

func _update_hp_bar() -> void:
	if _hp_bar_mesh == null or not is_instance_valid(_hp_bar_mesh):
		return
	var is_full := current_hp >= max_hp - 0.001 and remaining_yield >= max_yield
	var show := _has_interacted and not is_full and remaining_yield > 0 and current_hp > 0.001 and not is_collapsed_disabled
	_hp_bar_mesh.visible = show
	if show and _hp_bar_mat != null:
		var frac := clampf(current_hp / maxf(max_hp, 1.0), 0.0, 1.0)
		_hp_bar_mat.set_shader_parameter("ratio", frac)
		_hp_bar_mat.set_shader_parameter("fill_color", HP_BAR_FILL_COLOR)

func _bind_or_build_visuals() -> void:
	var existing_col := get_node_or_null("CollisionShape3D")
	if existing_col == null:
		var col := CollisionShape3D.new()
		col.name = "CollisionShape3D"
		var cyl := CylinderShape3D.new()
		cyl.radius = 0.55
		cyl.height = 1.1
		col.shape = cyl
		col.position = Vector3(0, 0.55, 0)
		add_child(col)

	_mesh_root = get_node_or_null("MeshRoot") as Node3D
	if _mesh_root == null:
		_mesh_root = Node3D.new()
		_mesh_root.name = "MeshRoot"
		add_child(_mesh_root)

	if _mesh_root.get_meta("resource_visual_id", "") != item_id:
		for child in _mesh_root.get_children():
			_mesh_root.remove_child(child)
			child.queue_free()
	if _mesh_root.get_child_count() == 0:
		build_meshes_into(_mesh_root, item_id, null)

	if visual_yaw >= 0.0:
		_mesh_root.rotation.y = visual_yaw
	elif random_yaw:
		if position != Vector3.ZERO:
			var h := sin(position.x * 12.9898 + position.z * 78.233 + position.y * 37.719) * 43758.5453
			visual_yaw = (h - floor(h)) * TAU
		else:
			visual_yaw = randf_range(0.0, TAU)
		_mesh_root.rotation.y = visual_yaw

func build_meshes_into(target_root: Node3D, p_item_id: String, owner_node: Node) -> void:
	target_root.set_meta("resource_visual_id", p_item_id)
	if p_item_id in MagicResourceArt.IDS:
		var visual := MagicResourceArt.build(target_root, p_item_id)
		if owner_node != null:
			visual.owner = owner_node
		return
	ItemDatabase.ensure_init()
	var def := ItemDatabase.get_item(p_item_id)
	var base_col := def.color if def != null else Color.CYAN
	var shader := load("res://shaders/collapse_world.gdshader") as Shader

	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("albedo_color", base_col)

	match p_item_id:
		"mat_metal", "mat_fiber", "mat_parts", "mat_pebble":
			preload("res://scripts/world/forest_resource_art.gd").build(target_root, p_item_id)
			if owner_node != null:
				for part in target_root.get_children():
					part.owner = owner_node
		_:
			for i in range(4):
				var clump := MeshInstance3D.new()
				clump.name = "MossClump_%d" % i
				var sm2 := SphereMesh.new()
				sm2.radius = 0.28
				sm2.height = 0.36
				clump.mesh = sm2
				clump.material_override = mat
				var ang2 := float(i) * TAU / 4.0
				clump.position = Vector3(cos(ang2) * 0.24, 0.2, sin(ang2) * 0.24)
				target_root.add_child(clump)
				if owner_node != null:
					clump.owner = owner_node

func _update_visual_scale() -> void:
	if remaining_yield <= 0:
		visible = false
		collision_layer = 0
		collision_mask = 0
		if is_in_group("interactables"):
			remove_from_group("interactables")
		if _mesh_root != null and is_instance_valid(_mesh_root):
			_mesh_root.visible = false
		if _hp_bar_mesh != null and is_instance_valid(_hp_bar_mesh):
			_hp_bar_mesh.visible = false
		for child in get_children():
			if child is Node3D:
				(child as Node3D).visible = false
		return
	if _mesh_root == null:
		return
	var frac := float(remaining_yield) / float(maxi(max_yield, 1))
	_mesh_root.scale = Vector3.ONE * lerpf(0.55, 1.0, frac)
