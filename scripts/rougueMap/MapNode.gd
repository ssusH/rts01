extends Node
class_name MapNode

# 地图节点的通用数据和运行时状态。
@export var id: String = ""
@export var node_type: int = NodeType.START
@export var position: Vector2 = Vector2.ZERO
@export var is_visited: bool = false
@export var is_current: bool = false
@export var is_selectable: bool = false
@export var node_data: Dictionary = {}
@export var next_node_ids: Array[String] = []

# 进入节点时触发。子类返回事件字典，地图管理器根据 type 分发到对应系统。
func on_enter() -> Dictionary:
	return {}

# 离开节点时触发。需要清理临时状态的节点可重写该方法。
func on_exit() -> void:
	pass

# 获取 UI 上显示的节点名称。
func get_display_name() -> String:
	return NodeType.get_display_name(node_type)

# 获取 UI 上显示的节点颜色。
func get_display_color() -> Color:
	return NodeType.get_display_color(node_type)
