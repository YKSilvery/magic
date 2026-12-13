class_name SmallRuinPOI
extends RefCounted

# ==============================================================================
# Procedural Small Ruins (小型遗迹) & Runaway Trap Pits (失控机关坑)
# - Built with ancient weathered stone toon materials matching AncientCourtyard
# - Proper StaticBody3D (layer 2) collision and navigation-friendly openings
# - Deterministic from caller-provided RandomNumberGenerator
# ==============================================================================

const TreasureChest := preload("res://scripts/world/treasure_chest.gd")
const TreasureChestScene := preload("res://scenes/world/treasure_chest.tscn")
const RuinMechanismScript := preload("res://scripts/world/ruin_mechanism.gd")
const CRYSTAL_FLOATSTONE_PATH := "res://scripts/world/crystal_floatstone.gd"

const STONE_PALETTE := [
	Color("#a7a99d"),
	Color("#b8b7a8"),
	Color("#adae9e"),
	Color("#969b94"),
	Color("#c2bcaa"),
]
const DARK_STONE := Color("#788078")
const MOSS_PALETTE := [
	Color("#8d9f62"),
	Color("#82945e"),
	Color("#9ca767"),
]

# Local floor footprints used to suppress grass foliage inside the structures.
const SMALL_RUIN_FLOOR_RECT := Rect2(-5.4, -5.0, 10.8, 10.2)
const TRAP_PIT_FLOOR_RECT := Rect2(-4.4, -4.4, 8.8, 10.6)
const SMALL_RUIN_RESERVE_HALF := Vector2(7.6, 7.6)
const TRAP_PIT_RESERVE_HALF := Vector2(6.0, 7.0)


class SitePlan extends RefCounted:
	var origin := Vector2.ZERO
	var yaw := 0.0
	var frame := Transform2D.IDENTITY
	var inverse := Transform2D.IDENTITY
	var kind := "small_ruin"
	var RESERVE_HALF := SMALL_RUIN_RESERVE_HALF
	var floor_rect := SMALL_RUIN_FLOOR_RECT
	var is_courtyard := false
	var _edge_noise := FastNoiseLite.new()

	func _init(p_origin: Vector2, p_yaw: float, p_kind: String, p_seed: int) -> void:
		origin = p_origin
		yaw = p_yaw
		kind = p_kind
		frame = Transform2D(-p_yaw, p_origin)
		inverse = frame.affine_inverse()
		RESERVE_HALF = TRAP_PIT_RESERVE_HALF if kind == "trap_pit" else SMALL_RUIN_RESERVE_HALF
		floor_rect = TRAP_PIT_FLOOR_RECT if kind == "trap_pit" else SMALL_RUIN_FLOOR_RECT
		_edge_noise.seed = p_seed ^ (0x54504954 if kind == "trap_pit" else 0x53525549)
		_edge_noise.frequency = 0.28

	func is_precinct(local: Vector2) -> bool:
		if absf(local.x) > RESERVE_HALF.x or absf(local.y) > RESERVE_HALF.y:
			return false
		var core := Rect2(-5.2, -4.8, 10.4, 9.8) if kind == "small_ruin" else Rect2(-4.35, -4.35, 8.7, 10.45)
		if core.has_point(local):
			return true
		var clamped := Vector2(
			clampf(local.x, core.position.x, core.end.x),
			clampf(local.y, core.position.y, core.end.y)
		)
		var dist := local.distance_to(clamped)
		var jitter := (_edge_noise.get_noise_2dv(local) + 1.0) * 0.5
		var apron_bonus := 0.75 if (kind == "small_ruin" and local.y > 3.2 and absf(local.x) < 3.6) else 0.0
		return dist <= 0.40 + jitter * 1.25 + apron_bonus


static func load_floatstone_script() -> Script:
	if ResourceLoader.exists(CRYSTAL_FLOATSTONE_PATH):
		return load(CRYSTAL_FLOATSTONE_PATH) as Script
	return null


static func spawn_floatstone(parent: Node3D, idx: int, local_pos: Vector3) -> Node3D:
	var floatstone_script := load_floatstone_script()
	if floatstone_script == null:
		return null
	var enemy: Node3D = floatstone_script.new()
	enemy.name = "CrystalFloatstone%d" % idx
	enemy.position = local_pos
	parent.add_child(enemy)
	enemy.setup()
	return enemy


static func build_small_ruin(
		parent: Node3D,
		index: int,
		origin: Vector2,
		yaw: float,
		ground_tint: Color,
		sample_height: Callable,
		rng: RandomNumberGenerator) -> Dictionary:
	var base_y: float = sample_height.call(origin.x, origin.y)
	var frame := Transform2D(-yaw, origin)

	var site := Node3D.new()
	site.name = "SmallRuin_%d" % index
	site.position = Vector3(origin.x, base_y, origin.y)
	site.rotation.y = yaw
	site.add_to_group("small_ruin_poi")
	parent.add_child(site)

	var stone_mats := _make_stone_materials()
	var dark_mat := ItemMeshBuilder.make_toon_material(DARK_STONE, Color.BLACK, 0.0, 0.12, 0.10)
	var moss_mat := ItemMeshBuilder.make_toon_material(MOSS_PALETTE[rng.randi_range(0, MOSS_PALETTE.size() - 1)], Color.BLACK, 0.0, 0.08, 0.14)

	# 1. Low weathered back wall pushed far back so Floatstones have clear sightlines
	_add_broken_wall_segment(
		site, "BackWall", frame, base_y, sample_height, rng, stone_mats, moss_mat,
		Vector2(0.0, -4.55), 0.0, 5.2, 0.64, [0.95, 1.48, 1.22, 0.85]
	)

	# 2. Sparse low corner masonry stubs at the outer perimeter (no enclosing room walls)
	_add_broken_wall_segment(
		site, "CornerStubWest", frame, base_y, sample_height, rng, stone_mats, moss_mat,
		Vector2(-4.65, -3.55), PI * 0.5, 2.0, 0.58, [0.95, 0.62]
	)
	_add_broken_wall_segment(
		site, "CornerStubEast", frame, base_y, sample_height, rng, stone_mats, moss_mat,
		Vector2(4.65, -3.55), PI * 0.5, 1.8, 0.58, [0.85, 0.55]
	)

	# 3. Single weathered outer marker pillar on one flank, well clear of firing lanes
	var pillar_side := -1.0 if rng.randf() < 0.5 else 1.0
	_add_ruin_pillar(
		site, "OuterFlankPillar", frame, base_y, sample_height, rng, stone_mats, dark_mat, moss_mat,
		Vector2(pillar_side * 4.75, 2.35), rng.randf_range(1.45, 1.85), false
	)

	# 4. Sparse outer rubble blocks outside the open combat plaza
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var rx := side * rng.randf_range(4.1, 5.1)
		var rz := rng.randf_range(-1.8, 3.6)
		var rsize := Vector3(rng.randf_range(0.55, 0.90), rng.randf_range(0.28, 0.46), rng.randf_range(0.45, 0.80))
		_add_static_block(
			site, "Rubble_%d" % i,
			_local_pos(frame, base_y, sample_height, Vector2(rx, rz), rsize.y * 0.42),
			rsize, rng.randf_range(-PI, PI),
			stone_mats[rng.randi_range(0, stone_mats.size() - 1)], false
		)

	# 5. Guaranteed TreasureChest centered near the back of the plaza facing +Z
	var chest := TreasureChestScene.instantiate() as TreasureChest
	chest.name = "SmallRuinChest"
	chest.ground_tint = ground_tint
	chest.position = _local_pos(frame, base_y, sample_height, Vector2(0.0, -2.95), -0.015)
	chest.rotation.y = rng.randf_range(-0.14, 0.14)
	site.add_child(chest)

	# 6. Optional small ancient wreck (mat_parts, yield 1-2) on ~50% of small ruins
	var has_wreck := false
	if rng.randf() < 0.50:
		has_wreck = true
		var side := -1.0 if rng.randf() < 0.5 else 1.0
		var wreck_local := Vector2(side * 3.15, -2.75)
		var wreck := ResourceNode.new()
		wreck.name = "SmallRuinWreck"
		wreck.item_id = "mat_parts"
		wreck.max_yield = rng.randi_range(1, 2)
		wreck.pull_direction = Vector2(0.0, 1.0)
		wreck.position = _local_pos(frame, base_y, sample_height, wreck_local, 0.0)
		wreck.set_visual_yaw(rng.randf_range(0.0, TAU))
		site.add_child(wreck)

	# 7. 1-2 CrystalFloatstones guarding the open plaza (parented to site so home = ruin)
	var target_fs := rng.randi_range(1, 2)
	var fs_sockets: Array[Vector2] = []
	if target_fs == 2:
		fs_sockets = [Vector2(-2.35, 0.75), Vector2(2.35, 0.45)]
	else:
		fs_sockets = [Vector2(rng.randf_range(-1.1, 1.1), 0.70)]
	var spawned_fs := 0
	for i in fs_sockets.size():
		var fs_pos := _local_pos(frame, base_y, sample_height, fs_sockets[i], 0.0)
		if spawn_floatstone(site, i, fs_pos) != null:
			spawned_fs += 1

	return {
		"root": site,
		"floatstones": spawned_fs,
		"has_wreck": has_wreck,
		"floor_rect": SMALL_RUIN_FLOOR_RECT,
		"inv_transform": frame.affine_inverse(),
	}


static func build_trap_pit(
		parent: Node3D,
		index: int,
		origin: Vector2,
		yaw: float,
		ground_tint: Color,
		sample_height: Callable,
		rng: RandomNumberGenerator,
		spawn_ground_pickup_bodies: bool) -> Dictionary:
	var base_y: float = sample_height.call(origin.x, origin.y)
	var frame := Transform2D(-yaw, origin)

	var site := Node3D.new()
	site.name = "RunawayTrapPit_%d" % index
	site.position = Vector3(origin.x, base_y, origin.y)
	site.rotation.y = yaw
	site.add_to_group("trap_pit_poi")
	parent.add_child(site)

	var stone_mats := _make_stone_materials()
	var dark_mat := ItemMeshBuilder.make_toon_material(DARK_STONE, Color.BLACK, 0.0, 0.14, 0.10)
	var moss_mat := ItemMeshBuilder.make_toon_material(MOSS_PALETTE[rng.randi_range(0, MOSS_PALETTE.size() - 1)], Color.BLACK, 0.0, 0.08, 0.14)

	# 1. Enclosed 3-sided ruin walls + front gate flanks (~2.15m tall, layer 2 static collision)
	const WALL_H := 2.15
	const WALL_T := 0.66
	_add_enclosure_wall(site, "BackWall", frame, base_y, sample_height, rng, stone_mats, dark_mat, moss_mat, Vector2(0.0, -3.65), 0.0, 7.9, WALL_H, WALL_T)
	_add_enclosure_wall(site, "WestWall", frame, base_y, sample_height, rng, stone_mats, dark_mat, moss_mat, Vector2(-3.65, 0.0), PI * 0.5, 7.9, WALL_H, WALL_T)
	_add_enclosure_wall(site, "EastWall", frame, base_y, sample_height, rng, stone_mats, dark_mat, moss_mat, Vector2(3.65, 0.0), PI * 0.5, 7.9, WALL_H, WALL_T)
	# Front wall flanks leaving a 2.0m doorway centered at x = 0, z = +3.65 for the Gate
	_add_enclosure_wall(site, "FrontWallWest", frame, base_y, sample_height, rng, stone_mats, dark_mat, moss_mat, Vector2(-2.35, 3.65), 0.0, 2.7, WALL_H, WALL_T)
	_add_enclosure_wall(site, "FrontWallEast", frame, base_y, sample_height, rng, stone_mats, dark_mat, moss_mat, Vector2(2.35, 3.65), 0.0, 2.7, WALL_H, WALL_T)

	# Corner buttress piers for strong readability
	for corner: Vector2 in [Vector2(-3.75, -3.75), Vector2(3.75, -3.75), Vector2(-3.75, 3.75), Vector2(3.75, 3.75)]:
		_add_static_block(
			site, "CornerPier_%d_%d" % [int(signf(corner.x)), int(signf(corner.y))],
			_local_pos(frame, base_y, sample_height, corner, (WALL_H + 0.35) * 0.5 - 0.1),
			Vector3(0.95, WALL_H + 0.35, 0.95), 0.0, dark_mat, true
		)

	# 3. Front Gate (RuinMechanism "gate") sealing the 2.0m doorway
	var gate := RuinMechanismScript.new()
	gate.name = "PitGate"
	gate.position = _local_pos(frame, base_y, sample_height, Vector2(0.0, 3.65), 0.0)
	site.add_child(gate)
	gate.setup("gate")

	# 4. Pressure plate(s) outside the entrance linked to open the gate
	var flip := -1.0 if rng.randf() < 0.5 else 1.0
	var plate_primary := RuinMechanismScript.new()
	plate_primary.name = "PitPlatePrimary"
	plate_primary.position = _local_pos(frame, base_y, sample_height, Vector2(flip * 2.25, 5.15), 0.0)
	site.add_child(plate_primary)
	plate_primary.setup("plate")
	plate_primary.link(gate)

	var hazard_count := 0

	# Optional second plate on ~50% of pits (also opens the gate, positioned on the far flank)
	if rng.randf() < 0.50:
		var plate_alt := RuinMechanismScript.new()
		plate_alt.name = "PitPlateSecondary"
		plate_alt.position = _local_pos(frame, base_y, sample_height, Vector2(-flip * 3.15, 5.55), 0.0)
		site.add_child(plate_alt)
		plate_alt.setup("plate")
		plate_alt.link(gate)

	# 5. Spike traps guarding the threshold and interior approach
	var spikes_entry := RuinMechanismScript.new()
	spikes_entry.name = "PitSpikesEntry"
	spikes_entry.position = _local_pos(frame, base_y, sample_height, Vector2(0.0, 2.05), 0.0)
	site.add_child(spikes_entry)
	spikes_entry.setup("spikes")
	plate_primary.link(spikes_entry)
	hazard_count += 1

	var spikes_inner := RuinMechanismScript.new()
	spikes_inner.name = "PitSpikesInterior"
	spikes_inner.position = _local_pos(frame, base_y, sample_height, Vector2(flip * 1.15, -0.15), 0.0)
	site.add_child(spikes_inner)
	spikes_inner.setup("spikes")
	hazard_count += 1

	# 6. Spring pads:
	# - Outer spring pad facing -Z launches player up and over the 2.15m front wall into the pit
	var spring_outer := RuinMechanismScript.new()
	spring_outer.name = "PitSpringApproach"
	spring_outer.position = _local_pos(frame, base_y, sample_height, Vector2(-flip * 2.15, 5.05), 0.0)
	spring_outer.rotation.y = 0.0
	site.add_child(spring_outer)
	spring_outer.setup("spring")
	hazard_count += 1

	# - Inner exit spring pad facing +Z so anyone who vaulted in can always leap back out
	var spring_exit := RuinMechanismScript.new()
	spring_exit.name = "PitSpringExit"
	spring_exit.position = _local_pos(frame, base_y, sample_height, Vector2(-flip * 2.1, -2.05), 0.0)
	spring_exit.rotation.y = PI
	site.add_child(spring_exit)
	spring_exit.setup("spring")
	hazard_count += 1

	# 7. Reward TreasureChest inside the pit facing the gate
	var chest := TreasureChestScene.instantiate() as TreasureChest
	chest.name = "TrapPitChest"
	chest.ground_tint = ground_tint
	chest.position = _local_pos(frame, base_y, sample_height, Vector2(0.0, -2.15), -0.015)
	chest.rotation.y = 0.0
	site.add_child(chest)

	# 8. 1-2 loose pebbles outside near the pressure plate as a diegetic hint/tool
	var pebble_count := rng.randi_range(1, 2)
	var pebble_offsets: Array[Vector2] = [
		Vector2(flip * 3.35, 5.75),
		Vector2(flip * 1.35, 6.10),
	]
	for i in pebble_count:
		var quality := rng.randf_range(75.0, 100.0)
		var pyaw := rng.randf_range(0.0, TAU)
		if spawn_ground_pickup_bodies:
			var pi := PhysicalItem.new()
			pi.name = "TrapPitPebble_%d_%d" % [index, i]
			site.add_child(pi)
			pi.setup_from_instance(ItemInstance.new("mat_pebble", 1, quality))
			pi.position = _local_pos(frame, base_y, sample_height, pebble_offsets[i], pi._base_half_extents.y + 0.02)
			pi.rotation = Vector3(0.0, pyaw, 0.0)

	return {
		"root": site,
		"gate": gate,
		"hazards": hazard_count,
		"floor_rect": TRAP_PIT_FLOOR_RECT,
		"inv_transform": frame.affine_inverse(),
	}


# --- Internal Masonry & Material Helpers ---

static func _make_stone_materials() -> Array[ShaderMaterial]:
	var mats: Array[ShaderMaterial] = []
	for col: Color in STONE_PALETTE:
		mats.append(ItemMeshBuilder.make_toon_material(col, Color.BLACK, 0.0, 0.14, 0.12))
	return mats


static func _local_pos(frame: Transform2D, base_y: float, sample_height: Callable, local_xz: Vector2, y_offset: float) -> Vector3:
	var w := frame * local_xz
	var wy: float = sample_height.call(w.x, w.y)
	return Vector3(local_xz.x, (wy - base_y) + y_offset, local_xz.y)


static func _build_flagstones(
		site: Node3D,
		frame: Transform2D,
		base_y: float,
		sample_height: Callable,
		rng: RandomNumberGenerator,
		stone_mats: Array[ShaderMaterial],
		half_extent: Vector2,
		count: int) -> void:
	var holder := Node3D.new()
	holder.name = "Flagstones"
	site.add_child(holder)
	for i in count:
		var fx := rng.randf_range(-half_extent.x, half_extent.x)
		var fz := rng.randf_range(-half_extent.y, half_extent.y)
		var sx := rng.randf_range(0.85, 1.55)
		var sz := rng.randf_range(0.75, 1.45)
		var slab := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(sx, 0.07, sz)
		slab.mesh = bm
		slab.material_override = stone_mats[rng.randi_range(0, stone_mats.size() - 1)]
		slab.position = _local_pos(frame, base_y, sample_height, Vector2(fx, fz), 0.015)
		slab.rotation.y = rng.randf_range(-0.18, 0.18)
		slab.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(slab)


static func _add_broken_wall_segment(
		site: Node3D,
		label: String,
		frame: Transform2D,
		base_y: float,
		sample_height: Callable,
		rng: RandomNumberGenerator,
		stone_mats: Array[ShaderMaterial],
		moss_mat: ShaderMaterial,
		center: Vector2,
		rot_y: float,
		total_len: float,
		thickness: float,
		heights: Array) -> void:
	var n := heights.size()
	if n <= 0:
		return
	var seg_len := total_len / float(n)
	var dir := Vector2(cos(-rot_y), sin(-rot_y))
	var max_h := 0.0
	for h in heights:
		max_h = maxf(max_h, float(h))

	# Single static collider for the wall run (layer 2)
	var body := StaticBody3D.new()
	body.name = label
	body.collision_layer = 2
	body.collision_mask = 0
	body.position = _local_pos(frame, base_y, sample_height, center, 0.0)
	body.rotation.y = rot_y
	site.add_child(body)

	var col := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = Vector3(total_len, max_h, thickness)
	col.shape = box_shape
	col.position = Vector3(0.0, max_h * 0.5 - 0.1, 0.0)
	body.add_child(col)

	for i in n:
		var local_x := -total_len * 0.5 + (float(i) + 0.5) * seg_len
		var h: float = float(heights[i]) + rng.randf_range(-0.12, 0.12)
		var world_offset := center + dir * local_x
		var dy: float = sample_height.call((frame * world_offset).x, (frame * world_offset).y) - sample_height.call((frame * center).x, (frame * center).y)
		var mesh_inst := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(seg_len * 0.96, h + 0.25, thickness + rng.randf_range(-0.04, 0.04))
		mesh_inst.mesh = bm
		mesh_inst.material_override = stone_mats[rng.randi_range(0, stone_mats.size() - 1)]
		mesh_inst.position = Vector3(local_x, dy + (h - 0.25) * 0.5, rng.randf_range(-0.03, 0.03))
		mesh_inst.rotation.z = rng.randf_range(-0.035, 0.035)
		body.add_child(mesh_inst)

		if rng.randf() < 0.55:
			var moss := MeshInstance3D.new()
			var mb := BoxMesh.new()
			mb.size = Vector3(seg_len * 0.72, 0.12, thickness * 0.88)
			moss.mesh = mb
			moss.material_override = moss_mat
			moss.position = Vector3(local_x, dy + h + 0.02, 0.0)
			body.add_child(moss)


static func _add_enclosure_wall(
		site: Node3D,
		label: String,
		frame: Transform2D,
		base_y: float,
		sample_height: Callable,
		rng: RandomNumberGenerator,
		stone_mats: Array[ShaderMaterial],
		dark_mat: ShaderMaterial,
		moss_mat: ShaderMaterial,
		center: Vector2,
		rot_y: float,
		total_len: float,
		height: float,
		thickness: float) -> void:
	var body := StaticBody3D.new()
	body.name = label
	body.collision_layer = 2
	body.collision_mask = 0
	body.position = _local_pos(frame, base_y, sample_height, center, 0.0)
	body.rotation.y = rot_y
	site.add_child(body)

	var col := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = Vector3(total_len, height, thickness)
	col.shape = box_shape
	col.position = Vector3(0.0, height * 0.5 - 0.1, 0.0)
	body.add_child(col)

	# Visual stone courses + coping cap
	var segments := maxi(2, roundi(total_len / 1.55))
	var seg_len := total_len / float(segments)
	for i in segments:
		var lx := -total_len * 0.5 + (float(i) + 0.5) * seg_len
		var block := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(seg_len * 0.97, height + 0.25, thickness)
		block.mesh = bm
		block.material_override = stone_mats[rng.randi_range(0, stone_mats.size() - 1)]
		block.position = Vector3(lx, (height - 0.25) * 0.5, rng.randf_range(-0.02, 0.02))
		body.add_child(block)

	var cap := MeshInstance3D.new()
	var cap_m := BoxMesh.new()
	cap_m.size = Vector3(total_len + 0.08, 0.18, thickness + 0.12)
	cap.mesh = cap_m
	cap.material_override = dark_mat
	cap.position = Vector3(0.0, height + 0.04, 0.0)
	body.add_child(cap)

	if rng.randf() < 0.70:
		var moss := MeshInstance3D.new()
		var mb := BoxMesh.new()
		mb.size = Vector3(total_len * rng.randf_range(0.32, 0.58), 0.09, thickness * 0.9)
		moss.mesh = mb
		moss.material_override = moss_mat
		moss.position = Vector3(rng.randf_range(-total_len * 0.18, total_len * 0.18), height + 0.15, 0.0)
		body.add_child(moss)


static func _add_ruin_pillar(
		site: Node3D,
		label: String,
		frame: Transform2D,
		base_y: float,
		sample_height: Callable,
		rng: RandomNumberGenerator,
		stone_mats: Array[ShaderMaterial],
		dark_mat: ShaderMaterial,
		moss_mat: ShaderMaterial,
		local_xz: Vector2,
		height: float,
		with_lintel_stub: bool) -> void:
	var body := StaticBody3D.new()
	body.name = label
	body.collision_layer = 2
	body.collision_mask = 0
	body.position = _local_pos(frame, base_y, sample_height, local_xz, 0.0)
	site.add_child(body)

	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(0.92, height, 0.92)
	col.shape = bs
	col.position = Vector3(0.0, height * 0.5 - 0.1, 0.0)
	body.add_child(col)

	# Plinth
	var plinth := MeshInstance3D.new()
	var pm := BoxMesh.new()
	pm.size = Vector3(1.12, 0.42, 1.12)
	plinth.mesh = pm
	plinth.material_override = dark_mat
	plinth.position = Vector3(0.0, 0.12, 0.0)
	body.add_child(plinth)

	# Shaft
	var shaft := MeshInstance3D.new()
	var sm := BoxMesh.new()
	sm.size = Vector3(0.84, height, 0.84)
	shaft.mesh = sm
	shaft.material_override = stone_mats[rng.randi_range(0, stone_mats.size() - 1)]
	shaft.position = Vector3(0.0, height * 0.5, 0.0)
	body.add_child(shaft)

	if with_lintel_stub:
		var lintel := MeshInstance3D.new()
		var lm := BoxMesh.new()
		lm.size = Vector3(1.55, 0.36, 0.96)
		lintel.mesh = lm
		lintel.material_override = dark_mat
		var inward := -signf(local_xz.x) * 0.35
		lintel.position = Vector3(inward, height + 0.14, 0.0)
		lintel.rotation.z = -signf(local_xz.x) * 0.06
		body.add_child(lintel)

		var moss := MeshInstance3D.new()
		var mm := BoxMesh.new()
		mm.size = Vector3(1.15, 0.11, 0.82)
		moss.mesh = mm
		moss.material_override = moss_mat
		moss.position = Vector3(inward, height + 0.36, 0.0)
		body.add_child(moss)


static func _add_static_block(
		site: Node3D,
		label: String,
		local_pos: Vector3,
		size: Vector3,
		rot_y: float,
		mat: ShaderMaterial,
		with_collision: bool) -> void:
	if with_collision:
		var body := StaticBody3D.new()
		body.name = label
		body.collision_layer = 2
		body.collision_mask = 0
		body.position = local_pos
		body.rotation.y = rot_y
		site.add_child(body)

		var col := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = size
		col.shape = bs
		body.add_child(col)

		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = size
		mi.mesh = bm
		mi.material_override = mat
		body.add_child(mi)
	else:
		var mi := MeshInstance3D.new()
		mi.name = label
		var bm := BoxMesh.new()
		bm.size = size
		mi.mesh = bm
		mi.material_override = mat
		mi.position = local_pos
		mi.rotation.y = rot_y
		site.add_child(mi)
