extends ConfirmationDialog

var _caption := Label.new()
var _amount := LineEdit.new()
var _limit := 0.0
var _limit_text := ""
var _commit: Callable

func _ready() -> void:
	title = "分装液体"
	theme = UIPanelStyle.get_pixel_theme()
	ok_button_text = "分装"
	cancel_button_text = "取消"
	var fields := VBoxContainer.new()
	add_child(fields)
	fields.add_child(_caption)
	_amount.placeholder_text = "输入份数，例如 0.25"
	fields.add_child(_amount)
	_amount.text_changed.connect(func(_value): get_ok_button().disabled = not _valid_amount())
	register_text_enter(_amount)
	var all := add_button("全部可装入", true)
	all.pressed.connect(func(): _finish(_limit))
	confirmed.connect(func():
		if _valid_amount():
			_finish(_entered_units())
	)
	canceled.connect(func(): _commit = Callable())
	get_parent().visibility_changed.connect(func():
		if not get_parent().is_visible_in_tree():
			hide()
			_commit = Callable()
	)

func choose(target: ItemInstance, limit: float, commit: Callable) -> void:
	if limit <= 0.0:
		return
	_limit = limit
	_commit = commit
	_limit_text = String.num_scientific(limit) if limit < 0.000001 else str(limit)
	_caption.text = "%s · 最多可分装 %s 份" % [target.get_def().display_name, _limit_text]
	_amount.text = "1" if limit >= 1.0 else _limit_text
	get_ok_button().disabled = not _valid_amount()
	popup_centered(Vector2i(320, 150))
	_amount.grab_focus()
	_amount.select_all()

func _entered_units() -> float:
	# Use the exact remaining volume when the player enters the displayed maximum.
	return _limit if _amount.text == _limit_text else _amount.text.to_float()

func _valid_amount() -> bool:
	var units := _entered_units()
	return _amount.text.is_valid_float() and is_finite(units) and units > 0.0 and units <= _limit

func _finish(units: float) -> void:
	var commit := _commit
	_commit = Callable()
	hide()
	if commit.is_valid():
		commit.call(units)
