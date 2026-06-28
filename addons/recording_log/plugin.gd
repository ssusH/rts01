@tool
extends EditorPlugin

const SETTINGS_PATH := "user://recording_log_settings.cfg"
const DEFAULT_OUTPUT_DIR := "/Users/ly/GodotProject/rts01视频日志"
const DEFAULT_PREFIX := "recording_log"
const DEFAULT_FPS := 60
const DEFAULT_SECONDS := 60
const DEFAULT_WIDTH := 1920
const DEFAULT_HEIGHT := 1080
const DEFAULT_FFMPEG_PATH := "/opt/homebrew/bin/ffmpeg"

var _dock: VBoxContainer
var _output_dir_edit: LineEdit
var _prefix_edit: LineEdit
var _fps_spin: SpinBox
var _seconds_spin: SpinBox
var _resolution_check: CheckBox
var _width_spin: SpinBox
var _height_spin: SpinBox
var _mp4_check: CheckBox
var _keep_avi_check: CheckBox
var _quality_option: OptionButton
var _ffmpeg_path_edit: LineEdit
var _start_button: Button
var _open_dir_button: Button
var _status_label: Label
var _file_dialog: FileDialog
var _poll_timer: Timer

var _active_pid := -1
var _active_stage := ""
var _last_movie_path := ""
var _last_mp4_path := ""


func _enter_tree() -> void:
	_create_ui()
	add_control_to_dock(DOCK_SLOT_RIGHT_BL, _dock)
	add_child(_poll_timer)


func _exit_tree() -> void:
	_save_settings()

	if _poll_timer:
		_poll_timer.stop()
		_poll_timer.queue_free()

	if _file_dialog:
		_file_dialog.queue_free()

	if _dock:
		remove_control_from_docks(_dock)
		_dock.queue_free()


func _create_ui() -> void:
	_dock = VBoxContainer.new()
	_dock.name = "录像日志"
	_dock.custom_minimum_size = Vector2(300, 360)
	_dock.add_theme_constant_override("separation", 10)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 10)
	_dock.add_child(margin)

	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 10)
	margin.add_child(content)

	var title := Label.new()
	title.text = "录像日志"
	title.add_theme_font_size_override("font_size", 18)
	content.add_child(title)

	var dir_label := Label.new()
	dir_label.text = "保存目录"
	content.add_child(dir_label)

	var dir_row := HBoxContainer.new()
	dir_row.add_theme_constant_override("separation", 6)
	content.add_child(dir_row)

	_output_dir_edit = LineEdit.new()
	_output_dir_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dir_row.add_child(_output_dir_edit)

	var browse_button := Button.new()
	browse_button.tooltip_text = "选择保存目录"
	browse_button.text = "..."
	browse_button.pressed.connect(_on_browse_pressed)
	dir_row.add_child(browse_button)

	var prefix_label := Label.new()
	prefix_label.text = "文件名前缀"
	content.add_child(prefix_label)

	_prefix_edit = LineEdit.new()
	_prefix_edit.placeholder_text = DEFAULT_PREFIX
	content.add_child(_prefix_edit)

	var options := GridContainer.new()
	options.columns = 2
	options.add_theme_constant_override("h_separation", 10)
	options.add_theme_constant_override("v_separation", 8)
	content.add_child(options)

	options.add_child(_make_label("FPS"))
	_fps_spin = SpinBox.new()
	_fps_spin.min_value = 1
	_fps_spin.max_value = 240
	options.add_child(_fps_spin)

	options.add_child(_make_label("秒数"))
	_seconds_spin = SpinBox.new()
	_seconds_spin.min_value = 1
	_seconds_spin.max_value = 3600
	options.add_child(_seconds_spin)

	_resolution_check = CheckBox.new()
	_resolution_check.text = "指定分辨率"
	_resolution_check.toggled.connect(_on_resolution_toggled)
	content.add_child(_resolution_check)

	var resolution_grid := GridContainer.new()
	resolution_grid.columns = 2
	resolution_grid.add_theme_constant_override("h_separation", 10)
	resolution_grid.add_theme_constant_override("v_separation", 8)
	content.add_child(resolution_grid)

	resolution_grid.add_child(_make_label("宽度"))
	_width_spin = SpinBox.new()
	_width_spin.min_value = 320
	_width_spin.max_value = 7680
	resolution_grid.add_child(_width_spin)

	resolution_grid.add_child(_make_label("高度"))
	_height_spin = SpinBox.new()
	_height_spin.min_value = 180
	_height_spin.max_value = 4320
	resolution_grid.add_child(_height_spin)

	_mp4_check = CheckBox.new()
	_mp4_check.text = "录完转成 MP4"
	_mp4_check.toggled.connect(_on_mp4_toggled)
	content.add_child(_mp4_check)

	_keep_avi_check = CheckBox.new()
	_keep_avi_check.text = "保留临时 AVI"
	content.add_child(_keep_avi_check)

	var quality_row := HBoxContainer.new()
	quality_row.add_theme_constant_override("separation", 8)
	content.add_child(quality_row)

	var quality_label := Label.new()
	quality_label.text = "MP4 质量"
	quality_row.add_child(quality_label)

	_quality_option = OptionButton.new()
	_quality_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_quality_option.add_item("高", 0)
	_quality_option.add_item("中", 1)
	_quality_option.add_item("低", 2)
	quality_row.add_child(_quality_option)

	var ffmpeg_label := Label.new()
	ffmpeg_label.text = "ffmpeg 路径"
	content.add_child(ffmpeg_label)

	_ffmpeg_path_edit = LineEdit.new()
	_ffmpeg_path_edit.placeholder_text = DEFAULT_FFMPEG_PATH
	content.add_child(_ffmpeg_path_edit)

	var button_row := HBoxContainer.new()
	button_row.add_theme_constant_override("separation", 6)
	content.add_child(button_row)

	_start_button = Button.new()
	_start_button.text = "开始录制当前场景"
	_start_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_start_button.pressed.connect(_on_start_pressed)
	button_row.add_child(_start_button)

	_open_dir_button = Button.new()
	_open_dir_button.text = "打开目录"
	_open_dir_button.pressed.connect(_on_open_dir_pressed)
	button_row.add_child(_open_dir_button)

	_status_label = Label.new()
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.text = "就绪"
	content.add_child(_status_label)

	_file_dialog = FileDialog.new()
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.title = "选择录像保存目录"
	_file_dialog.dir_selected.connect(_on_dir_selected)
	_dock.add_child(_file_dialog)

	_poll_timer = Timer.new()
	_poll_timer.wait_time = 1.0
	_poll_timer.timeout.connect(_on_poll_timer_timeout)

	_load_settings()
	_on_resolution_toggled(_resolution_check.button_pressed)
	_on_mp4_toggled(_mp4_check.button_pressed)


func _make_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


func _load_settings() -> void:
	var config := ConfigFile.new()
	var err := config.load(SETTINGS_PATH)

	_output_dir_edit.text = str(config.get_value("recording", "output_dir", _get_default_output_dir()))
	_prefix_edit.text = str(config.get_value("recording", "prefix", DEFAULT_PREFIX))
	_fps_spin.value = int(config.get_value("recording", "fps", DEFAULT_FPS))
	_seconds_spin.value = int(config.get_value("recording", "seconds", DEFAULT_SECONDS))
	_resolution_check.button_pressed = bool(config.get_value("recording", "use_resolution", true))
	_width_spin.value = int(config.get_value("recording", "width", DEFAULT_WIDTH))
	_height_spin.value = int(config.get_value("recording", "height", DEFAULT_HEIGHT))
	_mp4_check.button_pressed = bool(config.get_value("recording", "convert_to_mp4", true))
	_keep_avi_check.button_pressed = bool(config.get_value("recording", "keep_avi", false))
	_quality_option.select(int(config.get_value("recording", "mp4_quality", 0)))
	_ffmpeg_path_edit.text = str(config.get_value("recording", "ffmpeg_path", DEFAULT_FFMPEG_PATH))

	if err != OK and err != ERR_FILE_NOT_FOUND:
		_set_status("读取设置失败，将使用默认值。")


func _save_settings() -> void:
	if not _output_dir_edit:
		return

	var config := ConfigFile.new()
	config.set_value("recording", "output_dir", _output_dir_edit.text.strip_edges())
	config.set_value("recording", "prefix", _prefix_edit.text.strip_edges())
	config.set_value("recording", "fps", int(_fps_spin.value))
	config.set_value("recording", "seconds", int(_seconds_spin.value))
	config.set_value("recording", "use_resolution", _resolution_check.button_pressed)
	config.set_value("recording", "width", int(_width_spin.value))
	config.set_value("recording", "height", int(_height_spin.value))
	config.set_value("recording", "convert_to_mp4", _mp4_check.button_pressed)
	config.set_value("recording", "keep_avi", _keep_avi_check.button_pressed)
	config.set_value("recording", "mp4_quality", _quality_option.selected)
	config.set_value("recording", "ffmpeg_path", _ffmpeg_path_edit.text.strip_edges())
	config.save(SETTINGS_PATH)


func _get_default_output_dir() -> String:
	var movie_file := str(ProjectSettings.get_setting("editor/movie_writer/movie_file", ""))
	if not movie_file.is_empty():
		return movie_file.get_base_dir()
	return DEFAULT_OUTPUT_DIR


func _on_browse_pressed() -> void:
	var current_dir := _normalize_dir(_output_dir_edit.text.strip_edges())
	if not current_dir.is_empty():
		_file_dialog.current_dir = current_dir
	get_editor_interface().popup_dialog_centered(_file_dialog, Vector2i(760, 500))


func _on_dir_selected(dir: String) -> void:
	_output_dir_edit.text = dir
	_save_settings()


func _on_resolution_toggled(enabled: bool) -> void:
	if _width_spin:
		_width_spin.editable = enabled
	if _height_spin:
		_height_spin.editable = enabled


func _on_mp4_toggled(enabled: bool) -> void:
	if _ffmpeg_path_edit:
		_ffmpeg_path_edit.editable = enabled
	if _keep_avi_check:
		_keep_avi_check.disabled = not enabled
	if _quality_option:
		_quality_option.disabled = not enabled


func _on_start_pressed() -> void:
	if _active_pid != -1 and OS.is_process_running(_active_pid):
		_set_status("已有任务正在运行。")
		return

	var root := get_editor_interface().get_edited_scene_root()
	if root == null:
		_set_status("没有打开当前场景。")
		return

	var scene_path := root.scene_file_path
	if scene_path.is_empty():
		_set_status("当前场景还没有保存，请先保存场景。")
		return

	var save_err := get_editor_interface().save_scene()
	if save_err != OK:
		_set_status("保存当前场景失败，错误码：%d" % save_err)
		return

	var output_dir := _normalize_dir(_output_dir_edit.text.strip_edges())
	if output_dir.is_empty():
		_set_status("请先指定保存目录。")
		return

	var dir_err := DirAccess.make_dir_recursive_absolute(output_dir)
	if dir_err != OK:
		_set_status("创建保存目录失败，错误码：%d" % dir_err)
		return

	var timestamp := Time.get_datetime_string_from_system(false, true).replace(":", "-")
	var prefix := _sanitize_filename(_prefix_edit.text.strip_edges())
	if prefix.is_empty():
		prefix = DEFAULT_PREFIX

	var scene_name := _sanitize_filename(scene_path.get_file().get_basename())
	var movie_filename := "%s_%s_%s.avi" % [prefix, scene_name, timestamp]
	var movie_path := output_dir.path_join(movie_filename)
	var mp4_path := output_dir.path_join("%s_%s_%s.mp4" % [prefix, scene_name, timestamp])
	var frames := int(_fps_spin.value) * int(_seconds_spin.value)

	var args := PackedStringArray([
		"--path",
		ProjectSettings.globalize_path("res://"),
		"--scene",
		scene_path,
		"--write-movie",
		movie_path,
		"--fixed-fps",
		str(int(_fps_spin.value)),
		"--quit-after",
		str(frames),
	])

	if _resolution_check.button_pressed:
		args.append("--resolution")
		args.append("%dx%d" % [int(_width_spin.value), int(_height_spin.value)])

	var pid := OS.create_process(OS.get_executable_path(), args)
	if pid == -1:
		_set_status("启动 Godot 录像进程失败。")
		return

	_active_pid = pid
	_active_stage = "recording"
	_last_movie_path = movie_path
	_last_mp4_path = mp4_path
	_start_button.disabled = true
	_poll_timer.start()
	_save_settings()
	if _mp4_check.button_pressed:
		_set_status("录制中，完成后会转成 MP4：%s" % mp4_path)
	else:
		_set_status("录制中：%s" % movie_path)


func _on_poll_timer_timeout() -> void:
	if _active_pid == -1:
		_poll_timer.stop()
		return

	if OS.is_process_running(_active_pid):
		return

	if _active_stage == "recording":
		if _mp4_check.button_pressed:
			_start_mp4_conversion()
			return

		_finish_task("录制完成：%s" % _last_movie_path)
		return

	if _active_stage == "converting":
		if not _file_has_content(_last_mp4_path):
			_finish_task("MP4 转码可能失败，请检查临时 AVI：%s" % _last_movie_path)
			return

		if not _keep_avi_check.button_pressed and FileAccess.file_exists(_last_movie_path):
			var remove_err := DirAccess.remove_absolute(_last_movie_path)
			if remove_err != OK:
				_finish_task("MP4 已完成，但删除临时 AVI 失败，错误码：%d\n%s" % [remove_err, _last_mp4_path])
				return

		_finish_task("MP4 已完成：%s" % _last_mp4_path)
		return

	_finish_task("任务完成。")


func _start_mp4_conversion() -> void:
	var ffmpeg_path := _ffmpeg_path_edit.text.strip_edges()
	if ffmpeg_path.is_empty():
		ffmpeg_path = DEFAULT_FFMPEG_PATH

	if not _can_run_ffmpeg(ffmpeg_path):
		_finish_task("AVI 已完成，但找不到 ffmpeg，未能转 MP4：%s" % _last_movie_path)
		return

	var args := PackedStringArray([
		"-y",
		"-i",
		_last_movie_path,
		"-c:v",
		"libx264",
		"-pix_fmt",
		"yuv420p",
		"-preset",
		_get_mp4_quality_preset(),
		"-tune",
		"animation",
		"-movflags",
		"+faststart",
		"-crf",
		_get_mp4_quality_crf(),
		_last_mp4_path,
	])

	var pid := OS.create_process(ffmpeg_path, args)
	if pid == -1:
		_finish_task("AVI 已完成，但启动 ffmpeg 失败：%s" % _last_movie_path)
		return

	_active_pid = pid
	_active_stage = "converting"
	_set_status("正在转成 %s 档 MP4：%s" % [_get_mp4_quality_label(), _last_mp4_path])


func _finish_task(message: String) -> void:
	_active_pid = -1
	_active_stage = ""
	_poll_timer.stop()
	_start_button.disabled = false
	_set_status(message)


func _can_run_ffmpeg(path: String) -> bool:
	if path == "ffmpeg":
		return true
	return FileAccess.file_exists(path)


func _get_mp4_quality_label() -> String:
	match _quality_option.selected:
		0:
			return "高"
		1:
			return "中"
		2:
			return "低"
		_:
			return "高"


func _get_mp4_quality_crf() -> String:
	match _quality_option.selected:
		0:
			return "8"
		1:
			return "18"
		2:
			return "26"
		_:
			return "8"


func _get_mp4_quality_preset() -> String:
	match _quality_option.selected:
		0:
			return "slow"
		1:
			return "medium"
		2:
			return "veryfast"
		_:
			return "slow"


func _file_has_content(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false

	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false

	return file.get_length() > 0


func _on_open_dir_pressed() -> void:
	var output_dir := _normalize_dir(_output_dir_edit.text.strip_edges())
	if output_dir.is_empty():
		_set_status("请先指定保存目录。")
		return

	DirAccess.make_dir_recursive_absolute(output_dir)
	var err := OS.shell_open(output_dir)
	if err != OK:
		_set_status("打开目录失败，错误码：%d" % err)


func _normalize_dir(path: String) -> String:
	path = path.strip_edges()
	if path.is_empty():
		return ""
	if path.begins_with("res://") or path.begins_with("user://"):
		return ProjectSettings.globalize_path(path)
	return path


func _sanitize_filename(value: String) -> String:
	var result := value
	for token in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"]:
		result = result.replace(token, "_")
	return result.strip_edges()


func _set_status(text: String) -> void:
	if _status_label:
		_status_label.text = text
	print("[录像日志] %s" % text)
