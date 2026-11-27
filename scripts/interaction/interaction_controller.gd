class_name InteractionController
extends Node

signal status_message(msg: String)
signal harvest_attack_performed(node: ResourceNode, result: Dictionary)
signal prop_attack_performed(prop: HarvestableProp, result: Dictionary)
signal fallen_tree_spawned(log_node: FallenTreeLog)
signal fallen_log_attack_performed(log_node: FallenTreeLog, result: Dictionary)
signal open_alchemy_requested()
signal open_core_requested()
signal open_crafting_requested()
signal interaction_interrupted(reason: String)

const TreasureChest = preload("res://scripts/world/treasure_chest.gd")

const HARVEST_ATTACK_INTERVAL := 0.55
const HARVEST_ATTACK_DAMAGE := 20.0

var player: PlayerController
var slime_stats: SlimeStats
var inventory: Inventory
var persistent_base: PersistentBase
var warp_controller: WarpController
var world_controller: WorldController
var collapse_controller: CollapseController

var active_target: Node3D = null
var active_kind: String = "" # "harvest", "chop_prop", "alchemy", "core"
var _harvest_cooldown: float = 0.0

func setup(
	p_player: PlayerController,
	p_stats: SlimeStats,
	p_inv: Inventory,
	p_base: PersistentBase,
	p_warp: WarpController,
	p_world: WorldController,
	p_collapse: CollapseController
) -> void:
	player = p_player
	slime_stats = p_stats
	inventory = p_inv
	persistent_base = p_base
	warp_controller = p_warp
	world_controller = p_world
	collapse_controller = p_collapse

	if not player.interact_target_reached.is_connected(_on_interact_target_reached):
		player.interact_target_reached.connect(_on_interact_target_reached)
	if not slime_stats.direct_damage_taken.is_connected(_on_direct_damage):
		slime_stats.direct_damage_taken.connect(_on_direct_damage)
	if not slime_stats.died.is_connected(_on_player_died):
		slime_stats.died.connect(_on_player_died)
	if not warp_controller.warp_countdown_started.is_connected(_on_warp_started):
		warp_controller.warp_countdown_started.connect(_on_warp_started)

func _process(delta: float) -> void:
	if _harvest_cooldown > 0.0:
		_harvest_cooldown = maxf(0.0, _harvest_cooldown - delta)
	if active_kind.is_empty():
		return
	if active_target == null or not is_instance_valid(active_target):
		interrupt("目标已失效")
		return
	# Distance check
	var dist := Vector2(player.global_position.x - active_target.global_position.x, player.global_position.z - active_target.global_position.z).length()
	if active_target is FallenTreeLog:
		var fl := active_target as FallenTreeLog
		var a := Vector2(fl.global_position.x, fl.global_position.z)
		var b := a + Vector2(fl.fall_dir.x, fl.fall_dir.z).normalized() * fl.log_length
		var p := Vector2(player.global_position.x, player.global_position.z)
		var ab := b - a
		var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
		dist = p.distance_to(a + ab * t)
	var reach := GameConfig.INTERACT_DISTANCE + (float(active_target.get_meta("interact_radius_bonus", 0.0)) if active_target.has_meta("interact_radius_bonus") else 0.0) + 0.65
	if dist > reach:
		if active_kind == "harvest" or active_kind == "chop_prop" or active_kind == "chop_log":
			clear_active()
		else:
			interrupt("距离过远，交互已中断")
		return
	# Attack-with-cooldown harvesting loop
	if active_kind == "harvest" and active_target is ResourceNode:
		var rn := active_target as ResourceNode
		if not rn.is_harvestable():
			clear_active()
			return
		if player.state == PlayerController.MoveState.IDLE and _harvest_cooldown <= 0.0:
			_perform_harvest_attack(rn)
	elif active_kind == "chop_prop" and active_target is HarvestableProp:
		var prop := active_target as HarvestableProp
		if prop.is_depleted or prop.is_collapsed_disabled:
			clear_active()
			return
		if player.state == PlayerController.MoveState.IDLE and _harvest_cooldown <= 0.0:
			_perform_prop_attack(prop)
	elif active_kind == "chop_log" and active_target is FallenTreeLog:
		var log_node := active_target as FallenTreeLog
		if log_node.is_depleted or log_node.is_falling or log_node.is_collapsed_disabled:
			clear_active()
			return
		if player.state == PlayerController.MoveState.IDLE and _harvest_cooldown <= 0.0:
			_perform_fallen_log_attack(log_node)

func clear_active() -> void:
	active_target = null
	active_kind = ""

func _perform_harvest_attack(rn: ResourceNode) -> void:
	if rn == null or not is_instance_valid(rn) or not rn.is_harvestable():
		clear_active()
		return
	_harvest_cooldown = HARVEST_ATTACK_INTERVAL
	if player != null:
		player.play_attack_lunge(rn.global_position)
	var res := rn.apply_harvest_attack(HARVEST_ATTACK_DAMAGE, player.global_position if player != null else Vector3.ZERO)
	harvest_attack_performed.emit(rn, res)
	if bool(res.get("depleted", false)):
		clear_active()

func _perform_prop_attack(prop: HarvestableProp) -> void:
	if prop == null or not is_instance_valid(prop) or prop.is_depleted or prop.is_collapsed_disabled:
		clear_active()
		return
	_harvest_cooldown = HARVEST_ATTACK_INTERVAL
	if player != null:
		player.play_attack_lunge(prop.global_position)
	var held: ItemInstance = null
	if inventory != null and inventory.has_method("get_main_hand_item"):
		held = inventory.call("get_main_hand_item") as ItemInstance
	var res := prop.apply_tool_attack(HARVEST_ATTACK_DAMAGE, held, player.global_position if player != null else Vector3.ZERO)
	prop_attack_performed.emit(prop, res)
	if bool(res.get("damaged", false)):
		var wear := float(res.get("tool_wear", 0.0))
		if wear > 0.0 and held != null and inventory != null:
			if inventory.damage_instance(held, wear):
				status_message.emit("粗制斧头耐久耗尽损坏了！")
		if bool(res.get("depleted", false)):
			var flog: Variant = res.get("fallen_log", null)
			if flog is FallenTreeLog:
				fallen_tree_spawned.emit(flog as FallenTreeLog)
				status_message.emit("树木已被砍断倒下！落地后可继续劈砍分解为朽木")
			else:
				var drop_cnt := int(res.get("dropped", 0))
				if drop_cnt > 0:
					spawn_burst_loot(String(res.get("item_id", "mat_wood")), drop_cnt, prop.global_position)
					status_message.emit("树木已砍倒！掉落了朽木")
			clear_active()
	else:
		clear_active()

func _perform_fallen_log_attack(log_node: FallenTreeLog) -> void:
	if log_node == null or not is_instance_valid(log_node) or log_node.is_depleted or log_node.is_falling or log_node.is_collapsed_disabled:
		clear_active()
		return
	_harvest_cooldown = HARVEST_ATTACK_INTERVAL
	var mid_pos := log_node.global_position + log_node.fall_dir * (log_node.log_length * 0.45)
	if player != null:
		player.play_attack_lunge(mid_pos)
	var held: ItemInstance = null
	if inventory != null and inventory.has_method("get_main_hand_item"):
		held = inventory.call("get_main_hand_item") as ItemInstance
	var res := log_node.apply_tool_attack(HARVEST_ATTACK_DAMAGE, held, player.global_position if player != null else Vector3.ZERO)
	fallen_log_attack_performed.emit(log_node, res)
	if bool(res.get("damaged", false)):
		var wear := float(res.get("tool_wear", 0.0))
		if wear > 0.0 and held != null and inventory != null:
			if inventory.damage_instance(held, wear):
				status_message.emit("粗制斧头耐久耗尽损坏了！")
		if bool(res.get("depleted", false)):
			var drop_cnt := int(res.get("dropped", 3))
			spawn_burst_loot(String(res.get("item_id", "mat_wood")), drop_cnt, mid_pos)
			status_message.emit("倒伏树干已劈开分解！掉落了朽木 ×%d" % drop_cnt)
			clear_active()
	else:
		status_message.emit("需要在主手装备粗制斧头才能劈开倒伏树干")
		clear_active()

func apply_physical_rect_impact(
		rect_origin: Vector3,
		fall_dir: Vector3,
		length: float,
		half_width: float,
		damage: float,
		source_label: String = "倒木砸击") -> Array[Node3D]:
	var hit_targets: Array[Node3D] = []
	if damage <= 0.0:
		return hit_targets
	if player != null and is_instance_valid(player) and slime_stats != null and not slime_stats.is_dead:
		if FallenTreeLog.is_point_in_impact_rect(player.global_position, rect_origin, fall_dir, length, half_width):
			slime_stats.apply_damage(damage, true, source_label)
			hit_targets.append(player)
	if get_tree() != null:
		var checked: Dictionary = {}
		for grp_name in ["enemies", "damageable_entities"]:
			for node in get_tree().get_nodes_in_group(grp_name):
				if not (node is Node3D) or not is_instance_valid(node) or checked.has(node):
					continue
				checked[node] = true
				var n3 := node as Node3D
				if n3 == player:
					continue
				if FallenTreeLog.is_point_in_impact_rect(n3.global_position, rect_origin, fall_dir, length, half_width):
					if n3.has_method("take_physical_damage"):
						n3.call("take_physical_damage", damage, source_label)
					elif n3.has_method("take_damage"):
						n3.call("take_damage", damage, "physical", source_label)
					elif n3.has_method("apply_damage"):
						n3.call("apply_damage", damage, true, source_label)
					hit_targets.append(n3)
	return hit_targets

func interrupt(reason: String) -> void:
	if active_kind.is_empty():
		return
	active_target = null
	active_kind = ""
	interaction_interrupted.emit(reason)
	if not reason.is_empty():
		status_message.emit(reason)

func _on_direct_damage(_amount: float, source: String) -> void:
	if not active_kind.is_empty():
		interrupt("受到突发伤害（%s），操作中断" % source)

func _on_player_died() -> void:
	interrupt("")

func _on_warp_started(_dur: float, _fuel: int, _l: float) -> void:
	interrupt("跃迁倒计时已锁定，交互已关闭")

func _on_interact_target_reached(target: Node3D) -> void:
	if slime_stats.is_dead:
		return
	if warp_controller.is_warping:
		status_message.emit("跃迁倒计时中，无法交互或搬运货物")
		return

	if target is TreasureChest:
		clear_active()
		target.open_chest()
		return

	# 1. Physical Item Pickup
	if target is PhysicalItem:
		_pickup_physical_item(target as PhysicalItem)
		return

	# 2. Resource Node -> HP-based Attack Harvesting with Cooldown
	if target is ResourceNode:
		var rn := target as ResourceNode
		if rn.is_collapsed_disabled:
			status_message.emit("该资源已被空间褪色覆盖，无法采集")
			return
		if rn.remaining_yield <= 0:
			status_message.emit("该资源点已采空")
			return
		active_target = rn
		active_kind = "harvest"
		if _harvest_cooldown <= 0.0:
			_perform_harvest_attack(rn)
		return

	# 2b. World Harvestable Prop (Trees / Rocks)
	if target is HarvestableProp:
		var prop := target as HarvestableProp
		if prop.is_collapsed_disabled:
			status_message.emit("该物体已被空间褪色覆盖，无法交互")
			return
		if prop.is_depleted:
			return
		active_target = prop
		active_kind = "chop_prop"
		if _harvest_cooldown <= 0.0:
			_perform_prop_attack(prop)
		return

	# 2c. Fallen Tree Log -> Axe processing into wood materials
	if target is FallenTreeLog:
		var log_node := target as FallenTreeLog
		if log_node.is_collapsed_disabled:
			status_message.emit("该树干已被空间褪色覆盖，无法劈砍")
			return
		if log_node.is_depleted or log_node.is_falling:
			return
		active_target = log_node
		active_kind = "chop_log"
		if _harvest_cooldown <= 0.0:
			_perform_fallen_log_attack(log_node)
		return

	# 3. Ship Devices
	if target.has_meta("interact_type"):
		var itype := String(target.get_meta("interact_type"))
		if itype == "warp_core":
			active_target = target
			active_kind = "core"
			open_core_requested.emit()

func _pickup_physical_item(pi: PhysicalItem) -> void:
	if pi.is_claimed or not is_instance_valid(pi):
		return
	var def := pi.get_def()
	var nm := def.display_name if def != null else pi.item_id
	if def != null and not def.can_pick_up:
		if pi.item_id == "simple_workbench":
			open_crafting_requested.emit()
		else:
			status_message.emit("%s 无法拾取。" % nm)
		return
	if not pi.contents.is_empty() or (def != null and (def.is_container or def.is_mortar_tool or def.max_stack <= 1)):
		var inst := pi.to_item_instance()
		if not inventory.add_instance(inst):
			status_message.emit("负重空间不足，无法吸收 %s" % nm)
			return
		pi.is_claimed = true
		pi.queue_free()
		status_message.emit("吸收了 %s" % nm)
		return
	var added := inventory.add_item(pi.item_id, pi.count, pi.durability)
	if added <= 0:
		status_message.emit("负重空间不足，无法吸收 %s" % nm)
		return
	var leftover := pi.count - added
	if leftover <= 0:
		pi.is_claimed = true
		pi.queue_free()
		status_message.emit("吸收了 %s ×%d" % [nm, added])
	else:
		pi.update_count(leftover)
		status_message.emit("吸收了 %s ×%d（剩余 ×%d 留在地面）" % [nm, added, leftover])

# Spawns a physical item in the world at a legal nearby position (used for drop, auto-eject, harvest/brew overflow)
func spawn_physical_item(inst: ItemInstance, origin: Vector3, throw_dir: Vector3 = Vector3.ZERO) -> PhysicalItem:
	if inst == null or inst.count <= 0:
		return null
	var pi := PhysicalItem.new()
	var parent: Node3D = world_controller.get_world_items_parent()
	parent.add_child(pi)
	pi.setup_from_instance(inst)

	var offset := Vector3.ZERO
	if throw_dir.length() > 0.05:
		offset = Vector3(throw_dir.x, 0.0, throw_dir.z).normalized() * 0.85
	else:
		var ang := randf() * TAU
		offset = Vector3(cos(ang) * 0.75, 0.0, sin(ang) * 0.75)

	var spawn_pos := origin + offset + Vector3(0, 0.55, 0)
	# Clamp inside ship interior if origin is inside ship to avoid clipping through walls
	if absf(origin.x) < GameConfig.SHIP_HALF_W - 0.3 and absf(origin.z) < GameConfig.SHIP_HALF_D - 0.3:
		spawn_pos.x = clampf(spawn_pos.x, -GameConfig.SHIP_HALF_W + 0.55, GameConfig.SHIP_HALF_W - 0.55)
		spawn_pos.z = clampf(spawn_pos.z, -GameConfig.SHIP_HALF_D + 0.55, GameConfig.SHIP_HALF_D - 0.55)

	_place_drop_inside_world(pi, spawn_pos)
	if throw_dir.length() > 0.05:
		pi.apply_central_impulse(Vector3(throw_dir.x, 0.25, throw_dir.z).normalized() * 1.4)
	return pi

# Outward drops at the rim must start on the inner side of the air wall.
func _place_drop_inside_world(item: PhysicalItem, pos: Vector3) -> void:
	var size := item.get_world_aabb().size
	var inset := Vector2(size.x, size.z).length() * 0.5 + 0.06
	var xz := Vector2(pos.x, pos.z).limit_length(WorldDefinition.WORLD_RADIUS - inset)
	item.global_position = Vector3(xz.x, pos.y, xz.y)

# Bursts individual physical loot items outward with gravity & physics impulses
func spawn_burst_loot(item_id: String, total_count: int, origin: Vector3) -> Array[PhysicalItem]:
	var spawned: Array[PhysicalItem] = []
	if total_count <= 0:
		return spawned
	var parent: Node3D = world_controller.get_world_items_parent()
	for i in range(total_count):
		var inst := ItemInstance.new(item_id, 1, 100.0)
		var pi := PhysicalItem.new()
		parent.add_child(pi)
		pi.setup_from_instance(inst)
		var base_ang := (float(i) / float(maxi(total_count, 1))) * TAU + randf_range(-0.35, 0.35)
		var rad := randf_range(0.18, 0.42)
		_place_drop_inside_world(pi, origin + Vector3(cos(base_ang) * rad, 0.72 + randf_range(0.0, 0.28), sin(base_ang) * rad))
		var horiz_spd := randf_range(2.2, 4.2)
		var up_spd := randf_range(3.6, 5.6)
		pi.linear_velocity = Vector3(cos(base_ang) * horiz_spd, up_spd, sin(base_ang) * horiz_spd)
		pi.angular_velocity = Vector3(randf_range(-6.0, 6.0), randf_range(-6.0, 6.0), randf_range(-6.0, 6.0))
		spawned.append(pi)
	return spawned
