extends "res://scripts/world/world_fixture.gd"

@onready var film: MeshInstance3D = $Membrane
@onready var entry_area: Area3D = $Entry
@onready var entry_shape: CollisionShape3D = $Entry/Opening
@onready var stonework: MeshInstance3D = $Model/Stonework

@export var is_anchor_portal := false
@export var world_theme := "fungal_forest"

var _repaired := false
var _repairing := false
var _custom_fieldstone := Color(-1.0, 0.0, 0.0, 1.0)
var _custom_moss_root := Color(-1.0, 0.0, 0.0, 1.0)
var _custom_moss_tip := Color(-1.0, 0.0, 0.0, 1.0)
var _stone_mat: ShaderMaterial
var _film_mat: ShaderMaterial

func _ready() -> void:
	entry_area.body_entered.connect(_on_body_entered)
	_apply_visual_theme()
	if _repaired:
		_on_collapse_changed()

func set_world_theme(
		theme: String,
		fieldstone: Color = Color(-1.0, 0.0, 0.0, 1.0),
		moss_root: Color = Color(-1.0, 0.0, 0.0, 1.0),
		moss_tip: Color = Color(-1.0, 0.0, 0.0, 1.0)) -> void:
	world_theme = theme if not theme.is_empty() else "fungal_forest"
	_custom_fieldstone = fieldstone
	_custom_moss_root = moss_root
	_custom_moss_tip = moss_tip
	if is_node_ready():
		_apply_visual_theme()

func _apply_visual_theme() -> void:
	var is_archipelago := world_theme == "archipelago"
	if stonework != null:
		if _stone_mat == null:
			var src := stonework.material_override as ShaderMaterial
			if src != null:
				_stone_mat = src.duplicate() as ShaderMaterial
			else:
				_stone_mat = ShaderMaterial.new()
				_stone_mat.shader = preload("res://shaders/ruin_stone.gdshader")
			stonework.material_override = _stone_mat
		if is_archipelago:
			# Coastal moonstone / sea-weathered silver-slate stone with seafoam-teal patina
			# and luminous aqua inlay highlights for World B's twilight archipelago.
			var stone_col := _custom_fieldstone if _custom_fieldstone.r >= 0.0 else Color("#a8b6cc")
			var root_col := _custom_moss_root if _custom_moss_root.r >= 0.0 else Color("#3a7c84")
			var tip_col := _custom_moss_tip if _custom_moss_tip.r >= 0.0 else Color("#7bd4c6")
			_stone_mat.set_shader_parameter("fieldstone", stone_col)
			_stone_mat.set_shader_parameter("moss_root", root_col)
			_stone_mat.set_shader_parameter("moss_tip", tip_col)
			_stone_mat.set_shader_parameter("accent_tint", Color("#7ae6ec"))
			_stone_mat.set_shader_parameter("lit_base_tint", Color(0.90, 0.95, 0.99, 1.0))
			_stone_mat.set_shader_parameter("lit_highlight_tint", Color(0.94, 0.99, 1.0, 1.0))
		else:
			var stone_col := _custom_fieldstone if _custom_fieldstone.r >= 0.0 else Color(0.58, 0.63, 0.61, 1.0)
			var root_col := _custom_moss_root if _custom_moss_root.r >= 0.0 else Color(0.40, 0.59, 0.43, 1.0)
			var tip_col := _custom_moss_tip if _custom_moss_tip.r >= 0.0 else Color(0.61, 0.75, 0.44, 1.0)
			_stone_mat.set_shader_parameter("fieldstone", stone_col)
			_stone_mat.set_shader_parameter("moss_root", root_col)
			_stone_mat.set_shader_parameter("moss_tip", tip_col)
			_stone_mat.set_shader_parameter("accent_tint", Color(1.0, 1.0, 1.0, 1.0))
			_stone_mat.set_shader_parameter("lit_base_tint", Color(0.94, 0.96, 0.93, 1.0))
			_stone_mat.set_shader_parameter("lit_highlight_tint", Color(1.0, 0.98, 0.89, 1.0))

	if film != null:
		if _film_mat == null:
			var base_film := film.material_override as ShaderMaterial
			if base_film == null and film.mesh != null and film.mesh.get_surface_count() > 0:
				base_film = film.mesh.surface_get_material(0) as ShaderMaterial
			if base_film != null:
				_film_mat = base_film.duplicate() as ShaderMaterial
			else:
				_film_mat = ShaderMaterial.new()
				_film_mat.shader = preload("res://shaders/portal_membrane.gdshader")
			film.material_override = _film_mat
		if is_archipelago:
			_film_mat.set_shader_parameter("deep_color", Color(0.09, 0.56, 0.74, 1.0))
			_film_mat.set_shader_parameter("shimmer_color", Color(0.34, 0.88, 0.86, 1.0))
			_film_mat.set_shader_parameter("rim_color", Color(0.76, 0.99, 0.97, 1.0))
		else:
			_film_mat.set_shader_parameter("deep_color", Color(0.025, 0.38, 0.78, 1.0))
			_film_mat.set_shader_parameter("shimmer_color", Color(0.12, 0.72, 0.94, 1.0))
			_film_mat.set_shader_parameter("rim_color", Color(0.55, 0.95, 1.0, 1.0))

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
		if is_node_ready():
			_on_collapse_changed()
		return
	_repaired = true
	if is_node_ready():
		_on_collapse_changed()
		if animate:
			film.scale = Vector3(0.035, 0.035, 1.0)
			create_tween().tween_property(film, "scale", Vector3.ONE, 0.65).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

func _on_collapse_changed() -> void:
	if not is_node_ready():
		return
	film.visible = is_operational()
	entry_area.set_deferred("monitoring", is_operational())

func _cost_text() -> String:
	return "修复需要金属矿物 ×%d、容器中的纯跃迁燃料 ×%s" % [
		Inventory.PORTAL_METAL_COST, ItemInstance.format_units(Inventory.PORTAL_FUEL_COST)]

func get_hover_info(detailed: bool = false) -> Dictionary:
	var title := "锚点传送门" if is_anchor_portal else ("传送门" if _repaired else "破损传送门")
	var body := "已褪色" if is_collapsed_disabled else (
		"已激活，走入蓝色薄膜选择目的地" if (is_anchor_portal and _repaired)
		else ("走入薄膜选择目的地" if _repaired else _cost_text())
	)
	if detailed and not is_collapsed_disabled:
		if _repaired:
			body += "\n走入蓝色薄膜会打开星图，在地图上点击另一座正在工作的传送门即可传送。"
		else:
			body += "\n修复后走入蓝色薄膜会打开星图，在地图上点击另一座正在工作的传送门即可传送。"
	var accent := Color("#7ef0e8") if (world_theme == "archipelago" and is_operational()) else (
		Color("#a4b8cc") if world_theme == "archipelago" else (
			Color("#82d6f1") if is_operational() else Color("#b4b89e")
		)
	)
	return {"title": title,
		"body": body,
		"accent": accent}
