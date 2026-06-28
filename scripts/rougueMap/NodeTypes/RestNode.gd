extends "res://scripts/rougueMap/MapNode.gd"

# 休息节点可提供回血、移除负面状态等选项。
@export var rest_options: Array[Dictionary] = [
	{
		"type": "heal",
		"amount": 50,
		"description": "恢复50点生命值"
	},
	{
		"type": "remove_debuff",
		"description": "移除一个负面效果"
	}
]

# 标记该节点为休息节点。
func _init() -> void:
	node_type = NodeType.REST

# 进入节点时返回休息事件和可选操作。
func on_enter() -> Dictionary:
	return {
		"type": "rest_start",
		"options": rest_options
	}
