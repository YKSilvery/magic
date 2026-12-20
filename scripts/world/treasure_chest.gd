extends "res://scripts/world/world_fixture.gd"

signal opened

const ChestLiquid := preload("res://scripts/data/chest_liquid.gd")
const LootFloat := preload("res://scripts/world/chest_loot_float.gd")
const WandModuleCatalog := preload("res://scripts/systems/wand_module_catalog.gd")
const GUARANTEED_REWARDS := ["mat_parts", "mat_metal"]
const SCROLL := "recipe_scroll"
const ANCIENT_WAND := "ancient_wand"
const LOOT_BOTTLE := "glass_vial"
const UPGRADED_LOOT_BOTTLE := "resin_flask"
const L2_UPGRADED_BOTTLE_CHANCE := 0.25
const PREWARM_WAND_MODULE := "mod_delay_025"
const BONUS_MATERIALS := ["mat_fiber", "mat_crystal", "mat_resin", "mat_gel", "mat_moss", "perfect_seed"]
const CRACKED_LOOT_BOTTLE := "cracked_glass_vial"
const CRACKED_BOTTLE_CHANCE := 0.5
const CRACKING_LIFETIME := 300.0

# Normal (wild) chest table. Every chest gives a filled bottle plus materials and
# at least MIN_NORMAL_REWARDS items; wand modules are a chance so golden chests
# stand out:
#   base material 100% (parts 20% / metal 35% / bonus material 45%)
#   extra bonus material 40%, bottle 100% (40-100% full; cracked vial 50% of glass vials)
#   ancient wand 10%, one wand module 30%, never a second module.
const NORMAL_MODULE_CHANCE := 0.30
const NORMAL_BOTTLE_MIN_FILL := 0.40
const MIN_NORMAL_REWARDS := 3
const CHEST_RECORD_CHANCE := 0.06
const BACKPACK_RECORD_CHANCE := 0.25
# Golden chest table: one guaranteed uncommon-or-rare module (rare 35% at layer 1,
# 40% from layer 2), 20% for a second distinct uncommon-or-rare module, parts 1-2,
# metal 1-2, one bonus material x1-2, ancient wand 15%.
const GOLDEN_RARE_WEIGHT_L1 := 0.35
const GOLDEN_RARE_WEIGHT := 0.40
const GOLDEN_SECOND_MODULE_CHANCE := 0.20
const GOLDEN_ANCIENT_WAND_CHANCE := 0.15

const TIER_NORMAL := "normal"
const TIER_GOLDEN := "golden"

const OPEN_ANGLE := -108.0
const SETTLE_TIME := 1.24
# Dissolve starts once the lid spring has mostly settled.
const DISSOLVE_DELAY := 0.72
const Dissolve := preload("res://scripts/visual/loot_dissolve.gd")
const DISSOLVE_TIME := Dissolve.DURATION
const PICK_LAYER := 1 << 4

const GOLD := Color("#f2bf3a")
const GOLD_BRIGHT := Color("#ffe07a")
const GOLD_DEEP := Color("#a8701c")
const GOLDEN_SURFACE_PALETTE := {
	"Oiled oak": {"tint": Color("#a3473a"), "metallic": 0.0, "roughness": 1.0},
	"Smoked wood interior": {"tint": Color("#3e1d1a"), "metallic": 0.0, "roughness": 1.0},
	"Lining highlights": {"tint": Color("#d9a43c"), "metallic": 0.3, "roughness": 0.6},
	"Pale forged iron": {"tint": GOLD, "metallic": 0.55, "roughness": 0.35},
	"Peened edges": {"tint": GOLD_BRIGHT, "metallic": 0.55, "roughness": 0.3},
	"Forged shadows": {"tint": GOLD_DEEP, "metallic": 0.5, "roughness": 0.4},
	"Brass bevel": {"tint": GOLD, "metallic": 0.6, "roughness": 0.3},
	"Cast brass": {"tint": GOLD_BRIGHT, "metallic": 0.6, "roughness": 0.3},
	"Keyway and joints": {"tint": Color("#2c1610"), "metallic": 0.0, "roughness": 1.0},
}

var is_open := false
@export var is_starter_chest := false
@export var world_theme := "fungal_forest"
@export var chest_tier := TIER_NORMAL
var ground_tint := Color("#7aa86e")
var _elapsed := 0.0
var _dissolve_elapsed := 0.0
var _dissolve: Dissolve
# Surface overrides must outlive both child meshes during deferred teardown.
var _surface_materials: Array = []
var _gold_trim: Array[Node3D] = []
var _gold_sparkles: CPUParticles3D

const ARCHIPELAGO_SURFACE_PALETTE := {
	"Oiled oak": {"tint": Color("#8aa2b8"), "desaturate": 0.88},
	"Smoked wood interior": {"tint": Color("#344052"), "desaturate": 0.0},
	"Lining highlights": {"tint": Color("#54687e"), "desaturate": 0.0},
	"Pale forged iron": {"tint": Color("#8fa6bc"), "desaturate": 0.0},
	"Peened edges": {"tint": Color("#bdd4e2"), "desaturate": 0.0},
	"Forged shadows": {"tint": Color("#2a3b4c"), "desaturate": 0.0},
	"Brass bevel": {"tint": Color("#6aa8b2"), "desaturate": 0.0},
	"Cast brass": {"tint": Color("#d4ca92"), "desaturate": 0.0},
	"Keyway and joints": {"tint": Color("#1e2938"), "desaturate": 0.0},
}

@onready var _lid: Node3D = $Model/Lid
@onready var _lid_shape: CollisionShape3D = $LidCollision

func _ready() -> void:
	set_physics_process(false)
	set_process(false)
	_bind_chest_materials()
	_rebuild_gold_trim()
	# A thorn cage restores the chest's old collision layer when it is cleared.
	child_exiting_tree.connect(_on_child_exiting_tree)
	if is_open:
		_apply_dissolved_state()

func set_world_theme(theme: String) -> void:
	world_theme = theme if not theme.is_empty() else "fungal_forest"
	if is_node_ready():
		_bind_chest_materials()

func set_chest_tier(tier: String) -> void:
	chest_tier = TIER_GOLDEN if tier == TIER_GOLDEN else TIER_NORMAL
	if is_node_ready():
		_bind_chest_materials()
		_rebuild_gold_trim()

func is_golden() -> bool:
	return chest_tier == TIER_GOLDEN and not is_starter_chest

func _bind_chest_materials() -> void:
	var is_archipelago := world_theme == "archipelago"
	var golden := is_golden()
	var surfaces := {}
	for part: MeshInstance3D in [$Model/Case, _lid]:
		for index in part.mesh.get_surface_count():
			var original := part.mesh.surface_get_material(index) as BaseMaterial3D
			if not surfaces.has(original):
				var material := ShaderMaterial.new()
				material.shader = preload("res://shaders/chest_surface.gdshader")
				var tint := original.albedo_color
				var desat := 0.0
				var metallic := original.metallic
				var roughness := original.roughness
				var gold_spec: Variant = GOLDEN_SURFACE_PALETTE.get(original.resource_name, null) if golden else null
				if gold_spec is Dictionary:
					tint = gold_spec["tint"]
					metallic = float(gold_spec["metallic"])
					roughness = float(gold_spec["roughness"])
					if metallic > 0.2:
						material.set_shader_parameter("emission_tint", tint)
						material.set_shader_parameter("emission_energy", 0.16)
				elif is_archipelago:
					var spec: Variant = ARCHIPELAGO_SURFACE_PALETTE.get(original.resource_name, null)
					if spec is Dictionary:
						tint = spec["tint"]
						desat = float(spec["desaturate"])
					else:
						tint = original.albedo_color.lerp(Color("#8aa2b8"), 0.45)
				material.set_shader_parameter("albedo_tint", tint)
				material.set_shader_parameter("albedo_map", original.albedo_texture)
				material.set_shader_parameter("ground_tint", ground_tint)
				material.set_shader_parameter("metallic", metallic)
				material.set_shader_parameter("roughness", roughness)
				material.set_shader_parameter("specular", original.metallic_specular)
				material.set_shader_parameter("desaturate", desat)
				if golden:
					material.set_shader_parameter("lit_base_tint", Color(0.58, 0.50, 0.44, 1.0))
					material.set_shader_parameter("lit_highlight_tint", Color(1.0, 0.97, 0.84, 1.0))
				elif is_archipelago:
					material.set_shader_parameter("lit_base_tint", Color(0.56, 0.64, 0.72, 1.0))
					material.set_shader_parameter("lit_highlight_tint", Color(0.94, 0.99, 1.0, 1.0))
				else:
					material.set_shader_parameter("lit_base_tint", Color(0.48, 0.54, 0.58, 1.0))
					material.set_shader_parameter("lit_highlight_tint", Color(1.0, 0.99, 0.91, 1.0))
				surfaces[original] = material
			part.set_surface_override_material(index, surfaces[original])
	_surface_materials = surfaces.values()

static func prewarm_loot_visuals(parent: Node3D) -> void:
	# Draw the actual reward surfaces, both outline passes and the instanced
	# sparkle mesh behind the loading screen, without spawning gameplay items.
	var preview := RigidBody3D.new()
	preview.freeze = true
	preview.collision_layer = 0
	preview.collision_mask = 0
	parent.add_child(preview)
	var prewarm_ids: Array = GUARANTEED_REWARDS + BONUS_MATERIALS + [SCROLL, ANCIENT_WAND, LOOT_BOTTLE, UPGRADED_LOOT_BOTTLE, PREWARM_WAND_MODULE, "old_electronic_record", "old_backpack"]
	if ItemDatabase.get_item(CRACKED_LOOT_BOTTLE) != null:
		prewarm_ids.append(CRACKED_LOOT_BOTTLE)
	for item_id: String in prewarm_ids:
		var model := ItemMeshBuilder.build_item_visual(item_id)
		model.position.x = preview.get_child_count() * 0.45
		preview.add_child(model)
	preview.add_child(LootFloat.new())

func open_chest(award_loot := true, owner_peer := 0) -> bool:
	if is_open or is_collapsed_disabled:
		return false
	is_open = true
	_elapsed = 0.0
	set_physics_process(true)
	# The lid pops, loot flies and the chest stops being solid in the same frame.
	_disable_physical_presence()
	_begin_dissolve()
	if award_loot:
		_release_loot(owner_peer)
	opened.emit()
	return true

# Save loads and co-op history replay: jump straight to the dissolved state
# without animation, loot or the opened signal. Returns false if already open.
func restore_opened_state() -> bool:
	var was_open := is_open
	is_open = true
	# An opened chest can't still be caged: world generation re-creates thorn
	# cages on load, so drop any cage around a chest restored as opened.
	for child in get_children():
		if child.has_method("ignite_burn") and child.has_signal("cleared"):
			remove_child(child)
			child.queue_free()
	if has_meta("thorn_cage_locked"):
		remove_meta("thorn_cage_locked")
	if is_node_ready():
		_apply_dissolved_state()
	return not was_open

func _apply_dissolved_state() -> void:
	_elapsed = SETTLE_TIME
	set_physics_process(false)
	set_process(false)
	_disable_physical_presence()
	_lid.rotation_degrees.x = OPEN_ANGLE
	_lid_shape.transform = _lid.transform
	_dissolve = null
	_stop_sparkles()
	$Model.visible = false

# Opened chests no longer take clicks, block bodies, lasers or navigation.
func _disable_physical_presence() -> void:
	collision_layer = 0
	collision_mask = 0
	for shape_name in ["CaseCollision", "LidCollision"]:
		var shape := get_node_or_null(shape_name) as CollisionShape3D
		if shape != null:
			shape.set_deferred("disabled", true)
	if is_in_group("interactables"):
		remove_from_group("interactables")
	notify_navigation_changed()

func _on_child_exiting_tree(_child: Node) -> void:
	if is_open:
		collision_layer = 0

func _release_loot(owner_peer: int) -> void:
	var spawner = get_tree().get_first_node_in_group("world_loot_spawners")
	if spawner == null or spawner.world_controller == null:
		return
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var layer := RecipeUnlockManager.current_layer
	var rewards: Array[ItemInstance]
	if is_starter_chest:
		rewards = roll_starter_rewards(layer, rng)
	elif is_golden():
		rewards = roll_golden_rewards(layer, rng)
	else:
		rewards = roll_rewards(layer, rng)
	_scatter_loot(spawner, global_position, rewards, owner_peer, rng, CHEST_RECORD_CHANCE)

static func roll_backpack_rewards(layer: int, rng: RandomNumberGenerator) -> Array[ItemInstance]:
	var rewards: Array[ItemInstance] = []
	var roll := rng.randf()
	if roll < 0.05:
		rewards.append(ItemInstance.new(ANCIENT_WAND))
	elif roll < 0.30:
		var module := roll_wand_module(layer, rng)
		if module != null:
			rewards.append(module)
	elif roll < 0.55:
		rewards.append(roll_normal_bottle(layer, rng))
	if rewards.is_empty():
		rewards.append(ItemInstance.new(BONUS_MATERIALS[rng.randi_range(0, BONUS_MATERIALS.size() - 1)]))
	return rewards

static func open_backpack(body: PhysicalItem, owner_peer := 0) -> bool:
	if body.item_id != "old_backpack" or body.is_claimed or body.is_queued_for_deletion():
		return false
	var spawner = body.get_tree().get_first_node_in_group("world_loot_spawners")
	if spawner == null or spawner.world_controller == null or not body.multiplayer.is_server():
		return false
	body.is_claimed = true
	body.collision_layer = 0
	body.collision_mask = 0
	var rng := RandomNumberGenerator.new()
	var rewards := roll_backpack_rewards(RecipeUnlockManager.current_layer, rng)
	_scatter_loot(spawner, body.global_position, rewards, owner_peer, rng, BACKPACK_RECORD_CHANCE)
	body.dissolve_backpack()
	body.queue_free()
	return true

static func _scatter_loot(spawner, origin: Vector3, rewards: Array[ItemInstance], owner_peer: int,
		rng: RandomNumberGenerator, record_chance: float) -> void:
	if spawner.world_controller is WorldController and rng.randf() < record_chance:
		var record: ItemInstance = spawner.world_controller.draw_tent_record(rng)
		if record != null:
			rewards.append(record)
	var start_angle := randf() * TAU
	for i in rewards.size():
		var angle := start_angle + TAU * i / rewards.size()
		var dir := Vector3(cos(angle), 0, sin(angle))
		# Drops live under the world item parent, never under the chest.
		var drop: PhysicalItem = spawner.spawn_physical_item(rewards[i], origin + Vector3.UP * 0.42, dir)
		if drop != null:
			drop.loot_owner_peer = owner_peer
			drop.linear_velocity = dir * 1.6 + Vector3.UP * 3.4
			drop.add_child(LootFloat.new())

static func get_loot_module_ids_for_rarity(rarity: String, layer: int = 1) -> Array[String]:
	return WandModuleCatalog.get_loot_pool_ids(rarity, layer)

static func roll_wand_module(layer: int, rng: RandomNumberGenerator, exclude_ids: Array[String] = [], from_chest := true) -> ItemInstance:
	var effective_layer := maxi(1, layer)
	var common_w := 0.60 if effective_layer <= 1 else 0.50
	var uncommon_w := 0.30 if effective_layer <= 1 else 0.35
	var r := rng.randf()
	var rarity: String
	if r < common_w:
		rarity = WandModuleCatalog.RARITY_COMMON
	elif r < common_w + uncommon_w:
		rarity = WandModuleCatalog.RARITY_UNCOMMON
	else:
		rarity = WandModuleCatalog.RARITY_RARE
	var pool := WandModuleCatalog.get_loot_pool_ids(rarity, effective_layer, from_chest)
	if pool.is_empty():
		pool = WandModuleCatalog.get_loot_pool_ids(WandModuleCatalog.RARITY_COMMON, effective_layer, from_chest)
	if pool.is_empty():
		return null
	var filtered: Array[String] = []
	if exclude_ids.is_empty():
		filtered = pool
	else:
		for id: String in pool:
			if not exclude_ids.has(id):
				filtered.append(id)
		if filtered.is_empty():
			filtered = pool
	var chosen_id := filtered[rng.randi_range(0, filtered.size() - 1)]
	return ItemInstance.new(chosen_id, 1)

static func roll_enemy_wand_module(layer: int, rng: RandomNumberGenerator) -> ItemInstance:
	return roll_wand_module(layer, rng, [], false)

# Only the first departure chest promises an upgrade for the basic bubble-water bolt.
const STARTER_MODULE_WEIGHTS := {
	"mod_conv_wet_frost": 20,
	"mod_flame_core": 18,
	"mod_scatter": 18,
	"mod_aftershock": 16,
	"mod_ambush": 14,
	"mod_concentrate": 8,
	"mod_double_dmg": 6,
}

static func _roll_starter_module(rng: RandomNumberGenerator) -> ItemInstance:
	var index := rng.rand_weighted(PackedFloat32Array(STARTER_MODULE_WEIGHTS.values()))
	return ItemInstance.new(STARTER_MODULE_WEIGHTS.keys()[index], 1)

static func roll_starter_rewards(layer: int, rng: RandomNumberGenerator) -> Array[ItemInstance]:
	var rewards: Array[ItemInstance] = []
	rewards.append(ItemInstance.new("mat_metal", rng.randi_range(1, 2)))
	rewards.append(ItemInstance.new("mat_parts", 1))
	var bottle := ItemInstance.new(LOOT_BOTTLE)
	var units := bottle.get_container_capacity() * rng.randf_range(0.55, 0.95)
	ChestLiquid.fill(bottle, units, layer, true, rng)
	rewards.append(bottle)
	var wand_mod := _roll_starter_module(rng) if layer == 1 else roll_wand_module(layer, rng)
	if wand_mod != null:
		rewards.append(wand_mod)
	if rng.randf() < 0.15:
		rewards.append(ItemInstance.new(ANCIENT_WAND))
	return rewards

static func roll_rewards(layer: int, rng: RandomNumberGenerator) -> Array[ItemInstance]:
	var rewards: Array[ItemInstance] = []
	var mat_roll := rng.randf()
	if mat_roll < 0.20:
		rewards.append(ItemInstance.new("mat_parts", rng.randi_range(1, 2)))
	elif mat_roll < 0.55:
		rewards.append(ItemInstance.new("mat_metal", rng.randi_range(1, 2)))
	else:
		rewards.append(ItemInstance.new(BONUS_MATERIALS[rng.randi_range(0, BONUS_MATERIALS.size() - 1)]))
	if rng.randf() < 0.40:
		rewards.append(ItemInstance.new(BONUS_MATERIALS[rng.randi_range(0, BONUS_MATERIALS.size() - 1)]))
	rewards.append(roll_normal_bottle(layer, rng))
	if rng.randf() < 0.10:
		rewards.append(ItemInstance.new(ANCIENT_WAND))
	if rng.randf() < NORMAL_MODULE_CHANCE:
		var wand_mod := roll_wand_module(layer, rng)
		if wand_mod != null:
			rewards.append(wand_mod)
	while rewards.size() < MIN_NORMAL_REWARDS:
		rewards.append(ItemInstance.new(BONUS_MATERIALS[rng.randi_range(0, BONUS_MATERIALS.size() - 1)]))
	return rewards

# Always at least 40% full, so the bottle holds a drinkable or throwable dose.
static func roll_normal_bottle(layer: int, rng: RandomNumberGenerator, allow_cracked := true) -> ItemInstance:
	var bottle_id := UPGRADED_LOOT_BOTTLE if layer >= 2 and rng.randf() < L2_UPGRADED_BOTTLE_CHANCE else LOOT_BOTTLE
	var cracked := false
	if allow_cracked and bottle_id == LOOT_BOTTLE and rng.randf() < CRACKED_BOTTLE_CHANCE:
		# Guarded so loot still works before the cracked vial is registered.
		cracked = ItemDatabase.get_item(CRACKED_LOOT_BOTTLE) != null
	var bottle := ItemInstance.new(CRACKED_LOOT_BOTTLE if cracked else bottle_id)
	var units := bottle.get_container_capacity() * rng.randf_range(NORMAL_BOTTLE_MIN_FILL, 1.0)
	ChestLiquid.fill(bottle, units, layer, false, rng)
	if cracked:
		bottle.states["cracking"] = {"remaining": CRACKING_LIFETIME, "lifetime": CRACKING_LIFETIME}
	return bottle

static func roll_golden_wand_module(layer: int, rng: RandomNumberGenerator, exclude_ids: Array[String] = []) -> ItemInstance:
	var effective_layer := maxi(1, layer)
	var rare_w := GOLDEN_RARE_WEIGHT_L1 if effective_layer <= 1 else GOLDEN_RARE_WEIGHT
	var rarity := WandModuleCatalog.RARITY_RARE if rng.randf() < rare_w else WandModuleCatalog.RARITY_UNCOMMON
	var pool := get_loot_module_ids_for_rarity(rarity, effective_layer)
	if pool.is_empty():
		var other := WandModuleCatalog.RARITY_UNCOMMON if rarity == WandModuleCatalog.RARITY_RARE else WandModuleCatalog.RARITY_RARE
		pool = get_loot_module_ids_for_rarity(other, effective_layer)
	if pool.is_empty():
		return null
	var filtered: Array[String] = []
	for id: String in pool:
		if not exclude_ids.has(id):
			filtered.append(id)
	if filtered.is_empty():
		filtered = pool
	return ItemInstance.new(filtered[rng.randi_range(0, filtered.size() - 1)], 1)

static func roll_golden_rewards(layer: int, rng: RandomNumberGenerator) -> Array[ItemInstance]:
	var rewards: Array[ItemInstance] = []
	var first := roll_golden_wand_module(layer, rng)
	if first != null:
		rewards.append(first)
		if rng.randf() < GOLDEN_SECOND_MODULE_CHANCE:
			var second := roll_golden_wand_module(layer, rng, [first.item_id])
			if second != null:
				rewards.append(second)
	rewards.append(ItemInstance.new("mat_parts", rng.randi_range(1, 2)))
	rewards.append(ItemInstance.new("mat_metal", rng.randi_range(1, 2)))
	rewards.append(ItemInstance.new(BONUS_MATERIALS[rng.randi_range(0, BONUS_MATERIALS.size() - 1)], rng.randi_range(1, 2)))
	if rng.randf() < GOLDEN_ANCIENT_WAND_CHANCE:
		rewards.append(ItemInstance.new(ANCIENT_WAND))
	return rewards

func _physics_process(delta: float) -> void:
	_elapsed += delta
	var angle := OPEN_ANGLE
	if _elapsed < SETTLE_TIME:
		# The hinge snaps past its stop, then settles through progressively smaller rebounds.
		var spring := exp(-5.5 * _elapsed) * (cos(18.0 * _elapsed) + 0.12 * sin(18.0 * _elapsed))
		angle *= 1.0 - spring
	else:
		set_physics_process(false)
	_lid.rotation_degrees.x = angle
	_lid_shape.transform = _lid.transform

# --- Dissolve after opening -------------------------------------------------
# chest_surface.gdshader erodes chest-space 8.5 cm blocks, outer blocks first with
# hashed holes, glowing on the erosion front. Runs in _process so the lid spring
# keeps its own physics timing.

func _dissolve_meshes() -> Array[MeshInstance3D]:
	var meshes: Array[MeshInstance3D] = [$Model/Case as MeshInstance3D, _lid as MeshInstance3D]
	for trim in _gold_trim:
		if is_instance_valid(trim) and trim is MeshInstance3D:
			meshes.append(trim as MeshInstance3D)
	return meshes

func _begin_dissolve() -> void:
	if not is_node_ready():
		return
	_dissolve_elapsed = 0.0
	_stop_sparkles()
	var at := global_position if is_inside_tree() else position
	var yaw := global_rotation.y if is_inside_tree() else rotation.y
	var rim := GOLD_BRIGHT if is_golden() else (Color("#c4f2ee") if world_theme == "archipelago" else Dissolve.WARM_RIM)
	var meshes := _dissolve_meshes()
	_dissolve = Dissolve.new(meshes, at + Vector3.UP * 0.3, GOLD if is_golden() else Color("#8a6040"))
	for mesh in meshes:
		mesh.set_instance_shader_parameter("dissolve_frame", Vector4(at.x, at.y, at.z, yaw))
		mesh.set_instance_shader_parameter("dissolve_rim_color", rim)
	set_process(true)

func get_dissolve_progress() -> float:
	if not is_open:
		return 0.0
	if not $Model.visible:
		return 1.0
	return _dissolve.progress if _dissolve != null else 0.0

func _process(delta: float) -> void:
	_dissolve_elapsed += delta
	_dissolve.advance((_dissolve_elapsed - DISSOLVE_DELAY) / DISSOLVE_TIME)
	if _dissolve.progress >= 1.0:
		_dissolve = null
		$Model.visible = false
		set_process(false)

# --- Golden chest trim ------------------------------------------------------
# Broad gold shapes on the case and lid (they open and dissolve with them) that
# survive the pixelated camera and still show between thorn-cage brambles.

func _rebuild_gold_trim() -> void:
	for trim in _gold_trim:
		if is_instance_valid(trim):
			trim.get_parent().remove_child(trim)
			trim.queue_free()
	_gold_trim.clear()
	if _gold_sparkles != null and is_instance_valid(_gold_sparkles):
		_gold_sparkles.queue_free()
	_gold_sparkles = null
	if not is_golden():
		return
	var gold := _make_gold_material(GOLD, 0.6, 0.3, 0.22)
	var bright := _make_gold_material(GOLD_BRIGHT, 0.6, 0.25, 0.3)
	var gem := _make_gold_material(Color("#e8344e"), 0.2, 0.2, 0.9)
	gem.set_shader_parameter("emission_tint", Color("#ff4a5e"))
	var case_mesh := $Model/Case as Node3D
	# Thick corner posts proud of the case sides.
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_add_gold_box(case_mesh, Vector3(0.18, 0.62, 0.18), Vector3(sx * 0.70, 0.30, sz * 0.44), gold)
	# Base and rim frames, built from bars so the open case still looks hollow.
	for y in [0.06, 0.515]:
		var h := 0.12 if y < 0.3 else 0.09
		for sz in [-1.0, 1.0]:
			_add_gold_box(case_mesh, Vector3(1.54, h, 0.08), Vector3(0.0, y, sz * 0.47), gold)
		for sx in [-1.0, 1.0]:
			_add_gold_box(case_mesh, Vector3(0.08, h, 1.0), Vector3(sx * 0.75, y, 0.0), gold)
	# Lock plate under the lid crest.
	_add_gold_box(case_mesh, Vector3(0.34, 0.28, 0.06), Vector3(0.0, 0.36, 0.48), bright)
	# Lid: three wide straps over the barrel, front and back lips, big crest.
	_add_gold_arc(_lid, 0.0, 0.26, gold)
	_add_gold_arc(_lid, -0.62, 0.17, gold)
	_add_gold_arc(_lid, 0.62, 0.17, gold)
	_add_gold_box(_lid, Vector3(1.52, 0.08, 0.08), Vector3(0.0, 0.035, 0.93), gold)
	_add_gold_box(_lid, Vector3(1.52, 0.08, 0.08), Vector3(0.0, 0.035, -0.02), gold)
	var crest := _add_gold_box(_lid, Vector3(0.27, 0.27, 0.08), Vector3(0.0, 0.12, 0.94), bright)
	crest.rotation = Vector3(deg_to_rad(-22.0), 0.0, PI * 0.25)
	_add_gold_box(crest, Vector3(0.11, 0.11, 0.06), Vector3(0.0, 0.0, 0.05), gem)
	_build_gold_sparkles()

func _make_gold_material(tint: Color, metallic: float, roughness: float, glow: float) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = preload("res://shaders/chest_surface.gdshader")
	material.set_shader_parameter("albedo_tint", tint)
	material.set_shader_parameter("ground_tint", ground_tint)
	material.set_shader_parameter("metallic", metallic)
	material.set_shader_parameter("roughness", roughness)
	material.set_shader_parameter("specular", 0.6)
	material.set_shader_parameter("emission_tint", tint)
	material.set_shader_parameter("emission_energy", glow)
	material.set_shader_parameter("lit_base_tint", Color(0.66, 0.56, 0.44, 1.0))
	material.set_shader_parameter("lit_highlight_tint", Color(1.0, 0.97, 0.84, 1.0))
	return material

func _add_gold_box(parent: Node3D, size: Vector3, at: Vector3, material: Material) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size
	var mesh := MeshInstance3D.new()
	mesh.name = "GoldTrim%d" % _gold_trim.size()
	mesh.mesh = box
	mesh.material_override = material
	mesh.position = at
	parent.add_child(mesh)
	_gold_trim.append(mesh)
	return mesh

# A strap following the lid's elliptical barrel (hinge at origin, front at +Z).
func _add_gold_arc(lid: Node3D, x: float, width: float, material: Material) -> void:
	const SEMI_Z := 0.48
	const SEMI_Y := 0.38
	const CENTER_Z := 0.453
	const THICK := 0.06
	const SEGMENTS := 7
	for i in SEGMENTS:
		var phi := PI * (float(i) + 0.5) / SEGMENTS
		var normal := Vector3(0.0, sin(phi) / SEMI_Y, cos(phi) / SEMI_Z).normalized()
		var at := Vector3(x, (SEMI_Y + THICK * 0.3) * sin(phi), CENTER_Z + (SEMI_Z + THICK * 0.3) * cos(phi))
		var arc_len := Vector2(SEMI_Z * sin(phi), SEMI_Y * cos(phi)).length() * PI / SEGMENTS * 1.18
		var segment := _add_gold_box(lid, Vector3(width, THICK, arc_len), at, material)
		segment.basis = Basis(Vector3.RIGHT, normal, Vector3.RIGHT.cross(normal))

func _build_gold_sparkles() -> void:
	_gold_sparkles = CPUParticles3D.new()
	_gold_sparkles.name = "GoldSparkles"
	_gold_sparkles.amount = 6
	_gold_sparkles.lifetime = 1.3
	_gold_sparkles.mesh = LootFloat._get_sparkle_mesh()
	_gold_sparkles.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_gold_sparkles.emission_box_extents = Vector3(0.78, 0.42, 0.5)
	_gold_sparkles.position = Vector3(0.0, 0.55, 0.0)
	_gold_sparkles.gravity = Vector3.ZERO
	_gold_sparkles.direction = Vector3.UP
	_gold_sparkles.spread = 20.0
	_gold_sparkles.initial_velocity_min = 0.08
	_gold_sparkles.initial_velocity_max = 0.22
	_gold_sparkles.scale_amount_min = 2.2
	_gold_sparkles.scale_amount_max = 3.6
	_gold_sparkles.color = Color(1.0, 0.93, 0.6)
	_gold_sparkles.emitting = not is_open
	add_child(_gold_sparkles)

func _stop_sparkles() -> void:
	if _gold_sparkles != null and is_instance_valid(_gold_sparkles):
		_gold_sparkles.emitting = false

func get_hover_info(detailed: bool = false) -> Dictionary:
	var golden := is_golden()
	var title := "启程补给箱" if is_starter_chest else ("黄金宝箱" if golden else "普通宝箱")
	if is_collapsed_disabled:
		return {
			"title": title,
			"body": "已被空间褪色覆盖，无法开启。",
			"accent": Color(0.58, 0.56, 0.66),
		}
	var body := "已开启" if is_open else "点击靠近并打开"
	if detailed:
		if is_open:
			body += "\n箱子已化作尘埃消散。"
		elif is_starter_chest:
			body += "\n安放在飞船营地近处的补给木箱，箱内封存着混合药液、法杖构件与制作材料。"
		elif golden:
			body += "\n包裹着厚重金饰的宝箱，箱内必定封存着一件罕见或更稀有的法杖构件，究竟是哪一件，打开才知道。"
		else:
			body += "\n包覆铜边的旧木箱，合页略带锈迹，箱内多半封存着药瓶补给与零散材料，偶尔也有法杖构件。"
	var accent: Color
	if golden:
		accent = Color(1.0, 0.80, 0.24)
	elif world_theme == "archipelago":
		accent = Color("#80e2dc") if is_starter_chest else Color("#98d2d8")
	else:
		accent = Color(0.95, 0.78, 0.44) if is_starter_chest else Color(0.90, 0.71, 0.40)
	return {
		"title": title,
		"body": body,
		"accent": accent,
	}
