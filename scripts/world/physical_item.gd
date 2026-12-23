class_name PhysicalItem
extends RigidBody3D

const BREWING_MIX := preload("res://scripts/data/mixture.gd")
const CrackedVial := preload("res://scripts/data/cracked_vial.gd")
const Dissolve := preload("res://scripts/visual/loot_dissolve.gd")

signal durability_destroyed(item_id: String, count: int)

const WaterPhysics := preload("res://scripts/world/water_physics.gd")
const WorldHPBar := preload("res://scripts/visual/world_hp_bar.gd")
const PUSHABLE_CARGO_LAYER := 8
const DISTILL_FUEL_RATE := 0.25 # fuel units consumed per second while active
const DISTILL_LIQUID_PER_FUEL := 0.5 # 1.0 unit fuel distills 0.5 unit liquid
const DISTILL_STATION_WEAR_PER_FUEL := 1.0


var item_id: String = ""
var count: int = 1
var durability: float = 100.0
var brewing_wear_applied := 0.0
var contents: Dictionary = {}
var states: Dictionary = {}
var surface_channels: Dictionary = {}
var distiller_liquid: ItemInstance = null
var distiller_fuel: ItemInstance = null
# Only slot exchanges change this token. Heating must not invalidate a click in flight.
var distiller_revision := 0
var is_claimed: bool = false
var gravity_motion := AlchemicalForces.GravityMotion.new()
var _gravity_strength := 0.0
var network_item_id := 0
var loot_owner_peer := 0

var _mesh_instance: MeshInstance3D
var _relative_water_density := 1.0
var _collision_shape: CollisionShape3D
var _visual_root: Node3D
var _hp_bar_mesh: MeshInstance3D = null
var _hp_bar_mat: ShaderMaterial = null
var _base_half_extents: Vector3 = Vector3(0.2, 0.2, 0.2)
var _vis_base_local_pos: Vector3 = Vector3.ZERO
var _dirt_visual_offset: float = 0.0
var _world_ctrl_cache: WorldController = null
var _was_in_water := false
var _water_state_ready := false
var _crack_stage_built := -1

static var _hp_bar_shader: Shader = null

const HP_BAR_FILL_COLOR := WorldHPBar.FILL_COLOR
const HP_BAR_TRACK_COLOR := WorldHPBar.TRACK_COLOR
const HP_BAR_SHADOW_COLOR := WorldHPBar.SHADOW_COLOR

func setup_from_instance(inst: ItemInstance) -> void:
	item_id = inst.item_id
	count = inst.count
	durability = inst.durability
	contents = inst.contents.duplicate(true)
	states = inst.states.duplicate(true)
	surface_channels = inst.surface_channels.duplicate(true)
	# A cracked vial's countdown starts when it reaches the world (no-op if running).
	CrackedVial.ensure_timer(item_id, states)
	_sync_state_group()
	_build_visuals_and_physics()

func setup_raw(p_item_id: String, p_count: int, p_durability: float = 100.0) -> void:
	item_id = p_item_id
	count = maxi(p_count, 1)
	durability = clampf(p_durability, 0.0, 100.0)
	contents = {}
	states = {}
	surface_channels = {}
	CrackedVial.ensure_timer(item_id, states)
	_sync_state_group()
	_build_visuals_and_physics()

func to_item_instance() -> ItemInstance:
	return ItemInstance.new(item_id, count, durability, contents, states, surface_channels)

func place_at_visual_transform(xform: Transform3D) -> void:
	global_transform = xform.orthonormalized().translated_local(-_vis_base_local_pos)

func has_instance_data() -> bool:
	return not contents.is_empty() or not states.is_empty() or not surface_channels.is_empty()

func _sync_state_group() -> void:
	var timed := not states.is_empty() or CrackedVial.is_cracked_id(item_id) \
			or _vessel_has_timer(distiller_liquid) or _vessel_has_timer(distiller_fuel)
	if not timed:
		if is_in_group("timed_item_states"):
			remove_from_group("timed_item_states")
	elif not is_in_group("timed_item_states"):
		add_to_group("timed_item_states")

static func _vessel_has_timer(vessel: ItemInstance) -> bool:
	return vessel != null and (not vessel.states.is_empty() or vessel.is_cracked_vial())

func advance_states(dt: float) -> void:
	if network_item_id > 0 and not multiplayer.is_server():
		# Replicas get their states from the host; only keep the cracks in sync.
		_refresh_crack_overlay()
		return
	if not is_claimed:
		var events: Array = []
		var tick := CrackedVial.advance_item_states(item_id, states, dt, events)
		if tick == CrackedVial.TICK_SHATTERED:
			_shatter_cracked_vial()
			return
		if tick != CrackedVial.TICK_NONE:
			_refresh_crack_overlay()
			if not events.is_empty():
				refresh_mass_and_buoyancy()
		_advance_distiller_vessels(dt, events)
		for event in events:
			_play_shatter_fx(event.get("liquid_color", CrackedVial.GLASS_TINT), float(event.get("units", 0.0)))
	_sync_state_group()

func _advance_distiller_vessels(dt: float, events: Array) -> void:
	if _vessel_has_timer(distiller_liquid):
		distiller_liquid.advance_states(dt, events)
		if distiller_liquid.is_shattered():
			set_distiller_liquid(null)
	if _vessel_has_timer(distiller_fuel):
		distiller_fuel.advance_states(dt, events)
		if distiller_fuel.is_shattered():
			set_distiller_fuel(null)

# Host/offline: the cracked vial breaks where it lies and takes its liquid with it.
func _shatter_cracked_vial() -> void:
	var event := CrackedVial.make_event(item_id, contents, "world")
	is_claimed = true
	contents.clear()
	states.clear()
	_play_shatter_fx(event.liquid_color, float(event.units))
	queue_free()

func _play_shatter_fx(tint: Color, units: float) -> void:
	if is_inside_tree():
		CrackedVial.play_shatter_fx(get_tree(), global_position + Vector3.UP * 0.1, tint, units)

# Co-op replicas: the host removes an expired vial; show the burst locally too.
func notify_replica_removed() -> void:
	if CrackedVial.is_cracked_id(item_id) and CrackedVial.get_remaining(states) <= 2.5:
		_play_shatter_fx(CrackedVial.liquid_color(to_item_instance()), BREWING_MIX.total(contents))

func get_crack_stage_visual() -> int:
	return _crack_stage_built

func _refresh_crack_overlay() -> void:
	if not CrackedVial.is_cracked_id(item_id) or _visual_root == null or not is_instance_valid(_visual_root):
		return
	var stage := CrackedVial.get_stage(states)
	if stage == _crack_stage_built:
		return
	_crack_stage_built = stage
	ItemMeshBuilder.apply_crack_overlay(_visual_root, stage)

func get_def() -> ItemDefinition:
	return ItemDatabase.get_item(item_id)

func get_total_mass() -> float:
	var definition := get_def()
	var total := definition.mass_kg * count if definition != null else 0.0
	total += ItemInstance.substance_mass(contents)
	for parts in surface_channels.values():
		total += ItemInstance.substance_mass(parts)
	return total

func get_total_volume() -> float:
	var def := get_def()
	return (def.volume_units * float(count)) if def != null else 0.5

func get_world_aabb() -> AABB:
	var half := _base_half_extents
	if _collision_shape != null and _collision_shape.shape is BoxShape3D:
		return _collision_shape.global_transform * AABB(-half, half * 2.0)
	return AABB(global_position - half, half * 2.0)

func update_count(new_count: int) -> void:
	count = new_count
	if count <= 0:
		is_claimed = true
		queue_free()
		return
	_refresh_scale_and_mass()

func dissolve_backpack() -> void:
	if item_id != "old_backpack" or not is_inside_tree() or not is_instance_valid(_visual_root):
		return
	var pack := _visual_root.find_child("Satchel", true, false) as MeshInstance3D
	if pack == null or not pack.visible:
		return
	Dissolve.play(pack, get_parent(), Dissolve.WARM_RIM, Color("#ad9065"))
	if network_item_id > 0 and multiplayer.is_server():
		get_tree().call_group("shared_items", "on_backpack_destroyed", network_item_id)

func apply_durability_decay(amount: float) -> void:
	if is_claimed or amount <= 0.0 or (network_item_id > 0 and not multiplayer.is_server()):
		return
	durability = maxf(0.0, durability - amount)
	_update_hp_bar_visual()
	if durability <= 0.001:
		_drop_distiller_vessels()
		if item_id == "old_backpack":
			dissolve_backpack()
		is_claimed = true
		durability_destroyed.emit(item_id, count)
		queue_free()

func apply_brewing_update(new_contents: Dictionary, wear: float, preserve_on_break: bool = false) -> void:
	if contents != new_contents:
		contents = new_contents.duplicate(true)
		refresh_mass_and_buoyancy()
	brewing_wear_applied += wear
	if preserve_on_break and wear > 0.0 and durability - wear <= 0.001:
		var drop_height := 0.6
		while BREWING_MIX.total(contents) > 0.0:
			var recovered := ItemInstance.new("wood_bowl")
			recovered.contents = BREWING_MIX.take(contents, recovered.get_container_capacity())
			var bowl := PhysicalItem.new()
			get_parent().add_child(bowl)
			bowl.setup_from_instance(recovered)
			bowl.global_position = global_position + Vector3(0, drop_height, 0)
			drop_height += 0.4
			get_tree().call_group("shared_items", "register_local_drop", bowl)
	consume_craft_durability(wear)

func consume_craft_durability(amount: float) -> bool:
	if network_item_id > 0 and not multiplayer.is_server():
		get_tree().call_group("shared_items", "request_station_wear", self)
		return false
	if is_claimed or amount <= 0.0:
		return false
	durability = maxf(0.0, durability - amount)
	_update_hp_bar_visual()
	if durability <= 0.001:
		_drop_distiller_vessels()
		_spawn_break_debris()
		is_claimed = true
		durability_destroyed.emit(item_id, count)
		queue_free()
		return true
	return false

static func is_pure_fuel_vessel(inst: ItemInstance) -> bool:
	if inst == null or inst.durability <= 0.001:
		return false
	var def := inst.get_def()
	if def == null or not def.is_container or def.is_chargeable_weapon():
		return false
	return inst.is_warp_fuel()

static func is_distillable_vessel(inst: ItemInstance) -> bool:
	if inst == null or inst.durability <= 0.001:
		return false
	var def := inst.get_def()
	if def == null or not def.is_container or def.is_chargeable_weapon():
		return false
	return inst.get_contents_total_units() > ItemInstance.MIN_DISTILL_UNITS + 0.0001

func get_distiller_liquid() -> ItemInstance:
	return distiller_liquid

func get_distiller_fuel() -> ItemInstance:
	return distiller_fuel

func needs_distiller_repair() -> bool:
	return false

func set_distiller_liquid(inst: ItemInstance) -> void:
	if needs_distiller_repair():
		return
	distiller_liquid = inst
	_refresh_gravity_strength()
	distiller_revision += 1
	_sync_state_group()

func set_distiller_fuel(inst: ItemInstance) -> void:
	if needs_distiller_repair():
		return
	distiller_fuel = inst
	distiller_revision += 1
	_sync_state_group()

func is_distilling() -> bool:
	var def := get_def()
	if def == null or not def.is_distiller_station or needs_distiller_repair() or is_claimed or durability <= 0.001:
		return false
	return is_pure_fuel_vessel(distiller_fuel) and is_distillable_vessel(distiller_liquid)

func step_distillation(dt: float) -> bool:
	if network_item_id > 0 and not multiplayer.is_server():
		return false
	if dt <= 0.0 or not is_finite(dt) or not is_distilling():
		return false
	var max_fuel_step := DISTILL_FUEL_RATE * dt
	var avail_fuel := distiller_fuel.get_contents_total_units()
	var avail_evap := maxf(0.0, distiller_liquid.get_contents_total_units() - ItemInstance.MIN_DISTILL_UNITS)
	var max_fuel_for_evap := avail_evap / DISTILL_LIQUID_PER_FUEL
	var fuel_used := minf(max_fuel_step, minf(avail_fuel, max_fuel_for_evap))
	if fuel_used <= 0.000001:
		return false
	distiller_fuel.take_sample(fuel_used)
	distiller_liquid.distill_evaporate(fuel_used * DISTILL_LIQUID_PER_FUEL)
	if _gravity_strength > 0.0:
		_refresh_gravity_strength()
	consume_craft_durability(fuel_used * DISTILL_STATION_WEAR_PER_FUEL)
	return true

func get_distill_status_snapshot() -> Dictionary:
	var liq_units := distiller_liquid.get_contents_total_units() if distiller_liquid != null else 0.0
	var liq_cap := distiller_liquid.get_container_capacity() if distiller_liquid != null else 0.0
	var fuel_units := distiller_fuel.get_contents_total_units() if is_pure_fuel_vessel(distiller_fuel) else 0.0
	var fuel_cap := distiller_fuel.get_container_capacity() if distiller_fuel != null else 0.0
	var unit_eff := distiller_liquid.get_contents_unit_effects() if distiller_liquid != null else {}
	var liq_color := Color(0.35, 0.72, 0.86, 1.0)
	if distiller_liquid != null and liq_units > 0.0:
		var pal := LiquidNamer.get_visual_palette(unit_eff)
		liq_color = pal.get("primary", liq_color)
		liq_color.a = 1.0
	return {
		"active": is_distilling(),
		"liquid_units": liq_units,
		"liquid_cap": liq_cap,
		"fuel_units": fuel_units,
		"fuel_cap": fuel_cap,
		"durability": durability,
		"unit_effects": unit_eff,
		"liquid_color": liq_color,
		"at_min_volume": distiller_liquid != null and liq_units <= ItemInstance.MIN_DISTILL_UNITS + 0.001,
	}

func _drop_distiller_vessels() -> void:
	if get_parent() == null:
		distiller_liquid = null
		distiller_fuel = null
		return
	var drop_parent := get_parent()
	var fixed := is_in_group("derelict_distillers")
	if fixed:
		var world := _get_world_controller()
		if world != null and world.get_world_items_parent() != null:
			drop_parent = world.get_world_items_parent()
	var offset_x := -0.25
	for vessel in [distiller_liquid, distiller_fuel]:
		if vessel == null:
			continue
		var drop := PhysicalItem.new()
		drop_parent.add_child(drop)
		drop.setup_from_instance(vessel)
		if fixed:
			drop.add_to_group("tent_supplies")
		drop.global_position = global_position + Vector3(offset_x, 0.65, 0.0)
		offset_x += 0.5
		if is_inside_tree():
			get_tree().call_group("shared_items", "register_local_drop", drop)
	distiller_liquid = null
	distiller_fuel = null

func _update_hp_bar_visual() -> void:
	if _hp_bar_mesh == null or not is_instance_valid(_hp_bar_mesh):
		return
	_hp_bar_mesh.visible = durability < 99.9 and durability > 0.001
	if _hp_bar_mat != null:
		_hp_bar_mat.set_shader_parameter("ratio", clampf(durability / 100.0, 0.0, 1.0))

func _build_hp_bar() -> void:
	var bar := WorldHPBar.attach(self, Vector3(0.0, _base_half_extents.y * 2.0 + 0.45, 0.0))
	_hp_bar_mesh = bar.mesh
	_hp_bar_mat = bar.material
	_hp_bar_mat.set_shader_parameter("ratio", clampf(durability / 100.0, 0.0, 1.0))
	_hp_bar_mesh.visible = durability < 99.9

func _spawn_break_debris() -> void:
	var parent := get_parent()
	if parent == null or not is_inside_tree():
		return
	var def := get_def()
	var base_col := def.color if def != null else Color(0.58, 0.42, 0.28)
	var origin := global_position + Vector3(0.0, _base_half_extents.y, 0.0)
	for i in range(10):
		var chunk := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(
			randf_range(0.09, 0.22),
			randf_range(0.06, 0.14),
			randf_range(0.09, 0.22)
		)
		chunk.mesh = bm
		var cmat := StandardMaterial3D.new()
		cmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		cmat.albedo_color = base_col.lightened(randf_range(-0.15, 0.15))
		cmat.roughness = 0.85
		chunk.material_override = cmat
		parent.add_child(chunk)
		chunk.global_position = origin + Vector3(
			randf_range(-0.25, 0.25),
			randf_range(-0.1, 0.25),
			randf_range(-0.25, 0.25)
		)
		chunk.rotation = Vector3(randf_range(0.0, TAU), randf_range(0.0, TAU), randf_range(0.0, TAU))
		var ang := (float(i) / 10.0) * TAU + randf_range(-0.25, 0.25)
		var dist := randf_range(0.85, 1.85)
		var end_pos := origin + Vector3(cos(ang) * dist, randf_range(0.25, 1.05), sin(ang) * dist)
		var end_rot := chunk.rotation + Vector3(randf_range(-6.0, 6.0), randf_range(-6.0, 6.0), randf_range(-6.0, 6.0))
		var dur := randf_range(0.42, 0.65)
		var tw := chunk.create_tween()
		tw.set_parallel(true)
		tw.tween_property(chunk, "global_position", end_pos, dur).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.tween_property(chunk, "rotation", end_rot, dur)
		tw.tween_property(chunk, "scale", Vector3.ONE * 0.15, dur).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_property(cmat, "albedo_color:a", 0.0, dur).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.chain().tween_callback(chunk.queue_free)

func get_interact_prompt() -> String:
	if item_id == "old_backpack":
		return "打开旧背包"
	var def := get_def()
	var nm := def.display_name if def != null else item_id
	if def != null and not def.can_pick_up:
		if def.station_tier > 0 or def.is_brewing_station or def.is_distiller_station:
			return "使用 %s" % nm
		return "%s（不可拾取）" % nm
	return "拾取 %s ×%d" % [nm, count]

func get_hover_info(detailed: bool) -> Dictionary:
	var def := get_def()
	var title := def.display_name if def != null else item_id
	var accent := def.color if def != null else Color.WHITE
	var condition := def.get_durability_label() if def != null else "耐久"
	var prompt := "左键吸收"
	if def != null and not def.can_pick_up:
		prompt = "左键制作（不可拾取）" if def.station_tier > 0 else "不可拾取"
		if item_id == "old_backpack":
			prompt = "左键打开"
		elif def.is_brewing_station:
			prompt = "左键炼药（不可拾取）"
		elif def.is_distiller_station:
			prompt = "左键蒸馏 · 蒸馏中" if is_distilling() else "左键蒸馏（不可拾取）"
	elif count > 1:
		title += " ×%d" % count

	var chargeable := def != null and def.is_chargeable_weapon()
	var container := to_item_instance() if def != null and (def.is_container or chargeable or def.is_wand()) else null
	if not detailed:
		var body := "%s · %s %d%%" % [prompt, condition, roundi(durability)]
		if container != null:
			var summary := container.get_contents_summary(false)
			body += " · " + ("充能 %s" % summary if chargeable else "盛装 %s" % summary)
			if container.is_cracked_vial():
				body += " · %s 后碎裂" % CrackedVial.short_status(states)
		var info := {"title": title, "body": body, "accent": accent}
		if container != null:
			container.add_hover_summary(info)
		elif def != null:
			info.summary = def.description
		return info

	var lines := PackedStringArray([prompt, "%s %.1f%%" % [condition, durability]])
	if def != null:
		lines.append_array(ItemInstance.get_inspection_weights(def, count, get_total_mass(), ItemInstance.substance_mass(contents)))
		if container != null:
			lines.append(container.get_inspection_contents())
			var mix_props := container.get_inspection_mixture_properties()
			if not mix_props.is_empty():
				lines.append(mix_props)
			if not chargeable and not def.is_wand():
				var effects := container.get_inspection_drink(ItemInstance.BACKPACK_DRINK_UNITS)
				if not effects.is_empty():
					lines.append("收入背包后 · " + effects)
		lines.append_array(def.get_inspection_properties())
		if not def.description.is_empty():
			lines.append(def.description)
	return {"title": title, "body": "\n".join(lines), "accent": accent}

func _build_visuals_and_physics() -> void:
	add_to_group("physical_items")
	add_to_group("interactables")
	collision_layer = (1 << 3) | (1 << 4)
	collision_mask = (1 << 0) | (1 << 1) | (1 << 2) | (1 << 3)
	can_sleep = true
	linear_damp = 0.6
	angular_damp = 1.2
	continuous_cd = true
	custom_integrator = true

	var mat := PhysicsMaterial.new()
	mat.friction = 0.75
	mat.bounce = 0.12
	physics_material_override = mat

	_mesh_instance = get_node_or_null("MeshInstance3D") as MeshInstance3D
	if _mesh_instance == null:
		_mesh_instance = MeshInstance3D.new()
		_mesh_instance.name = "MeshInstance3D"
		add_child(_mesh_instance)

	_collision_shape = get_node_or_null("CollisionShape3D") as CollisionShape3D
	if _collision_shape == null:
		_collision_shape = CollisionShape3D.new()
		_collision_shape.name = "CollisionShape3D"
		add_child(_collision_shape)

	_refresh_scale_and_mass()

	var def := get_def()
	if def != null and (def.station_tier > 0 or def.is_brewing_station):
		if def.station_tier > 0:
			add_to_group("crafting_stations")
		set_collision_layer_value(PUSHABLE_CARGO_LAYER, true)
		_build_hp_bar()
		_update_hp_bar_visual()

func refresh_mass_and_buoyancy() -> void:
	var def := get_def()
	if def == null:
		return
	var item_mass := get_total_mass()
	mass = clampf(item_mass, 0.1, 200.0)
	var displacement := def.displacement_liters if def.displacement_liters > 0.0 else def.volume_units
	_relative_water_density = item_mass / maxf(displacement * count, 0.001)
	_refresh_gravity_strength()

func _refresh_gravity_strength() -> void:
	var def := get_def()
	if def == null:
		return
	_gravity_strength = float(def.effects.get("gravity", 0.0)) * count
	if distiller_liquid != null:
		_gravity_strength += float(distiller_liquid.get_contents_unit_effects().get("gravity", 0.0)) * distiller_liquid.get_contents_total_units()
	if not contents.is_empty() or def.is_wand():
		var inst := to_item_instance()
		_gravity_strength += float(inst.get_contents_unit_effects().get("gravity", 0.0)) * inst.get_contents_total_units()
	for parts in surface_channels.values():
		_gravity_strength += float(InteractionResolver.dose_effects(parts, {}).get("gravity", 0.0))

func _build_world_visual() -> Node3D:
	return ItemMeshBuilder.build_world_visual(item_id, count)

func _refresh_scale_and_mass() -> void:
	var def := get_def()
	if def == null:
		return
	refresh_mass_and_buoyancy()
	_mesh_instance.mesh = null
	if is_instance_valid(_visual_root):
		remove_child(_visual_root)
		_visual_root.queue_free()
	var vis := _build_world_visual()
	if item_id in ["glass_vial", "cracked_glass_vial", "resin_flask", "reef_flask"] and not contents.is_empty():
		var inst_for_vis := to_item_instance()
		var total_units := inst_for_vis.get_contents_total_units()
		if total_units > 0.0001:
			var cap := maxf(0.0001, inst_for_vis.get_container_capacity())
			var pal := LiquidNamer.get_visual_palette(inst_for_vis.get_contents_unit_effects())
			var is_distilled := inst_for_vis.states.has(ItemInstance.DISTILLED_EFFECTS_STATE)
			var bulb_scale := 1.0
			if item_id == "resin_flask":
				bulb_scale = 1.16
			elif item_id == "reef_flask":
				bulb_scale = 1.30
			ItemMeshBuilder.apply_bottle_liquid_visual(
				vis,
				pal.get("primary", Color("#74c7e8")),
				clampf(total_units / cap, 0.15, 1.0),
				is_distilled or bool(pal.get("shimmer", false)),
				bulb_scale
			)
	if CrackedVial.is_cracked_id(item_id):
		_crack_stage_built = CrackedVial.get_stage(states)
		ItemMeshBuilder.apply_crack_overlay(vis, _crack_stage_built)
	vis.name = "RichItemVisual"
	# Compute exact visual bounds so CollisionShape3D bottom sits flush with visual bottom
	# (eliminates floating items & detached shadows regardless of item shape or tumble orientation).
	var vis_aabb := ItemMeshBuilder.compute_local_aabb(vis, true)
	var vis_size := vis_aabb.size if vis_aabb.size != Vector3.ZERO else Vector3.ONE * 0.28
	var col_w := maxf(vis_size.x, 0.12)
	var col_h := maxf(vis_size.y, 0.10)
	var col_d := maxf(vis_size.z, 0.12)
	var col_r := maxf(maxf(col_w, col_d) * 0.5, 0.07)

	var shape: Shape3D
	match def.shape_type:
		"cylinder", "bottle":
			var cs := CylinderShape3D.new()
			cs.radius = col_r
			cs.height = col_h
			cs.margin = 0.004
			shape = cs
			_base_half_extents = Vector3(cs.radius, cs.height * 0.5, cs.radius)
		"sphere":
			var sr := maxf(col_h * 0.5, 0.07)
			var ss := SphereShape3D.new()
			ss.radius = sr
			ss.margin = 0.004
			shape = ss
			_base_half_extents = Vector3(sr, sr, sr)
		_:
			var bs := BoxShape3D.new()
			bs.size = Vector3(col_w, col_h, col_d)
			bs.margin = 0.004
			shape = bs
			_base_half_extents = bs.size * 0.5

	var vis_center_x := vis_aabb.position.x + vis_aabb.size.x * 0.5
	var vis_center_z := vis_aabb.position.z + vis_aabb.size.z * 0.5
	_vis_base_local_pos = Vector3(-vis_center_x, -_base_half_extents.y - vis_aabb.position.y, -vis_center_z)
	_dirt_visual_offset = 0.0
	vis.position = _vis_base_local_pos
	_visual_root = vis
	add_child(vis)
	_collision_shape.shape = shape


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if not custom_integrator:
		return
	state.integrate_forces()
	if _collision_shape == null or _collision_shape.shape == null or freeze or gravity_scale <= 0.0:
		return
	var basis := state.transform.basis
	var half_height := absf(basis.x.y) * _base_half_extents.x + absf(basis.y.y) * _base_half_extents.y + absf(basis.z.y) * _base_half_extents.z
	if _collision_shape.shape is SphereShape3D:
		half_height = _base_half_extents.y
	elif _collision_shape.shape is CylinderShape3D:
		half_height = Vector2(basis.x.y, basis.z.y).length() * _base_half_extents.x + absf(basis.y.y) * _base_half_extents.y
	var center := state.transform.origin
	var bottom := center.y - half_height
	if bottom >= WorldController.WATER_LEVEL:
		return
	var world := _get_world_controller()
	if world == null or world.get_water_depth_at(center) <= 0.0:
		return
	var immersion := WaterPhysics.submerged_fraction(WorldController.WATER_LEVEL, bottom, half_height * 2.0)
	var motion := state.linear_velocity
	# Default integration includes gravity. Add only buoyancy and water drag.
	motion.y += WaterPhysics.buoyancy(-state.total_gravity.y, immersion, _relative_water_density) * state.step
	motion.y *= WaterPhysics.vertical_damping(motion.y, immersion, state.step)
	var drag := WaterPhysics.horizontal_damping(immersion, state.step)
	motion.x *= drag
	motion.z *= drag
	state.linear_velocity = motion
	state.angular_velocity *= drag

func _physics_process(delta: float) -> void:
	if not is_claimed and is_visible_in_tree():
		# A sleeping stone (or a host-simulated replica) still attracts its neighbours.
		if _gravity_strength > 0.0 and (not freeze or network_item_id > 0 or distiller_liquid != null):
			var radius := lerpf(2.0, 4.8, minf(_gravity_strength, 1.0))
			AlchemicalForces.pull_nearby(get_tree(), global_position, radius, _gravity_strength, delta, self, true, self)
		if not freeze and not gravity_motion.impulse.is_zero_approx():
			gravity_motion.attract_item(self, delta)
	# Sleeping drops still need to react to terrain edits. Stagger those checks.
	if sleeping and (Engine.get_physics_frames() + get_instance_id()) % 12 != 0:
		var definition := get_def()
		if definition != null and not definition.is_container and not definition.is_distiller_station:
			return
	if distiller_fuel != null and distiller_liquid != null:
		step_distillation(delta)
	# Native integration lets dry bodies sleep. Near the water keep the
	# original gravity-before-buoyancy order, including for tilted shapes.
	var near_water := global_position.y - _base_half_extents.length() < WorldController.WATER_LEVEL
	if custom_integrator != near_water:
		custom_integrator = near_water
	if global_position.y - _base_half_extents.y < WorldController.WATER_LEVEL:
		_update_water_splash()
		_try_fill_from_water()
	elif not is_claimed:
		_water_state_ready = true
		_was_in_water = false
	if _visual_root == null or not is_instance_valid(_visual_root):
		return
	if ActorStatusVisuals.outside_view(self):
		return
	var target_offset := _compute_dirt_ground_offset()
	if sleeping and absf(_dirt_visual_offset - target_offset) < 0.0005:
		return
	var blend := clampf(delta * 16.0, 0.0, 1.0)
	_dirt_visual_offset = lerpf(_dirt_visual_offset, target_offset, blend)
	if absf(_dirt_visual_offset - target_offset) < 0.0005:
		_dirt_visual_offset = target_offset
	var local_down := global_transform.basis.inverse() * Vector3(0.0, _dirt_visual_offset, 0.0)
	_visual_root.position = _vis_base_local_pos + local_down


func _update_water_splash() -> void:
	if is_claimed or not is_inside_tree():
		return
	var world := _get_world_controller()
	if world == null:
		return
	var bottom_y := global_position.y - _base_half_extents.y
	var in_water := bottom_y < WorldController.WATER_LEVEL and world.get_water_depth_at(global_position) > 0.0
	if not _water_state_ready:
		_water_state_ready = true
		_was_in_water = in_water
		return
	if in_water and not _was_in_water:
		var impact_speed := maxf(absf(linear_velocity.y), Vector2(linear_velocity.x, linear_velocity.z).length() * 0.35)
		var mass_factor := clampf(sqrt(maxf(mass, 0.25)) * 0.75, 0.45, 1.15)
		var strength := clampf((0.45 + impact_speed * 0.10) * mass_factor, 0.40, 1.25)
		var radius := clampf(maxf(_base_half_extents.x, _base_half_extents.z) * 1.4 + 0.28, 0.35, 0.85)
		get_tree().call_group("pond_wake", "add_splash", Vector3(global_position.x, WorldController.WATER_LEVEL, global_position.z), strength, radius)
	_was_in_water = in_water


func _try_fill_from_water() -> void:
	if is_claimed or (network_item_id > 0 and not multiplayer.is_server()):
		return
	var def := get_def()
	if def == null or not def.is_container or def.is_chargeable_weapon() or durability <= 0.001:
		return
	var cap := def.container_capacity * count
	var used := BREWING_MIX.total(contents)
	var free := cap - used
	if free <= 0.0001:
		return
	var world := _get_world_controller()
	if world == null:
		return
	var sample := world.draw_map_liquid(global_position - Vector3.UP * _base_half_extents.y, free)
	if sample.is_empty():
		return
	var vessel := to_item_instance()
	vessel.add_mixture(sample)
	contents = vessel.contents
	states = vessel.states
	_refresh_scale_and_mass()


func _compute_dirt_ground_offset() -> float:
	if not is_inside_tree():
		return 0.0
	var gp := global_position
	# Inside ship interior or on doorway ramp: rests on solid metal floor/ramp (no dirt recess)
	if absf(gp.x) < 4.35 and absf(gp.z) < 4.35:
		return 0.0
	if absf(gp.x) < 1.85 and gp.z >= 2.5 and gp.z <= 5.2:
		return 0.0
	# Only recess when grounded / nearly resting (don't shift mid-air tossed items)
	if not sleeping and absf(linear_velocity.y) > 0.85:
		return 0.0
	var wc := _get_world_controller()
	if wc == null:
		return 0.0
	if wc.get_turf_at(gp) == TurfMap.TurfType.DIRT:
		return -wc.get_grass_step_height()
	return 0.0


func _get_world_controller() -> WorldController:
	if _world_ctrl_cache != null and is_instance_valid(_world_ctrl_cache):
		return _world_ctrl_cache
	if not is_inside_tree():
		return null
	var nodes := get_tree().get_nodes_in_group("world_controller")
	if not nodes.is_empty() and nodes[0] is WorldController:
		_world_ctrl_cache = nodes[0] as WorldController
		return _world_ctrl_cache
	return null
