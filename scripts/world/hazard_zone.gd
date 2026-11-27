class_name HazardZone
extends Area3D

@export var zone_name: String = "腐蚀孢子区"
@export var damage_amount: float = 18.0
@export var tick_interval: float = 2.0
@export var zone_radius: float = 2.2

var _player_inside: Node = null
var _cooldown: float = 0.0

func _ready() -> void:
	add_to_group("hazard_zones")
	# Layer 5 = Interactables/Inspectables so hover tooltip raycast can inspect it!
	collision_layer = (1 << 4)
	collision_mask = (1 << 2) # Layer 3 = Player
	monitoring = true
	monitorable = true
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)
	if not body_exited.is_connected(_on_body_exited):
		body_exited.connect(_on_body_exited)
	if get_node_or_null("CollisionShape3D") == null:
		_build_visuals()

func get_hover_info(detailed: bool) -> Dictionary:
	var accent := Color(1.0, 0.35, 0.38)
	if not detailed:
		return {
			"title": "⚠ " + zone_name,
			"body": "危险区域：进入会损失质量（-%.0f kg）" % damage_amount,
			"accent": accent,
		}
	return {
		"title": "⚠ " + zone_name + "（环境危险）",
		"body": "每次触发造成 -%.0f kg 直接伤害（间隔 %.1f 秒）\n直接伤害会打断当前采集/炼金，并缩小 Slime 体型与容量。" % [damage_amount, tick_interval],
		"accent": accent,
	}

func _build_visuals() -> void:
	var col := CollisionShape3D.new()
	col.name = "CollisionShape3D"
	var cyl := CylinderShape3D.new()
	cyl.radius = zone_radius
	cyl.height = 1.6
	col.shape = cyl
	col.position = Vector3(0, 0.8, 0)
	add_child(col)

	var disc := MeshInstance3D.new()
	disc.name = "WarningDisc"
	var cm := CylinderMesh.new()
	cm.top_radius = zone_radius
	cm.bottom_radius = zone_radius
	cm.height = 0.08
	disc.mesh = cm
	disc.position = Vector3(0, 0.04, 0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.88, 0.18, 0.28, 0.72)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.emission_enabled = true
	mat.emission = Color(0.95, 0.2, 0.25) * 0.75
	disc.material_override = mat
	add_child(disc)

	for i in range(4):
		var ang := float(i) * TAU / 4.0
		var post := MeshInstance3D.new()
		post.name = "WarningPost_%d" % i
		var bm := BoxMesh.new()
		bm.size = Vector3(0.16, 0.8, 0.16)
		post.mesh = bm
		post.position = Vector3(cos(ang) * (zone_radius - 0.15), 0.4, sin(ang) * (zone_radius - 0.15))
		var pmat := StandardMaterial3D.new()
		pmat.albedo_color = Color(0.98, 0.75, 0.15)
		pmat.emission_enabled = true
		pmat.emission = Color(0.98, 0.55, 0.1) * 0.35
		post.material_override = pmat
		add_child(post)

func _on_body_entered(body: Node3D) -> void:
	if body.is_in_group("player"):
		_player_inside = body
		_apply_hit()
		_cooldown = tick_interval

func _on_body_exited(body: Node3D) -> void:
	if body == _player_inside:
		_player_inside = null

func _physics_process(delta: float) -> void:
	if _player_inside == null or not is_instance_valid(_player_inside):
		return
	_cooldown -= delta
	if _cooldown <= 0.0:
		_apply_hit()
		_cooldown = tick_interval

func _apply_hit() -> void:
	if _player_inside != null and _player_inside.has_method("receive_direct_damage"):
		_player_inside.receive_direct_damage(damage_amount, zone_name)
