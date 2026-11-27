class_name PersistentBase
extends Node3D

signal fuel_changed(new_fuel: float)
signal device_durability_changed(device_id: String, new_durability: float)

var core_fuel_units: float = GameConfig.INITIAL_CORE_FUEL
var core_durability: float = GameConfig.DEVICE_MAX_DURABILITY
var alchemy_durability: float = GameConfig.DEVICE_MAX_DURABILITY

var roof_mesh: MeshInstance3D
var roof_material: Material
var roof_details_root: Node3D
var _roof_detail_meshes: Array[MeshInstance3D] = []
var _roof_detail_materials: Array[Material] = []
var _fan_rotor: Node3D
const ENTRY_HOLD_SECONDS := 0.65
const ENTRY_SLIDE_SECONDS := 1.35
const DOOR_LEAF_TRAVEL := 1.04
var _entry_leaves: Array[CollisionShape3D] = []
var _entry_opening: Tween
var _entry_fraction := 0.0
var _warp_door_locked := false
var door_barrier_body: StaticBody3D
var door_barrier_mesh: MeshInstance3D
var alchemy_station: StaticBody3D
var warp_core: StaticBody3D
var _roof_is_transparent: bool = false
var _roof_alpha: float = 1.0

func _ready() -> void:
	if get_node_or_null("ShipFloor") != null:
		_bind_existing_scene_nodes()
	else:
		_build_ship()
	_build_outpost_details()
	_set_entry_fraction(0.0)
	set_door_locked(false)

func _process(delta: float) -> void:
	if _fan_rotor != null and is_instance_valid(_fan_rotor):
		_fan_rotor.rotation.y += delta * 2.2

func _bind_existing_scene_nodes() -> void:
	var roof_node := get_node_or_null("Roof")
	if roof_node != null:
		roof_mesh = roof_node.get_node_or_null("MeshInstance3D") as MeshInstance3D
		if roof_mesh != null:
			if roof_mesh.material_override != null:
				roof_material = roof_mesh.material_override.duplicate()
				roof_mesh.material_override = roof_material
			else:
				var shm := ShaderMaterial.new()
				shm.shader = load("res://shaders/light_metal_base.gdshader") as Shader
				shm.set_shader_parameter("albedo_color", Color(0.88, 0.91, 0.94, 1.0))
				roof_material = shm
				roof_mesh.material_override = roof_material

	door_barrier_body = get_node_or_null("DoorBarrier") as StaticBody3D
	if door_barrier_body != null:
		door_barrier_mesh = door_barrier_body.get_node_or_null("MeshInstance3D") as MeshInstance3D

	alchemy_station = null

	warp_core = get_node_or_null("WarpCore") as StaticBody3D
	if warp_core != null:
		warp_core.add_to_group("interactables")
		warp_core.set_meta("interact_type", "warp_core")

	# Bind occluder metadata on walls so camera occluder fading works on .tscn nodes too
	for wname in ["WallNorth", "WallWest", "WallEast", "WallSouthL", "WallSouthR"]:
		var w := get_node_or_null(wname)
		if w != null:
			var mi := w.get_node_or_null("MeshInstance3D") as MeshInstance3D
			if mi != null:
				if mi.material_override != null:
					mi.material_override = mi.material_override.duplicate()
				w.add_to_group("occluders")
				w.set_meta("occluder_mesh", mi)

func reset() -> void:
	core_fuel_units = GameConfig.INITIAL_CORE_FUEL
	core_durability = GameConfig.DEVICE_MAX_DURABILITY
	alchemy_durability = GameConfig.DEVICE_MAX_DURABILITY
	if _entry_opening != null:
		_entry_opening.kill()
		_entry_opening = null
	_set_entry_fraction(0.0)
	set_door_locked(false)
	fuel_changed.emit(core_fuel_units)
	device_durability_changed.emit("warp_core", core_durability)
	device_durability_changed.emit("alchemy_station", alchemy_durability)

func set_roof_transparent_smooth(transparent: bool) -> void:
	set_roof_transparent(transparent)

func set_roof_transparent(transparent: bool) -> void:
	var target_a := 0.0 if transparent else 1.0
	if _roof_is_transparent == transparent and is_equal_approx(_roof_alpha, target_a):
		return
	_roof_is_transparent = transparent
	_roof_alpha = target_a
	if roof_mesh != null and is_instance_valid(roof_mesh):
		CameraRig.set_mesh_camera_fade(roof_mesh, transparent, 0.0)
	elif roof_material is ShaderMaterial:
		(roof_material as ShaderMaterial).set_shader_parameter("alpha_override", target_a)
	elif roof_material != null:
		CameraRig._apply_occluded_to_material(roof_material, transparent, target_a)
	for mi in _roof_detail_meshes:
		if is_instance_valid(mi):
			CameraRig.set_mesh_camera_fade(mi, transparent, 0.0)

func set_door_locked(locked: bool) -> void:
	if door_barrier_body == null:
		return
	_warp_door_locked = locked
	var barrier := door_barrier_body.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if barrier != null:
		barrier.disabled = not locked
	if door_barrier_mesh != null:
		door_barrier_mesh.visible = locked
	_sync_door_layer()

func play_entry_opening() -> void:
	if _entry_opening != null or _entry_fraction >= 1.0:
		return
	_entry_opening = create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	_entry_opening.tween_interval(ENTRY_HOLD_SECONDS)
	_entry_opening.tween_method(_set_entry_fraction, 0.0, 1.0, ENTRY_SLIDE_SECONDS) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)

func _set_entry_fraction(value: float) -> void:
	_entry_fraction = value
	for leaf in _entry_leaves:
		var direction := signf(leaf.position.x)
		leaf.position.x = direction * (0.50 + value * DOOR_LEAF_TRAVEL)
		leaf.disabled = value >= 1.0
		leaf.visible = value < 1.0
	_sync_door_layer()

func _sync_door_layer() -> void:
	if door_barrier_body != null:
		door_barrier_body.collision_layer = (1 << 1) if _warp_door_locked or _entry_fraction < 1.0 else 0

func add_core_fuel(amount: float) -> void:
	if amount <= 0.0:
		return
	core_fuel_units += amount
	fuel_changed.emit(core_fuel_units)

func consume_core_fuel(amount: float) -> bool:
	if core_fuel_units + 0.0001 < amount:
		return false
	core_fuel_units = maxf(0.0, core_fuel_units - amount)
	fuel_changed.emit(core_fuel_units)
	return true

func apply_device_decay(device_id: String, amount: float) -> void:
	if amount <= 0.0:
		return
	if device_id == "warp_core":
		var old := core_durability
		core_durability = maxf(0.0, core_durability - amount)
		if core_durability <= 0.001 and old > 0.001:
			core_fuel_units = 0.0
			fuel_changed.emit(core_fuel_units)
		device_durability_changed.emit("warp_core", core_durability)
	elif device_id == "alchemy_station":
		alchemy_durability = maxf(0.0, alchemy_durability - amount)
		device_durability_changed.emit("alchemy_station", alchemy_durability)

func set_device_durability(device_id: String, val: float) -> void:
	val = clampf(val, 0.0, GameConfig.DEVICE_MAX_DURABILITY)
	if device_id == "warp_core":
		core_durability = val
		if core_durability <= 0.001:
			core_fuel_units = 0.0
			fuel_changed.emit(core_fuel_units)
		device_durability_changed.emit("warp_core", core_durability)
	elif device_id == "alchemy_station":
		alchemy_durability = val
		device_durability_changed.emit("alchemy_station", alchemy_durability)

func is_device_broken(device_id: String) -> bool:
	if device_id == "alchemy_station":
		return alchemy_durability <= 0.001
	elif device_id == "warp_core":
		return core_durability <= 0.001
	return false

func repair_device(device_id: String, inventory: Inventory) -> Dictionary:
	var req := [
		{"item_id": "mat_crystal", "count": 1},
		{"item_id": "mat_resin", "count": 1},
	]
	if not inventory.has_ingredients(req):
		return {"ok": false, "reason": "需要 辉能晶×1 + 导能树脂×1"}
	if device_id == "warp_core" and core_durability >= GameConfig.DEVICE_MAX_DURABILITY - 0.1:
		return {"ok": false, "reason": "跃迁核心耐久已满"}
	if device_id == "alchemy_station" and alchemy_durability >= GameConfig.DEVICE_MAX_DURABILITY - 0.1:
		return {"ok": false, "reason": "炼金台耐久已满"}
	if not inventory.consume_ingredients(req):
		return {"ok": false, "reason": "材料扣除失败"}
	if device_id == "warp_core":
		core_durability = minf(GameConfig.DEVICE_MAX_DURABILITY, core_durability + GameConfig.DEVICE_REPAIR_AMOUNT)
		device_durability_changed.emit("warp_core", core_durability)
	elif device_id == "alchemy_station":
		alchemy_durability = minf(GameConfig.DEVICE_MAX_DURABILITY, alchemy_durability + GameConfig.DEVICE_REPAIR_AMOUNT)
		device_durability_changed.emit("alchemy_station", alchemy_durability)
	return {"ok": true}

func get_alchemy_world_pos() -> Vector3:
	return alchemy_station.global_position if alchemy_station != null else Vector3(-1.5, 0.5, -1.5)

func get_core_world_pos() -> Vector3:
	return warp_core.global_position if warp_core != null else Vector3(1.5, 0.5, -1.5)

func get_device_hover_info(device_id: String, detailed: bool, payload: Dictionary = {}) -> Dictionary:
	if device_id == "alchemy_station":
		var dur := int(round(alchemy_durability))
		var st := " [已损坏]" if alchemy_durability <= 0.001 else ""
		if not detailed:
			return {
				"title": "炼金台%s" % st,
				"body": "耐久：%d%% | 左键交互炼制燃料或药剂" % dur,
				"accent": Color(0.68, 0.42, 0.95),
			}
		return {
			"title": "炼金台（舱内设备）%s" % st,
			"body": "耐久：%d%%（修理消耗：辉能晶×1 + 导能树脂×1，恢复 +30%%）\n每次完成炼制消耗 0.1 单位核心燃料。\n可炼制：跃迁燃料（0~4 单位）、轻跃药剂（60s 跳跃增益）。" % dur,
			"accent": Color(0.68, 0.42, 0.95),
		}
	else:
		var dur2 := int(round(core_durability))
		var st2 := " [已损坏]" if core_durability <= 0.001 else ""
		if not detailed:
			return {
				"title": "跃迁核心%s" % st2,
				"body": "油箱：%.2f u | 耐久：%d%% | 左键交互" % [core_fuel_units, dur2],
				"accent": Color(0.28, 0.88, 1.0),
			}
		var l_val := float(payload.get("total_L", 0.0))
		var f_val := int(payload.get("required_F", 0))
		return {
			"title": "跃迁核心（舱内设备）%s" % st2,
			"body": "油箱存量：%.2f u | 耐久：%d%%\n当前总载荷 L = %.1f kg ⇒ 跃迁需燃料 F = %d u\n启动跃迁后立即扣油并锁定 10 秒不可取消倒计时。" % [core_fuel_units, dur2, l_val, f_val],
			"accent": Color(0.28, 0.88, 1.0),
		}

# Fallback builder used only when instantiated bare in headless tests
func _build_ship() -> void:
	var hw := GameConfig.SHIP_HALF_W
	var hd := GameConfig.SHIP_HALF_D
	var h := GameConfig.SHIP_HEIGHT
	var wall_t := 0.26

	var metal_shader := load("res://shaders/light_metal_base.gdshader") as Shader
	var floor_mat := ShaderMaterial.new()
	floor_mat.shader = metal_shader
	floor_mat.set_shader_parameter("albedo_color", Color(0.76, 0.82, 0.89, 1.0))
	var wall_mat := ShaderMaterial.new()
	wall_mat.shader = metal_shader
	wall_mat.set_shader_parameter("albedo_color", Color(0.85, 0.90, 0.95, 1.0))

	_add_static_box("ShipFloor", Vector3(0, -0.05, 0), Vector3(hw * 2.0 + 0.4, 0.2, hd * 2.0 + 0.4), floor_mat, (1 << 0), false)
	_add_static_box("WallNorth", Vector3(0, h * 0.5, -hd), Vector3(hw * 2.0 + wall_t, h, wall_t), wall_mat, (1 << 1) | (1 << 5), true)
	_add_static_box("WallWest", Vector3(-hw, h * 0.5, 0), Vector3(wall_t, h, hd * 2.0), wall_mat, (1 << 1) | (1 << 5), true)
	_add_static_box("WallEast", Vector3(hw, h * 0.5, 0), Vector3(wall_t, h, hd * 2.0), wall_mat, (1 << 1) | (1 << 5), true)

	door_barrier_body = StaticBody3D.new()
	door_barrier_body.name = "DoorBarrier"
	door_barrier_body.position = Vector3(0, 1.2, hd)
	door_barrier_body.collision_layer = 0
	var dc := CollisionShape3D.new()
	var db := BoxShape3D.new()
	db.size = Vector3(2.1, 2.4, 0.25)
	dc.shape = db
	dc.name = "CollisionShape3D"
	door_barrier_body.add_child(dc)
	door_barrier_mesh = MeshInstance3D.new()
	var dbm := BoxMesh.new()
	dbm.size = Vector3(2.1, 2.4, 0.18)
	door_barrier_mesh.mesh = dbm
	door_barrier_mesh.visible = false
	door_barrier_body.add_child(door_barrier_mesh)
	add_child(door_barrier_body)

	alchemy_station = null

	warp_core = StaticBody3D.new()
	warp_core.name = "WarpCore"
	warp_core.position = Vector3(1.45, 0.65, -1.45)
	warp_core.collision_layer = (1 << 1) | (1 << 4)
	warp_core.add_to_group("interactables")
	warp_core.set_meta("interact_type", "warp_core")
	add_child(warp_core)

func _add_static_box(bname: String, pos: Vector3, sz: Vector3, mat: Material, layer: int, occludable: bool) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = bname
	body.position = pos
	body.collision_layer = layer
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = sz
	col.shape = bs
	body.add_child(col)
	var mi := MeshInstance3D.new()
	mi.name = "MeshInstance3D"
	var bm := BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.material_override = mat.duplicate() if occludable else mat
	body.add_child(mi)
	if occludable:
		body.add_to_group("occluders")
		body.set_meta("occluder_mesh", mi)
	add_child(body)
	return body

# ==============================================================================
# Stylized Sci-Fi Outpost Architectural & Prop Details
# ==============================================================================
func _make_metal_mat(
	albedo: Color,
	seam: Color,
	panel_scale: float = 1.0,
	seam_strength: float = 0.36,
	metallic_sheen: float = 0.62,
	bevel_strength: float = 0.22,
	rivet_strength: float = 0.0,
	emission: Color = Color(0, 0, 0, 1),
	emission_strength: float = 0.0
) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/light_metal_base.gdshader") as Shader
	mat.set_shader_parameter("albedo_color", albedo)
	mat.set_shader_parameter("seam_color", seam)
	mat.set_shader_parameter("panel_scale", panel_scale)
	mat.set_shader_parameter("seam_strength", seam_strength)
	mat.set_shader_parameter("metallic_sheen", metallic_sheen)
	mat.set_shader_parameter("bevel_strength", bevel_strength)
	mat.set_shader_parameter("rivet_strength", rivet_strength)
	if emission_strength > 0.001:
		mat.set_shader_parameter("emission_color", emission)
		mat.set_shader_parameter("emission_strength", emission_strength)
	return mat

func _add_detail_box(parent: Node3D, bname: String, pos: Vector3, sz: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO, track_roof: bool = false) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = bname
	var bm := BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.position = pos
	if rot_deg != Vector3.ZERO:
		mi.rotation_degrees = rot_deg
	mi.material_override = mat
	parent.add_child(mi)
	if track_roof:
		_roof_detail_meshes.append(mi)
	return mi

func _add_detail_cyl(parent: Node3D, cname: String, pos: Vector3, top_r: float, bot_r: float, height: float, mat: Material, rot_deg: Vector3 = Vector3.ZERO, radial_segs: int = 12, track_roof: bool = false) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = cname
	var cm := CylinderMesh.new()
	cm.top_radius = top_r
	cm.bottom_radius = bot_r
	cm.height = height
	cm.radial_segments = radial_segs
	mi.mesh = cm
	mi.position = pos
	if rot_deg != Vector3.ZERO:
		mi.rotation_degrees = rot_deg
	mi.material_override = mat
	parent.add_child(mi)
	if track_roof:
		_roof_detail_meshes.append(mi)
	return mi

func _add_detail_sphere(parent: Node3D, sname: String, pos: Vector3, radius: float, mat: Material, track_roof: bool = false) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = sname
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0
	sm.radial_segments = 12
	sm.rings = 6
	mi.mesh = sm
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	if track_roof:
		_roof_detail_meshes.append(mi)
	return mi

func _build_outpost_details() -> void:
	if get_node_or_null("OutpostDetails") != null:
		return

	var hw := GameConfig.SHIP_HALF_W
	var hd := GameConfig.SHIP_HALF_D
	var h := GameConfig.SHIP_HEIGHT

	# Shared stylized materials using light_metal_base.gdshader for cohesive toon lighting
	var light_panel_mat := _make_metal_mat(Color(0.87, 0.90, 0.93), Color(0.56, 0.62, 0.70), 0.9, 0.42, 0.64, 0.24, 0.24)
	var slate_mat := _make_metal_mat(Color(0.40, 0.46, 0.54), Color(0.24, 0.29, 0.36), 1.3, 0.40, 0.72, 0.20, 0.30)
	var gunmetal_mat := _make_metal_mat(Color(0.23, 0.27, 0.33), Color(0.14, 0.17, 0.22), 1.5, 0.32, 0.78, 0.16, 0.0)
	var grate_mat := _make_metal_mat(Color(0.54, 0.60, 0.67), Color(0.32, 0.37, 0.44), 2.0, 0.38, 0.75, 0.18, 0.0)
	var crate_mat := _make_metal_mat(Color(0.45, 0.51, 0.58), Color(0.28, 0.33, 0.40), 1.5, 0.46, 0.55, 0.24, 0.32)
	var stone_mat := _make_metal_mat(Color(0.76, 0.79, 0.82), Color(0.56, 0.60, 0.65), 1.2, 0.22, 0.18, 0.16, 0.0)
	var yellow_mat := _make_metal_mat(Color(0.95, 0.74, 0.18), Color(0.70, 0.50, 0.09), 1.6, 0.26, 0.48, 0.18, 0.0)
	var amber_glow_mat := _make_metal_mat(Color(1.0, 0.84, 0.36), Color(0.95, 0.68, 0.15), 1.0, 0.0, 0.2, 0.0, 0.0, Color(1.0, 0.72, 0.18), 1.65)
	var amber_soft_mat := _make_metal_mat(Color(1.0, 0.82, 0.32), Color(0.92, 0.64, 0.14), 1.0, 0.0, 0.2, 0.0, 0.0, Color(1.0, 0.70, 0.16), 1.35)

	var details := Node3D.new()
	details.name = "OutpostDetails"
	add_child(details)

	_build_corner_buttresses_and_skirt(details, hw, hd, h, slate_mat, gunmetal_mat, amber_soft_mat)
	_build_entry_leaves(light_panel_mat, slate_mat, gunmetal_mat, yellow_mat, amber_soft_mat)
	_build_front_facade_and_entrance(details, hw, hd, h, slate_mat, gunmetal_mat, grate_mat, stone_mat, yellow_mat, amber_glow_mat)
	_build_side_walls_and_conduits(details, hw, hd, h, slate_mat, gunmetal_mat, yellow_mat)
	_build_exterior_props_east(details, hw, crate_mat, slate_mat, gunmetal_mat, yellow_mat, amber_glow_mat)

	var roof_node := get_node_or_null("Roof") as Node3D
	if roof_node != null and roof_node.get_node_or_null("RoofDetails") == null:
		# Duplicate materials for roof details so smooth roof fading does not affect walls or props
		var r_light := light_panel_mat.duplicate() as Material
		var r_slate := slate_mat.duplicate() as Material
		var r_gunmetal := gunmetal_mat.duplicate() as Material
		var r_yellow := yellow_mat.duplicate() as Material
		var r_amber_glow := amber_glow_mat.duplicate() as Material
		var r_amber_soft := amber_soft_mat.duplicate() as Material
		_roof_detail_materials = [r_light, r_slate, r_gunmetal, r_yellow, r_amber_glow, r_amber_soft]
		_build_roof_modules(roof_node, hw, hd, r_light, r_slate, r_gunmetal, r_yellow, r_amber_glow, r_amber_soft)

# Both leaves share the existing door body. Navigation already excludes this
# body when baking the permanent walls, even while the entry doors are closed.
func _build_entry_leaves(armor: Material, slate: Material, gasket: Material, ochre: Material, lamp: Material) -> void:
	var shape := BoxShape3D.new()
	shape.size = Vector3(1.0, 2.58, 0.20)
	for direction: float in [-1.0, 1.0]:
		var leaf := CollisionShape3D.new()
		leaf.name = "EntryLeafLeft" if direction < 0.0 else "EntryLeafRight"
		leaf.shape = shape
		leaf.position = Vector3(direction * 0.50, 0.125, 0.0)
		door_barrier_body.add_child(leaf)
		_entry_leaves.append(leaf)
		_add_detail_box(leaf, "Seal", Vector3.ZERO, Vector3(1.0, 2.58, 0.12), gasket)
		_add_detail_box(leaf, "ArmorPanel", Vector3(direction * 0.015, 0.0, 0.0), Vector3(0.91, 2.47, 0.14), armor)
		# Dark inset viewports, sloped caution bands and recessed kick plates
		# are readable on both the exterior and the cargo-deck side.
		for face: float in [-1.0, 1.0]:
			var side := "Outer" if face > 0 else "Inner"
			var glass_y := 0.51
			_add_detail_box(leaf, "WindowFrame" + side, Vector3(0.0, glass_y, face * 0.076), Vector3(0.79, 0.41, 0.020), gasket)
			_add_detail_box(leaf, "Shutter" + side, Vector3(0.0, glass_y + 0.032, face * 0.091), Vector3(0.67, 0.22, 0.014), slate)
			_add_detail_box(leaf, "WindowLamp" + side, Vector3(-direction * 0.15, glass_y - 0.055, face * 0.102), Vector3(0.30, 0.062, 0.008), lamp)
			var angle := Vector3(0.0, 0.0, direction * 16.0)
			_add_detail_box(leaf, "CautionRecess" + side, Vector3(0, -0.06, face * 0.080), Vector3(0.90, 0.24, 0.015), gasket, angle)
			_add_detail_box(leaf, "CautionEnamel" + side, Vector3(0, -0.06, face * 0.092), Vector3(0.81, 0.125, 0.012), ochre, angle)
			_add_detail_box(leaf, "KickPlate" + side, Vector3(0, -0.95, face * 0.078), Vector3(0.81, 0.37, 0.02), slate)

func _build_corner_buttresses_and_skirt(parent: Node3D, hw: float, hd: float, h: float, slate_mat: Material, gunmetal_mat: Material, amber_soft_mat: Material) -> void:
	var grp := Node3D.new()
	grp.name = "CornerButtresses"
	parent.add_child(grp)

	for cx_sign: float in [-1.0, 1.0]:
		for cz_sign: float in [-1.0, 1.0]:
			var tag := "%s_%s" % ["E" if cx_sign > 0.0 else "W", "S" if cz_sign > 0.0 else "N"]
			var px: float = cx_sign * (hw + 0.04)
			var pz: float = cz_sign * (hd + 0.04)
			# Flared lower buttress boot
			_add_detail_box(grp, "PillarBoot_%s" % tag, Vector3(px, 0.24, pz), Vector3(0.52, 0.48, 0.52), gunmetal_mat)
			# Mid reinforcement clamp band
			_add_detail_box(grp, "PillarBand_%s" % tag, Vector3(px, 1.38, pz), Vector3(0.48, 0.16, 0.48), gunmetal_mat)
			# Upper collar locking into roof
			_add_detail_box(grp, "PillarCap_%s" % tag, Vector3(px, h - 0.14, pz), Vector3(0.50, 0.26, 0.50), slate_mat)
			# Subtle outer bolt plates
			_add_detail_box(grp, "PillarBoltX_%s" % tag, Vector3(px + cx_sign * 0.22, 2.25, pz), Vector3(0.04, 0.28, 0.20), gunmetal_mat)
			_add_detail_box(grp, "PillarBoltZ_%s" % tag, Vector3(px, 2.25, pz + cz_sign * 0.22), Vector3(0.20, 0.28, 0.04), gunmetal_mat)

			# Lower corner warm-amber indicator lights (side-facing on all corners, front-facing on +Z corners)
			_add_detail_box(grp, "SideIndBezel_%s" % tag, Vector3(px + cx_sign * 0.23, 0.44, pz), Vector3(0.06, 0.10, 0.18), gunmetal_mat)
			_add_detail_box(grp, "SideIndLens_%s" % tag, Vector3(px + cx_sign * 0.255, 0.44, pz), Vector3(0.03, 0.055, 0.12), amber_soft_mat)
			if cz_sign > 0.0:
				_add_detail_box(grp, "FrontIndBezel_%s" % tag, Vector3(px, 0.44, pz + 0.23), Vector3(0.18, 0.10, 0.06), gunmetal_mat)
				_add_detail_box(grp, "FrontIndLens_%s" % tag, Vector3(px, 0.44, pz + 0.255), Vector3(0.12, 0.055, 0.03), amber_soft_mat)

	# Perimeter foundation plinth skirting walls cleanly against ground
	_add_detail_box(grp, "BaseSkirtN", Vector3(0.0, 0.11, -(hd + 0.15)), Vector3(hw * 2.0 - 0.28, 0.22, 0.12), gunmetal_mat)
	_add_detail_box(grp, "BaseSkirtW", Vector3(-(hw + 0.15), 0.11, 0.0), Vector3(0.12, 0.22, hd * 2.0 - 0.28), gunmetal_mat)
	_add_detail_box(grp, "BaseSkirtE", Vector3(hw + 0.15, 0.11, 0.0), Vector3(0.12, 0.22, hd * 2.0 - 0.28), gunmetal_mat)
	_add_detail_box(grp, "BaseSkirtSL", Vector3(-1.76, 0.11, hd + 0.15), Vector3(1.26, 0.22, 0.12), gunmetal_mat)
	_add_detail_box(grp, "BaseSkirtSR", Vector3(1.76, 0.11, hd + 0.15), Vector3(1.26, 0.22, 0.12), gunmetal_mat)

func _build_front_facade_and_entrance(
	parent: Node3D,
	_hw: float,
	hd: float,
	h: float,
	slate_mat: Material,
	gunmetal_mat: Material,
	grate_mat: Material,
	stone_mat: Material,
	yellow_mat: Material,
	amber_glow_mat: Material
) -> void:
	var grp := Node3D.new()
	grp.name = "FrontEntrance"
	parent.add_child(grp)

	# Recessed rectangular doorway frame in dark industrial grey
	_add_detail_box(grp, "DoorJambL", Vector3(-1.04, 1.36, hd + 0.03), Vector3(0.16, 2.72, 0.38), gunmetal_mat)
	_add_detail_box(grp, "DoorJambR", Vector3(1.04, 1.36, hd + 0.03), Vector3(0.16, 2.72, 0.38), gunmetal_mat)
	_add_detail_box(grp, "DoorSoffit", Vector3(0.0, 2.68, hd + 0.03), Vector3(2.24, 0.14, 0.38), gunmetal_mat)
	# Overhanging doorway brow canopy + crisp golden-yellow accent bar
	_add_detail_box(grp, "DoorCanopyBrow", Vector3(0.0, h - 0.18, hd + 0.16), Vector3(2.58, 0.22, 0.44), slate_mat)
	_add_detail_box(grp, "DoorCanopyTrim", Vector3(0.0, h - 0.25, hd + 0.39), Vector3(2.24, 0.055, 0.04), yellow_mat)

	# Interior threshold hazard accent blocks flanking CargoThresholdStrip
	_add_detail_box(grp, "ThresholdTrimL", Vector3(-0.92, 0.065, hd - 0.06), Vector3(0.18, 0.03, 0.26), yellow_mat)
	_add_detail_box(grp, "ThresholdTrimR", Vector3(0.92, 0.065, hd - 0.06), Vector3(0.18, 0.03, 0.26), yellow_mat)

	# Two tall vertical glowing warm-amber entrance lamps recessed into dark housings
	for sx: float in [-1.0, 1.0]:
		var side := "R" if sx > 0.0 else "L"
		var lx: float = sx * 1.44
		_add_detail_box(grp, "EntranceLampHousing_%s" % side, Vector3(lx, 1.56, hd + 0.16), Vector3(0.22, 1.18, 0.10), gunmetal_mat)
		_add_detail_box(grp, "EntranceLampCapTop_%s" % side, Vector3(lx, 2.16, hd + 0.18), Vector3(0.24, 0.07, 0.14), slate_mat)
		_add_detail_box(grp, "EntranceLampCapBot_%s" % side, Vector3(lx, 0.96, hd + 0.18), Vector3(0.24, 0.07, 0.14), slate_mat)
		_add_detail_box(grp, "EntranceLampGlow_%s" % side, Vector3(lx, 1.56, hd + 0.19), Vector3(0.11, 1.00, 0.07), amber_glow_mat)

	# Grated metal entry ramp/steps (slatted metal grating + dark side-rails)
	var ramp_grp := Node3D.new()
	ramp_grp.name = "GratedEntryRamp"
	grp.add_child(ramp_grp)
	for i in range(6):
		var slat_z := hd + 0.16 + float(i) * 0.138
		var slat_y := 0.066 - float(i) * 0.0085
		_add_detail_box(ramp_grp, "GrateSlat_%d" % i, Vector3(0.0, slat_y, slat_z), Vector3(2.14, 0.032, 0.095), grate_mat)
	for sx: float in [-1.0, 1.0]:
		var side := "R" if sx > 0.0 else "L"
		_add_detail_box(ramp_grp, "RampRail_%s" % side, Vector3(sx * 1.14, 0.056, hd + 0.50), Vector3(0.12, 0.11, 0.94), gunmetal_mat, Vector3(2.6, 0.0, 0.0))
		_add_detail_box(ramp_grp, "RampRailCap_%s" % side, Vector3(sx * 1.14, 0.038, hd + 0.97), Vector3(0.13, 0.075, 0.06), yellow_mat)

	# 4 flat rounded-rectangle pale grey stepping stones (visual-only, zero collision)
	var stones_grp := Node3D.new()
	stones_grp.name = "SteppingStones"
	grp.add_child(stones_grp)
	var stone_specs := [
		{"pos": Vector3(-0.05, 0.014, hd + 1.32), "sz": Vector3(0.86, 0.028, 0.44), "yaw": 3.0},
		{"pos": Vector3(0.07, 0.014, hd + 1.94), "sz": Vector3(0.82, 0.028, 0.42), "yaw": -4.0},
		{"pos": Vector3(-0.04, 0.014, hd + 2.56), "sz": Vector3(0.84, 0.028, 0.44), "yaw": 2.5},
		{"pos": Vector3(0.05, 0.014, hd + 3.18), "sz": Vector3(0.78, 0.028, 0.40), "yaw": -3.2},
	]
	for idx in range(stone_specs.size()):
		var spec: Dictionary = stone_specs[idx]
		var sp: Vector3 = spec["pos"]
		var ssz: Vector3 = spec["sz"]
		var syaw: float = float(spec["yaw"])
		_add_detail_box(stones_grp, "StepStoneBase_%d" % idx, sp, ssz, slate_mat, Vector3(0.0, syaw, 0.0))
		_add_detail_box(stones_grp, "StepStoneTop_%d" % idx, sp + Vector3(0.0, 0.016, 0.0), Vector3(ssz.x - 0.10, 0.020, ssz.z - 0.08), stone_mat, Vector3(0.0, syaw, 0.0))

func _build_side_walls_and_conduits(parent: Node3D, hw: float, hd: float, h: float, slate_mat: Material, gunmetal_mat: Material, yellow_mat: Material) -> void:
	var grp := Node3D.new()
	grp.name = "WallAccentsAndConduits"
	parent.add_child(grp)

	var stripe_y := 0.88
	var trim_y := 0.985
	var side_len := hd * 2.0 - 0.34
	var back_len := hw * 2.0 - 0.34

	# Golden-yellow horizontal accent stripe + crisp dark pinstripe on West, East, North & outer Front walls
	_add_detail_box(grp, "StripeW", Vector3(-(hw + 0.145), stripe_y, 0.0), Vector3(0.04, 0.16, side_len), yellow_mat)
	_add_detail_box(grp, "StripeTrimW", Vector3(-(hw + 0.142), trim_y, 0.0), Vector3(0.035, 0.04, side_len), gunmetal_mat)

	_add_detail_box(grp, "StripeE", Vector3(hw + 0.145, stripe_y, 0.0), Vector3(0.04, 0.16, side_len), yellow_mat)
	_add_detail_box(grp, "StripeTrimE", Vector3(hw + 0.142, trim_y, 0.0), Vector3(0.035, 0.04, side_len), gunmetal_mat)

	_add_detail_box(grp, "StripeN", Vector3(0.0, stripe_y, -(hd + 0.145)), Vector3(back_len, 0.16, 0.04), yellow_mat)
	_add_detail_box(grp, "StripeTrimN", Vector3(0.0, trim_y, -(hd + 0.142)), Vector3(back_len, 0.04, 0.035), gunmetal_mat)

	# Outer front wall segments between entrance lamps and front corner pillars
	for sx: float in [-1.0, 1.0]:
		var side := "R" if sx > 0.0 else "L"
		_add_detail_box(grp, "StripeFront_%s" % side, Vector3(sx * 1.97, stripe_y, hd + 0.145), Vector3(0.76, 0.16, 0.04), yellow_mat)
		_add_detail_box(grp, "StripeFrontTrim_%s" % side, Vector3(sx * 1.97, trim_y, hd + 0.142), Vector3(0.76, 0.04, 0.035), gunmetal_mat)

	# Vertical industrial conduit pipes running down near the corners
	var pipe_h := h - 0.22
	var pipe_y := 0.22 + pipe_h * 0.5
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var tag := "%s_%s" % ["E" if sx > 0.0 else "W", "S" if sz > 0.0 else "N"]
			var px: float = sx * (hw + 0.18)
			var pz: float = sz * (hd - 0.58)
			_add_detail_cyl(grp, "ConduitPipeSide_%s" % tag, Vector3(px, pipe_y, pz), 0.042, 0.042, pipe_h, slate_mat, Vector3.ZERO, 10)
			for cy: float in [0.55, 1.50, 2.45]:
				_add_detail_box(grp, "ConduitClamp_%s_%d" % [tag, int(cy * 10)], Vector3(sx * (hw + 0.165), cy, pz), Vector3(0.10, 0.07, 0.13), gunmetal_mat)
	for sx: float in [-1.0, 1.0]:
		var tag2 := "E" if sx > 0.0 else "W"
		var px2: float = sx * (hw - 0.58)
		var pz2: float = -(hd + 0.18)
		_add_detail_cyl(grp, "ConduitPipeNorth_%s" % tag2, Vector3(px2, pipe_y, pz2), 0.042, 0.042, pipe_h, slate_mat, Vector3.ZERO, 10)
		for cy: float in [0.55, 1.50, 2.45]:
			_add_detail_box(grp, "ConduitClampN_%s_%d" % [tag2, int(cy * 10)], Vector3(px2, cy, -(hd + 0.165)), Vector3(0.13, 0.07, 0.10), gunmetal_mat)

	# Upper recessed wall louver panels on West and North walls for visual depth from all camera angles
	_add_detail_box(grp, "WallVentFrameW", Vector3(-(hw + 0.145), 2.08, 0.0), Vector3(0.05, 0.54, 1.18), slate_mat)
	for i in range(4):
		_add_detail_box(grp, "WallVentSlatW_%d" % i, Vector3(-(hw + 0.17), 1.90 + float(i) * 0.12, 0.0), Vector3(0.04, 0.05, 1.04), gunmetal_mat)

	_add_detail_box(grp, "WallVentFrameN", Vector3(0.0, 2.08, -(hd + 0.145)), Vector3(1.24, 0.54, 0.05), slate_mat)
	for i in range(4):
		_add_detail_box(grp, "WallVentSlatN_%d" % i, Vector3(0.0, 1.90 + float(i) * 0.12, -(hd + 0.17)), Vector3(1.10, 0.05, 0.04), gunmetal_mat)

func _build_exterior_props_east(
	parent: Node3D,
	hw: float,
	crate_mat: Material,
	slate_mat: Material,
	gunmetal_mat: Material,
	yellow_mat: Material,
	amber_glow_mat: Material
) -> void:
	var grp := Node3D.new()
	grp.name = "EastExteriorProps"
	parent.add_child(grp)

	# Two weathered slate-grey reinforced cargo crates side by side against +X wall
	_build_cargo_crate(grp, "ExteriorCrate_1", Vector3(hw + 0.54, 0.36, -0.34), Vector3(0.68, 0.72, 0.76), 2.5, crate_mat, slate_mat, gunmetal_mat, yellow_mat)
	_build_cargo_crate(grp, "ExteriorCrate_2", Vector3(hw + 0.56, 0.30, 0.52), Vector3(0.64, 0.60, 0.70), -3.0, crate_mat, slate_mat, gunmetal_mat, yellow_mat)

	# Cylindrical glowing amber fuel/power canister next to the crates
	var can_body := StaticBody3D.new()
	can_body.name = "AmberFuelCanister"
	can_body.position = Vector3(hw + 0.50, 0.0, 1.26)
	can_body.collision_layer = (1 << 1)
	can_body.collision_mask = 0
	var can_col := CollisionShape3D.new()
	var can_cs := CylinderShape3D.new()
	can_cs.radius = 0.26
	can_cs.height = 0.92
	can_col.shape = can_cs
	can_col.position = Vector3(0.0, 0.46, 0.0)
	can_body.add_child(can_col)

	_add_detail_cyl(can_body, "BaseCap", Vector3(0.0, 0.07, 0.0), 0.25, 0.26, 0.14, gunmetal_mat, Vector3.ZERO, 14)
	_add_detail_cyl(can_body, "TankBody", Vector3(0.0, 0.40, 0.0), 0.22, 0.22, 0.52, slate_mat, Vector3.ZERO, 14)
	_add_detail_cyl(can_body, "AmberGlowBand", Vector3(0.0, 0.72, 0.0), 0.236, 0.236, 0.13, amber_glow_mat, Vector3.ZERO, 14)
	_add_detail_cyl(can_body, "TopCap", Vector3(0.0, 0.84, 0.0), 0.23, 0.245, 0.11, gunmetal_mat, Vector3.ZERO, 14)
	_add_detail_cyl(can_body, "TopValve", Vector3(0.0, 0.93, 0.0), 0.07, 0.085, 0.08, slate_mat, Vector3.ZERO, 10)
	# 3 vertical dark guard ribs around the canister
	for i in range(3):
		var ang := deg_to_rad(float(i) * 120.0 + 30.0)
		var rx := cos(ang) * 0.235
		var rz := sin(ang) * 0.235
		_add_detail_box(can_body, "GuardRib_%d" % i, Vector3(rx, 0.48, rz), Vector3(0.04, 0.74, 0.04), gunmetal_mat, Vector3(0.0, -rad_to_deg(ang), 0.0))
	grp.add_child(can_body)

func _build_cargo_crate(
	parent: Node3D,
	cname: String,
	pos: Vector3,
	sz: Vector3,
	yaw_deg: float,
	crate_mat: Material,
	slate_mat: Material,
	gunmetal_mat: Material,
	yellow_mat: Material
) -> void:
	var body := StaticBody3D.new()
	body.name = cname
	body.position = pos
	body.rotation_degrees = Vector3(0.0, yaw_deg, 0.0)
	body.collision_layer = (1 << 1)
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = sz
	col.shape = bs
	body.add_child(col)

	# Main crate body + overhanging top lid
	_add_detail_box(body, "Body", Vector3.ZERO, sz, crate_mat)
	_add_detail_box(body, "Lid", Vector3(0.0, sz.y * 0.5 - 0.03, 0.0), Vector3(sz.x + 0.04, 0.09, sz.z + 0.04), slate_mat)
	# 4 dark corner bracket strips
	for sx: float in [-1.0, 1.0]:
		for sz_s: float in [-1.0, 1.0]:
			_add_detail_box(body, "Corner_%d_%d" % [int(sx), int(sz_s)], Vector3(sx * (sz.x * 0.5 - 0.02), 0.0, sz_s * (sz.z * 0.5 - 0.02)), Vector3(0.08, sz.y + 0.02, 0.08), gunmetal_mat)
	# Two subtle golden-yellow straps / latches
	for z_off: float in [-sz.z * 0.24, sz.z * 0.24]:
		_add_detail_box(body, "StrapTop_%d" % int(z_off * 100), Vector3(0.0, sz.y * 0.5 + 0.02, z_off), Vector3(sz.x + 0.06, 0.025, 0.06), yellow_mat)
		_add_detail_box(body, "LatchEast_%d" % int(z_off * 100), Vector3(sz.x * 0.5 + 0.015, 0.10, z_off), Vector3(0.03, 0.22, 0.07), yellow_mat)
	parent.add_child(body)

func _build_roof_modules(
	roof_node: Node3D,
	hw: float,
	hd: float,
	light_panel_mat: Material,
	slate_mat: Material,
	gunmetal_mat: Material,
	yellow_mat: Material,
	amber_glow_mat: Material,
	amber_soft_mat: Material
) -> void:
	roof_details_root = Node3D.new()
	roof_details_root.name = "RoofDetails"
	roof_node.add_child(roof_details_root)

	# Local y = 0.12 is top surface of the Roof BoxMesh (size.y = 0.24)
	var top_y := 0.12
	var edge_x := hw + 0.235
	var edge_z := hd + 0.235

	# 1. Clean raised parapet trim border around perimeter + dark coping & corner blocks
	var parapet_h := 0.18
	var parapet_t := 0.18
	_add_detail_box(roof_details_root, "ParapetN", Vector3(0.0, top_y + parapet_h * 0.5, -edge_z), Vector3(edge_x * 2.0, parapet_h, parapet_t), light_panel_mat, Vector3.ZERO, true)
	_add_detail_box(roof_details_root, "ParapetS", Vector3(0.0, top_y + parapet_h * 0.5, edge_z), Vector3(edge_x * 2.0, parapet_h, parapet_t), light_panel_mat, Vector3.ZERO, true)
	_add_detail_box(roof_details_root, "ParapetW", Vector3(-edge_x, top_y + parapet_h * 0.5, 0.0), Vector3(parapet_t, parapet_h, edge_z * 2.0 - parapet_t), light_panel_mat, Vector3.ZERO, true)
	_add_detail_box(roof_details_root, "ParapetE", Vector3(edge_x, top_y + parapet_h * 0.5, 0.0), Vector3(parapet_t, parapet_h, edge_z * 2.0 - parapet_t), light_panel_mat, Vector3.ZERO, true)

	# Dark top coping rails
	var cope_y := top_y + parapet_h + 0.02
	_add_detail_box(roof_details_root, "CopingN", Vector3(0.0, cope_y, -edge_z), Vector3(edge_x * 2.0 + 0.04, 0.04, parapet_t + 0.04), gunmetal_mat, Vector3.ZERO, true)
	_add_detail_box(roof_details_root, "CopingS", Vector3(0.0, cope_y, edge_z), Vector3(edge_x * 2.0 + 0.04, 0.04, parapet_t + 0.04), gunmetal_mat, Vector3.ZERO, true)
	_add_detail_box(roof_details_root, "CopingW", Vector3(-edge_x, cope_y, 0.0), Vector3(parapet_t + 0.04, 0.04, edge_z * 2.0), gunmetal_mat, Vector3.ZERO, true)
	_add_detail_box(roof_details_root, "CopingE", Vector3(edge_x, cope_y, 0.0), Vector3(parapet_t + 0.04, 0.04, edge_z * 2.0), gunmetal_mat, Vector3.ZERO, true)

	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			_add_detail_box(roof_details_root, "ParapetCorner_%d_%d" % [int(sx), int(sz)], Vector3(sx * edge_x, top_y + 0.12, sz * edge_z), Vector3(0.32, 0.24, 0.32), slate_mat, Vector3.ZERO, true)

	# 2. Segmented raised light-grey roof deck plates
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			_add_detail_box(roof_details_root, "RoofPlate_%d_%d" % [int(sx), int(sz)], Vector3(sx * 1.24, top_y + 0.02, sz * 1.24), Vector3(2.36, 0.04, 2.36), light_panel_mat, Vector3.ZERO, true)

	# 3. Large square industrial cooling fan / vent unit (rear-right roof)
	var fan_grp := Node3D.new()
	fan_grp.name = "CoolingFanUnit"
	fan_grp.position = Vector3(1.10, top_y + 0.04, -1.08)
	roof_details_root.add_child(fan_grp)

	_add_detail_box(fan_grp, "FanHousing", Vector3(0.0, 0.19, 0.0), Vector3(1.54, 0.38, 1.54), light_panel_mat, Vector3.ZERO, true)
	_add_detail_box(fan_grp, "FanBevelTop", Vector3(0.0, 0.42, 0.0), Vector3(1.36, 0.10, 1.36), slate_mat, Vector3.ZERO, true)
	_add_detail_cyl(fan_grp, "FanShroudOuter", Vector3(0.0, 0.47, 0.0), 0.62, 0.64, 0.06, slate_mat, Vector3.ZERO, 16, true)
	_add_detail_cyl(fan_grp, "FanShroudRecess", Vector3(0.0, 0.485, 0.0), 0.55, 0.55, 0.04, gunmetal_mat, Vector3.ZERO, 16, true)

	_fan_rotor = Node3D.new()
	_fan_rotor.name = "FanRotor"
	_fan_rotor.position = Vector3(0.0, 0.51, 0.0)
	fan_grp.add_child(_fan_rotor)
	_add_detail_cyl(_fan_rotor, "Hub", Vector3.ZERO, 0.14, 0.15, 0.10, slate_mat, Vector3.ZERO, 12, true)
	for b in range(6):
		var blade_pivot := Node3D.new()
		blade_pivot.name = "BladePivot_%d" % b
		blade_pivot.rotation_degrees = Vector3(0.0, float(b) * 60.0, 0.0)
		_fan_rotor.add_child(blade_pivot)
		_add_detail_box(blade_pivot, "Blade_%d" % b, Vector3(0.30, 0.0, 0.0), Vector3(0.42, 0.025, 0.14), gunmetal_mat, Vector3(22.0, 0.0, 0.0), true)

	# Side louver slats on +X and +Z faces of the fan unit
	for i in range(3):
		var ly := 0.10 + float(i) * 0.10
		_add_detail_box(fan_grp, "LouverE_%d" % i, Vector3(0.785, ly, 0.0), Vector3(0.04, 0.045, 1.12), gunmetal_mat, Vector3.ZERO, true)
		_add_detail_box(fan_grp, "LouverS_%d" % i, Vector3(0.0, ly, 0.785), Vector3(1.12, 0.045, 0.04), gunmetal_mat, Vector3.ZERO, true)

	# 4. Two smaller dark-grey ribbed heat-sink / louver vents
	_build_roof_heatsink_vent(roof_details_root, "HeatSinkVent_NW", Vector3(-1.26, top_y + 0.04, -1.24), Vector3(1.16, 0.24, 0.90), slate_mat, gunmetal_mat)
	_build_roof_heatsink_vent(roof_details_root, "HeatSinkVent_SE", Vector3(1.22, top_y + 0.04, 1.08), Vector3(1.06, 0.22, 0.84), slate_mat, gunmetal_mat)

	# 5. Yellow-and-dark banded power conduits connecting roof modules
	var cy := top_y + 0.12
	_add_roof_banded_conduit(roof_details_root, "Conduit_NW_Fan", Vector3(-0.68, cy, -1.12), Vector3(0.34, cy, -1.12), 0.062, gunmetal_mat, yellow_mat)
	_add_roof_banded_conduit(roof_details_root, "Conduit_Fan_SE", Vector3(1.16, cy, -0.30), Vector3(1.16, cy, 0.66), 0.062, gunmetal_mat, yellow_mat)
	_add_roof_banded_conduit(roof_details_root, "Conduit_NW_Comms", Vector3(-1.32, cy, -0.78), Vector3(-1.32, cy, 0.98), 0.055, gunmetal_mat, yellow_mat)
	_add_roof_banded_conduit(roof_details_root, "Conduit_Fan_Mast", Vector3(1.86, cy, -1.86), Vector3(2.24, cy, -2.24), 0.052, gunmetal_mat, yellow_mat)

	# 6. Small comms / sensor module on front-left roof with two vertical antennas & warm-amber indicator strip
	var comms := Node3D.new()
	comms.name = "CommsModule"
	comms.position = Vector3(-1.42, top_y + 0.04, 1.34)
	roof_details_root.add_child(comms)
	_add_detail_box(comms, "CommsBody", Vector3(0.0, 0.16, 0.0), Vector3(0.88, 0.32, 0.72), light_panel_mat, Vector3.ZERO, true)
	_add_detail_box(comms, "CommsTopCap", Vector3(0.0, 0.35, 0.0), Vector3(0.74, 0.08, 0.58), slate_mat, Vector3.ZERO, true)
	_add_detail_box(comms, "CommsAmberStrip", Vector3(0.0, 0.22, 0.37), Vector3(0.38, 0.055, 0.04), amber_soft_mat, Vector3.ZERO, true)
	# Two thin vertical antennas with dark base sockets
	_add_detail_cyl(comms, "AntSocket1", Vector3(-0.22, 0.42, -0.14), 0.05, 0.06, 0.08, gunmetal_mat, Vector3.ZERO, 8, true)
	_add_detail_cyl(comms, "AntRod1", Vector3(-0.22, 0.84, -0.14), 0.014, 0.022, 0.80, gunmetal_mat, Vector3.ZERO, 8, true)
	_add_detail_cyl(comms, "AntSocket2", Vector3(0.18, 0.42, -0.14), 0.045, 0.055, 0.08, gunmetal_mat, Vector3.ZERO, 8, true)
	_add_detail_cyl(comms, "AntRod2", Vector3(0.18, 0.72, -0.14), 0.012, 0.020, 0.56, gunmetal_mat, Vector3.ZERO, 8, true)

	# 7. Tall slender radio / beacon mast at rear-right roof corner topped with glowing warm-amber beacon tip
	var mast := Node3D.new()
	mast.name = "BeaconMast"
	mast.position = Vector3(2.26, top_y + 0.04, -2.26)
	roof_details_root.add_child(mast)
	_add_detail_box(mast, "MastBase", Vector3(0.0, 0.12, 0.0), Vector3(0.36, 0.24, 0.36), gunmetal_mat, Vector3.ZERO, true)
	_add_detail_cyl(mast, "MastPole", Vector3(0.0, 1.26, 0.0), 0.024, 0.052, 2.12, slate_mat, Vector3.ZERO, 10, true)
	_add_detail_box(mast, "DipoleBar1", Vector3(0.0, 1.66, 0.0), Vector3(0.44, 0.032, 0.032), gunmetal_mat, Vector3(0.0, 45.0, 0.0), true)
	_add_detail_box(mast, "DipoleBar2", Vector3(0.0, 1.92, 0.0), Vector3(0.30, 0.028, 0.028), gunmetal_mat, Vector3(0.0, -45.0, 0.0), true)
	_add_detail_cyl(mast, "BeaconCollar", Vector3(0.0, 2.33, 0.0), 0.055, 0.055, 0.08, gunmetal_mat, Vector3.ZERO, 10, true)
	_add_detail_sphere(mast, "BeaconGlowTip", Vector3(0.0, 2.43, 0.0), 0.098, amber_glow_mat, true)
	# Secondary whip antenna
	_add_detail_cyl(mast, "SecondaryWhip", Vector3(0.11, 0.78, -0.09), 0.010, 0.016, 1.12, gunmetal_mat, Vector3.ZERO, 8, true)

func _build_roof_heatsink_vent(parent: Node3D, vname: String, pos: Vector3, sz: Vector3, slate_mat: Material, gunmetal_mat: Material) -> void:
	var grp := Node3D.new()
	grp.name = vname
	grp.position = pos
	parent.add_child(grp)
	_add_detail_box(grp, "Base", Vector3(0.0, sz.y * 0.5, 0.0), sz, slate_mat, Vector3.ZERO, true)
	var fin_count := 5
	for i in range(fin_count):
		var t := (float(i) / float(fin_count - 1)) - 0.5
		var fz := t * (sz.z - 0.16)
		_add_detail_box(grp, "Fin_%d" % i, Vector3(0.0, sz.y + 0.045, fz), Vector3(sz.x - 0.12, 0.09, 0.065), gunmetal_mat, Vector3.ZERO, true)

func _add_roof_banded_conduit(parent: Node3D, cname: String, p_from: Vector3, p_to: Vector3, radius: float, pipe_mat: Material, band_mat: Material) -> void:
	var delta := p_to - p_from
	var dist := delta.length()
	if dist < 0.05:
		return
	var mid := (p_from + p_to) * 0.5
	var dir := delta / dist
	var yaw := rad_to_deg(atan2(dir.x, dir.z))

	var grp := Node3D.new()
	grp.name = cname
	grp.position = mid
	grp.rotation_degrees = Vector3(0.0, yaw, 0.0)
	parent.add_child(grp)

	# Main dark pipe aligned along local Z (CylinderMesh defaults to Y, rotate X by 90°)
	_add_detail_cyl(grp, "Pipe", Vector3.ZERO, radius, radius, dist, pipe_mat, Vector3(90.0, 0.0, 0.0), 10, true)
	# Crisp golden-yellow bands spaced along the conduit
	var band_count := maxi(2, int(floor(dist / 0.34)))
	for i in range(band_count):
		var t := (float(i) + 0.5) / float(band_count) - 0.5
		_add_detail_cyl(grp, "Band_%d" % i, Vector3(0.0, 0.0, t * (dist - 0.14)), radius + 0.014, radius + 0.014, 0.13, band_mat, Vector3(90.0, 0.0, 0.0), 10, true)
	# End junction fittings
	_add_detail_box(grp, "FittingA", Vector3(0.0, 0.0, -dist * 0.5), Vector3(radius * 2.5, radius * 2.5, 0.10), pipe_mat, Vector3.ZERO, true)
	_add_detail_box(grp, "FittingB", Vector3(0.0, 0.0, dist * 0.5), Vector3(radius * 2.5, radius * 2.5, 0.10), pipe_mat, Vector3.ZERO, true)
