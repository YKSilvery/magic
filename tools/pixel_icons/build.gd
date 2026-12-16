extends SceneTree

# Bake SVG groups into 32x32 AI baseline PNGs, then pack human-preferred overrides
# + AI baselines into the unified pixel_icons.png atlas and pixel_icons.tres bank.
const SOURCE := "res://tools/pixel_icons/pixel_icons.svg"
const AI_DIR := "res://assets/ui/icons/ai"
const HUMAN_DIR := "res://assets/ui/icons/human"
const META_PATH := "res://assets/ui/icons/meta.json"
const ATLAS_PATH := "res://assets/ui/pixel_icons.png"
const BANK_PATH := "res://assets/ui/pixel_icons.tres"
const SIZE := 32
const COLUMNS := 8
const SUPERSAMPLE := 7

const PixelCursorScript := preload("res://scripts/ui/pixel_cursor.gd")

func _initialize() -> void:
	var ai_abs := ProjectSettings.globalize_path(AI_DIR)
	var human_abs := ProjectSettings.globalize_path(HUMAN_DIR)
	DirAccess.make_dir_recursive_absolute(ai_abs)
	DirAccess.make_dir_recursive_absolute(human_abs)

	# 1. Bake SVG groups into assets/ui/icons/ai/<id>.png
	var svg := FileAccess.get_file_as_string(SOURCE)
	var group := RegEx.create_from_string('<g id="([^"]+)"[^>]*>([\\s\\S]*?)</g>')
	var baked_svg := {}
	for match_group in group.search_all(svg):
		var id := match_group.get_string(1)
		if baked_svg.has(id):
			_fail("Duplicate icon ID: " + id)
			return
		var tile := render_tile(match_group.get_string(2))
		if tile == null or not tile.get_used_rect().has_area():
			_fail("Missing artwork for " + id)
			return
		baked_svg[id] = tile
		if tile.save_png(ai_abs.path_join(id + ".png")) != OK:
			_fail("Could not save AI baked PNG for " + id)
			return

	# 2. Ensure 32x32 AI baseline cursors exist
	var default_cursors := {
		"cursor_arrow": PixelCursorScript.build_fallback_arrow_image_32(),
		"cursor_hand": PixelCursorScript.build_fallback_hand_image_32(),
	}
	for cid in default_cursors:
		var cpath := ai_abs.path_join(cid + ".png")
		if not FileAccess.file_exists(cpath):
			var cimg: Image = default_cursors[cid]
			cimg.save_png(cpath)

	# 3. Ensure meta.json exists with cursor hotspots
	var meta_abs := ProjectSettings.globalize_path(META_PATH)
	if not FileAccess.file_exists(meta_abs):
		var meta := {
			"size": SIZE,
			"columns": COLUMNS,
			"cursors": {
				"cursor_arrow": {"x": 2, "y": 2},
				"cursor_hand": {"x": 10, "y": 2},
			},
			"custom": {},
		}
		var mf := FileAccess.open(meta_abs, FileAccess.WRITE)
		if mf != null:
			mf.store_string(JSON.stringify(meta, "  ") + "\n")
			mf.close()

	# 4. Collect union of AI and human 32x32 PNGs (human overrides AI)
	var tiles := {}
	for fname in _list_pngs(ai_abs):
		var id := fname.get_basename()
		var img := _load_tile_32(ai_abs.path_join(fname))
		if img != null:
			tiles[id] = img
	var human_count := 0
	for fname in _list_pngs(human_abs):
		var id := fname.get_basename()
		var img := _load_tile_32(human_abs.path_join(fname))
		if img != null:
			tiles[id] = img
			human_count += 1

	ItemDatabase.ensure_init()
	for id in ItemDatabase.get_all_item_ids():
		if not tiles.has(id):
			_fail("Missing inventory icon: " + id)
			return

	# 5. Pack atlas PNG and write SpriteFrames .tres
	var ids := tiles.keys()
	ids.sort()
	var rows := maxi(1, ceili(float(ids.size()) / COLUMNS))
	var atlas := Image.create_empty(COLUMNS * SIZE, rows * SIZE, false, Image.FORMAT_RGBA8)
	var frames := SpriteFrames.new()
	frames.remove_animation("default")
	var texture := load(ATLAS_PATH) as Texture2D
	for i in ids.size():
		var id: String = ids[i]
		var origin := Vector2i(i % COLUMNS, floori(float(i) / COLUMNS)) * SIZE
		atlas.blit_rect(tiles[id], Rect2i(0, 0, SIZE, SIZE), origin)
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
	print("Built %d named icons (%d AI baked from SVG, %d human overrides)" % [ids.size(), baked_svg.size(), human_count])
	quit()

static func _list_pngs(dir_abs: String) -> PackedStringArray:
	var out := PackedStringArray()
	var da := DirAccess.open(dir_abs)
	if da == null:
		return out
	da.list_dir_begin()
	while true:
		var name := da.get_next()
		if name.is_empty():
			break
		if not da.current_is_dir() and name.ends_with(".png"):
			out.append(name)
	da.list_dir_end()
	out.sort()
	return out

static func _load_tile_32(path_abs: String) -> Image:
	var img := Image.load_from_file(path_abs)
	if img == null or img.is_empty():
		return null
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	if img.get_width() != SIZE or img.get_height() != SIZE:
		img.resize(SIZE, SIZE, Image.INTERPOLATE_NEAREST)
	return img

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
