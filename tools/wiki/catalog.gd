extends SceneTree

# Export the same registered definitions and icons that the game uses.
func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		printerr("Expected an output directory.")
		quit(1)
		return
	var destination := args[0]
	var items := {}
	var atlas := Image.new()
	if atlas.load_png_from_buffer(FileAccess.get_file_as_bytes("res://assets/ui/pixel_icons.png")) != OK:
		quit(1)
		return
	var icons := preload("res://scripts/ui/pixel_icons.gd")
	for id in ItemDatabase.get_all_item_ids():
		var definition := ItemDatabase.get_item(id)
		var item := {}
		for field in definition.get_property_list():
			if field.usage & PROPERTY_USAGE_SCRIPT_VARIABLE and field.name not in ["placed_scene", "color"]:
				item[field.name] = definition.get(field.name)
		if definition.is_liquid:
			var sample := {id: 0.1}
			item["wand_dose"] = preload("res://scripts/world/wand_bolt.gd").cast_effects(sample, false)
			item["ancient_dose"] = preload("res://scripts/world/wand_bolt.gd").cast_effects(sample, true)
		item["color_html"] = definition.color.to_html(false)
		item["condition_label"] = definition.get_durability_label()
		item["plant_scene"] = definition.placed_scene.resource_path if definition.placed_scene else ""
		items[id] = item
		var frame := icons.get_icon(id)
		if frame == null:
			printerr("Missing item icon: ", id)
			quit(1)
			return
		var icon := atlas.get_region(Rect2i(frame.region)) if frame is AtlasTexture else frame.get_image()
		if icon.save_png(destination.path_join(id + ".png")) != OK:
			quit(1)
			return
	var out := FileAccess.open(destination.path_join("catalog.json"), FileAccess.WRITE)
	if out == null:
		quit(1)
		return
	out.store_string(JSON.stringify({"items": items, "recipes": ItemDatabase.get_all_recipes()}))
	out.close()
	quit()
