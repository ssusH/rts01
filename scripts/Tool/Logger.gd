extends Node

const LOG_DIR = "res://Log/"
var _current_date := ""

# 单例模式访问
static func get_instance() -> Node:
	return Engine.get_singleton("Logger")

func _ready():
	_ensure_log_directory()

# 确保日志目录存在
func _ensure_log_directory() -> bool:
	if not DirAccess.dir_exists_absolute(LOG_DIR):
		var err = DirAccess.make_dir_recursive_absolute(LOG_DIR)
		if err != OK:
			printerr("Failed to create log directory: ", LOG_DIR)
			return false
	return true

# 核心日志方法
func log(message: String, level: String = "INFO"):
	# 生成时间戳
	var timestamp = Time.get_datetime_string_from_system()
	var formatted_message = "[%s][%s] %s" % [timestamp, level, message]
	
	# 控制台输出
	print(formatted_message)
	
	# 文件输出
	if _ensure_log_directory():
		var date_str = _get_current_date_string()
		var file_path = LOG_DIR + "log_%s.txt" % date_str
		
		# 追加写入文件
		var file = FileAccess.open(file_path, FileAccess.WRITE )
		if file:
			file.store_line(formatted_message)
			file.close()
		else:
			printerr("Failed to write log to file: ", file_path)

# 获取当前日期字符串
func _get_current_date_string() -> String:
	var date_dict = Time.get_date_dict_from_system()
	return "%04d-%02d-%02d" % [date_dict["year"], date_dict["month"], date_dict["day"]]
