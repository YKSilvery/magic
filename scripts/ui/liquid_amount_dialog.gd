extends ConfirmationDialog

var _caption := Label.new()
var _charge := AmountSlider.new()
var _selection := Label.new()
var _limit := 0.0
var _action := ""
var _commit: Callable

func _ready() -> void:
	unresizable = true
	canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	theme = UIPanelStyle.get_pixel_theme()
	cancel_button_text = "取消"

	# One paper sheet: the window border (which also covers the title bar) carries the slate outline,
	# the content panel is the same paper without a second frame.
	add_theme_stylebox_override("panel", UIPanelStyle.make_chamfer_panel(2, 2, UIPanelStyle.PAPER, UIPanelStyle.PAPER, 16, 14))
	add_theme_constant_override("title_height", 40)
	add_theme_constant_override("close_h_offset", 40)
	add_theme_constant_override("close_v_offset", 36)
	var sheet := _sheet_border()
	add_theme_stylebox_override("embedded_border", sheet)
	add_theme_stylebox_override("embedded_unfocused_border", sheet)
	add_theme_color_override("title_color", UIPanelStyle.CREAM)
	add_theme_color_override("title_outline_modulate", Color(0, 0, 0, 0))
	add_theme_constant_override("title_outline_size", 0)
	add_theme_font_size_override("title_font_size", 18)
	var close_icon := UIPanelStyle.Icons.get_symbol("close")
	add_theme_icon_override("close", close_icon)
	add_theme_icon_override("close_pressed", close_icon)
	add_theme_constant_override("buttons_separation", 10)

	var fields := VBoxContainer.new()
	fields.add_theme_constant_override("separation", 10)
	add_child(fields)

	_caption.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption.add_theme_font_size_override("font_size", 18)
	_caption.add_theme_color_override("font_color", UIPanelStyle.CREAM)
	fields.add_child(_caption)

	var well := PanelContainer.new()
	# Spacing only: the slider draws its own recessed track.
	var well_pad := StyleBoxEmpty.new()
	well_pad.content_margin_left = 10
	well_pad.content_margin_right = 10
	well_pad.content_margin_top = 8
	well_pad.content_margin_bottom = 8
	well.add_theme_stylebox_override("panel", well_pad)
	well.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	well.add_child(_charge)
	fields.add_child(well)

	_selection.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_selection.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_selection.add_theme_font_size_override("font_size", 16)
	_selection.add_theme_color_override("font_color", UIPanelStyle.MUTED)
	fields.add_child(_selection)

	_charge.value_changed.connect(_update_selection)

	var all := add_button("全部可装入", true)
	all.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	all.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	all.pressed.connect(func(): _finish(_limit))

	var ok_btn := get_ok_button()
	UIPanelStyle.accent_button(ok_btn)
	ok_btn.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ok_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	var cancel_btn := get_cancel_button()
	cancel_btn.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	cancel_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	# Secondary actions are plain paper wells from the theme, padded like the accent button.
	for secondary: Button in [cancel_btn, all]:
		secondary.add_theme_stylebox_override("normal", UIPanelStyle.make_chamfer_panel(2, 2, UIPanelStyle.WELL, UIPanelStyle.WELL, 12, 6))
		secondary.add_theme_stylebox_override("hover", UIPanelStyle.make_chamfer_panel(2, 2, UIPanelStyle.PAPER_WELL_HOT, UIPanelStyle.PAPER_WELL_HOT, 12, 6))
		secondary.add_theme_stylebox_override("pressed", UIPanelStyle.make_chamfer_panel(2, 2, UIPanelStyle.MINT, UIPanelStyle.MINT, 12, 6))

	confirmed.connect(func():
		if _charge.value > 0.0:
			_finish(_charge.value)
	)
	canceled.connect(func(): _commit = Callable())
	get_parent().visibility_changed.connect(func():
		if not get_parent().is_visible_in_tree():
			hide()
			_commit = Callable()
	)

# The shared collage card, grown to cover the title bar.
func _sheet_border() -> StyleBox:
	var box := UIPanelStyle.CollageBox.new()
	box.full = false
	var title_h := float(get_theme_constant("title_height"))
	box.grow = [4.0, title_h + 4.0, 4.0, 4.0]
	return box

func choose(source: ItemInstance, target: ItemInstance, limit: float, commit: Callable) -> void:
	choose_from(source.get_def().display_name, source.get_container_capacity(),
		source.get_contents_total_units(), target, limit, commit)

func choose_from(source_name: String, capacity: float, filled: float, target: ItemInstance, limit: float, commit: Callable, action := "") -> void:
	var selectable := minf(minf(filled, capacity), limit)
	if selectable <= 0.0:
		return
	_limit = selectable
	_commit = commit
	var charging := target.get_def().is_chargeable_weapon()
	title = "武器充能" if charging else "分装液体"
	_action = "充能" if charging else "分装"
	if not action.is_empty():
		title = action
		_action = action
	ok_button_text = _action
	_caption.text = "%s → %s" % [source_name, target.get_def().display_name]
	_charge.configure(capacity, minf(filled, capacity), _limit)
	_update_selection(_charge.value)
	popup_centered(Vector2i(392, 212))
	_charge.grab_focus()

func _update_selection(_units: float) -> void:
	_selection.text = "%s %s / %s 份" % [_action, _format_units(_charge.value), _format_units(_limit)]
	get_ok_button().disabled = _charge.value <= 0.0

func _format_units(units: float) -> String:
	return String.num_scientific(units) if units > 0.0 and units < 0.000001 else String.num(units, 6)

func _finish(units: float) -> void:
	var commit := _commit
	_commit = Callable()
	hide()
	if commit.is_valid():
		commit.call(units)


class AmountSlider extends HSlider:
	const EDGE := 6.0
	const TRACK_HEIGHT := 14.0
	const TRACK_WIDTH := 300.0
	# Empty capacity trough is a recessed warm stone bar; liquid in source is a cool pale band; chosen dose is mint.
	const TRACK_BG := Color("#cfc6b2")
	const TRACK_TOP_SHADE := Color("#bfb59f")
	const FILLED_BASE := Color("#b5c7bf")
	const SELECTED := Color("#8fe6c4")
	const SELECTED_EDGE := Color("#4fbf98")
	var _filled := 0.0
	var _selectable := 0.0
	var _dragging := false

	func _ready() -> void:
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		custom_minimum_size = Vector2(TRACK_WIDTH + EDGE * 2.0, 32.0)
		size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		accessibility_name = "转移份数"
		tooltip_text = "每格一份，可拖动选择小数。"
		var empty := StyleBoxEmpty.new()
		for style in ["slider", "grabber_area", "grabber_area_highlight"]:
			add_theme_stylebox_override(style, empty)
		var marker := GradientTexture2D.new()
		marker.width = int(EDGE * 2.0)
		marker.height = 2
		var gradient := Gradient.new()
		gradient.colors = PackedColorArray([Color.TRANSPARENT, Color.TRANSPARENT])
		marker.gradient = gradient
		for icon in ["grabber", "grabber_highlight", "grabber_disabled"]:
			add_theme_icon_override(icon, marker)
		step = 0.0
		value_changed.connect(_limit_and_redraw)
		resized.connect(queue_redraw)
		focus_entered.connect(queue_redraw)
		focus_exited.connect(queue_redraw)
		gui_input.connect(_handle_input)

	func _track_width() -> float:
		return maxf(40.0, size.x - EDGE * 2.0) if size.x > EDGE * 2.0 + 40.0 else TRACK_WIDTH

	func configure(capacity: float, filled: float, selectable: float) -> void:
		_dragging = false
		_filled = filled
		_selectable = selectable
		max_value = capacity
		set_value_no_signal(minf(1.0, _selectable))
		queue_redraw()

	func _limit_and_redraw(units: float) -> void:
		if units > _selectable:
			set_value_no_signal(_selectable)
		queue_redraw()

	func _handle_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			_dragging = event.pressed
			if _dragging:
				grab_focus()
				_select_position(event.position.x)
			accept_event()
		elif event is InputEventMouseMotion and _dragging:
			_select_position(event.position.x)
			accept_event()
		elif event is InputEventKey and event.pressed:
			_handle_key(event)

	func _select_position(x: float) -> void:
		var track_w := _track_width()
		var units := clampf((x - EDGE) / track_w, 0.0, 1.0) * max_value
		value = minf(units, _selectable)

	func _handle_key(event: InputEventKey) -> void:
		if event.keycode == KEY_LEFT or event.keycode == KEY_RIGHT:
			var right := event.keycode == KEY_RIGHT
			if event.shift_pressed:
				var increment := minf(0.05, _selectable / 10.0)
				value = clampf(value + (increment if right else -increment), 0.0, _selectable)
			else:
				var next := floorf(value) + 1.0 if right else ceilf(value) - 1.0
				value = clampf(next, 0.0, _selectable)
			accept_event()
		elif event.keycode == KEY_HOME or event.keycode == KEY_END:
			value = _selectable if event.keycode == KEY_END else 0.0
			accept_event()

	func _snap2(v: float) -> float:
		return roundf(v * 0.5) * 2.0

	func _draw() -> void:
		var px := 2.0
		var track_w := _track_width()
		var track_y := _snap2((size.y - TRACK_HEIGHT) * 0.5)
		var track := Rect2(Vector2(EDGE, track_y), Vector2(track_w, TRACK_HEIGHT))

		# Stepped 2 px pale hairline focus ring, clear of the thumb.
		if has_focus():
			var focus_box := track.grow(px * 4.0)
			var ink := UIPanelStyle.LINE
			draw_rect(Rect2(focus_box.position.x + px, focus_box.position.y, focus_box.size.x - px * 2.0, px), ink)
			draw_rect(Rect2(focus_box.position.x + px, focus_box.end.y - px, focus_box.size.x - px * 2.0, px), ink)
			draw_rect(Rect2(focus_box.position.x, focus_box.position.y + px, px, focus_box.size.y - px * 2.0), ink)
			draw_rect(Rect2(focus_box.end.x - px, focus_box.position.y + px, px, focus_box.size.y - px * 2.0), ink)

		# Recessed full-capacity background track with 2 px chamfered corners and subtle top inset shade.
		draw_rect(Rect2(track.position.x + px, track.position.y, track.size.x - px * 2.0, track.size.y), TRACK_BG)
		draw_rect(Rect2(track.position.x, track.position.y + px, track.size.x, track.size.y - px * 2.0), TRACK_BG)
		draw_rect(Rect2(track.position.x + px, track.position.y, track.size.x - px * 2.0, px), TRACK_TOP_SHADE)

		var safe_max := maxf(max_value, 0.0001)
		var filled_w := clampf(_snap2(track_w * _filled / safe_max), 0.0, track_w)
		if filled_w > 0.0:
			draw_rect(Rect2(track.position, Vector2(filled_w, TRACK_HEIGHT)), FILLED_BASE)

		var selected_w := clampf(_snap2(track_w * value / safe_max), 0.0, track_w)
		if selected_w > 0.0:
			draw_rect(Rect2(track.position, Vector2(selected_w, TRACK_HEIGHT)), SELECTED)
			draw_rect(Rect2(Vector2(track.position.x, track.end.y - px), Vector2(selected_w, px)), SELECTED_EDGE)

		# 2 px paper notches split the track into whole units.
		for unit in range(1, ceili(max_value)):
			var nx := _snap2(track.position.x + track_w * float(unit) / safe_max)
			if nx > track.position.x and nx < track.end.x - px:
				draw_rect(Rect2(Vector2(nx, track.position.y), Vector2(px, TRACK_HEIGHT)), UIPanelStyle.SURFACE)

		# Slate pixel thumb with chamfered ends and a paper core line.
		var thumb_cx := _snap2(track.position.x + selected_w)
		var thumb_w := 8.0
		var thumb_h := TRACK_HEIGHT + 8.0
		var thumb_x := thumb_cx - thumb_w * 0.5
		var thumb_y := track.position.y - 4.0
		draw_rect(Rect2(thumb_x, thumb_y + px, thumb_w, thumb_h - px * 2.0), UIPanelStyle.INK)
		draw_rect(Rect2(thumb_x + px, thumb_y, thumb_w - px * 2.0, thumb_h), UIPanelStyle.INK)
		draw_rect(Rect2(thumb_x + px * 1.0, thumb_y + px * 3.0, px * 2.0, thumb_h - px * 6.0), UIPanelStyle.SURFACE)
