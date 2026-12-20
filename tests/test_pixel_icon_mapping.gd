extends SceneTree

const Icons := preload("res://scripts/ui/pixel_icons.gd")
const Builder := preload("res://tools/pixel_icons/build.gd")

func _initialize() -> void:
	var svg := FileAccess.get_file_as_string(Builder.SOURCE)
	var groups := RegEx.create_from_string('<g id="([^"]+)"[^>]*>([\\s\\S]*?)</g>').search_all(svg)
	var missing: Array[String] = []
	for group in groups:
		var id := group.get_string(1)
		var texture := Icons.get_icon(id)
		# Compare with the actual inputs to the atlas packer. Re-rasterizing the
		# SVG can move single edge pixels between Godot versions.
		var human_path := ProjectSettings.globalize_path(Builder.HUMAN_DIR).path_join(id + ".png")
		var baked_path := ProjectSettings.globalize_path(Builder.AI_DIR).path_join(id + ".png")
		var expected := Builder._load_tile_32(human_path if FileAccess.file_exists(human_path) else baked_path)
		if texture == null or not matches(texture.get_image(), expected):
			missing.append(id)
	for id in ItemDatabase.get_all_item_ids():
		if Icons.get_icon(id) == null:
			missing.append(id)
	print("Named atlas tiles verified: ", groups.size(), ", mismatches: ", missing)
	quit(int(not missing.is_empty()))

func matches(actual: Image, expected: Image) -> bool:
	if actual == null or expected == null or actual.get_size() != expected.get_size():
		return false
	for y in expected.get_height():
		for x in expected.get_width():
			var pixel := expected.get_pixel(x, y)
			var loaded := actual.get_pixel(x, y)
			# Texture import may bleed the edge colour into fully transparent pixels.
			if pixel.a != loaded.a or (pixel.a > 0.0 and pixel != loaded):
				return false
	return true
