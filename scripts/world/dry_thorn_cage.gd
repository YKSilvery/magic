class_name DryThornCage
extends StaticBody3D

# Tangled dome of dry brownish-gray thorny brambles wrapping a TreasureChest.
# Can be cleared either by harvesting/cutting (same recoil as magic thorns: bare hands
# take contact damage, pick/hammer >= 12 or cut/melee clears safely) or by igniting it
# with fire/burning effects, which plays a burn-to-ash dissipation animation.

signal cleared(cage: DryThornCage, by_fire: bool)
# Emitted once, on the first chop/cut/hit or ignition (also when replicated from a co-op peer).
signal disturbed(cage: DryThornCage)

const TreasureChest := preload("res://scripts/world/treasure_chest.gd")
const ShakeFXScript := preload("res://scripts/visual/shake_fx.gd")

const CAGE_TITLE := "干枯荆棘"
const MAX_HP := 60.0
const CONTACT_DAMAGE := 4.0
const BURN_DURATION := 1.45
# Thorns around a pillar-guarded chest: ~5 crude-axe hits (20 cut each) and a long burn so
# "ignite and dodge while it burns" is a real choice.
const GUARDED_MAX_HP := 100.0
const GUARDED_BURN_DURATION := 5.0
const SCORCH_RADIUS_MARGIN := 1.05

const BARK_PALETTE := [
	Color("#6d5e50"),
	Color("#5a4e43"),
	Color("#7b6c5b"),
]
const THORN_COLOR := Color("#998a76")
const EMBER_COLOR := Color("#ff6818")
const CHAR_ALBEDO := Color("#2c2a29")

var max_hp: float = MAX_HP
var current_hp: float = MAX_HP
var is_burning: bool = false
var is_cleared: bool = false
var is_guarded: bool = false
var was_disturbed: bool = false
var burn_duration: float = BURN_DURATION

var _chest: TreasureChest = null
var _saved_chest_collision_layer: int = 18
var _mesh_root: Node3D = null
var _materials: Array[ShaderMaterial] = []
var _base_colors: Array[Color] = []
var _shake_fx: RefCounted = null
var _shake_was_active: bool = false
var _burn_elapsed: float = 0.0
var _flame_emit_accum: float = 0.0
var _local_ash_mm: MultiMesh = null
var _local_ash_motes: Array[Dictionary] = []
var _rng := RandomNumberGenerator.new()


static func wrap_chest(chest: TreasureChest) -> DryThornCage:
	if chest == null or not is_instance_valid(chest):
		return null
	var existing := chest.get_node_or_null("DryThornCage")
	if existing != null and is_instance_valid(existing) and existing.has_method("ignite_burn") and not existing.is_cleared:
		return existing
	var cage: DryThornCage = new()
	cage.name = "DryThornCage"
	cage._bind_chest(chest)
	chest.add_child(cage)
	return cage


func configure_guarded() -> void:
	is_guarded = true
	max_hp = GUARDED_MAX_HP
	current_hp = GUARDED_MAX_HP
	burn_duration = GUARDED_BURN_DURATION


func notify_disturbed() -> void:
	if was_disturbed or is_cleared:
		return
	was_disturbed = true
	disturbed.emit(self)


func _init() -> void:
	collision_layer = (1 << 1) | (1 << 4) | (1 << 7)
	collision_mask = 0
	set_meta("interact_radius_bonus", 0.55)


func _ready() -> void:
	_rng.seed = hash(str(global_position, get_instance_id()))
	add_to_group("interactables")
	add_to_group("dry_thorn_cages")
	add_to_group("damageable_entities")
	add_to_group("burnable_grass")
	if _chest == null and get_parent() is TreasureChest:
		_bind_chest(get_parent() as TreasureChest)
	_build_collision()
	_build_visuals()
	set_process(false)


func _bind_chest(chest: TreasureChest) -> void:
	_chest = chest
	_saved_chest_collision_layer = chest.collision_layer
	# Remove the interactable pick layer (1 << 4) while the cage is intact so clicks
	# target the thorn cage instead of opening the chest directly.
	chest.collision_layer = chest.collision_layer & ~(1 << 4)
	chest.set_meta("thorn_cage_locked", true)


func _unlock_chest() -> void:
	if _chest != null and is_instance_valid(_chest):
		_chest.collision_layer = _saved_chest_collision_layer
		if _chest.has_meta("thorn_cage_locked"):
			_chest.remove_meta("thorn_cage_locked")


func _build_collision() -> void:
	if get_node_or_null("CollisionShape3D") != null:
		return
	var col := CollisionShape3D.new()
	col.name = "CollisionShape3D"
	var box := BoxShape3D.new()
	box.size = Vector3(1.88, 1.32, 1.38)
	col.shape = box
	col.position = Vector3(0.0, 0.66, 0.0)
	add_child(col)


func _build_visuals() -> void:
	if _mesh_root != null and is_instance_valid(_mesh_root):
		return
	_mesh_root = Node3D.new()
	_mesh_root.name = "MeshRoot"
	add_child(_mesh_root)

	_materials.clear()
	_base_colors.clear()
	for col in BARK_PALETTE:
		var mat := ItemMeshBuilder.make_toon_material(col, Color.BLACK, 0.0, 0.08, 0.14)
		_materials.append(mat)
		_base_colors.append(col)
	var thorn_mat := ItemMeshBuilder.make_toon_material(THORN_COLOR, Color.BLACK, 0.0, 0.12, 0.16)
	_materials.append(thorn_mat)
	_base_colors.append(THORN_COLOR)

	# 1. Tangled arching dry brambles forming a thorny dome around the 1.46 x 0.94 x 0.91 chest
	var arch_count := 12
	for i in arch_count:
		var t := float(i) / float(arch_count)
		var start_ang := t * TAU + _rng.randf_range(-0.18, 0.18)
		var end_ang := start_ang + PI + _rng.randf_range(-0.55, 0.55)
		var p0 := Vector3(cos(start_ang) * 0.92, -0.02, sin(start_ang) * 0.68)
		var p3 := Vector3(cos(end_ang) * 0.92, -0.02, sin(end_ang) * 0.68)
		var apex_h := _rng.randf_range(1.06, 1.34)
		var apex_off := Vector3(_rng.randf_range(-0.22, 0.22), 0.0, _rng.randf_range(-0.16, 0.16))
		var p1 := p0.lerp(p3, 0.30) + Vector3(cos(start_ang) * 0.16, apex_h * 0.84, sin(start_ang) * 0.12)
		var p2 := p0.lerp(p3, 0.70) + Vector3(cos(end_ang) * 0.16, apex_h * 0.86, sin(end_ang) * 0.12)
		var apex := p0.lerp(p3, 0.50) + Vector3(0.0, apex_h, 0.0) + apex_off

		var bark_mat := _materials[i % BARK_PALETTE.size()]
		var pts: Array[Vector3] = [p0, p1, apex, p2, p3]
		for s in range(pts.size() - 1):
			var r0 := lerpf(0.055, 0.036, absf(float(s) - 1.5) / 1.5)
			var r1 := lerpf(0.055, 0.032, absf(float(s + 1) - 1.5) / 1.5)
			_add_taper(_mesh_root, pts[s], pts[s + 1], r0, r1, bark_mat, 5)
			# Add 2 sharp outward dry thorns along upper segments
			if s == 1 or s == 2:
				var mid := pts[s].lerp(pts[s + 1], _rng.randf_range(0.28, 0.74))
				var outward := Vector3(mid.x, 0.35, mid.z).normalized()
				var side := outward.cross(Vector3.UP).normalized() * _rng.randf_range(-0.5, 0.5)
				var thorn_dir := (outward + side + Vector3.UP * _rng.randf_range(0.05, 0.45)).normalized()
				_add_taper(_mesh_root, mid, mid + thorn_dir * _rng.randf_range(0.16, 0.26), 0.034, 0.002, thorn_mat, 4)

	# 2. Low tangled horizontal coils hugging the chest perimeter
	var coil_points := 10
	for i in coil_points:
		var a0 := float(i) * TAU / float(coil_points)
		var a1 := float(i + 1) * TAU / float(coil_points)
		var y0 := 0.22 + 0.14 * sin(a0 * 3.0)
		var y1 := 0.22 + 0.14 * sin(a1 * 3.0)
		var c0 := Vector3(cos(a0) * 0.90, y0, sin(a0) * 0.65)
		var c1 := Vector3(cos(a1) * 0.90, y1, sin(a1) * 0.65)
		_add_taper(_mesh_root, c0, c1, 0.044, 0.040, _materials[(i + 1) % BARK_PALETTE.size()], 5)
		var thorn_out := Vector3(cos((a0 + a1) * 0.5), 0.25, sin((a0 + a1) * 0.5)).normalized()
		var cmid := (c0 + c1) * 0.5
		_add_taper(_mesh_root, cmid, cmid + thorn_out * 0.19, 0.030, 0.002, thorn_mat, 4)

	for part: MeshInstance3D in _mesh_root.find_children("*", "MeshInstance3D", true, false):
		part.set_instance_shader_parameter("world_fixture", true)


static func _add_taper(parent: Node3D, start: Vector3, end: Vector3, base_r: float, tip_r: float, mat: Material, facets := 5) -> MeshInstance3D:
	var length := start.distance_to(end)
	if length <= 0.005:
		return null
	var mesh := CylinderMesh.new()
	mesh.radial_segments = facets
	mesh.rings = 0
	mesh.bottom_radius = base_r
	mesh.top_radius = tip_r
	mesh.height = length
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = (start + end) * 0.5
	mi.quaternion = Quaternion(Vector3.UP, (end - start) / length)
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func is_clearable() -> bool:
	return not is_cleared and not is_burning


func get_interaction_responses(_context: Dictionary) -> Dictionary:
	if not is_clearable():
		return {}
	return {
		"burning": 1.0,
		"pick": 1.0,
		"cut": 1.0,
		"impact": 0.5,
		InteractionResolver.DAMAGE_STRENGTH: 1.0,
	}


func apply_interaction(result: Dictionary, context: Dictionary) -> Dictionary:
	if not is_clearable():
		return {}
	notify_disturbed()
	if float(result.get("burning", 0.0)) > 0.0:
		ignite_burn()
		return {"hit": true, "ignited": true, "depleted": false}

	var tool_contact := result.has("pick") or result.has("cut") or result.has(InteractionResolver.DAMAGE_STRENGTH)
	var dmg := 0.0
	if result.has(InteractionResolver.DAMAGE_STRENGTH):
		dmg = maxf(dmg, InteractionResolver.damage_points(float(result[InteractionResolver.DAMAGE_STRENGTH])))
	for key in ["pick", "cut", "impact"]:
		if result.has(key):
			dmg = maxf(dmg, float(result[key]))
	dmg = maxf(dmg, 1.0)

	var recoil := 0.0 if (tool_contact or context.get("ram", false)) else CONTACT_DAMAGE
	if recoil > 0.0 and is_inside_tree():
		var player := get_tree().get_first_node_in_group("player")
		if player != null and is_instance_valid(player):
			InteractionResolver.apply_damage_points(player, recoil, {"direct": true, "source": CAGE_TITLE})

	current_hp = maxf(0.0, current_hp - dmg)
	var attacker_pos: Vector3 = context.get("hit_from", global_position)
	if is_inside_tree():
		get_tree().call_group("world_particles", "harvest_chips", global_position, BARK_PALETTE[0], 2)

	var depleted := current_hp <= 0.001
	if depleted:
		_finish_cleared(false)
	else:
		play_harvest_contact(attacker_pos)

	return {
		"hit": true,
		"tool_wear": 2.0 if tool_contact else 0.0,
		"contact_damage": recoil,
		"contact_source": CAGE_TITLE,
		"damage": dmg,
		"dropped": 0,
		"hp": current_hp,
		"max_hp": max_hp,
		"depleted": depleted,
	}


func play_harvest_contact(hit_from: Vector3) -> void:
	if _shake_fx == null:
		_shake_fx = ShakeFXScript.new()
	var at := global_position if is_inside_tree() else position
	var dir_2d := Vector2(at.x - hit_from.x, at.z - hit_from.z)
	if dir_2d.length_squared() > 0.0001:
		dir_2d = dir_2d.normalized()
	else:
		dir_2d = Vector2.ZERO
	_shake_fx.call("add_impulse", 0.11, 0.22, 30.0, 1.8, dir_2d)
	_shake_was_active = true
	set_process(true)


# Called by world_particles.combustion_burst via the "burnable_grass" group.
func scorch(at: Vector3, radius: float) -> void:
	if not is_clearable() or not is_inside_tree():
		return
	var reach := radius + SCORCH_RADIUS_MARGIN
	if global_position.distance_squared_to(at) <= reach * reach:
		ignite_burn()


func ignite() -> void:
	ignite_burn()


func apply_burning(_amount: float = 1.0) -> void:
	ignite_burn()


func ignite_burn() -> void:
	if is_burning or is_cleared:
		return
	is_burning = true
	notify_disturbed()
	_burn_elapsed = 0.0
	_flame_emit_accum = 0.0
	if is_in_group("interactables"):
		remove_from_group("interactables")
	if is_in_group("damageable_entities"):
		remove_from_group("damageable_entities")
	if is_in_group("burnable_grass"):
		remove_from_group("burnable_grass")
	if is_inside_tree():
		get_tree().call_group("world_particles", "actor_flames", global_position + Vector3.UP * 0.65, 0.85, 2.2)
		get_tree().call_group("world_particles", "ember_ash", global_position + Vector3.UP * 0.55, 0.85, 1.0)
	_ensure_local_ash_batch()
	set_process(true)


func _ensure_local_ash_batch() -> void:
	if _local_ash_mm != null:
		return
	var flake := BoxMesh.new()
	flake.size = Vector3.ONE
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	flake.material = mat
	_local_ash_mm = MultiMesh.new()
	_local_ash_mm.transform_format = MultiMesh.TRANSFORM_3D
	_local_ash_mm.use_colors = true
	_local_ash_mm.mesh = flake
	_local_ash_mm.instance_count = 48
	_local_ash_mm.visible_instance_count = 0
	var renderer := MultiMeshInstance3D.new()
	renderer.name = "LocalAshEmbers"
	renderer.multimesh = _local_ash_mm
	renderer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(renderer)


func _process(delta: float) -> void:
	if is_burning:
		_update_burn_animation(delta)
		return
	if _shake_fx != null and _mesh_root != null and is_instance_valid(_mesh_root):
		if bool(_shake_fx.call("is_active")):
			var off: Vector2 = _shake_fx.call("update", delta)
			_mesh_root.position = Vector3(off.x, 0.0, off.y)
			_mesh_root.rotation.x = off.y * 0.45
			_mesh_root.rotation.z = -off.x * 0.45
			_shake_was_active = true
			return
		elif _shake_was_active:
			_mesh_root.position = Vector3.ZERO
			_mesh_root.rotation = Vector3.ZERO
			_shake_was_active = false
	set_process(false)


func _update_burn_animation(delta: float) -> void:
	_burn_elapsed += delta
	var t := clampf(_burn_elapsed / maxf(burn_duration, 0.05), 0.0, 1.0)

	# 1. Ember glow -> dark ash char across all cage materials
	var glow_in := smoothstep(0.0, 0.28, t)
	var char_t := smoothstep(0.30, 0.78, t)
	var ember_fade := 1.0 - smoothstep(0.55, 0.98, t)
	var flicker := 0.82 + 0.18 * sin(_burn_elapsed * 29.0)
	var emission_str := lerpf(0.0, 2.3, glow_in) * ember_fade * flicker
	var emissive_tint := EMBER_COLOR.lerp(Color("#b82a0a"), char_t)
	for i in _materials.size():
		var mat := _materials[i]
		var charred := _base_colors[i].lerp(Color("#9e4a1e"), glow_in * (1.0 - char_t)).lerp(CHAR_ALBEDO, char_t)
		mat.set_shader_parameter("albedo_color", Color(charred.r, charred.g, charred.b, 1.0))
		mat.set_shader_parameter("emission_color", Color(emissive_tint.r, emissive_tint.g, emissive_tint.b, 1.0))
		mat.set_shader_parameter("emission_strength", emission_str)

	# 2. Shrink & crumble downward in the final phase
	if _mesh_root != null and is_instance_valid(_mesh_root):
		var crumble := smoothstep(0.62, 1.0, t)
		var sxz := lerpf(1.0, 0.72, crumble)
		var sy := lerpf(1.0, 0.04, crumble)
		_mesh_root.scale = Vector3(sxz, sy, sxz)
		_mesh_root.position.y = -0.10 * crumble

	# 3. Emit rising ash + ember motes (world_particles + local fallback batch)
	_flame_emit_accum += delta
	if _flame_emit_accum >= 0.09 and t < 0.90:
		_flame_emit_accum = 0.0
		if is_inside_tree():
			var strength := (1.0 - t * 0.75) * 1.4
			get_tree().call_group("world_particles", "actor_flames", global_position + Vector3.UP * lerpf(0.75, 0.25, t), 0.78, strength)
			get_tree().call_group("world_particles", "ember_ash", global_position + Vector3.UP * lerpf(0.65, 0.20, t), 0.85, 0.75)
		_spawn_local_ash_motes(4, t)
	_update_local_ash_motes(delta)

	if t >= 1.0:
		if is_inside_tree():
			get_tree().call_group("world_particles", "dust", global_position + Vector3.UP * 0.25, 0.85, Vector3.UP * 0.6)
		_finish_cleared(true)


func _spawn_local_ash_motes(count: int, burn_progress: float) -> void:
	if _local_ash_mm == null:
		return
	for _i in count:
		if _local_ash_motes.size() >= 48:
			_local_ash_motes.pop_front()
		var ang := _rng.randf_range(0.0, TAU)
		var rad := _rng.randf_range(0.15, 0.92)
		var is_ember := _rng.randf() > (0.35 + burn_progress * 0.45)
		var tint := EMBER_COLOR.lerp(Color("#ffd15c"), _rng.randf()) if is_ember else Color("#524e4c").lerp(Color("#9e9996"), _rng.randf())
		_local_ash_motes.append({
			"pos": Vector3(cos(ang) * rad, _rng.randf_range(0.18, 1.05 * (1.0 - burn_progress * 0.5)), sin(ang) * rad),
			"vel": Vector3(_rng.randf_range(-0.35, 0.35), _rng.randf_range(0.9, 2.2), _rng.randf_range(-0.35, 0.35)),
			"size": _rng.randf_range(0.04, 0.095),
			"tint": tint.srgb_to_linear(),
			"spin": Vector3(_rng.randf_range(-6.0, 6.0), _rng.randf_range(-6.0, 6.0), _rng.randf_range(-6.0, 6.0)),
			"rot": Vector3(_rng.randf_range(0.0, TAU), _rng.randf_range(0.0, TAU), _rng.randf_range(0.0, TAU)),
			"life": _rng.randf_range(0.45, 0.85),
			"age": 0.0,
		})


func _update_local_ash_motes(delta: float) -> void:
	if _local_ash_mm == null:
		return
	for i in range(_local_ash_motes.size() - 1, -1, -1):
		var m := _local_ash_motes[i]
		m.age += delta
		if m.age >= m.life:
			_local_ash_motes.remove_at(i)
			continue
		m.pos += m.vel * delta
		m.rot += m.spin * delta
	for i in _local_ash_motes.size():
		var m := _local_ash_motes[i]
		var s: float = m.size * (1.0 - smoothstep(0.45, 1.0, float(m.age) / float(m.life)))
		_local_ash_mm.set_instance_transform(i, Transform3D(Basis.from_euler(m.rot).scaled_local(Vector3(s, s * 0.55, s)), m.pos))
		_local_ash_mm.set_instance_color(i, m.tint)
	_local_ash_mm.visible_instance_count = _local_ash_motes.size()


func _finish_cleared(by_fire: bool) -> void:
	if is_cleared:
		return
	is_cleared = true
	is_burning = false
	collision_layer = 0
	collision_mask = 0
	if is_in_group("interactables"):
		remove_from_group("interactables")
	if is_in_group("damageable_entities"):
		remove_from_group("damageable_entities")
	if is_in_group("burnable_grass"):
		remove_from_group("burnable_grass")
	_unlock_chest()
	if is_inside_tree():
		if not by_fire:
			get_tree().call_group("world_particles", "harvest_chips", global_position, BARK_PALETTE[0], 5)
			get_tree().call_group("world_particles", "dust", global_position + Vector3.UP * 0.2, 0.65)
		get_tree().call_group(&"harvest_navigation", &"obstacle_changed", self)
	cleared.emit(self, by_fire)
	queue_free()


func get_hover_info(detailed: bool = false) -> Dictionary:
	if is_burning:
		return {
			"title": CAGE_TITLE,
			"body": "正在剧烈燃烧并化为灰烬…",
			"accent": Color(0.98, 0.48, 0.18),
		}
	var lines := PackedStringArray([
		"缠绕宝箱的干枯荆棘，赤手触碰会刺伤；枝条极其干燥易燃。",
		"荆棘完整度 %d / %d" % [ceili(current_hp), roundi(max_hp)],
	])
	if is_guarded:
		lines.append("荆棘根部缠着地上的古代导能沟槽，一旦惊动，能量便会涌向附近的石柱。")
	if detailed:
		lines.append("使用镐或斧可安全清除，或用火焰直接烧毁。")
		lines.append("焦枯脆硬的荆棘缠结体，早已失去往日的韧性与魔力生机。")
	return {
		"title": CAGE_TITLE,
		"body": "\n".join(lines),
		"accent": Color(0.66, 0.54, 0.42),
	}
