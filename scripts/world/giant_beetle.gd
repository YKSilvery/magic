extends CharacterBody3D

const StatusEffects := preload("res://scripts/core/actor_status_effects.gd")
const ALCHEMICAL_FORCES := preload("res://scripts/interaction/alchemical_forces.gd")
const WaterPhysics := preload("res://scripts/world/water_physics.gd")
const WorldHPBar := preload("res://scripts/visual/world_hp_bar.gd")
const CrackedVial := preload("res://scripts/data/cracked_vial.gd")

enum Mode { DORMANT, WANDER, CHASE, WINDUP, STRIKE, RECOVERY, FLEE, STONE }

const MAX_HP := 80.0
const SIGHT := 11.0
const FLEE_SAFE_DIST := 16.5
const FLEE_MIN_TIME := 1.8
const RETALIATE_DURATION := 3.6
const ACTIVE_RANGE := 28.0
const ATTACK_RANGE := 1.85
const CHASE_SPEED := 2.15
const WANDER_SPEED := 1.15
const FLEE_SPEED := 1.85
const WINDUP_TIME := 0.65
const STRIKE_TIME := 0.14
const RECOVERY_TIME := 0.85
const ATTACK_DAMAGE := 14.0
const FLEE_HP_RATIO := 0.30
const DORMANT_CHECK_INTERVAL := 0.35
const STRIKE_LUNGE_SPEED := 3.1
const HIT_FLASH_DURATION := 0.14
const VISUAL_SCALE := 0.64
const BODY_BASE_Y := 0.18
const BODY_DORMANT_Y := 0.145
const BODY_HEIGHT := 0.50
const BODY_HALF_X := 0.36
const BODY_HALF_Z := 0.44
const WATER_RELATIVE_DENSITY := 0.88
# 背瓶甲虫: a share of beetles carry a big liquid bottle strapped to the carapace.
const BOTTLE_VARIANT_CHANCE := 0.13
const BOTTLE_CRACKED_CHANCE := 0.40
const BOTTLE_RESIN_CHANCE := 0.35 # of the intact bottles
const BOTTLE_LIQUID_LAYER := 1
const BOTTLE_MIN_FILL := 0.45
const BOTTLE_SEED_SALT := 0x424f5454
const BOTTLE_VISUAL_SCALE := 2.1
const BOTTLE_BASE_TILT := 0.26
const BOTTLE_DRIP_INTERVAL := 0.45
const DAMAGE_RESPONSES := {
	"impact": 1.0,
	"pick": 1.0,
	"cut": 1.0,
	InteractionResolver.DAMAGE_STRENGTH: 1.0,
}

var effects := StatusEffects.new()
var gravity_motion := AlchemicalForces.GravityMotion.new()
var mode := Mode.DORMANT
var _body_size := Vector3(BODY_HALF_X * 2.0, BODY_HEIGHT, BODY_HALF_Z * 2.0)
var _max_hp := MAX_HP
var hp := _max_hp
var decay := 0.0

var _home_local := Vector3.ZERO
var _player: Node3D
var _dormant_timer := 0.0
var _wander_wait := 0.0
var _wander_target := Vector3.INF
var _mode_timer := 0.0
var _flee_timer := 0.0
var _retaliate_timer: float = 0.0
var _flee_attack_cooldown: float = 0.0
var _flee_weave_phase := 0.0
var _avoid_turn_sign := 1.0
var _clearance := BoxShape3D.new()
var _path := PackedVector3Array()
var _waypoint := 0
var _nudge_to := Vector3.INF
var _walk_origin := Vector3.INF
var _probe_in := 0.0
var _repath_timer := 0.0
var _last_plan_target := Vector3.INF
var _blocked_goal := Vector3.INF
var _blocked_for := 0.0
var _flee_goal := Vector3.INF
var _base_repel_timer := 0.0
var _attack_dir := Vector3.FORWARD
var _strike_hit := false
var _knockback_airborne := false
var _knockback_velocity := Vector3.ZERO
var _blind_panic_timer := 0.0
var _blind_panic_dir := Vector3.ZERO
var _blind_panic_retarget := 0.0
var _blind_panic_hint := Vector3.ZERO
var _walk_phase := 0.0
var _idle_phase := 0.0
var _wet_drip_credit := 0.0
var _wet_world: Node
var _flame_interval := 0.0

var _body_root: Node3D
var _mandible_l: Node3D
var _mandible_r: Node3D
var _legs: Array[Node3D] = []
var _leg_meta: Array[Dictionary] = []
var _eye_mat: ShaderMaterial
var _mandible_mat: ShaderMaterial
var _shell_materials: Array[ShaderMaterial] = []
var _hp_bar_mesh: MeshInstance3D = null
var _hp_bar_mat: ShaderMaterial = null
var _hit_flash := 0.0
var _frost_visual := 0.0

var _rng := RandomNumberGenerator.new()
var _network_spawn := ""
var _replica_position := Vector3.INF
var _replica_rotation := 0.0

var bottle_variant_override := -1 # -1 roll from spawn position, 0 never, 1 always (debug/tests)
var back_bottle: Dictionary = {} # {"item_id", "contents"} rolled at setup; empty for a normal beetle
var bottle_attached := false
var _bottle_dropped := false
var _bottle_root: Node3D
var _bottle_pivot: Node3D
var _bottle_liquid: Node3D
var _bottle_slosh_phase := 0.0
var _bottle_lean := 0.0
var _bottle_drip_timer := 0.0

func setup() -> void:
	add_to_group("enemies")
	add_to_group("network_enemies")
	add_to_group("collapse_enemies")
	add_to_group("interactables")
	collision_layer = 2 | 16 | 128
	collision_mask = 1 | 2 | 4
	floor_snap_length = 0.35
	_home_local = position
	if is_inside_tree():
		_network_spawn = str(Vector3i((global_position * 100.0).round()))
	_rng.seed = hash(position) ^ 0x42454554
	_roll_back_bottle_variant()

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = _body_size
	col.shape = box
	col.position.y = _body_size.y * 0.5
	add_child(col)
	var clear_width := maxf(_body_size.x, _body_size.z) + 0.08
	_clearance.size = Vector3(clear_width, maxf(0.24, _body_size.y - 0.14), clear_width)

	_build_visuals()
	_build_back_bottle()
	_build_hp_bar()

	var sensor := Area3D.new()
	sensor.collision_layer = 0
	sensor.collision_mask = 8
	var touch := CollisionShape3D.new()
	var envelope := BoxShape3D.new()
	envelope.size = Vector3(0.96, 0.72, 1.12)
	touch.shape = envelope
	touch.position.y = 0.36
	sensor.add_child(touch)
	sensor.body_entered.connect(_hit_by_loose_item)
	add_child(sensor)

	_enter(Mode.DORMANT)

func _build_visuals() -> void:
	var carapace := ItemMeshBuilder.make_toon_material(Color("#2f472a"))
	var carapace_dark := ItemMeshBuilder.make_toon_material(Color("#1f301d"))
	var chitin := ItemMeshBuilder.make_toon_material(Color("#1d231c"))
	_mandible_mat = ItemMeshBuilder.make_toon_material(Color("#9e8652"))
	_eye_mat = ItemMeshBuilder.make_toon_material(Color("#e8c84a"))
	_shell_materials = [carapace, carapace_dark, chitin, _mandible_mat, _eye_mat]

	_body_root = Node3D.new()
	_body_root.position = Vector3(0.0, BODY_BASE_Y, 0.0)
	_body_root.scale = Vector3.ONE * VISUAL_SCALE
	add_child(_body_root)

	# Rounded iridescent dark-olive carapace dome (abdomen)
	_add_sphere(_body_root, Vector3(0.0, 0.20, 0.18), Vector3(0.56, 0.34, 0.70), carapace)
	# Subtle dorsal elytra seam & ridge
	_add_box(_body_root, Vector3(0.0, 0.51, 0.20), Vector3(0.05, 0.04, 1.06), carapace_dark)
	_add_box(_body_root, Vector3(0.0, 0.26, 0.18), Vector3(1.06, 0.06, 0.07), carapace_dark)

	# Thorax (pronotum)
	_add_sphere(_body_root, Vector3(0.0, 0.14, -0.34), Vector3(0.45, 0.26, 0.32), carapace_dark)

	# Head
	_add_sphere(_body_root, Vector3(0.0, 0.09, -0.62), Vector3(0.27, 0.18, 0.22), chitin)

	# Two glowing eyes
	for side in [-1.0, 1.0]:
		_add_sphere(_body_root, Vector3(side * 0.16, 0.15, -0.71), Vector3(0.065, 0.065, 0.065), _eye_mat)

	# Two curved mandibles
	_mandible_l = _build_mandible(-1.0)
	_mandible_r = _build_mandible(1.0)
	_body_root.add_child(_mandible_l)
	_body_root.add_child(_mandible_r)

	# Six legs (3 pairs) arranged for an alternating insect tripod gait:
	# Tripod A: L-front, R-mid, L-rear; Tripod B: R-front, L-mid, R-rear
	_legs.clear()
	_leg_meta.clear()
	var leg_z := [-0.24, 0.06, 0.36]
	var pair_wave := [0.0, 0.32, 0.64]
	for idx in leg_z.size():
		for side_idx in 2:
			var side := -1.0 if side_idx == 0 else 1.0
			var leg_pivot := Node3D.new()
			var base_pos := Vector3(side * 0.40, 0.04, leg_z[idx])
			leg_pivot.position = base_pos
			_body_root.add_child(leg_pivot)
			var femur := _add_box(leg_pivot, Vector3(side * 0.14, 0.03, 0.0), Vector3(0.28, 0.065, 0.065), chitin)
			femur.rotation.z = side * 0.24
			var tibia := _add_box(leg_pivot, Vector3(side * 0.28, -0.14, 0.0), Vector3(0.065, 0.32, 0.065), chitin)
			tibia.rotation.z = side * 0.18
			_legs.append(leg_pivot)
			var tripod_b := ((idx + side_idx) % 2) == 1
			_leg_meta.append({
				"node": leg_pivot,
				"side": side,
				"pair": idx,
				"phase": (PI if tripod_b else 0.0) + pair_wave[idx],
				"base_pos": base_pos,
			})

func _build_mandible(side: float) -> Node3D:
	var pivot := Node3D.new()
	pivot.position = Vector3(side * 0.13, 0.06, -0.74)
	var base := _add_box(pivot, Vector3(side * 0.06, 0.0, -0.13), Vector3(0.07, 0.06, 0.28), _mandible_mat)
	base.rotation.y = side * 0.28
	var tip := _add_box(pivot, Vector3(side * 0.05, 0.01, -0.29), Vector3(0.055, 0.05, 0.19), _mandible_mat)
	tip.rotation.y = -side * 0.55
	return pivot

func _add_sphere(parent: Node3D, pos: Vector3, radii: Vector3, material: Material) -> MeshInstance3D:
	var mesh_inst := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 2.0
	sphere.radial_segments = 14
	sphere.rings = 8
	mesh_inst.mesh = sphere
	mesh_inst.scale = radii
	mesh_inst.position = pos
	mesh_inst.material_override = material
	parent.add_child(mesh_inst)
	return mesh_inst

func _add_box(parent: Node3D, pos: Vector3, size: Vector3, material: Material) -> MeshInstance3D:
	var mesh_inst := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh_inst.mesh = box
	mesh_inst.position = pos
	mesh_inst.material_override = material
	parent.add_child(mesh_inst)
	return mesh_inst

static func bottle_seed_for(pos: Vector3) -> int:
	return hash(Vector3i((pos * 100.0).round())) ^ BOTTLE_SEED_SALT

# Deterministic per spawn position, so host and clients (which spawn beetles at
# the same position) agree on the variant, the bottle and its exact liquid.
static func roll_back_bottle(pos: Vector3, force := false) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = bottle_seed_for(pos)
	if rng.randf() >= BOTTLE_VARIANT_CHANCE and not force:
		return {}
	var item_id := "glass_vial"
	if rng.randf() < BOTTLE_CRACKED_CHANCE:
		item_id = CrackedVial.ITEM_ID
	elif rng.randf() < BOTTLE_RESIN_CHANCE:
		item_id = "resin_flask"
	var bottle := ItemInstance.new(item_id)
	var liquids := ItemDatabase.get_liquid_ids_for_layer(BOTTLE_LIQUID_LAYER)
	if liquids.is_empty() or bottle.get_def() == null:
		return {}
	var part_count := rng.randi_range(1, mini(liquids.size(), 3))
	var parts := {}
	var total_weight := 0.0
	for i in part_count:
		var pick := rng.randi_range(0, liquids.size() - 1)
		var weight := rng.randf_range(0.2, 1.0)
		parts[liquids.pop_at(pick)] = weight
		total_weight += weight
	var units := bottle.get_container_capacity() * rng.randf_range(BOTTLE_MIN_FILL, 1.0)
	for id: String in parts:
		parts[id] *= units / total_weight
	bottle.add_mixture(parts)
	return {"item_id": item_id, "contents": bottle.contents.duplicate(true)}

func _roll_back_bottle_variant() -> void:
	if _bottle_dropped:
		return
	if back_bottle.is_empty() and bottle_variant_override != 0:
		back_bottle = roll_back_bottle(position, bottle_variant_override == 1)
	bottle_attached = not back_bottle.is_empty()
	if bottle_attached:
		add_to_group("bottle_beetles")

func make_back_bottle_instance() -> ItemInstance:
	if back_bottle.is_empty():
		return null
	var contents: Dictionary = back_bottle.get("contents", {})
	return ItemInstance.new(String(back_bottle.get("item_id", "glass_vial")), 1, 100.0, contents)

func has_dropped_back_bottle() -> bool:
	return _bottle_dropped

# Detaches the bottle without spawning an item (network replicas, save restore).
func mark_back_bottle_dropped() -> void:
	if back_bottle.is_empty():
		return
	_bottle_dropped = true
	bottle_attached = false
	if _bottle_root != null and is_instance_valid(_bottle_root):
		_bottle_root.visible = false

func _build_back_bottle() -> void:
	if not bottle_attached or _body_root == null:
		return
	var inst := make_back_bottle_instance()
	if inst == null:
		return
	_bottle_root = Node3D.new()
	_bottle_root.name = "BackBottle"
	_bottle_root.position = Vector3(0.0, 0.46, 0.30)
	_body_root.add_child(_bottle_root)
	# Leather strap band across the carapace so the bottle reads as carried cargo.
	var strap_mat := _bottle_strap_material()
	_add_box(_bottle_root, Vector3(0.0, -0.02, 0.0), Vector3(1.00, 0.05, 0.12), strap_mat)
	_bottle_pivot = Node3D.new()
	_bottle_pivot.rotation.x = BOTTLE_BASE_TILT
	_bottle_root.add_child(_bottle_pivot)
	var vis := ItemMeshBuilder.build_item_visual(inst.item_id, BOTTLE_VISUAL_SCALE)
	var total := inst.get_contents_total_units()
	var cap := maxf(0.0001, inst.get_container_capacity())
	if total > 0.0001:
		var bulb := 1.16 if inst.item_id == "resin_flask" else 1.0
		var pal := LiquidNamer.get_visual_palette(inst.get_contents_unit_effects())
		ItemMeshBuilder.apply_bottle_liquid_visual(vis, pal.get("primary", Color("#74c7e8")), clampf(total / cap, 0.15, 1.0), bool(pal.get("shimmer", false)), bulb)
		_bottle_liquid = vis.get_node_or_null("BottleLiquidMesh") as Node3D
	_bottle_pivot.add_child(vis)
	var bounds := ItemMeshBuilder.compute_local_aabb(vis)
	var belly_r := maxf(0.1, minf(bounds.size.x, bounds.size.z) * 0.5)
	var collar := TorusMesh.new()
	collar.inner_radius = belly_r * 0.98
	collar.outer_radius = belly_r * 0.98 + 0.07
	collar.rings = 8
	collar.ring_segments = 4
	var collar_mi := MeshInstance3D.new()
	collar_mi.mesh = collar
	collar_mi.material_override = strap_mat
	collar_mi.position = Vector3(0.0, bounds.position.y + bounds.size.y * 0.32, 0.0)
	_bottle_pivot.add_child(collar_mi)

static var _shared_strap_mat: ShaderMaterial = null

static func _bottle_strap_material() -> ShaderMaterial:
	if _shared_strap_mat == null:
		_shared_strap_mat = ItemMeshBuilder.make_toon_material(Color("#5a3b22"), Color.BLACK, 0.0, 0.12, 0.12)
	return _shared_strap_mat

func _animate_back_bottle(delta: float, speed: float) -> void:
	if not bottle_attached or _bottle_pivot == null:
		return
	var moving := clampf(speed / CHASE_SPEED, 0.0, 1.3)
	_bottle_slosh_phase += delta * (3.0 + speed * 4.5)
	_bottle_lean = lerpf(_bottle_lean, moving * 0.16, minf(1.0, delta * 5.0))
	var sway := sin(_bottle_slosh_phase) * (0.025 + 0.11 * moving)
	_bottle_pivot.rotation.x = BOTTLE_BASE_TILT + _bottle_lean + cos(_bottle_slosh_phase * 2.0) * 0.03 * moving
	_bottle_pivot.rotation.z = sway
	if _bottle_liquid != null:
		_bottle_liquid.rotation.z = -sway * 1.6
		_bottle_liquid.rotation.x = -_bottle_lean * 1.2
	if speed > 0.3 and is_inside_tree():
		_bottle_drip_timer -= delta
		if _bottle_drip_timer <= 0.0:
			_bottle_drip_timer = BOTTLE_DRIP_INTERVAL * _rng.randf_range(0.8, 1.3)
			var drip_at := _bottle_pivot.global_position + Vector3(_rng.randf_range(-0.08, 0.08), 0.05, _rng.randf_range(-0.08, 0.08))
			get_tree().call_group("world_particles", "wet_drip", drip_at, 0.05, self)

# Host-only. Returns the spawned item, or null when nothing dropped.
func _drop_back_bottle() -> PhysicalItem:
	if not bottle_attached or _bottle_dropped:
		return null
	var network := _enemy_network()
	if network != null and network.is_replica():
		return null
	var inst := make_back_bottle_instance()
	mark_back_bottle_dropped()
	if inst == null or not is_inside_tree():
		return null
	# A cracked vial's 5-minute countdown starts when it actually reaches the world.
	if CrackedVial.is_cracked_id(inst.item_id):
		inst.states[CrackedVial.STATE_KEY] = CrackedVial.make_state()
	var side := 1.0 if _rng.randf() < 0.5 else -1.0
	var dir := (global_basis.z * 0.7 + global_basis.x * side * 0.7).normalized()
	dir.y = 0.0
	var origin := global_position + Vector3.UP * 0.2
	var body: PhysicalItem = null
	var spawner := get_tree().get_first_node_in_group("world_loot_spawners")
	if spawner != null and spawner.has_method("spawn_physical_item"):
		body = spawner.spawn_physical_item(inst, origin, dir)
	elif get_parent() != null:
		body = PhysicalItem.new()
		get_parent().add_child(body)
		body.setup_from_instance(inst)
		body.global_position = origin + dir * 0.6 + Vector3.UP * 0.55
	if body != null:
		body.linear_velocity = dir * 1.9 + Vector3.UP * 2.6
		body.angular_velocity = Vector3(_rng.randf_range(-4.0, 4.0), 0.0, _rng.randf_range(-4.0, 4.0))
	get_tree().call_group("world_particles", "dust", origin + Vector3.UP * 0.3, 0.6)
	return body

func _selectable(on: bool) -> void:
	set_collision_layer_value(5, on)
	if on and not is_in_group("interactables"):
		add_to_group("interactables")
	elif not on and is_in_group("interactables"):
		remove_from_group("interactables")

func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)

func _yaw_from_dir(dir: Vector3) -> float:
	return atan2(-dir.x, -dir.z)

func _home_world() -> Vector3:
	var parent := get_parent()
	if parent is Node3D:
		return parent.to_global(_home_local)
	return _home_local

func _should_flee() -> bool:
	return hp < _max_hp * FLEE_HP_RATIO and _retaliate_timer <= 0.0

func _is_melee_hit(context: Dictionary) -> bool:
	if bool(context.get("melee_attack", false)):
		return true
	var src := String(context.get("source", ""))
	return src in ["近战横扫", "近身打击"]

func _find_nearest_player(origin: Vector3 = Vector3.INF) -> Node3D:
	var ref_pos := origin if origin.is_finite() else global_position
	var best_node: Node3D = null
	var best_d2 := INF
	if not is_inside_tree():
		return null
	var local_player := get_tree().get_first_node_in_group("player") as Node3D
	if is_instance_valid(local_player):
		var alive := true
		if local_player is PlayerController and local_player.slime_stats != null and local_player.slime_stats.is_dead:
			alive = false
		if alive:
			best_node = local_player
			best_d2 = ref_pos.distance_squared_to(local_player.global_position)
	for candidate in get_tree().get_nodes_in_group("network_players"):
		if not is_instance_valid(candidate) or not candidate.visible:
			continue
		var d2 := ref_pos.distance_squared_to(candidate.global_position)
		if d2 < best_d2:
			best_d2 = d2
			best_node = candidate
	return best_node

func _enter(next: Mode) -> void:
	if next == Mode.FLEE and bottle_attached:
		_drop_back_bottle()
	mode = next
	_set_path(PackedVector3Array())
	_repath_timer = 0.0
	_last_plan_target = Vector3.INF
	_flee_goal = Vector3.INF
	if _body_root != null:
		_body_root.rotation.x = 0.0
		_body_root.rotation.z = 0.0
		_body_root.position.y = BODY_DORMANT_Y if next == Mode.DORMANT else BODY_BASE_Y
	if _mandible_l != null and _mandible_r != null:
		_mandible_l.rotation.y = 0.0
		_mandible_r.rotation.y = 0.0

	match next:
		Mode.DORMANT:
			_dormant_timer = DORMANT_CHECK_INTERVAL
			_wander_target = Vector3.INF
			velocity.x = 0.0
			velocity.z = 0.0
			_set_eye_visual(Color("#6b6346"), 0.0)
			_set_mandible_glow(0.0)
		Mode.WANDER:
			_wander_target = Vector3.INF
			_wander_wait = _rng.randf_range(1.6, 3.8)
			_mode_timer = 0.0
			_set_eye_visual(Color("#d8be4c"), 0.35)
			_set_mandible_glow(0.0)
		Mode.CHASE:
			_wander_target = Vector3.INF
			_set_eye_visual(Color("#f09b2c"), 0.9)
			_set_mandible_glow(0.15)
		Mode.FLEE:
			_wander_target = Vector3.INF
			_flee_timer = _rng.randf_range(FLEE_MIN_TIME, 2.5)
			_flee_weave_phase = _rng.randf_range(0.0, TAU)
			_avoid_turn_sign = 1.0 if _rng.randf() < 0.5 else -1.0
			_set_eye_visual(Color("#e8c84a"), 0.45)
			_set_mandible_glow(0.0)
		Mode.WINDUP:
			_mode_timer = WINDUP_TIME
			_strike_hit = false
			velocity.x = 0.0
			velocity.z = 0.0
			if is_instance_valid(_player):
				var toward := _flat(_player.global_position - global_position)
				if toward.length_squared() > 0.0001:
					_attack_dir = toward.normalized()
					rotation.y = _yaw_from_dir(_attack_dir)
			_set_eye_visual(Color("#ff3b14"), 2.4)
			_set_mandible_glow(0.95)
		Mode.STRIKE:
			_mode_timer = STRIKE_TIME
			_strike_hit = false
			_set_eye_visual(Color("#ff2400"), 2.6)
			_set_mandible_glow(1.1)
		Mode.RECOVERY:
			_mode_timer = RECOVERY_TIME
			velocity.x = 0.0
			velocity.z = 0.0
			_set_eye_visual(Color("#c49e48"), 0.25)
			_set_mandible_glow(0.0)
		Mode.STONE:
			velocity = Vector3.ZERO
			_set_eye_visual(Color("#5a574d"), 0.0)
			_set_mandible_glow(0.0)
			_update_hp_bar_visual()

func _build_hp_bar() -> void:
	var bar := WorldHPBar.attach(self, Vector3(0.0, BODY_HEIGHT + 0.48, 0.0))
	_hp_bar_mesh = bar.mesh
	_hp_bar_mat = bar.material
	_update_hp_bar_visual()

func _update_hp_bar_visual() -> void:
	if _hp_bar_mesh == null or not is_instance_valid(_hp_bar_mesh):
		return
	var show_bar := mode != Mode.STONE and hp > 0.0 and hp < _max_hp - 0.001
	_hp_bar_mesh.visible = show_bar
	if show_bar and _hp_bar_mat != null:
		_hp_bar_mat.set_shader_parameter("ratio", clampf(hp / _max_hp, 0.0, 1.0))

func _trigger_hit_flash() -> void:
	_hit_flash = HIT_FLASH_DURATION
	for material in _shell_materials:
		material.set_shader_parameter("hit_flash", 1.0)

func _update_hit_flash(delta: float) -> void:
	if _hit_flash <= 0.0:
		return
	_hit_flash = maxf(0.0, _hit_flash - delta)
	var strength := clampf(_hit_flash / HIT_FLASH_DURATION, 0.0, 1.0)
	for material in _shell_materials:
		material.set_shader_parameter("hit_flash", strength)

func _update_frost_visual(delta: float) -> void:
	var target := clampf(effects.get_strength("frost"), 0.0, 1.0)
	if absf(target - _frost_visual) <= 0.0005:
		return
	_frost_visual = move_toward(_frost_visual, target, delta * 3.2)
	if absf(_frost_visual - target) <= 0.001:
		_frost_visual = target
	for material in _shell_materials:
		material.set_shader_parameter("frost_amount", _frost_visual)

func _shake(strength: float) -> void:
	if is_inside_tree():
		get_tree().call_group("impact_camera", "shake_impact_at", global_position, strength)

func _set_eye_visual(color: Color, emission_strength: float) -> void:
	if _eye_mat == null:
		return
	_eye_mat.set_shader_parameter("albedo_color", color)
	_eye_mat.set_shader_parameter("emission_color", color)
	_eye_mat.set_shader_parameter("emission_strength", emission_strength)

func _set_mandible_glow(strength: float) -> void:
	if _mandible_mat == null:
		return
	_mandible_mat.set_shader_parameter("emission_color", Color("#ff6a22"))
	_mandible_mat.set_shader_parameter("emission_strength", strength)

func _animate_legs(delta: float, speed: float) -> void:
	if mode == Mode.DORMANT and ActorStatusVisuals.outside_view(self):
		return
	_animate_back_bottle(delta, speed)
	if _leg_meta.is_empty():
		return
	_idle_phase += delta
	var attack_pose := mode in [Mode.WINDUP, Mode.STRIKE, Mode.RECOVERY]
	if speed <= 0.05:
		var tuck_z := 0.22 if mode == Mode.DORMANT else 0.0
		var blend := minf(1.0, delta * 9.0)
		for meta in _leg_meta:
			var leg: Node3D = meta.node
			var side: float = meta.side
			var base_pos: Vector3 = meta.base_pos
			leg.rotation.y = lerpf(leg.rotation.y, 0.0, blend)
			leg.rotation.z = lerpf(leg.rotation.z, side * tuck_z, blend)
			leg.position.y = lerpf(leg.position.y, base_pos.y, blend)
		if _body_root != null and not attack_pose:
			var base_y := BODY_DORMANT_Y if mode == Mode.DORMANT else BODY_BASE_Y
			var breath := 0.004 if mode == Mode.DORMANT else 0.009
			_body_root.position.y = lerpf(_body_root.position.y, base_y + sin(_idle_phase * 2.4) * breath, blend)
			_body_root.rotation.z = lerpf(_body_root.rotation.z, 0.0, blend)
		return

	_walk_phase += delta * (speed * 5.2 + 2.2)
	var amp_scale := clampf(speed / CHASE_SPEED, 0.55, 1.25)
	for meta in _leg_meta:
		var leg: Node3D = meta.node
		var side: float = meta.side
		var phase: float = _walk_phase + float(meta.phase)
		var base_pos: Vector3 = meta.base_pos
		var swing := sin(phase)
		var lift := maxf(0.0, cos(phase))
		leg.rotation.y = side * swing * 0.38 * amp_scale
		leg.rotation.z = side * lift * 0.34 * amp_scale
		leg.position.y = base_pos.y + lift * 0.055 * amp_scale
	if _body_root != null and not attack_pose:
		_body_root.position.y = BODY_BASE_Y + absf(sin(_walk_phase)) * 0.020 * amp_scale
		_body_root.rotation.z = sin(_walk_phase) * 0.045 * amp_scale

func _get_world_controller() -> Node:
	if not is_instance_valid(_wet_world) and is_inside_tree():
		_wet_world = get_tree().get_first_node_in_group("world_controller")
	return _wet_world

func _is_water_at(world_pos: Vector3) -> bool:
	var world := _get_world_controller()
	return is_instance_valid(world) and world.has_method("get_water_depth_at") and float(world.get_water_depth_at(world_pos)) > 0.0

func _steer_avoid_water(desired_dir: Vector3, probe_dist := 1.4) -> Vector3:
	if desired_dir.length_squared() <= 0.0001:
		return Vector3.ZERO
	var dir := desired_dir.normalized()
	if not is_instance_valid(_get_world_controller()):
		return dir
	# If already in water (e.g. pushed or knocked in), actively swim/climb toward the nearest dry bank.
	if _is_water_at(global_position):
		var best_dir := Vector3.ZERO
		var best_dist := INF
		for i in 12:
			var ang := float(i) * (TAU / 12.0)
			var cand := Vector3(cos(ang), 0.0, sin(ang))
			for dist in [1.2, 2.4, 4.0]:
				if not _is_water_at(global_position + cand * dist):
					if dist < best_dist:
						best_dist = dist
						best_dir = cand
					break
		return best_dir if best_dir.length_squared() > 0.0001 else dir
	var near_wet := _is_water_at(global_position + dir * 0.7)
	var far_wet := _is_water_at(global_position + dir * probe_dist)
	if not near_wet and not far_wet:
		return dir
	for deg in [35.0, 70.0, 105.0, 140.0]:
		for sign_idx in 2:
			var s := _avoid_turn_sign if sign_idx == 0 else -_avoid_turn_sign
			var cand := dir.rotated(Vector3.UP, deg_to_rad(deg * s))
			if not _is_water_at(global_position + cand * 0.7) and not _is_water_at(global_position + cand * probe_dist):
				_avoid_turn_sign = s
				return cand
	return Vector3.ZERO

func _pick_dry_wander_target(anchor: Vector3, bias_dir := Vector3.ZERO) -> Vector3:
	for _attempt in 10:
		var ang := _rng.randf_range(0.0, TAU)
		if bias_dir.length_squared() > 0.001 and _attempt < 6:
			var base_ang := atan2(bias_dir.z, bias_dir.x)
			ang = base_ang + _rng.randf_range(-1.05, 1.05)
		var r := _rng.randf_range(3.5, 6.5)
		var cand := anchor + Vector3(cos(ang) * r, 0.0, sin(ang) * r)
		var mid := global_position.lerp(cand, 0.5)
		if not _is_water_at(cand) and not _is_water_at(mid):
			var route := _route(cand)
			if route.size() >= 2:
				return route[-1]
	return Vector3.INF

func _nav_map_ready(map: RID) -> bool:
	return NavigationServer3D.map_get_iteration_id(map) > 0 and not NavigationServer3D.map_get_regions(map).is_empty()

func _sweep_clear(a: Vector3, b: Vector3) -> bool:
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _clearance
	query.collision_mask = 2
	query.exclude = [get_rid()]
	var space := get_world_3d().direct_space_state
	var start := Transform3D(Basis.IDENTITY, a + Vector3.UP * (_body_size.y * 0.5 + 0.08))
	var motion := b - a
	query.transform = start
	query.motion = motion
	var fraction := space.cast_motion(query)
	var end := 1.0
	if fraction.size() == 2 and fraction[0] < 0.9999:
		end = minf(1.0, fraction[1] + 0.012 / maxf(0.012, motion.length()))
	query.transform.origin = start.origin + end * motion
	query.motion = Vector3.ZERO
	if not space.intersect_shape(query, 1).is_empty():
		return false
	return end >= 0.9999

func _route_has_water(route: PackedVector3Array) -> bool:
	if not is_instance_valid(_get_world_controller()):
		return false
	var start_in_water := _is_water_at(global_position)
	for i in range(1, route.size()):
		var seg_a := route[i - 1]
		var seg_b := route[i]
		var steps := maxi(1, ceili(_flat(seg_b - seg_a).length() / 1.25))
		for j in range(1, steps + 1):
			var pt := seg_a.lerp(seg_b, float(j) / float(steps))
			if _is_water_at(pt):
				if start_in_water and i == 1 and j == 1:
					continue
				return true
	return false

func _route(dest: Vector3, allow_water := false) -> PackedVector3Array:
	var map := get_world_3d().navigation_map
	if not _nav_map_ready(map):
		if not _sweep_clear(global_position, dest):
			return PackedVector3Array()
		var direct := PackedVector3Array([global_position, dest])
		if not allow_water and _route_has_water(direct):
			return PackedVector3Array()
		return direct
	var projected := NavigationServer3D.map_get_closest_point(map, dest)
	if _flat(projected - dest).length() > 2.2 or absf(projected.y - dest.y) > 2.5:
		return PackedVector3Array()
	var start_pt := NavigationServer3D.map_get_closest_point(map, global_position)
	var route := NavigationServer3D.map_get_path(map, start_pt, projected, true)
	if route.size() < 2 or route[-1].distance_to(projected) > 0.85:
		return PackedVector3Array()
	if not allow_water and _route_has_water(route):
		return PackedVector3Array()
	return route

func _route_length(route: PackedVector3Array) -> float:
	if route.is_empty():
		return INF
	var length := global_position.distance_to(route[0])
	for i in range(1, route.size()):
		length += route[i - 1].distance_to(route[i])
	return length

func _set_path(route: PackedVector3Array) -> void:
	_path = route
	_waypoint = 1 if route.size() > 1 else 0
	_nudge_to = Vector3.INF
	_walk_origin = Vector3.INF
	_probe_in = 0.0

func _detour_step(dir: Vector3, waypoint: Vector3) -> Vector3:
	var best := Vector3.INF
	var best_cost := INF
	var map := get_world_3d().navigation_map
	var mapped := _nav_map_ready(map)
	var in_water := _is_water_at(global_position)
	for angle: float in [-40.0, 40.0, -68.0, 68.0, -95.0, 95.0, -120.0, 120.0]:
		var candidate := global_position + dir.rotated(Vector3.UP, deg_to_rad(angle * _avoid_turn_sign)) * 1.15
		if mapped:
			var snap := NavigationServer3D.map_get_closest_point(map, candidate)
			if _flat(snap - candidate).length() > 0.35 or absf(snap.y - candidate.y) > 0.8:
				continue
			candidate = snap
		if not in_water and _is_water_at(candidate):
			continue
		if not _sweep_clear(global_position, candidate):
			continue
		var cost := _flat(waypoint - candidate).length()
		if not _sweep_clear(candidate, waypoint):
			cost += 2.0
		if cost < best_cost:
			best_cost = cost
			best = candidate
	return best

func _follow_path_direction(dt: float, agility: float) -> Vector3:
	while _waypoint < _path.size() and _flat(_path[_waypoint] - global_position).length() < 0.25:
		_waypoint += 1
	if _waypoint >= _path.size():
		return Vector3.ZERO
	var waypoint := _path[_waypoint]
	var dir := _flat(waypoint - global_position).normalized()
	_probe_in -= dt
	if _nudge_to.is_finite() and _flat(_nudge_to - global_position).length() < 0.18:
		_nudge_to = Vector3.INF
		_probe_in = 0.0
	if _probe_in <= 0.0:
		var stuck := _walk_origin.is_finite() and _flat(global_position - _walk_origin).length() < 0.08 * maxf(0.2, agility)
		_walk_origin = global_position
		_probe_in = 0.28
		if _flat(waypoint - global_position).length() < 1.35:
			var ahead_index := _waypoint
			for i in range(_waypoint + 1, _path.size()):
				if _flat(_path[i] - global_position).length() >= 2.25:
					break
				if _sweep_clear(global_position, _path[i]):
					ahead_index = i
			if ahead_index > _waypoint:
				_waypoint = ahead_index
				waypoint = _path[_waypoint]
				dir = _flat(waypoint - global_position).normalized()
				_nudge_to = Vector3.INF
				stuck = false
		var ahead := global_position.move_toward(waypoint, 0.85)
		if stuck or (not _nudge_to.is_finite() and not _sweep_clear(global_position, ahead)):
			_nudge_to = _detour_step(dir, waypoint)
			if not _nudge_to.is_finite():
				_blocked_goal = _path[-1]
				_blocked_for = 1.6
				_set_path(PackedVector3Array())
				return Vector3.ZERO
	if _nudge_to.is_finite():
		dir = _flat(_nudge_to - global_position).normalized()
	return dir

func _plan_flee_path(player_pos: Vector3, away_dir: Vector3) -> bool:
	var current_dist := _flat(global_position - player_pos).length()
	var best_route := PackedVector3Array()
	var best_score := -INF
	var best_goal := Vector3.INF
	var map := get_world_3d().navigation_map
	var mapped := _nav_map_ready(map)
	var angles := PackedFloat32Array([0.0, 26.0, -26.0, 52.0, -52.0, 78.0, -78.0, 108.0, -108.0, 138.0, -138.0])
	var distances := PackedFloat32Array([12.0, 16.5, 7.5]) if mapped else PackedFloat32Array([12.0, 7.5, 4.5, 2.8])
	for dist in distances:
		for deg in angles:
			var dir := away_dir.rotated(Vector3.UP, deg_to_rad(deg * _avoid_turn_sign))
			var cand := global_position + dir * dist
			if _blocked_for > 0.0 and _flat(cand - _blocked_goal).length() < 1.8:
				continue
			if not _is_water_at(global_position) and _is_water_at(cand):
				continue
			var route := _route(cand)
			if route.size() < 2:
				continue
			var end_pt := route[-1]
			if _flat(end_pt - global_position).length() < 1.5:
				continue
			var end_dist := _flat(end_pt - player_pos).length()
			var path_len := _route_length(route)
			var min_player_dist := INF
			for i in range(1, route.size()):
				min_player_dist = minf(min_player_dist, _flat(route[i] - player_pos).length())
			var safety_floor := minf(current_dist - 0.5, 2.8)
			var proximity_penalty := 0.0
			if min_player_dist < safety_floor:
				proximity_penalty = (safety_floor - min_player_dist) * 6.0
			var angle_bias := -absf(deg) * 0.015
			var score := end_dist * 2.0 - path_len * 0.45 - proximity_penalty + angle_bias
			if score > best_score:
				best_score = score
				best_route = route
				best_goal = end_pt
		if not best_route.is_empty() and _flat(best_goal - player_pos).length() >= maxf(current_dist + 3.0, FLEE_SAFE_DIST):
			break
	if best_route.is_empty():
		_set_path(PackedVector3Array())
		_flee_goal = Vector3.INF
		return false
	_set_path(best_route)
	_flee_goal = best_goal
	return true

func _effective_sight() -> float:
	return SIGHT * effects.get_sight_range_multiplier()

func _pick_blind_panic_dir(hint_dir: Vector3 = Vector3.ZERO) -> Vector3:
	var base_dir := _flat(hint_dir)
	if base_dir.length_squared() > 0.0001:
		base_dir = base_dir.normalized()
		var angle := _rng.randf_range(-0.95, 0.95) if _rng.randf() < 0.55 else _rng.randf_range(-PI, PI)
		base_dir = base_dir.rotated(Vector3.UP, angle)
	else:
		var angle := _rng.randf_range(0.0, TAU)
		base_dir = Vector3(sin(angle), 0.0, cos(angle))
	var safe_dir := _steer_avoid_water(base_dir, 1.4)
	return safe_dir if safe_dir.length_squared() > 0.0001 else base_dir

func _ground_move(delta: float) -> void:
	var base_vx := velocity.x
	var base_vz := velocity.z
	var kb_active := _knockback_velocity.length_squared() > 0.0001
	if _knockback_airborne:
		velocity.x = _knockback_velocity.x
		velocity.z = _knockback_velocity.z
	elif kb_active:
		velocity.x = base_vx + _knockback_velocity.x
		velocity.z = base_vz + _knockback_velocity.z
	if kb_active:
		var kb_decay := 10.0 if _knockback_airborne else 14.0
		_knockback_velocity = _knockback_velocity.move_toward(Vector3.ZERO, kb_decay * delta)
	var in_water := _is_water_at(global_position) and global_position.y < WorldController.WATER_LEVEL
	if in_water:
		var immersion := WaterPhysics.submerged_fraction(WorldController.WATER_LEVEL, global_position.y, BODY_HEIGHT)
		velocity.y += (WaterPhysics.buoyancy(GameConfig.GRAVITY, immersion, WATER_RELATIVE_DENSITY) - GameConfig.GRAVITY) * delta
		velocity.y *= WaterPhysics.vertical_damping(velocity.y, immersion, delta)
		var h_damp := WaterPhysics.horizontal_damping(immersion, delta)
		velocity.x *= h_damp
		velocity.z *= h_damp
		_knockback_airborne = false
		gravity_motion.slide(self)
		_knockback_velocity = AlchemicalForces.resolve_wall_impact(self, _knockback_velocity)
		return
	if _knockback_airborne:
		velocity.y -= GameConfig.GRAVITY * delta
		gravity_motion.slide(self)
		_knockback_velocity = AlchemicalForces.resolve_wall_impact(self, _knockback_velocity)
		if is_on_wall():
			_knockback_velocity = Vector3.ZERO
		if is_on_floor() and velocity.y <= 0.0:
			_knockback_airborne = false
		return
	velocity.y = -0.45 if is_on_floor() else velocity.y - GameConfig.GRAVITY * delta
	gravity_motion.slide(self)
	_knockback_velocity = AlchemicalForces.resolve_wall_impact(self, _knockback_velocity)
	if kb_active:
		if is_on_wall():
			_knockback_velocity = Vector3.ZERO
		velocity.x = base_vx
		velocity.z = base_vz

func _update_wetness(delta: float) -> void:
	var world := _get_world_controller()
	var contact := is_instance_valid(world) and world.has_method("is_touching_water") and bool(world.is_touching_water(global_position, BODY_HALF_X))
	effects.set_wet_contact(contact)
	var strength := effects.get_strength("wet")
	if strength <= 0.0:
		_wet_drip_credit = 0.0
		return
	_wet_drip_credit += 10.0 * strength * delta
	if _wet_drip_credit >= 1.0:
		_wet_drip_credit -= 1.0
		get_tree().call_group("world_particles", "wet_drip_from", self)

func wet_drip_origin(direction: Vector3, clearance: float) -> Vector3:
	var ray := global_basis.inverse() * direction
	var span := maxf(absf(ray.x) / maxf(BODY_HALF_X, 0.1), absf(ray.z) / maxf(BODY_HALF_Z, 0.1))
	return global_position + Vector3(0.0, BODY_HEIGHT * 0.55, 0.0) + direction * (1.0 / maxf(span, 0.001) + clearance)

func blocks_wet_drip(point: Vector3, clearance: float) -> bool:
	var hit := global_transform.affine_inverse() * point
	return absf(hit.x) <= BODY_HALF_X + clearance and absf(hit.z) <= BODY_HALF_Z + clearance and hit.y >= -clearance and hit.y <= BODY_HEIGHT + clearance

# Specializations can take over their own attack phases after shared status,
# knockback, networking and paralysis handling.
func _begin_attack() -> void:
	_enter(Mode.WINDUP)

func _can_wind_up(distance: float) -> bool:
	return distance <= ATTACK_RANGE

func _chase_velocity(dir: Vector3, toward: Vector3, delta: float, agility: float) -> Vector3:
	var facing := toward if dir.is_zero_approx() else dir
	rotation.y = lerp_angle(rotation.y, _yaw_from_dir(facing), minf(1.0, delta * 9.0))
	return dir * CHASE_SPEED * agility

func _armor_multiplier(_context: Dictionary) -> float:
	return 1.0

func _step_special_attack(_delta: float, _agility: float) -> bool:
	return false

var _idle_elapsed := 0.0

func _physics_process(delta: float) -> void:
	# Batch idle work only between perception checks on local, offscreen actors.
	if mode == Mode.DORMANT and _dormant_timer > _idle_elapsed + delta and _hit_flash <= 0.0 and is_on_floor() and not _knockback_airborne and _knockback_velocity.is_zero_approx() and gravity_motion.impulse.is_zero_approx():
		if effects.is_inactive() and (not multiplayer.has_multiplayer_peer() or multiplayer.multiplayer_peer is OfflineMultiplayerPeer) and ActorStatusVisuals.outside_view(self):
			_idle_elapsed += delta
			return
	if mode == Mode.DORMANT and effects.is_inactive():
		delta += _idle_elapsed
	_idle_elapsed = 0.0
	_update_hit_flash(delta)
	_update_frost_visual(delta)
	if hp > 0.0 and mode != Mode.STONE:
		ALCHEMICAL_FORCES.emit_actor_gravity(self, effects.get_strength("gravity"), delta)
	var network := _enemy_network()
	if network != null and network.is_replica():
		var prev_pos := global_position
		if _replica_position.is_finite():
			global_position = global_position.lerp(_replica_position, 1.0 - exp(-15.0 * delta))
			rotation.y = lerp_angle(rotation.y, _replica_rotation, 1.0 - exp(-15.0 * delta))
		if _body_root != null and mode != Mode.STONE:
			_update_wetness(delta)
			var disp := global_position - prev_pos
			var horiz_speed := Vector2(disp.x, disp.z).length() / maxf(delta, 0.001)
			_animate_legs(delta, horiz_speed)
			if mode == Mode.WINDUP:
				_mode_timer = maxf(0.0, _mode_timer - delta * (1.0 - decay))
				var progress := 1.0 - clampf(_mode_timer / WINDUP_TIME, 0.0, 1.0)
				_body_root.rotation.x = lerpf(0.0, 0.42, progress)
				_body_root.position.y = BODY_BASE_Y + 0.07 * progress
				if _mandible_l != null and _mandible_r != null:
					_mandible_l.rotation.y = 0.38 * progress
					_mandible_r.rotation.y = -0.38 * progress
			elif mode == Mode.STRIKE:
				_body_root.rotation.x = -0.18
				_body_root.position.y = BODY_BASE_Y
				if _mandible_l != null and _mandible_r != null:
					_mandible_l.rotation.y = -0.22
					_mandible_r.rotation.y = 0.22
			elif mode == Mode.RECOVERY:
				_mode_timer = maxf(0.0, _mode_timer - delta * (1.0 - decay))
				var t := 1.0 - clampf(_mode_timer / RECOVERY_TIME, 0.0, 1.0)
				_body_root.rotation.x = lerpf(-0.18, 0.0, minf(1.0, t * 2.5))
				_body_root.position.y = BODY_BASE_Y
		return
	_replica_position = Vector3.INF
	if _body_root == null or mode == Mode.STONE:
		return

	_update_wetness(delta)
	_retaliate_timer = maxf(0.0, _retaliate_timer - delta)
	_flee_attack_cooldown = maxf(0.0, _flee_attack_cooldown - delta)
	_blocked_for = maxf(0.0, _blocked_for - delta)
	_base_repel_timer = maxf(0.0, _base_repel_timer - delta)

	if _knockback_airborne:
		_ground_move(delta)
		return

	if effects.is_paralyzed():
		velocity.x = 0.0
		velocity.z = 0.0
		_animate_legs(delta, 0.0)
		_ground_move(delta)
		return

	var agility := (1.0 - decay) * effects.get_movement_multiplier()
	if _step_special_attack(delta, agility):
		return
	var eff_sight := _effective_sight()

	match mode:
		Mode.DORMANT:
			_dormant_timer -= delta
			if _dormant_timer <= 0.0:
				_dormant_timer = DORMANT_CHECK_INTERVAL
				if PersistentBase.is_in_safe_zone(get_tree(), global_position, 0.5):
					_base_repel_timer = 2.6
					_enter(Mode.FLEE)
					return
				_player = _find_nearest_player()
				if is_instance_valid(_player):
					var dist := global_position.distance_to(_player.global_position)
					if dist <= ACTIVE_RANGE:
						if dist <= eff_sight and not PersistentBase.is_in_safe_zone(get_tree(), _player.global_position):
							_enter(Mode.FLEE if _should_flee() else Mode.CHASE)
						else:
							_enter(Mode.WANDER)
						return
			_animate_legs(delta, 0.0)
			if not is_on_floor() or _is_water_at(global_position) or _knockback_velocity.length_squared() > 0.0001 or not gravity_motion.impulse.is_zero_approx():
				velocity.x = 0.0
				velocity.z = 0.0
				_ground_move(delta)

		Mode.WANDER:
			if PersistentBase.is_in_safe_zone(get_tree(), global_position, 0.4):
				_base_repel_timer = 2.4
				_enter(Mode.FLEE)
				return
			_player = _find_nearest_player()
			if not is_instance_valid(_player) and _blind_panic_timer <= 0.0:
				_enter(Mode.DORMANT)
				return
			var p_dist := global_position.distance_to(_player.global_position) if is_instance_valid(_player) else INF
			if p_dist > ACTIVE_RANGE and _blind_panic_timer <= 0.0:
				_enter(Mode.DORMANT)
				return
			if p_dist <= eff_sight and _base_repel_timer <= 0.0 and not PersistentBase.is_in_safe_zone(get_tree(), _player.global_position):
				_blind_panic_timer = 0.0
				_enter(Mode.FLEE if _should_flee() else Mode.CHASE)
				return
			if _blind_panic_timer > 0.0:
				_blind_panic_timer = maxf(0.0, _blind_panic_timer - delta)
				_blind_panic_retarget -= delta
				if _blind_panic_retarget <= 0.0 or _blind_panic_dir.length_squared() <= 0.0001 or is_on_wall():
					_blind_panic_retarget = _rng.randf_range(0.95, 1.25)
					_blind_panic_dir = _pick_blind_panic_dir(_blind_panic_hint if _rng.randf() < 0.5 else Vector3.ZERO)
				var pdir := _steer_avoid_water(_blind_panic_dir, 1.4)
				if pdir.length_squared() <= 0.0001:
					pdir = _blind_panic_dir
				if PersistentBase.is_in_safe_zone(get_tree(), global_position + pdir * 2.0, 0.5):
					var away_base := PersistentBase.get_safe_zone_repel_dir(get_tree(), global_position)
					if away_base.length_squared() > 0.0001:
						pdir = away_base
						_blind_panic_dir = pdir
				var panic_speed := CHASE_SPEED * 0.92 * agility
				velocity.x = pdir.x * panic_speed
				velocity.z = pdir.z * panic_speed
				rotation.y = lerp_angle(rotation.y, _yaw_from_dir(pdir), minf(1.0, delta * 9.0))
				_animate_legs(delta, panic_speed)
				_ground_move(delta)
				return

			var move_speed := 0.0
			if _wander_target.is_finite():
				var to_target := _flat(_wander_target - global_position)
				_mode_timer -= delta
				if to_target.length() <= 0.45 or _mode_timer <= 0.0:
					_wander_target = Vector3.INF
					_set_path(PackedVector3Array())
					_wander_wait = _rng.randf_range(1.6, 3.8)
					velocity.x = 0.0
					velocity.z = 0.0
				else:
					var desired_dir := _follow_path_direction(delta, agility)
					if desired_dir.length_squared() <= 0.0001:
						desired_dir = to_target.normalized()
					var dir := _steer_avoid_water(desired_dir, 1.3)
					if dir.length_squared() <= 0.0001:
						_wander_target = Vector3.INF
						_set_path(PackedVector3Array())
						_wander_wait = _rng.randf_range(0.6, 1.4)
						velocity.x = 0.0
						velocity.z = 0.0
					else:
						move_speed = WANDER_SPEED * agility
						velocity.x = dir.x * move_speed
						velocity.z = dir.z * move_speed
						rotation.y = lerp_angle(rotation.y, _yaw_from_dir(dir), minf(1.0, delta * 7.0))
			else:
				if _is_water_at(global_position):
					var dry_dir := _steer_avoid_water(Vector3.FORWARD, 1.3)
					if dry_dir.length_squared() > 0.0001:
						move_speed = WANDER_SPEED * agility
						velocity.x = dry_dir.x * move_speed
						velocity.z = dry_dir.z * move_speed
						rotation.y = lerp_angle(rotation.y, _yaw_from_dir(dry_dir), minf(1.0, delta * 7.0))
					else:
						velocity.x = 0.0
						velocity.z = 0.0
				else:
					velocity.x = 0.0
					velocity.z = 0.0
					_wander_wait -= delta * (1.0 - decay)
					if _wander_wait <= 0.0:
						var anchor := _home_world()
						if _flat(global_position - anchor).length() > 9.0:
							anchor = global_position
						_wander_target = _pick_dry_wander_target(anchor)
						if _wander_target.is_finite():
							_set_path(_route(_wander_target))
						_mode_timer = 5.5
			_animate_legs(delta, move_speed)
			_ground_move(delta)

		Mode.CHASE:
			_player = _find_nearest_player()
			if not is_instance_valid(_player):
				_enter(Mode.DORMANT)
				return
			var p_dist := global_position.distance_to(_player.global_position)
			if p_dist > ACTIVE_RANGE:
				_enter(Mode.DORMANT)
				return
			if PersistentBase.is_in_safe_zone(get_tree(), global_position, 0.6) or PersistentBase.is_in_safe_zone(get_tree(), _player.global_position):
				if PersistentBase.is_in_safe_zone(get_tree(), global_position, 2.5):
					_base_repel_timer = 2.6
					_enter(Mode.FLEE)
				else:
					_base_repel_timer = 1.8
					var away_base := PersistentBase.get_safe_zone_repel_dir(get_tree(), global_position)
					_enter(Mode.WANDER)
					_wander_wait = 0.0
					_wander_target = _pick_dry_wander_target(global_position, away_base)
					if _wander_target.is_finite():
						_set_path(_route(_wander_target))
					_mode_timer = 4.5
				return
			if p_dist > eff_sight:
				_enter(Mode.WANDER)
				return
			if _should_flee():
				_enter(Mode.FLEE)
				return
			if _can_wind_up(p_dist):
				_begin_attack()
				return

			var toward := _flat(_player.global_position - global_position)
			var move_speed := 0.0
			if toward.length_squared() > 0.0001:
				_repath_timer -= delta
				if _waypoint >= _path.size() or (_repath_timer <= 0.0 and (not _last_plan_target.is_finite() or _last_plan_target.distance_to(_player.global_position) > 0.55)):
					_repath_timer = 0.32
					_last_plan_target = _player.global_position
					var route := _route(_player.global_position)
					if route.size() >= 2:
						_set_path(route)
					else:
						_set_path(PackedVector3Array())
				var desired_dir := _follow_path_direction(delta, agility)
				if desired_dir.length_squared() <= 0.0001:
					desired_dir = toward.normalized()
				var dir := _steer_avoid_water(desired_dir, 1.4)
				var motion := _chase_velocity(dir, toward, delta, agility)
				move_speed = motion.length()
				velocity.x = motion.x
				velocity.z = motion.z
			else:
				velocity.x = 0.0
				velocity.z = 0.0
			_animate_legs(delta, move_speed)
			_ground_move(delta)

		Mode.FLEE:
			var repelled_by_base := _base_repel_timer > 0.0 or PersistentBase.is_in_safe_zone(get_tree(), global_position, 0.5)
			var flee_origin := global_position
			var flee_dist := INF
			var safe_dist := FLEE_SAFE_DIST
			if repelled_by_base:
				var base := PersistentBase.get_active_base(get_tree())
				if base == null:
					_base_repel_timer = 0.0
					_enter(Mode.WANDER)
					return
				flee_origin = base.global_position
				flee_dist = _flat(global_position - flee_origin).length()
				safe_dist = PersistentBase.SAFE_ZONE_RADIUS + 3.5
			else:
				_player = _find_nearest_player()
				if not is_instance_valid(_player):
					_enter(Mode.DORMANT)
					return
				flee_origin = _player.global_position
				flee_dist = global_position.distance_to(flee_origin)
				if flee_dist > ACTIVE_RANGE:
					_enter(Mode.DORMANT)
					return
				if flee_dist <= ATTACK_RANGE and _flee_attack_cooldown <= 0.0 and not PersistentBase.is_in_safe_zone(get_tree(), flee_origin):
					_enter(Mode.WINDUP)
					return
				if not _should_flee():
					_enter(Mode.WANDER if PersistentBase.is_in_safe_zone(get_tree(), flee_origin) else Mode.CHASE)
					return
			_flee_timer = maxf(0.0, _flee_timer - delta)
			var away := _flat(global_position - flee_origin)
			var away_dir := away.normalized() if away.length_squared() > 0.0001 else Vector3.FORWARD
			if flee_dist >= safe_dist and _flee_timer <= 0.0 and (not repelled_by_base or _base_repel_timer <= 0.0):
				_home_local = position
				_enter(Mode.WANDER)
				_wander_wait = 0.0
				_wander_target = _pick_dry_wander_target(global_position, away_dir)
				if _wander_target.is_finite():
					_set_path(_route(_wander_target))
				_mode_timer = 4.0
				return

			_repath_timer -= delta
			var need_repath := _waypoint >= _path.size()
			if not need_repath and _repath_timer <= 0.0:
				_repath_timer = 0.65
				if not _flee_goal.is_finite() or _flat(_flee_goal - flee_origin).length() < maxf(flee_dist + 2.5, safe_dist - 1.0):
					need_repath = true
			if need_repath:
				_plan_flee_path(flee_origin, away_dir)
				_repath_timer = 0.65

			var path_dir := _follow_path_direction(delta, agility)
			var dir := Vector3.ZERO
			if path_dir.length_squared() > 0.0001:
				_flee_weave_phase += delta * 1.7
				var candidate_dir := path_dir
				if _path.size() == 2 and not _nudge_to.is_finite():
					var woven := path_dir.rotated(Vector3.UP, sin(_flee_weave_phase) * 0.20)
					if _sweep_clear(global_position, global_position + woven * 1.4):
						candidate_dir = woven
				dir = _steer_avoid_water(candidate_dir, 1.5)
			else:
				_flee_weave_phase += delta * 1.7
				var woven := away_dir.rotated(Vector3.UP, sin(_flee_weave_phase) * 0.24)
				var detour := _detour_step(woven, global_position + away_dir * 4.0)
				if detour.is_finite():
					dir = _steer_avoid_water(_flat(detour - global_position).normalized(), 1.5)
				else:
					dir = _steer_avoid_water(woven, 1.7)

			var move_speed := 0.0
			if dir.length_squared() > 0.0001:
				move_speed = FLEE_SPEED * agility
				velocity.x = dir.x * move_speed
				velocity.z = dir.z * move_speed
				rotation.y = lerp_angle(rotation.y, _yaw_from_dir(dir), minf(1.0, delta * 10.0))
			else:
				velocity.x = 0.0
				velocity.z = 0.0
			_animate_legs(delta, move_speed)
			_ground_move(delta)

		Mode.WINDUP:
			if PersistentBase.is_in_safe_zone(get_tree(), global_position, 0.5) or (is_instance_valid(_player) and PersistentBase.is_in_safe_zone(get_tree(), _player.global_position)):
				_base_repel_timer = 2.4
				_enter(Mode.FLEE)
				return
			velocity.x = 0.0
			velocity.z = 0.0
			rotation.y = _yaw_from_dir(_attack_dir)
			_mode_timer -= delta * (1.0 - decay) * clampf(agility, 0.45, 1.35)
			var progress := 1.0 - clampf(_mode_timer / WINDUP_TIME, 0.0, 1.0)
			# Rear carapace up and flare mandibles open as a clear telegraph
			_body_root.rotation.x = lerpf(0.0, 0.42, progress)
			_body_root.position.y = BODY_BASE_Y + 0.07 * progress
			if _mandible_l != null and _mandible_r != null:
				_mandible_l.rotation.y = 0.38 * progress
				_mandible_r.rotation.y = -0.38 * progress
			_animate_legs(delta, 0.0)
			_ground_move(delta)
			if _mode_timer <= 0.0:
				_enter(Mode.STRIKE)
				if network != null and network.has_method("broadcast_combat_event"):
					network.broadcast_combat_event("beetle_strike", global_position, {"id": enemy_network_id()})

		Mode.STRIKE:
			rotation.y = _yaw_from_dir(_attack_dir)
			var lunge := STRIKE_LUNGE_SPEED * agility
			if _is_water_at(global_position + _attack_dir * 0.85) and not _is_water_at(global_position):
				lunge = 0.0
			velocity.x = _attack_dir.x * lunge
			velocity.z = _attack_dir.z * lunge
			_body_root.rotation.x = -0.18
			if _mandible_l != null and _mandible_r != null:
				_mandible_l.rotation.y = -0.22
				_mandible_r.rotation.y = 0.22
			_animate_legs(delta, lunge)
			_ground_move(delta)
			if not _strike_hit:
				_check_strike_hit()
			_mode_timer -= delta * (1.0 - decay)
			if _mode_timer <= 0.0:
				_enter(Mode.RECOVERY)

		Mode.RECOVERY:
			velocity.x = 0.0
			velocity.z = 0.0
			_mode_timer -= delta * (1.0 - decay)
			var t := 1.0 - clampf(_mode_timer / RECOVERY_TIME, 0.0, 1.0)
			_body_root.rotation.x = lerpf(-0.18, 0.0, minf(1.0, t * 2.5))
			_animate_legs(delta, 0.0)
			_ground_move(delta)
			if _mode_timer <= 0.0:
				if hp < _max_hp * FLEE_HP_RATIO:
					_retaliate_timer = 0.0
				_player = _find_nearest_player()
				if is_instance_valid(_player):
					var p_dist := global_position.distance_to(_player.global_position)
					if p_dist <= eff_sight:
						if _should_flee():
							_flee_attack_cooldown = 2.6
							_enter(Mode.FLEE)
						else:
							_enter(Mode.CHASE)
					elif p_dist <= ACTIVE_RANGE:
						_enter(Mode.WANDER)
					else:
						_enter(Mode.DORMANT)
				else:
					_enter(Mode.DORMANT)

func _check_strike_hit() -> void:
	if not is_instance_valid(_player):
		return
	if _player is PlayerController and _player.slime_stats != null and _player.slime_stats.is_dead:
		return
	var diff := _player.global_position - global_position
	var flat_diff := _flat(diff)
	var dist := flat_diff.length()
	if dist > ATTACK_RANGE + 0.45 or absf(diff.y) > 1.35:
		return
	if dist > 0.28 and flat_diff.normalized().dot(_attack_dir) <= 0.68:
		return
	_strike_hit = true
	var impulse := _attack_dir * 4.2 + Vector3.UP * 2.8
	_strike_current_player(ATTACK_DAMAGE, impulse, "巨型甲虫啃咬")

func _strike_current_player(damage: float, impulse: Vector3, source: String) -> void:
	if _player.is_in_group("network_players"):
		var network := _enemy_network()
		if network != null:
			network.strike_player(_player, damage, impulse, source)
		return
	if _player.has_method("get_mass_scaled_impact_velocity"):
		impulse = _player.get_mass_scaled_impact_velocity(impulse)
	InteractionResolver.apply_damage_points(_player, damage, {"source": source, "direct": true})
	if _player.has_method("launch_from_trap"):
		_player.launch_from_trap(impulse)

func _hit_by_loose_item(body: Node3D) -> void:
	var network := _enemy_network()
	if not body is PhysicalItem or mode == Mode.STONE or hp <= 0.0 or body.is_claimed or (network != null and network.is_replica()):
		return
	var towards := (global_position + Vector3.UP * 0.45 - body.global_position).normalized()
	var closing: float = body.linear_velocity.dot(towards)
	if closing < 2.4:
		return
	var force: float = body.get_total_mass() * closing
	if force >= 0.6:
		InteractionResolver.apply_damage_points(self, clampf(force * 8.0, 3.0, 30.0), {"source": "投掷物"})

func apply_knockback(impulse: Vector3) -> void:
	var network := _enemy_network()
	if mode == Mode.STONE or hp <= 0.0 or (network != null and network.is_replica()):
		return
	var horiz := Vector2(_knockback_velocity.x + impulse.x, _knockback_velocity.z + impulse.z)
	if horiz.length() > 13.5:
		horiz = horiz.normalized() * 13.5
	_knockback_velocity = Vector3(horiz.x, 0.0, horiz.y)
	if impulse.y > 1.5:
		velocity.y = clampf(maxf(velocity.y, impulse.y), 0.0, 6.2)
		_knockback_airborne = true

func launch_from_explosion(impulse: Vector3) -> void:
	var network := _enemy_network()
	if mode == Mode.STONE or (network != null and network.is_replica()):
		return
	_knockback_velocity = Vector3(impulse.x, 0.0, impulse.z)
	velocity = impulse
	_knockback_airborne = true

func launch_from_trap(launch: Vector3) -> void:
	launch_from_explosion(launch)

func get_interaction_responses(_context: Dictionary) -> Dictionary:
	if mode == Mode.STONE or hp <= 0.0:
		return {}
	return effects.get_responses().merged(InteractionResolver.RESTORATION_RESPONSES).merged(DAMAGE_RESPONSES)

func apply_interaction(accepted: Dictionary, context: Dictionary) -> Dictionary:
	if mode == Mode.STONE or hp <= 0.0:
		return {}
	var network := _enemy_network()
	if network != null and network.is_replica():
		if String(context.get("source", "")) == "古代穿刺机关":
			return {}
		network.forward_hit(self, accepted, context)
		for channel in DAMAGE_RESPONSES:
			if float(accepted.get(channel, 0.0)) > 0.0:
				if bool(context.get("direct", true)):
					_trigger_hit_flash()
					_shake(0.26)
				return {"damaged": true, "tool_wear": 2.0}
		return {}
	var result := effects.apply_properties(accepted)
	var dmg_mult := effects.get_damage_taken_multiplier() * _armor_multiplier(context)
	var loss := 0.0
	var pending_recovery := {}
	for channel in InteractionResolver.SIGNED_RESTORATION:
		if not accepted.has(channel):
			continue
		var amount := InteractionResolver.restoration_amount(channel, accepted[channel], _max_hp)
		if amount < 0.0:
			var before := hp
			hp = maxf(hp + amount * dmg_mult, 0.0)
			result[channel] = hp - before
			loss += maxf(0.0, before - hp)
		elif amount > 0.0:
			pending_recovery[channel] = amount
	for channel in DAMAGE_RESPONSES:
		if not accepted.has(channel):
			continue
		var amount := float(accepted[channel])
		if channel == InteractionResolver.DAMAGE_STRENGTH:
			amount = InteractionResolver.damage_points(amount)
		var before := hp
		hp = maxf(0.0, hp - maxf(amount, 0.0) * dmg_mult)
		result[channel] = before - hp
		loss += result[channel]
	if hp > 0.0 and not pending_recovery.is_empty():
		for channel in pending_recovery:
			var queued := effects.queue_recovery(float(pending_recovery[channel]) / _max_hp)
			result[channel] = queued * _max_hp
	if loss <= 0.0:
		return result
	var direct_hit := bool(context.get("direct", true))
	_update_hp_bar_visual()
	if hp <= 0.0:
		if direct_hit:
			_shake(0.36)
		if network != null:
			network.mark_dead(self)
		_selectable(false)
		set_physics_process(false)
		if is_inside_tree():
			get_tree().call_group("world_particles", "harvest_chips", global_position, Color("#2f472a"), 5)
			get_tree().call_group("world_particles", "harvest_chips", global_position + Vector3.UP * 0.15, Color("#d4b468"), 3)
			get_tree().call_group("world_particles", "dust", global_position + Vector3.UP * 0.15, 1.1)
			_drop_rewards()
		queue_free()
	else:
		var melee_hit := _is_melee_hit(context)
		if direct_hit:
			_trigger_hit_flash()
			_shake(clampf(0.22 + loss * 0.005, 0.22, 0.34))
		var hit_from: Variant = context.get("hit_from", Vector3.INF)
		var ref_pos: Vector3 = hit_from if hit_from is Vector3 and (hit_from as Vector3).is_finite() else Vector3.INF
		_player = _find_nearest_player(ref_pos)
		var eff_sight := _effective_sight()
		if melee_hit and mode == Mode.FLEE:
			_retaliate_timer = RETALIATE_DURATION
			if is_instance_valid(_player):
				if global_position.distance_to(_player.global_position) <= ATTACK_RANGE + 0.35:
					_enter(Mode.WINDUP)
				else:
					_enter(Mode.CHASE)
		if _should_flee() and mode not in [Mode.WINDUP, Mode.STRIKE, Mode.RECOVERY, Mode.FLEE]:
			if is_instance_valid(_player) and global_position.distance_to(_player.global_position) <= eff_sight:
				if effects.get_strength(StatusEffects.FROST) > 0.01:
					_flee_attack_cooldown = maxf(_flee_attack_cooldown, 2.0)
				_enter(Mode.FLEE)
		elif mode == Mode.DORMANT:
			if is_instance_valid(_player) and global_position.distance_to(_player.global_position) <= eff_sight:
				_enter(Mode.FLEE if _should_flee() else Mode.CHASE)
			else:
				_enter(Mode.WANDER)
		if String(context.get("source", "")) != "燃烧":
			var attacker_pos := ref_pos if ref_pos.is_finite() else (_player.global_position if is_instance_valid(_player) else Vector3.INF)
			var attacker_dist := global_position.distance_to(attacker_pos) if attacker_pos.is_finite() else INF
			if attacker_dist > eff_sight or (effects.get_strength("blind") > 0.01 and mode in [Mode.DORMANT, Mode.WANDER]):
				_blind_panic_timer = 5.0
				_blind_panic_retarget = _rng.randf_range(0.95, 1.25)
				_blind_panic_hint = _flat(attacker_pos - global_position).normalized() if attacker_pos.is_finite() else Vector3.ZERO
				_blind_panic_dir = _pick_blind_panic_dir(_blind_panic_hint)
				if mode == Mode.DORMANT:
					_enter(Mode.WANDER)
	result["damaged"] = true
	result["tool_wear"] = 2.0
	return result

func _drop_rewards() -> void:
	get_tree().call_group("world_loot_spawners", "spawn_burst_loot", "mat_beetle_shell", 1, global_position)
	_drop_variant_rewards()

func _drop_variant_rewards() -> void:
	_drop_back_bottle()
	get_tree().call_group("world_controller", "notify_giant_beetle_killed")

func tick_status_effects(dt: float) -> void:
	if _flame_interval <= 0.0 and effects.is_inactive():
		return
	_flame_interval = maxf(0.0, _flame_interval - dt)
	var burning := effects.get_strength(StatusEffects.BURNING)
	if _flame_interval <= 0.0 and burning > 0.0 and hp > 0.0 and is_inside_tree():
		get_tree().call_group("world_particles", "actor_flames", global_position + Vector3.UP * 0.65, 0.55, burning)
		_flame_interval = 0.075
	var network := _enemy_network()
	if network == null or not network.is_replica():
		if hp > 0.0 and mode != Mode.STONE:
			var healed := effects.advance_recovery(dt) * _max_hp
			if healed > 0.0 and hp < _max_hp:
				hp = minf(_max_hp, hp + healed)
				_update_hp_bar_visual()
		InteractionResolver.apply_damage_points(self, effects.tick(dt), {"source": "燃烧", "direct": false})

func get_hover_info(detailed: bool) -> Dictionary:
	var body := "草地甲虫"
	if detailed:
		body = "披覆厚重甲壳的林地掠食者，察觉猎物后会蓄力猛冲，重创时倾向转身遁逃。\n甲壳 %.0f / %.0f" % [hp, _max_hp]
		var status := effects.describe()
		if not status.is_empty():
			body += "\n" + status
	var title := "巨型甲虫"
	if bottle_attached:
		var bottle := make_back_bottle_instance()
		var bottle_def := bottle.get_def() if bottle != null else null
		var bottle_name := bottle_def.display_name if bottle_def != null else "药瓶"
		var liquid := bottle.get_liquid_name("zh_CN") if bottle != null else ""
		title = "背瓶甲虫"
		if detailed:
			body += "\n背上绑着一只%s，装着%s。重创后它会甩落药瓶逃跑，可以先捡瓶子，也可以继续追击取甲壳。" % [bottle_name, liquid if not liquid.is_empty() else "不明药液"]
		else:
			body = "草地甲虫 · 背着%s" % bottle_name
	return {"title": title, "body": body, "accent": Color("#8ab86a")}

func advance_collapse(dt: float, exposed: bool) -> void:
	var network := _enemy_network()
	if (network != null and network.is_replica()) or not exposed or mode == Mode.STONE or hp <= 0.0:
		return
	decay = minf(1.0, decay + dt / 7.0)
	for material in _shell_materials:
		material.set_shader_parameter("collapse_decay", decay)
	if decay >= 0.9999:
		_enter(Mode.STONE)
		velocity = Vector3.ZERO
		collision_layer = 2
		_selectable(false)
		remove_from_group("enemies")
		remove_from_group("collapse_enemies")
		set_physics_process(false)

func _enemy_network() -> Node:
	return get_tree().get_first_node_in_group("shared_enemy_network") if is_inside_tree() else null

func enemy_network_id() -> String:
	if _network_spawn.is_empty() and is_inside_tree():
		_network_spawn = str(Vector3i((global_position * 100.0).round()))
	return _network_spawn

func play_strike_visual() -> void:
	if _body_root != null:
		_body_root.rotation.x = -0.18
		_body_root.position.y = BODY_BASE_Y
	if _mandible_l != null and _mandible_r != null:
		_mandible_l.rotation.y = -0.22
		_mandible_r.rotation.y = 0.22

func play_death_fx() -> void:
	if not is_inside_tree():
		return
	get_tree().call_group("world_particles", "harvest_chips", global_position, Color("#2f472a"), 5)
	get_tree().call_group("world_particles", "harvest_chips", global_position + Vector3.UP * 0.15, Color("#d4b468"), 3)
	get_tree().call_group("world_particles", "dust", global_position + Vector3.UP * 0.15, 1.1)
	_shake(0.32)

func enemy_network_state() -> Array:
	var body_pitch := _body_root.rotation.x if _body_root != null else 0.0
	return [global_position, rotation.y, mode, hp, decay, body_pitch, effects.snapshot_strengths(), bottle_attached]

func apply_enemy_network_state(state: Array) -> void:
	if not _replica_position.is_finite() or global_position.distance_squared_to(state[0]) > 8.0 * 8.0:
		global_position = state[0]
		rotation.y = state[1]
	_replica_position = state[0]
	_replica_rotation = state[1]
	if state.size() > 7 and not bool(state[7]) and bottle_attached:
		mark_back_bottle_dropped()
	if mode != state[2]:
		_player = null
		_enter(state[2])
		if mode == Mode.STONE:
			collision_layer = 2
			_selectable(false)
	var prev_hp := hp
	hp = state[3]
	if hp < prev_hp - 0.5:
		_trigger_hit_flash()
	_update_hp_bar_visual()
	if decay != state[4]:
		decay = state[4]
		for material in _shell_materials:
			material.set_shader_parameter("collapse_decay", decay)
	if _body_root != null:
		_body_root.rotation.x = state[5]
	effects.load_strengths(state[6])
