extends ConfirmationDialog

var _caption := Label.new()
var _charge := AmountSlider.new()
var _selection := Label.new()
var _limit := 0.0
var _action := ""
var _commit: Callable

func _ready() -> void:
	theme = UIPanelStyle.get_pixel_theme()
	cancel_button_text = "取消"
	var fields := VBoxContainer.new()
	add_child(fields)
	fields.add_child(_caption)
	fields.add_child(_charge)
	fields.add_child(_selection)
	_charge.value_changed.connect(_update_selection)
	var all := add_button("全部可装入", true)
	all.pressed.connect(func(): _finish(_limit))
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

func choose(source: ItemInstance, target: ItemInstance, limit: float, commit: Callable) -> void:
	choose_from(source.get_def().display_name, source.get_container_capacity(),
		source.get_contents_total_units(), target, limit, commit)

func choose_from(source_name: String, capacity: float, filled: float, target: ItemInstance, limit: float, commit: Callable) -> void:
	var selectable := minf(minf(filled, capacity), limit)
	if selectable <= 0.0:
		return
	_limit = selectable
	_commit = commit
	var charging := target.get_def().is_chargeable_weapon()
	title = "武器充能" if charging else "分装液体"
	_action = "充能" if charging else "分装"
	ok_button_text = _action
	_caption.text = "%s → %s" % [source_name, target.get_def().display_name]
	_charge.configure(capacity, minf(filled, capacity), _limit)
	_update_selection(_charge.value)
	popup_centered(Vector2i(350, 164))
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
	const TRACK_HEIGHT := 12.0
	const TRACK_WIDTH := 300.0
	const SELECTED := Color("#53c8ed")
	var _filled := 0.0
	var _selectable := 0.0
	var _dragging := false

	func _ready() -> void:
		custom_minimum_size = Vector2(TRACK_WIDTH + EDGE * 2.0, 30.0)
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
		focus_entered.connect(queue_redraw)
		focus_exited.connect(queue_redraw)
		gui_input.connect(_handle_input)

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
		var units := clampf((x - EDGE) / TRACK_WIDTH, 0.0, 1.0) * max_value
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

	func _draw() -> void:
		var track := Rect2(Vector2(EDGE, (size.y - TRACK_HEIGHT) * 0.5), Vector2(TRACK_WIDTH, TRACK_HEIGHT))
		draw_rect(track, Color("#5a6370"))
		draw_rect(Rect2(track.position, Vector2(TRACK_WIDTH * _filled / max_value, TRACK_HEIGHT)), Color.WHITE)
		var selected_width := TRACK_WIDTH * value / max_value
		draw_rect(Rect2(track.position, Vector2(selected_width, TRACK_HEIGHT)), SELECTED)
		for unit in range(1, ceili(max_value)):
			var x := track.position.x + TRACK_WIDTH * unit / max_value
			draw_line(Vector2(x, track.position.y), Vector2(x, track.end.y), Color("#333a44"), 1.0)
		var thumb := Rect2(track.position + Vector2(selected_width - 3.0, -4.0), Vector2(6.0, TRACK_HEIGHT + 8.0))
		draw_rect(thumb.grow(1.0), Color("#202733"))
		draw_rect(thumb, SELECTED)
		if has_focus():
			draw_rect(track.grow(5.0), SELECTED, false)
