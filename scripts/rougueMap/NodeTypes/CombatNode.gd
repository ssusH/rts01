extends "res://scripts/rougueMap/MapNode.gd"

# 普通战斗节点数据，进入节点后会交给战斗系统消费。
@export var combat_data: Dictionary = {
	"enemy_ids": [],
	"difficulty": 1,
	"rewards": []
}

# 标记该节点为普通战斗。
func _init() -> void:
	node_type = NodeType.COMBAT

# 进入节点时返回战斗开始事件。
func on_enter() -> Dictionary:
	return {
		"type": "combat_start",
		"enemies": combat_data.enemy_ids,
		"difficulty": combat_data.difficulty,
		"rewards": combat_data.rewards
	}
