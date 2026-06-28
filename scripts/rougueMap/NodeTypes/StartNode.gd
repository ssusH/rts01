extends "res://scripts/rougueMap/MapNode.gd"

# 起点节点，只负责标识地图起始位置。
func _init() -> void:
	node_type = NodeType.START
