class_name InventoryUI
extends Control

const LiquidAmountDialog = preload("res://scripts/ui/liquid_amount_dialog.gd")
const _UIPanelStyle = preload("res://scripts/ui/ui_panel_style.gd")
const _InventoryGridWidget = preload("res://scripts/ui/inventory_grid_widget.gd")
const Workshop = preload("res://scripts/ui/workshop_ui.gd")
const _Icons = preload("res://scripts/ui/pixel_icons.gd")
const _CrackedVial = preload("res://scripts/data/cracked_vial.gd")
const CATEGORIES := {"all": "全部物品", "material": "材料", "consumable": "可食用", "tool": "工具", "weapon": "武器", "container": "容器", "station": "设施", "fuel": "燃料", "knowledge": "知识"}

signal drop_requested(stack_index: int, count: int)
signal main_hand_drop_requested()
signal hotbar_drop_requested(slot_index: int)
signal use_requested(stack_index: int)
signal record_requested(item: ItemInstance)
signal main_hand_use_requested(slot_index: int)
signal mortar_requested(stack_index: int)
signal empty_container_requested(stack_index: int)
signal open_crafting_requested()
signal wand_assembly_requested(wand: ItemInstance)
signal drag_world_state_changed(active: bool, item: ItemInstance, global_pos: Vector2, can_use_on_player: bool)
signal closed()

const BAR_LOW := Color("#e0675c")
const EMPTY_WAND_HINT := "未装液 · 点击装配"

const PANEL_TOP_MARGIN: float = 100.0
const PANEL_BOTTOM_MARGIN: float = 96.0
const LEFT_PANEL_MARGIN: float = 20.0
const LEFT_PANEL_WIDTH: float = 362.0
const RIGHT_PANEL_MARGIN: float = 20.0
const ANIM_OPEN_SEC: float = 0.18
const ANIM_CLOSE_SEC: float = 0.14
const ANIM_EXPAND_SEC: float = 0.20
const ANIM_CONTENT_FADE_SEC: float = 0.14
const ANIM_SLIDE_PX: float = 28.0

const MODE_TITLES := {
	"details": "物品详情",
	"transfer": "分装液体",
	"brewing": "研钵捣药",
	"crafting": "工作台制作",
	"wand": "引液杖装配",
	"research": "认知祭坛",
	"distiller": "蒸馏器",
	"record": "旧电子记录",
}
const WORKSPACES := ["brewing", "crafting", "wand", "research", "distiller", "record"]

var slime_stats: SlimeStats
var inventory: Inventory
var warp_controller: WarpController
var is_point_over_player_cb: Callable
var get_player_screen_pos_cb: Callable

var _left_panel: PanelContainer
var _right_panel: PanelContainer
var _capacity_meter: HBoxContainer
var _carry_bar: ProgressBar
var _slime_status: TextureRect
var _filter_box: HBoxContainer
var _category_buttons := {}
var _grid_widget: _InventoryGridWidget

var _right_back_btn: Button
var _right_title_lbl: Label
var _craft_shortcut_btn: Button
var _close_btn: Button

var _details_view: VBoxContainer
var _preview_frame: PanelContainer
var _preview_icon: TextureRect
var _preview_type_icon: TextureRect
var _preview_name_lbl: Label
var _preview_dur_bar: ProgressBar
var _preview_desc_lbl: Label
var _preview_props_panel: PanelContainer
var _preview_props_title_lbl: Label
var _preview_props_rows: VBoxContainer
var _preview_footer_lbl: Label
var _wand_assemble_btn: Button
var _selected_wand: ItemInstance = null
var _actions_box: GridContainer

var _transfer_view: VBoxContainer
var _transfer_src_icon: TextureRect
var _transfer_src_lbl: Label
var _transfer_src_amt_lbl: Label
var _transfer_dst_icon: TextureRect
var _transfer_dst_lbl: Label
var _transfer_dst_amt_lbl: Label
var _transfer_slider: LiquidAmountDialog.AmountSlider
var _transfer_amount_lbl: Label
var _transfer_btn_1: Button
var _transfer_btn_half: Button
var _transfer_btn_all: Button
var _transfer_confirm_btn: Button
var _transfer_cancel_btn: Button
var _transfer_limit: float = 0.0
var _transfer_src_filled: float = 0.0
var _transfer_src_cap: float = 0.0
var _transfer_dst_filled: float = 0.0
var _transfer_dst_cap: float = 0.0
var _transfer_action: String = "分装"
var _transfer_commit: Callable
var _transfer_return_mode: String = "details"

var _workspace_host: Control
var _record_panel := preload("res://scripts/ui/electronic_record_panel.gd").new()
var _brewing_ui: BrewingMinigame = null
var _crafting_ui: CraftingMinigame = null
var _wand_ui: WandAssemblyUI = null
var _stations: Dictionary[String, Control] = {}
var _main_hand_hud: MainHandHUD = null

var _right_mode: String = "details"
var _selected_info: Dictionary = {}
var _displayed_crack_seconds: Array[int] = []
var _action_state: Array = []

var _item_tooltip: HoverTooltip
var _hovered_tooltip_info: Dictionary = {}
var _hovered_tooltip_source: String = ""
var _liquid_drag_source: ItemInstance = null
var _hotbar_dragging: bool = false
var _is_closing: bool = false
var _backpack_press_pos := Vector2.INF
var _open_close_tween: Tween = null
var _expand_tween: Tween = null
var _content_fade_tween: Tween = null

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_build_ui()
	if get_viewport() != null and not get_viewport().size_changed.is_connected(_update_panel_geometry):
		get_viewport().size_changed.connect(_update_panel_geometry)

func _exit_tree() -> void:
	_end_world_drag_state()
	_clear_item_hover()
	clear_liquid_drag_highlights()

func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_backpack_press_pos = Vector2.INF
		_end_world_drag_state()
		_clear_item_hover()
		clear_liquid_drag_highlights()
	elif what == NOTIFICATION_DRAG_END:
		clear_liquid_drag_highlights()

func _process(_delta: float) -> void:
	if not is_visible_in_tree():
		if not _hovered_tooltip_info.is_empty() or (_item_tooltip != null and _item_tooltip.visible):
			_clear_item_hover()
		return
	if _right_mode == "details" and _get_crack_seconds(_selected_info.get("inst")) != _displayed_crack_seconds:
		_update_detail_panel(_selected_info)
	if _hovered_tooltip_info.is_empty():
		if _item_tooltip != null and _item_tooltip.visible:
			_item_tooltip.hide_tooltip(true)
		return
	if _hotbar_dragging or (_grid_widget != null and _grid_widget.is_dragging()):
		_clear_item_hover()
		return
	var cursor := get_viewport().get_mouse_position() if is_inside_tree() else Vector2.ZERO
	if _hovered_tooltip_source == "grid":
		if _grid_widget == null or not _grid_widget.is_hover_valid_at(cursor):
			_clear_item_hover()
			return
	elif _hovered_tooltip_source == "preview":
		if _preview_frame == null or not _preview_frame.is_visible_in_tree() or not _preview_frame.get_global_rect().has_point(cursor) or _selected_info.is_empty():
			_clear_item_hover()
			return
	_update_item_tooltip()

func _input(event: InputEvent) -> void:
	if not is_workspace_open() or _stations.has(_right_mode):
		_backpack_press_pos = Vector2.INF
		return
	if event is InputEventMouseMotion and _backpack_press_pos.is_finite():
		if event.position.distance_to(_backpack_press_pos) > _InventoryGridWidget.DRAG_THRESHOLD_PX:
			_backpack_press_pos = Vector2.INF
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var button := event as InputEventMouseButton
		var inside_backpack := _left_panel.get_global_rect().has_point(button.position)
		if button.pressed:
			_backpack_press_pos = button.position if inside_backpack else Vector2.INF
		else:
			var clicked := inside_backpack and _backpack_press_pos.is_finite() \
				and button.position.distance_to(_backpack_press_pos) <= _InventoryGridWidget.DRAG_THRESHOLD_PX
			_backpack_press_pos = Vector2.INF
			if clicked:
				# Let the grid select the item or the filter button handle the click first.
				_return_from_workspace.call_deferred()

func _return_from_workspace() -> void:
	if is_workspace_open():
		return_to_details()

func _unhandled_input(event: InputEvent) -> void:
	if not is_workspace_open():
		return
	if _hotbar_dragging or (_grid_widget != null and _grid_widget.is_dragging()):
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and not _is_point_in_ui_panels(mb.position):
			return_to_details()
			get_viewport().set_input_as_handled()

func setup(p_stats: SlimeStats, p_inv: Inventory, p_warp: WarpController) -> void:
	if inventory != null:
		if inventory.inventory_changed.is_connected(refresh):
			inventory.inventory_changed.disconnect(refresh)
		if inventory.main_hand_changed.is_connected(_on_main_hand_changed):
			inventory.main_hand_changed.disconnect(_on_main_hand_changed)
	if slime_stats != null and slime_stats.mass_changed.is_connected(_on_mass_changed):
		slime_stats.mass_changed.disconnect(_on_mass_changed)

	slime_stats = p_stats
	inventory = p_inv
	warp_controller = p_warp

	if inventory != null:
		if not inventory.inventory_changed.is_connected(refresh):
			inventory.inventory_changed.connect(refresh)
		if not inventory.main_hand_changed.is_connected(_on_main_hand_changed):
			inventory.main_hand_changed.connect(_on_main_hand_changed)
	if slime_stats != null and not slime_stats.mass_changed.is_connected(_on_mass_changed):
		slime_stats.mass_changed.connect(_on_mass_changed)
	if _grid_widget != null:
		_grid_widget.setup(inventory, warp_controller, false)

func attach_workspaces(p_brewing: BrewingMinigame, p_crafting: CraftingMinigame, p_wand: WandAssemblyUI, p_main_hand_hud: MainHandHUD) -> void:
	_brewing_ui = p_brewing
	_crafting_ui = p_crafting
	_wand_ui = p_wand
	_main_hand_hud = p_main_hand_hud

	if _brewing_ui != null and _workspace_host != null:
		if _brewing_ui.get_parent() != _workspace_host:
			if _brewing_ui.get_parent() != null:
				_brewing_ui.get_parent().remove_child(_brewing_ui)
			_workspace_host.add_child(_brewing_ui)
		_brewing_ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_brewing_ui.set_embedded_mode(true)
		_brewing_ui.visible = false

	if _crafting_ui != null and _workspace_host != null:
		if _crafting_ui.get_parent() != _workspace_host:
			if _crafting_ui.get_parent() != null:
				_crafting_ui.get_parent().remove_child(_crafting_ui)
			_workspace_host.add_child(_crafting_ui)
		_crafting_ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_crafting_ui.set_embedded_mode(true)
		_crafting_ui.visible = false

	if _wand_ui != null and _workspace_host != null:
		if _wand_ui.get_parent() != _workspace_host:
			if _wand_ui.get_parent() != null:
				_wand_ui.get_parent().remove_child(_wand_ui)
			_workspace_host.add_child(_wand_ui)
		_wand_ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_wand_ui.set_embedded_mode(true, _left_panel)
		_wand_ui.visible = false

	if _main_hand_hud != null:
		if not _main_hand_hud.slot_clicked_in_inventory.is_connected(_on_hotbar_slot_clicked):
			_main_hand_hud.slot_clicked_in_inventory.connect(_on_hotbar_slot_clicked)
		if not _main_hand_hud.slot_right_clicked.is_connected(_on_hotbar_slot_right_clicked):
			_main_hand_hud.slot_right_clicked.connect(_on_hotbar_slot_right_clicked)
		if not _main_hand_hud.slot_drag_started.is_connected(_on_hotbar_slot_drag_started):
			_main_hand_hud.slot_drag_started.connect(_on_hotbar_slot_drag_started)
		if not _main_hand_hud.slot_drag_moved.is_connected(_on_hotbar_slot_drag_moved):
			_main_hand_hud.slot_drag_moved.connect(_on_hotbar_slot_drag_moved)
		if not _main_hand_hud.slot_drag_ended.is_connected(_on_hotbar_slot_drag_ended):
			_main_hand_hud.slot_drag_ended.connect(_on_hotbar_slot_drag_ended)

func _on_mass_changed(_new_mass: float, _old_mass: float) -> void:
	if visible and inventory != null and _carry_bar != null:
		_refresh_capacity()

func _on_main_hand_changed(_item: ItemInstance) -> void:
	refresh()

func get_right_mode() -> String:
	return _right_mode

func is_workspace_open() -> bool:
	return is_open() and _right_mode in WORKSPACES

func attach_station(mode: String, panel: Control) -> void:
	_stations[mode] = panel
	panel.reparent(_workspace_host, false)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.hide()
	panel.closed.connect(_on_station_closed.bind(mode), CONNECT_DEFERRED)

func _on_station_closed(mode: String) -> void:
	# A station can disappear while in use. Ignore closes from a workspace switch.
	if is_open() and _right_mode == mode and not _stations[mode].visible:
		return_to_details()

func open_station(mode: String, station: Node3D, player: Node3D) -> void:
	var panel := _stations[mode]
	_begin_open_mode(mode, panel)
	if mode == "research":
		panel.open_for(station, inventory, player)
	else:
		panel.open_station_panel(station)
	if not panel.visible:
		return_to_details()
	else:
		refresh()

func get_hotbar_slot_count() -> int:
	return inventory.get_hotbar_size() if inventory != null else 1

func is_open() -> bool:
	return visible and not _is_closing

func _should_animate() -> bool:
	return is_inside_tree() and DisplayServer.get_name() != "headless"

func _kill_panel_tweens() -> void:
	if _open_close_tween != null and is_instance_valid(_open_close_tween):
		_open_close_tween.kill()
	_open_close_tween = null
	if _expand_tween != null and is_instance_valid(_expand_tween):
		_expand_tween.kill()
	_expand_tween = null
	if _content_fade_tween != null and is_instance_valid(_content_fade_tween):
		_content_fade_tween.kill()
	_content_fade_tween = null

func _reset_panels_rest_state() -> void:
	_is_closing = false
	if _left_panel != null:
		_left_panel.mouse_filter = Control.MOUSE_FILTER_STOP
		_left_panel.modulate.a = 1.0
		_left_panel.offset_left = LEFT_PANEL_MARGIN
		_left_panel.offset_right = LEFT_PANEL_MARGIN + LEFT_PANEL_WIDTH
		_left_panel.offset_top = PANEL_TOP_MARGIN
		_left_panel.offset_bottom = -PANEL_BOTTOM_MARGIN
	if _right_panel != null:
		_right_panel.mouse_filter = Control.MOUSE_FILTER_STOP
		_right_panel.modulate.a = 1.0
		_right_panel.offset_top = PANEL_TOP_MARGIN
		_right_panel.offset_bottom = -PANEL_BOTTOM_MARGIN
		_right_panel.offset_right = -RIGHT_PANEL_MARGIN

func _animate_open() -> void:
	if _left_panel == null or _right_panel == null:
		return
	_kill_panel_tweens()
	_reset_panels_rest_state()
	var target_w := _compute_right_panel_width()
	var target_right_left := -RIGHT_PANEL_MARGIN - target_w
	if not _should_animate():
		_right_panel.offset_left = target_right_left
		return

	_left_panel.offset_left = LEFT_PANEL_MARGIN - ANIM_SLIDE_PX
	_left_panel.offset_right = LEFT_PANEL_MARGIN + LEFT_PANEL_WIDTH - ANIM_SLIDE_PX
	_left_panel.modulate.a = 0.0

	_right_panel.offset_right = -RIGHT_PANEL_MARGIN + ANIM_SLIDE_PX
	_right_panel.offset_left = target_right_left + ANIM_SLIDE_PX
	_right_panel.modulate.a = 0.0

	_open_close_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_open_close_tween.tween_property(_left_panel, "offset_left", LEFT_PANEL_MARGIN, ANIM_OPEN_SEC)
	_open_close_tween.tween_property(_left_panel, "offset_right", LEFT_PANEL_MARGIN + LEFT_PANEL_WIDTH, ANIM_OPEN_SEC)
	_open_close_tween.tween_property(_left_panel, "modulate:a", 1.0, ANIM_OPEN_SEC * 0.85)
	_open_close_tween.tween_property(_right_panel, "offset_right", -RIGHT_PANEL_MARGIN, ANIM_OPEN_SEC)
	_open_close_tween.tween_property(_right_panel, "offset_left", target_right_left, ANIM_OPEN_SEC)
	_open_close_tween.tween_property(_right_panel, "modulate:a", 1.0, ANIM_OPEN_SEC * 0.85)

func _fade_active_right_content() -> void:
	if not _should_animate():
		return
	var target: Control = _details_view
	if _right_mode == "transfer":
		target = _transfer_view
	elif _right_mode in WORKSPACES:
		target = _workspace_host
	if target == null:
		return
	if _content_fade_tween != null and is_instance_valid(_content_fade_tween):
		_content_fade_tween.kill()
	target.modulate.a = 0.0
	_content_fade_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_content_fade_tween.tween_property(target, "modulate:a", 1.0, ANIM_CONTENT_FADE_SEC)

func _begin_open_mode(mode: String, keep_workspace: Control = null) -> bool:
	var was_open := is_open()
	var prev_mode := _right_mode
	_close_active_workspaces(keep_workspace)
	_clear_transfer_state()
	_right_mode = mode
	visible = true
	_sync_right_mode_views()
	if not was_open:
		_animate_open()
	else:
		_update_panel_geometry(true)
		if prev_mode != mode:
			_fade_active_right_content()
	return was_open

func open_panel() -> void:
	var was_open := is_open()
	if not was_open:
		_close_active_workspaces()
		_clear_transfer_state()
		_right_mode = "details"
	visible = true
	_sync_right_mode_views()
	if not was_open:
		_animate_open()
	else:
		_update_panel_geometry(true)
	refresh()

func open_crafting(station: PhysicalItem = null, target_recipe_id: String = "") -> void:
	if _crafting_ui == null:
		open_crafting_requested.emit()
		return
	_begin_open_mode("crafting", _crafting_ui)
	_crafting_ui.open_panel(station)
	if not target_recipe_id.is_empty() and _crafting_ui.has_method("select_recipe_by_id"):
		_crafting_ui.call("select_recipe_by_id", target_recipe_id)
	refresh()

func open_brewing_station(station: PhysicalItem) -> void:
	if _brewing_ui == null:
		return
	_begin_open_mode("brewing", _brewing_ui)
	_brewing_ui.open_station_panel(station)
	refresh()

func open_portable_mortar(tool_inst: ItemInstance) -> void:
	if _brewing_ui == null:
		if inventory != null and tool_inst != null:
			var idx := inventory.stacks.find(tool_inst)
			if idx >= 0:
				mortar_requested.emit(idx)
		return
	_begin_open_mode("brewing", _brewing_ui)
	_brewing_ui.open_portable_panel(tool_inst)
	refresh()

func open_brewing_browse(target_recipe_id: String = "") -> void:
	if _brewing_ui == null:
		return
	_begin_open_mode("brewing", _brewing_ui)
	_brewing_ui.open_browse_panel(target_recipe_id)
	refresh()

func open_record(data: Dictionary, marked: bool) -> void:
	_begin_open_mode("record")
	_record_panel.display(data, marked)
	refresh()

func open_wand_assembly(wand: ItemInstance) -> void:
	if wand == null:
		return
	if _wand_ui == null:
		wand_assembly_requested.emit(wand)
		return
	_begin_open_mode("wand", _wand_ui)
	_wand_ui.open_panel(wand)
	refresh()

func return_to_details() -> void:
	var prev_mode := _right_mode
	_close_active_workspaces()
	_clear_transfer_state()
	_right_mode = "details"
	_sync_right_mode_views()
	_update_panel_geometry(true)
	if prev_mode != "details":
		_fade_active_right_content()
	refresh()

func close_panel(animate: bool = true) -> void:
	cancel_active_drag()
	_close_active_workspaces()
	_clear_transfer_state()
	_clear_item_hover()
	clear_liquid_drag_highlights()
	_end_world_drag_state()
	if not visible:
		_kill_panel_tweens()
		_reset_panels_rest_state()
		_right_mode = "details"
		_sync_right_mode_views()
		return
	if not animate or not _should_animate() or _left_panel == null or _right_panel == null:
		_kill_panel_tweens()
		_reset_panels_rest_state()
		_right_mode = "details"
		_sync_right_mode_views()
		visible = false
		return

	_kill_panel_tweens()
	_is_closing = true
	_left_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_right_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var left_target_l := _left_panel.offset_left - ANIM_SLIDE_PX
	var left_target_r := _left_panel.offset_right - ANIM_SLIDE_PX
	var right_target_l := _right_panel.offset_left + ANIM_SLIDE_PX
	var right_target_r := _right_panel.offset_right + ANIM_SLIDE_PX

	_open_close_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_open_close_tween.tween_property(_left_panel, "offset_left", left_target_l, ANIM_CLOSE_SEC)
	_open_close_tween.tween_property(_left_panel, "offset_right", left_target_r, ANIM_CLOSE_SEC)
	_open_close_tween.tween_property(_left_panel, "modulate:a", 0.0, ANIM_CLOSE_SEC)
	_open_close_tween.tween_property(_right_panel, "offset_left", right_target_l, ANIM_CLOSE_SEC)
	_open_close_tween.tween_property(_right_panel, "offset_right", right_target_r, ANIM_CLOSE_SEC)
	_open_close_tween.tween_property(_right_panel, "modulate:a", 0.0, ANIM_CLOSE_SEC)
	_open_close_tween.finished.connect(func():
		if not _is_closing:
			return
		_reset_panels_rest_state()
		_right_mode = "details"
		_sync_right_mode_views()
		_update_panel_geometry(false)
		visible = false
	)

func toggle() -> void:
	if is_open():
		close_panel()
		closed.emit()
	else:
		open_panel()

func _close_active_workspaces(except: Control = null) -> void:
	if _brewing_ui != null and _brewing_ui != except and _brewing_ui.visible:
		_brewing_ui.close_panel()
	if _crafting_ui != null and _crafting_ui != except and _crafting_ui.visible:
		_crafting_ui.close_panel()
	if _wand_ui != null and _wand_ui != except and _wand_ui.visible:
		_wand_ui.close_panel()
	for panel: Control in _stations.values():
		if panel != except and panel.visible:
			panel.close_panel()

func _clear_transfer_state() -> void:
	_transfer_limit = 0.0
	_transfer_src_filled = 0.0
	_transfer_src_cap = 0.0
	_transfer_dst_filled = 0.0
	_transfer_dst_cap = 0.0
	_transfer_commit = Callable()
	_transfer_return_mode = "details"

func _sync_right_mode_views() -> void:
	_backpack_press_pos = Vector2.INF
	if _right_title_lbl != null:
		_right_title_lbl.text = MODE_TITLES.get(_right_mode, "物品详情")
	if _right_back_btn != null:
		_right_back_btn.visible = _right_mode != "details"
	if _craft_shortcut_btn != null:
		_craft_shortcut_btn.visible = _right_mode == "details"
	if _details_view != null:
		_details_view.visible = _right_mode == "details"
	if _transfer_view != null:
		_transfer_view.visible = _right_mode == "transfer"
	if _workspace_host != null:
		_workspace_host.visible = _right_mode in WORKSPACES
		_record_panel.visible = _right_mode == "record"

func _build_ui() -> void:
	_UIPanelStyle.apply_pixel_theme_overrides(self)

	# ── Left Floating VR-Style Wireframe Backpack ───────────────────────────
	_left_panel = PanelContainer.new()
	_left_panel.name = "LeftBackpackPanel"
	_left_panel.anchor_left = 0.0
	_left_panel.anchor_right = 0.0
	_left_panel.anchor_top = 0.0
	_left_panel.anchor_bottom = 1.0
	_left_panel.offset_left = LEFT_PANEL_MARGIN
	_left_panel.offset_right = LEFT_PANEL_MARGIN + LEFT_PANEL_WIDTH
	_left_panel.offset_top = PANEL_TOP_MARGIN
	_left_panel.offset_bottom = -PANEL_BOTTOM_MARGIN
	_left_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_left_panel.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_left_panel.add_theme_stylebox_override("panel", _UIPanelStyle.make_wireframe_panel(_UIPanelStyle.GLASS_BG, _UIPanelStyle.GLASS_EDGE, 10.0, 10.0, 3, 2))
	add_child(_left_panel)

	var left_vbox := VBoxContainer.new()
	left_vbox.add_theme_constant_override("separation", 8)
	_left_panel.add_child(left_vbox)

	var left_header := HBoxContainer.new()
	left_header.add_theme_constant_override("separation", 8)
	left_header.alignment = BoxContainer.ALIGNMENT_CENTER
	left_vbox.add_child(left_header)

	left_header.add_child(_make_symbol("bag", 28, "身体背包（I / Tab）"))

	_capacity_meter = HBoxContainer.new()
	_capacity_meter.alignment = BoxContainer.ALIGNMENT_CENTER
	_capacity_meter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_capacity_meter.add_theme_constant_override("separation", 6)
	_capacity_meter.mouse_filter = Control.MOUSE_FILTER_STOP
	left_header.add_child(_capacity_meter)
	_capacity_meter.add_child(_make_symbol("capacity", 24))
	_carry_bar = ProgressBar.new()
	_carry_bar.show_percentage = false
	_carry_bar.step = 0.0
	_carry_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_carry_bar.custom_minimum_size = Vector2(120, 8)
	_UIPanelStyle.style_thin_progress_bar(_carry_bar, _UIPanelStyle.MINT, Color(0.10, 0.14, 0.15, 0.55), 8)
	_carry_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_carry_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_capacity_meter.add_child(_carry_bar)

	_slime_status = _make_symbol("slime", 28, "身体状态")
	left_header.add_child(_slime_status)

	_filter_box = HBoxContainer.new()
	_filter_box.add_theme_constant_override("separation", 3)
	_filter_box.alignment = BoxContainer.ALIGNMENT_CENTER
	left_vbox.add_child(_filter_box)

	var toggles := ButtonGroup.new()
	var tab_normal := _UIPanelStyle.make_wireframe_panel(Color(0.88, 0.94, 0.92, 0.34), _UIPanelStyle.GLASS_EDGE_SOFT, 2.0, 2.0, 2, 1)
	var tab_hover := _UIPanelStyle.make_wireframe_panel(Color(0.94, 0.98, 0.96, 0.54), _UIPanelStyle.GLASS_EDGE, 2.0, 2.0, 2, 1)
	var tab_active := _UIPanelStyle.make_wireframe_panel(Color(0.74, 0.95, 0.86, 0.72), _UIPanelStyle.MINT, 2.0, 2.0, 2, 2)
	for id: String in CATEGORIES:
		var tab := Button.new()
		tab.name = id
		Workshop.action_button(tab, "mystery" if id == "knowledge" else id, CATEGORIES[id])
		tab.add_theme_constant_override("icon_max_width", 20)
		tab.custom_minimum_size = Vector2(32, 30)
		tab.toggle_mode = true
		tab.button_group = toggles
		tab.button_pressed = id == "all"
		tab.pressed.connect(_on_category_pressed.bind(id))
		tab.add_theme_stylebox_override("normal", tab_normal)
		tab.add_theme_stylebox_override("hover", tab_hover)
		tab.add_theme_stylebox_override("pressed", tab_active)
		tab.add_theme_stylebox_override("hover_pressed", tab_active)
		_category_buttons[id] = tab
		_filter_box.add_child(tab)

	_grid_widget = _InventoryGridWidget.new()
	_grid_widget.wireframe_mode = true
	_grid_widget.suppress_outside_drop = true
	_grid_widget.suppress_native_tooltips = true
	_grid_widget.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_grid_widget.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid_widget.configure(5, 56, _left_panel, true)
	_grid_widget.item_clicked.connect(_on_grid_item_clicked)
	_grid_widget.item_right_clicked.connect(_on_grid_item_right_clicked)
	_grid_widget.item_hovered.connect(_on_grid_item_hovered)
	_grid_widget.item_hover_ended.connect(_on_grid_item_hover_ended)
	_grid_widget.item_drag_started.connect(_on_grid_item_drag_started)
	_grid_widget.item_drag_moved.connect(_on_grid_item_drag_moved)
	_grid_widget.item_drag_ended.connect(_on_grid_item_drag_ended)
	_grid_widget.item_dropped_at.connect(_on_grid_item_dropped_at)
	left_vbox.add_child(_grid_widget)
	if inventory != null:
		_grid_widget.setup(inventory, warp_controller, false)

	# ── Right Floating Opaque Paper Panel ───────────────────────────────────
	_right_panel = PanelContainer.new()
	_right_panel.name = "RightWorkspacePanel"
	_right_panel.anchor_left = 1.0
	_right_panel.anchor_right = 1.0
	_right_panel.anchor_top = 0.0
	_right_panel.anchor_bottom = 1.0
	_right_panel.offset_top = PANEL_TOP_MARGIN
	_right_panel.offset_bottom = -PANEL_BOTTOM_MARGIN
	_right_panel.offset_right = -RIGHT_PANEL_MARGIN
	_right_panel.offset_left = -RIGHT_PANEL_MARGIN - 332.0
	_right_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_UIPanelStyle.frame(_right_panel)
	add_child(_right_panel)

	var right_margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		right_margin.add_theme_constant_override("margin_" + side, 10)
	_right_panel.add_child(right_margin)

	var right_vbox := VBoxContainer.new()
	right_vbox.add_theme_constant_override("separation", 8)
	right_margin.add_child(right_vbox)

	# Top Header Row inside _right_panel
	var right_header := HBoxContainer.new()
	right_header.add_theme_constant_override("separation", 6)
	right_header.alignment = BoxContainer.ALIGNMENT_CENTER
	right_vbox.add_child(right_header)

	_right_back_btn = Button.new()
	_right_back_btn.name = "BackButton"
	_right_back_btn.text = "← 返回"
	_right_back_btn.custom_minimum_size = Vector2(68, 32)
	_right_back_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_right_back_btn.visible = false
	_right_back_btn.pressed.connect(return_to_details)
	right_header.add_child(_right_back_btn)

	_right_title_lbl = _label("物品详情", 18, _UIPanelStyle.CREAM)
	right_header.add_child(_right_title_lbl)

	var header_spacer := Control.new()
	header_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_header.add_child(header_spacer)

	_craft_shortcut_btn = Button.new()
	_craft_shortcut_btn.name = "CraftButton"
	_craft_shortcut_btn.text = "制作 (C)"
	_craft_shortcut_btn.custom_minimum_size = Vector2(78, 32)
	_craft_shortcut_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_craft_shortcut_btn.pressed.connect(func(): open_crafting(null))
	right_header.add_child(_craft_shortcut_btn)

	_close_btn = Button.new()
	_close_btn.name = "CloseButton"
	Workshop.action_button(_close_btn, "close", "关闭背包（I / Tab）")
	_close_btn.custom_minimum_size = Vector2(34, 34)
	_close_btn.pressed.connect(func():
		close_panel()
		closed.emit()
	)
	right_header.add_child(_close_btn)

	# Content Stack inside _right_panel
	var stack := Control.new()
	stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_vbox.add_child(stack)

	# 1. Details View
	_details_view = VBoxContainer.new()
	_details_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_details_view.add_theme_constant_override("separation", 7)
	stack.add_child(_details_view)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.clip_contents = true
	scroll.follow_focus = true
	_details_view.add_child(scroll)

	var scroll_margin := MarginContainer.new()
	scroll_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll_margin.add_theme_constant_override("margin_right", 6)
	scroll.add_child(scroll_margin)

	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 8)
	rv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll_margin.add_child(rv)

	var item_header := HBoxContainer.new()
	item_header.add_theme_constant_override("separation", 10)
	rv.add_child(item_header)

	_preview_frame = PanelContainer.new()
	_preview_frame.mouse_filter = Control.MOUSE_FILTER_STOP
	_preview_frame.custom_minimum_size = Vector2(88, 88)
	_UIPanelStyle.apply_chamfer_panel(_preview_frame, 3, 2, _UIPanelStyle.WELL, _UIPanelStyle.LINE, 0, 0)
	_preview_frame.mouse_entered.connect(_on_preview_frame_mouse_entered)
	_preview_frame.mouse_exited.connect(_on_preview_frame_mouse_exited)
	item_header.add_child(_preview_frame)

	var image_area := Control.new()
	image_area.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview_frame.add_child(image_area)
	_preview_icon = _InventoryGridWidget.add_centered_icon(image_area, null, 64)

	var item_text := VBoxContainer.new()
	item_text.alignment = BoxContainer.ALIGNMENT_CENTER
	item_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	item_header.add_child(item_text)
	_preview_name_lbl = _label("", 20, _UIPanelStyle.CREAM)
	_preview_name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	item_text.add_child(_preview_name_lbl)
	_preview_type_icon = _make_symbol("", 28)
	_preview_type_icon.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_preview_type_icon.mouse_filter = Control.MOUSE_FILTER_STOP
	item_text.add_child(_preview_type_icon)

	_preview_dur_bar = ProgressBar.new()
	_preview_dur_bar.show_percentage = false
	_UIPanelStyle.style_thin_progress_bar(_preview_dur_bar, _UIPanelStyle.MINT, _UIPanelStyle.PAPER_SHADOW, 8)
	_preview_dur_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	rv.add_child(_preview_dur_bar)

	_preview_desc_lbl = _label("", 15, _UIPanelStyle.MUTED)
	_preview_desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rv.add_child(_preview_desc_lbl)

	_preview_props_panel = PanelContainer.new()
	_preview_props_panel.name = "MixturePropertiesCard"
	_preview_props_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preview_props_panel.clip_contents = true
	_preview_props_panel.visible = false
	_UIPanelStyle.inset(_preview_props_panel)
	rv.add_child(_preview_props_panel)

	var props_vbox := VBoxContainer.new()
	props_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	props_vbox.add_theme_constant_override("separation", 6)
	_preview_props_panel.add_child(props_vbox)

	_preview_props_title_lbl = _label("瓶内液体性质", 14, _UIPanelStyle.SLATE_SOFT)
	_preview_props_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	props_vbox.add_child(_preview_props_title_lbl)

	_preview_props_rows = VBoxContainer.new()
	_preview_props_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preview_props_rows.add_theme_constant_override("separation", 5)
	props_vbox.add_child(_preview_props_rows)

	_preview_footer_lbl = _label("", 15, _UIPanelStyle.MUTED)
	_preview_footer_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preview_footer_lbl.visible = false
	rv.add_child(_preview_footer_lbl)

	_wand_assemble_btn = Button.new()
	_wand_assemble_btn.text = "装配液路"
	_wand_assemble_btn.custom_minimum_size = Vector2(0, 38)
	_wand_assemble_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wand_assemble_btn.visible = false
	_wand_assemble_btn.pressed.connect(func():
		if _selected_wand != null:
			open_wand_assembly(_selected_wand)
	)
	_UIPanelStyle.accent_button(_wand_assemble_btn)
	_details_view.add_child(_wand_assemble_btn)

	_actions_box = GridContainer.new()
	_actions_box.columns = 5
	_actions_box.add_theme_constant_override("h_separation", 5)
	_actions_box.add_theme_constant_override("v_separation", 4)
	_details_view.add_child(_actions_box)

	# 2. Inline Liquid Transfer View
	_build_transfer_view(stack)

	# 3. Embedded Workspace Host
	_workspace_host = Control.new()
	_workspace_host.name = "WorkspaceHost"
	_workspace_host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_workspace_host.visible = false
	stack.add_child(_workspace_host)
	_workspace_host.add_child(_record_panel)

	# Hover Tooltip
	_item_tooltip = HoverTooltip.new()
	_item_tooltip.top_level = true
	add_child(_item_tooltip)
	_item_tooltip.z_index = 220
	_item_tooltip.visible = false

	resized.connect(_update_panel_geometry)
	_sync_right_mode_views()
	_update_panel_geometry()

func _build_transfer_view(parent: Control) -> void:
	_transfer_view = VBoxContainer.new()
	_transfer_view.name = "TransferView"
	_transfer_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_transfer_view.add_theme_constant_override("separation", 14)
	_transfer_view.visible = false
	parent.add_child(_transfer_view)

	var pair_box := PanelContainer.new()
	_UIPanelStyle.inset(pair_box)
	_transfer_view.add_child(pair_box)

	var pair_margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		pair_margin.add_theme_constant_override("margin_" + side, 10)
	pair_box.add_child(pair_margin)

	var pair_row := HBoxContainer.new()
	pair_row.alignment = BoxContainer.ALIGNMENT_CENTER
	pair_row.add_theme_constant_override("separation", 10)
	pair_margin.add_child(pair_row)

	var src_col := VBoxContainer.new()
	src_col.alignment = BoxContainer.ALIGNMENT_CENTER
	src_col.add_theme_constant_override("separation", 4)
	src_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pair_row.add_child(src_col)
	_transfer_src_icon = TextureRect.new()
	_transfer_src_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_transfer_src_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_transfer_src_icon.custom_minimum_size = Vector2(44, 44)
	_transfer_src_icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	src_col.add_child(_transfer_src_icon)
	_transfer_src_lbl = _label("", 14, _UIPanelStyle.CREAM)
	_transfer_src_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_transfer_src_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	src_col.add_child(_transfer_src_lbl)
	_transfer_src_amt_lbl = _label("", 12, _UIPanelStyle.MUTED)
	_transfer_src_amt_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	src_col.add_child(_transfer_src_amt_lbl)

	var arrow_lbl := _label("→", 20, _UIPanelStyle.INK)
	arrow_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pair_row.add_child(arrow_lbl)

	var dst_col := VBoxContainer.new()
	dst_col.alignment = BoxContainer.ALIGNMENT_CENTER
	dst_col.add_theme_constant_override("separation", 4)
	dst_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pair_row.add_child(dst_col)
	_transfer_dst_icon = TextureRect.new()
	_transfer_dst_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_transfer_dst_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_transfer_dst_icon.custom_minimum_size = Vector2(44, 44)
	_transfer_dst_icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	dst_col.add_child(_transfer_dst_icon)
	_transfer_dst_lbl = _label("", 14, _UIPanelStyle.CREAM)
	_transfer_dst_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_transfer_dst_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dst_col.add_child(_transfer_dst_lbl)
	_transfer_dst_amt_lbl = _label("", 12, _UIPanelStyle.MUTED)
	_transfer_dst_amt_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	dst_col.add_child(_transfer_dst_amt_lbl)

	var dose_box := PanelContainer.new()
	_UIPanelStyle.inset(dose_box)
	_transfer_view.add_child(dose_box)

	var dose_margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		dose_margin.add_theme_constant_override("margin_" + side, 12)
	dose_box.add_child(dose_margin)

	var dose_vbox := VBoxContainer.new()
	dose_vbox.add_theme_constant_override("separation", 10)
	dose_margin.add_child(dose_vbox)

	_transfer_amount_lbl = _label("", 16, _UIPanelStyle.CREAM)
	_transfer_amount_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	dose_vbox.add_child(_transfer_amount_lbl)

	_transfer_slider = LiquidAmountDialog.AmountSlider.new()
	_transfer_slider.value_changed.connect(_on_transfer_slider_changed)
	dose_vbox.add_child(_transfer_slider)
	_transfer_slider.custom_minimum_size = Vector2(0, 32)
	_transfer_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var quick_row := HBoxContainer.new()
	quick_row.alignment = BoxContainer.ALIGNMENT_CENTER
	quick_row.add_theme_constant_override("separation", 8)
	dose_vbox.add_child(quick_row)

	_transfer_btn_1 = Button.new()
	_transfer_btn_1.text = "1 份"
	_transfer_btn_1.custom_minimum_size = Vector2(0, 32)
	_transfer_btn_1.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_transfer_btn_1.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_transfer_btn_1.pressed.connect(func():
		if _transfer_slider != null:
			_transfer_slider.value = minf(1.0, _transfer_limit)
	)
	quick_row.add_child(_transfer_btn_1)

	_transfer_btn_half = Button.new()
	_transfer_btn_half.text = "一半"
	_transfer_btn_half.custom_minimum_size = Vector2(0, 32)
	_transfer_btn_half.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_transfer_btn_half.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_transfer_btn_half.pressed.connect(func():
		if _transfer_slider != null:
			_transfer_slider.value = _transfer_limit * 0.5
	)
	quick_row.add_child(_transfer_btn_half)

	_transfer_btn_all = Button.new()
	_transfer_btn_all.text = "全部"
	_transfer_btn_all.tooltip_text = "全部可装入"
	_transfer_btn_all.custom_minimum_size = Vector2(0, 32)
	_transfer_btn_all.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_transfer_btn_all.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_transfer_btn_all.pressed.connect(func():
		if _transfer_slider != null:
			_transfer_slider.value = _transfer_limit
	)
	quick_row.add_child(_transfer_btn_all)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_transfer_view.add_child(spacer)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 10)
	_transfer_view.add_child(btn_row)

	_transfer_cancel_btn = Button.new()
	_transfer_cancel_btn.text = "取消"
	_transfer_cancel_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_transfer_cancel_btn.custom_minimum_size = Vector2(0, 38)
	_transfer_cancel_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_transfer_cancel_btn.pressed.connect(_cancel_transfer_view)
	btn_row.add_child(_transfer_cancel_btn)

	_transfer_confirm_btn = Button.new()
	_transfer_confirm_btn.text = "确认分装"
	_transfer_confirm_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_transfer_confirm_btn.custom_minimum_size = Vector2(0, 38)
	_transfer_confirm_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_UIPanelStyle.accent_button(_transfer_confirm_btn)
	_transfer_confirm_btn.pressed.connect(_confirm_transfer_view)
	btn_row.add_child(_transfer_confirm_btn)

func _compute_right_panel_width() -> float:
	var vp_w := get_viewport_rect().size.x if is_inside_tree() else size.x
	if vp_w < 320.0:
		vp_w = maxf(size.x, 1280.0)
	if _right_mode == "record":
		return maxf(300.0, vp_w - LEFT_PANEL_MARGIN - LEFT_PANEL_WIDTH - RIGHT_PANEL_MARGIN - 18.0)
	if _right_mode in WORKSPACES:
		return clampf(vp_w - 436.0, 480.0, 720.0)
	return minf(332.0, maxf(260.0, vp_w - 420.0))

func _update_panel_geometry(animate: bool = false) -> void:
	if _right_panel == null or _is_closing:
		return
	var width := _compute_right_panel_width()
	var target_left := -RIGHT_PANEL_MARGIN - width
	_right_panel.offset_right = -RIGHT_PANEL_MARGIN
	if animate and _should_animate() and visible and absf(_right_panel.offset_left - target_left) > 1.0:
		if _expand_tween != null and is_instance_valid(_expand_tween):
			_expand_tween.kill()
		_expand_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_expand_tween.tween_property(_right_panel, "offset_left", target_left, ANIM_EXPAND_SEC)
	else:
		if _expand_tween != null and is_instance_valid(_expand_tween):
			_expand_tween.kill()
			_expand_tween = null
		_right_panel.offset_left = target_left

func _make_symbol(id: String, pixels: int, hint: String = "") -> TextureRect:
	var rect := TextureRect.new()
	rect.texture = _Icons.get_symbol(id)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.custom_minimum_size = Vector2(pixels, pixels)
	rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rect.tooltip_text = hint
	rect.accessibility_name = hint
	rect.mouse_filter = Control.MOUSE_FILTER_STOP if not hint.is_empty() else Control.MOUSE_FILTER_IGNORE
	return rect

func _label(value: String, font_size: int, tint: Color) -> Label:
	var label := Label.new()
	label.text = value
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", tint)
	return label

func _on_category_pressed(id: String) -> void:
	_grid_widget.set_category(id)
	_selected_info = {}
	refresh(false)

func _build_hotbar_info(inst: ItemInstance, slot_idx: int) -> Dictionary:
	var info := _InventoryGridWidget.build_item_info_for_instance(inst, -1)
	if not info.is_empty():
		info["is_main_hand"] = true
		info["hotbar_slot"] = slot_idx
	return info

static func can_use_item_on_player(inst: ItemInstance) -> bool:
	if inst == null:
		return false
	var def := inst.get_def()
	if def == null:
		return false
	if def.is_container and not def.is_chargeable_weapon():
		return not inst.contents.is_empty() and ItemInstance.get_drink_blocker(inst.contents).is_empty()
	return def.category == "consumable" or def.is_consumable

func _is_point_in_ui_panels(global_pos: Vector2) -> bool:
	if _left_panel != null and _left_panel.visible and _left_panel.get_global_rect().has_point(global_pos):
		return true
	if _right_panel != null and _right_panel.visible and _right_panel.get_global_rect().has_point(global_pos):
		return true
	if _main_hand_hud != null and _main_hand_hud.visible and _main_hand_hud.hotbar_slot_at(global_pos) >= 0:
		return true
	return false

func _can_drop_ingredient_on_mortar(item: ItemInstance, mortar: ItemInstance) -> bool:
	if _brewing_ui == null or inventory == null or mortar == null or item == mortar:
		return false
	var def := mortar.get_def()
	return def != null and def.is_mortar_tool and not mortar.is_broken() \
		and inventory.owns_instance(mortar) and inventory.owns_instance(item) \
		and (warp_controller == null or not warp_controller.is_warping) \
		and BrewingMinigame.is_mortar_ingredient(item)

func _is_over_player(global_pos: Vector2) -> bool:
	return is_point_over_player_cb.is_valid() and bool(is_point_over_player_cb.call(global_pos))

func _end_world_drag_state() -> void:
	_hotbar_dragging = false
	if _wand_ui != null:
		_wand_ui.clear_external_drag_preview()
	drag_world_state_changed.emit(false, null, Vector2.ZERO, false)

func cancel_active_drag() -> void:
	_hotbar_dragging = false
	if _grid_widget != null:
		_grid_widget.cancel_drag()
	if _wand_ui != null:
		_wand_ui.clear_external_drag_preview()
	clear_liquid_drag_highlights()
	drag_world_state_changed.emit(false, null, Vector2.ZERO, false)

func _update_drag_feedback(inst: ItemInstance, global_pos: Vector2, from_hotbar: bool) -> void:
	var can_use := can_use_item_on_player(inst)
	drag_world_state_changed.emit(true, inst, global_pos, can_use)

	if _right_mode == "wand" and _wand_ui != null and inst != null:
		_wand_ui.set_external_drag_preview(inst, global_pos, _wand_ui._ext_drag_rot)

	var hint_sym := ""
	var hint_col := Color(0, 0, 0, 0)
	var snap_center := Vector2(-1, -1)
	var in_ui := _is_point_in_ui_panels(global_pos)
	var hb_slot := _main_hand_hud.hotbar_slot_at(global_pos) if (_main_hand_hud != null and _main_hand_hud.visible) else -1
	var grid_target := _grid_widget.item_at(global_pos) if (_grid_widget != null and _left_panel != null and _left_panel.get_global_rect().has_point(global_pos)) else null
	var hb_target := inventory.get_hotbar_item(hb_slot) if (inventory != null and hb_slot >= 0) else null

	if not in_ui:
		if can_use and _is_over_player(global_pos):
			hint_sym = "use"
			hint_col = Color(1.0, 1.0, 1.0, 0.95)
			if get_player_screen_pos_cb.is_valid():
				var p_pos: Vector2 = get_player_screen_pos_cb.call()
				if p_pos.x >= 0.0:
					snap_center = global_pos.lerp(p_pos + Vector2(0.0, -8.0), 0.78)
		else:
			var warp_locked := warp_controller != null and warp_controller.is_warping
			hint_sym = "close" if warp_locked else "drop"
			hint_col = BAR_LOW if warp_locked else Color(0.95, 0.55, 0.45, 0.95)
	elif _can_drop_ingredient_on_mortar(inst, grid_target):
		hint_sym = "mortar"
		hint_col = _UIPanelStyle.MINT
	elif _InventoryGridWidget.is_compatible_liquid_target(inst, hb_target) or _InventoryGridWidget.is_compatible_liquid_target(inst, grid_target):
		hint_sym = "pour"
		hint_col = _InventoryGridWidget.LIQUID_HIGHLIGHT_COLOR
	elif not from_hotbar and hb_slot >= 0:
		hint_sym = "equip"
		hint_col = _UIPanelStyle.MINT
	elif from_hotbar and _left_panel != null and _left_panel.get_global_rect().has_point(global_pos):
		hint_sym = "unequip"
		hint_col = _UIPanelStyle.MINT

	if from_hotbar:
		if _main_hand_hud != null:
			_main_hand_hud.set_drag_ghost_hint(hint_sym, hint_col, snap_center)
	elif _grid_widget != null:
		_grid_widget.set_drag_ghost_hint(hint_sym, hint_col, snap_center)

func _handle_unified_drop(info: Dictionary, inst: ItemInstance, release_pos: Vector2, from_hotbar: bool, from_slot: int = -1) -> void:
	var wand_rot := _wand_ui._ext_drag_rot if _wand_ui != null else 0
	_end_world_drag_state()
	clear_liquid_drag_highlights()
	if inventory == null or inst == null:
		return

	# 1. Brewing workspace drop
	if _right_mode == "brewing" and _brewing_ui != null and _brewing_ui.try_drop_external_item(info, release_pos):
		return

	# 2. Wand assembly workspace drop
	if _right_mode == "wand" and _wand_ui != null and _wand_ui.try_drop_external_item(inst, release_pos, wand_rot):
		return
	if _stations.has(_right_mode) and _stations[_right_mode].try_drop_external_item(inst, release_pos):
		return

	# 3. Liquid pour target (hotbar or grid)
	var target_hb := _main_hand_hud.hotbar_slot_at(release_pos) if (_main_hand_hud != null and _main_hand_hud.visible) else -1
	if target_hb >= 0:
		var hb_item := inventory.get_hotbar_item(target_hb)
		if hb_item != null and hb_item != inst and _try_pour(inst, hb_item):
			return
	if _left_panel != null and _left_panel.get_global_rect().has_point(release_pos):
		var grid_item := _grid_widget.item_at(release_pos) if _grid_widget != null else null
		if _can_drop_ingredient_on_mortar(inst, grid_item):
			if not _brewing_ui.is_using_portable_mortar(grid_item):
				open_portable_mortar(grid_item)
			_brewing_ui.try_add_ingredient(inst)
			return
		if grid_item != null and grid_item != inst and _try_pour(inst, grid_item):
			return

	# 4. Hotbar equip / swap / unequip
	if not from_hotbar and target_hb >= 0:
		var s_idx := inventory.stacks.find(inst)
		if s_idx >= 0 and inventory.equip_to_hotbar_from_stack(s_idx, target_hb):
			var equipped := inventory.get_hotbar_item(target_hb)
			if equipped != null:
				_selected_info = _build_hotbar_info(equipped, target_hb)
				_grid_widget.mark_selected({})
				_update_detail_panel(_selected_info)
				_rebuild_action_buttons(_selected_info)
		return

	if from_hotbar and target_hb >= 0 and target_hb != from_slot:
		inventory.swap_hotbar_slots(from_slot, target_hb)
		return

	if from_hotbar and _left_panel != null and _left_panel.get_global_rect().has_point(release_pos):
		inventory.unequip_hotbar_slot(from_slot)
		return

	# 5. Open world drop (use on player or drop to world)
	if not _is_point_in_ui_panels(release_pos):
		if _is_over_player(release_pos) and can_use_item_on_player(inst):
			if from_hotbar:
				main_hand_use_requested.emit(from_slot)
			else:
				var stack_idx := int(info.get("stack_index", inventory.stacks.find(inst)))
				if stack_idx >= 0:
					use_requested.emit(stack_idx)
			return
		var warp_locked := warp_controller != null and warp_controller.is_warping
		if not warp_locked:
			if from_hotbar:
				hotbar_drop_requested.emit(from_slot)
			else:
				var stack_idx := int(info.get("stack_index", inventory.stacks.find(inst)))
				var drop_count := 1 if bool(info.get("is_expanded_unit", false)) else maxi(1, int(info.get("count", inst.count)))
				if stack_idx >= 0:
					drop_requested.emit(stack_idx, drop_count)

func _handle_right_click_item(inst: ItemInstance) -> void:
	if inst == null:
		return
	if _stations.has(_right_mode):
		_stations[_right_mode].try_quick_insert_external_item(inst)
		return
	var def := inst.get_def()
	if def == null:
		return
	if inst.item_id == "old_electronic_record":
		record_requested.emit(inst)
	elif def.is_mortar_tool:
		open_portable_mortar(inst)
	elif def.is_wand():
		open_wand_assembly(inst)
	elif _right_mode == "wand" and _wand_ui != null and (def.is_container or def.is_wand_module()):
		_wand_ui.try_quick_insert_external_item(inst)

# ── Grid Signals ────────────────────────────────────────────────────────────
func _exit_transfer_to_details() -> void:
	if _right_mode != "transfer":
		return
	_clear_transfer_state()
	_right_mode = "details"
	_sync_right_mode_views()
	_update_panel_geometry(true)
	_fade_active_right_content()

func _on_grid_item_clicked(info: Dictionary) -> void:
	if _stations.has(_right_mode):
		_stations[_right_mode].try_quick_insert_external_item(info.get("inst"))
		return
	_exit_transfer_to_details()
	_selected_info = info.duplicate()
	_grid_widget.mark_selected(_selected_info)
	_update_detail_panel(_selected_info)
	_rebuild_action_buttons(_selected_info)

func _on_grid_item_right_clicked(info: Dictionary) -> void:
	var inst: ItemInstance = info.get("inst", null) as ItemInstance
	_handle_right_click_item(inst)

func _on_grid_item_drag_started(info: Dictionary) -> void:
	_clear_item_hover()
	var inst: ItemInstance = info.get("inst", null) as ItemInstance
	set_liquid_drag_source(inst)
	if _wand_ui != null:
		_wand_ui.clear_external_drag_preview()
	var cur_pos := get_viewport().get_mouse_position() if is_inside_tree() else Vector2.ZERO
	_update_drag_feedback(inst, cur_pos, false)

func _on_grid_item_drag_moved(info: Dictionary, global_pos: Vector2) -> void:
	var inst: ItemInstance = info.get("inst", null) as ItemInstance
	_update_drag_feedback(inst, global_pos, false)

func _on_grid_item_drag_ended() -> void:
	_clear_item_hover()
	_end_world_drag_state()
	clear_liquid_drag_highlights()

func _on_grid_item_dropped_at(info: Dictionary, global_pos: Vector2) -> void:
	var inst: ItemInstance = info.get("inst", null) as ItemInstance
	_handle_unified_drop(info, inst, global_pos, false, -1)

# ── MainHandHUD Signals ─────────────────────────────────────────────────────
func _on_hotbar_slot_clicked(slot_idx: int, item: ItemInstance) -> void:
	if not visible:
		return
	if _stations.has(_right_mode) and item != null:
		_stations[_right_mode].try_quick_insert_external_item(item)
		return
	_exit_transfer_to_details()
	if item != null:
		_selected_info = _build_hotbar_info(item, slot_idx)
		_grid_widget.mark_selected({})
		_update_detail_panel(_selected_info)
		_rebuild_action_buttons(_selected_info)

func _on_hotbar_slot_right_clicked(_slot_idx: int, item: ItemInstance) -> void:
	if not visible:
		return
	_handle_right_click_item(item)

func _on_hotbar_slot_drag_started(_slot_idx: int, item: ItemInstance) -> void:
	if not visible:
		return
	_hotbar_dragging = true
	_clear_item_hover()
	set_liquid_drag_source(item)
	if _wand_ui != null:
		_wand_ui.clear_external_drag_preview()
	var cur_pos := get_viewport().get_mouse_position() if is_inside_tree() else Vector2.ZERO
	_update_drag_feedback(item, cur_pos, true)

func _on_hotbar_slot_drag_moved(_slot_idx: int, item: ItemInstance, global_pos: Vector2) -> void:
	if not visible:
		return
	_update_drag_feedback(item, global_pos, true)

func _on_hotbar_slot_drag_ended(slot_idx: int, item: ItemInstance, global_pos: Vector2) -> void:
	_clear_item_hover()
	if not visible:
		_hotbar_dragging = false
		_end_world_drag_state()
		clear_liquid_drag_highlights()
		return
	var info := _build_hotbar_info(item, slot_idx) if item != null else {}
	_handle_unified_drop(info, item, global_pos, true, slot_idx)

# ── Liquid Highlights & Tooltips ────────────────────────────────────────────
func set_liquid_drag_source(source: ItemInstance) -> void:
	_liquid_drag_source = source if _InventoryGridWidget.is_liquid_drag_source(source) else null
	if _grid_widget != null:
		_grid_widget.set_liquid_drag_source(_liquid_drag_source)
	if _main_hand_hud != null:
		_main_hand_hud.set_liquid_drag_source(_liquid_drag_source)

func clear_liquid_drag_highlights() -> void:
	if _liquid_drag_source == null and (_grid_widget == null or _grid_widget.get_highlighted_liquid_targets().is_empty()):
		if _main_hand_hud != null:
			_main_hand_hud.set_liquid_drag_source(null)
		return
	set_liquid_drag_source(null)

func _on_grid_item_hovered(info: Dictionary) -> void:
	if info.is_empty():
		return
	_hovered_tooltip_info = info.duplicate()
	_hovered_tooltip_source = "grid"
	_update_item_tooltip()

func _on_grid_item_hover_ended() -> void:
	if _hovered_tooltip_source == "grid":
		_clear_item_hover()

func _on_preview_frame_mouse_entered() -> void:
	if _selected_info.is_empty():
		return
	_hovered_tooltip_info = _selected_info.duplicate()
	_hovered_tooltip_source = "preview"
	_update_item_tooltip()

func _on_preview_frame_mouse_exited() -> void:
	if _hovered_tooltip_source == "preview":
		_clear_item_hover()

func _clear_item_hover() -> void:
	_hovered_tooltip_info = {}
	_hovered_tooltip_source = ""
	if _item_tooltip != null:
		_item_tooltip.hide_tooltip(true)

func _is_always_detailed_tooltip() -> bool:
	if not is_inside_tree():
		return false
	var parent := get_parent()
	var esc: Node = parent.get_node_or_null("ModalCenter/EscMenu") if parent != null else null
	if esc == null:
		esc = get_tree().root.find_child("EscMenu", true, false)
	return esc != null and bool(esc.get("always_detailed_tooltip"))

func _build_item_tooltip_info(info: Dictionary) -> Dictionary:
	var item_id := String(info.get("item_id", ""))
	if item_id.is_empty():
		return {}
	var def := ItemDatabase.get_item(item_id)
	var inst: ItemInstance = info.get("inst", null) as ItemInstance
	var cnt: int = int(info.get("count", inst.count if inst != null else 1))
	var dur: float = clampf(float(info.get("durability", inst.durability if inst != null else 100.0)), 0.0, 100.0)
	var is_unit: bool = bool(info.get("is_expanded_unit", false))
	var is_held: bool = bool(info.get("is_main_hand", false))

	var title := def.display_name if def != null else item_id
	if def != null and def.is_container and not def.is_wand() and inst != null and inst.get_contents_total_units() > 0.0001:
		var liq_name := inst.get_liquid_name("zh_CN")
		if not liq_name.is_empty():
			title = "%s · %s" % [title, liq_name]
	if cnt > 1:
		title += " ×%d" % cnt
	if is_held:
		title += "（手持）"

	var is_empty_wand := def != null and def.is_wand() and inst != null and inst.get_contents_total_units() <= 0.0001
	if is_empty_wand:
		title += "\n" + EMPTY_WAND_HINT

	var lines := PackedStringArray()
	var dur_label := def.get_durability_label() if def != null else "耐久"
	var dur_prefix := "单件%s" % dur_label if is_unit else ("%s" % dur_label if cnt <= 1 else "平均%s" % dur_label)
	var is_broken_weapon := inst != null and inst.is_broken() and def != null and def.category == "weapon"
	if is_broken_weapon:
		lines.append("%s　已损坏（可拆取）" % dur_prefix)
	else:
		lines.append("%s　%d%%" % [dur_prefix, int(round(dur))])

	if def != null:
		var contents_mass := 0.0
		var total_mass := def.mass_kg * cnt
		if inst != null and inst.has_instance_data() and inst.count == cnt and not is_unit:
			total_mass = inst.get_total_mass()
			contents_mass = inst.get_contents_mass()
		for w_line in ItemInstance.get_inspection_weights(def, cnt, total_mass, contents_mass):
			lines.append(w_line)
		if inst != null and (def.is_container or def.is_chargeable_weapon() or def.is_wand()):
			lines.append(inst.get_inspection_contents())
			if inst.has_method("get_inspection_mixture_properties"):
				var mix_props: String = inst.get_inspection_mixture_properties()
				if not mix_props.is_empty():
					lines.append(mix_props)
		if inst != null and def.is_container and not def.is_chargeable_weapon():
			var dose := inst.get_contents_total_units() if is_held else ItemInstance.BACKPACK_DRINK_UNITS
			var effects := inst.get_inspection_drink(dose)
			if not effects.is_empty():
				lines.append(effects)
		for prop in def.get_inspection_properties():
			lines.append(prop)
		if not def.description.is_empty():
			lines.append("")
			lines.append(def.description)

	var accent := _UIPanelStyle.GOLD
	if is_empty_wand:
		accent = _InventoryGridWidget.LIQUID_HIGHLIGHT_WAND_COLOR
	elif def != null and def.is_container and inst != null and not inst.contents.is_empty():
		accent = _InventoryGridWidget.LIQUID_HIGHLIGHT_COLOR
	return {
		"title": title,
		"body": "\n".join(lines),
		"accent": accent,
	}

func _update_item_tooltip() -> void:
	if _item_tooltip == null or _hovered_tooltip_info.is_empty():
		if _item_tooltip != null:
			_item_tooltip.hide_tooltip()
		return
	var detailed := Input.is_key_pressed(KEY_SHIFT) or _is_always_detailed_tooltip()
	var tip_info := _build_item_tooltip_info(_hovered_tooltip_info)
	var cursor := get_viewport().get_mouse_position() if is_inside_tree() else Vector2.ZERO
	_item_tooltip.show_info(tip_info, detailed, cursor)

# ── Details Panel & Actions ─────────────────────────────────────────────────
static func _get_crack_seconds(inst: ItemInstance) -> Array[int]:
	var seconds: Array[int] = []
	if inst == null or inst.count <= 0:
		return seconds
	if inst.is_cracked_vial():
		seconds.append(ceili(_CrackedVial.get_remaining(inst.states)))
	elif inst.states.has(WandAssembly.STATE_KEY):
		var assembly: Dictionary = inst.states[WandAssembly.STATE_KEY]
		for inlet in assembly.get("inlets", []):
			var bottle: Variant = inlet.get("bottle")
			if bottle is Dictionary and _CrackedVial.is_cracked_id(String(bottle.get("item_id", ""))):
				seconds.append(ceili(_CrackedVial.get_remaining(bottle.get("states", {}))))
	return seconds

func _update_detail_panel(info: Dictionary) -> void:
	if _preview_name_lbl == null:
		return
	var inst: ItemInstance = info.get("inst", null)
	_displayed_crack_seconds = _get_crack_seconds(inst)
	var item_id := String(info.get("item_id", ""))
	if item_id.is_empty():
		_preview_icon.texture = null
		_preview_frame.tooltip_text = ""
		_preview_type_icon.visible = false
		_preview_name_lbl.text = ""
		_preview_dur_bar.visible = false
		_preview_desc_lbl.text = ""
		if _preview_props_panel != null:
			_preview_props_panel.visible = false
		if _preview_footer_lbl != null:
			_preview_footer_lbl.text = ""
			_preview_footer_lbl.visible = false
		return

	var def := ItemDatabase.get_item(item_id)
	_preview_icon.texture = _Icons.get_icon_for_instance(inst) if inst != null else _Icons.get_icon(item_id)
	var dur: float = clampf(float(info.get("durability", inst.durability if inst != null else 100.0)), 0.0, 100.0)
	var cnt: int = int(info.get("count", inst.count if inst != null else 1))
	var is_unit: bool = bool(info.get("is_expanded_unit", false))

	var preview_title := def.display_name if def != null else item_id
	if def != null and def.is_container and not def.is_wand() and inst != null and inst.get_contents_total_units() > 0.0001:
		var liq_name := inst.get_liquid_name("zh_CN")
		if not liq_name.is_empty():
			preview_title = "%s · %s" % [preview_title, liq_name]
	_preview_name_lbl.text = preview_title
	var category := def.category if def != null else ""
	_preview_type_icon.tooltip_text = CATEGORIES.get(category, "")
	_preview_type_icon.accessibility_name = _preview_type_icon.tooltip_text
	_preview_type_icon.texture = _Icons.get_symbol("mystery" if category == "knowledge" else category)
	_preview_type_icon.visible = _preview_type_icon.texture != null

	var dur_label := def.get_durability_label() if def != null else "耐久"
	var dur_prefix := "单件%s" % dur_label if is_unit else ("%s" % dur_label if cnt <= 1 else "平均%s" % dur_label)
	var is_broken_weapon := inst != null and inst.is_broken() and def != null and def.category == "weapon"
	var prop_lines: Array[String] = []
	if bool(info.get("is_main_hand", false)):
		prop_lines.append("手持中")
	if is_broken_weapon:
		prop_lines.append("%s　已损坏（可拆取）" % dur_prefix)
	else:
		prop_lines.append("%s　%d%%" % [dur_prefix, int(round(dur))])

	var mix_prop_data: Dictionary = {}
	var footer_lines: Array[String] = []
	var a11y_lines: Array[String] = prop_lines.duplicate()
	if def != null:
		var contents_mass := 0.0
		var total_mass := def.mass_kg * cnt
		if inst != null and inst.has_instance_data() and inst.count == cnt and not is_unit:
			total_mass = inst.get_total_mass()
			contents_mass = inst.get_contents_mass()
		var weight_lines := ItemInstance.get_inspection_weights(def, cnt, total_mass, contents_mass)
		prop_lines.append_array(weight_lines)
		a11y_lines.append_array(weight_lines)
		if inst != null and (def.is_container or def.is_chargeable_weapon() or def.is_wand()):
			var contents_txt := inst.get_inspection_contents()
			prop_lines.append("")
			prop_lines.append(contents_txt)
			a11y_lines.append("")
			a11y_lines.append(contents_txt)
			if inst.has_method("get_inspection_mixture_property_data"):
				mix_prop_data = inst.get_inspection_mixture_property_data()
			if inst.has_method("get_inspection_mixture_properties"):
				var mix_props: String = inst.get_inspection_mixture_properties()
				if not mix_props.is_empty():
					a11y_lines.append("")
					a11y_lines.append(mix_props)
		if inst != null and def.is_container and not def.is_chargeable_weapon():
			var dose := inst.get_contents_total_units() if info.get("is_main_hand", false) else ItemInstance.BACKPACK_DRINK_UNITS
			var effects := inst.get_inspection_drink(dose)
			if not effects.is_empty():
				footer_lines.append(effects)
				a11y_lines.append("")
				a11y_lines.append(effects)
		var def_props := def.get_inspection_properties()
		if not def_props.is_empty():
			if not footer_lines.is_empty():
				footer_lines.append("")
			footer_lines.append_array(def_props)
			if inst != null and (def.is_container or def.is_chargeable_weapon() or def.is_wand()):
				a11y_lines.append("")
			a11y_lines.append_array(def_props)
	_preview_frame.tooltip_text = ""
	_preview_frame.accessibility_name = "%s\n%s" % [_preview_name_lbl.text, "\n".join(a11y_lines)]
	_preview_dur_bar.tooltip_text = ("%s　已损坏（可拆取）" % dur_prefix) if is_broken_weapon else ("%s　%d%%" % [dur_prefix, roundi(dur)])
	_preview_dur_bar.accessibility_name = _preview_dur_bar.tooltip_text

	_preview_dur_bar.visible = true
	_preview_dur_bar.value = dur
	var fill_col := _UIPanelStyle.MINT if dur >= 65.0 else (_UIPanelStyle.HAZARD if dur >= 30.0 else BAR_LOW)
	_UIPanelStyle.style_thin_progress_bar(_preview_dur_bar, fill_col, _UIPanelStyle.PAPER_SHADOW, 8)

	if def != null and not def.description.is_empty():
		if not footer_lines.is_empty():
			footer_lines.append("")
		footer_lines.append(def.description)

	var has_prop_bars := _UIPanelStyle.populate_property_bars(_preview_props_rows, _preview_props_title_lbl, mix_prop_data, false)
	if _preview_props_panel != null:
		_preview_props_panel.visible = has_prop_bars
	if has_prop_bars:
		_preview_desc_lbl.text = "\n".join(prop_lines)
		if _preview_footer_lbl != null:
			_preview_footer_lbl.text = "\n".join(footer_lines)
			_preview_footer_lbl.visible = not footer_lines.is_empty()
	else:
		if not footer_lines.is_empty():
			if not prop_lines.is_empty():
				prop_lines.append("")
			prop_lines.append_array(footer_lines)
		_preview_desc_lbl.text = "\n".join(prop_lines)
		if _preview_footer_lbl != null:
			_preview_footer_lbl.text = ""
			_preview_footer_lbl.visible = false

func _rebuild_action_buttons(info: Dictionary) -> void:
	if _actions_box == null:
		return
	var state: Array = []
	if inventory != null and not info.is_empty():
		var index: int = info.get("stack_index", -1)
		var held: bool = info.get("is_main_hand", false)
		var hotbar_slot: int = int(info.get("hotbar_slot", inventory.active_hotbar_index))
		var subject := inventory.get_hotbar_item(hotbar_slot) if held else (inventory.stacks[index] if index >= 0 and index < inventory.stacks.size() else null)
		state = [subject, index, held, hotbar_slot, warp_controller != null and warp_controller.is_warping, subject.is_broken() if subject != null else false]
		if subject != null and subject.get_container_capacity() > 0.0:
			state.append(subject.contents.is_empty())
			if not held:
				state.append(ItemInstance.get_drink_blocker(subject.contents))
			if not subject.contents.is_empty():
				for target in inventory.get_pour_targets(subject):
					state.append([target, inventory.find_hotbar_slot(target), target.get_contents_total_units(), target.get_channel_capacity()])
	if state == _action_state:
		return
	_action_state = state
	for c in _actions_box.get_children():
		_actions_box.remove_child(c)
		c.queue_free()

	_selected_wand = null
	if _wand_assemble_btn != null:
		_wand_assemble_btn.visible = false

	if inventory == null or info.is_empty():
		return

	var warp_locked := warp_controller != null and warp_controller.is_warping

	if bool(info.get("is_main_hand", false)):
		var hotbar_slot: int = int(info.get("hotbar_slot", inventory.active_hotbar_index))
		var mh := inventory.get_hotbar_item(hotbar_slot)
		if mh == null:
			return
		var mh_def := mh.get_def()
		if mh.item_id == "old_electronic_record":
			var read_btn := _make_action_btn("use", "阅读记录")
			read_btn.pressed.connect(record_requested.emit.bind(mh))
			_actions_box.add_child(read_btn)
		if mh_def != null and mh_def.is_wand() and _wand_assemble_btn != null:
			_selected_wand = mh
			_wand_assemble_btn.text = "拆取构件" if mh.is_broken() else "装配液路"
			_wand_assemble_btn.visible = true
		var unequip_btn := _make_action_btn("unequip", "卸下主手")
		unequip_btn.pressed.connect(func():
			if inventory != null:
				inventory.unequip_hotbar_slot(hotbar_slot)
		)
		_actions_box.add_child(unequip_btn)

		var drop_mh_btn := _make_action_btn("drop", "吐出到地面" + ("（跃迁中锁定）" if warp_locked else ""))
		drop_mh_btn.disabled = warp_locked
		drop_mh_btn.pressed.connect(func(): hotbar_drop_requested.emit(hotbar_slot))
		_actions_box.add_child(drop_mh_btn)
		if mh.get_container_capacity() > 0.0 and not mh.contents.is_empty():
			_add_pour_action(mh)
		return

	var idx: int = int(info.get("stack_index", -1))
	if idx < 0 or idx >= inventory.stacks.size():
		return
	var inst := inventory.stacks[idx]
	if inst == null:
		return
	var def := inst.get_def()
	if def == null:
		return

	if def.is_wand() and _wand_assemble_btn != null:
		_selected_wand = inst
		_wand_assemble_btn.text = "拆取构件" if inst.is_broken() else "装配液路"
		_wand_assemble_btn.visible = true

	var equip_btn := _make_action_btn("equip", "装备主手 · " + _throw_hint(def))
	equip_btn.pressed.connect(func():
		if inventory != null and inventory.equip_to_main_hand_from_stack(idx):
			var active_slot := inventory.active_hotbar_index
			var mh := inventory.get_main_hand_item()
			if mh != null:
				_selected_info = _build_hotbar_info(mh, active_slot)
				_grid_widget.mark_selected({})
				_update_detail_panel(_selected_info)
				_rebuild_action_buttons(_selected_info)
	)
	_actions_box.add_child(equip_btn)

	if def.is_mortar_tool:
		var mortar_btn := _make_action_btn("mortar", "捣药")
		mortar_btn.pressed.connect(func(): open_portable_mortar(inst))
		_UIPanelStyle.accent_button(mortar_btn)
		_actions_box.add_child(mortar_btn)

	if def.is_container and not def.is_chargeable_weapon():
		if not inst.contents.is_empty():
			var blocker := ItemInstance.get_drink_blocker(inst.contents)
			var drink_btn := _make_action_btn("use", "饮用" if blocker.is_empty() else blocker)
			drink_btn.disabled = not blocker.is_empty()
			drink_btn.pressed.connect(func(): use_requested.emit(idx))
			_UIPanelStyle.accent_button(drink_btn)
			_actions_box.add_child(drink_btn)

			_add_pour_action(inst)

			var emp_btn := _make_action_btn("empty", "倒空")
			emp_btn.pressed.connect(func(): empty_container_requested.emit(idx))
			_actions_box.add_child(emp_btn)
	elif def.placed_scene != null or def.is_consumable or def.category == "knowledge":
		var use_label := "阅读卷轴" if def.category == "knowledge" else ("选择地面放置" if def.placed_scene != null else ("开启星图传送" if inst.item_id == "simple_teleport_device" else "食用/使用"))
		if inst.item_id == "old_electronic_record":
			use_label = "阅读记录"
		var use_btn := _make_action_btn("use", use_label)
		use_btn.pressed.connect(func(): use_requested.emit(idx))
		_UIPanelStyle.accent_button(use_btn)
		_actions_box.add_child(use_btn)

	var drop1_btn := _make_action_btn("drop", "吐出 1 个" + ("（跃迁中锁定）" if warp_locked else ""))
	drop1_btn.disabled = warp_locked
	drop1_btn.pressed.connect(func(): drop_requested.emit(idx, 1))
	_actions_box.add_child(drop1_btn)

func _add_pour_action(inst: ItemInstance) -> void:
	var targets := inventory.get_pour_targets(inst)
	if not targets.is_empty():
		var pour := MenuButton.new()
		var hint := "分装液体或为武器充能"
		_make_action_btn("pour", hint + " · 选择目标和份数，按原比例转移。", pour)
		pour.flat = false
		var popup := pour.get_popup()
		for i in targets.size():
			var target := targets[i]
			var amounts := "%s / %s" % [ItemInstance.format_units(target.get_contents_total_units()),
				ItemInstance.format_units(target.get_channel_capacity())]
			var target_slot := inventory.find_hotbar_slot(target)
			var slot_tag := ""
			if target_slot >= 0:
				slot_tag = "（主手）" if inventory.get_hotbar_size() == 1 else ("（主手 %d）" % (target_slot + 1))
			var label := target.get_def().display_name + slot_tag
			popup.add_icon_item(_Icons.get_icon_for_instance(target), "%s · %s" % [label, amounts], i)
			popup.set_item_tooltip(i, target.get_contents_summary(true))
			popup.set_item_disabled(i, target.get_contents_total_units() >= target.get_channel_capacity())
		popup.id_pressed.connect(func(id: int): _try_pour(inst, targets[id]))
		_actions_box.add_child(pour)

# ── Inline Liquid Transfer ──────────────────────────────────────────────────
func _try_pour(source: ItemInstance, target: ItemInstance) -> bool:
	if inventory == null or source == null or target == null or source.contents.is_empty() or not inventory.get_pour_targets(source).has(target):
		return false
	var limit := minf(source.get_contents_total_units(), target.get_channel_capacity() - target.get_contents_total_units())
	if limit <= 0.0:
		return false
	var capacity := source.get_container_capacity()
	var filled := source.get_contents_total_units()
	var selectable := minf(minf(filled, capacity), limit)
	if selectable <= 0.0:
		return false

	_transfer_return_mode = _right_mode if _right_mode != "transfer" else "details"
	_close_active_workspaces()
	_transfer_limit = selectable
	_transfer_src_filled = filled
	_transfer_src_cap = capacity
	_transfer_dst_filled = target.get_contents_total_units()
	_transfer_dst_cap = target.get_channel_capacity()
	_transfer_commit = func(units: float): inventory.transfer_contents(source, target, units)
	var charging := target.get_def() != null and target.get_def().is_chargeable_weapon()
	_transfer_action = "充能" if charging else "分装"

	_transfer_src_icon.texture = _Icons.get_icon_for_instance(source)
	_transfer_src_lbl.text = source.get_def().display_name if source.get_def() != null else source.item_id
	_transfer_dst_icon.texture = _Icons.get_icon_for_instance(target)
	_transfer_dst_lbl.text = target.get_def().display_name if target.get_def() != null else target.item_id
	_transfer_confirm_btn.text = "确认充能" if charging else "确认分装"

	_transfer_slider.configure(capacity, minf(filled, capacity), _transfer_limit)
	_on_transfer_slider_changed(_transfer_slider.value)

	var was_open := is_open()
	var prev_mode := _right_mode
	_right_mode = "transfer"
	visible = true
	_sync_right_mode_views()
	if not was_open:
		_animate_open()
	else:
		_update_panel_geometry(true)
		if prev_mode != "transfer":
			_fade_active_right_content()
	return true

func _on_transfer_slider_changed(units: float) -> void:
	if _transfer_amount_lbl != null:
		_transfer_amount_lbl.text = "%s %s / %s 份" % [_transfer_action, _format_transfer_units(units), _format_transfer_units(_transfer_limit)]
	if _transfer_src_amt_lbl != null:
		var src_after := maxf(0.0, _transfer_src_filled - units)
		_transfer_src_amt_lbl.text = "%s → %s / %s" % [ItemInstance.format_units(_transfer_src_filled), ItemInstance.format_units(src_after), ItemInstance.format_units(_transfer_src_cap)]
	if _transfer_dst_amt_lbl != null:
		var dst_after := minf(_transfer_dst_cap, _transfer_dst_filled + units)
		_transfer_dst_amt_lbl.text = "%s → %s / %s" % [ItemInstance.format_units(_transfer_dst_filled), ItemInstance.format_units(dst_after), ItemInstance.format_units(_transfer_dst_cap)]
	if _transfer_confirm_btn != null:
		_transfer_confirm_btn.disabled = units <= 0.0

func _format_transfer_units(units: float) -> String:
	return String.num_scientific(units) if units > 0.0 and units < 0.000001 else String.num(units, 6)

func _confirm_transfer_view() -> void:
	var units := _transfer_slider.value if _transfer_slider != null else 0.0
	var commit := _transfer_commit
	_clear_transfer_state()
	if units > 0.0 and commit.is_valid():
		commit.call(units)
	return_to_details()

func _cancel_transfer_view() -> void:
	_clear_transfer_state()
	return_to_details()

func _throw_hint(def: ItemDefinition) -> String:
	if def.id == "old_electronic_record":
		return "右键阅读记录。"
	if def.is_wand():
		return "装配药瓶与导管后，右键向光标发射。"
	if def.is_sling():
		return "消耗背包碎石，右键向光标发射物理石弹。"
	return "R 抛出容器 · 右键瞄准投掷，命中碎裂。" if def.shatter_radius > 0.0 else "按 R 向光标投掷。"

func _make_action_btn(symbol: String, hint: String, btn: Button = null) -> Button:
	if btn == null:
		btn = Button.new()
	Workshop.action_button(btn, symbol, hint)
	btn.custom_minimum_size = Vector2(40, 40)
	btn.add_theme_stylebox_override("normal", _UIPanelStyle.make_chamfer_panel(2, 2, _UIPanelStyle.SURFACE, _UIPanelStyle.SURFACE, 4, 4))
	btn.add_theme_stylebox_override("disabled", _UIPanelStyle.make_chamfer_panel(2, 2, _UIPanelStyle.WELL, _UIPanelStyle.LINE, 4, 4))
	return btn

func _refresh_capacity() -> void:
	var carry_w := inventory.get_total_mass()
	var wmax := inventory.get_max_carry_mass()
	_capacity_meter.tooltip_text = "体内容量 · 负重 %.2f / %.2f kg" % [carry_w, wmax]
	_capacity_meter.accessibility_name = _capacity_meter.tooltip_text
	_carry_bar.max_value = maxf(wmax, 0.001)
	_carry_bar.value = carry_w
	_slime_status.tooltip_text = "质量 %.1f kg\n机动 %.2f×" % [
		slime_stats.mass, slime_stats.get_total_move_mult(carry_w)]
	_slime_status.accessibility_name = _slime_status.tooltip_text

func refresh(rebuild_grid := true) -> void:
	if not visible or inventory == null or slime_stats == null or _capacity_meter == null:
		return

	_refresh_capacity()
	if rebuild_grid:
		_grid_widget.refresh()
	if _hovered_tooltip_source == "grid" and (_grid_widget == null or not is_inside_tree() or not _grid_widget.is_hover_valid_at(get_viewport().get_mouse_position())):
		_clear_item_hover()
	var selected_hotbar_slot := int(_selected_info.get("hotbar_slot", inventory.active_hotbar_index))
	var inspected_hotbar := inventory.get_hotbar_item(selected_hotbar_slot)
	var mh := inventory.get_main_hand_item()
	if bool(_selected_info.get("is_main_hand", false)) and inspected_hotbar != null:
		_selected_info = _build_hotbar_info(inspected_hotbar, selected_hotbar_slot)
	elif mh != null and inventory.stacks.is_empty() and _grid_widget.category_filter == "all":
		_selected_info = _build_hotbar_info(mh, inventory.active_hotbar_index)
	else:
		_selected_info = _grid_widget.selected_info(_selected_info)
	_grid_widget.mark_selected({} if _selected_info.get("is_main_hand", false) else _selected_info)

	_update_detail_panel(_selected_info)
	_rebuild_action_buttons(_selected_info)
