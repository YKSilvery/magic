extends RefCounted

const Portal := preload("res://scenes/world/portal_ruin.tscn")
const Chest := preload("res://scenes/world/treasure_chest.tscn")
const Altar := preload("res://scripts/world/cognition_altar.gd")
const Patroller := preload("res://scripts/world/ancient_patroller.gd")
const RhinoScript := preload("res://scripts/world/rhino_beetle.gd")
const FireFlowerScript := preload("res://scripts/world/giant_flame_flower.gd")
const TigerBeetleScript := preload("res://scripts/world/tiger_beetle.gd")
const GiantBeetleScript := preload("res://scripts/world/giant_beetle.gd")
const CrystalFloatstoneScript := preload("res://scripts/world/crystal_floatstone.gd")
const BubbleFlowerScript := preload("res://scripts/world/bubble_flower.gd")
const GiantSporeFlowerScript := preload("res://scripts/world/giant_spore_flower.gd")
const GuideBugScript := preload("res://scripts/world/guide_bug.gd")
const GiantFrogScript := preload("res://scripts/world/giant_frog.gd")
const FrostBatScript := preload("res://scripts/world/frost_bat.gd")
const NightBatScript := preload("res://scripts/world/night_bat.gd")
const AncientLaserPillarScript := preload("res://scripts/world/ancient_laser_pillar.gd")
const WAYSTONE_LANTERN_SCRIPT_PATH := "res://scripts/world/waystone_lantern.gd"
const DryThornCageScript := preload("res://scripts/world/dry_thorn_cage.gd")
const EnergyTrenchScript := preload("res://scripts/world/energy_trench.gd")

const RuinMechanism := preload("res://scripts/world/ruin_mechanism.gd")
const Hazard := preload("res://scenes/world/hazard_zone.tscn")

const MAX_TARGETS := 64
const TARGETS := ["dummy", "beetle", "tiger_beetle", "rhino_beetle", "fire_flower", "spore_flower",
	"giant_frog", "frost_bat", "night_bat", "patroller", "laser_pillar", "floatstone", "bubble_flower", "guide_bug"]
const TARGET_ALIASES := {"giant_flame_flower": "fire_flower", "giant_spore_flower": "spore_flower",
	"frog": "giant_frog", "bat": "frost_bat", "shadow_bat": "night_bat", "pillar": "laser_pillar"}

const SPAWN_TYPES := {
	"tent": "旧帐篷", "old_tent": "旧帐篷",
	"portal": "传送门遗迹", "chest": "宝箱", "thorn_chest": "干枯荆棘宝箱", "waystone": "指路石灯", "lantern": "指路石灯", "altar": "认知祭坛",
	"patroller": "古代巡逻者", "beetle": "巨型甲虫", "tiger_beetle": "巨型虎甲虫", "floatstone": "晶能浮石", "bubble_flower": "水泡花",
	"fire_flower": "巨型火焰花", "giant_flame_flower": "巨型火焰花", "rhino_beetle": "重型独角仙",
	"spore_flower": "巨型孢子花", "giant_spore_flower": "巨型孢子花",
	"guide_bug": "寻宝小虫（小群）", "giant_frog": "大青蛙", "frog": "大青蛙",
	"frost_bat": "寒霜蝙蝠", "bat": "寒霜蝙蝠", "night_bat": "暗夜蝙蝠", "shadow_bat": "暗夜蝙蝠", "laser_pillar": "古代机关石柱", "pillar": "古代机关石柱",
	"guarded_chest": "石柱守护的金宝箱（荆棘+导能沟槽）", "pillar_chest": "石柱守护的金宝箱（荆棘+导能沟槽）",
	"dummy": "打击木偶", "warp_core": "跃迁核心终端（连接飞船核心）", "plate": "压力板", "gate": "闸门", "spikes": "穿刺机关", "spring": "古代弹板",
	"fallen_tree": "摇摇欲坠的树（受击后倒下）", "unstable_tree": "摇摇欲坠的树（受击后倒下）",
	"tree": "树木", "rock": "岩石",
	"moss_rock": "苔岩", "hazard": "危险区",
	"sapling": "树苗", "thorn_sapling": "魔法荆棘幼苗",
	"simple_workbench": "简易工作台", "advanced_platform": "高级合成平台", "alchemy_workbench": "炼药台",
}
const SPAWN_RESOURCES := [
	ResourceNode.GRAVITY_STONE, ResourceNode.PURIFICATION_LEAF,
	ResourceNode.ADHESIVE_FRUIT, ResourceNode.EXTENSION_LEAF, ResourceNode.FLAME_PETAL, ResourceNode.NIGHT_FROST_FRUIT,
	"mat_bubble_fruit", "mat_crystal", "mat_fiber", "mat_gel", "mat_metal",
	"mat_moss", "mat_parts", "mat_pebble", "mat_resin", "mat_wood",
]

const RESOURCE_ALIASES := {
	"gravity_ore": ResourceNode.GRAVITY_STONE, "purification_herb": ResourceNode.PURIFICATION_LEAF,
	"metal": "mat_metal", "crystal": "mat_crystal", "fiber": "mat_fiber", "thorns": "mat_fiber",
	"flame_flower": ResourceNode.FLAME_PETAL, "night_frost": ResourceNode.NIGHT_FROST_FRUIT, "frost_fruit": ResourceNode.NIGHT_FROST_FRUIT,
}

static func is_target(kind: String) -> bool:
	return kind in TARGETS or TARGET_ALIASES.has(kind)

# Rows face the camera in the lab. An explicit X/Z always places the first target
# exactly there, then distributes the rest in rings around that anchor.
static func spawn_targets(game: GameRoot, kind: String, count: int, point := Vector2.INF) -> int:
	if not is_target(kind) or count < 1 or count > MAX_TARGETS:
		return 0
	var session := game.get_node("CoopSession")
	if session.active() and not session.multiplayer.is_server():
		return 0
	var lab := game.developer_lab
	var nearby := point == Vector2.INF
	var player := game.player.global_position
	var forward := Vector2(0, -1).rotated(-game.camera_rig.yaw_angle) if lab != null else Vector2.DOWN
	var spacing := 4.5 if kind == "guide_bug" else 2.25
	var occupied := PackedVector2Array()
	if nearby:
		point = Vector2(player.x, player.z) + forward * (5.0 if lab != null else 4.0)
		for enemy: Node3D in game.get_tree().get_nodes_in_group("enemies"):
			var pos := enemy.global_position
			occupied.append(Vector2(pos.x, pos.z))
	var created := 0
	var ring := 0
	var slot := 0
	for i in MAX_TARGETS * 4:
		var at := point
		if nearby:
			var col: int = [0, -1, 1, -2, 2, -3, 3][i % 7]
			at += (forward * (i / 7) + forward.orthogonal() * col) * spacing
			var blocked := false
			for other in occupied:
				if at.distance_squared_to(other) < 1.9 * 1.9:
					blocked = true
					break
			if blocked:
				continue
		elif i > 0:
			if slot == ring * 6:
				ring += 1
				slot = 0
			at += Vector2.from_angle(TAU * slot / (ring * 6)) * ring * spacing
			slot += 1
		var inside: bool = lab.arena.contains_point(at) if lab != null else game.world_controller.contains_point(at)
		if not inside:
			if i == 0 and not nearby:
				return 0
			continue
		var position := Vector3(at.x, 0.0, at.y)
		position.y = game.world_controller.get_ground_height_at(position)
		var ok: bool = session.get_node("Fixtures").spawn_debug(kind, position) if session.active() else create(game, kind, position)
		if not ok:
			break
		created += 1
		if created == count:
			break
	return created

static func create(game: GameRoot, kind: String, position: Vector3) -> bool:
	kind = TARGET_ALIASES.get(kind, kind)
	var item_id: String = RESOURCE_ALIASES.get(kind, kind)
	var world := game.world_controller
	var parent := world.get_world_items_parent()
	if parent == null:
		return false
	var local := parent.to_local(position)
	var entity: Node3D
	if item_id in SPAWN_RESOURCES:
		var deposit := ResourceNode.new()
		deposit.item_id = item_id
		entity = deposit
	else:
		match kind:
			"tent", "old_tent":
				entity = preload("res://scenes/world/old_tent.tscn").instantiate() as Node3D
				entity.rotation.y = PI # Default spawn is south of the player.
			"warp_core":
				if game.persistent_base == null or game.persistent_base.warp_core == null:
					return false
				entity = game.persistent_base.warp_core.duplicate() as StaticBody3D
				entity.add_to_group("interactables")
				local.y += game.persistent_base.warp_core.position.y
			"portal":
				entity = Portal.instantiate() as Node3D
			"chest":
				entity = Chest.instantiate() as Node3D
			"thorn_chest":
				var chest := Chest.instantiate() as Node3D
				chest.position = local
				parent.add_child(chest, true)
				DryThornCageScript.wrap_chest(chest)
				return true
			"waystone", "lantern":
				if not ResourceLoader.exists(WAYSTONE_LANTERN_SCRIPT_PATH):
					push_warning("WaystoneLantern script not found at %s" % WAYSTONE_LANTERN_SCRIPT_PATH)
					return false
				var lantern_script := load(WAYSTONE_LANTERN_SCRIPT_PATH) as Script
				if lantern_script == null or not lantern_script.can_instantiate():
					return false
				var lantern := lantern_script.new() as Node3D
				lantern.position = local
				parent.add_child(lantern, true)
				var targets: Array[Vector3] = [position + Vector3(0.0, 0.0, -24.0)]
				lantern.call("setup_lantern", targets, "normal")
				return true
			"bubble_flower":
				var flower := BubbleFlowerScript.new()
				flower.name = "DebugBubbleFlower"
				flower.position = local
				parent.add_child(flower, true)
				flower.setup(local)
				return true
			"spore_flower":
				var flower := GiantSporeFlowerScript.new()
				flower.name = "DebugGiantSporeFlower"
				flower.position = local
				parent.add_child(flower, true)
				flower.setup(local)
				return true
			"guide_bug":
				var flock: Array = GuideBugScript.spawn_flock(parent, local, 4)
				return not flock.is_empty()
			"giant_frog":
				var frog := GiantFrogScript.new()
				frog.name = "DebugGiantFrog"
				frog.position = local
				parent.add_child(frog, true)
				frog.setup(local, local)
				return true
			"frost_bat", "night_bat":
				var bat: FrostBat = NightBatScript.new() if kind == "night_bat" else FrostBatScript.new()
				bat.name = "DebugNightBat" if kind == "night_bat" else "DebugFrostBat"
				bat.ignore_daylight_despawn = game.developer_lab != null
				bat.position = local
				parent.add_child(bat, true)
				bat.setup()
				return true
			"laser_pillar":
				var pillar := AncientLaserPillarScript.new()
				pillar.name = "DebugAncientLaserPillar"
				pillar.position = local
				parent.add_child(pillar, true)
				pillar.setup()
				if game.developer_lab != null:
					pillar.awaken_by_mechanism()
				return true
			"guarded_chest", "pillar_chest":
				_spawn_guarded_chest(world, parent, local)
				return true
			"altar":
				entity = Altar.new()
			"hazard":
				entity = Hazard.instantiate() as Node3D
			"dummy":
				if game.developer_lab != null:
					game.developer_lab.arena.add_dummy(game, position)
					return true
				entity = preload("res://scenes/world/training_dummy.tscn").instantiate()
			"patroller":
				# The patroller uses its parent's local origin as its patrol area.
				var patrol_area := Node3D.new()
				patrol_area.name = "DebugPatrolArea"
				patrol_area.position = local
				parent.add_child(patrol_area, true)
				var patroller := Patroller.new()
				patrol_area.add_child(patroller)
				patroller.setup()
				return true
			"fire_flower", "rhino_beetle":
				var elite: Node3D = RhinoScript.new() if kind == "rhino_beetle" else FireFlowerScript.new()
				elite.name = "DebugRhinoBeetle" if kind == "rhino_beetle" else "DebugFireFlower"
				elite.position = local
				parent.add_child(elite, true)
				elite.setup()
				return true
			"tiger_beetle":
				var tiger := TigerBeetleScript.new()
				tiger.name = "DebugTigerBeetle"
				tiger.position = local
				parent.add_child(tiger, true)
				tiger.setup()
				return true
			"beetle":
				var beetle := GiantBeetleScript.new()
				beetle.name = "DebugGiantBeetle"
				beetle.position = local
				parent.add_child(beetle, true)
				beetle.setup()
				return true
			"floatstone":
				var floatstone := CrystalFloatstoneScript.new()
				floatstone.name = "DebugCrystalFloatstone"
				floatstone.position = local
				parent.add_child(floatstone, true)
				floatstone.setup(local)
				return true
			"plate", "gate", "spikes", "spring":
				var mechanism := RuinMechanism.new()
				mechanism.position = local
				parent.add_child(mechanism, true)
				mechanism.setup(kind)
				_link_debug_mechanism(mechanism)
				mechanism.notify_navigation_changed()
				return true
			"sapling", "thorn_sapling":
				var seed_id := "thorn_seed" if kind == "thorn_sapling" else "perfect_seed"
				return world.spawn_placed_fixture(ItemDatabase.get_item(seed_id).placed_scene, position) != null
			"tree", "rock", "moss_rock", "fallen_tree", "unstable_tree":
				return world.spawn_debug_harvestable(kind, position)
			"simple_workbench", "advanced_platform", "alchemy_workbench", "distiller":
				return game.interaction_controller.spawn_physical_item(ItemInstance.new(item_id), position) != null
	if entity == null:
		return false
	entity.position = local
	parent.add_child(entity, true)
	if entity.has_method("notify_navigation_changed"):
		entity.notify_navigation_changed()
	return true

# Golden thorn-caged chest at `local`, its pillar 5 m further along +Z and a straight trench
# between them. The console spawns 4 m in front (+Z) of the player, so the player starts on the
# retreat side: pillar -> chest -> player lines up for the "let the beam burn the thorns" solution.
static func _spawn_guarded_chest(world: Node, parent: Node3D, local: Vector3) -> void:
	var ground := func(p: Vector2) -> float:
		var gp := parent.to_global(Vector3(p.x, 0.0, p.y))
		var h: float = world.get_ground_height_at(gp) if world != null and world.has_method("get_ground_height_at") else gp.y
		return parent.to_local(Vector3(gp.x, h, gp.z)).y
	var chest_p := Vector2(local.x, local.z)
	var pillar_p := chest_p + Vector2(0.0, 5.0)
	var pillar := AncientLaserPillarScript.new()
	pillar.name = "DebugGuardPillar"
	pillar.position = Vector3(pillar_p.x, float(ground.call(pillar_p)), pillar_p.y)
	parent.add_child(pillar, true)
	pillar.setup()
	var chest := Chest.instantiate() as Node3D
	chest.name = "DebugGuardedChest"
	chest.set_meta("pillar_guarded", true)
	chest.set_meta("guard_tier", "golden")
	if chest.has_method("set_chest_tier"):
		chest.call("set_chest_tier", "golden")
	chest.rotation.y = PI # front (+Z) faces away from the pillar
	chest.position = Vector3(chest_p.x, float(ground.call(chest_p)), chest_p.y)
	parent.add_child(chest, true)
	var cage := DryThornCageScript.wrap_chest(chest)
	if cage != null:
		cage.configure_guarded()
	var trench := EnergyTrenchScript.new()
	trench.name = "DebugEnergyTrench"
	parent.add_child(trench, true)
	var surface := func(p: Vector2) -> float: return float(ground.call(p)) + 0.0
	trench.setup(EnergyTrenchScript.build_runs(PackedVector2Array([chest_p + Vector2(0.0, 0.55), pillar_p - Vector2(0.0, 0.62)]), surface))
	pillar.link_guarded_chest(chest, trench)


static func _link_debug_mechanism(mechanism: Node3D) -> void:
	mechanism.add_to_group("debug_ruin_mechanisms")
	for other in mechanism.get_tree().get_nodes_in_group("debug_ruin_mechanisms"):
		if other == mechanism or other.get_parent() != mechanism.get_parent():
			continue
		if other.global_position.distance_squared_to(mechanism.global_position) > 64.0:
			continue
		if mechanism.kind == "plate" and other.kind in ["gate", "spikes", "spring"]:
			mechanism.link(other)
		elif other.kind == "plate" and mechanism.kind in ["gate", "spikes", "spring"]:
			other.link(mechanism)
