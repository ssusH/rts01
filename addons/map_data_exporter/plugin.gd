@tool
extends EditorPlugin

const MapDataExporter := preload("res://addons/map_data_exporter/map_data_exporter.gd")

var _dock: VBoxContainer
var _scene_path_edit: LineEdit
var _map_name_edit: LineEdit
var _status_label: Label
var _file_dialog: FileDialog

func _enter_tree() -> void:
	_create_ui()
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _dock)

func _exit_tree() -> void:
	if _dock:
		remove_control_from_docks(_dock)
		_dock.queue_free()

func _create_ui() -> void:
	_dock = VBoxContainer.new()
	_dock.name = "地图导出"
	_dock.custom_minimum_size = Vector2(460.0, 260.0)
	_dock.add_theme_constant_override("separation", 8)

	var title := Label.new()
	title.text = "地图数据导出器"
	title.add_theme_font_size_override("font_size", 18)
	_dock.add_child(title)

	var help := Label.new()
	help.text = "从场景中的 TileMap_Base / TileMap_Obstacle / TileMap_Ground 导出 MapSystem JSON。"
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dock.add_child(help)

	_scene_path_edit = LineEdit.new()
	_scene_path_edit.placeholder_text = "res://scenes/Maps/my_map.tscn"
	_dock.add_child(_make_labeled_row("场景文件", _scene_path_edit))

	var scene_buttons := HBoxContainer.new()
	scene_buttons.add_theme_constant_override("separation", 6)
	scene_buttons.add_child(_make_button("选择 .tscn", _show_scene_picker))
	scene_buttons.add_child(_make_button("使用当前场景", _use_current_scene))
	_dock.add_child(scene_buttons)

	_map_name_edit = LineEdit.new()
	_map_name_edit.placeholder_text = "草地溪流战场"
	_dock.add_child(_make_labeled_row("地图名", _map_name_edit))

	var export_button := _make_button("导出地图 JSON", _export_map)
	export_button.custom_minimum_size = Vector2(0.0, 36.0)
	_dock.add_child(export_button)

	var output_label := Label.new()
	output_label.text = "输出目录：%s" % MapDataExporter.MAP_OUTPUT_DIR
	output_label.add_theme_font_size_override("font_size", 12)
	_dock.add_child(output_label)

	_status_label = Label.new()
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dock.add_child(_status_label)

	_file_dialog = FileDialog.new()
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = FileDialog.ACCESS_RESOURCES
	_file_dialog.filters = PackedStringArray(["*.tscn ; Packed Scene"])
	_file_dialog.file_selected.connect(_on_scene_file_selected)
	_dock.add_child(_file_dialog)

func _make_labeled_row(label_text: String, control: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size = Vector2(72.0, 0.0)
	row.add_child(label)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	return row

func _make_button(text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(callback)
	return button

func _show_scene_picker() -> void:
	_file_dialog.popup_centered_ratio(0.72)

func _on_scene_file_selected(path: String) -> void:
	_scene_path_edit.text = path
	if _map_name_edit.text.strip_edges().is_empty():
		_map_name_edit.text = path.get_file().get_basename()

func _use_current_scene() -> void:
	var root := get_editor_interface().get_edited_scene_root()
	if root == null or root.scene_file_path.is_empty():
		_set_status("当前场景还没有保存为 .tscn，无法作为导出源。", true)
		return
	_scene_path_edit.text = root.scene_file_path
	if _map_name_edit.text.strip_edges().is_empty():
		_map_name_edit.text = root.scene_file_path.get_file().get_basename()
	_set_status("已使用当前打开场景。")

func _export_map() -> void:
	var exporter = MapDataExporter.new()
	var result: Dictionary = exporter.export_scene_to_file(_scene_path_edit.text, _map_name_edit.text)
	if result.get("ok", false) != true:
		_set_status("导出失败：%s" % result.get("error", exporter.error_message), true)
		return
	get_editor_interface().get_resource_filesystem().scan_sources()
	var map_data: Dictionary = result["map_data"]
	_set_status("导出成功：%s，尺寸 %dx%d。" % [result["output_path"], int(map_data["width"]), int(map_data["height"])])

func _set_status(message: String, is_error: bool = false) -> void:
	_status_label.text = message
	_status_label.add_theme_color_override("font_color", Color(0.95, 0.28, 0.16) if is_error else Color(0.35, 0.82, 0.45))
