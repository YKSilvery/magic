extends "res://scripts/world/world_fixture.gd"

var seconds_to_maturity := randf_range(15.0 * 60.0, 20.0 * 60.0)

func advance_growth(dt: float) -> void:
	if is_collapsed_disabled or is_queued_for_deletion() or dt <= 0.0 or seconds_to_maturity <= 0.0:
		return
	seconds_to_maturity = maxf(0.0, seconds_to_maturity - dt)
	if seconds_to_maturity == 0.0:
		var world := get_tree().get_first_node_in_group("world_controller")
		if world != null:
			world.grow_planted_tree(self)

func get_hover_info(_detailed: bool) -> Dictionary:
	var body := "约 %d 分钟后长成树。" % maxi(1, ceili(seconds_to_maturity / 60.0))
	if is_collapsed_disabled:
		body = "已褪色，停止生长。"
	return {"title": "树苗", "body": body, "accent": Color("#9fc077")}
