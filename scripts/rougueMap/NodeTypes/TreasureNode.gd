extends "res://scripts/rougueMap/MapNode.gd"

# 宝藏节点进入后由地图 UI 随机授予一个全局效果。
@export var treasure_data: Dictionary = {
	"reward_type": "global_effect",
	"candidate_count": 3
}

func _init() -> void:
	node_type = NodeType.TREASURE

func on_enter() -> Dictionary:
	return {
		"type": "treasure_start",
		"reward_type": str(treasure_data.get("reward_type", "global_effect")),
		"candidate_count": int(treasure_data.get("candidate_count", 3))
	}
