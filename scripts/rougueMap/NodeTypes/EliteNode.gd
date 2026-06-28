extends "res://scripts/rougueMap/NodeTypes/CombatNode.gd"

# 精英节点在普通战斗数据基础上增加额外奖励和 Boss-like 标记。
@export var elite_bonus: Dictionary = {
	"extra_rewards": [],
	"boss_like": false
}

# 标记该节点为精英战斗，并提高默认难度。
func _init() -> void:
	node_type = NodeType.ELITE
	combat_data.difficulty = 2

# 进入节点时返回精英战斗事件，奖励包含普通奖励和精英额外奖励。
func on_enter() -> Dictionary:
	return {
		"type": "elite_combat_start",
		"enemies": combat_data.enemy_ids,
		"difficulty": combat_data.difficulty,
		"rewards": combat_data.rewards + elite_bonus.extra_rewards,
		"is_elite": true,
		"is_boss_like": elite_bonus.boss_like
	}
