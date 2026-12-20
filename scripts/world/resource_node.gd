class_name ResourceNode
extends "res://scripts/world/world_fixture.gd"

signal depleted(node: ResourceNode)

const MagicResourceArt := preload("res://scripts/world/magic_resource_art.gd")
const WorldHPBar := preload("res://scripts/visual/world_hp_bar.gd")

@export var item_id: String = "mat_crystal"
@export var max_yield: int = 4
@export var pull_direction: Vector2 = Vector2(0, -1)
@export var random_yaw: bool = true
@export var is_planted_thorn: bool = false

# Each entry describes the node's accepted properties, independent of tool identity.
const ADHESIVE_FRUIT := "mat_adhesive_fruit"
const EXTENSION_LEAF := "mat_extension_leaf"
const FLAME_PETAL := "mat_flame_petal"
const NIGHT_FROST_FRUIT := "mat_night_frost_fruit"
const GRAVITY_STONE := "mat_gravity_stone"
const PURIFICATION_LEAF := "mat_purification_leaf"
const INK_SAC := "mat_ink_sac"
const REEF_SHELL := "mat_reef_shell"
const DAYLIGHT_OPEN_THRESHOLD := 0.38
const PLANT_DROP_MAX := 3
const RAM_IMPACT := 160.0
const DEPOSITS := {
	GRAVITY_STONE: {
		"name": "重力矿石", "hint": "使用精制镐子开采",
		"detail": "悬浮的矿核会吸引附近的生物和物品。逆着引力仍可爬走，采下的重力石保留了较弱的引力。",
		"responses": {"pick": {"minimum": 36.0}}, "minimum_hits": 4,
	},
	PURIFICATION_LEAF: {
		"name": "净化草", "hint": "使用精制斧头采集",
		"detail": "生长在外圈的白花草本，叶脉坚韧。直接食用净化叶会同时削弱有益和有害状态。",
		"responses": {"cut": {"minimum": 32.0}}, "minimum_hits": 3,
	},
	FLAME_PETAL: {
		"name": "火焰花",
		"hint": "白昼绽放时，赤手或使用工具均可采集",
		"detail": "白昼花瓣如余烬般灼亮摇曳、夜间闭合避寒的稀有野花，采摘下的火焰花瓣可捣成燃烧汁液。",
		"responses": {"impact": 1.0, "cut": 1.0},
	},
	NIGHT_FROST_FRUIT: {
		"name": "夜霜果",
		"hint": "夜晚凝霜绽放时，赤手或使用工具均可采集",
		"detail": "仅在夜幕降临时结出冰晶寒果的稀有植物，白昼花苞紧闭无法采摘；夜霜果可捣成夜霜汁。",
		"responses": {"impact": 1.0, "cut": 1.0},
	},
	ADHESIVE_FRUIT: {
		"name": "魔黏草",
		"hint": "只可用切割工具采集；每次尝试都会叠加黏附",
		"detail": "叶面与果荚持续渗出拉丝般的黏稠汁液，稍一触碰便会死死缠附。",
		"responses": {"cut": 1.0},
	},
	EXTENSION_LEAF: {
		"name": "延展灌木",
		"hint": "至少击打两次；每次触碰都会被枝条掀飞",
		"detail": "柔韧而紧绷的枝叶蓄满弹力，受击时会骤然反弹出惊人的推力。",
		"minimum_hits": 2,
		"responses": {"impact": 1.0, "cut": 1.0},
	},
	"mat_bubble_fruit": {
		"name": "水泡果",
		"hint": "潜近池底植株后左键采集",
		"detail": "沉生于池底的半透明果囊，内部封存着轻盈颤动的水气与微光。",
		"responses": {"impact": 1.0},
	},
	INK_SAC: {
		"name": "幽墨囊簇",
		"hint": "潜近浅海植株后左键采集",
		"detail": "扎根于群岛浅海礁底的暗紫墨囊群落，囊壁轻颤，渗出遮蔽光线的浓黑墨雾。",
		"responses": {"impact": 1.0, "cut": 1.0},
	},
	REEF_SHELL: {
		"name": "礁甲珊瑚",
		"hint": "使用镐开采",
		"detail": "群岛岸礁上层叠生长的青灰钙化珊瑚甲壳，质地厚硬如铠，需用镐敲落。",
		"responses": {"pick": 1.0},
	},
	"mat_crystal": {
		"name": "辉能晶簇",
		"hint": "使用镐开采",
		"detail": "通体透出冷冽微光的结晶群落，质地脆硬，内部隐约流转着魔力共鸣。",
		"responses": {"pick": 1.0},
	},
	"mat_metal": {
		"name": "金属矿脉",
		"hint": "使用镐开采",
		"detail": "裸露岩层间嵌着致密沉重的金属脉络，断面隐现冷硬光泽。",
		"responses": {"pick": 1.0},
	},
	"mat_parts": {
		"name": "古代机械残骸",
		"hint": "使用镐拆解",
		"detail": "用镐回收机械零件。夜间展开的古代机关石柱中也有同样的齿轮。",
		"responses": {"pick": 1.0},
	},
	"mat_fiber": {
		"name": "魔法荆棘",
		"contact_damage": 4.0,
		"hint": "赤手接触会刺伤；使用镐可安全采集",
		"detail": "表面覆满倒刺的暗色藤蔓，枝条间流转着微弱魔力，韧性极强。",
		"responses": {"pick": 1.0, "impact": 0.5},
	},
}

var visual_yaw: float = -1.0
var remaining_yield: int = 4
var max_hp: float = 80.0
var current_hp: float = 80.0
var required_pulls: int = 3

const ShakeFXScript := preload("res://scripts/visual/shake_fx.gd")

var _mesh_root: Node3D
var _open_visual: Node3D = null
var _closed_visual: Node3D = null
var _last_time_open: int = -1
var _hp_bar_mesh: MeshInstance3D
var _hp_bar_mat: ShaderMaterial
var _flame_light: OmniLight3D = null
var _flame_flicker_phase: float = 0.0
var _has_interacted: bool = false
var _shake_fx: RefCounted = null
var _shake_was_active: bool = false

static var _hp_bar_shader: Shader = null

const HP_BAR_FILL_COLOR := WorldHPBar.FILL_COLOR
const HP_BAR_TRACK_COLOR := WorldHPBar.TRACK_COLOR
const HP_BAR_SHADOW_COLOR := WorldHPBar.SHADOW_COLOR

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
	if item_id == "mat_bubble_fruit" or item_id == INK_SAC:
		collision_layer = 1 << 4 # Allow swimming through aquatic plants while retaining click targeting.
	collision_mask = 0
	_bind_or_build_visuals()
	set_process(has_day_night_cycle() or _shake_was_active)
	_build_hp_bar()
	_update_hp_bar()

func _physics_process(delta: float) -> void:
	if item_id == GRAVITY_STONE and is_harvestable() and is_visible_in_tree():
		AlchemicalForces.pull_nearby(get_tree(), global_position + Vector3.UP * 0.52, 5.2, 1.0, delta, self, true, self)

func _process(delta: float) -> void:
	_sync_day_night_state()
	if _flame_light != null and is_instance_valid(_flame_light) and _flame_light.visible:
		_flame_flicker_phase += delta * (3.2 if item_id == NIGHT_FROST_FRUIT else 4.0)
		var flick := 0.95 + 0.05 * sin(_flame_flicker_phase)
		var base_energy := 1.45 if item_id == NIGHT_FROST_FRUIT else 2.2
		_flame_light.light_energy = base_energy * flick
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
		set_process(has_day_night_cycle())

func trigger_hit_shake(intensity: float = 0.14, duration: float = 0.24, hit_dir: Vector3 = Vector3.ZERO) -> void:
	set_process(true)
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
	var profile: Dictionary = DEPOSITS.get(p_item_id, {})
	if profile.has("minimum_hits"):
		return InteractionResolver.BASE_CONTACT_POWER * int(profile.minimum_hits)
	if p_item_id == ADHESIVE_FRUIT:
		return 1.0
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
	set_process(has_day_night_cycle() or _shake_was_active)
	_build_hp_bar()
	_update_hp_bar()

func set_visual_yaw(yaw_rad: float) -> void:
	visual_yaw = wrapf(yaw_rad, 0.0, TAU)
	if _mesh_root != null and is_instance_valid(_mesh_root):
		_mesh_root.rotation.y = visual_yaw

func has_day_night_cycle() -> bool:
	return item_id == FLAME_PETAL or item_id == NIGHT_FROST_FRUIT

func is_time_window_open() -> bool:
	if item_id == FLAME_PETAL:
		return DayNightController.current_daylight >= DAYLIGHT_OPEN_THRESHOLD
	if item_id == NIGHT_FROST_FRUIT:
		return DayNightController.current_daylight < DAYLIGHT_OPEN_THRESHOLD
	return true

func get_closed_message() -> String:
	if item_id == FLAME_PETAL:
		return "火焰花夜间花瓣闭合，白昼方可采摘"
	if item_id == NIGHT_FROST_FRUIT:
		return "夜霜果白昼尚未凝霜，夜晚方可采摘"
	return ""

func is_harvestable() -> bool:
	return remaining_yield > 0 and current_hp > 0.001 and not is_collapsed_disabled and is_time_window_open()

func _on_collapse_changed() -> void:
	_update_hp_bar()
	if _flame_light != null and is_instance_valid(_flame_light):
		_flame_light.visible = is_harvestable()

func has_plant_recoil() -> bool:
	return item_id in [ADHESIVE_FRUIT, EXTENSION_LEAF]

func harvest_hint() -> String:
	if not is_time_window_open():
		return get_closed_message()
	return DEPOSITS.get(item_id, {}).get("hint", "左键靠近并采集")

func get_interaction_responses(context: Dictionary) -> Dictionary:
	if not is_harvestable():
		return {}
	if context.get("ram", false) and item_id not in ["mat_crystal", "mat_metal", ADHESIVE_FRUIT, GRAVITY_STONE, PURIFICATION_LEAF]:
		return {"impact": 1.0}
	return DEPOSITS.get(item_id, {}).get("responses", {"impact": 1.0})

func can_break_with_ram() -> bool:
	var multiplier := float(get_interaction_responses({"ram": true}).get("impact", 0.0))
	return multiplier > 0.0 and _capped_damage(RAM_IMPACT * multiplier) >= current_hp - 0.001

func _capped_damage(damage: float) -> float:
	var minimum_hits := int(DEPOSITS.get(item_id, {}).get("minimum_hits", 0))
	return minf(damage, max_hp / minimum_hits) if minimum_hits > 0 else damage

func apply_harvest_attack(damage: float, attacker_pos: Vector3 = Vector3.ZERO) -> Dictionary:
	if not is_time_window_open() and remaining_yield > 0 and current_hp > 0.001 and not is_collapsed_disabled:
		var at := global_position if is_inside_tree() else position
		trigger_hit_shake(0.06, 0.16, at - attacker_pos)
		var msg := get_closed_message()
		return {
			"hit": false,
			"blocked": true,
			"reason": "time_window_closed",
			"message": msg,
			"status_message": msg,
			"damage": 0.0,
			"dropped": 0,
			"hp": current_hp,
			"max_hp": max_hp,
			"depleted": false,
		}
	var result: Variant = InteractionResolver.strike(self, null, attacker_pos, maxf(1.0, damage))
	if result is Dictionary:
		return result
	return {"hit": false, "dropped": 0, "hp": current_hp, "max_hp": max_hp, "depleted": not is_harvestable()}

func play_harvest_contact(hit_from: Vector3) -> void:
	var at := global_position if is_inside_tree() else position
	trigger_hit_shake(0.14, 0.24, at - hit_from)

func apply_interaction(result: Dictionary, context: Dictionary) -> Dictionary:
	var attacker_pos: Vector3 = context.get("hit_from", Vector3.ZERO)
	if not is_time_window_open():
		var at := global_position if is_inside_tree() else position
		trigger_hit_shake(0.06, 0.16, at - attacker_pos)
		var msg := get_closed_message()
		return {
			"hit": false,
			"blocked": true,
			"reason": "time_window_closed",
			"message": msg,
			"status_message": msg,
			"damage": 0.0,
			"dropped": 0,
			"extra_drops": {},
			"hp": current_hp,
			"max_hp": max_hp,
			"depleted": false,
		}
	var dmg := _capped_damage(float(result.values().max()))
	var tool_contact := result.has("pick") or result.has("cut")
	var profile: Dictionary = DEPOSITS.get(item_id, {})
	var recoil := 0.0 if tool_contact or context.get("ram", false) else float(profile.get("contact_damage", 0.0))
	_has_interacted = true
	current_hp = maxf(0.0, current_hp - dmg)
	var burst_dropped := 0
	var extra_drops: Dictionary = {}
	var is_now_depleted := current_hp <= 0.001
	if is_now_depleted:
		if is_planted_thorn:
			burst_dropped = randi_range(2, 4)
			if randf() < GameConfig.PLANTED_THORN_SEED_CHANCE:
				extra_drops["thorn_seed"] = 1
		elif has_plant_recoil():
			burst_dropped = randi_range(GameConfig.HARVEST_DROP_MIN, PLANT_DROP_MAX)
		else:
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
		"extra_drops": extra_drops,
		"hp": current_hp,
		"max_hp": max_hp,
		"depleted": is_now_depleted,
	}

func restore_health(hp: float) -> void:
	if hp <= 0.001:
		if remaining_yield > 0:
			consume_yield(remaining_yield)
		return
	current_hp = minf(hp, max_hp)
	_has_interacted = current_hp < max_hp
	_update_hp_bar()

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
	if not is_time_window_open():
		return "%s [%s]" % [nm, "夜间闭合" if item_id == FLAME_PETAL else "白昼未凝霜"]
	return "攻击采集 %s (血量 %d/%d)" % [nm, int(ceil(current_hp)), int(round(max_hp))]

func get_hover_info(detailed: bool) -> Dictionary:
	var def := ItemDatabase.get_item(item_id)
	var nm: String = DEPOSITS.get(item_id, {}).get("name", def.display_name if def != null else item_id)
	var accent := def.color if def != null else Color.CYAN
	if is_collapsed_disabled:
		return {"title": nm, "body": "已褪色失效（无法采集）", "accent": accent}
	if remaining_yield <= 0 or current_hp <= 0.001:
		return {"title": nm, "body": "已采空", "accent": accent}
	if not is_time_window_open():
		var closed_lines := PackedStringArray([get_closed_message()])
		if detailed:
			var closed_detail: String = DEPOSITS.get(item_id, {}).get("detail", "")
			if not closed_detail.is_empty():
				closed_lines.append(closed_detail)
		return {"title": nm, "body": "\n".join(closed_lines), "accent": accent}

	var lines := PackedStringArray()
	if item_id == FLAME_PETAL:
		lines.append("当前状态：白昼绽放（可采摘）")
	elif item_id == NIGHT_FROST_FRUIT:
		lines.append("当前状态：夜间凝霜（可采摘）")
	lines.append(harvest_hint())
	lines.append("资源血量 %d / %d" % [ceili(current_hp), roundi(max_hp)])
	if detailed:
		var detail: String = DEPOSITS.get(item_id, {}).get("detail", "结构奇异的野外资源点，隐约散发着独特的材质气息。")
		lines.append(detail)
		if is_planted_thorn:
			lines.append("经由照料长成，枝脉显得格外丰沛紧密。")
	return {"title": nm, "body": "\n".join(lines), "accent": accent}

func _build_hp_bar() -> void:
	var bar := WorldHPBar.attach(self, Vector3(0.0, 1.92 if item_id in [EXTENSION_LEAF, GRAVITY_STONE, PURIFICATION_LEAF] else 1.48, 0.0))
	_hp_bar_mesh = bar.mesh
	_hp_bar_mat = bar.material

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
	if item_id in MagicResourceArt.OUTER_MODELS:
		add_to_group("outer_resources")
	elif is_in_group("outer_resources"):
		remove_from_group("outer_resources")
	set_physics_process(item_id == GRAVITY_STONE)
	var existing_col := get_node_or_null("CollisionShape3D")
	if existing_col == null:
		var col := CollisionShape3D.new()
		col.name = "CollisionShape3D"
		var cyl := CylinderShape3D.new()
		if item_id in [EXTENSION_LEAF, GRAVITY_STONE, PURIFICATION_LEAF]:
			cyl.radius = 0.78
			cyl.height = 1.55
			col.position = Vector3(0, 0.775, 0)
		else:
			cyl.radius = 0.55
			cyl.height = 1.1
			col.position = Vector3(0, 0.55, 0)
		col.shape = cyl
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
	_open_visual = _mesh_root.get_node_or_null("OpenVisual") as Node3D
	_closed_visual = _mesh_root.get_node_or_null("ClosedVisual") as Node3D
	_last_time_open = -1
	_sync_glow_light()
	_sync_day_night_state(true)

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
	if p_item_id in MagicResourceArt.OUTER_MODELS:
		var model := MagicResourceArt.build_outer(target_root, p_item_id)
		if owner_node != null:
			model.owner = owner_node
		return
	if p_item_id == FLAME_PETAL or p_item_id == NIGHT_FROST_FRUIT:
		var open_vis := MagicResourceArt.build(target_root, p_item_id, false, "open")
		open_vis.name = "OpenVisual"
		var closed_vis := MagicResourceArt.build(target_root, p_item_id, false, "closed")
		closed_vis.name = "ClosedVisual"
		if owner_node != null:
			open_vis.owner = owner_node
			closed_vis.owner = owner_node
		return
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

func _sync_day_night_state(force: bool = false) -> void:
	if not has_day_night_cycle():
		return
	var open_now := is_time_window_open()
	var state_int := 1 if open_now else 0
	if not force and state_int == _last_time_open:
		return
	_last_time_open = state_int
	if _open_visual != null and is_instance_valid(_open_visual):
		_open_visual.visible = open_now
	if _closed_visual != null and is_instance_valid(_closed_visual):
		_closed_visual.visible = not open_now
	if _flame_light != null and is_instance_valid(_flame_light):
		_flame_light.visible = is_harvestable()

func _sync_glow_light() -> void:
	if item_id != FLAME_PETAL and item_id != NIGHT_FROST_FRUIT:
		if _flame_light != null and is_instance_valid(_flame_light):
			_flame_light.queue_free()
			_flame_light = null
		return
	var is_frost := item_id == NIGHT_FROST_FRUIT
	if _flame_light == null or not is_instance_valid(_flame_light):
		var existing := get_node_or_null("FlameLight") as OmniLight3D
		if existing != null:
			_flame_light = existing
		else:
			_flame_light = OmniLight3D.new()
			_flame_light.name = "FlameLight"
			_flame_light.position = Vector3(0.0, 1.15, 0.0)
			_flame_light.omni_attenuation = 1.20
			_flame_light.shadow_enabled = false
			_flame_light.distance_fade_enabled = true
			# Orthographic camera sits ~42-56m from visible ground due to headroom standoff.
			_flame_light.distance_fade_begin = 68.0
			_flame_light.distance_fade_length = 16.0
			add_child(_flame_light)
	_flame_light.light_color = Color(0.55, 0.88, 1.0) if is_frost else Color(1.0, 0.62, 0.24)
	_flame_light.light_energy = 1.45 if is_frost else 2.2
	_flame_light.omni_range = 4.2 if is_frost else 4.8
	_flame_flicker_phase = fposmod(position.x * 1.7 + position.z * 2.3, TAU)
	_flame_light.visible = is_harvestable()

func _update_visual_scale() -> void:
	if remaining_yield <= 0:
		visible = false
		if _flame_light != null and is_instance_valid(_flame_light):
			_flame_light.visible = false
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
