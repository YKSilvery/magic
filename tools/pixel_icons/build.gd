extends SceneTree

# Build both the image and its named Godot textures from the SVG groups.
const SOURCE := "res://tools/pixel_icons/pixel_icons.svg"
const ATLAS_PATH := "res://assets/ui/pixel_icons.png"
const BANK_PATH := "res://assets/ui/pixel_icons.tres"
const SIZE := 32
const COLUMNS := 8
const SUPERSAMPLE := 7

func _initialize() -> void:
	var svg := FileAccess.get_file_as_string(SOURCE)
	var group := RegEx.create_from_string('<g id="([^"]+)"[^>]*>([\\s\\S]*?)</g>')
	var by_id := {}
	for match_group in group.search_all(svg):
		var id := match_group.get_string(1)
		if by_id.has(id):
			_fail("Duplicate icon ID: " + id)
			return
		var tile := render_tile(match_group.get_string(2))
		if tile == null or not tile.get_used_rect().has_area():
			_fail("Missing artwork for " + id)
			return
		by_id[id] = tile
	for id in ItemDatabase.get_all_item_ids():
		if not by_id.has(id):
			_fail("Missing inventory icon: " + id)
			return
	var ids := by_id.keys()
	ids.sort()
	var atlas := Image.create_empty(COLUMNS * SIZE, ceili(float(ids.size()) / COLUMNS) * SIZE, false, Image.FORMAT_RGBA8)
	var frames := SpriteFrames.new()
	frames.remove_animation("default")
	var texture := load(ATLAS_PATH) as Texture2D
	for i in ids.size():
		var id: String = ids[i]
		var origin := Vector2i(i % COLUMNS, floori(float(i) / COLUMNS)) * SIZE
		atlas.blit_rect(by_id[id], Rect2i(0, 0, SIZE, SIZE), origin)
		var icon := AtlasTexture.new()
		icon.atlas = texture
		icon.region = Rect2(origin, Vector2(SIZE, SIZE))
		icon.filter_clip = true
		icon.resource_name = id
		icon.resource_scene_unique_id = id
		frames.add_animation(id)
		frames.add_frame(id, icon)
	if atlas.save_png(ProjectSettings.globalize_path(ATLAS_PATH)) != OK or ResourceSaver.save(frames, BANK_PATH) != OK:
		_fail("Could not write the icon atlas and its named textures")
		return
	print("Built %d named icons" % ids.size())
	quit()

static func render_tile(art: String) -> Image:
	var image := Image.new()
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32">%s</svg>' % art
	if image.load_svg_from_string(svg, SUPERSAMPLE) != OK:
		return null
	image.resize(SIZE, SIZE, Image.INTERPOLATE_NEAREST)
	var palette: Array[Color] = []
	for match_color in RegEx.create_from_string("#[0-9a-fA-F]{6}").search_all(art):
		var swatch := Color.html(match_color.get_string())
		if not palette.has(swatch):
			palette.append(swatch)
	if palette.is_empty():
		return null
	for y in SIZE:
		for x in SIZE:
			var original := image.get_pixel(x, y)
			var color := Color(1, 1, 1, 0)
			if original.a >= 0.5:
				var distance := INF
				for swatch in palette:
					var diff := Vector3(original.r - swatch.r, original.g - swatch.g, original.b - swatch.b).length_squared()
					if diff < distance:
						distance = diff
						color = swatch
			image.set_pixel(x, y, color)
	return image

func _fail(message: String) -> void:
	push_error(message)
	quit(1)
