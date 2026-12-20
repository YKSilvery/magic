class_name SaveManager
extends RefCounted

const SCHEMA_VERSION := 1
const DEFAULT_BASE_DIR := "user://saves"
const META_FILENAME := "meta.json"
const STATE_FILENAME := "state.json"
const MAX_LOOSE_ITEMS := 128
const LOOSE_ITEM_RADIUS := 48.0

const TreasureChest := preload("res://scripts/world/treasure_chest.gd")
const PortalRuin := preload("res://scripts/world/portal_ruin.gd")
const Spring = preload("res://scripts/world/liquid_spring.gd")
const PLANT_SCENES := {
	"perfect_seed": preload("res://scenes/world/perfect_sapling.tscn"),
	"thorn_seed": preload("res://scenes/world/thorn_sapling.tscn"),
}

var base_dir: String = DEFAULT_BASE_DIR

func _init(p_base_dir: String = DEFAULT_BASE_DIR) -> void:
	base_dir = p_base_dir if not p_base_dir.is_empty() else DEFAULT_BASE_DIR

static func is_multiplayer_client(game: Node) -> bool:
	if game == null:
		return false
	if bool(game.get_meta("simulate_coop_client", false)):
		return true
	var mp := game.multiplayer
	if mp != null and mp.has_multiplayer_peer() and not (mp.multiplayer_peer is OfflineMultiplayerPeer):
		return not mp.is_server()
	var session := game.get_node_or_null("CoopSession")
	if session != null and session.has_method("has_room") and session.has_room():
		return mp == null or not mp.is_server()
	return false

static func is_multiplayer_host(game: Node) -> bool:
	if game == null or is_multiplayer_client(game):
		return false
	var session := game.get_node_or_null("CoopSession")
	if session != null and session.has_method("has_room") and session.has_room():
		return game.multiplayer != null and game.multiplayer.is_server()
	return false

static func sanitize_save_id(raw: String) -> String:
	var out := ""
	for i in range(raw.length()):
		var ch := raw.substr(i, 1)
		if (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") or ch == "_" or ch == "-":
			out += ch
	return out

func make_save_id(world_id: String, world_seed: int) -> String:
	var prefix := sanitize_save_id(world_id)
	if prefix.is_empty():
		prefix = "world"
	var ts := int(Time.get_unix_time_from_system())
	var candidate := "%s_%d_%d" % [prefix, world_seed, ts]
	var suffix := 1
	while has_save(candidate):
		suffix += 1
		candidate = "%s_%d_%d_%d" % [prefix, world_seed, ts, suffix]
	return candidate

func get_save_dir(save_id: String) -> String:
	var clean := sanitize_save_id(save_id)
	if clean.is_empty():
		return ""
	return base_dir.path_join(clean)

func has_save(save_id: String) -> bool:
	var dir_path := get_save_dir(save_id)
	if dir_path.is_empty():
		return false
	return FileAccess.file_exists(dir_path.path_join(STATE_FILENAME))

func list_saves() -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	var abs_base := ProjectSettings.globalize_path(base_dir)
	var dir := DirAccess.open(abs_base)
	if dir == null:
		return results
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if dir.current_is_dir() and not entry.begins_with("."):
			var meta_path := base_dir.path_join(entry).path_join(META_FILENAME)
			var state_path := base_dir.path_join(entry).path_join(STATE_FILENAME)
			if FileAccess.file_exists(meta_path) and FileAccess.file_exists(state_path):
				var meta := _read_json_dict(meta_path)
				if not meta.is_empty():
					meta["save_id"] = entry
					results.append(meta)
		entry = dir.get_next()
	dir.list_dir_end()
	results.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("saved_at_unix", 0)) > int(b.get("saved_at_unix", 0))
	)
	return results

func get_latest_save_id() -> String:
	var saves := list_saves()
	if saves.is_empty():
		return ""
	return String(saves[0].get("save_id", ""))

func delete_save(save_id: String) -> bool:
	var dir_path := get_save_dir(save_id)
	if dir_path.is_empty():
		return false
	var abs_dir := ProjectSettings.globalize_path(dir_path)
	var dir := DirAccess.open(abs_dir)
	if dir == null:
		return false
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if not dir.current_is_dir():
			dir.remove(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	return DirAccess.remove_absolute(abs_dir) == OK

func save_game(game: Node, save_id: String, initial_enemy_ids: Dictionary = {}) -> Dictionary:
	if game == null:
		return {"ok": false, "reason": "invalid_game"}
	if is_multiplayer_client(game):
		return {"ok": false, "skipped": true, "reason": "client_no_save"}
	var clean_id := sanitize_save_id(save_id)
	if clean_id.is_empty():
		return {"ok": false, "reason": "invalid_save_id"}
	var world_ctrl = game.get("world_controller")
	if world_ctrl == null or world_ctrl.get_current_world_def() == null:
		return {"ok": false, "reason": "no_world"}

	var captured := capture_state(game, clean_id, initial_enemy_ids)
	var save_dir := get_save_dir(clean_id)
	var err_state := _write_json_atomic(save_dir, STATE_FILENAME, captured["state"])
	if err_state != OK:
		return {"ok": false, "reason": "write_state_failed", "error": err_state}
	var err_meta := _write_json_atomic(save_dir, META_FILENAME, captured["meta"])
	if err_meta != OK:
		return {"ok": false, "reason": "write_meta_failed", "error": err_meta}
	return {"ok": true, "save_id": clean_id, "meta": captured["meta"]}

func load_save_data(save_id: String) -> Dictionary:
	var dir_path := get_save_dir(save_id)
	if dir_path.is_empty():
		return {"ok": false, "reason": "invalid_save_id"}
	var state_path := dir_path.path_join(STATE_FILENAME)
	if not FileAccess.file_exists(state_path):
		return {"ok": false, "reason": "not_found"}
	var state := _read_json_dict(state_path)
	if state.is_empty():
		return {"ok": false, "reason": "corrupt_state"}
	var meta := _read_json_dict(dir_path.path_join(META_FILENAME))
	return {"ok": true, "save_id": sanitize_save_id(save_id), "meta": meta, "state": state}

func capture_state(game: Node, save_id: String, initial_enemy_ids: Dictionary = {}) -> Dictionary:
	var world_ctrl: WorldController = game.get("world_controller")
	var world_def: WorldDefinition = world_ctrl.get_current_world_def()
	var clock: SimulationClock = game.get("clock")
	var collapse: CollapseController = game.get("collapse_controller")
	var player: Node3D = game.get("player")
	var stats: SlimeStats = game.get("slime_stats")
	var inv: Inventory = game.get("inventory")
	var base: PersistentBase = game.get("persistent_base")
	var now_unix := int(Time.get_unix_time_from_system())
	var now_text := Time.get_datetime_string_from_system(false, true)
	var is_host := is_multiplayer_host(game)

	var meta := {
		"version": SCHEMA_VERSION,
		"save_id": save_id,
		"display_name": "%s #%d" % [world_def.display_name, world_def.world_seed],
		"world_name": world_def.display_name,
		"world_id": world_def.id,
		"world_seed": world_def.world_seed,
		"layer": world_def.layer,
		"saved_at_unix": now_unix,
		"saved_at_text": now_text,
		"play_seconds": clock.total_time if clock != null else 0.0,
		"is_coop_host": is_host,
	}

	var host_player_data := _serialize_local_player(player, stats, inv)
	var players_map := {"host": host_player_data}
	var session := game.get_node_or_null("CoopSession")
	if session != null and session.get("avatars") is Dictionary:
		for raw_peer in session.avatars:
			var avatar: Node3D = session.avatars[raw_peer]
			if is_instance_valid(avatar):
				var peer_key := "peer_%d" % int(raw_peer)
				players_map[peer_key] = {
					"peer_id": int(raw_peer),
					"position": _vec3_to_array(avatar.global_position),
					"rotation_y": avatar.rotation.y,
					"body_mass": float(avatar.get("body_mass")),
					"carried_mass": float(avatar.get("carried_mass")),
				}

	var unlocked_recipes := _get_unlocked_recipe_ids()

	var state := {
		"version": SCHEMA_VERSION,
		"save_id": save_id,
		"world": {
			"world_id": world_def.id,
			"world_seed": world_def.world_seed,
			"layer": world_def.layer,
			"collapse_r0": collapse.r0 if collapse != null else world_def.collapse_r0,
			"collapse_center": _vec3_to_array(collapse.center if collapse != null else Vector3.ZERO),
			"is_collapsing": collapse.is_collapsing if collapse != null else false,
			"current_radius": collapse.current_radius if collapse != null else world_def.collapse_r0,
		},
		"clock": {
			"world_time": clock.world_time if clock != null else 0.0,
			"total_time": clock.total_time if clock != null else 0.0,
			"is_fast_preset": clock.is_fast_preset if clock != null else false,
			"time_scale": clock.time_scale if clock != null else 1.0,
		},
		"player": host_player_data,
		"players": players_map,
		"recipes": {
			"current_layer": RecipeUnlockManager.current_layer,
			"unlocked": unlocked_recipes,
			"first_wins": RecipeUnlockManager.first_win_ids(),
			"viewed_recipes": RecipeUnlockManager.get_viewed_ids(),
		},
		"exploration_map": _serialize_exploration_map(game.get("exploration_map")),
		"ship": {
			"core_fuel_units": base.core_fuel_units if base != null else GameConfig.INITIAL_CORE_FUEL,
			"core_durability": base.core_durability if base != null else GameConfig.DEVICE_MAX_DURABILITY,
		},
		"world_delta": _serialize_world_delta(game, initial_enemy_ids),
	}
	if session != null and session.has_method("export_saved_peer_states"):
		state["coop_peer_states"] = session.call("export_saved_peer_states")

	return {"meta": meta, "state": state}

func apply_state(game: Node, state: Dictionary) -> void:
	if game == null or state.is_empty():
		return

	# 1. Recipes
	var recipes_data: Dictionary = state.get("recipes", {})
	RecipeUnlockManager.reset_defaults()
	RecipeUnlockManager.enter_layer(int(recipes_data.get("current_layer", 1)))
	for enemy in recipes_data.get("first_wins", []):
		RecipeUnlockManager.claim_first_win(String(enemy), true)
	var unlocked_list: Array = recipes_data.get("unlocked", [])
	for rid in unlocked_list:
		RecipeUnlockManager._unlocked[String(rid)] = true
	var viewed_raw = recipes_data.get("viewed_recipes", [])
	if viewed_raw is Array:
		RecipeUnlockManager.load_viewed_ids(viewed_raw)

	# 2. Clock & Collapse
	var clock: SimulationClock = game.get("clock")
	var clock_data: Dictionary = state.get("clock", {})
	if clock != null:
		clock.is_fast_preset = bool(clock_data.get("is_fast_preset", false))
		clock.time_scale = float(clock_data.get("time_scale", 1.0))
		clock.world_time = float(clock_data.get("world_time", 0.0))
		clock.total_time = float(clock_data.get("total_time", 0.0))
		RenderingServer.global_shader_parameter_set("sim_time", clock.total_time)
		clock.time_updated.emit(clock.world_time, clock.total_time)

	var collapse: CollapseController = game.get("collapse_controller")
	var world_data: Dictionary = state.get("world", {})
	if collapse != null:
		var r0 := float(world_data.get("collapse_r0", WorldDefinition.COLLAPSE_START_RADIUS))
		var center := _array_to_vec3(world_data.get("collapse_center", [0.0, 0.0, 0.0]))
		collapse.reset_for_world(r0, center)
		if bool(world_data.get("is_collapsing", false)):
			collapse._collapse_announced = true
		collapse._update_frontier()

	# 3. Ship / PersistentBase
	var base: PersistentBase = game.get("persistent_base")
	var ship_data: Dictionary = state.get("ship", {})
	if base != null:
		base.set_device_durability("warp_core", float(ship_data.get("core_durability", GameConfig.DEVICE_MAX_DURABILITY)))
		base.core_fuel_units = maxf(0.0, float(ship_data.get("core_fuel_units", GameConfig.INITIAL_CORE_FUEL)))
		base.fuel_changed.emit(base.core_fuel_units)

	# 4. Local player stats, inventory, position
	var player_data: Dictionary = state.get("player", {})
	if player_data.is_empty() and state.get("players") is Dictionary:
		player_data = state["players"].get("host", {})
	_restore_local_player(game, player_data)

	# 5. World delta (chests, portals, mechanisms, saplings, killed enemies, physical items)
	_restore_world_delta(game, state.get("world_delta", {}))

	# 6. Exploration map fog/discovered state
	_restore_exploration_map(game.get("exploration_map"), game.get("world_controller"), state.get("exploration_map", {}))

	# 7. Saved coop peer states (restored to rejoining clients by host)
	var session := game.get_node_or_null("CoopSession")
	if state.has("coop_peer_states") and session != null and session.has_method("import_saved_peer_states"):
		session.call("import_saved_peer_states", state["coop_peer_states"])

func capture_player_bundle(player: Node3D, stats: SlimeStats, inv: Inventory) -> Dictionary:
	var pos := _vec3_to_array(player.global_position) if is_instance_valid(player) else [0.0, 0.15, 0.8]
	var rot_y := player.rotation.y if is_instance_valid(player) else 0.0
	return {
		"position": pos,
		"rotation_y": rot_y,
		"mass": stats.mass if stats != null else GameConfig.SLIME_INITIAL_MASS,
		"is_dead": stats.is_dead if stats != null else false,
		"in_collapse_zone": stats.in_collapse_zone if stats != null else false,
		"effects": _serialize_effects(stats),
		"inventory": _serialize_inventory(inv),
		"unlocked_recipes": _get_unlocked_recipe_ids(),
	}

func apply_player_bundle(player: Node3D, stats: SlimeStats, inv: Inventory, bundle: Dictionary) -> void:
	if bundle.is_empty():
		return

	if inv != null and bundle.get("inventory") is Dictionary:
		_deserialize_inventory(inv, bundle["inventory"])

	if stats != null:
		stats.reset()
		var stats_src: Dictionary = bundle.get("slime_stats", {}) if bundle.get("slime_stats") is Dictionary else {}
		var saved_dead := bool(bundle.get("is_dead", stats_src.get("is_dead", false)))
		var saved_mass := float(bundle.get("mass", stats_src.get("mass", GameConfig.SLIME_INITIAL_MASS)))
		if saved_dead:
			stats.set_mass_direct(0.0)
		else:
			stats.set_mass_direct(saved_mass)
		stats.set_in_collapse(bool(bundle.get("in_collapse_zone", stats_src.get("in_collapse_zone", false))))
		var eff_raw = bundle.get("effects", stats_src.get("effects", {}))
		if eff_raw is Dictionary:
			_restore_effects(stats, eff_raw)

	var unlocked_raw = bundle.get("unlocked_recipes", null)
	if unlocked_raw is Array:
		RecipeUnlockManager.ensure_init()
		for rid in unlocked_raw:
			var s := String(rid)
			if not s.is_empty():
				RecipeUnlockManager._unlocked[s] = true

	if is_instance_valid(player):
		if bundle.has("position"):
			var pos := _array_to_vec3(bundle["position"])
			if pos.is_finite():
				if player.has_method("reset_position"):
					player.reset_position(pos)
				else:
					player.global_position = pos
		if bundle.has("rotation_y"):
			var rot_y := float(bundle["rotation_y"])
			if is_finite(rot_y):
				player.rotation.y = rot_y

func _get_unlocked_recipe_ids() -> Array[String]:
	var unlocked_recipes: Array[String] = []
	RecipeUnlockManager.ensure_init()
	for rid in RecipeUnlockManager._unlocked.keys():
		if bool(RecipeUnlockManager._unlocked.get(rid, false)):
			unlocked_recipes.append(String(rid))
	unlocked_recipes.sort()
	return unlocked_recipes

func _serialize_effects(stats: SlimeStats) -> Dictionary:
	var eff_strengths := {}
	if stats != null and stats.effects != null:
		for k in stats.effects._strengths:
			eff_strengths[String(k)] = float(stats.effects._strengths[k])
	return {
		"strengths": eff_strengths,
		"recovery": stats.effects._recovery if (stats != null and stats.effects != null) else 0.0,
		"wet_contact": stats.effects._wet_contact if (stats != null and stats.effects != null) else false,
	}

func _restore_effects(stats: SlimeStats, eff_data: Dictionary) -> void:
	if stats == null or stats.effects == null:
		return
	stats.effects.reset()
	if eff_data.has("strengths") and eff_data["strengths"] is Dictionary:
		var strengths: Dictionary = eff_data["strengths"]
		for k in strengths:
			stats.effects.stack(String(k), float(strengths[k]))
		var rec := float(eff_data.get("recovery", 0.0))
		if rec > 0.0:
			stats.effects.queue_recovery(rec)
		stats.effects._wet_contact = bool(eff_data.get("wet_contact", false))
	else:
		for k in eff_data:
			var val = eff_data[k]
			if val is float or val is int:
				stats.effects.stack(String(k), float(val))

func _serialize_inventory(inv: Inventory) -> Dictionary:
	if inv == null:
		return {}
	var stacks_arr: Array = []
	for inst in inv.stacks:
		if inst != null and inst.count > 0:
			stacks_arr.append(serialize_item_instance(inst))
	var hotbar_arr: Array = []
	for slot in inv.hotbar_slots:
		hotbar_arr.append(serialize_item_instance(slot) if (slot != null and slot.count > 0) else null)
	return {
		"stacks": stacks_arr,
		"hotbar_slots": hotbar_arr,
		"active_hotbar_index": inv.active_hotbar_index,
		"module_exchange": inv.serialize_module_exchange(),
	}

func _deserialize_inventory(inv: Inventory, inv_data: Dictionary) -> void:
	if inv == null:
		return
	inv.reset()
	var stacks_arr: Array = inv_data.get("stacks", [])
	for raw_item in stacks_arr:
		if raw_item is Dictionary:
			var inst := deserialize_item_instance(raw_item)
			if inst != null and inst.count > 0:
				inv.stacks.append(inst)
	var hotbar_arr: Array = inv_data.get("hotbar_slots", [])
	var restored_hotbar: Array[ItemInstance] = []
	if hotbar_arr.is_empty():
		restored_hotbar.append(null)
	else:
		for raw_slot in hotbar_arr:
			if raw_slot is Dictionary:
				restored_hotbar.append(deserialize_item_instance(raw_slot))
			else:
				restored_hotbar.append(null)
	inv.hotbar_slots = restored_hotbar
	inv.active_hotbar_index = clampi(int(inv_data.get("active_hotbar_index", 0)), 0, inv.hotbar_slots.size() - 1)
	inv.restore_module_exchange(inv_data.get("module_exchange"))
	inv.main_hand_changed.emit(inv.main_hand_item)
	inv.inventory_changed.emit()

func _serialize_local_player(player: Node3D, stats: SlimeStats, inv: Inventory) -> Dictionary:
	var pos := _vec3_to_array(player.global_position) if is_instance_valid(player) else [0.0, 0.15, 0.8]
	var rot_y := player.rotation.y if is_instance_valid(player) else 0.0

	var stats_dict := {}
	if stats != null:
		stats_dict = {
			"mass": stats.mass,
			"is_dead": stats.is_dead,
			"in_collapse_zone": stats.in_collapse_zone,
			"effects": _serialize_effects(stats),
		}

	var inv_dict := _serialize_inventory(inv)

	return {
		"position": pos,
		"rotation_y": rot_y,
		"slime_stats": stats_dict,
		"inventory": inv_dict,
	}

func _restore_local_player(game: Node, player_data: Dictionary) -> void:
	var stats: SlimeStats = game.get("slime_stats")
	var inv: Inventory = game.get("inventory")
	var player: Node3D = game.get("player")

	var stats_data: Dictionary = player_data.get("slime_stats", {})
	if stats != null:
		stats.reset()
		var saved_mass := float(stats_data.get("mass", GameConfig.SLIME_INITIAL_MASS))
		stats.set_mass_direct(saved_mass)
		stats.set_in_collapse(bool(stats_data.get("in_collapse_zone", false)))
		var eff_data: Dictionary = stats_data.get("effects", {})
		_restore_effects(stats, eff_data)

	var inv_data: Dictionary = player_data.get("inventory", {})
	_deserialize_inventory(inv, inv_data)

	if is_instance_valid(player):
		var pos := _array_to_vec3(player_data.get("position", [0.0, 0.15, 0.8]))
		if player.has_method("reset_position"):
			player.reset_position(pos)
		else:
			player.global_position = pos
		player.rotation.y = float(player_data.get("rotation_y", 0.0))

func _serialize_world_delta(game: Node, initial_enemy_ids: Dictionary) -> Dictionary:
	var tree: SceneTree = game.get_tree()
	var opened_chests: Array[String] = []
	for node in tree.get_nodes_in_group("world_fixtures"):
		if is_instance_valid(node) and node.has_method("open_chest") and bool(node.get("is_open")):
			opened_chests.append(_pos_key((node as Node3D).global_position))
	opened_chests.sort()

	var repaired_portals: Array[String] = []
	for gate in tree.get_nodes_in_group("portal_ruins"):
		if is_instance_valid(gate) and gate.has_method("is_repaired") and gate.is_repaired():
			repaired_portals.append(_pos_key((gate as Node3D).global_position))
	repaired_portals.sort()

	var mechanisms := {}
	for mech in tree.get_nodes_in_group("ruin_mechanisms"):
		if is_instance_valid(mech) and mech.has_method("fixture_state"):
			var st: int = mech.fixture_state()
			if st != 0:
				var mkey := "%s:%s" % [String(mech.get("kind")), _pos_key((mech as Node3D).global_position)]
				mechanisms[mkey] = st

	var lit_lanterns: Array[String] = []
	for lantern in tree.get_nodes_in_group("waystone_lanterns"):
		if is_instance_valid(lantern) and not lantern.is_queued_for_deletion():
			var is_lit := (lantern.has_method("is_lit") and bool(lantern.call("is_lit"))) or bool(lantern.get_meta("waystone_was_lit", false))
			if is_lit:
				lit_lanterns.append(_pos_key((lantern as Node3D).global_position))
	lit_lanterns.sort()

	var planted_saplings: Array = []
	for sapling in tree.get_nodes_in_group("growing_resources"):
		if is_instance_valid(sapling) and not sapling.is_queued_for_deletion():
			var n3 := sapling as Node3D
			planted_saplings.append({
				"seed_id": String(sapling.get("seed_id")),
				"position": _vec3_to_array(n3.global_position),
				"rotation_y": n3.rotation.y,
				"seconds_to_maturity": float(sapling.get("seconds_to_maturity")),
			})

	var planted_thorns: Array = []
	for rn in tree.get_nodes_in_group("resource_nodes"):
		if rn is ResourceNode and is_instance_valid(rn) and not rn.is_queued_for_deletion():
			var thorn := rn as ResourceNode
			if thorn.is_planted_thorn and thorn.is_harvestable():
				planted_thorns.append({
					"position": _vec3_to_array(thorn.global_position),
					"visual_yaw": thorn.visual_yaw,
					"remaining_yield": thorn.remaining_yield,
					"current_hp": thorn.current_hp,
				})

	var alive_enemies := {}
	for enemy in tree.get_nodes_in_group("network_enemies"):
		if is_instance_valid(enemy) and not enemy.is_queued_for_deletion() and enemy.has_method("enemy_network_id"):
			alive_enemies[String(enemy.enemy_network_id())] = true
	var killed_enemies: Array[String] = []
	for eid in initial_enemy_ids.keys():
		var eid_str := String(eid)
		if not alive_enemies.has(eid_str):
			killed_enemies.append(eid_str)
	killed_enemies.sort()

	# Bottle beetles respawn with a freshly rolled back bottle; remember which
	# ones already shed it so reloading can't duplicate the bottle.
	var dropped_bottle_beetles: Array[String] = []
	for beetle in tree.get_nodes_in_group("bottle_beetles"):
		if is_instance_valid(beetle) and not beetle.is_queued_for_deletion() and beetle.has_method("has_dropped_back_bottle") and beetle.has_dropped_back_bottle():
			dropped_bottle_beetles.append(String(beetle.enemy_network_id()))
	dropped_bottle_beetles.sort()
	var emptied_trees: Array[String] = []
	for tree_prop: HarvestableProp in tree.get_nodes_in_group("backpack_trees"):
		if tree_prop.hanging_backpack == null:
			emptied_trees.append(_pos_key(tree_prop.global_position))
	var issued_tents: Array[String] = []
	var spent_altars: Array[String] = []
	var reserved_altars := {}
	for tent: OldTent in tree.get_nodes_in_group("old_tents"):
		if tent.record_issued:
			issued_tents.append(_pos_key(tent.global_position))
		if tent.is_in_group("spent_altar_tents"):
			spent_altars.append(_pos_key(tent.global_position))
		elif tent.is_in_group("altar_tents"):
			var altar := tent.get_node("ExperimentalAltar")
			if not altar.reserved_by.is_empty():
				reserved_altars[_pos_key(tent.global_position)] = altar.reserved_by

	# Fixed equipment belongs to the generated tent, not the loose item pool.
	# An absent entry in this table means that the station was destroyed.
	var tent_distillers := {}
	for station: PhysicalItem in tree.get_nodes_in_group("derelict_distillers"):
		if not station.is_queued_for_deletion() and not station.is_claimed:
			tent_distillers[_pos_key(station.global_position)] = _encode_physical_item(station, false)
	var saved_items := _serialize_physical_items(game)
	var world_ctrl: WorldController = game.get("world_controller")

	return {
		"outer_resources": world_ctrl.outer_resource_delta() if world_ctrl != null else {},
		"opened_chests": opened_chests,
		"emptied_trees": emptied_trees,
		"issued_tents": issued_tents,
		"spent_altars": spent_altars,
		"reserved_altars": reserved_altars,
		"repaired_portals": repaired_portals,
		"ruin_mechanisms": mechanisms,
		"lit_lanterns": lit_lanterns,
		"springs": Spring.capture_all(tree),
		"planted_saplings": planted_saplings,
		"planted_thorns": planted_thorns,
		"killed_enemies": killed_enemies,
		"dropped_bottle_beetles": dropped_bottle_beetles,
		"physical_items": saved_items,
		"tent_distillers": tent_distillers,
	}

func _serialize_physical_items(game: Node) -> Array:
	var tree: SceneTree = game.get_tree()
	var persistent_cargo: Node3D = game.get("persistent_cargo")
	var cargo_tracker: CargoTracker = game.get("cargo_tracker")
	var player: Node3D = game.get("player")
	var player_pos := player.global_position if is_instance_valid(player) else Vector3.ZERO
	var ship_pos := cargo_tracker.ship_center if cargo_tracker != null else Vector3.ZERO

	var priority_items: Array = []
	var loose_candidates: Array = []

	for node in tree.get_nodes_in_group("physical_items"):
		if not (node is PhysicalItem):
			continue
		var pi := node as PhysicalItem
		if not is_instance_valid(pi) or pi.is_queued_for_deletion() or pi.is_claimed or pi.count <= 0:
			continue
		if pi.is_in_group("derelict_distillers"):
			continue
		var in_cargo := (pi.get_parent() == persistent_cargo) or (cargo_tracker != null and cargo_tracker.is_aabb_fully_inside(pi.get_world_aabb()))
		var def := pi.get_def()
		var is_station := def != null and (def.station_tier > 0 or def.is_brewing_station or def.is_distiller_station)
		if in_cargo or is_station or pi.is_in_group("tent_supplies") or pi.item_id in ["old_electronic_record", "old_backpack"]:
			priority_items.append(_encode_physical_item(pi, in_cargo))
			continue
		# Skip untouched world-generated ground pebbles so we don't bloat or duplicate them
		if pi.name.begins_with("GroundPebble_"):
			continue
		var dist_player := pi.global_position.distance_to(player_pos)
		var dist_ship := pi.global_position.distance_to(ship_pos)
		var min_dist := minf(dist_player, dist_ship)
		if min_dist <= LOOSE_ITEM_RADIUS:
			loose_candidates.append({"dist": min_dist, "data": _encode_physical_item(pi, false)})

	loose_candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["dist"]) < float(b["dist"])
	)
	var limit := mini(loose_candidates.size(), MAX_LOOSE_ITEMS)
	for i in range(limit):
		priority_items.append(loose_candidates[i]["data"])
	return priority_items

func _encode_physical_item(pi: PhysicalItem, in_cargo: bool) -> Dictionary:
	var data := {
		"item": serialize_item_instance(pi.to_item_instance()),
		"position": _vec3_to_array(pi.global_position),
		"rotation": _vec3_to_array(pi.rotation),
		"in_cargo": in_cargo,
		"brewing_wear_applied": pi.brewing_wear_applied,
	}
	if pi.is_in_group("tent_supplies"):
		data["tent_supply"] = true
	if pi.is_in_group("derelict_distillers"):
		data["repaired"] = not pi.needs_distiller_repair()
	if pi.distiller_liquid != null:
		data["distiller_liquid"] = serialize_item_instance(pi.distiller_liquid)
	if pi.distiller_fuel != null:
		data["distiller_fuel"] = serialize_item_instance(pi.distiller_fuel)
	return data

func _restore_world_delta(game: Node, delta: Dictionary) -> void:
	if delta.is_empty():
		return
	var tree: SceneTree = game.get_tree()
	var world_ctrl: WorldController = game.get("world_controller")

	Spring.restore_all(tree, delta.get("springs", {}))
	if world_ctrl != null:
		world_ctrl.restore_outer_resources(delta.get("outer_resources", {}))
	for tree_prop: HarvestableProp in tree.get_nodes_in_group("backpack_trees"):
		if _pos_key(tree_prop.global_position) in delta.get("emptied_trees", []):
			tree_prop.release_backpack(false)
	for tent: OldTent in tree.get_nodes_in_group("old_tents"):
		var key := _pos_key(tent.global_position)
		tent.record_issued = key in delta.get("issued_tents", [])
		if tent.is_in_group("altar_tents"):
			var altar := tent.get_node("ExperimentalAltar")
			if key in delta.get("spent_altars", []):
				altar.consume(false)
			else:
				altar.reserved_by = delta.get("reserved_altars", {}).get(key, "")

	# 1. Opened chests
	var opened_set := {}
	for key in delta.get("opened_chests", []):
		opened_set[String(key)] = true
	if not opened_set.is_empty():
		for node in tree.get_nodes_in_group("world_fixtures"):
			if is_instance_valid(node) and node.has_method("open_chest"):
				var pkey := _pos_key((node as Node3D).global_position)
				if opened_set.has(pkey):
					if node.has_method("restore_opened_state"):
						node.restore_opened_state()
					else:
						node.open_chest(false, 0)

	# 2. Repaired portals
	var portal_set := {}
	for key in delta.get("repaired_portals", []):
		portal_set[String(key)] = true
	if not portal_set.is_empty():
		for gate in tree.get_nodes_in_group("portal_ruins"):
			if is_instance_valid(gate) and gate.has_method("apply_repaired"):
				var pkey := _pos_key((gate as Node3D).global_position)
				if portal_set.has(pkey):
					gate.apply_repaired(false)

	# 3. Ruin mechanisms
	var mech_map: Dictionary = delta.get("ruin_mechanisms", {})
	if not mech_map.is_empty():
		for mech in tree.get_nodes_in_group("ruin_mechanisms"):
			if is_instance_valid(mech) and mech.has_method("apply_fixture_state"):
				var mkey := "%s:%s" % [String(mech.get("kind")), _pos_key((mech as Node3D).global_position)]
				if mech_map.has(mkey):
					mech.apply_fixture_state(int(mech_map[mkey]), false)

	# 3b. Lit waystone lanterns
	var lantern_set := {}
	for key in delta.get("lit_lanterns", []):
		lantern_set[String(key)] = true
	if not lantern_set.is_empty():
		for lantern in tree.get_nodes_in_group("waystone_lanterns"):
			if is_instance_valid(lantern) and not lantern.is_queued_for_deletion():
				var lkey := _pos_key((lantern as Node3D).global_position)
				if lantern_set.has(lkey):
					lantern.set_meta("waystone_was_lit", true)
					if lantern.has_method("set_lit_state_silent"):
						lantern.call("set_lit_state_silent", true)

	# 4. Planted saplings
	var saplings: Array = delta.get("planted_saplings", [])
	if world_ctrl != null:
		for raw_sap in saplings:
			if not (raw_sap is Dictionary):
				continue
			var seed_id := String(raw_sap.get("seed_id", "perfect_seed"))
			var scene: PackedScene = PLANT_SCENES.get(seed_id, PLANT_SCENES["perfect_seed"])
			var pos := _array_to_vec3(raw_sap.get("position", [0.0, 0.0, 0.0]))
			var spawned := world_ctrl.spawn_placed_fixture(scene, pos)
			if spawned != null:
				spawned.rotation.y = float(raw_sap.get("rotation_y", 0.0))
				spawned.set("seconds_to_maturity", maxf(0.1, float(raw_sap.get("seconds_to_maturity", 600.0))))

	# 4b. Mature planted thorns
	var raw_thorns: Array = delta.get("planted_thorns", [])
	if world_ctrl != null and not raw_thorns.is_empty():
		var props_parent: Node3D = world_ctrl._current_world_node.get_node_or_null("Props") as Node3D if world_ctrl._current_world_node != null else null
		if props_parent != null:
			for raw_t in raw_thorns:
				if not (raw_t is Dictionary):
					continue
				var thorns := ResourceNode.new()
				thorns.name = "PlantedThorns"
				thorns.item_id = "mat_fiber"
				thorns.is_planted_thorn = true
				var pos := _array_to_vec3(raw_t.get("position", [0.0, 0.0, 0.0]))
				thorns.position = props_parent.to_local(pos)
				thorns.set_visual_yaw(float(raw_t.get("visual_yaw", 0.0)))
				props_parent.add_child(thorns, true)
				if raw_t.has("remaining_yield"):
					thorns.remaining_yield = maxi(1, int(raw_t.get("remaining_yield", thorns.max_yield)))
				if raw_t.has("current_hp"):
					thorns.current_hp = clampf(float(raw_t.get("current_hp", thorns.max_hp)), 1.0, thorns.max_hp)
				thorns.notify_navigation_changed()

	# 5. Killed enemies
	var killed_set := {}
	for eid in delta.get("killed_enemies", []):
		killed_set[String(eid)] = true
	if not killed_set.is_empty():
		for enemy in tree.get_nodes_in_group("network_enemies"):
			if is_instance_valid(enemy) and enemy.has_method("enemy_network_id"):
				if killed_set.has(String(enemy.enemy_network_id())):
					enemy.queue_free()
	var dropped_bottles := {}
	for eid in delta.get("dropped_bottle_beetles", []):
		dropped_bottles[String(eid)] = true
	if not dropped_bottles.is_empty():
		for beetle in tree.get_nodes_in_group("bottle_beetles"):
			if is_instance_valid(beetle) and beetle.has_method("mark_back_bottle_dropped") and dropped_bottles.has(String(beetle.enemy_network_id())):
				beetle.mark_back_bottle_dropped()

	if delta.get("tent_distillers") is Dictionary:
		for station in tree.get_nodes_in_group("derelict_distillers"):
			var entry: Dictionary = delta.tent_distillers.get(_pos_key(station.global_position), {})
			if entry.is_empty():
				station.queue_free()
				continue
			station.restore_condition(bool(entry.get("repaired", false)))
			station.durability = float(entry.item.durability)
			restore_distiller_slots(station, entry)

	# 6. Physical items (cargo, stations, loose world items)
	var persistent_cargo: Node3D = game.get("persistent_cargo")
	if persistent_cargo != null:
		for c in persistent_cargo.get_children():
			c.queue_free()
	var world_items_parent: Node3D = world_ctrl.get_world_items_parent() if world_ctrl != null else null
	if world_items_parent != null:
		for c in world_items_parent.get_children():
			# Saves from before furnished tents have no snapshot of their loose supplies.
			if c.is_in_group("tent_supplies") and not delta.has("tent_distillers"):
				continue
			if c is PhysicalItem and not c.name.begins_with("GroundPebble_"):
				c.queue_free()

	var saved_items: Array = delta.get("physical_items", [])
	for raw_entry in saved_items:
		if not (raw_entry is Dictionary):
			continue
		var item_dict: Dictionary = raw_entry.get("item", {})
		var inst := deserialize_item_instance(item_dict)
		if inst == null or inst.count <= 0:
			continue
		var in_cargo := bool(raw_entry.get("in_cargo", false))
		var target_parent := persistent_cargo if (in_cargo and persistent_cargo != null) else world_items_parent
		if target_parent == null:
			continue
		var pi := PhysicalItem.new()
		target_parent.add_child(pi)
		pi.setup_from_instance(inst)
		if raw_entry.get("tent_supply", false):
			pi.add_to_group("tent_supplies")
		pi.brewing_wear_applied = float(raw_entry.get("brewing_wear_applied", 0.0))
		if pi.get_def().is_distiller_station:
			restore_distiller_slots(pi, raw_entry)
		pi.global_position = _array_to_vec3(raw_entry.get("position", [0.0, 0.3, 0.0]))
		pi.rotation = _array_to_vec3(raw_entry.get("rotation", [0.0, 0.0, 0.0]))

static func restore_distiller_slots(station: PhysicalItem, data: Dictionary) -> void:
	station.set_distiller_liquid(deserialize_item_instance(data.get("distiller_liquid", {})))
	station.set_distiller_fuel(deserialize_item_instance(data.get("distiller_fuel", {})))

func serialize_exploration_map(map_node: Node) -> Dictionary:
	return _serialize_exploration_map(map_node)

func restore_exploration_map(map_node: Node, world_ctrl: WorldController, map_data: Dictionary) -> void:
	_restore_exploration_map(map_node, world_ctrl, map_data)

func _serialize_exploration_map(map_node: Node) -> Dictionary:
	if map_node == null:
		return {}
	var chart: Image = map_node.get("_chart")
	if chart == null:
		return {}
	var res: int = chart.get_width()
	if res <= 0 or res != chart.get_height():
		return {}
	var byte_count := (res * res + 7) >> 3
	var mask := PackedByteArray()
	mask.resize(byte_count)
	mask.fill(0)
	var explored := 0
	for y in range(res):
		var row_offset := y * res
		for x in range(res):
			if chart.get_pixel(x, y).a > 0.0:
				var idx := row_offset + x
				mask[idx >> 3] |= (1 << (idx & 7))
				explored += 1
	var notes: Array = map_node.serialize_notes() if map_node.has_method("serialize_notes") else []
	if explored == 0:
		return {"resolution": res, "explored_count": 0, "mask_b64": "", "notes": notes}
	var compressed := mask.compress(FileAccess.COMPRESSION_DEFLATE)
	return {
		"resolution": res,
		"explored_count": explored,
		"notes": notes,
		"raw_bytes": byte_count,
		"mask_b64": Marshalls.raw_to_base64(compressed),
	}

func _restore_exploration_map(map_node: Node, world_ctrl: WorldController, map_data: Dictionary) -> void:
	if map_node == null or world_ctrl == null or map_data.is_empty():
		return
	if map_node.has_method("restore_notes"):
		map_node.restore_notes(map_data.get("notes", []))
	var b64 := String(map_data.get("mask_b64", ""))
	if b64.is_empty():
		return
	var chart: Image = map_node.get("_chart")
	var world_def: WorldDefinition = map_node.get("_world_def")
	var land_mask: PackedByteArray = map_node.get("_land_mask")
	if chart == null or world_def == null:
		return
	var res: int = chart.get_width()
	if res != int(map_data.get("resolution", 0)):
		return
	var raw_bytes := int(map_data.get("raw_bytes", (res * res + 7) >> 3))
	var compressed := Marshalls.base64_to_raw(b64)
	if compressed.is_empty():
		return
	var mask := compressed.decompress(raw_bytes, FileAccess.COMPRESSION_DEFLATE)
	if mask.size() < raw_bytes:
		return
	var meters_per_cell := world_def.size_m / float(res)
	var half_res := 0.5 * float(res)
	var explored := 0
	for y in range(res):
		var row_offset := y * res
		for x in range(res):
			var idx := row_offset + x
			if (mask[idx >> 3] & (1 << (idx & 7))) == 0:
				continue
			if land_mask.size() == res * res and land_mask[idx] == 0:
				continue
			var at_x := (float(x) + 0.5 - half_res) * meters_per_cell
			var at_z := (float(y) + 0.5 - half_res) * meters_per_cell
			chart.set_pixel(x, y, world_ctrl.get_map_color_at(Vector3(at_x, 0.0, at_z)))
			explored += 1
	map_node.set("_explored_count", explored)
	map_node.set("_dirty", true)

static func serialize_item_instance(inst: ItemInstance) -> Dictionary:
	if inst == null:
		return {}
	return {
		"item_id": inst.item_id,
		"count": inst.count,
		"durability": inst.durability,
		"contents": inst.contents.duplicate(true),
		"states": inst.states.duplicate(true),
		"surface_channels": inst.surface_channels.duplicate(true),
	}

static func deserialize_item_instance(data: Dictionary) -> ItemInstance:
	if data.is_empty():
		return null
	var iid := String(data.get("item_id", ""))
	if iid.is_empty() or ItemDatabase.get_item(iid) == null:
		return null
	var cnt := int(data.get("count", 1))
	var dur := float(data.get("durability", 100.0))
	var contents_raw = data.get("contents", {})
	var states_raw = data.get("states", {})
	var surface_raw = data.get("surface_channels", {})
	var contents: Dictionary = contents_raw if contents_raw is Dictionary else {}
	var states: Dictionary = states_raw if states_raw is Dictionary else {}
	var surface: Dictionary = surface_raw if surface_raw is Dictionary else {}
	return ItemInstance.new(iid, cnt, dur, contents, states, surface)

static func _vec3_to_array(v: Vector3) -> Array:
	return [v.x, v.y, v.z]

static func _array_to_vec3(arr: Variant) -> Vector3:
	if arr is Array and arr.size() >= 3:
		return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	return Vector3.ZERO

static func _pos_key(pos: Vector3) -> String:
	return "%d,%d,%d" % [roundi(pos.x * 10.0), roundi(pos.y * 10.0), roundi(pos.z * 10.0)]

static func _write_json_atomic(dir_path: String, filename: String, data: Dictionary) -> Error:
	var abs_dir := ProjectSettings.globalize_path(dir_path)
	var mk_err := DirAccess.make_dir_recursive_absolute(abs_dir)
	if mk_err != OK:
		return mk_err
	var final_path := abs_dir.path_join(filename)
	var tmp_path := final_path + ".tmp"
	var file := FileAccess.open(tmp_path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(data, "\t"))
	file.flush()
	file.close()
	var ren_err := DirAccess.rename_absolute(tmp_path, final_path)
	if ren_err != OK:
		DirAccess.remove_absolute(tmp_path)
		return ren_err
	return OK

static func _read_json_dict(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var text := file.get_as_text()
	file.close()
	var parsed = JSON.parse_string(text)
	return parsed if parsed is Dictionary else {}
