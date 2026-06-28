extends "res://scripts/rougueMap/MapNode.gd"

# 终点节点，到达逻辑由 RoguelikeMap 统一检测。
func _init() -> void:
	node_type = NodeType.END
