extends Control

signal closed

const Workshop = preload("res://scripts/ui/workshop_ui.gd")
const Style = preload("res://scripts/ui/ui_panel_style.gd")
const Icons = preload("res://scripts/ui/pixel_icons.gd")
const Altar = preload("res://scripts/world/cognition_altar.gd")

var _altar: Altar
var _player: Node3D
var _inventory: Inventory
var _selected := ""
var _samples: GridContainer
var _submit: Button
var _message: Label
var _crystal: TextureRect

func _ready() -> void:
	name = "ResearchPanel"
	hide()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = Style.get_pixel_theme()
	var frame := PanelContainer.new()
	add_child(frame)
	Style.add_backdrop_bands(self, frame)
	Style.frame(frame)
	Workshop.fit_frame(self, frame, Vector2(410, 238))
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	frame.add_child(column)
	var header := HBoxContainer.new()
	column.add_child(header)
	_crystal = Workshop.icon(header, Icons.get_icon("cognition_crystal"), 38, "认知水晶 ×1")
	var caption := Workshop.label(header, "认知祭坛", 21, Style.CREAM)
	caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var close := Button.new()
	header.add_child(close)
	Workshop.action_button(close, "close", "关闭")
	close.pressed.connect(close_panel)
	Style.pin_close(close, frame)
	# Samples sit in one flat well; tone alone separates them from the sheet.
	var shelf := PanelContainer.new()
	shelf.size_flags_vertical = Control.SIZE_EXPAND_FILL
	Style.inset(shelf)
	column.add_child(shelf)
	_samples = GridContainer.new()
	_samples.columns = 6
	_samples.add_theme_constant_override("h_separation", 6)
	_samples.add_theme_constant_override("v_separation", 6)
	shelf.add_child(_samples)
	var footer := HBoxContainer.new()
	column.add_child(footer)
	footer.add_theme_constant_override("separation", 10)
	_message = Workshop.label(footer, "", 16, Style.GOLD)
	_message.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_submit = Button.new()
	footer.add_child(_submit)
	Workshop.action_button(_submit, "use", "投入认知水晶及选中的样本")
	Style.accent_button(_submit)
	_submit.pressed.connect(_research)

func open_for(altar: Node3D, inventory: Inventory, player: Node3D) -> void:
	_altar = altar as Altar
	if _altar == null or not _altar.available_to(player):
		return
	_player = player
	_inventory = inventory
	_selected = ""
	_message.text = ""
	show()
	_refresh()

func close_panel() -> void:
	if visible:
		hide()
		_altar = null
		closed.emit()

func _process(_dt: float) -> void:
	if visible and (not is_instance_valid(_altar) or not _altar.available_to(_player)):
		close_panel()

func _refresh() -> void:
	for child in _samples.get_children():
		_samples.remove_child(child)
		child.queue_free()
	var seen := {}
	for stack in _inventory.stacks:
		var def := stack.get_def()
		if def == null or def.category != "material" or stack.item_id == "cognition_crystal" or seen.has(stack.item_id):
			continue
		seen[stack.item_id] = true
		var id := stack.item_id
		var available := not RecipeUnlockManager.research_choices(id).is_empty()
		var hint := def.display_name + (" · 可作样本" if available else " · 可研究的配方已穷尽")
		var button := Workshop.recipe_button(_samples, id, hint, id == _selected)
		button.disabled = not available
		button.pressed.connect(func():
			_selected = id
			_message.text = ""
			_refresh()
		)
	var crystals := _inventory.get_item_count("cognition_crystal")
	_crystal.tooltip_text = "认知水晶 · 已有 %d / 需要 1" % crystals
	_crystal.modulate.a = 1.0 if crystals > 0 else 0.45
	_submit.disabled = crystals == 0 or not seen.has(_selected) or RecipeUnlockManager.research_choices(_selected).is_empty()
	if _message.text.is_empty() and _submit.disabled:
		if RecipeUnlockManager.research_choices().is_empty():
			_message.text = "当前没有可研究的未知高级配方"
			return
		_message.text = "需要认知水晶" if crystals == 0 else ("缺少研究样本" if seen.is_empty() else "请选择可研究的样本")

func _research() -> void:
	if not visible or not is_instance_valid(_altar) or not _altar.available_to(_player):
		close_panel()
		return
	var result := _inventory.discover_recipe(_selected)
	_message.text = result.get("message", result.get("reason", ""))
	_selected = ""
	_refresh()
