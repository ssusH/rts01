extends Resource
class_name MapEdge

# 一条从 start_node_id 指向 end_node_id 的路线连接。
@export var start_node_id: String = ""
@export var end_node_id: String = ""
@export var is_unlocked: bool = false
@export var is_traveled: bool = false
