class_name RecipeUnlockBanner
extends Control

signal jump_requested(recipe_id: String, kind: String)
signal map_requested

const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")
const Icons = preload("res://scripts/ui/pixel_icons.gd")

const DISPLAY_DURATION: float = 6.5
const FADE_DURATION: float = 0.6
const TEXT_PADDING := 10.0

var _btn: Button
var _icon: TextureRect
var _title_lbl: Label

var _recipe_id: String = ""
var _kind: String = "craft"
var _timer: float = 0.0
var _pulse: float = 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	z_index = 95
	visible = false

	_btn = Button.new()
	_btn.name = "UnlockBannerButton"
	_btn.anchor_left = 0.5
	_btn.anchor_right = 0.5
	_btn.anchor_top = 1.0
	_btn.anchor_bottom = 1.0
	resized.connect(_fit_width)
	_fit_width()
	_btn.offset_top = -114.0
	_btn.offset_bottom = -58.0
	_btn.focus_mode = Control.FOCUS_NONE
	_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_btn.tooltip_text = "点击此框跳转查看新配方"
	_UIPanelStyle.apply_pixel_theme_overrides(_btn)
	_btn.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

	var normal := _UIPanelStyle.make_chamfer_panel(2, 2, _UIPanelStyle.PAPER, _UIPanelStyle.PAPER, 14, 8)
	var hover := _UIPanelStyle.make_chamfer_panel(2, 2, _UIPanelStyle.PAPER_WELL_HOT, _UIPanelStyle.PAPER_WELL_HOT, 14, 8)
	var pressed := _UIPanelStyle.make_chamfer_panel(2, 2, _UIPanelStyle.PAPER_WELL, _UIPanelStyle.PAPER_WELL, 14, 8)

	_btn.add_theme_stylebox_override("normal", normal)
	_btn.add_theme_stylebox_override("hover", hover)
	_btn.add_theme_stylebox_override("pressed", pressed)
	_btn.pressed.connect(_on_banner_clicked)
	add_child(_btn)

	var hbox := HBoxContainer.new()
	hbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hbox.offset_left = 14.0
	hbox.offset_right = -14.0
	hbox.offset_top = TEXT_PADDING
	hbox.offset_bottom = -TEXT_PADDING
	hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_theme_constant_override("separation", 12)
	hbox.alignment = BoxContainer.ALIGNMENT_CENTER
	_btn.add_child(hbox)

	_icon = TextureRect.new()
	_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_icon.custom_minimum_size = Vector2(36, 36)
	_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hbox.add_child(_icon)

	_title_lbl = Label.new()
	_title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title_lbl.add_theme_constant_override("line_spacing", 3)
	_title_lbl.add_theme_font_size_override("font_size", 17)
	_title_lbl.add_theme_color_override("font_color", _UIPanelStyle.INK)
	hbox.add_child(_title_lbl)
	# Grow upward on font changes and wrapping, keeping the bottom clear of the hotbar.
	hbox.minimum_size_changed.connect(func():
		_btn.offset_top = _btn.offset_bottom - hbox.get_combined_minimum_size().y - 2.0 * TEXT_PADDING
	)


func _fit_width() -> void:
	var half_width := minf(220.0, floorf(size.x * 0.5) - 12.0)
	_btn.offset_left = -half_width
	_btn.offset_right = half_width


func show_first_win(enemy: String, ids: Array[String]) -> void:
	show_unlock(ids[0])
	var names: Array[String] = []
	for id in ids:
		var recipe := ItemDatabase.get_recipe(id)
		names.append(ItemDatabase.get_item(recipe.output_id).display_name)
	_title_lbl.text = "首胜 · %s\n解锁：%s" % [ItemDatabase.FIRST_WINS[enemy].enemy, "、".join(names)]

func show_unlock(recipe_id: String, kind: String = "") -> void:
	var rec := ItemDatabase.get_recipe(recipe_id)
	if rec.is_empty():
		return
	_recipe_id = recipe_id
	_kind = kind if not kind.is_empty() else String(rec.get("kind", "craft"))
	var out_id := String(rec.get("output_id", ""))
	var rname := String(rec.get("name", recipe_id))
	var def := ItemDatabase.get_item(out_id)
	if def != null and not def.display_name.is_empty():
		rname = def.display_name
	_icon.texture = Icons.get_icon(out_id) if not out_id.is_empty() else Icons.get_symbol("mystery")
	_title_lbl.text = "解锁新的合成表 —— %s" % rname
	_btn.tooltip_text = "点击此框跳转至「%s」查看" % ("捣药" if _kind in ["mortar", "alchemy"] else "制作")
	_show_banner()

func show_tent_marked() -> void:
	_recipe_id = ""
	_kind = "map"
	_icon.texture = Icons.get_icon("old_electronic_record")
	_title_lbl.text = "已在地图上标出旧帐篷\n点击此处或按 M 查看地图"
	_btn.tooltip_text = "查看地图上的青色帐篷标记"
	_show_banner()

func _show_banner() -> void:
	_timer = DISPLAY_DURATION
	_pulse = 0.0
	modulate = Color(1.0, 1.0, 1.0, 1.0)
	visible = true


func hide_banner() -> void:
	visible = false
	_timer = 0.0
	_recipe_id = ""

func dismiss_map_notice() -> void:
	if showing_map_notice():
		hide_banner()

func showing_map_notice() -> bool:
	return visible and _kind == "map"


func _process(delta: float) -> void:
	if not visible:
		return
	_pulse += delta
	if _btn != null and _btn.is_hovered():
		_timer = maxf(_timer, 1.5)
	else:
		_timer -= delta
	if _timer <= 0.0:
		hide_banner()
		return
	var alpha := 1.0
	if _timer < FADE_DURATION:
		alpha = clampf(_timer / FADE_DURATION, 0.0, 1.0)
	modulate = Color(1.0, 1.0, 1.0, alpha)


func _on_banner_clicked() -> void:
	if showing_map_notice():
		hide_banner()
		map_requested.emit()
		return
	if _recipe_id.is_empty():
		return
	var rid := _recipe_id
	var k := _kind
	hide_banner()
	jump_requested.emit(rid, k)
