class_name InteractionController
extends Node

signal status_message(msg: String)
signal harvest_attack_performed(node: ResourceNode, result: Dictionary)
signal prop_attack_performed(prop: HarvestableProp, result: Dictionary)
signal fallen_tree_spawned(log_node: FallenTreeLog)
signal fallen_log_attack_performed(log_node: FallenTreeLog, result: Dictionary)
signal open_alchemy_requested()
signal open_core_requested()
signal portal_repair_offered(portal: PortalRuin)
signal open_crafting_requested(station: PhysicalItem)
signal open_brewing_requested(station: PhysicalItem)
signal open_distiller_requested(station: PhysicalItem)
signal open_research_requested(altar: Node3D)
signal waystone_lantern_interacted(lantern: Node3D)
signal lab_station_interacted(station_type: String)
signal interaction_interrupted(reason: String)

const Fixture := preload("res://scripts/world/world_fixture.gd")
const PortalRuin := preload("res://scripts/world/portal_ruin.gd")
const TreasureChest = preload("res://scripts/world/treasure_chest.gd")

const MeleeSweep := preload("res://scripts/interaction/melee_sweep.gd")

const HARVEST_ATTACK_INTERVAL := GameConfig.HAND_STRIKE_INTERVAL
const HARVEST_ATTACK_DAMAGE := InteractionResolver.BASE_CONTACT_POWER

var player: PlayerController
var slime_stats: SlimeStats
var inventory: Inventory
var persistent_base: PersistentBase
var warp_controller: WarpController
var world_controller: WorldController
var collapse_controller: CollapseController

var active_target: Node3D = null
var active_kind: String = "" # "harvest", "chop_prop", "alchemy", "core"
var _melee_cooldown := 0.0
var _melee_weapon: ItemInstance
var _harvest_cooldown: float = 0.0

func _ready() -> void:
	add_to_group("world_loot_spawners")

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
	if not player.interaction_depth_blocked.is_connected(_on_interaction_depth_blocked):
		player.interaction_depth_blocked.connect(_on_interaction_depth_blocked)
	if not slime_stats.direct_damage_taken.is_connected(_on_direct_damage):
		slime_stats.direct_damage_taken.connect(_on_direct_damage)
	if not slime_stats.died.is_connected(_on_player_died):
		slime_stats.died.connect(_on_player_died)
	if not warp_controller.warp_countdown_started.is_connected(_on_warp_started):
		warp_controller.warp_countdown_started.connect(_on_warp_started)

func _process(delta: float) -> void:
	_melee_cooldown = maxf(0.0, _melee_cooldown - delta)
	if active_kind == "melee":
		_update_melee()
		return
	if _harvest_cooldown > 0.0:
		_harvest_cooldown = maxf(0.0, _harvest_cooldown - delta)
	if active_kind.is_empty():
		return
	if active_target == null or not is_instance_valid(active_target):
		interrupt("目标已失效")
		return
	if active_kind == "harvest" and active_target is ResourceNode and not _check_harvest_depth(active_target):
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
		if active_kind == "harvest":
			clear_active()
			status_message.emit("距离过远，采集已中断")
		elif active_kind in ["chop_prop", "chop_log", "contact"]:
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
	elif active_kind == "contact" and player.state == PlayerController.MoveState.IDLE and _harvest_cooldown <= 0.0:
		_perform_contact(active_target)

func _is_broken_weapon(held: ItemInstance) -> bool:
	return held != null and held.get_def() != null and held.get_def().category == "weapon" and held.is_broken()

func can_command_melee() -> bool:
	var held := inventory.get_main_hand_item() if inventory != null else null
	if held == null:
		return true
	var definition := held.get_def()
	return definition != null and (definition.is_melee() or definition.is_wand())

func command_melee(target: Node3D) -> void:
	var held := inventory.get_main_hand_item() if inventory != null else null
	if not can_command_melee():
		return
	if held != null and held.is_broken():
		status_message.emit("主手武器已损坏，无法攻击")
		return
	if slime_stats.is_dead or slime_stats.effects.is_paralyzed() or warp_controller.is_warping or Fixture.disabled(target):
		return
	player.stop_movement()
	active_kind = "melee"
	active_target = target
	_melee_weapon = held
	_update_melee()

func _update_melee() -> void:
	var target := active_target
	if not is_instance_valid(target) or target.is_queued_for_deletion() or not target.is_in_group("interactables") or Fixture.disabled(target):
		clear_active()
		return
	var held := inventory.get_main_hand_item()
	if held != _melee_weapon or (held != null and held.is_broken()):
		clear_active()
		return
	if player.state in [PlayerController.MoveState.CHARGING, PlayerController.MoveState.AIRBORNE] or player.is_paralyzed():
		return
	var profile := MeleeSweep.make_profile(held)
	var offset := target.global_position - player.global_position
	if Vector2(offset.x, offset.z).length() > float(profile.reach):
		if player._pending_interact_target != target:
			player.command_interact_with(target, float(profile.reach))
		return
	if not MeleeSweep.within_vertical_reach(offset.y):
		clear_active()
		return
	player.stop_movement()
	if _melee_cooldown > 0.0:
		return
	_melee_cooldown = MeleeSweep.INTERVAL
	if float(profile.units) > 0.0:
		held.take_weapon_charge(float(profile.units))
		inventory.inventory_changed.emit()
	var hit_count := MeleeSweep.perform(player, target, profile)
	if hit_count > 0 and held != null and held.get_def().is_melee():
		_apply_tool_wear(held, MeleeSweep.SWING_WEAR)

func clear_active() -> void:
	if active_kind == "melee" and player != null and player._pending_interact_target == active_target:
		player.stop_movement()
	_melee_weapon = null
	active_target = null
	active_kind = ""

func _on_interaction_depth_blocked() -> void:
	clear_active()
	status_message.emit("资源在更深的水下，需下沉到附近才能采集")

func _check_harvest_depth(resource: ResourceNode) -> bool:
	if player == null or player.can_reach_resource_depth(resource):
		return true
	_on_interaction_depth_blocked()
	return false

func _check_harvest_reach(resource: ResourceNode, slack := 0.0) -> bool:
	if not _check_harvest_depth(resource):
		return false
	if player == null:
		return true
	var offset := player.global_position - resource.global_position
	if Vector2(offset.x, offset.z).length() <= player.get_interact_reach(resource) + slack + 0.001:
		return true
	clear_active()
	status_message.emit("距离过远，无法采集")
	return false

func _perform_harvest_attack(rn: ResourceNode) -> void:
	if rn == null or not is_instance_valid(rn) or not rn.is_harvestable():
		clear_active()
		return
	var held := inventory.get_main_hand_item() if inventory != null else null
	if _is_broken_weapon(held):
		clear_active()
		status_message.emit("主手武器已损坏，无法攻击")
		return
	var slack := 0.65 if active_kind == "harvest" and active_target == rn else 0.0
	if not _check_harvest_reach(rn, slack):
		return
	_harvest_cooldown = HARVEST_ATTACK_INTERVAL
	if player != null:
		player.play_attack_lunge(rn.global_position)
	if _request_shared_harvest(rn, "resource"):
		_apply_plant_recoil(rn.item_id)
		return
	var res: Variant = _strike_with_main_hand(rn, {"impact": HARVEST_ATTACK_DAMAGE})
	_apply_plant_recoil(rn.item_id)
	_finish_resource_attack(rn, res)

func _apply_plant_recoil(item_id: String) -> void:
	if player == null:
		return
	match item_id:
		ResourceNode.ADHESIVE_FRUIT:
			InteractionResolver.resolve(player, {"adhesion": 0.20}, {"source": "魔黏草"})
		ResourceNode.EXTENSION_LEAF:
			var direction := randf_range(0.0, TAU)
			var speed := randf_range(2.5, 5.0)
			var lift := randf_range(6.5, 10.0)
			player.launch_from_plant(Vector3(cos(direction) * speed, lift, sin(direction) * speed))

func _finish_resource_attack(rn: ResourceNode, res: Variant) -> void:
	if not res is Dictionary:
		status_message.emit(rn.harvest_hint())
		clear_active()
		return
	var recoil := float(res.get("contact_damage", 0.0))
	if recoil > 0.0:
		InteractionResolver.apply_damage_points(player, recoil, {"direct": true, "source": res.contact_source})
	harvest_attack_performed.emit(rn, res)
	if bool(res.get("depleted", false)):
		var extra: Dictionary = res.get("extra_drops", {})
		for id in extra:
			spawn_harvest_loot(id, int(extra[id]), rn.global_position)
		clear_active()

func _perform_prop_attack(prop: HarvestableProp) -> void:
	if prop == null or not is_instance_valid(prop) or prop.is_depleted or prop.is_collapsed_disabled:
		clear_active()
		return
	var held := inventory.get_main_hand_item() if inventory != null else null
	if _is_broken_weapon(held):
		clear_active()
		status_message.emit("主手武器已损坏，无法攻击")
		return
	_harvest_cooldown = HARVEST_ATTACK_INTERVAL
	if player != null:
		player.play_attack_lunge(prop.global_position)
	if _request_shared_harvest(prop, "prop"):
		return
	var res := prop.apply_tool_attack(HARVEST_ATTACK_DAMAGE, held, player.global_position if player != null else Vector3.ZERO)
	_finish_prop_attack(prop, res, held)

func _finish_prop_attack(prop: HarvestableProp, res: Dictionary, held: ItemInstance) -> void:
	prop_attack_performed.emit(prop, res)
	if bool(res.get("damaged", false)):
		_apply_tool_wear(held, float(res.get("tool_wear", 0.0)))
		if bool(res.get("depleted", false)):
			var drop_cnt := int(res.get("dropped", 0))
			if drop_cnt > 0:
				spawn_harvest_loot(String(res.item_id), drop_cnt, prop.global_position)
			var extra: Dictionary = res.get("extra_drops", {})
			for id in extra:
				spawn_harvest_loot(id, extra[id], prop.global_position)
			var flog: Variant = res.get("fallen_log", null)
			if flog is FallenTreeLog:
				fallen_tree_spawned.emit(flog as FallenTreeLog)
				status_message.emit("树木已被砍断倒下！落地后可继续劈砍分解为朽木")
			elif drop_cnt > 0:
				status_message.emit("岩块已击碎，碎石散落在附近。")
			clear_active()
	else:
		clear_active()

func _perform_fallen_log_attack(log_node: FallenTreeLog) -> void:
	if log_node == null or not is_instance_valid(log_node) or log_node.is_depleted or log_node.is_falling or log_node.is_collapsed_disabled:
		clear_active()
		return
	var held := inventory.get_main_hand_item() if inventory != null else null
	if _is_broken_weapon(held):
		clear_active()
		status_message.emit("主手武器已损坏，无法攻击")
		return
	_harvest_cooldown = HARVEST_ATTACK_INTERVAL
	var mid_pos := log_node.global_position + log_node.fall_dir * (log_node.log_length * 0.45)
	if player != null:
		player.play_attack_lunge(mid_pos)
	if _request_shared_harvest(log_node, "log"):
		return
	var res := log_node.apply_tool_attack(HARVEST_ATTACK_DAMAGE, held, player.global_position if player != null else Vector3.ZERO)
	_finish_log_attack(log_node, res, held, mid_pos)

func _finish_log_attack(log_node: FallenTreeLog, res: Dictionary, held: ItemInstance, mid_pos: Vector3) -> void:
	fallen_log_attack_performed.emit(log_node, res)
	if bool(res.get("damaged", false)):
		_apply_tool_wear(held, float(res.get("tool_wear", 0.0)))
		if bool(res.get("depleted", false)):
			var drop_cnt := int(res.get("dropped", 3))
			spawn_harvest_loot(String(res.get("item_id", "mat_wood")), drop_cnt, mid_pos)
			status_message.emit("倒伏树干已劈开分解！掉落了朽木 ×%d" % drop_cnt)
			clear_active()
	else:
		status_message.emit("需要在主手装备能劈砍的工具才能劈开倒伏树干")
		clear_active()

func _request_shared_harvest(target: Node3D, kind: String) -> bool:
	var shared := get_tree().get_first_node_in_group("shared_harvest") if is_inside_tree() else null
	if shared == null:
		return false
	var held := inventory.get_main_hand_item() if inventory != null and kind != "chest" else null
	return shared.request_action(target, kind, held, player.global_position if player != null else Vector3.ZERO)

func apply_shared_harvest(target: Node3D, hit_from: Vector3, stated_tool: ItemInstance, uid: int, award: bool, live: bool) -> bool:
	var held := inventory.get_main_hand_item() if award and inventory != null else null
	if held != null and held.uid != uid:
		held = null
	var context := {"hit_from": hit_from, "direct": true, "source": "近身打击", "shared_harvest": true}
	var actions := {"impact": HARVEST_ATTACK_DAMAGE}
	var result: Variant
	if stated_tool != null and stated_tool.durability > 0.001:
		if target is ResourceNode:
			context["fallback_actions"] = actions
		var coated := stated_tool.get_channel_parts("coating")
		result = InteractionResolver.use_item(target, stated_tool, 1.0, "coating", context)
		if result is Dictionary and held != null and coated != stated_tool.get_channel_parts("coating"):
			held.take_sample(1.0, "coating")
			inventory.inventory_changed.emit()
	else:
		result = InteractionResolver.resolve(target, actions, context)
	if result is Dictionary:
		if live and not award and result.get("fallen_log") is FallenTreeLog:
			fallen_tree_spawned.emit(result.fallen_log)
		if award and target is ResourceNode:
			_apply_tool_wear(held, float(result.get("tool_wear", 0.0)))
			_finish_resource_attack(target, result)
		elif award and target is HarvestableProp:
			_finish_prop_attack(target, result, held)
		elif award and target.is_in_group("ruin_mechanisms"):
			_apply_tool_wear(held, float(result.get("tool_wear", 0.0)))
		elif award and target is FallenTreeLog:
			var mid_pos: Vector3 = target.global_position + target.fall_dir * (target.log_length * 0.45)
			_finish_log_attack(target, result, held, mid_pos)
		return true
	if award and active_target == target:
		if target is ResourceNode:
			_finish_resource_attack(target, null)
		elif target is FallenTreeLog:
			_finish_log_attack(target, {}, held, target.global_position)
		else:
			clear_active()
	return false

func _strike_with_main_hand(target: Node3D, fallback_actions: Dictionary = {}) -> Variant:
	var held := inventory.get_main_hand_item() if inventory != null else null
	if _is_broken_weapon(held):
		status_message.emit("主手武器已损坏，无法攻击")
		return null
	var had_coating := held != null and held.surface_channels.has("coating")
	var hit_from := player.global_position if player != null else Vector3.ZERO
	var result: Variant = InteractionResolver.strike(target, held, hit_from, HARVEST_ATTACK_DAMAGE, fallback_actions)
	if result != null:
		var wear := float(result.get("tool_wear", 0.0)) if result is Dictionary else 0.0
		if wear > 0.0:
			_apply_tool_wear(held, wear)
		elif had_coating:
			inventory.inventory_changed.emit()
	return result

func _perform_contact(target: Node3D) -> void:
	var held := inventory.get_main_hand_item() if inventory != null else null
	if _is_broken_weapon(held):
		clear_active()
		status_message.emit("主手武器已损坏，无法攻击")
		return
	clear_active()
	_harvest_cooldown = HARVEST_ATTACK_INTERVAL
	player.play_attack_lunge(target.global_position)
	if not target.is_in_group("ruin_mechanisms") or not _request_shared_harvest(target, "mechanism"):
		_strike_with_main_hand(target)

func _apply_tool_wear(held: ItemInstance, wear: float) -> void:
	if held != null and inventory != null and wear > 0.0:
		var def := held.get_def()
		var scaled_wear := wear * (def.tool_wear_scale if def != null else 1.0)
		if scaled_wear <= 0.0:
			return
		var label := def.display_name if def != null else held.item_id
		if inventory.damage_instance(held, scaled_wear):
			status_message.emit("%s耐久耗尽损坏了！" % label)
		inventory.wear_active_tool_belt(maxf(0.5, scaled_wear * Inventory.TOOL_BELT_WEAR_RATIO))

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
	var context := {"source": source_label, "direct": true, "hit_from": rect_origin}
	if is_instance_valid(player) and slime_stats != null and not slime_stats.is_dead:
		if FallenTreeLog.is_point_in_impact_rect(player.global_position, rect_origin, fall_dir, length, half_width):
			if not InteractionResolver.apply_damage_points(player, damage, context).is_empty():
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
					if not InteractionResolver.apply_damage_points(n3, damage, context).is_empty():
						hit_targets.append(n3)
	return hit_targets

func interrupt(reason: String) -> void:
	if active_kind.is_empty():
		return
	clear_active()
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
	if slime_stats.is_dead or slime_stats.effects.is_paralyzed():
		return
	if warp_controller.is_warping:
		status_message.emit("跃迁倒计时中，无法交互或搬运货物")
		return

	if Fixture.disabled(target):
		clear_active()
		status_message.emit("该物体已褪色，无法交互")
		return
	if active_kind == "melee" and active_target == target:
		return
	if target.is_in_group("enemies") and can_command_melee():
		command_melee(target)
		return
	if target is PortalRuin:
		clear_active()
		if target.is_operational():
			target.enter(player)
		elif target.is_in_repair_reach(player):
			portal_repair_offered.emit(target)
		return
	if target is TreasureChest:
		clear_active()
		if target.is_open:
			return
		if not _request_shared_harvest(target, "chest"):
			target.open_chest()
		return

	# 1. Physical Item Pickup
	if target is PhysicalItem:
		_pickup_physical_item(target as PhysicalItem)
		return

	# 2. Resource Node -> HP-based Attack Harvesting with Cooldown
	if target is ResourceNode:
		var rn := target as ResourceNode
		if not _check_harvest_reach(rn):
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
		if log_node.is_depleted or log_node.is_falling:
			return
		active_target = log_node
		active_kind = "chop_log"
		if _harvest_cooldown <= 0.0:
			_perform_fallen_log_attack(log_node)
		return

	# 3. Ship Devices & Prep Lab Stations
	if target.has_meta("interact_type"):
		var itype := String(target.get_meta("interact_type"))
		if itype in ["lab_departure", "lab_color_pod", "lab_coop_terminal", "lab_briefing"]:
			clear_active()
			lab_station_interacted.emit(itype)
			return
		if itype == "cognition_altar":
			clear_active()
			open_research_requested.emit(target)
			return
		if itype == "waystone_lantern":
			clear_active()
			if target.has_method("is_collapsed") and bool(target.call("is_collapsed")):
				status_message.emit("该石灯已褪色，无法交互")
				return
			waystone_lantern_interacted.emit(target)
			return
		if itype == "warp_core":
			active_target = target
			active_kind = "core"
			open_core_requested.emit()
			return

	# A new target can opt into direct contact on the interactable raycast layer.
	if target.is_in_group("interactables") and target.has_method("get_interaction_responses") and target.has_method("apply_interaction"):
		active_target = target
		active_kind = "contact"
		if _harvest_cooldown <= 0.0:
			_perform_contact(target)

func _pickup_physical_item(pi: PhysicalItem) -> void:
	if not is_instance_valid(pi) or pi.is_claimed:
		return
	var shared := get_tree().get_first_node_in_group("shared_items")
	if pi.item_id == "old_backpack":
		clear_active()
		if shared == null or not shared.request_pickup(pi):
			TreasureChest.open_backpack(pi)
		return
	var def := pi.get_def()
	var nm := def.display_name if def != null else pi.item_id
	if def != null and not def.can_pick_up:
		if def.is_brewing_station:
			open_brewing_requested.emit(pi)
		elif def.is_distiller_station:
			# Repair uses the same reach, interruption and close rules as distilling.
			active_target = pi
			active_kind = "distiller"
			open_distiller_requested.emit(pi)
		elif def.station_tier > 0:
			open_crafting_requested.emit(pi)
		else:
			status_message.emit("%s 无法拾取。" % nm)
		return
	if shared != null and shared.request_pickup(pi):
		return

	# Inventory observers run synchronously and can try to pick this node up again.
	pi.is_claimed = true
	if pi.has_instance_data() or (def != null and (def.is_mortar_tool or def.max_stack <= 1)):
		var inst := pi.to_item_instance()
		if not inventory.add_instance(inst):
			pi.is_claimed = false
			status_message.emit("负重空间不足，无法吸收 %s" % nm)
			return
		pi.queue_free()
		status_message.emit("吸收了 %s" % nm)
		return
	var added := inventory.add_item(pi.item_id, pi.count, pi.durability)
	if added <= 0:
		pi.is_claimed = false
		status_message.emit("负重空间不足，无法吸收 %s" % nm)
		return
	var leftover := pi.count - added
	if leftover <= 0:
		pi.queue_free()
		status_message.emit("吸收了 %s ×%d" % [nm, added])
	else:
		pi.update_count(leftover)
		pi.is_claimed = false
		status_message.emit("吸收了 %s ×%d（剩余 ×%d 留在地面）" % [nm, added, leftover])

# Spawns a physical item in the world at a legal nearby position (used for drop, auto-eject, harvest/brew overflow)
func spawn_physical_item(inst: ItemInstance, origin: Vector3, throw_dir: Vector3 = Vector3.ZERO) -> PhysicalItem:
	if inst == null or inst.count <= 0:
		return null
	var def := inst.get_def()
	if def == null or def.requires_container:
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

	# Keep the bottom of tall drops clear of the floor at the player's feet.
	var drop_height := maxf(0.55, pi.get_world_aabb().size.y * 0.5 + 0.04)
	var spawn_pos := origin + offset + Vector3.UP * drop_height
	# Clamp inside ship interior if origin is inside ship to avoid clipping through walls
	if absf(origin.x) < GameConfig.SHIP_HALF_W - 0.3 and absf(origin.z) < GameConfig.SHIP_HALF_D - 0.3:
		spawn_pos.x = clampf(spawn_pos.x, -GameConfig.SHIP_HALF_W + 0.55, GameConfig.SHIP_HALF_W - 0.55)
		spawn_pos.z = clampf(spawn_pos.z, -GameConfig.SHIP_HALF_D + 0.55, GameConfig.SHIP_HALF_D - 0.55)

	if def.station_tier > 0 or def.is_brewing_station or def.is_distiller_station:
		spawn_pos = _station_drop_position(pi, origin, offset.normalized())
	pi.global_position = _inset_drop_position(pi, spawn_pos)
	if throw_dir.length() > 0.05:
		pi.apply_central_impulse(Vector3(throw_dir.x, 0.25, throw_dir.z).normalized() * 1.4)
	get_tree().call_group("shared_items", "register_local_drop", pi)
	return pi

# Leave room for the Slime and the full rigid body when crafting next to a wall or another table.
func _station_drop_position(item: PhysicalItem, origin: Vector3, direction: Vector3) -> Vector3:
	var half := item.get_world_aabb().size * 0.5
	var player_radius := GameConfig.SLIME_BASE_RADIUS * (slime_stats.get_size_scale() if slime_stats != null else 1.0)
	var radius := Vector2(half.x, half.z).length() + player_radius + 0.12
	var inside := absf(origin.x) < GameConfig.SHIP_HALF_W - 0.3 and absf(origin.z) < GameConfig.SHIP_HALF_D - 0.3
	var space := item.get_world_3d().direct_space_state
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = item.get_node("CollisionShape3D").shape
	query.collision_mask = 15
	query.exclude = [item.get_rid()]
	for ring in 2:
		for i in 12:
			var pos := origin + direction.rotated(Vector3.UP, TAU * i / 12.0) * radius * (1.0 + ring)
			if inside:
				pos.x = clampf(pos.x, -GameConfig.SHIP_HALF_W + half.x + 0.2, GameConfig.SHIP_HALF_W - half.x - 0.2)
				pos.z = clampf(pos.z, -GameConfig.SHIP_HALF_D + half.z + 0.2, GameConfig.SHIP_HALF_D - half.z - 0.2)
			pos = _inset_drop_position(item, pos)
			var floor_ray := PhysicsRayQueryParameters3D.create(pos + Vector3.UP, pos + Vector3.DOWN * 3.0, 1)
			var ground := space.intersect_ray(floor_ray)
			if not ground.is_empty():
				pos.y = ground.position.y
			pos.y += half.y + 0.08
			query.transform = Transform3D(Basis.IDENTITY, pos)
			if space.intersect_shape(query, 1).is_empty():
				return pos
	# A packed hold can still receive the result as stacked cargo.
	return origin + Vector3.UP * (player_radius * 2.0 + half.y + 0.12)

# Outward drops at the rim must start on the inner side of the air wall.
func _inset_drop_position(item: PhysicalItem, pos: Vector3) -> Vector3:
	var size := item.get_world_aabb().size
	var inset := Vector2(size.x, size.z).length() * 0.5 + 0.06
	var xz := Vector2(pos.x, pos.z).limit_length(WorldDefinition.WORLD_RADIUS - inset)
	var turf := world_controller.get_turf_map() if world_controller != null else null
	if turf != null:
		xz = turf.rim.inset_point(Vector2(pos.x, pos.z), inset)
	return Vector3(xz.x, pos.y, xz.y)

func spawn_harvest_loot(item_id: String, total_count: int, origin: Vector3) -> Array[PhysicalItem]:
	var spawned := spawn_burst_loot(item_id, total_count, origin)
	if not spawned.is_empty():
		var def := ItemDatabase.get_item(item_id)
		if def != null:
			get_tree().call_group("world_particles", "harvest_chips", origin, def.color, spawned.size())
	return spawned

# Bursts individual physical loot items outward with gravity & physics impulses
func spawn_burst_loot(item_id: String, total_count: int, origin: Vector3) -> Array[PhysicalItem]:
	var spawned: Array[PhysicalItem] = []
	var def := ItemDatabase.get_item(item_id)
	if total_count <= 0 or def == null or def.requires_container:
		return spawned
	var parent: Node3D = world_controller.get_world_items_parent()
	for i in range(total_count):
		var inst := ItemInstance.new(item_id, 1, 100.0)
		var pi := PhysicalItem.new()
		parent.add_child(pi)
		pi.setup_from_instance(inst)
		var base_ang := (float(i) / float(maxi(total_count, 1))) * TAU + randf_range(-0.35, 0.35)
		var rad := randf_range(0.18, 0.42)
		pi.global_position = _inset_drop_position(pi, origin + Vector3(cos(base_ang) * rad, 0.72 + randf_range(0.0, 0.28), sin(base_ang) * rad))
		var horiz_spd := randf_range(2.2, 4.2)
		var up_spd := randf_range(3.6, 5.6)
		pi.linear_velocity = Vector3(cos(base_ang) * horiz_spd, up_spd, sin(base_ang) * horiz_spd)
		pi.angular_velocity = Vector3(randf_range(-6.0, 6.0), randf_range(-6.0, 6.0), randf_range(-6.0, 6.0))
		spawned.append(pi)
		get_tree().call_group("shared_items", "register_local_drop", pi)
	return spawned
