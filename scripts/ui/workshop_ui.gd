extends RefCounted

const PanelStyle = preload("res://scripts/ui/ui_panel_style.gd")
const Icons = preload("res://scripts/ui/pixel_icons.gd")

# Keep the pixel artwork and interface proportions consistent on large monitors.
static func fit_frame(host: Control, panel: PanelContainer, limit := Vector2(1300, 710)) -> void:
	panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	var fit := func():
		if host.size.x < 1.0 or host.size.y < 1.0: return
		var factor := clampf(minf(host.size.x / 1280.0, host.size.y / 720.0), 0.65, 3.0)
		panel.scale = Vector2.ONE * factor
		var available := Vector2(minf(limit.x, host.size.x * 0.93 / factor), minf(limit.y, host.size.y * 0.89 / factor))
		panel.size = available.floor()
		panel.position = ((host.size - panel.size * factor) * 0.5).round()
	host.resized.connect(fit)
	fit.call()

static func label(parent: Control, caption: String, font_size: int, color: Color) -> Label:
	var node := Label.new()
	node.text = caption
	node.add_theme_font_size_override("font_size", font_size)
	node.add_theme_color_override("font_color", color)
	parent.add_child(node)
	return node

static func icon(parent: Control, texture: Texture2D, side: int = 32, hint: String = "") -> TextureRect:
	# Icon tiles are 32 px on a 16-cell grid; only multiples of 16 keep every cell the same size.
	side = maxi(16, roundi(side / 16.0) * 16)
	var node := TextureRect.new()
	node.texture = texture
	node.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	node.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	node.custom_minimum_size = Vector2(side, side)
	node.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE if hint.is_empty() else Control.MOUSE_FILTER_STOP
	node.tooltip_text = hint
	parent.add_child(node)
	return node

static func action_button(button: Button, symbol: String, hint: String) -> void:
	button.text = ""
	button.icon = Icons.get_symbol(symbol)
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.custom_minimum_size = Vector2(44, 40)
	button.tooltip_text = hint
	button.accessibility_name = hint

static func recipe_button(parent: Control, id: String, caption: String, selected: bool) -> Button:
	var b := Button.new()
	b.icon = Icons.get_icon(id)
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.custom_minimum_size = Vector2(54, 54)
	b.tooltip_text = caption
	b.accessibility_name = caption
	var empty := StyleBoxEmpty.new()
	empty.content_margin_left = 6
	empty.content_margin_right = 6
	empty.content_margin_top = 6
	empty.content_margin_bottom = 6
	var focus := StyleBoxEmpty.new()
	b.add_theme_stylebox_override("focus", focus)
	if selected:
		var sel := PanelStyle.make_chamfer_panel(2, 2, PanelStyle.MINT, PanelStyle.MINT, 6, 6)
		var sel_hover := PanelStyle.make_chamfer_panel(2, 2, Color("#a9eed3"), Color("#a9eed3"), 6, 6)
		var sel_pressed := PanelStyle.make_chamfer_panel(2, 2, Color("#6fd6b0"), Color("#6fd6b0"), 6, 6)
		b.add_theme_stylebox_override("normal", sel)
		b.add_theme_stylebox_override("hover", sel_hover)
		b.add_theme_stylebox_override("pressed", sel_pressed)
		b.add_theme_stylebox_override("disabled", sel)
	else:
		var hov := PanelStyle.make_chamfer_panel(2, 2, PanelStyle.PAPER_WELL_HOT, PanelStyle.PAPER_WELL_HOT, 6, 6)
		var prs := PanelStyle.make_chamfer_panel(2, 2, PanelStyle.MINT, PanelStyle.MINT, 6, 6)
		b.add_theme_stylebox_override("normal", empty)
		b.add_theme_stylebox_override("hover", hov)
		b.add_theme_stylebox_override("pressed", prs)
		b.add_theme_stylebox_override("disabled", empty)
	parent.add_child(b)
	return b

# Use the same preview and masking rules in the forge, mortar and backpack drawer.
static func preview_note(recipe: Dictionary) -> String:
	var station := ""
	match recipe.kind:
		"craft":
			station = ItemDatabase.get_station_tier_name(CraftChainResolver.get_recipe_station_tier(recipe))
		"alchemy":
			station = "炼药台"
		"mortar":
			station = "捣药"
	var hint := RecipeUnlockManager.unlock_hint(recipe.id)
	return hint if station.is_empty() else "%s · %s" % [station, hint]

static func add_locked_recipes(parent: Control, recipes: Array[Dictionary], selected_id: String,
		busy: bool, select: Callable, on_enter: Callable, on_exit: Callable, drawer := false) -> void:
	for recipe in recipes:
		var hidden := RecipeUnlockManager.recipe_state(recipe) == RecipeUnlockManager.RecipeState.HIDDEN
		var title := "???"
		var note := RecipeUnlockManager.unlock_hint(recipe.id) if hidden else preview_note(recipe)
		var ingredients := PackedStringArray()
		if not hidden:
			var output := ItemDatabase.get_item(recipe.output_id)
			title = output.display_name if output != null else String(recipe.name)
			for part in ItemDatabase.recipe_inputs(recipe):
				var item := ItemDatabase.get_item(part.item_id)
				var part_name := item.display_name if item != null else String(part.item_id)
				ingredients.append("%s ×%s" % [part_name, ItemInstance.format_units(float(part.count))])
		var caption := title if hidden else "预览 · " + title
		var info := note if hidden else note + "\n" + "、".join(ingredients)
		var button := Button.new() if drawer or hidden else recipe_button(parent, recipe.output_id, caption, selected_id == recipe.id)
		button.name = "LockedRecipeRow"
		button.accessibility_name = caption + "  " + info
		button.tooltip_text = ""
		button.set_meta("locked_info", {"title": caption, "body": info, "accent": PanelStyle.GOLD})
		button.disabled = hidden or busy
		if drawer or hidden:
			parent.add_child(button)
			button.custom_minimum_size = Vector2(54, 54)
			button.add_theme_stylebox_override("disabled", PanelStyle.recessed_slot_box(PanelStyle.PAPER_WELL, 4, 4, 2, 2))
			button.add_theme_font_size_override("font_size", 14)
			button.text = caption
			button.clip_text = true
			if drawer:
				button.alignment = HORIZONTAL_ALIGNMENT_LEFT
				button.icon = Icons.get_symbol("mystery") if hidden else Icons.get_icon(recipe.output_id)
				button.add_theme_color_override("font_color", PanelStyle.GOLD)
		else:
			var badge := label(button, "预览", 11, PanelStyle.GOLD)
			badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
			badge.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
			badge.add_theme_constant_override("outline_size", 4)
			badge.add_theme_color_override("font_outline_color", Color("#27212d"))
		if not hidden:
			button.set_meta("locked_recipe_id", recipe.id)
			button.pressed.connect(select.bind(String(recipe.id)))
		button.mouse_entered.connect(on_enter.bind(button))
		button.mouse_exited.connect(on_exit.bind(button))

# A shared tile lets both workbenches stamp the same stepped rings at integer scale.
const RING_CENTER := 32
static var _ring_texture: Texture2D

static func _stage_ring() -> Texture2D:
	if _ring_texture != null:
		return _ring_texture
	var side := RING_CENTER * 2 + 1
	var image := Image.create_empty(side, side, false, Image.FORMAT_RGBA8)
	var inner := Color(PanelStyle.MINT, 0.19)
	var outer := Color(PanelStyle.MINT, 0.10)
	var ornament := Color(PanelStyle.MUTED, 0.45)
	for y in side:
		for x in side:
			var dx := absi(x - RING_CENTER)
			var dy := absi(y - RING_CENTER)
			var radius := roundi(sqrt(float(dx * dx + dy * dy)))
			# Four open diamond rivets sit on the outer ring.
			var rivet_distance := absi(maxi(dx, dy) - 29) + mini(dx, dy)
			if rivet_distance == 2:
				image.set_pixel(x, y, ornament)
			elif rivet_distance > 2:
				if radius == 26:
					image.set_pixel(x, y, inner)
				elif radius == 29:
					image.set_pixel(x, y, outer)
	_ring_texture = ImageTexture.create_from_image(image)
	return _ring_texture

static func ring_stage(holder: Control) -> void:
	var backdrop := Control.new()
	backdrop.name = "PixelRingBackdrop"
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	backdrop.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	holder.add_child(backdrop)
	var ring := _stage_ring()
	backdrop.draw.connect(func():
		var fit := floori(minf(backdrop.size.x, backdrop.size.y) / ring.get_width())
		if fit < 1:
			return
		var extent := ring.get_size() * fit
		var origin := ((backdrop.size - extent) * 0.5).floor()
		backdrop.draw_texture_rect(ring, Rect2(origin, extent), false)
	)
	backdrop.resized.connect(backdrop.queue_redraw)
