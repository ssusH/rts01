extends Control
class_name InventoryHUD

signal item_drag_released(item: Dictionary, source_index: int, screen_position: Vector2)
signal item_drag_hovered(item: Dictionary, screen_position: Vector2)
signal item_drag_left_inventory()
signal item_drag_finished()

const CELL_SIZE := Vector2(84.0, 58.0)
const DRAG_THRESHOLD := 6.0

var inventory
var _open_button: Button
var _panel: ColorRect
var _title_label: Label
var _grid: GridContainer
var _notice_label: Label
var _detail_popup: ColorRect
var _detail_popup_label: Label
var _discard_button: Button
var _drag_preview: Label
var _cell_controls: Array[Control] = []
var _drag_source_index: int = -1
var _drag_start_position := Vector2.ZERO
var _dragging: bool = false

func setup(manager) -> void:
	inventory = manager
	_build_ui()
	_sync_viewport_rect()
	if get_tree() and get_tree().root:
		get_tree().root.size_changed.connect(_sync_viewport_rect)
	if inventory:
		inventory.inventory_changed.connect(_refresh)
		inventory.capacity_changed.connect(_on_capacity_changed)
		inventory.item_added.connect(_on_item_added)
		inventory.item_rejected.connect(_on_item_rejected)
	_refresh()

func get_backpack_button_screen_center() -> Vector2:
	return _open_button.get_global_rect().get_center() if _open_button else Vector2.ZERO

func _input(event: InputEvent) -> void:
	if _panel == null:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if _panel.visible and _drag_source_index < 0 and not _panel.get_global_rect().has_point(event.global_position):
			if _open_button == null or not _open_button.get_global_rect().has_point(event.global_position):
				_panel.visible = false
				_hide_detail_popup()
				return
	if _drag_source_index < 0:
		return
	if event is InputEventMouseMotion:
		if not _dragging and event.global_position.distance_to(_drag_start_position) >= DRAG_THRESHOLD:
			_begin_drag(inventory.get_item(_drag_source_index), event.global_position)
		elif _dragging:
			_update_drag_preview(event.global_position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		if _dragging:
			_finish_drag(event.global_position)
		else:
			if _panel.visible:
				_show_item_detail(inventory.get_item(_drag_source_index), event.global_position)
		_cancel_drag()
		item_drag_finished.emit()

func _build_ui() -> void:
	anchor_left = 0.0
	anchor_top = 0.0
	anchor_right = 0.0
	anchor_bottom = 0.0
	offset_left = 0.0
	offset_top = 0.0
	offset_right = 0.0
	offset_bottom = 0.0
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	_open_button = Button.new()
	_open_button.text = "背包"
	_open_button.tooltip_text = "打开行囊"
	_open_button.custom_minimum_size = Vector2(112.0, 48.0)
	_open_button.anchor_left = 1.0
	_open_button.anchor_top = 1.0
	_open_button.anchor_right = 1.0
	_open_button.anchor_bottom = 1.0
	_open_button.offset_left = -132.0
	_open_button.offset_top = -66.0
	_open_button.offset_right = -16.0
	_open_button.offset_bottom = -16.0
	_open_button.pressed.connect(_toggle_panel)
	add_child(_open_button)

	_notice_label = Label.new()
	_notice_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_notice_label.add_theme_font_size_override("font_size", 15)
	_notice_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.62))
	_notice_label.anchor_left = 1.0
	_notice_label.anchor_top = 1.0
	_notice_label.anchor_right = 1.0
	_notice_label.anchor_bottom = 1.0
	_notice_label.offset_left = -440.0
	_notice_label.offset_top = -112.0
	_notice_label.offset_right = -16.0
	_notice_label.offset_bottom = -78.0
	add_child(_notice_label)

	_panel = ColorRect.new()
	_panel.color = Color(0.025, 0.03, 0.04, 0.94)
	_panel.anchor_left = 1.0
	_panel.anchor_top = 1.0
	_panel.anchor_right = 1.0
	_panel.anchor_bottom = 1.0
	_panel.offset_left = -782.0
	_panel.offset_top = -534.0
	_panel.offset_right = -16.0
	_panel.offset_bottom = -78.0
	_panel.visible = false
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_panel)

	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 10)
	layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layout.offset_left = 16.0
	layout.offset_top = 14.0
	layout.offset_right = -16.0
	layout.offset_bottom = -14.0
	_panel.add_child(layout)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	layout.add_child(header)

	_title_label = Label.new()
	_title_label.text = "行囊"
	_title_label.add_theme_font_size_override("font_size", 22)
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_title_label)

	_discard_button = Button.new()
	_discard_button.text = "丢弃"
	_discard_button.tooltip_text = "拖动装备到这里销毁"
	_discard_button.custom_minimum_size = Vector2(108.0, 36.0)
	header.add_child(_discard_button)

	var close_button := Button.new()
	close_button.text = "关闭"
	close_button.custom_minimum_size = Vector2(76.0, 36.0)
	close_button.pressed.connect(_toggle_panel)
	header.add_child(close_button)

	var body := VBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(body)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)

	_grid = GridContainer.new()
	_grid.add_theme_constant_override("h_separation", 6)
	_grid.add_theme_constant_override("v_separation", 6)
	scroll.add_child(_grid)

	_detail_popup = ColorRect.new()
	_detail_popup.color = Color(0.035, 0.04, 0.05, 0.96)
	_detail_popup.visible = false
	_detail_popup.mouse_filter = Control.MOUSE_FILTER_STOP
	_detail_popup.custom_minimum_size = Vector2(240.0, 156.0)
	add_child(_detail_popup)

	_detail_popup_label = Label.new()
	_detail_popup_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail_popup_label.add_theme_font_size_override("font_size", 15)
	_detail_popup_label.add_theme_color_override("font_color", Color(0.92, 0.94, 0.9))
	_detail_popup_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_detail_popup_label.offset_left = 12.0
	_detail_popup_label.offset_top = 10.0
	_detail_popup_label.offset_right = -12.0
	_detail_popup_label.offset_bottom = -10.0
	_detail_popup.add_child(_detail_popup_label)

	_drag_preview = Label.new()
	_drag_preview.visible = false
	_drag_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drag_preview.custom_minimum_size = CELL_SIZE
	_drag_preview.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_drag_preview.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_drag_preview.add_theme_font_size_override("font_size", 12)
	add_child(_drag_preview)

func _toggle_panel() -> void:
	if _panel:
		_panel.visible = not _panel.visible
		if not _panel.visible:
			_cancel_drag()
			_hide_detail_popup()

func _sync_viewport_rect() -> void:
	var viewport_size := get_viewport_rect().size
	position = Vector2.ZERO
	size = viewport_size

func _on_capacity_changed(_columns: int, _rows: int) -> void:
	_refresh()

func _refresh() -> void:
	if inventory == null or _grid == null:
		return
	_grid.columns = inventory.columns
	_title_label.text = "行囊  %d/%d" % [inventory.get_used_slots(), inventory.get_capacity()]
	_open_button.text = "背包 %d/%d" % [inventory.get_used_slots(), inventory.get_capacity()]
	for child in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()
	_cell_controls.clear()
	for i in range(inventory.get_capacity()):
		var cell := _make_cell(i, inventory.get_item(i))
		_grid.add_child(cell)
		_cell_controls.append(cell)

func _make_cell(index: int, item: Dictionary) -> Control:
	var cell := Button.new()
	cell.custom_minimum_size = CELL_SIZE
	cell.focus_mode = Control.FOCUS_NONE
	cell.text = ""
	cell.tooltip_text = "空格子" if item.is_empty() else _item_tooltip(item)
	cell.gui_input.connect(_on_cell_gui_input.bind(index))
	if item.is_empty():
		cell.modulate = Color(0.52, 0.56, 0.6, 0.58)
		return cell
	var tier := int(item.get("tier", 1))
	cell.modulate = _tier_color(tier)
	cell.text = "%s\nT%d" % [str(item.get("name", "装备")), tier]
	cell.add_theme_font_size_override("font_size", 12)
	return cell

func _on_cell_gui_input(event: InputEvent, index: int) -> void:
	if inventory == null:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		var item: Dictionary = inventory.get_item(index)
		if item.is_empty():
			return
		_drag_source_index = index
		_drag_start_position = event.global_position
		_dragging = false

func _begin_drag(item: Dictionary, position: Vector2) -> void:
	if item.is_empty():
		return
	_dragging = true
	_hide_detail_popup()
	_drag_preview.text = "%s\nT%d" % [str(item.get("name", "装备")), int(item.get("tier", 1))]
	_drag_preview.modulate = _tier_color(int(item.get("tier", 1)))
	_drag_preview.visible = true
	_update_drag_preview(position)

func _update_drag_preview(position: Vector2) -> void:
	_drag_preview.position = position - CELL_SIZE * 0.5
	var item: Dictionary = inventory.get_item(_drag_source_index) if inventory and _drag_source_index >= 0 else {}
	if not item.is_empty():
		item_drag_hovered.emit(item, position)
	if _panel and _panel.visible and not _panel.get_global_rect().has_point(position):
		_panel.visible = false
		_hide_detail_popup()
		item_drag_left_inventory.emit()

func _finish_drag(position: Vector2) -> void:
	if inventory == null or _drag_source_index < 0:
		return
	if _panel.visible and _discard_button and _discard_button.get_global_rect().has_point(position):
		var discarded: Dictionary = inventory.discard_item(_drag_source_index)
		if not discarded.is_empty():
			_notice_label.text = "已丢弃：%s" % str(discarded.get("name", "装备"))
			_hide_detail_popup()
			_clear_notice_later()
		return
	var target_index := _cell_index_at(position)
	if target_index >= 0:
		if inventory.move_item(_drag_source_index, target_index):
			_notice_label.text = "已移动装备"
			_clear_notice_later()
		return
	var item: Dictionary = inventory.get_item(_drag_source_index)
	if not item.is_empty():
		item_drag_released.emit(item, _drag_source_index, position)

func _cell_index_at(position: Vector2) -> int:
	for i in range(_cell_controls.size()):
		if _cell_controls[i].get_global_rect().has_point(position):
			return i
	return -1

func _cancel_drag() -> void:
	_drag_source_index = -1
	_dragging = false
	if _drag_preview:
		_drag_preview.visible = false

func _show_item_detail(item: Dictionary, screen_position: Vector2 = Vector2.ZERO) -> void:
	if item.is_empty():
		_hide_detail_popup()
		return
	var lines := [
		"名称：%s" % str(item.get("name", "装备")),
		"类型：%s / %s" % [_slot_name(str(item.get("slot", "unknown"))), str(item.get("category", "equipment"))],
		"属性："
	]
	var has_attr := false
	var flats: Dictionary = item.get("flat_modifiers", {})
	for key in flats.keys():
		lines.append("%s +%s" % [_attribute_name(str(key)), str(flats[key])])
		has_attr = true
	var multipliers: Dictionary = item.get("multiplier_modifiers", {})
	for key in multipliers.keys():
		lines.append("%s x%s" % [_attribute_name(str(key)), str(multipliers[key])])
		has_attr = true
	if not has_attr:
		lines.append("无")
	_detail_popup_label.text = "\n".join(lines)
	_detail_popup.size = Vector2(250.0, 164.0)
	var desired_position := screen_position + Vector2(16.0, 12.0)
	var viewport_size := get_viewport_rect().size
	desired_position.x = clampf(desired_position.x, 8.0, maxf(8.0, viewport_size.x - _detail_popup.size.x - 8.0))
	desired_position.y = clampf(desired_position.y, 8.0, maxf(8.0, viewport_size.y - _detail_popup.size.y - 8.0))
	_detail_popup.position = desired_position
	_detail_popup.visible = true

func _hide_detail_popup() -> void:
	if _detail_popup:
		_detail_popup.visible = false

func _item_tooltip(item: Dictionary) -> String:
	var lines := [
		str(item.get("name", "装备")),
		"部位：%s  类型：%s  档位：T%d" % [
			_slot_name(str(item.get("slot", "unknown"))),
			str(item.get("category", "equipment")),
			int(item.get("tier", 1))
		]
	]
	var flats: Dictionary = item.get("flat_modifiers", {})
	for key in flats.keys():
		lines.append("%s +%s" % [_attribute_name(str(key)), str(flats[key])])
	var multipliers: Dictionary = item.get("multiplier_modifiers", {})
	for key in multipliers.keys():
		lines.append("%s x%s" % [_attribute_name(str(key)), str(multipliers[key])])
	return "\n".join(lines)

func _slot_name(slot: String) -> String:
	match slot:
		"weapon":
			return "武器"
		"armor":
			return "防具"
		"jewelry":
			return "饰品"
	return slot

func _attribute_name(attribute: String) -> String:
	match attribute:
		"attack_damage":
			return "攻击"
		"attack_range":
			return "射程"
		"attack_speed":
			return "攻速"
		"health":
			return "生命"
	return attribute

func _tier_color(tier: int) -> Color:
	match tier:
		2:
			return Color(0.58, 0.9, 0.68)
		3:
			return Color(0.55, 0.72, 1.0)
		4:
			return Color(1.0, 0.72, 0.32)
	return Color(0.92, 0.92, 0.86)

func _on_item_added(item: Dictionary, _slot_index: int) -> void:
	_notice_label.text = "获得：%s" % str(item.get("name", "装备"))
	_clear_notice_later()

func _on_item_rejected(item: Dictionary, reason: String) -> void:
	if reason == "inventory_full":
		_notice_label.text = "背包已满，无法获得：%s" % str(item.get("name", "装备"))
	else:
		_notice_label.text = "无法放入物品"
	_clear_notice_later()

func _clear_notice_later() -> void:
	var tree := get_tree()
	if tree == null:
		return
	await tree.create_timer(2.2).timeout
	if is_instance_valid(_notice_label):
		_notice_label.text = ""
