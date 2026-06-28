extends "res://scripts/AISystem/AIState.gd"
class_name SeekAIState

func tick(delta: float) -> String:
	if not context.actions.update_nearest_enemy(context):
		return "idle"
	if context.actions.pick_best_usable_skill(context):
		return "attack"
	context.actions.move_to_current_target(context, delta)
	return state_id
