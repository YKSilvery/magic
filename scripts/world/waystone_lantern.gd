class_name WaystoneLantern
extends StaticBody3D

# Indestructible ancient stone lantern that illuminates the path toward child targets
# (next waystone lanterns or terminal landmarks) with a Boids-driven LanternGuideStream.

signal lantern_lit(lantern: WaystoneLantern, actor: Node3D, variant: String, first_time: bool)

const GuideStream := preload("res://scripts/visual/lantern_guide_stream.gd")
const STREAM_REPLAY_COOLDOWN := 2.5
const WICK_LOCAL_POS := Vector3(0.0, 2.34, 0.0)

const STONE_BODY_COLOR := Color("#a5a89b")
const STONE_DARK_COLOR := Color("#6f766d")
const STONE_CAP_COLOR := Color("#b6b6a6")
const UNLIT_WICK_ALBEDO := Color("#464d52")
const UNLIT_WICK_EMISSION := Color("#76867e")

const VALID_VARIANTS := ["normal", "swift", "vital", "cache"]

var lantern_variant: String = "normal"
var child_targets: Array[Vector3] = []
var node_id: int = -1
var graph_depth: int = 0
var is_collapsed_disabled: bool = false

var _ground_tint: Color = Color(0.45, 0.56, 0.40)
var _is_lit: bool = false
var _is_collapsed: bool = false
var _stream_cooldown: float = 0.0
var _pulse_clock: float = 0.0
var _ignition_flash: float = 0.0
var _visuals_built: bool = false

var _mesh_root: Node3D = null
var _wick_mesh: MeshInstance3D = null
var _wick_halo_mesh: MeshInstance3D = null
var _wick_mat: ShaderMaterial = null
var _wick_halo_mat: StandardMaterial3D = null
var _omni_light: OmniLight3D = null
var _toon_materials: Array[ShaderMaterial] = []
var _variant_emissive_mats: Array[ShaderMaterial] = []
var _variant_emissive_base: Array[float] = []


func _init() -> void:
	collision_layer = (1 << 1) | (1 << 4)
	collision_mask = 0
	add_to_group("waystone_lanterns")
	add_to_group("interactables")
	add_to_group("world_fixtures")
	set_meta("interact_type", "waystone_lantern")
	set_meta("interact_radius_bonus", 0.55)


func _enter_tree() -> void:
	add_to_group("waystone_lanterns")
	add_to_group("interactables")
	add_to_group("world_fixtures")
	set_meta("interact_type", "waystone_lantern")
	set_meta("interact_radius_bonus", 0.55)


func _ready() -> void:
	collision_layer = (1 << 1) | (1 << 4)
	collision_mask = 0
	_ensure_collider()
	_rebuild_visuals()
	_apply_visual_state()
	set_process(true)


func setup_lantern(
		targets: Array[Vector3],
		variant: String = "normal",
		ground_tint: Color = Color(0.45, 0.56, 0.40),
		id: int = -1,
		depth: int = 0) -> void:
	child_targets = targets.duplicate()
	lantern_variant = variant if variant in VALID_VARIANTS else "normal"
	_ground_tint = ground_tint
	node_id = id
	graph_depth = depth
	if is_node_ready():
		_rebuild_visuals()
		_apply_visual_state()


func is_lit() -> bool:
	return _is_lit and not _is_collapsed


func is_collapsed() -> bool:
	return _is_collapsed


func set_collapsed_state(collapsed: bool) -> void:
	set_collapsed(collapsed)


func set_collapsed(collapsed: bool) -> void:
	if _is_collapsed == collapsed and is_collapsed_disabled == collapsed:
		return
	_is_collapsed = collapsed
	is_collapsed_disabled = collapsed
	if _is_collapsed:
		_ignition_flash = 0.0
	if is_node_ready():
		_apply_visual_state()


func set_lit_state_silent(lit: bool) -> void:
	_is_lit = lit
	_ignition_flash = 0.0
	if is_node_ready():
		_apply_visual_state()


func light_lantern(
		actor: Node3D = null,
		emit_stream: bool = true,
		is_first_time_override: int = -1) -> Dictionary:
	if _is_collapsed:
		return {"lit": false, "collapsed": true}

	var first_time: bool
	if is_first_time_override == 1:
		first_time = true
	elif is_first_time_override == 0:
		first_time = false
	else:
		first_time = not _is_lit

	if first_time:
		_is_lit = true
		_ignition_flash = 1.0
		if is_node_ready():
			_apply_visual_state()
		lantern_lit.emit(self, actor, lantern_variant, true)
		if emit_stream:
			_emit_guide_streams()
			_stream_cooldown = STREAM_REPLAY_COOLDOWN
		return {"lit": true, "first_time": true, "variant": lantern_variant}

	# Already lit: never re-award, optionally replay guiding streams with cooldown.
	if not _is_lit:
		_is_lit = true
		if is_node_ready():
			_apply_visual_state()
	if emit_stream and _stream_cooldown <= 0.0:
		_ignition_flash = 0.45
		_emit_guide_streams()
		_stream_cooldown = STREAM_REPLAY_COOLDOWN
	return {"lit": true, "first_time": false, "variant": lantern_variant}


func get_hover_title() -> String:
	var base := _get_variant_title()
	if _is_collapsed:
		return "%s [已褪色]" % base
	if _is_lit:
		return "%s [已点亮]" % base
	return base


func get_hover_description() -> String:
	if _is_collapsed:
		return "石灯已被褪色侵蚀，灯芯彻底熄灭，无法再被点亮。"
	var feature := _get_variant_feature_hint()
	if _is_lit:
		if not child_targets.is_empty():
			return "温暖的灯火正照亮四周。%s\n再次交互可重播引路光流。" % feature
		return "温暖的灯火正照亮四周。%s" % feature
	if not child_targets.is_empty():
		return "古老而未燃的石灯。%s\n交互点亮灯芯，并释放引路光流指向前方。" % feature
	return "古老而未燃的石灯。%s\n交互点亮灯芯照亮前路。" % feature


func get_hover_info(_detailed: bool = false) -> Dictionary:
	var accent := Color(0.62, 0.64, 0.66) if _is_collapsed else _get_variant_light_color()
	return {
		"title": get_hover_title(),
		"body": get_hover_description(),
		"accent": accent,
	}


func _process(delta: float) -> void:
	if _stream_cooldown > 0.0:
		_stream_cooldown = maxf(0.0, _stream_cooldown - delta)
	if _ignition_flash > 0.0:
		_ignition_flash = maxf(0.0, _ignition_flash - delta * 2.4)
	if not _visuals_built or _is_collapsed:
		return

	_pulse_clock += delta
	if _is_lit:
		var breath := 0.5 + 0.5 * sin(_pulse_clock * 2.9 + float(node_id) * 0.7)
		var micro := 0.5 + 0.5 * sin(_pulse_clock * 7.3 + float(node_id) * 1.9)
		var flash := _ignition_flash * 1.4
		if _wick_mat != null:
			_wick_mat.set_shader_parameter("emission_strength", 2.15 + breath * 0.35 + micro * 0.14 + flash)
		if _omni_light != null:
			_omni_light.light_energy = 2.35 + breath * 0.30 + micro * 0.10 + flash * 1.15
		if _wick_halo_mesh != null:
			var sc := 1.0 + breath * 0.08 + _ignition_flash * 0.42
			_wick_halo_mesh.scale = Vector3.ONE * sc
	else:
		# Subtle dormant breathing so unlit lanterns feel ancient yet alive.
		var idle_breath := 0.5 + 0.5 * sin(_pulse_clock * 1.55 + float(node_id) * 0.9)
		if _wick_mat != null:
			_wick_mat.set_shader_parameter("emission_strength", 0.05 + idle_breath * 0.11)


func _emit_guide_streams() -> void:
	var parent_node := get_parent()
	if parent_node == null:
		return
	var wick_world := to_global(WICK_LOCAL_POS) if is_inside_tree() else (position + WICK_LOCAL_POS)
	var stream_col := _get_variant_stream_color()
	if child_targets.is_empty():
		var leaf_seed := (node_id * 928371) ^ 0x51A7 ^ int(Time.get_ticks_msec() & 0xFFFF)
		GuideStream.spawn_ambient_burst(parent_node, wick_world, stream_col, leaf_seed)
		return
	for idx in child_targets.size():
		var target_pos := child_targets[idx]
		var seed_val := (node_id * 928371) ^ (idx * 31337) ^ int(Time.get_ticks_msec() & 0xFFFF)
		GuideStream.spawn_stream(parent_node, wick_world, target_pos, stream_col, seed_val)


func _ensure_collider() -> void:
	var col := get_node_or_null("CollisionShape3D") as CollisionShape3D
	if col == null:
		col = CollisionShape3D.new()
		col.name = "CollisionShape3D"
		add_child(col)
	var cyl := CylinderShape3D.new()
	cyl.radius = 0.34
	cyl.height = 2.95
	col.shape = cyl
	col.position = Vector3(0.0, 1.475, 0.0)


func _rebuild_visuals() -> void:
	if _mesh_root != null and is_instance_valid(_mesh_root):
		remove_child(_mesh_root)
		_mesh_root.queue_free()
	if _omni_light != null and is_instance_valid(_omni_light):
		remove_child(_omni_light)
		_omni_light.queue_free()

	_toon_materials.clear()
	_variant_emissive_mats.clear()
	_variant_emissive_base.clear()

	_mesh_root = Node3D.new()
	_mesh_root.name = "LanternModel"
	add_child(_mesh_root)

	var stone_mat := _make_tracked_toon_mat(STONE_BODY_COLOR, Color.BLACK, 0.0, 0.14, 0.14)
	var dark_mat := _make_tracked_toon_mat(STONE_DARK_COLOR, Color.BLACK, 0.0, 0.10, 0.10)
	var cap_mat := _make_tracked_toon_mat(STONE_CAP_COLOR, Color.BLACK, 0.0, 0.16, 0.16)
	var moss_col := _ground_tint.lerp(Color("#7c9e58"), 0.55)
	var moss_mat := _make_tracked_toon_mat(moss_col, Color.BLACK, 0.0, 0.08, 0.14)

	# 1. Narrow stepped octagonal plinth (crisp vertical transition, max radius ~0.40m)
	var base_slab := CylinderMesh.new()
	base_slab.top_radius = 0.35
	base_slab.bottom_radius = 0.40
	base_slab.height = 0.18
	base_slab.radial_segments = 8
	base_slab.rings = 0
	_add_part(_mesh_root, "BasePlinth", base_slab, Vector3(0.0, 0.09, 0.0), Vector3.ZERO, dark_mat)

	var base_collar := CylinderMesh.new()
	base_collar.top_radius = 0.23
	base_collar.bottom_radius = 0.29
	base_collar.height = 0.14
	base_collar.radial_segments = 8
	base_collar.rings = 0
	_add_part(_mesh_root, "BaseCollar", base_collar, Vector3(0.0, 0.25, 0.0), Vector3.ZERO, stone_mat)

	var base_neck := CylinderMesh.new()
	base_neck.top_radius = 0.16
	base_neck.bottom_radius = 0.20
	base_neck.height = 0.10
	base_neck.radial_segments = 8
	base_neck.rings = 0
	_add_part(_mesh_root, "BaseNeck", base_neck, Vector3(0.0, 0.37, 0.0), Vector3.ZERO, dark_mat)

	# 2. Tall, slender stone pillar with subtle waist & accent ring (radius 0.13~0.16m)
	var shaft_lower := CylinderMesh.new()
	shaft_lower.top_radius = 0.132
	shaft_lower.bottom_radius = 0.16
	shaft_lower.height = 0.72
	shaft_lower.radial_segments = 8
	shaft_lower.rings = 0
	_add_part(_mesh_root, "PillarShaftLower", shaft_lower, Vector3(0.0, 0.78, 0.0), Vector3.ZERO, stone_mat)

	var mid_ring := CylinderMesh.new()
	mid_ring.top_radius = 0.165
	mid_ring.bottom_radius = 0.165
	mid_ring.height = 0.07
	mid_ring.radial_segments = 8
	mid_ring.rings = 0
	_add_part(_mesh_root, "PillarRing", mid_ring, Vector3(0.0, 1.16, 0.0), Vector3.ZERO, dark_mat)

	var shaft_upper := CylinderMesh.new()
	shaft_upper.top_radius = 0.15
	shaft_upper.bottom_radius = 0.135
	shaft_upper.height = 0.68
	shaft_upper.radial_segments = 8
	shaft_upper.rings = 0
	_add_part(_mesh_root, "PillarShaftUpper", shaft_upper, Vector3(0.0, 1.53, 0.0), Vector3.ZERO, stone_mat)

	# 3. Graceful flared firebox tray (Chuudai)
	var tray := CylinderMesh.new()
	tray.top_radius = 0.31
	tray.bottom_radius = 0.155
	tray.height = 0.15
	tray.radial_segments = 8
	tray.rings = 0
	_add_part(_mesh_root, "FireboxTray", tray, Vector3(0.0, 1.945, 0.0), Vector3.ZERO, cap_mat)

	var tray_lip := CylinderMesh.new()
	tray_lip.top_radius = 0.29
	tray_lip.bottom_radius = 0.31
	tray_lip.height = 0.05
	tray_lip.radial_segments = 8
	tray_lip.rings = 0
	_add_part(_mesh_root, "FireboxLip", tray_lip, Vector3(0.0, 2.045, 0.0), Vector3.ZERO, dark_mat)

	# 4. Tall, slender openwork lantern chamber (4 fine corner mullions + upper lintel)
	for i in 4:
		var ang := PI * 0.25 + float(i) * PI * 0.5
		var mullion := BoxMesh.new()
		mullion.size = Vector3(0.048, 0.56, 0.048)
		_add_part(
			_mesh_root,
			"ChamberMullion_%d" % i,
			mullion,
			Vector3(cos(ang) * 0.205, 2.34, sin(ang) * 0.205),
			Vector3(0.0, -ang, 0.0),
			dark_mat
		)

	var lintel := CylinderMesh.new()
	lintel.top_radius = 0.29
	lintel.bottom_radius = 0.27
	lintel.height = 0.07
	lintel.radial_segments = 8
	lintel.rings = 0
	_add_part(_mesh_root, "ChamberLintel", lintel, Vector3(0.0, 2.635, 0.0), Vector3.ZERO, dark_mat)

	# 5. Light upturned pagoda eaves roof (Kasa) + slender finial (Hoju), total height ~3.08m
	_add_part(_mesh_root, "EavesRoof", _build_upturned_roof_mesh(), Vector3.ZERO, Vector3.ZERO, cap_mat)

	var finial_base := CylinderMesh.new()
	finial_base.top_radius = 0.08
	finial_base.bottom_radius = 0.115
	finial_base.height = 0.06
	finial_base.radial_segments = 8
	finial_base.rings = 0
	_add_part(_mesh_root, "FinialBase", finial_base, Vector3(0.0, 2.94, 0.0), Vector3.ZERO, dark_mat)

	var finial_tip := CylinderMesh.new()
	finial_tip.top_radius = 0.010
	finial_tip.bottom_radius = 0.068
	finial_tip.height = 0.12
	finial_tip.radial_segments = 8
	finial_tip.rings = 0
	_add_part(_mesh_root, "FinialTip", finial_tip, Vector3(0.0, 3.02, 0.0), Vector3.ZERO, cap_mat)

	# Subtle weathering moss patch on eaves roof
	var roof_moss := BoxMesh.new()
	roof_moss.size = Vector3(0.16, 0.035, 0.14)
	_add_part(_mesh_root, "RoofMoss", roof_moss, Vector3(-0.14, 2.80, 0.11), Vector3(0.20, 0.35, 0.18), moss_mat)

	# 6. Inner wick crystal orb + daytime-visible additive glow halo
	_wick_mat = _make_tracked_toon_mat(UNLIT_WICK_ALBEDO, UNLIT_WICK_EMISSION, 0.08, 0.55, 0.35)
	var wick_orb := SphereMesh.new()
	wick_orb.radius = 0.115
	wick_orb.height = 0.30
	wick_orb.radial_segments = 8
	wick_orb.rings = 4
	_wick_mesh = _add_part(_mesh_root, "WickCrystal", wick_orb, WICK_LOCAL_POS, Vector3.ZERO, _wick_mat)

	_wick_halo_mesh = _make_halo(_mesh_root, _get_variant_light_color())
	_wick_halo_mat = _wick_halo_mesh.material_override as StandardMaterial3D
	_wick_halo_mesh.visible = false

	# 7. Variant-specific visual landmarks
	_build_variant_details(_mesh_root)

	# 8. OmniLight3D for warm illumination when lit
	_omni_light = _make_light(_get_variant_light_color())
	_omni_light.visible = false
	add_child(_omni_light)

	_bind_toon_world_fixtures(self)
	_visuals_built = true


static func _make_halo(parent: Node3D, halo_col: Color) -> MeshInstance3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.cull_mode = BaseMaterial3D.CULL_FRONT
	mat.render_priority = 8
	mat.albedo_color = Color(halo_col.r, halo_col.g, halo_col.b, 0.42)
	var halo_sphere := SphereMesh.new()
	halo_sphere.radius = 0.21
	halo_sphere.height = 0.44
	halo_sphere.radial_segments = 10
	halo_sphere.rings = 6
	var halo := _add_part(parent, "WickGlowHalo", halo_sphere, WICK_LOCAL_POS, Vector3.ZERO, mat)
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return halo


static func _make_light(color: Color) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.name = "LanternOmniLight"
	light.position = WICK_LOCAL_POS + Vector3(0.0, 0.04, 0.0)
	light.light_color = color
	light.light_energy = 0.0
	light.omni_range = 11.5
	light.omni_attenuation = 1.25
	light.shadow_enabled = false
	return light


static func prewarm_visuals(parent: Node3D) -> void:
	# Render the same resources without registering an interactable or awarding loot.
	var color := Color(1.0, 0.86, 0.44)
	_make_halo(parent, color)
	var light := _make_light(color)
	light.light_energy = 2.45
	parent.add_child(light)
	var origin := parent.to_global(WICK_LOCAL_POS)
	GuideStream.spawn_stream(parent, origin, origin + Vector3.RIGHT * 4.0, color, 1)
	GuideStream.spawn_ambient_burst(parent, origin, color, 2)


func _build_variant_details(parent: Node3D) -> void:
	match lantern_variant:
		"swift":
			# Bright cyan crystal clusters embedded snugly around the narrow stone plinth.
			var cyan_mat := _make_tracked_toon_mat(Color("#7ef8ff"), Color("#3de8ff"), 0.72, 0.65, 0.40)
			_variant_emissive_mats.append(cyan_mat)
			_variant_emissive_base.append(0.72)
			var crystal_specs := [
				[0.35, 0.33, 0.095, 0.48, 0.24],
				[0.72, 0.36, 0.072, 0.34, -0.20],
				[2.40, 0.34, 0.090, 0.44, 0.22],
				[2.78, 0.37, 0.068, 0.30, -0.18],
				[4.55, 0.33, 0.085, 0.40, 0.20],
			]
			for i in crystal_specs.size():
				var s: Array = crystal_specs[i]
				var ang: float = s[0]
				var rad: float = s[1]
				var r_bot: float = s[2]
				var h: float = s[3]
				var tilt: float = s[4]
				var prism := CylinderMesh.new()
				prism.top_radius = 0.010
				prism.bottom_radius = r_bot
				prism.height = h
				prism.radial_segments = 5
				prism.rings = 0
				_add_part(
					parent,
					"SwiftCrystal_%d" % i,
					prism,
					Vector3(cos(ang) * rad, h * 0.44 + 0.03, sin(ang) * rad),
					Vector3(sin(ang) * tilt, -ang, -cos(ang) * tilt),
					cyan_mat
				)
		"vital":
			# Vibrant green moss vines spiraling up the slender pillar + glowing spore-buds.
			var vine_mat := _make_tracked_toon_mat(Color("#55be48"), Color("#2a6a24"), 0.14, 0.14, 0.22)
			_variant_emissive_mats.append(vine_mat)
			_variant_emissive_base.append(0.14)
			var spore_mat := _make_tracked_toon_mat(Color("#c4ff78"), Color("#8eff52"), 0.92, 0.30, 0.35)
			_variant_emissive_mats.append(spore_mat)
			_variant_emissive_base.append(0.92)
			for i in 14:
				var t := float(i) / 13.0
				var ang := t * TAU * 2.15
				var y := lerpf(0.44, 1.82, t)
				var r := lerpf(0.168, 0.152, t)
				var moss_clump := SphereMesh.new()
				moss_clump.radius = 0.064
				moss_clump.height = 0.095
				moss_clump.radial_segments = 6
				moss_clump.rings = 3
				_add_part(
					parent,
					"VitalMoss_%d" % i,
					moss_clump,
					Vector3(cos(ang) * r, y, sin(ang) * r),
					Vector3(0.0, -ang, 0.0),
					vine_mat
				)
				if i % 2 == 0:
					var spore := SphereMesh.new()
					spore.radius = 0.036
					spore.height = 0.072
					spore.radial_segments = 6
					spore.rings = 3
					_add_part(
						parent,
						"VitalSpore_%d" % i,
						spore,
						Vector3(cos(ang) * (r + 0.052), y + 0.025, sin(ang) * (r + 0.052)),
						Vector3.ZERO,
						spore_mat
					)
		"cache":
			# Half-buried ancient bronze gears and crystal shards tucked close to the narrow plinth.
			var bronze_mat := _make_tracked_toon_mat(Color("#c79546"), Color("#6e4c1a"), 0.10, 0.62, 0.32)
			_variant_emissive_mats.append(bronze_mat)
			_variant_emissive_base.append(0.10)
			var shard_mat := _make_tracked_toon_mat(Color("#ffd97d"), Color("#ffad38"), 0.65, 0.58, 0.36)
			_variant_emissive_mats.append(shard_mat)
			_variant_emissive_base.append(0.65)

			_add_bronze_gear(parent, "CacheGear_0", Vector3(0.35, 0.10, 0.16), Vector3(0.62, 0.42, 0.22), 0.16, bronze_mat)
			_add_bronze_gear(parent, "CacheGear_1", Vector3(-0.33, 0.08, -0.18), Vector3(-0.48, 1.15, 0.35), 0.13, bronze_mat)

			for i in 4:
				var ang := 1.45 + float(i) * 1.45
				var shard := CylinderMesh.new()
				shard.top_radius = 0.007
				shard.bottom_radius = 0.050
				shard.height = 0.24 + float(i % 2) * 0.08
				shard.radial_segments = 4
				shard.rings = 0
				_add_part(
					parent,
					"CacheShard_%d" % i,
					shard,
					Vector3(cos(ang) * 0.37, shard.height * 0.38, sin(ang) * 0.37),
					Vector3(0.26, ang, -0.18),
					shard_mat
				)


func _add_bronze_gear(
		parent: Node3D,
		gear_name: String,
		pos: Vector3,
		rot: Vector3,
		radius: float,
		mat: Material) -> void:
	var gear_root := Node3D.new()
	gear_root.name = gear_name
	gear_root.position = pos
	gear_root.rotation = rot
	parent.add_child(gear_root)

	var disc := CylinderMesh.new()
	disc.top_radius = radius
	disc.bottom_radius = radius
	disc.height = 0.055
	disc.radial_segments = 10
	disc.rings = 0
	_add_part(gear_root, "Disc", disc, Vector3.ZERO, Vector3.ZERO, mat)

	for t in 6:
		var ang := float(t) * TAU / 6.0
		var tooth := BoxMesh.new()
		tooth.size = Vector3(radius * 0.36, 0.052, radius * 0.32)
		_add_part(
			gear_root,
			"Tooth_%d" % t,
			tooth,
			Vector3(cos(ang) * (radius + radius * 0.12), 0.0, sin(ang) * (radius + radius * 0.12)),
			Vector3(0.0, -ang, 0.0),
			mat
		)


func _apply_visual_state() -> void:
	var decay := 1.0 if _is_collapsed else 0.0
	for mat in _toon_materials:
		if mat != null:
			mat.set_shader_parameter("collapse_decay", decay)

	for i in _variant_emissive_mats.size():
		var em_mat := _variant_emissive_mats[i]
		if em_mat != null:
			em_mat.set_shader_parameter("emission_strength", 0.0 if _is_collapsed else _variant_emissive_base[i])

	var lit_active := _is_lit and not _is_collapsed
	if _wick_mat != null:
		if _is_collapsed:
			_wick_mat.set_shader_parameter("albedo_color", Color(0.30, 0.31, 0.33, 1.0))
			_wick_mat.set_shader_parameter("emission_color", Color(0.0, 0.0, 0.0, 1.0))
			_wick_mat.set_shader_parameter("emission_strength", 0.0)
		elif lit_active:
			var wick_albedo := _get_variant_wick_albedo()
			var wick_emit := _get_variant_light_color()
			_wick_mat.set_shader_parameter("albedo_color", Color(wick_albedo.r, wick_albedo.g, wick_albedo.b, 1.0))
			_wick_mat.set_shader_parameter("emission_color", Color(wick_emit.r, wick_emit.g, wick_emit.b, 1.0))
			_wick_mat.set_shader_parameter("emission_strength", 2.35 + _ignition_flash * 1.4)
		else:
			_wick_mat.set_shader_parameter("albedo_color", Color(UNLIT_WICK_ALBEDO.r, UNLIT_WICK_ALBEDO.g, UNLIT_WICK_ALBEDO.b, 1.0))
			_wick_mat.set_shader_parameter("emission_color", Color(UNLIT_WICK_EMISSION.r, UNLIT_WICK_EMISSION.g, UNLIT_WICK_EMISSION.b, 1.0))
			_wick_mat.set_shader_parameter("emission_strength", 0.08)

	if _wick_halo_mesh != null:
		_wick_halo_mesh.visible = lit_active
		if _wick_halo_mat != null:
			var hc := _get_variant_light_color()
			_wick_halo_mat.albedo_color = Color(hc.r, hc.g, hc.b, 0.44)

	if _omni_light != null:
		_omni_light.light_color = _get_variant_light_color()
		_omni_light.visible = lit_active
		_omni_light.light_energy = 2.45 if lit_active else 0.0


func _make_tracked_toon_mat(
		col: Color,
		emission_col: Color = Color.BLACK,
		emission_strength: float = 0.0,
		spec_strength: float = 0.16,
		rim_strength: float = 0.14) -> ShaderMaterial:
	var mat := ItemMeshBuilder.make_toon_material(col, emission_col, emission_strength, spec_strength, rim_strength)
	_toon_materials.append(mat)
	return mat


func _get_variant_title() -> String:
	match lantern_variant:
		"swift":
			return "疾风石灯"
		"vital":
			return "生机石灯"
		"cache":
			return "古藏石灯"
		_:
			return "引路石灯"


func _get_variant_feature_hint() -> String:
	match lantern_variant:
		"swift":
			return "底座嵌着亮青色风晶簇。"
		"vital":
			return "灯柱缠绕着生机苔藓与荧光孢点。"
		"cache":
			return "底座半埋着古铜齿轮与碎晶残片。"
		_:
			return "古旧石檐下悬着一枚引路灯芯。"


func _get_variant_light_color() -> Color:
	match lantern_variant:
		"swift":
			return Color("#6ef2ff")
		"vital":
			return Color("#a8ff6c")
		"cache":
			return Color("#ffbd42")
		_:
			return Color("#ffc857")


func _get_variant_wick_albedo() -> Color:
	match lantern_variant:
		"swift":
			return Color("#d6fcff")
		"vital":
			return Color("#e4ffb8")
		"cache":
			return Color("#ffe5a3")
		_:
			return Color("#fff0bd")


func _get_variant_stream_color() -> Color:
	match lantern_variant:
		"swift":
			return Color("#68f0ff")
		"vital":
			return Color("#a2ff6e")
		"cache":
			return Color("#ffbe45")
		_:
			return Color("#ffd369")


static func _bind_toon_world_fixtures(root: Node3D) -> void:
	var toon_shader := ItemMeshBuilder.get_toon_shader()
	for part in root.find_children("*", "MeshInstance3D", true, false):
		var mi := part as MeshInstance3D
		if mi == null:
			continue
		var mat := mi.material_override as ShaderMaterial
		if mat != null and mat.shader == toon_shader:
			mi.set_instance_shader_parameter("world_fixture", true)


static func _add_part(
		parent: Node3D,
		part_name: String,
		mesh: Mesh,
		pos: Vector3,
		rot: Vector3,
		mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = part_name
	mi.mesh = mesh
	mi.position = pos
	mi.rotation = rot
	mi.material_override = mat
	parent.add_child(mi)
	return mi


static func _build_upturned_roof_mesh() -> ArrayMesh:
	# Octagonal ancient stone lantern roof (Kasa) with gracefully upturned eaves.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var segs := 8
	var inner_bot_r := 0.25
	var eave_r := 0.40
	var mid_r := 0.24
	var top_r := 0.11

	var y_inner_bot := 2.66
	var y_eave_bot := 2.69
	var y_eave_tip := 2.745
	var y_mid := 2.83
	var y_top := 2.91

	var r_in_bot: Array[Vector3] = []
	var r_eave_bot: Array[Vector3] = []
	var r_eave_tip: Array[Vector3] = []
	var r_mid: Array[Vector3] = []
	var r_top: Array[Vector3] = []

	for i in segs:
		var ang := float(i) * TAU / float(segs) + PI / float(segs)
		var c := cos(ang)
		var s := sin(ang)
		# Light corner flare every alternating vertex for airy upturned eaves (max radius ~0.44m).
		var flare := 1.06 if (i % 2 == 0) else 0.96
		var lift := 0.032 if (i % 2 == 0) else 0.0
		r_in_bot.append(Vector3(c * inner_bot_r, y_inner_bot, s * inner_bot_r))
		r_eave_bot.append(Vector3(c * eave_r * flare, y_eave_bot + lift, s * eave_r * flare))
		r_eave_tip.append(Vector3(c * (eave_r * flare + 0.018), y_eave_tip + lift, s * (eave_r * flare + 0.018)))
		r_mid.append(Vector3(c * mid_r, y_mid, s * mid_r))
		r_top.append(Vector3(c * top_r, y_top, s * top_r))

	for i in segs:
		var j := (i + 1) % segs
		var mid_dir := (r_eave_tip[i] + r_eave_tip[j]) * 0.5
		var out_xz := Vector3(mid_dir.x, 0.0, mid_dir.z).normalized()
		# Underside of eaves (-Y outward)
		_push_quad(st, r_in_bot[i], r_in_bot[j], r_eave_bot[j], r_eave_bot[i], Vector3.DOWN)
		# Upturned eave rim (outward)
		_push_quad(st, r_eave_bot[i], r_eave_tip[i], r_eave_tip[j], r_eave_bot[j], out_xz)
		# Lower concave roof slope (up + outward)
		_push_quad(st, r_eave_tip[i], r_mid[i], r_mid[j], r_eave_tip[j], (out_xz + Vector3.UP * 1.1).normalized())
		# Upper roof slope (up + outward)
		_push_quad(st, r_mid[i], r_top[i], r_top[j], r_mid[j], (out_xz + Vector3.UP * 1.4).normalized())

	# Top cap (+Y outward)
	var top_center := Vector3(0.0, y_top + 0.015, 0.0)
	for i in segs:
		var j := (i + 1) % segs
		_push_tri(st, top_center, r_top[j], r_top[i], Vector3.UP)

	# Bottom cap (-Y outward)
	var bot_center := Vector3(0.0, y_inner_bot, 0.0)
	for i in segs:
		var j := (i + 1) % segs
		_push_tri(st, bot_center, r_in_bot[i], r_in_bot[j], Vector3.DOWN)

	return st.commit()


static func _push_quad(
		st: SurfaceTool,
		a: Vector3,
		b: Vector3,
		c: Vector3,
		d: Vector3,
		outward_hint: Vector3 = Vector3.ZERO) -> void:
	_push_tri(st, a, b, c, outward_hint)
	_push_tri(st, a, c, d, outward_hint)


static func _push_tri(
		st: SurfaceTool,
		a: Vector3,
		b: Vector3,
		c: Vector3,
		outward_hint: Vector3 = Vector3.ZERO) -> void:
	var n := (c - a).cross(b - a)
	if n.length_squared() < 1e-10:
		return
	if outward_hint.length_squared() > 1e-10 and n.dot(outward_hint) < 0.0:
		var tmp := b
		b = c
		c = tmp
		n = -n
	n = n.normalized()
	st.set_normal(n)
	st.add_vertex(a)
	st.set_normal(n)
	st.add_vertex(b)
	st.set_normal(n)
	st.add_vertex(c)
