extends RefCounted
class_name AIState

var state_id: String = ""
var context

func setup(id: String, ai_context) -> void:
	state_id = id
	context = ai_context

func enter(_previous_state: String = "") -> void:
	pass

func exit(_next_state: String = "") -> void:
	pass

func tick(_delta: float) -> String:
	return state_id
