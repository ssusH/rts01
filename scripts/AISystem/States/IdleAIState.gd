extends "res://scripts/AISystem/AIState.gd"
class_name IdleAIState

func enter(_previous_state: String = "") -> void:
	context.actions.stop_moving(context)

func tick(_delta: float) -> String:
	if context.actions.update_nearest_enemy(context):
		return "seek"
	return state_id
