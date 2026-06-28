extends "res://scripts/AISystem/AIStateMachine.gd"
class_name BasicCombatStateMachine

const IDLE_STATE_SCRIPT := preload("res://scripts/AISystem/States/IdleAIState.gd")
const SEEK_STATE_SCRIPT := preload("res://scripts/AISystem/States/SeekAIState.gd")
const ATTACK_STATE_SCRIPT := preload("res://scripts/AISystem/States/AttackAIState.gd")

func setup(ai_context) -> void:
	super.setup(ai_context)
	_add_state("idle", IDLE_STATE_SCRIPT)
	_add_state("seek", SEEK_STATE_SCRIPT)
	_add_state("attack", ATTACK_STATE_SCRIPT)

func _add_state(id: String, script: Script) -> void:
	var state = script.new()
	state.setup(id, context)
	add_state(state)
