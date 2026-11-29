extends "res://scripts/world/world_fixture.gd"

@onready var film: MeshInstance3D = $Membrane
@onready var entry_area: Area3D = $Entry
@onready var entry_shape: CollisionShape3D = $Entry/Opening

var _repaired := false
var _repairing := false

func _ready() -> void:
	entry_area.body_entered.connect(_on_body_entered)

func is_repaired() -> bool:
	return _repaired

func is_operational() -> bool:
	return _repaired and not is_collapsed_disabled

func get_arrival_position() -> Vector3:
	return to_global(Vector3(0.17, 0.0, 2.30))

func contains_player(player: PlayerController) -> bool:
	if not is_instance_valid(player) or not player.is_inside_tree():
		return false
	var collision := player.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if collision == null or not collision.shape is SphereShape3D:
		return false
	# Mirror the physics sphere/box contact, including during the frame a player teleports.
	var radius := (collision.shape as SphereShape3D).radius + 0.04
	var local_center := entry_shape.to_local(collision.global_position)
	var half_size := (entry_shape.shape as BoxShape3D).size * 0.5
	return local_center.distance_squared_to(local_center.clamp(-half_size, half_size)) <= radius * radius

func _on_body_entered(body: Node3D) -> void:
	if body is PlayerController and is_operational() and contains_player(body):
		get_tree().call_group(&"portal_travel", &"on_portal_entered", self)

func is_in_repair_reach(player: PlayerController) -> bool:
	return is_instance_valid(player) and can_repair_from(player.global_position)

func can_repair_from(actor_position: Vector3) -> bool:
	if _repaired or _repairing or is_collapsed_disabled or is_queued_for_deletion():
		return false
	var offset := actor_position - global_position
	var reach := GameConfig.INTERACT_DISTANCE + float(get_meta("interact_radius_bonus", 0.0))
	return absf(offset.y) <= GameConfig.INTERACT_DISTANCE and Vector2(offset.x, offset.z).length() <= reach

func enter(player: PlayerController) -> void:
	if is_operational():
		player.command_move_to(to_global(Vector3(0.17, 0.31, -0.07)), true)

func repair(player: PlayerController, inventory: Inventory) -> String:
	if not is_in_repair_reach(player):
		return ""
	_repairing = true
	var paid := inventory.try_repair_portal()
	_repairing = false
	if not paid:
		return _cost_text()
	apply_repaired()
	return "传送门已修复，走入蓝色薄膜选择目的地"

func apply_repaired(animate := true) -> void:
	if _repaired:
		return
	_repaired = true
	_on_collapse_changed()
	if animate:
		film.scale = Vector3(0.035, 0.035, 1.0)
		create_tween().tween_property(film, "scale", Vector3.ONE, 0.65).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

func _on_collapse_changed() -> void:
	film.visible = is_operational()
	entry_area.set_deferred("monitoring", is_operational())

func _cost_text() -> String:
	return "修复需要金属矿物 ×%d、容器中的纯跃迁燃料 ×%s" % [
		Inventory.PORTAL_METAL_COST, ItemInstance.format_units(Inventory.PORTAL_FUEL_COST)]

func get_hover_info(_detailed: bool = false) -> Dictionary:
	return {"title": "传送门" if _repaired else "破损传送门",
		"body": "已褪色" if is_collapsed_disabled else ("走入薄膜选择目的地" if _repaired else _cost_text()),
		"accent": Color("#82d6f1") if is_operational() else Color("#b4b89e")}
