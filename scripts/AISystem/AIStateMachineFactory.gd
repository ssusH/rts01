extends RefCounted
class_name AIStateMachineFactory

const BASIC_COMBAT_SCRIPT := preload("res://scripts/AISystem/BasicCombatStateMachine.gd")

static func create(type_id: String, context):
	if type_id.begins_with("res://") and ResourceLoader.exists(type_id):
		var script = load(type_id)
		if script is Script:
			var custom_machine = script.new()
			if custom_machine != null and custom_machine.has_method("setup"):
				custom_machine.setup(context)
				return custom_machine
	match str(type_id):
		"", "basic", "basic_combat":
			var machine = BASIC_COMBAT_SCRIPT.new()
			machine.setup(context)
			return machine
		_:
			push_warning("[AIStateMachineFactory] Unknown AI state machine '%s', fallback to basic_combat." % type_id)
			var fallback = BASIC_COMBAT_SCRIPT.new()
			fallback.setup(context)
			return fallback
