extends SceneTree

const Rhino := preload("res://scripts/world/rhino_beetle.gd")
const DT := 1.0 / 60.0

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	for direction in [Vector3.LEFT, Vector3.RIGHT]:
		var bug := Rhino.new()
		root.add_child(bug)
		bug.setup()
		bug.mode = Rhino.Mode.CHASE
		var lifted := {}
		for frame in 60:
			var motion := bug._chase_velocity(direction, direction, DT, 1.0)
			bug._animate_legs(DT, motion.length())
			for meta in bug._leg_meta:
				if meta.node.position.y > meta.base_pos.y + 0.01:
					lifted[meta.node] = true
		if lifted.size() != 6 or not bug.position.is_zero_approx():
			push_error("Expected all six feet to step during pivot toward %s" % direction)
			quit(1)
			return
		for frame in 60:
			bug._animate_legs(DT, 0.0)
		for meta in bug._leg_meta:
			if absf(meta.node.position.y - meta.base_pos.y) > 0.001:
				push_error("Feet did not settle after pivot")
				quit(1)
				return
		bug.free()
	print("PASS rhino turn gait and rest")
	quit()
