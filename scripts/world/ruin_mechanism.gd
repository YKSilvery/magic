extends "res://scripts/world/world_fixture.gd"

# A floor mechanism is invisible to picking until it fires. Its Area senses physics bodies independently.
const ACTOR_MASK := 4 | 8 | 128
const PRESS_MASS := 1.0
var kind := ""
var revealed := false
var spent := false
var pressed := false
var gate_open := false
var _sensor: Area3D
var _selector: CollisionShape3D
var _moving := Node3D.new()
var _links: Array[Node] = []
var _stone: Material
var _joint: Material
var _metal: Material

func setup(type: String) -> void:
	kind = type
	add_to_group("ruin_mechanisms")
	collision_layer = 0
	collision_mask = 0
	_stone = ItemMeshBuilder.make_toon_material(Color("#a7a48a"))
	_joint = ItemMeshBuilder.make_toon_material(Color("#787c68"))
	_metal = ItemMeshBuilder.make_toon_material(Color("#b8ad80"))
	add_child(_moving)
	if kind == "gate":
		collision_layer = 2
		_selector = _shape(self, Vector3(2.0, 1.9, 0.42), 0.95)
		for i in 3:
			_box(_moving, Vector3((i - 1) * 0.65, 0.94, 0), Vector3(0.62, 1.8, 0.35), _stone)
		for y in [0.16, 1.49]:
			_box(_moving, Vector3(0, y, 0), Vector3(2, 0.16, 0.42), _metal)
		return
	_selector = _shape(self, Vector3(1.12, 0.28, 1.12), 0.13)
	_selector.disabled = true
	_chipped_paver()
	if kind == "spikes":
		for i in 6:
			var x := (i % 3 - 1) * 0.35
			var z := -0.23 if i < 3 else 0.23
			_box(_moving, Vector3(x, 0.06, z), Vector3(0.095, 0.015, 0.16), _joint)
	elif kind == "spring":
		for side in [-1, 1]:
			_box(_moving, Vector3(side * 0.48, 0.06, 0), Vector3(0.035, 0.014, 0.76), _joint)
	else:
		for side in [-1, 1]:
			_box(_moving, Vector3(side * 0.57, 0.062, 0), Vector3(0.055, 0.035, 0.96), _metal)
	_sensor = Area3D.new()
	_sensor.collision_layer = 0
	_sensor.collision_mask = ACTOR_MASK
	add_child(_sensor)
	_shape(_sensor, Vector3(1.20, 0.65, 1.20), 0.32)
	_sensor.body_entered.connect(_entered)
	_sensor.body_exited.connect(_exited)

func _chipped_paver() -> void:
	var rim := PackedVector2Array([
		Vector2(-0.60, -0.37), Vector2(-0.44, -0.58), Vector2(0.40, -0.59),
		Vector2(0.59, -0.46), Vector2(0.58, 0.38), Vector2(0.39, 0.54),
		Vector2(-0.53, 0.56), Vector2(-0.61, 0.31)])
	var stone := SurfaceTool.new()
	stone.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in rim.size():
		var p := rim[i]
		var q := rim[(i + 1) % rim.size()]
		var a := Vector3(p.x, 0.058, p.y)
		var b := Vector3(q.x, 0.058, q.y)
		for vertex in [Vector3(0, 0.058, 0), a, b]:
			stone.set_normal(Vector3.UP)
			stone.add_vertex(vertex)
		var foot_a := Vector3(p.x * 1.045, -0.015, p.y * 1.045)
		var foot_b := Vector3(q.x * 1.045, -0.015, q.y * 1.045)
		var face := Vector3(q.y - p.y, 0.35, p.x - q.x).normalized()
		for vertex in [b, a, foot_a, b, foot_a, foot_b]:
			stone.set_normal(face)
			stone.add_vertex(vertex)
	var slab := MeshInstance3D.new()
	slab.mesh = stone.commit()
	slab.material_override = _stone
	_moving.add_child(slab)

func _box(parent: Node3D, pos: Vector3, size: Vector3, material: Material) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.position = pos
	part.material_override = material
	parent.add_child(part)

func _shape(parent: CollisionObject3D, size: Vector3, height: float) -> CollisionShape3D:
	var shape := BoxShape3D.new()
	shape.size = size
	var col := CollisionShape3D.new()
	col.shape = shape
	col.position.y = height
	parent.add_child(col)
	return col

func link(mechanism: Node) -> void:
	if mechanism != self and not _links.has(mechanism):
		_links.append(mechanism)

func _can_press(body: Node3D) -> bool:
	if body is PhysicalItem:
		return not body.is_claimed and body.get_total_mass() >= PRESS_MASS
	return body.is_in_group("player") or body.is_in_group("enemies") or (body.is_in_group("network_players") and body.visible)

func _entered(body: Node3D) -> void:
	if _is_replica() or is_collapsed_disabled or not _can_press(body):
		return
	if kind == "plate":
		if pressed:
			return
		_set_pressed(true)
		_publish_state()
		for mechanism in _links:
			if is_instance_valid(mechanism):
				mechanism.activate()
	elif kind != "gate":
		activate(body)

func _on_collapse_changed() -> void:
	if _is_replica():
		return
	if kind == "plate" and pressed and is_collapsed_disabled:
		_set_pressed(false)
		_publish_state()
	elif not is_collapsed_disabled and is_instance_valid(_sensor):
		_check_resting_bodies.call_deferred()

func _check_resting_bodies() -> void:
	for body in _sensor.get_overlapping_bodies():
		_entered(body)

func _exited(_body: Node3D) -> void:
	if not _is_replica() and kind == "plate" and pressed:
		for other in _sensor.get_overlapping_bodies():
			if other != _body and _can_press(other):
				return
		_set_pressed(false)
		_publish_state()

func activate(trigger: Node3D = null) -> void:
	if _is_replica() or spent or is_collapsed_disabled:
		return
	if kind == "gate":
		if not gate_open:
			_open_gate(true)
			_publish_state()
		return
	if kind == "plate" or revealed:
		return
	_reveal(true)
	_publish_state()
	var bodies := _sensor.get_overlapping_bodies()
	if is_instance_valid(trigger) and not bodies.has(trigger):
		bodies.append(trigger)
	var spring_impulse := global_transform.basis * Vector3(0, 13.2, -3.2)
	for body in bodies:
		if body.is_in_group("network_players") and body.visible:
			var damage := 0.0 if kind == "spring" else 26.0
			var impulse := spring_impulse if kind == "spring" else Vector3.ZERO
			var source := "古代弹板" if kind == "spring" else "古代穿刺机关"
			get_tree().call_group("shared_enemy_network", "strike_player", body, damage, impulse, source)
		elif body.is_in_group("player") or body.is_in_group("enemies"):
			if kind == "spring":
				if body.has_method("launch_from_trap"):
					body.launch_from_trap(spring_impulse)
			else:
				InteractionResolver.apply_damage_points(body, 26.0, {"source": "古代穿刺机关", "direct": true})
		elif body is PhysicalItem and kind == "spring":
			body.apply_central_impulse(Vector3.UP * body.mass * 6.5)

func fixture_state() -> int:
	return int(pressed) | (int(gate_open) << 1) | (int(revealed) << 2)

func apply_fixture_state(state: int, animated: bool) -> void:
	if kind == "plate":
		_set_pressed(bool(state & 1))
	elif kind == "gate" and state & 2 and not gate_open:
		_open_gate(animated)
	elif state & 4 and not revealed:
		_reveal(animated)

func _set_pressed(value: bool) -> void:
	pressed = value
	_moving.position.y = -0.04 if pressed else 0.0

func _open_gate(animated: bool) -> void:
	gate_open = true
	_selector.set_deferred("disabled", true)
	if animated:
		create_tween().tween_property(_moving, "position:y", -2.1, 0.30)
	else:
		_moving.position.y = -2.1

func _reveal(animated: bool) -> void:
	revealed = true
	set_deferred("collision_layer", 16)
	_selector.set_deferred("disabled", false)
	add_to_group("interactables")
	if kind == "spikes":
		_extend_spikes(animated)
	elif animated:
		var kick := create_tween()
		kick.tween_property(_moving, "rotation:x", -0.52, 0.06)
		kick.tween_property(_moving, "rotation:x", -0.12, 0.38).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	else:
		_moving.rotation.x = -0.12

func _is_replica() -> bool:
	var network := get_tree().get_first_node_in_group("shared_fixtures") if is_inside_tree() else null
	return network != null and network.is_replica()

func _publish_state() -> void:
	get_tree().call_group("shared_fixtures", "on_mechanism_changed", self)

func _extend_spikes(animated: bool) -> void:
	var blades := Node3D.new()
	_moving.add_child(blades)
	for i in 6:
		var tip := CylinderMesh.new()
		tip.radial_segments = 4
		tip.top_radius = 0.0
		tip.bottom_radius = 0.092
		tip.height = 0.92
		var part := MeshInstance3D.new()
		part.mesh = tip
		part.material_override = _metal
		part.position = Vector3((i % 3 - 1) * 0.35, 0.50, -0.23 if i < 3 else 0.23)
		blades.add_child(part)
	bind_toon_surfaces(blades)
	if not animated:
		blades.scale.y = 0.35
		return
	blades.scale.y = 0.03
	var tween := create_tween()
	tween.tween_property(blades, "scale:y", 1.0, 0.055)
	tween.tween_interval(0.28)
	tween.tween_property(blades, "scale:y", 0.35, 0.25)

func get_hover_info(_detailed: bool) -> Dictionary:
	return {"title": "古代穿刺机关" if kind == "spikes" else "古代弹板", "body": "机关已触发，可用锤力拆解。", "accent": Color("#c5b584")}

func get_interaction_responses(_context: Dictionary) -> Dictionary:
	return {"hammer": 1.0} if revealed and not spent and not is_collapsed_disabled else {}

func play_harvest_contact(hit_from: Vector3) -> void:
	# Only revealed, salvageable mechanisms accept this contact.
	var away := Vector3(global_position.x - hit_from.x, 0.0, global_position.z - hit_from.z).normalized()
	var offset := global_basis.inverse() * away * 0.065
	_moving.position.x = offset.x
	_moving.position.z = offset.z
	var recoil := create_tween().set_parallel(true)
	recoil.tween_property(_moving, "position:x", 0.0, 0.16)
	recoil.tween_property(_moving, "position:z", 0.0, 0.16)

func apply_interaction(_accepted: Dictionary, context: Dictionary) -> Dictionary:
	if spent or is_collapsed_disabled or (_is_replica() and not context.get("shared_harvest", false)):
		return {}
	spent = true
	if not _is_replica():
		get_tree().call_group("world_loot_spawners", "spawn_burst_loot", "mat_parts", 1, global_position)
	queue_free()
	return {"tool_wear": 3.0}
