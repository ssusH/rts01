extends "res://scripts/rougueMap/MapNode.gd"

# 随机事件节点数据，具体事件内容由外部事件系统解释。
@export var event_data: Dictionary = {
	"event_id": "",
	"event_type": "",
	"parameters": {},
	"choices": []
}

# 标记该节点为事件节点。
func _init() -> void:
	node_type = NodeType.EVENT

# 进入节点时返回事件触发数据。
func on_enter() -> Dictionary:
	return {
		"type": "event_start",
		"event_id": event_data.event_id,
		"event_type": event_data.event_type,
		"parameters": event_data.parameters,
		"choices": event_data.choices
	}
