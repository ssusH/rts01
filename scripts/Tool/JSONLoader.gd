# JSONLoader.gd
extends Node

# 单例模式（通过AutoLoad使用）
static var instance: JSONLoader

func _init():
	instance = self

# 核心加载方法
static func load_data_to_object(json_path: String, target_object: Object) -> bool:
	# 读取JSON文件
	var json_data = _load_json_file(json_path)
	if not json_data:
		push_error("Failed to load JSON from: %s" % json_path)
		return false
	
	# 应用数据到对象
	return _apply_data_to_object(json_data, target_object)

# 私有方法：加载JSON文件
static func _load_json_file(path: String):
	
	var file = FileAccess.open(path, FileAccess.READ)
	if not file:
		push_error("File not found: %s" % path)
		return null
	
	var json = JSON.new()
	var parse_result = json.parse(file.get_as_text())
	if parse_result != OK:
		push_error("JSON parse error: %s" % json.get_error_message())
		return null
	
	return json.data

# 私有方法：将数据应用到对象
static func _apply_data_to_object(data: Dictionary, target: Object) -> bool:
	var success = true
	
	for key in data:
		var value = data[key]
		
		# 检查属性是否存在
		if not target.has_method("set_%s" % key) and not key in target:
			push_warning("Property '%s' does not exist in %s" % [key, target])
			success = false
			continue
		
		# 特殊处理嵌套字典（可选）
		if value is Dictionary:
			# 如果目标属性是自定义类型，可以递归处理
			var sub_object = target.get(key)
			if sub_object is Object:
				success = _apply_data_to_object(value, sub_object) and success
				continue
				
		# 尝试设置属性
		target.set(key, value)		
		
	return success
