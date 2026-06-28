extends "res://scripts/AISystem/AIState.gd"
class_name AttackAIState

func enter(_previous_state: String = "") -> void:
	context.actions.stop_moving(context)

func tick(_delta: float) -> String:
	if not context.actions.update_nearest_enemy(context):
		return "idle"
	if not context.actions.pick_best_usable_skill(context):
		return "seek"
	context.actions.face_current_target(context)
	context.actions.cast_selected_skill(context)
	return "seek"
