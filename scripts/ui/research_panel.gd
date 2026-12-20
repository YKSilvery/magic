extends Control

signal closed
signal prototype_used(message: String)

const Workshop := preload("res://scripts/ui/workshop_ui.gd")
const Style := preload("res://scripts/ui/ui_panel_style.gd")
const Icons := preload("res://scripts/ui/pixel_icons.gd")
const Altar := preload("res://scripts/world/cognition_altar.gd")
const Experimental := preload("res://scripts/world/experimental_altar.gd")
const Catalog := preload("res://scripts/systems/wand_module_catalog.gd")
const CRYSTAL := "cognition_crystal"

var _altar: Altar
var _player: Node3D
var _inventory: Inventory
var _selected := ""
var _loaded := false
var _choices: Array[String] = []
var _board: Control
var _source: Button
var _crystal: Button
var _outputs: Array[Button] = []
var _submit: Button
var _message: Label
var _stock: Label
var _heading: Label
var _tooltip: HoverTooltip
var _hovered: Button

func _ready() -> void:
	name = "ResearchPanel"
	hide()
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	theme = Style.get_pixel_theme()
	var column := VBoxContainer.new()
	add_child(column)
	column.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	column.add_theme_constant_override("separation", 8)
	var row := HBoxContainer.new()
	column.add_child(row)
	_heading = Workshop.label(row, "构件转换", 18, Style.INK)
	var tip := Workshop.label(row, "按住 Shift 查看性质", 15, Style.MUTED)
	tip.size_flags_horizontal = SIZE_EXPAND_FILL
	tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_board = Control.new()
	_board.size_flags_vertical = SIZE_EXPAND_FILL
	column.add_child(_board)
	_board.draw.connect(_draw_board)
	_board.resized.connect(_layout)
	_source = _slot(_board, "Input")
	_source.pressed.connect(_remove_input)
	for i in 3:
		var slot := _slot(_board, "Choice%d" % i)
		slot.pressed.connect(_claim.bind(i))
		_outputs.append(slot)
	_message = Workshop.label(column, "", 16, Style.INK)
	_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	column.add_child(footer)
	_crystal = _slot(footer, "Crystal")
	_crystal.custom_minimum_size = Vector2(54, 54)
	_crystal.pressed.connect(_toggle_crystal)
	_stock = Workshop.label(footer, "", 16, Style.INK)
	_stock.size_flags_horizontal = SIZE_EXPAND_FILL
	_submit = Button.new()
	_submit.custom_minimum_size = Vector2(138, 42)
	_submit.size_flags_vertical = SIZE_SHRINK_CENTER
	Style.accent_button(_submit)
	_submit.pressed.connect(_submit_inputs)
	footer.add_child(_submit)
	_tooltip = HoverTooltip.new()
	_tooltip.top_level = true
	_tooltip.z_index = 220
	add_child(_tooltip)
	_tooltip.hide()

func _slot(parent: Control, key: String) -> Button:
	var button := Button.new()
	button.name = key
	button.focus_mode = FOCUS_NONE
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.expand_icon = true
	button.texture_filter = TEXTURE_FILTER_NEAREST
	button.add_theme_color_override("font_disabled_color", Style.SLATE_SOFT)
	button.add_theme_stylebox_override("normal", Style.pixel_button_box(Style.WELL, "pressed", 7, 7))
	button.add_theme_stylebox_override("disabled", Style.pixel_button_box(Style.WELL, "pressed", 7, 7))
	button.add_theme_stylebox_override("hover", Style.pixel_button_box(Style.PAPER_WELL_HOT, "pressed", 7, 7))
	button.mouse_entered.connect(func(): _hovered = button)
	button.mouse_exited.connect(func():
		if _hovered == button:
			_hovered = null
	)
	parent.add_child(button)
	return button

func _layout() -> void:
	if _outputs.size() != 3:
		return
	var side := clampf(floorf(_board.size.y / 4.5), 40, 68)
	var radius := clampf((_board.size.y - side - 16.0) / 1.5, 0.0, minf(_board.size.x * 0.39, 178.0))
	var center := _board.size * 0.5
	center.y += radius * 0.25
	_source.size = Vector2.ONE * (side + 8)
	_source.position = (center - _source.size * 0.5).round()
	for i in 3:
		var vertex := center + Vector2.UP.rotated(i * TAU / 3.0) * radius
		_outputs[i].size = Vector2.ONE * side
		_outputs[i].position = (vertex - _outputs[i].size * 0.5).round()
	_board.queue_redraw()

func _draw_board() -> void:
	var center := _source.get_rect().get_center()
	var color := Style.LINE if _choices.is_empty() else Color("#609a82")
	for i in 3:
		var a := _outputs[i].get_rect().get_center()
		var b := _outputs[(i + 1) % 3].get_rect().get_center()
		_board.draw_line(a, b, color, 3)
		_board.draw_dashed_line(a, center, color, 2, 6)
		var mid := a.lerp(b, 0.5)
		_board.draw_colored_polygon(PackedVector2Array([mid + Vector2.UP * 6, mid + Vector2.RIGHT * 6, mid + Vector2.DOWN * 6, mid + Vector2.LEFT * 6]), color)

func open_for(altar: Node3D, inventory: Inventory, player: Node3D) -> void:
	if visible:
		close_panel()
	_altar = altar as Altar
	if _altar == null or not _altar.available_to(player):
		return
	_player = player
	_inventory = inventory
	_heading.text = "构件转换 · 一次性" if altar is Experimental else "构件转换"
	if not inventory.inventory_changed.is_connected(_refresh):
		inventory.inventory_changed.connect(_refresh)
	_loaded = false
	_selected = ""
	show()
	_refresh()

func close_panel() -> void:
	if visible:
		hide()
		_inventory.inventory_changed.disconnect(_refresh)
		_hovered = null
		_tooltip.hide_tooltip(true)
		_altar = null
		closed.emit()

func _valid() -> bool:
	return visible and is_instance_valid(_altar) and _altar.available_to(_player)

func _process(_dt: float) -> void:
	if not visible:
		return
	if not _valid():
		close_panel()
		return
	if _hovered == null or not _hovered.is_visible_in_tree() or not _hovered.has_meta("inspection"):
		_tooltip.hide_tooltip()
		return
	_tooltip.show_info(_hovered.get_meta("inspection"), Input.is_key_pressed(KEY_SHIFT), get_viewport().get_mouse_position())

func _toggle_crystal() -> void:
	_loaded = not _loaded
	_refresh()

func _remove_input() -> void:
	_selected = ""
	_refresh()

func try_drop_external_item(inst: ItemInstance, global_pos: Vector2) -> bool:
	if inst == null:
		return false
	var slot := _crystal if inst.item_id == CRYSTAL else _source
	return slot.get_global_rect().has_point(global_pos) and try_quick_insert_external_item(inst)

func try_quick_insert_external_item(inst: ItemInstance) -> bool:
	if not _valid() or inst == null or not _choices.is_empty():
		return false
	if not _inventory.stacks.has(inst):
		_message.text = "请先将物品放回背包"
		return false
	if inst.item_id == CRYSTAL:
		_loaded = true
	elif Catalog.is_exchangeable(inst.item_id):
		_selected = inst.item_id
	elif inst.get_def().is_wand_module():
		_message.text = Inventory.MODULE_EXCHANGE_REQUIREMENT
		return false
	else:
		_message.text = "请选择引液杖构件或认知水晶"
		return false
	_refresh()
	return true

func _set_item(slot: Button, id: String, hint: String) -> void:
	slot.icon = null if id.is_empty() else Icons.get_icon(id)
	slot.text = hint if id.is_empty() else ""
	slot.mouse_default_cursor_shape = CURSOR_ARROW if slot.disabled else CURSOR_POINTING_HAND
	if id.is_empty():
		slot.remove_meta("inspection")
		slot.accessibility_name = hint
		return
	var def := ItemDatabase.get_item(id)
	slot.accessibility_name = def.display_name
	if def.is_wand_module():
		slot.set_meta("inspection", WandAssemblyUI.build_module_tooltip(id))
	else:
		slot.set_meta("inspection", {"title": def.display_name, "body": def.description, "accent": Style.GOLD})

func _refresh() -> void:
	_choices = _inventory.get_module_exchange_choices()
	var picking := not _choices.is_empty()
	var crystals := _inventory.get_item_count(CRYSTAL)
	if picking or crystals == 0:
		_loaded = false
	if picking or (not _selected.is_empty() and _inventory.get_item_count(_selected) == 0):
		_selected = ""
	for i in 3:
		var slot := _outputs[i]
		slot.disabled = not picking
		_set_item(slot, _choices[i] if picking else "", "?")
	_source.disabled = _selected.is_empty()
	_set_item(_source, _selected, "选一" if picking else "构件")
	_crystal.disabled = picking or crystals == 0
	_set_item(_crystal, CRYSTAL if _loaded else "", "＋" if not picking else "")
	_stock.text = "认知水晶 ×1   ·   持有 %d" % crystals if not picking else "已消耗构件和水晶"
	_submit.text = "等待选择" if picking else "转换"
	_submit.disabled = picking or _selected.is_empty() or not _loaded
	if picking:
		_message.text = "点击领取一个构件，其余两个将销毁"
	elif _selected.is_empty():
		_message.text = "点击或拖入普通、罕见或稀有构件，同级三选一"
	else:
		var caption := ItemDatabase.get_item(_selected).display_name
		caption += "（%s）" % Catalog.RARITY_LABELS[Catalog.get_rarity(_selected)]
		_message.text = caption + ("  ·  已就绪" if _loaded else ("  ·  点击底部槽位放入水晶" if crystals > 0 else "  ·  缺少认知水晶"))
	_layout()

func _submit_inputs() -> void:
	if not _valid() or _submit.disabled:
		return
	if _altar is Experimental:
		var shared := get_tree().get_first_node_in_group("shared_fixtures")
		if shared != null and shared.request_exchange(_altar, _selected):
			return
	begin_exchange(_altar, _selected, "local")

func begin_exchange(altar: Altar, item: String, owner_id: String) -> bool:
	if not _valid() or altar != _altar or item != _selected or not _loaded:
		return false
	var site := ""
	if altar is Experimental:
		if not altar.reserved_by.is_empty():
			_message.text = "这座祭坛已有待领取的构件。"
			return false
		site = altar.site_id()
		altar.reserved_by = owner_id
	var result := _inventory.begin_module_exchange(item, site)
	if result.ok:
		_selected = ""
		_loaded = false
	elif altar is Experimental:
		altar.reserved_by = ""
	_refresh()
	_message.text = result.get("message", result.get("reason", _message.text))
	return result.ok

func _claim(index: int) -> void:
	if not _valid() or index < 0 or index >= _choices.size():
		return
	var result := _inventory.claim_module_exchange(_choices[index])
	if result.ok and not result.site.is_empty():
		var origin := Experimental.find_site(get_tree(), result.site) as Experimental
		if origin != null:
			var here := origin == _altar
			var shared := get_tree().get_first_node_in_group("shared_fixtures")
			if shared != null:
				shared.on_exchange_claimed(origin)
			origin.consume()
			if here:
				close_panel()
				prototype_used.emit(result.message)
				return
	_refresh()
	_message.text = result.get("message", result.get("reason", ""))
