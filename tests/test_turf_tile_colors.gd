extends SceneTree

# Run with a rendering driver. This checks the actual terrain material, including
# both colour ramps and coordinate warping, in an isolated orthographic viewport.
func _initialize() -> void:
	if DisplayServer.get_name() == "headless":
		print("[SKIP] Tile colour rendering requires a GPU viewport")
		quit()
	else:
		run.call_deferred()

func render_image(viewport: SubViewport) -> Image:
	for frame in 4:
		await RenderingServer.frame_post_draw
	return viewport.get_texture().get_image()

func colors_in(image: Image) -> Dictionary:
	var colors := {}
	for y in image.get_height():
		for x in image.get_width():
			colors[image.get_pixel(x, y).to_rgba32()] = true
	return colors

func run() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(256, 256)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)

	# Two values in the dirt ramp, two in the grass ramp.
	var field := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	var values := [0.08, 0.22, 0.43, 0.85]
	for z in field.get_height():
		for x in field.get_width():
			var value: float = values[(x + 2 * z) % 4]
			field.set_pixel(x, z, Color(value, value, 0, 1))
	var material := TurfMap.create_default_material_preset()
	material.set_shader_parameter("tile_value_tex", ImageTexture.create_from_image(field))
	material.set_shader_parameter("world_size", 32.0)
	material.set_shader_parameter("tile_size", 4.0)
	material.set_shader_parameter("micro_noise_strength", 0.0)
	material.set_shader_parameter("edge_breakup_strength", 0.0)
	material.set_shader_parameter("hf_island_strength", 0.0)

	var plane := PlaneMesh.new()
	plane.size = Vector2(32, 32)
	var ground := MeshInstance3D.new()
	ground.mesh = plane
	ground.material_override = material
	viewport.add_child(ground)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-70, 20, 0)
	viewport.add_child(sun)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 16
	viewport.add_child(camera)
	camera.look_at_from_position(Vector3.UP * 10, Vector3.ZERO, Vector3.FORWARD)

	var grid_image := await render_image(viewport)
	material.set_shader_parameter("edge_breakup_strength", 0.68)
	material.set_shader_parameter("hf_island_strength", 0.48)
	var warped_image := await render_image(viewport)
	var palette := colors_in(grid_image)
	var warped_palette := colors_in(warped_image)
	var correct := palette.size() == 4 and warped_palette == palette and grid_image.get_data() != warped_image.get_data()
	print("[PASS] Four tile values remain four colours after edge breakup" if correct else "[FAIL] Discrete turf colour or edge breakup changed")

	# The original G channel held a one-byte category. All three legacy
	# codes must reproduce R, while an actual palette sample must use G.
	var legacy := field.duplicate() as Image
	var separate := field.duplicate() as Image
	for z in range(field.get_height()):
		for x in range(field.get_width()):
			var texel := field.get_pixel(x, z)
			legacy.set_pixel(x, z, Color(texel.r, float((x + z) % 3) / 255.0, texel.b, texel.a))
			separate.set_pixel(x, z, Color(texel.r, 0.65, texel.b, texel.a))
	material.set_shader_parameter("tile_value_tex", ImageTexture.create_from_image(legacy))
	var legacy_image := await render_image(viewport)
	material.set_shader_parameter("tile_value_tex", ImageTexture.create_from_image(separate))
	var separate_image := await render_image(viewport)
	var encoding_ok := legacy_image.get_data() == warped_image.get_data() and separate_image.get_data() != warped_image.get_data()
	print("[PASS] Legacy cover bytes and new grass palette samples both render correctly" if encoding_ok else "[FAIL] Turf texture format compatibility")
	correct = correct and encoding_ok

	# Use identical dirt coverage across the entire viewport so only the four
	# baked sediment values can change the shore's base colour.
	material.set_shader_parameter("sand_value_tex", ImageTexture.create_from_image(field))
	field.fill(Color(0.15, 0.6, 1.0, 1.0))
	material.set_shader_parameter("tile_value_tex", ImageTexture.create_from_image(field))
	var sand_warped := await render_image(viewport)
	material.set_shader_parameter("edge_breakup_strength", 0.0)
	material.set_shader_parameter("hf_island_strength", 0.0)
	var sand_grid := await render_image(viewport)
	var sand_palette := colors_in(sand_grid)
	var sand_ok := sand_palette.size() == 4 and colors_in(sand_warped) == sand_palette and sand_grid.get_data() != sand_warped.get_data()
	print("[PASS] Sand has four warped tile colours" if sand_ok else "[FAIL] Sand field is missing or interpolated")
	material.set_shader_parameter("micro_noise_strength", 0.10)
	var sand_grain := colors_in(await render_image(viewport))
	var grain_ok := sand_grain.size() > sand_palette.size() and sand_grain.has_all(sand_palette.keys())
	print("[PASS] Grain overlays the discrete sand colours" if grain_ok else "[FAIL] Sand grain did not overlay the base colours")
	viewport.queue_free()
	await process_frame
	quit(0 if correct and sand_ok and grain_ok else 1)
