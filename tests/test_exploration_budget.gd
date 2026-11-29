extends SceneTree

const Chart := preload("res://scripts/ui/exploration_map.gd")

# Terrain colour does not affect discovery. Use the actual seed's playable rim
# and the production reveal code without building an entire 3D world.
class MapWorld extends WorldController:
	var chart_turf := TurfMap.new()

	func get_turf_map() -> TurfMap:
		return chart_turf

	func get_map_color_at(_position: Vector3) -> Color:
		return Color.WHITE

func _initialize() -> void:
	measure.call_deferred()

func measure() -> void:
	var world := MapWorld.new()
	root.add_child(world)
	var subject := Node3D.new()
	root.add_child(subject)
	var chart := Chart.new()
	root.add_child(chart)
	var definition := WorldDefinition.create_world_a(779340)
	world._current_def = definition
	world.chart_turf.rim.generate(definition.size_m * 0.5, roundi(definition.size_m / world.chart_turf.tile_size), definition.world_seed)
	chart.setup(world, subject)
	chart._process(0.0)

	# Walk out from the centre and connect thirteen rings, sampling every metre.
	var length_m := 0.0
	for i in 13:
		var radius := 13.0 + 27.0 * i
		if i == 12:
			radius += 0.5
		var entry := Vector3.RIGHT * radius
		var start := subject.position
		var steps := ceili(start.distance_to(entry))
		for j in range(1, steps + 1):
			subject.position = start.lerp(entry, float(j) / steps)
			chart._process(0.0)
		length_m += start.distance_to(entry)
		var samples := ceili(TAU * radius)
		for j in range(1, samples + 1):
			var angle := j * TAU / samples
			var next := Vector3(cos(angle), 0.0, sin(angle)) * radius
			length_m += subject.position.distance_to(next)
			subject.position = next
			chart._process(0.0)

	var minutes := length_m / GameConfig.BASE_GROUND_SPEED / 60.0
	print("Exploration route %.1f m, %.2f minutes, %d / %d land cells" % [length_m, minutes, chart._explored_count, chart._land_pixels])
	var complete := chart._land_pixels > 0 and chart._explored_count == chart._land_pixels
	quit(0 if complete and absf(minutes - 60.0) < 3.0 else 1)
