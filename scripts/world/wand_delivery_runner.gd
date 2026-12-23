class_name WandDeliveryRunner
extends RefCounted

const WAND_BOLT := preload("res://scripts/world/wand_bolt.gd")
const WandNova := preload("res://scripts/world/wand_nova.gd")
const MAX_TRIGGER_DEPTH := 2
const MAX_DELIVERIES_PER_CAST := 64

static var _custom_form_handlers: Dictionary = {}


class _DelayedDelivery extends Node:
	var remaining: float = 0.0
	var callback: Callable = Callable()

	func _init(p_delay: float, p_cb: Callable) -> void:
		remaining = maxf(0.0, p_delay)
		callback = p_cb

	func _process(delta: float) -> void:
		remaining -= delta
		if remaining <= 0.0:
			var cb := callback
			callback = Callable()
			queue_free()
			if cb.is_valid():
				cb.call()


static func register_form_handler(form: String, handler: Callable) -> void:
	if form.is_empty() or not handler.is_valid():
		return
	_custom_form_handlers[form] = handler


static func unregister_form_handler(form: String) -> void:
	_custom_form_handlers.erase(form)


static func execute(
	parent: Node,
	caster: CollisionObject3D,
	cast_plan: Dictionary,
	payload_bundle: Dictionary,
	aim_ctx: Dictionary
) -> Array[Node]:
	var spawned: Array[Node] = []
	if parent == null or not is_instance_valid(parent) or parent.is_queued_for_deletion():
		return spawned
	var deliveries: Array = cast_plan.get("deliveries", [])
	if deliveries.is_empty():
		if bool(cast_plan.get("accumulator_skipped", false)):
			return spawned
		deliveries = [{}]

	var direction: Vector3 = aim_ctx.get("direction", Vector3.FORWARD)
	if direction.length_squared() <= 0.000001:
		direction = Vector3.FORWARD
	else:
		direction = direction.normalized()

	var recoil := float(cast_plan.get("recoil", 0.0))
	if recoil > 0.001 and caster != null and is_instance_valid(caster):
		var flat_dir := Vector3(direction.x, 0.0, direction.z)
		if flat_dir.length_squared() > 0.0001:
			var impulse := -flat_dir.normalized() * recoil
			if caster.has_method("apply_knockback"):
				caster.apply_knockback(impulse)
			elif caster is CharacterBody3D:
				(caster as CharacterBody3D).velocity += impulse

	var self_damage := float(cast_plan.get("self_damage", 0.0))
	if self_damage > 0.0001 and caster != null and is_instance_valid(caster):
		InteractionResolver.resolve(caster, {"damage_strength": self_damage}, {"source": "失血献祭", "caster": caster, "kind": "wand_self_sacrifice"})

	var budget := {"count": 0, "_leak_seen": {}}
	for d_idx in range(deliveries.size()):
		var raw_spec: Variant = deliveries[d_idx]
		var spec: Dictionary = raw_spec if raw_spec is Dictionary else {}
		var node := _schedule_or_spawn(parent, caster, spec, payload_bundle, aim_ctx, 0, budget, str(d_idx))
		if node != null:
			spawned.append(node)
	return spawned


static func _schedule_or_spawn(
	parent: Node,
	caster: CollisionObject3D,
	spec: Dictionary,
	payload_bundle: Dictionary,
	aim_ctx: Dictionary,
	depth: int,
	budget: Dictionary,
	slot_key: String = "0"
) -> Node:
	if int(budget.get("count", 0)) >= MAX_DELIVERIES_PER_CAST:
		return null
	var delay_s := maxf(0.0, float(spec.get("delay_s", 0.0)))
	if delay_s > 0.001:
		# A piercing parent may update subsequent impact damage before this timer expires.
		spec = spec.duplicate()
		var delayed := _DelayedDelivery.new(delay_s, func():
			if not is_instance_valid(parent) or parent.is_queued_for_deletion():
				return
			var live_caster: CollisionObject3D = caster if (caster != null and is_instance_valid(caster)) else null
			var live_ctx := aim_ctx.duplicate()
			if depth == 0 and live_caster != null and live_caster.is_inside_tree():
				var world_ctrl: Variant = live_ctx.get("world_controller", null)
				var in_water := false
				if world_ctrl != null and is_instance_valid(world_ctrl) and world_ctrl.has_method("get_water_depth_at"):
					in_water = float(world_ctrl.get_water_depth_at(live_caster.global_position)) > 0.0
				live_ctx["start"] = WAND_BOLT.cast_origin(live_caster.global_position, in_water)
			_spawn_delivery(parent, live_caster, spec, payload_bundle, live_ctx, depth, budget, slot_key)
		)
		parent.add_child(delayed)
		if spec.has("resolved_damage"):
			_show_aftershock_ring(delayed, aim_ctx)
		return delayed
	return _spawn_delivery(parent, caster, spec, payload_bundle, aim_ctx, depth, budget, slot_key)


static func _show_aftershock_ring(timer: Node, aim_ctx: Dictionary) -> void:
	var pos: Vector3 = aim_ctx["start"]
	var world: Variant = aim_ctx.get("world_controller")
	if is_instance_valid(world) and world.has_method("get_ground_height_at"):
		pos.y = world.get_ground_height_at(pos) + 0.045
	var ring := MeshInstance3D.new()
	var mesh := TorusMesh.new()
	mesh.outer_radius = WandNova.MIN_RADIUS
	mesh.inner_radius = mesh.outer_radius - 0.05
	mesh.rings = 48
	mesh.ring_segments = 4
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color("#ffbc52")
	mesh.material = material
	ring.mesh = mesh
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	timer.add_child(ring)
	ring.global_position = pos


static func _spawn_delivery(
	parent: Node,
	caster: CollisionObject3D,
	spec: Dictionary,
	payload_bundle: Dictionary,
	aim_ctx: Dictionary,
	depth: int,
	budget: Dictionary,
	slot_key: String = "0"
) -> Node:
	if int(budget.get("count", 0)) >= MAX_DELIVERIES_PER_CAST:
		return null
	budget["count"] = int(budget.get("count", 0)) + 1

	var samples_by_inlet: Dictionary = payload_bundle.get("samples_by_inlet", {})
	var contexts_by_inlet: Dictionary = payload_bundle.get("contexts_by_inlet", {})
	var fallback_sample: Dictionary = payload_bundle.get("total_sample", payload_bundle.get("sample", {}))
	var fallback_ctx: Dictionary = payload_bundle.get("effect_context", {})
	var has_builtin := spec.get("builtin_effects") is Dictionary and not (spec["builtin_effects"] as Dictionary).is_empty()
	var payload := {"sample": {}, "effect_context": {}} if has_builtin else WandAssembly.build_delivery_payload(spec, samples_by_inlet, contexts_by_inlet, fallback_sample, fallback_ctx)

	var start: Vector3 = aim_ctx.get("start", Vector3.ZERO)
	var base_dir: Vector3 = aim_ctx.get("direction", Vector3.FORWARD)
	if base_dir.length_squared() <= 0.000001:
		base_dir = Vector3.FORWARD
	else:
		base_dir = base_dir.normalized()
	var angle_rad := deg_to_rad(float(spec.get("angle_offset_deg", 0.0)))
	var stream_dir := base_dir.rotated(Vector3.UP, angle_rad).normalized()
	var lateral_offset := float(spec.get("lateral_offset", 0.0))
	if absf(lateral_offset) > 0.0001:
		var flat_forward := Vector3(stream_dir.x, 0.0, stream_dir.z)
		if flat_forward.length_squared() <= 0.000001:
			flat_forward = Vector3.FORWARD
		else:
			flat_forward = flat_forward.normalized()
		var right_vec := flat_forward.cross(Vector3.UP).normalized()
		start += right_vec * lateral_offset

	var runtime_spec := spec.duplicate(true)
	runtime_spec["_trigger_depth"] = depth
	var traits: Dictionary = spec.get("traits", {})
	if spec.has("burst_index") and (traits.has("pulse") or traits.has("streak")):
		var prefix := slot_key.left(slot_key.rfind(":") + 1)
		var sequence_key := "burst:" + prefix + str(int(slot_key.substr(prefix.length())) - int(spec.burst_index))
		var sequence: WandDeliveryCommon.BurstHits = budget.get(sequence_key)
		if sequence == null:
			sequence = WandDeliveryCommon.BurstHits.new()
			sequence.streak = traits.has("streak")
			sequence.pulse = traits.has("pulse")
			budget[sequence_key] = sequence
		runtime_spec["_burst_hits"] = sequence
	if spec.has("effect_ops"):
		runtime_spec["effect_ops"] = (spec["effect_ops"] as Array).duplicate(true) if spec["effect_ops"] is Array else []
	if spec.has("hv_electrode") and spec["hv_electrode"] is Dictionary:
		runtime_spec["hv_electrode"] = (spec["hv_electrode"] as Dictionary).duplicate(true)
	if spec.has("drip_interval_s"):
		runtime_spec["drip_interval_s"] = float(spec["drip_interval_s"])
	if spec.has("dose_compensation"):
		runtime_spec["dose_compensation"] = float(spec["dose_compensation"])
	if has_builtin:
		runtime_spec["builtin_effects"] = (spec["builtin_effects"] as Dictionary).duplicate(true)
		runtime_spec["builtin_dose"] = float(spec.get("builtin_dose", 0.12))

	var self_leak_dose := float(spec.get("self_leak_dose", 0.0))
	if self_leak_dose > 0.0001 and caster != null and is_instance_valid(caster) and not caster.is_queued_for_deletion():
		var leak_seen: Dictionary = budget.get("_leak_seen", {})
		if not leak_seen.has(slot_key):
			leak_seen[slot_key] = true
			budget["_leak_seen"] = leak_seen
			var ancient := bool(aim_ctx.get("ancient", false))
			var leak_profile := WAND_BOLT.cast_profile(
				payload.get("sample", {}),
				ancient,
				payload.get("effect_context", {}),
				runtime_spec
			)
			var actor_eff := InteractionResolver.actor_effects(leak_profile.get("effects", {}))
			if not actor_eff.is_empty():
				var eff_units := maxf(0.01, float(leak_profile.get("units", float(spec.get("dose_units", 0.10)))))
				var leak_scale := self_leak_dose / eff_units
				var self_effects := {}
				for ch in actor_eff:
					self_effects[ch] = float(actor_eff[ch]) * leak_scale
				InteractionResolver.resolve(caster, self_effects, {"source": "过载泄压", "caster": caster, "kind": "wand_overload_leak"})
	if aim_ctx.has("trigger_hit_actor"):
		var trigger_actor: Variant = aim_ctx["trigger_hit_actor"]
		if trigger_actor is Object and is_instance_valid(trigger_actor):
			runtime_spec["_trigger_hit_actor"] = trigger_actor
	if aim_ctx.has("aim_point") and aim_ctx["aim_point"] is Vector3:
		var raw_aim: Vector3 = aim_ctx["aim_point"]
		var offset_xz := Vector3(raw_aim.x - start.x, 0.0, raw_aim.z - start.z)
		var rotated_offset := offset_xz.rotated(Vector3.UP, angle_rad)
		runtime_spec["_aim_point"] = Vector3(start.x + rotated_offset.x, raw_aim.y, start.z + rotated_offset.z)
	if depth < MAX_TRIGGER_DEPTH:
		var spores := {}
		if traits.has("spores"):
			var triggers: Dictionary = runtime_spec.triggers
			if not triggers.has("on_hit"):
				triggers.on_hit = []
			triggers.on_hit.append({"spore_split": true})
		runtime_spec["_trigger_callback"] = func(mode: String, child_specs: Array, pos: Vector3, dir: Vector3, hit_actor: Object):
			if not is_instance_valid(parent) or parent.is_queued_for_deletion():
				return
			var live_caster: CollisionObject3D = caster if (caster != null and is_instance_valid(caster)) else null
			var child_ctx := aim_ctx.duplicate()
			child_ctx.erase("aim_point")
			child_ctx["start"] = pos
			child_ctx["direction"] = dir if dir.length_squared() > 0.000001 else stream_dir
			if hit_actor != null and is_instance_valid(hit_actor):
				child_ctx["trigger_hit_actor"] = hit_actor
			else:
				child_ctx.erase("trigger_hit_actor")
			for c_idx in range(child_specs.size()):
				var c_raw: Variant = child_specs[c_idx]
				if c_raw is Dictionary:
					if c_raw.has("spore_split"):
						if spores.is_empty():
							spores["spent"] = true
							_spawn_spores(parent, live_caster, spec, payload_bundle, child_ctx, depth, budget, slot_key)
						continue
					var child_slot := "%s/%s:%d" % [slot_key, mode, c_idx]
					var ctx := child_ctx
					if mode == "on_drip" and c_raw.get("form") == WandAssembly.FORM_LOB:
						# A vertical drip has no bearing for an arc. Keep this stream's launch
						# direction without changing other (possibly delayed) drops in the batch.
						ctx = child_ctx.duplicate()
						ctx["direction"] = stream_dir
					_schedule_or_spawn(parent, live_caster, c_raw as Dictionary, payload_bundle, ctx, depth + 1, budget, child_slot)

	var form := String(spec.get("form", WandAssembly.FORM_BOLT))
	if _custom_form_handlers.has(form):
		var handler: Callable = _custom_form_handlers[form]
		if handler.is_valid():
			var res: Variant = handler.call(parent, caster, runtime_spec, payload, start, stream_dir, aim_ctx)
			return res if res is Node else null

	var delivery_script: Variant = _resolve_form_script(form)
	return _spawn_delivery_node(delivery_script, parent, caster, runtime_spec, payload, start, stream_dir, aim_ctx)


static func _spawn_spores(parent: Node, caster: CollisionObject3D, main: Dictionary,
		bundle: Dictionary, ctx: Dictionary, depth: int, budget: Dictionary, slot: String) -> void:
	var spore := main.duplicate()
	spore.form = WandAssembly.FORM_BOLT
	spore["is_spore"] = true
	spore.triggers = {}
	spore.traits = {}
	spore.delay_s = 0.0
	spore.lateral_offset = 0.0
	spore.self_leak_dose = 0.0
	spore.pierce_count = 0
	spore.power_scale = float(main.power_scale) * 0.25
	spore.kinematics = main.kinematics.duplicate()
	spore.kinematics.scale_mult *= 0.65
	var spawn_ctx := ctx.duplicate()
	var heading: Vector3 = ctx.direction
	heading.y = 0.0
	spawn_ctx.direction = heading.normalized() if not heading.is_zero_approx() else Vector3.FORWARD
	for index in 5:
		spore.angle_offset_deg = float(index * 72)
		_spawn_delivery(parent, caster, spore, bundle, spawn_ctx, depth + 1, budget, slot + "/spore")


static func _resolve_form_script(form: String) -> Variant:
	var script_res: Variant = null
	match form:
		WandAssembly.FORM_LOB:
			script_res = load("res://scripts/world/wand_lob.gd")
		WandAssembly.FORM_SPRAY:
			script_res = load("res://scripts/world/wand_spray.gd")
		WandAssembly.FORM_JET:
			script_res = load("res://scripts/world/wand_jet.gd")
		WandAssembly.FORM_NOVA:
			script_res = WandNova
		WandAssembly.FORM_ORB:
			script_res = load("res://scripts/world/wand_orb.gd")
		_:
			script_res = WAND_BOLT
	return script_res if script_res != null else WAND_BOLT


static func _spawn_delivery_node(
	delivery_script: Variant,
	parent: Node,
	caster: CollisionObject3D,
	spec: Dictionary,
	payload: Dictionary,
	start: Vector3,
	stream_dir: Vector3,
	aim_ctx: Dictionary
) -> Node:
	if parent == null or not is_instance_valid(parent) or parent.is_queued_for_deletion():
		return null
	var camera: Camera3D = aim_ctx.get("camera", null) as Camera3D
	var visible: Rect2 = aim_ctx.get("visible_rect", Rect2(0, 0, GameConfig.RENDER_WIDTH, GameConfig.RENDER_HEIGHT))
	var distance := float(aim_ctx.get("default_distance", 10.0))
	if camera != null and is_instance_valid(camera):
		distance = WAND_BOLT.edge_distance(camera, visible, start, stream_dir)
	var ancient := bool(aim_ctx.get("ancient", false))
	var node: Node = delivery_script.new()
	parent.add_child(node)
	node.launch(
		caster,
		payload.get("sample", {}),
		start,
		stream_dir,
		distance,
		ancient,
		payload.get("effect_context", {}),
		spec
	)
	return node
