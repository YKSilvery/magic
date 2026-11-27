extends SceneTree

const Frontier := preload("res://scripts/core/collapse_frontier.gd")
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, message: String) -> void:
	print("PASS " if ok else "FAIL ", message)
	if not ok:
		failures += 1

func _run() -> void:
	var clock := SimulationClock.new()
	var controller := CollapseController.new()
	controller.setup(clock, null, null, null, null)
	root.add_child(controller)
	for definition: WorldDefinition in [WorldDefinition.create_world_a(3), WorldDefinition.create_world_b(4)]:
		clock.reset_world_clock()
		controller.reset_for_world(definition.collapse_r0)
		var boundary := definition.size_m * 0.5
		_check(not controller.is_collapsing, "World reset clears the previous collapse")
		clock.advance_time(clock.get_stable_duration())
		controller._process(0)
		var all_clear := true
		for i in 512:
			var point := Vector2.RIGHT.rotated(TAU * i / 512) * boundary
			all_clear = all_clear and not controller.is_position_collapsed(Vector3(point.x, 0.0, point.y))
		_check(all_clear and controller.current_radius - 4.5 > boundary, "Entire fractured frontier starts outside " + definition.id)
		clock.advance_time(clock.get_collapse_duration() * 0.5)
		controller._process(0)
		_check(is_equal_approx(controller.current_radius, definition.collapse_r0 * 0.5), "Continuous linear contraction from the outer starting radius")
	controller.free()
	clock.free()
	if DisplayServer.get_name() != "headless":
		await _check_rendered_edges()
	quit(1 if failures else 0)

# Both systems classify the same tightly spaced points around the real front.
# Run with a graphics backend to catch any drift of the shader from gameplay.
func _check_rendered_edges() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(128, 128)
	vp.disable_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var rect := ColorRect.new()
	rect.size = Vector2(vp.size)
	var material := ShaderMaterial.new()
	var shader := Shader.new()
	shader.code = """shader_type canvas_item;
	render_mode unshaded;
	#include "res://shaders/collapse_ring.gdshaderinc"
	uniform float radius;
	uniform vec2 offset;
	void fragment() {
		vec2 pos = (UV - 0.5) * 6.1 + offset;
		vec2 field = cr_eval_collapse(pos, vec2(0.0), radius, 231.3);
		COLOR = vec4(field.r, field.g, 0.0, 1.0);
	}"""
	material.shader = shader
	rect.material = material
	vp.add_child(rect)
	for radius: float in [102.0, 67.0, 5.0, 0.25, 0.0]:
		var center := Vector2(-0.8, 0.6) * radius
		material.set_shader_parameter("radius", radius)
		material.set_shader_parameter("offset", center)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image := vp.get_texture().get_image()
		var mismatch := 0
		var ring_pixels := 0
		for y in vp.size.y:
			for x in vp.size.x:
				var uv := Vector2(x + 0.5, y + 0.5) / Vector2(vp.size)
				var point := (uv - Vector2.ONE * 0.5) * 6.1 + center
				var pixel := image.get_pixel(x, y)
				ring_pixels += int(pixel.g > 0.5)
				if (pixel.r > 0.5) != Frontier.is_collapsed(point, Vector2.ZERO, radius, 231.3):
					mismatch += 1
		_check(mismatch <= 2, "Rendered and physical edges agree at radius %.2f (%d/16384 different)" % [radius, mismatch])
		if radius > 1.0:
			_check(ring_pixels > 0, "The red fracture is visible at radius %.2f" % radius)
	vp.free()
