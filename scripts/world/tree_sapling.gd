extends "res://scripts/world/world_fixture.gd"

@export var seed_id := "perfect_seed"

var seconds_to_maturity := randf_range(5.0 * 60.0, 10.0 * 60.0)

func advance_growth(dt: float) -> void:
	if is_collapsed_disabled or is_queued_for_deletion() or dt <= 0.0 or seconds_to_maturity <= 0.0:
		return
	seconds_to_maturity = maxf(0.0, seconds_to_maturity - dt)
	if seconds_to_maturity == 0.0 and not bool(get_meta("network_replica", false)):
		var world := get_tree().get_first_node_in_group("world_controller")
		if world != null:
			world.grow_planted_resource(self)

func get_hover_info(detailed: bool) -> Dictionary:
	var thorn := seed_id == "thorn_seed"
	var body := "约 %d 分钟后长成%s。" % [maxi(1, ceili(seconds_to_maturity / 60.0)), "魔法荆棘" if thorn else "树"]
	if is_collapsed_disabled:
		body = "已褪色，停止生长。"
	elif detailed:
		if thorn:
			body += "\n嫩紫藤芽已生出细密软刺，正缓慢汲取地脉中的微弱魔力。"
		else:
			body += "\n扎根于湿润土壤的幼苗，嫩叶舒展，正在缓慢汲取养分成长。"
	return {"title": "魔法荆棘幼苗" if thorn else "树苗", "body": body, "accent": Color("#a98cbd") if thorn else Color("#9fc077")}
